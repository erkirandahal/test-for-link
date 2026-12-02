. /home/claude/rc3/v2/tests/steps.sh
echo "== T20 interruption: backup SIGTERM, backup SIGKILL, recovery =="
setup || exit 1
M0=$(manifest_app)
# A. SIGTERM in the middle of the closed window
TEST_ENV="SLOW_TAR=4"; bg_run backup.sh APP BK BASE_ALL DRAIN_SECONDS MAX_CLOSED_SECONDS TEST_ENV
wait_for '[ -d $BK.incomplete/closed ]' 100 || echo "  (closed tree never appeared)"
chk '[ ! -e $APP ]' "site is CLOSED while the backup runs (application path absent: 404 for web, cannot-open for cron/CLI)"
chk '! as_a php $APP/scan.php >/dev/null 2>&1' "a CLI/cron start of scan.php fails while closed"
P=$(remote_pid); kill -TERM $P; bg_wait 150; OUT=$(cat $T/work/bg.out); RC=$(cat $T/work/bg.rc)
bad "BACKUP_INCOMPLETE" "SIGTERM: backup reports INCOMPLETE"
chk 'printf "%s" "$OUT" | grep -q "site reopened"' "SIGTERM: site reopened automatically"
chk '[ "$(manifest_app)" = "$M0" ]' "SIGTERM: application identical to before"
chk '[ ! -e $BK ] && [ -d $BK.incomplete ]' "SIGTERM: incomplete folder exists, final BK name does NOT"
chk '[ ! -e $BKROOT/.deploy.lock ]' "SIGTERM: lock released"
SEAL_SHA=$(printf '0%.0s' $(seq 1 64))
run stage.sh APP BK SEAL_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP PHP_EXPECT; bad "BK missing or symlink" "stage refuses the unfinished backup"
do_deploy; bad "BK missing or symlink" "deploy refuses the unfinished backup"
do_rollback; bad "BK missing or symlink" "rollback refuses the unfinished backup"
BK=$BK.incomplete; do_backup; bad "BK is not BKROOT" "an .incomplete path can never be presented as BK"; BK=$BKROOT/rc3-iso1-20261205-120000
as_a mkdir -m 700 $BK; run stage.sh APP BK SEAL_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP PHP_EXPECT; bad "BINDING missing" "a hand-made empty BK folder is not a verified backup"; as_a rmdir $BK
rm -rf $BK.incomplete
# B. SIGKILL in the middle (nothing can run any cleanup)
TEST_ENV="SLOW_TAR=30"; rm -f $T/work/bg.rc; bg_run backup.sh APP BK BASE_ALL DRAIN_SECONDS MAX_CLOSED_SECONDS TEST_ENV
wait_for '[ -d $BK.incomplete/closed ]' 100
P=$(remote_pid); kill -9 $P; pkill -9 -u ndta sleep; bg_wait 50
chk '[ ! -e $APP ] && [ -d $BK.incomplete/closed ]' "SIGKILL: site left CLOSED, tree intact in the closed folder"
chk '[ -d $BKROOT/.deploy.lock ]' "SIGKILL: lock left behind (stale)"
BK2=$BKROOT/rc3-iso1-20261205-130000; BKS=$BK; BK=$BK2; do_backup; bad "may be CLOSED by an interrupted run" "SIGKILL: a NEW backup is refused while the site is closed (tells the operator why)"
BK=$BKS
do_backup; bad "may be CLOSED by an interrupted run" "SIGKILL: same-stamp backup refused too"
BASE_ALL_=$BASE_ALL
unset SEAL_SHA; run reopen.sh APP BK CHG LINT PHP PHP_EXPECT BASE_ALL OLD_TEN NEW_TEN UNCH_TEN; bad "STALE LOCK" "reopen without explicit takeover refused"
TAKEOVER_STALE=20261205-120000
run reopen.sh APP BK CHG LINT PHP PHP_EXPECT BASE_ALL OLD_TEN NEW_TEN UNCH_TEN TAKEOVER_STALE; ok REOPEN_VERIFIED "reopen with explicit takeover restores the site"
chk '[ "$(manifest_app)" = "$M0" ]' "SIGKILL recovery: application byte-identical to before the backup"
chk '[ ! -e $BKROOT/.deploy.lock ]' "recovery released the lock"
SEAL_SHA=$(printf '0%.0s' $(seq 1 64)); run stage.sh APP BK SEAL_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP PHP_EXPECT; bad "BK missing or symlink" "the killed backup is STILL not usable as a verified backup"
unset TAKEOVER_STALE
rm -rf $BK.incomplete
do_backup; ok BACKUP_VERIFIED "a fresh backup afterwards succeeds"
SEAL_SHA=$(seal_of); run reopen.sh APP BK CHG LINT PHP PHP_EXPECT BASE_ALL OLD_TEN NEW_TEN UNCH_TEN SEAL_SHA; ok "already open" "reopen on an open site is a no-op"
summary
