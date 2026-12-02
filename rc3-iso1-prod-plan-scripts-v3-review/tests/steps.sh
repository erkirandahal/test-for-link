. /home/claude/rc3/v2/tests/env.sh
PHP=/usr/bin/php; PHP_EXPECT=8.3; DRAIN_SECONDS=2; MAX_CLOSED_SECONDS=600
BK=$BKROOT/rc3-iso1-20261205-120000
PASS=0; FAILN=0
setup() {
  mk_bundle; mk_tree; ( cd $T/work && DL=$DL bash $TB/local_prep.sh >/dev/null ) || { echo "local_prep failed"; return 1; }
  . $T/work/prep.env; PLANDIR=$TB; PROD=ndta@test; export PLAN_ROOT_SHA; . $TB/rsh_def.sh; plan_load >/dev/null || return 1
}
run() { export TEST_ENV FAKE_NOW; OUT=$(rsh "$@" 2>&1) && RC=0 || RC=$?; }                 # run script VARS...
ok()   { if [ "$RC" = 0 ] && printf '%s' "$OUT" | grep -qF -- "$1"; then PASS=$((PASS+1)); echo "  PASS  $2"; else FAILN=$((FAILN+1)); echo "  FAIL  $2 (rc=$RC, wanted '$1')"; printf '%s\n' "$OUT" | tail -8 | sed 's/^/        | /'; fi; }
bad()  { if [ "$RC" != 0 ] && printf '%s' "$OUT" | grep -qF -- "$1"; then PASS=$((PASS+1)); echo "  PASS  $2"; else FAILN=$((FAILN+1)); echo "  FAIL  $2 (rc=$RC, wanted refusal containing '$1')"; printf '%s\n' "$OUT" | tail -8 | sed 's/^/        | /'; fi; }
chk()  { if eval "$1"; then PASS=$((PASS+1)); echo "  PASS  $2"; else FAILN=$((FAILN+1)); echo "  FAIL  $2"; fi; }
as_a() { runuser -u ndta -- "$@"; }
manifest_app() { as_a bash -c "cd $APP && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum" ; }
do_backup() { run backup.sh APP BK BASE_ALL DRAIN_SECONDS MAX_CLOSED_SECONDS DRAIN_EXTRA TEST_ENV; }
seal_of() { printf '%s' "$OUT" | sed -n 's/^SEAL_SHA=\([0-9a-f]*\).*/\1/p'; }
do_stage() { as_a cp $DL/nepse-combined-rc3-20261201-iso1.tar.gz $BK/release.tgz; run stage.sh APP BK SEAL_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP PHP_EXPECT; }
do_deploy() { run deploy.sh APP BK SEAL_SHA REL CHG LINT PHP PHP_EXPECT DRAIN_SECONDS MAX_CLOSED_SECONDS DRAIN_EXTRA; }
do_rollback() { run rollback.sh APP BK SEAL_SHA CHG DRAIN_SECONDS MAX_CLOSED_SECONDS DRAIN_EXTRA TAKEOVER_STALE; }
summary() { echo; echo "RESULT: $PASS passed, $FAILN failed"; [ "$FAILN" = 0 ]; }
bg_run() { export TEST_ENV FAKE_NOW; ( rsh "$@" > $T/work/bg.out 2>&1; echo $? > $T/work/bg.rc ) & BGPID=$!; rm -f $T/work/bg.rc; }
bg_wait() { local i; for i in $(seq 1 ${1:-200}); do [ -f $T/work/bg.rc ] && return 0; sleep 0.2; done; return 1; }
wait_for() { local i; for i in $(seq 1 ${2:-150}); do eval "$1" && return 0; sleep 0.2; done; return 1; }
remote_pid() { pgrep -u ndta -x bash | while read -r p; do tr '\0' ' ' < /proc/$p/cmdline | grep -qE '^bash /tmp/ndrsh\.[A-Za-z0-9]+/p $' && echo $p; done | head -1; }   # the verified payload process (the receiver itself only waits for it)
