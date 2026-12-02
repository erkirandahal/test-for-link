. /home/claude/rc3/v2/tests/steps.sh
echo "== T40 deploy/rollback: mixed versions, interruption, state verification =="
setup || exit 1
M0=$(manifest_app); rm -f /tmp/mvcount
OLD_LIB=$(printf '%s\n' "$OLD_TEN" | awk '$2=="lib.php"{print $1}'); NEW_LIB=$(printf '%s\n' "$NEW_TEN" | awk '$2=="lib.php"{print $1}')
OLD_API=$(printf '%s\n' "$OLD_TEN" | awk '$2=="api.php"{print $1}'); NEW_API=$(printf '%s\n' "$NEW_TEN" | awk '$2=="api.php"{print $1}')
cat > $T/work/observer.sh <<'EOT'
#!/bin/bash
# reads lib.php and api.php by ABSOLUTE path (like a request does) and classifies what it sees; a pair is only counted if it is stable across two reads
OL=$1; NL=$2; OA=$3; NA=$4; P=$5; OUTF=$6; STOP=$7
h() { [ -r "$1" ] && { x=$(sha256sum < "$1" 2>/dev/null) && echo "${x%% *}"; } || echo absent; }
cl() { case "$1/$2" in $OL/$OA) echo old;; $NL/$NA) echo new;; absent/absent) echo absent;; $OL/$NA|$NL/$OA) echo MIXED;; *) echo other;; esac; }
while [ ! -e "$STOP" ]; do a1=$(h $P/lib.php); b1=$(h $P/api.php); a2=$(h $P/lib.php); b2=$(h $P/api.php)
  if [ "$a1" = "$a2" ] && [ "$b1" = "$b2" ]; then cl $a1 $b1; else echo transition; fi >> "$OUTF"; done
EOT
chmod 755 $T/work/observer.sh; chmod 777 $T/work
start_obs() { rm -f $T/work/obs.out $T/work/obs.stop; as_a bash $T/work/observer.sh $OLD_LIB $NEW_LIB $OLD_API $NEW_API $APP $T/work/obs.out $T/work/obs.stop & OBS=$!; sleep 0.3; }
stop_obs() { touch $T/work/obs.stop; chmod 666 $T/work/obs.stop; wait $OBS 2>/dev/null; sort $T/work/obs.out | uniq -c | tr '\n' ' '; echo; }
# ---- control: the OLD style in-place swap WITH delays between files is observably mixed (proves the observer can see it) ----
do_backup; ok BACKUP_VERIFIED "backup"; SEAL_SHA=$(seal_of); do_stage; ok STAGE_VERIFIED "stage"
start_obs
as_a bash -c "for f in $CHG; do cp $BK/stage/$REL/\$f $APP/\$f.ctl; mv $APP/\$f.ctl $APP/\$f; sleep 0.25; done"
C=$(stop_obs); chk 'printf "%s" "$C" | grep -q MIXED' "control: an in-place file-by-file swap IS observed as MIXED ($C)"
# restore the tree to baseline (control cleanup, done directly as the test owner)
as_a bash -c "for f in $CHG; do cp $BK/app-before/\$f $APP/\$f; done"
chk '[ "$(manifest_app)" = "$M0" ]' "control cleanup: tree identical to baseline again"
# ---- the real thing: observer running through a complete deploy ----
start_obs; do_deploy; ok DEPLOY_VERIFIED "deploy verified"; sleep 0.6; R=$(stop_obs)
chk '! printf "%s" "$R" | grep -q MIXED' "NO mixed old/new observation during the deploy ($R)"
chk 'printf "%s" "$R" | grep -q "absent" && printf "%s" "$R" | grep -q " new" && printf "%s" "$R" | grep -q " old"' "observer saw old, then absent (closed), then new"
chk '! printf "%s" "$R" | grep -q other' "no unknown content observed"
do_deploy; bad "state: needs a staged backup" "a second deploy of the same backup is refused"
start_obs; do_rollback; ok ROLLBACK_VERIFIED "rollback verified"; sleep 0.6; R=$(stop_obs)
chk '! printf "%s" "$R" | grep -q MIXED' "NO mixed observation during the rollback ($R)"
chk '[ "$(manifest_app)" = "$M0" ]' "tree identical to baseline after rollback"
# ---- SIGKILL in the middle of the ten renames ----
rm -f /tmp/mvcount; TEST_ENV="HANG_MV_AT=4"; bg_run deploy.sh APP BK SEAL_SHA REL CHG LINT PHP PHP_EXPECT DRAIN_SECONDS MAX_CLOSED_SECONDS DRAIN_EXTRA TEST_ENV
wait_for '[ "$(cat /tmp/mvcount 2>/dev/null)" = 4 ]' 150; sleep 0.3
chk '[ ! -e $APP ] && [ ! -e $APP/api.php ]' "mid-swap: the application path does not exist (nothing can observe the half-replaced files)"
P=$(remote_pid); kill -9 $P; pkill -9 -u ndta sleep; bg_wait 50; TEST_ENV=""
chk '[ -d $BKROOT/.deploy.lock ] && [ -d $BK/closed ]' "SIGKILL: site closed, lock stale"
ST=$(as_a bash -c "cd $BK/closed; for f in $CHG; do sha256sum \$f; done" | awk -v o="$OLD_TEN" -v n="$NEW_TEN" 'BEGIN{split(o,oa,"\n");split(n,na,"\n")} {s="?"; for(i in oa){split(oa[i],x," "); if(x[1]==$1) s="O"} for(i in na){split(na[i],y," "); if(y[1]==$1) s="N"} printf "%s",s}'); echo "  info  state of the ten files in the closed tree: $ST"
chk 'printf "%s" "$ST" | grep -q N && printf "%s" "$ST" | grep -q O' "SIGKILL left a genuinely MIXED closed tree"
do_deploy; bad "may be CLOSED by an interrupted run" "deploy refused while closed/interrupted"
unset SEAL_X; run reopen.sh APP BK CHG LINT PHP PHP_EXPECT BASE_ALL OLD_TEN NEW_TEN UNCH_TEN SEAL_SHA TAKEOVER_STALE; bad "STALE LOCK" "reopen refused: stale lock"
TAKEOVER_STALE=20261205-120000; run reopen.sh APP BK CHG LINT PHP PHP_EXPECT BASE_ALL OLD_TEN NEW_TEN UNCH_TEN SEAL_SHA TAKEOVER_STALE; bad "state is mixed or unknown" "reopen REFUSES to reopen a mixed state"
chk '[ ! -e $APP ]' "the mixed tree is still not served"
unset TAKEOVER_STALE; do_rollback; bad "STALE LOCK" "rollback refused without explicit takeover"
TAKEOVER_STALE=20261205-120000; do_rollback; ok ROLLBACK_VERIFIED "rollback from the interrupted, closed, MIXED state"
chk 'printf "%s" "$OUT" | grep -q "leftover temp copy"' "rollback removed the interrupted deploy's leftover temp copies"
chk '[ "$(manifest_app)" = "$M0" ]' "tree identical to baseline after recovery"; unset TAKEOVER_STALE; rm -f /tmp/mvcount
do_deploy; ok DEPLOY_VERIFIED "after recovery the same backup can be deployed again"
M1=$(manifest_app)
# ---- rollback state verification ----
as_a bash -c "echo '// tampered' >> $APP/lib.php"; do_rollback; bad "neither the baseline nor ISO1" "rollback REFUSES when a replaced file is neither baseline nor ISO1"
chk '[ -d $APP ] && [ ! -e $BK/closed ]' "refusal before any change reopened the site exactly as it was"
as_a cp $BK/stage/$REL/lib.php $APP/lib.php
as_a bash -c "echo x >> $APP/sw.js"; do_rollback; bad "unchanged file differs from the baseline" "rollback refuses when an 'unchanged' file was altered"; as_a cp $BK/app-before/sw.js $APP/sw.js
as_a bash -c "echo '// owner edit after deploy' >> $APP/config.php"; CFGH=$(as_a sha256sum $APP/config.php)
do_rollback; ok ROLLBACK_VERIFIED "rollback with config.php edited after the deploy"
chk '[ "$(as_a sha256sum $APP/config.php)" = "$CFGH" ]' "config.php left exactly as the owner had it"
do_rollback; ok "O=baseline" "rollback at baseline is an idempotent no-op ... "; ok ROLLBACK_VERIFIED "(and still verifies)"
# ---- seal / binding / staging integrity ----
chmod u+w $BK/tree-before.tsv; echo x >> $BK/tree-before.tsv; do_deploy; bad "a sealed backup file changed" "tampered sealed manifest detected"; chown ndta $BK/tree-before.tsv
SEAL_SHA=0000000000000000000000000000000000000000000000000000000000000000; do_rollback; bad "SEAL hash differs" "wrong SEAL_SHA refused"
summary
