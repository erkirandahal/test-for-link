. /home/claude/rc3/v2/tests/steps.sh
echo "== T80 time gate, stage, binding, preflight, cron, error log, php facts, local prep =="
setup || exit 1
M0=$(manifest_app)
ts() { /usr/bin/date -u -d "$1" +%s; }
# ---- time gate: Mon-Fri 10:50-15:40 NPT, no override, margin for the operation itself ----
FAKE_NOW=$WED_NOON; do_backup; bad "session window" "backup refused at Wed 12:00 NPT"
ALLOW_MARKET_HOURS=yes-owner-override; run backup.sh APP BK BASE_ALL DRAIN_SECONDS MAX_CLOSED_SECONDS ALLOW_MARKET_HOURS; bad "no override" "an override variable is ignored (none exists)"
FAKE_NOW=$(ts '2026-12-02 04:55:00'); do_backup; bad "session window" "Wed 10:40 NPT refused (the operation would run into 10:50)"
FAKE_NOW=$(ts '2026-12-04 10:00:00'); do_backup; ok BACKUP_VERIFIED "Fri 15:45 NPT allowed"; rm -rf $BK
FAKE_NOW=$(ts '2026-12-04 09:50:00'); do_backup; bad "session window" "Fri 15:35 NPT refused"
FAKE_NOW=$(ts '2026-12-06 06:15:00'); do_backup; ok BACKUP_VERIFIED "Sun 12:00 NPT allowed (window is Mon-Fri)"; rm -rf $BK
FAKE_NOW=$(ts '2026-12-02 04:30:00'); do_backup; ok BACKUP_VERIFIED "Wed 10:15 NPT allowed (finishes well before 10:50)"; rm -rf $BK
FAKE_NOW=$SAT_NOON; do_backup; ok BACKUP_VERIFIED "Sat allowed"; SEAL_SHA=$(seal_of)
do_stage; ok STAGE_VERIFIED "stage"
FAKE_NOW=$WED_NOON; do_deploy; bad "session window" "deploy refused at Wed 12:00 NPT"; chk '[ -d $APP ] && [ ! -e $BKROOT/.deploy.lock ] && [ ! -e $BK/closed ]' "refused deploy leaves site open, no lock, nothing closed"
ALLOW_MARKET_HOURS=yes-owner-override; run deploy.sh APP BK SEAL_SHA REL CHG LINT PHP PHP_EXPECT DRAIN_SECONDS MAX_CLOSED_SECONDS ALLOW_MARKET_HOURS; bad "no override" "deploy: override variable ignored"; unset ALLOW_MARKET_HOURS
FAKE_NOW=$SAT_NOON
chk '! grep -rn "ALLOW_MARKET_HOURS\|owner-override" $SRC/*.sh | grep -v "^$SRC/rsh_def" >/dev/null' "no script references an override variable"
# ---- stage refusals ----
as_a bash -c "head -c 1000 /dev/urandom > $BK/release.tgz"; as_a rm -rf $BK/stage $BK/STAGED; run stage.sh APP BK SEAL_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP PHP_EXPECT; bad "differs from the pinned ISO1 hash" "a wrong release archive is refused BEFORE extraction"; chk '[ ! -e $BK/stage ]' "nothing was extracted"
as_a cp $DL/nepse-combined-rc3-20261201-iso1.tar.gz $BK/release.tgz
cp /usr/bin/php $HOMEA/php_user; chown ndta $HOMEA/php_user; PHP=$HOMEA/php_user; run stage.sh APP BK SEAL_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP PHP_EXPECT; bad "root-owned" "a user-owned PHP binary is refused"; PHP=/usr/bin/php; rm -f $HOMEA/php_user
PHP_EXPECT=7.4 run stage.sh APP BK SEAL_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP PHP_EXPECT; bad "root-owned, executable PHP 7.4" "PHP version mismatch refused"
run stage.sh APP BK SEAL_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP PHP_EXPECT; ok STAGE_VERIFIED "stage OK again"
run stage.sh APP BK SEAL_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP PHP_EXPECT; bad "already exists" "staging twice refused"
# ---- binding to the exact application directory ----
mv $APP $APP.orig; cp -a $APP.orig $APP; do_deploy; bad "different application directory" "deploy refuses when APP is a different directory (new inode) than the one backed up"
do_rollback; bad "different application directory" "rollback refuses too"; rm -rf $APP; mv $APP.orig $APP
do_deploy; ok DEPLOY_VERIFIED "original directory: deploy OK"
# ---- stage state: modified code since the backup (not config.php) is refused ----
do_rollback; ok ROLLBACK_VERIFIED "rollback"; as_a bash -c "echo '// hotfix' >> $APP/dq.php"
do_deploy; bad "no longer equals the authenticated baseline" "a baseline file changed since the backup => refused while open, nothing closed"; as_a cp $BK/app-before/dq.php $APP/dq.php
as_a bash -c "echo '<?php' > $APP/newcode.php"; do_deploy; bad "unexpected change since the backup" "a NEW code file since the backup => refused (found after closing), site reopened"; chk '[ -d $APP ] && [ ! -e $BK/closed ]' "site reopened after that refusal"; as_a rm $APP/newcode.php
chmod 600 $APP/config.php; do_deploy; bad "permissions/owner changed" "config.php permission change since the backup => refused"; chmod 640 $APP/config.php
as_a bash -c "echo '// edit' >> $APP/config.php"; do_deploy; ok DEPLOY_VERIFIED "config.php EDIT since the backup (authorization 2) is allowed"
chk 'as_a tail -1 $APP/config.php | grep -q "// edit"' "config.php edit preserved by the deploy"
# ---- preflight negatives ----
do_rollback; ok ROLLBACK_VERIFIED "rollback"; as_a bash -c "echo x >> $APP/scan.php"; run preflight.sh APP BASE_ALL; bad "does NOT equal the authenticated baseline" "preflight: modified baseline file detected"; as_a cp $BK/app-before/scan.php $APP/scan.php
# ---- error log continuity ----
ELOG=$APP/error_log; MODE=mark
as_a bash -c "for i in 1 2 3; do echo \"[02-Dec-2026 11:00:0\$i UTC] PHP Warning:  CANARY_LOGTEXT_\$i in /x.php on line 1\"; done > $ELOG"
run errlog.sh APP ELOG MODE; ok "ELOG_STATE=" "mark prints a state token"; ES=$(printf '%s' "$OUT" | sed -n 's/^ELOG_STATE=//p'); ELOG_STATE=$ES; MODE=since
run errlog.sh APP ELOG MODE ELOG_STATE; ok "ERRLOG_VERDICT=CLEAN_OF_FATALS_SINCE_MARK" "no change: continuity intact, clean"
as_a bash -c "echo '[x] PHP Notice:  n CANARY_LOGTEXT_N' >> $ELOG"; run errlog.sh APP ELOG MODE ELOG_STATE; ok "warning/notice/deprecated=1" "appended notice counted"
as_a bash -c "echo '[x] PHP Fatal error:  Uncaught CANARY_LOGTEXT_F' >> $ELOG"; run errlog.sh APP ELOG MODE ELOG_STATE; bad "NEW_FATAL_ERRORS" "appended fatal error detected (exit non-zero)"; chk '! printf "%s" "$OUT" | grep -q CANARY_LOGTEXT' "log text is never printed"
# rotation (new inode), copytruncate-and-regrow, shorter truncate, head rewrite
as_a bash -c "head -c 0 $ELOG > /dev/null"; MODE=mark; as_a bash -c ": > $ELOG; for i in 1 2 3; do echo \"[a] PHP Warning:  line \$i padding padding padding padding\"; done >> $ELOG"; run errlog.sh APP ELOG MODE; ES=$(printf '%s' "$OUT" | sed -n 's/^ELOG_STATE=//p'); ELOG_STATE=$ES; MODE=since
as_a mv $ELOG $ELOG.1; as_a bash -c "echo '[b] PHP Fatal error: new file' > $ELOG"; run errlog.sh APP ELOG MODE ELOG_STATE; bad "UNVERIFIED" "rotation (new inode) => continuity BROKEN, verdict UNVERIFIED (not a pass)"; chk 'printf "%s" "$OUT" | grep -q "BROKEN"' "rotation reported as BROKEN"
as_a mv $ELOG.1 $ELOG
as_a bash -c "cp $ELOG $T/work/elog.keep; : > $ELOG; for i in 1 2 3 4 5 6 7 8; do echo \"[c] PHP Warning:  different content after copytruncate \$i\"; done >> $ELOG"; run errlog.sh APP ELOG MODE ELOG_STATE; bad "UNVERIFIED" "copytruncate + regrowth beyond the old size (same inode, larger) => detected by fingerprints"
as_a bash -c "head -c 20 $T/work/elog.keep > $ELOG"; run errlog.sh APP ELOG MODE ELOG_STATE; bad "truncated" "truncation => detected"
as_a bash -c "cp $T/work/elog.keep $ELOG; printf 'ZZZZ' | dd of=$ELOG bs=1 seek=2 conv=notrunc 2>/dev/null"; run errlog.sh APP ELOG MODE ELOG_STATE; bad "beginning of the file changed" "in-place rewrite of the head => detected"
as_a bash -c "cp $T/work/elog.keep $ELOG"; run errlog.sh APP ELOG MODE ELOG_STATE; ok CLEAN_OF_FATALS "restored original: intact again"
as_a rm $ELOG; run errlog.sh APP ELOG MODE ELOG_STATE; bad "UNAVAILABLE" "missing log => UNAVAILABLE (not a pass)"
as_a ln -s /etc/hostname $ELOG; run errlog.sh APP ELOG MODE ELOG_STATE; bad "UNAVAILABLE" "symlinked log refused"; as_a rm $ELOG
ELOG=/etc/hostname; run errlog.sh APP ELOG MODE ELOG_STATE; bad "outside the account home" "a log outside the account home refused"
# ---- cron classification: vocabulary only, no leakage ----
as_a mkdir -p $HOMEA/bin
as_a bash -c "cat > $HOMEA/bin/run_scan.sh <<'EOS'
#!/bin/bash
/usr/bin/php $APP/scan.php >/dev/null 2>&1
EOS
cat > $HOMEA/bin/outer.sh <<'EOS'
#!/bin/bash
\$HOME/bin/inner.sh
EOS
cat > $HOMEA/bin/inner.sh <<'EOS'
#!/bin/bash
curl -s -H 'X-NEPSE-Token: CANARY_TOKEN_HDR' https://trade.kiran-dahal.com.np/nepse/update.php
EOS
cat > $HOMEA/bin/secret_wrapper.sh <<'EOS'
#!/bin/bash
echo CANARY_WRAPPER_BODY
EOS
cat > $HOMEA/bin/other.sh <<'EOS'
#!/bin/bash
echo unrelated backup job
EOS
chmod 755 $HOMEA/bin/*.sh; chmod 000 $HOMEA/bin/secret_wrapper.sh"
cat > $T/work/cron.txt <<EOT
MAILTO=canary.person@example.invalid
CRON_NOTE=ignored
# a comment CANARY_COMMENT
*/3 * * * * /usr/bin/php $APP/scan.php >/dev/null 2>&1
*/5 * * * * curl -s -H 'X-NEPSE-Token: CANARY_TOKEN_CRON' https://trade.kiran-dahal.com.np/nepse/update.php
7 * * * * wget -qO- 'https://trade.kiran-dahal.com.np/nepse/update.php?t=CANARY_TOKEN_QS'
*/10 * * * * $HOMEA/bin/run_scan.sh
20 * * * * $HOMEA/bin/outer.sh
* * * * * $HOMEA/bin/secret_wrapper.sh
0 1 * * * \$SOMETHING/run
0 2 * * * bash -c "echo CANARY_INLINE"
0 3 * * * /usr/bin/find /tmp -mtime +7 -delete
15 4 * * * ~/bin/other.sh
0 3 1 1 * /usr/bin/php $APP/scan.php
0 0 * * mon-fri /usr/bin/php $APP/update.php
* * * * * /usr/bin/php $APP/scan.php
EOT
chmod 644 $T/work/cron.txt; TEST_ENV="CRON_FILE=$T/work/cron.txt"; WINDOW_MIN=30
run cron_classify.sh APP WINDOW_MIN TEST_ENV; printf "%s\n" "$OUT" > /tmp/cron.out; ok "RECOGNIZED job 1: target=scan caller=cli auth=n/a php=/usr/bin/php (PHP 8.3.6) output-redirected=yes" "direct CLI scan job recognized with PHP binary and version"
ok "caller=http auth=header(compatible)" "curl with header token classified as compatible"; ok "auth=QUERY-STRING-token(incompatible-with-ISO1)" "?t= caller classified as incompatible"
ok "caller=cli(via-wrapper)" "wrapper script discovered"; ok "target=update caller=http(via-wrapper) auth=header(compatible)" "nested wrapper (2 levels) discovered"
ok "UNCLASSIFIED job 6: reasons=unreadable-or-large-wrapper" "unreadable wrapper reported UNCLASSIFIED, separately"; ok "reasons=unresolvable-expansion" "\$VAR command reported UNCLASSIFIED"; ok "reasons=inline-shell" "bash -c reported UNCLASSIFIED"
ok "not-related=2" "unrelated jobs counted, not listed"; ok "CURRENT_ACCOUNT_CRONTAB_CLASSIFICATION_INCOMPLETE" "unclassified entries make the account-crontab classification INCOMPLETE (not a pass)"; ok "ALL_PRODUCTION_CALLERS_ACCOUNTED: NO" "the report states that ALL production callers are NOT accounted for"; ok "covers ONLY the output of 'crontab -l'" "scope statement present"; ok "cPanel cron entries of other accounts" "scope statement lists what is invisible (other accounts)"; ok "root/system cron" "scope statement lists system cron"; ok "uptime/monitoring services, external HTTP clients" "scope statement lists external callers"; chk '! printf "%s" "$OUT" | grep -q "CLASSIFICATION_COMPLETE"' "an incomplete report never prints a COMPLETE line"
ok "fires-in-next-30min=yes" "schedule check: every-minute job fires in window"; ok "fires-in-next-30min=no" "schedule check: Jan-1 job does not"; ok "fires-in-next-30min=unknown" "schedule check: name-based field is 'unknown', not guessed"
for c in CANARY_TOKEN_HDR CANARY_TOKEN_CRON CANARY_TOKEN_QS CANARY_WRAPPER_BODY CANARY_INLINE CANARY_COMMENT canary.person "https://" "trade.kiran" "*/3" "*/5" "mon-fri" "run_scan" "inner.sh" "outer.sh" "MAILTO" "X-NEPSE"; do chk '! printf "%s" "$OUT" | grep -qF -- "$c"' "no leak of: $c"; done
chk '! printf "%s" "$OUT" | grep -qE "(^| )[0-9*/,-]+ [0-9*/,-]+ [0-9*/,-]+ [0-9*/,-]+ [0-9*/,-]+ "' "no schedule fields in the output"
printf '%s\n' '# only a comment' '*/3 * * * * /usr/bin/php '$APP'/scan.php >/dev/null 2>&1' '0 3 * * * /usr/bin/find /tmp -mtime +7 -delete' > $T/work/cron_ok.txt; chmod 644 $T/work/cron_ok.txt
TEST_ENV="CRON_FILE=$T/work/cron_ok.txt"; run cron_classify.sh APP WINDOW_MIN TEST_ENV; ok "CURRENT_ACCOUNT_CRONTAB_CLASSIFICATION_COMPLETE (this account's crontab only" "a fully classified account crontab: COMPLETE, explicitly scoped to this account's crontab"; ok "ALL_PRODUCTION_CALLERS_ACCOUNTED: NO" "...yet ALL_PRODUCTION_CALLERS_ACCOUNTED is still NO"; chk '! printf "%s" "$OUT" | grep -q "CRON_REPORT_COMPLETE"' "the old unscoped 'CRON_REPORT_COMPLETE' wording is gone"
TEST_ENV="CRON_FILE=/nonexistent"; run cron_classify.sh APP WINDOW_MIN TEST_ENV; bad "NOT a pass" "no readable crontab => not a pass"; TEST_ENV=""
# ---- php facts ----
run php_facts.sh APP PHP PHP_EXPECT; ok PHP_FACTS_DONE "php_facts runs"; ok "PHP 8.3" "reports the PHP version"; chk '! printf "%s" "$OUT" | grep -q CANARY' "php_facts prints no secrets"
# ---- local_prep authentication ----
mkdir -p $T/work/dl_bad; cp $DL/*.tar.gz $T/work/dl_bad/; echo x >> $T/work/dl_bad/nepse-combined-20261130.tar.gz
N0=$(ls -d /tmp/nepse-rc3.* 2>/dev/null | wc -l); ( cd $T/work && DL=$T/work/dl_bad bash $TB/local_prep.sh ) > $T/work/lp.out 2>&1 && LPRC=0 || LPRC=$?; N1=$(ls -d /tmp/nepse-rc3.* 2>/dev/null | wc -l)
chk '[ $LPRC != 0 ] && grep -q FAILED $T/work/lp.out && [ $N0 = $N1 ]' "tampered archive stops local_prep BEFORE any extraction (no work dir created)"
rm -rf $T/work/dl_bad
summary
