. /home/claude/rc3/v2/tests/steps.sh
echo "== T50 script integrity: inventory, hashes, verified-only stream, pins =="
setup || exit 1
reload() { PLANDIR=$1; PLAN_ROOT_SHA=${2:-$PLAN_ROOT_SHA}; OUT=$(plan_load 2>&1) && RC=0 || RC=$?; }
good_root=$PLAN_ROOT_SHA
reload $TB; ok PLAN_LOADED "pristine bundle loads"
mk() { rm -rf $T/work/bad; cp -r $TB $T/work/bad; }
mk; echo '# x' >> $T/work/bad/common.sh; reload $T/work/bad; bad "hash mismatch: common.sh" "one modified byte in a script is detected"
mk; echo 'x' >> $T/work/bad/SHA256SUMS; reload $T/work/bad; bad "does not match PLAN_ROOT_SHA" "modified SHA256SUMS is detected by the pinned root hash"
mk; echo '# x' >> $T/work/bad/backup.sh; ( cd $T/work/bad && rm SHA256SUMS && sha256sum $(ls | LC_ALL=C sort) > SHA256SUMS ); reload $T/work/bad; bad "does not match PLAN_ROOT_SHA" "script + regenerated SHA256SUMS still fails the pinned root"
mk; cp $T/work/bad/backup.sh $T/work/bad/extra_helper.sh; reload $T/work/bad; bad "EXACTLY the expected inventory" "an extra helper script in the folder is refused"
mk; rm $T/work/bad/errlog.sh; reload $T/work/bad; bad "EXACTLY the expected inventory" "a missing script is refused"
mk; mkdir $T/work/bad/sub; reload $T/work/bad; bad "EXACTLY the expected inventory" "a subdirectory is refused"
mk; rm $T/work/bad/stage.sh; ln -s deploy.sh $T/work/bad/stage.sh; reload $T/work/bad; bad "EXACTLY the expected inventory" "a symlink standing in for a script is refused"
mk; : > $T/work/bad/.hidden; reload $T/work/bad; bad "EXACTLY the expected inventory" "a hidden file is refused"
reload $TB "${good_root:0:63}0"; bad "does not match PLAN_ROOT_SHA" "wrong PLAN_ROOT_SHA refused"
reload $TB
# rsh restrictions
run evil.sh APP; bad "not in the verified inventory" "rsh refuses a script that is not in the verified inventory"
run cfg_facts.php APP; bad "not a script" "rsh refuses non-.sh content"
APPROVED_APP=/home/ndta/site/other; run preflight.sh APPROVED_APP APP BASE_ALL; bad "pinned by approved.env" "rsh refuses to let the caller override a pinned value"
MIN_DRAIN_SECONDS=0; run preflight.sh MIN_DRAIN_SECONDS APP BASE_ALL; bad "pinned by approved.env" "the drain minimum cannot be lowered from the command line"
ISO_SHA=deadbeef; run stage.sh ISO_SHA; bad "pinned by approved.env" "the ISO1 hash cannot be overridden from the command line"
run preflight.sh 'BAD;NAME' ; bad "bad variable name" "a malformed variable name is refused"
PLAN_LOADED=0; run preflight.sh APP BASE_ALL; bad "run plan_load first" "nothing is sent before plan_load succeeded"; PLAN_LOADED=1
# TOCTOU: the bytes sent are the ones that were verified, not whatever is on disk afterwards
cp $TB/preflight.sh $T/work/pf.keep; echo 'touch /home/ndta/PWNED_BY_DISK_EDIT' >> $TB/preflight.sh
run preflight.sh APP BASE_ALL; ok PREFLIGHT_OK "edit on disk AFTER verification does not change what is sent"
chk '[ ! -e /home/ndta/PWNED_BY_DISK_EDIT ]' "the injected command never ran"; cp $T/work/pf.keep $TB/preflight.sh
# an injected variable VALUE cannot become code (printf %q)
APP='/x; touch /home/ndta/PWNED_BY_VALUE; #'; run preflight.sh APP BASE_ALL; bad "exact approved production path" "shell metacharacters in a value are inert"
chk '[ ! -e /home/ndta/PWNED_BY_VALUE ]' "no command injection through a variable value"; APP=/home/ndta/site/nepse
# a dropped SSH link / SIGHUP must not stop a running deploy step half-way
mk_tree; as_a rm -rf $BKROOT; export TEST_ENV FAKE_NOW; TEST_ENV="SLOW_TAR=3"
( rsh backup.sh APP BK BASE_ALL DRAIN_SECONDS MAX_CLOSED_SECONDS TEST_ENV 2>&1 | head -n 1 > $T/work/first.line ) & 
wait_for '[ -d $BK.incomplete/closed ]' 100; P=$(remote_pid); [ -n "$P" ] && kill -HUP $P
wait_for '[ -d $BK ] && [ -d $APP ]' 200; wait 2>/dev/null; TEST_ENV=""
chk '[ -d $BK ] && [ -d $APP ] && [ -f $BK/SEAL.sha256 ]' "reader gone (EPIPE) AND SIGHUP mid-closure: the backup still completed, published and reopened the site"
summary
