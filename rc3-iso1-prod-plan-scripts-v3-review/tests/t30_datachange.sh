. /home/claude/rc3/v2/tests/steps.sh
echo "== T30 application data changing: writers, fd holders, scanner, gate bypass =="
setup || exit 1
M0=$(manifest_app); DRAIN_EXTRA=30
# A. a writer that writes by PATH continuously (like a request writing a data file)
: > $T/work/wfail; chmod 666 $T/work/wfail
export WF=$T/work/wfail PP=$APP
as_a env WF=$WF PP=$PP bash -c 'while :; do echo $RANDOM 2>>$WF > $PP/data/live.json; done' & WPID=$!; sleep 0.5
do_backup; ok BACKUP_VERIFIED "A: backup succeeds while a path-writer is hammering data/ (gate makes it fail closed)"
chk '[ -s $T/work/wfail ]' "A: the writer's writes FAILED during the closed window (proof that nothing wrote into the archived state)"
A_HASH=$(as_a tar -xzOf $BK/site-full.tgz ./data/live.json | sha256sum | cut -d' ' -f1); T_HASH=$(grep -F $'./data/live.json\t' $BK/tree-before.tsv | cut -f2)
chk '[ "$A_HASH" = "$T_HASH" ]' "A: archived live.json == hash in the sealed manifest"
chk '[ -d $APP ]' "A: site open again and the writer resumes"; sleep 0.3
kill $WPID 2>/dev/null; pkill -u ndta -f 'while :' 2>/dev/null; wait 2>/dev/null; rm -rf $BKROOT
# B. a writer that RE-CREATES the application path while it is closed (mkdir -p) => stray directory
mk_tree; M0=$(manifest_app); rm -rf $BKROOT
bg_run backup.sh APP BK BASE_ALL DRAIN_SECONDS MAX_CLOSED_SECONDS DRAIN_EXTRA TEST_ENV
wait_for '[ -d $BK.incomplete/closed ]' 100
as_a bash -c "while :; do mkdir -p $APP/data 2>/dev/null && echo x > $APP/data/stray.json 2>/dev/null; sleep 0.05; done" & WPID=$!
bg_wait 300; OUT=$(cat $T/work/bg.out); RC=$(cat $T/work/bg.rc); bad "STRAY" "B: a stray directory created during the closure is detected; site NOT reopened over it"
kill $WPID 2>/dev/null; pkill -u ndta -f 'mkdir -p' 2>/dev/null; wait 2>/dev/null
chk '[ -d $BK.incomplete/closed ] && [ -f $BK.incomplete/closed/api.php ]' "B: the real tree is intact in the closed folder (nothing deleted or overwritten)"
chk '[ ! -e $BK ]' "B: no verified backup was published"
run reopen.sh APP BK CHG LINT PHP PHP_EXPECT BASE_ALL OLD_TEN NEW_TEN UNCH_TEN TAKEOVER_STALE; bad "STRAY" "B: reopen.sh also refuses while the stray exists"
TAKEOVER_STALE=20261205-120000; run reopen.sh APP BK CHG LINT PHP PHP_EXPECT BASE_ALL OLD_TEN NEW_TEN UNCH_TEN TAKEOVER_STALE; bad "STRAY" "B: reopen.sh refuses a stray (with takeover)"
chk '[ -f $APP/data/stray.json ]' "B: stray content preserved for the owner to inspect (nothing deleted automatically)"
rm -rf $APP   # the OWNER's decision after inspecting it
run reopen.sh APP BK CHG LINT PHP PHP_EXPECT BASE_ALL OLD_TEN NEW_TEN UNCH_TEN TAKEOVER_STALE; ok REOPEN_VERIFIED "B: after the owner removes the stray, reopen succeeds"
chk '[ "$(manifest_app)" = "$M0" ]' "B: application identical to before"; unset TAKEOVER_STALE; rm -rf $BK.incomplete
# C. an in-flight process holds a data file open: the drain waits for it
as_a bash -c "exec 7>>$APP/data/prices_cache.json; sleep 7" & sleep 0.5
S0=$SECONDS; do_backup; ok BACKUP_VERIFIED "C: backup waits for the file holder and then succeeds"; chk '[ $((SECONDS-S0)) -ge 5 ]' "C: it really waited (>=5s) for the holder to finish"
wait 2>/dev/null; rm -rf $BK
# D. holder outlives the drain budget -> refuse, reopen, publish nothing
as_a bash -c "exec 7>>$APP/data/prices_cache.json; sleep 40" & HP=$!; sleep 0.5
DRAIN_EXTRA=3; do_backup; bad "drain timeout" "D: holder that outlives the drain budget => backup refused"
chk '[ -d $APP ] && [ ! -e $BK ] && [ ! -e $BKROOT/.deploy.lock ]' "D: site reopened, nothing published, lock released"
pkill -u ndta sleep; wait 2>/dev/null; rm -rf $BK.incomplete
# E. a running scanner (command line names the application path) is waited for / refused
as_a bash -c "sleep 40; :" "$APP/scan.php" & sleep 0.5
DRAIN_EXTRA=3; do_backup; bad "drain timeout" "E: a running scan.php (by command line) is detected, not just by pgrep pattern"
pkill -u ndta sleep; wait 2>/dev/null; rm -rf $BK.incomplete; DRAIN_EXTRA=30
# F. a writer that bypasses the gate and changes a file during the tar: inconsistency detected
TEST_ENV="TAR_TOUCH=$BK.incomplete/closed/data/prices_cache.json"; run backup.sh APP BK BASE_ALL DRAIN_SECONDS MAX_CLOSED_SECONDS TEST_ENV
bad "backup is not content-consistent" "F: a file changed during the tar => INCONSISTENT, backup refused"
chk 'printf "%s" "$OUT" | grep -q "data/prices_cache.json"' "F: the changed file is named in the report"
chk '[ -d $APP ] && [ ! -e $BK ]' "F: site reopened, nothing published"; rm -rf $BK.incomplete; unset TEST_ENV
# G. data changes AFTER the backup but BEFORE deploy is normal; a VANISHED data file is not
do_backup; ok BACKUP_VERIFIED "G: fresh backup"; SEAL_SHA=$(seal_of); do_stage; ok STAGE_VERIFIED "G: stage"
as_a bash -c "echo new > $APP/data/newfile.json; echo changed > $APP/data/prices_cache.json"
as_a rm $APP/data/daily/CCC.json; do_deploy; bad "files vanished since the backup" "G: a data file deleted since the backup stops the deploy"
chk '[ -d $APP ] && [ ! -e $BK/closed ] && [ ! -e $BKROOT/.deploy.lock ]' "G: refusal reopened the site, nothing replaced, lock released"
as_a bash -c "printf '{\"symbol\":\"CCC\",\"b\":[[\"2026-11-01\",100,105,99,104,1000]]}' > $APP/data/daily/CCC.json"; do_deploy; ok DEPLOY_VERIFIED "G: new/changed data files since the backup do NOT block the deploy"
chk 'as_a test -f $APP/data/newfile.json && [ "$(as_a cat $APP/data/prices_cache.json)" = changed ]' "G: runtime data written since the backup is preserved by the deploy"
do_rollback; ok ROLLBACK_VERIFIED "G: rollback"
chk 'as_a test -f $APP/data/newfile.json && [ "$(as_a cat $APP/data/prices_cache.json)" = changed ]' "G: rollback did NOT restore runtime data (by design)"
summary
