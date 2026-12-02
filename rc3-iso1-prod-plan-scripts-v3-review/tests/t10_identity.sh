. /home/claude/rc3/v2/tests/steps.sh
echo "== T10 identity: wrong APP, wrong account, symlinks, permissions =="
setup || exit 1
M0=$(manifest_app); A0=$APP; BK0=$BK
# 1. wrong APP path
APP=$HOMEA/site/nepse-other; as_a cp -a $A0 $APP
do_backup; bad "APP is not the exact approved production path" "wrong APP (other real copy) refused"
APP="$A0/"; do_backup; bad "APP is not the exact approved production path" "APP with trailing slash refused"
APP="$HOMEA/site/../site/nepse"; do_backup; bad "APP is not the exact approved production path" "APP with .. refused"
APP="/home/ndtb/site/nepse"; do_backup; bad "APP is not the exact approved production path" "APP of another account refused"
for s in preflight.sh; do APP=$HOMEA/site/nepse-other; run preflight.sh APP BASE_ALL; bad "exact approved production path" "preflight: wrong APP refused"; done
APP=$A0; chk '[ ! -e $BK0.incomplete ] && [ ! -e $BKROOT/.deploy.lock ]' "refusals leave no partial backup and no lock"
as_a rm -rf $HOMEA/site/nepse-other
# 2. wrong-account
BK=/home/ndtb/deploy-backups/rc3-iso1-20261205-120000; do_backup; bad "BK is not BKROOT/rc3-iso1" "backup path under another account's home refused"
BK=$BKROOT/../../ndtb/x; do_backup; bad "BK is not BKROOT/rc3-iso1" "BK with .. into another account refused"
BK=$BK0
TEST_USER=ndtb; do_backup; bad "different account than the approved one" "running as another account refused"; TEST_USER=ndta
as_a bash -c "exit 0"; mkdir -p $BKROOT; chown ndtb:ndtb $BKROOT; chmod 700 $BKROOT; do_backup; bad "backup root" "backup root owned by another account refused"
chown ndta:ndta $BKROOT; chmod 755 $BKROOT; do_backup; bad "accessible to group/other" "backup root with group/other access refused"
chmod 700 $BKROOT; rmdir $BKROOT
# 3. symlinks
mv $HOMEA/site $HOMEA/site_real; ln -s site_real $HOMEA/site; do_backup; bad "not canonical" "symlinked ANCESTOR of APP refused"; run preflight.sh APP BASE_ALL; bad "not canonical" "preflight: symlinked ancestor refused"; rm $HOMEA/site; mv $HOMEA/site_real $HOMEA/site
mv $APP $APP.real; ln -s nepse.real $APP; do_backup; bad "not canonical" "symlinked APP itself refused"; rm $APP; mv $APP.real $APP
mkdir -p $HOMEA/elsewhere; chown ndta:ndta $HOMEA/elsewhere; ln -s elsewhere $BKROOT; chown -h ndta:ndta $BKROOT; do_backup; bad "not canonical" "symlinked BACKUP ROOT refused"; rm $BKROOT; rmdir $HOMEA/elsewhere
mkdir -p $HOMEA/real_home_parent; ln -s real_home_parent $HOMEA/link_parent 2>/dev/null; rm -rf $HOMEA/real_home_parent $HOMEA/link_parent
chmod 775 $HOMEA/site; do_backup; bad "writable by group/other" "group-writable APP ancestor refused"; chmod 755 $HOMEA/site
as_a ln -s /etc/passwd $APP/data/evil_link; do_backup; bad "symlink or special file present" "symlink INSIDE APP refused before the site is closed"; chk '[ -d $APP ] && [ ! -e $BK0.incomplete/closed ]' "site still open, nothing closed"; as_a rm $APP/data/evil_link; rm -rf $BK0.incomplete $BKROOT/.deploy.lock
as_a bash -c "echo a > $APP/data/h1; ln $APP/data/h1 $APP/data/h2"; do_backup; bad "hard-linked file present" "hardlink inside APP refused"; as_a rm -f $APP/data/h1 $APP/data/h2; rm -rf $BK0.incomplete $BKROOT/.deploy.lock
as_a bash -c "echo a > '$APP/data/odd name'"; do_backup; bad "unusual file name present" "unusual file name refused"; as_a rm -f "$APP/data/odd name"; rm -rf $BK0.incomplete $BKROOT/.deploy.lock
as_a mkfifo $APP/data/fifo; do_backup; bad "symlink or special file present" "special file (fifo) refused"; as_a rm -f $APP/data/fifo; rm -rf $BK0.incomplete $BKROOT/.deploy.lock
chown ndtb $APP/data/prices_cache.json; do_backup; bad "owned by another account" "foreign-owned file refused"; chown ndta $APP/data/prices_cache.json; rm -rf $BK0.incomplete $BKROOT/.deploy.lock
chk '[ "$(manifest_app)" = "$M0" ]' "application tree untouched by all refusals"
do_backup; ok BACKUP_VERIFIED "after cleanup the same backup succeeds"
summary
