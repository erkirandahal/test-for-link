. /home/claude/rc3/v2/tests/steps.sh
echo "== T00 happy path: preflight, backup, stage, deploy, rollback =="
setup || exit 1
run preflight.sh APP BASE_ALL; ok PREFLIGHT_OK "preflight"
M0=$(manifest_app)
do_backup; ok BACKUP_VERIFIED "backup verified"; SEAL_SHA=$(seal_of); chk '[ -n "$SEAL_SHA" ]' "seal printed"
chk '[ ! -e $BK.incomplete ] && [ -d $BK ]' "published only after verification"
chk '[ "$(manifest_app)" = "$M0" ]' "application tree byte-identical after backup"
chk '[ -d $APP ]' "site open again"
do_stage; ok STAGE_VERIFIED "stage verified"
do_deploy; ok DEPLOY_VERIFIED "deploy verified"
run preflight.sh APP BASE_ALL; bad "does NOT equal the authenticated baseline" "preflight now sees the new release as non-baseline (expected)"
do_rollback; ok ROLLBACK_VERIFIED "rollback verified"
chk '[ "$(manifest_app)" = "$M0" ]' "application tree byte-identical after deploy+rollback (config/data untouched)"
summary
