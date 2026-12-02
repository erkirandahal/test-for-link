. /home/claude/rc3/v2/tests/steps.sh
echo "== T60 static config inspection: never executes, never prints secrets =="
setup || exit 1
CFGPHP=${PLAN_TXT[cfg_facts.php]}; CAN="CANARY_SECRET_VALUE_123|CANARY_TOKEN_VALUE_456|canary.person@example.invalid|CANARY_NTFY_TOPIC_789|CANARY_SYNTAX_FRAGMENT"
put() { as_a bash -c "cat > $APP/config.php"; }          # config text on stdin
insp() { run inspect_config.sh APP PHP PHP_EXPECT CFGPHP; }
noleak() { if printf '%s' "$OUT" | grep -Eq "$CAN"; then FAILN=$((FAILN+1)); echo "  FAIL  LEAK: $1"; else PASS=$((PASS+1)); echo "  PASS  no secret/address/topic in output: $1"; fi; }
has() { if printf '%s' "$OUT" | grep -qF -- "$1"; then PASS=$((PASS+1)); echo "  PASS  $2"; else FAILN=$((FAILN+1)); echo "  FAIL  $2 (wanted '$1' in the output)"; fi; }   # substring only, any exit code
nomark() { if ls /home/ndta/PWNED* >/dev/null 2>&1; then FAILN=$((FAILN+1)); echo "  FAIL  EXECUTED: $1"; rm -f /home/ndta/PWNED*; else PASS=$((PASS+1)); echo "  PASS  not executed: $1"; fi; }
put <<'X'
<?php
// good production-like config
define('NEPSE_SECRET', 'CANARY_SECRET_VALUE_123'); define('NEPSE_TOKEN', "CANARY_TOKEN_VALUE_456"); define('NEPSE_SETUP', 's');
define('NEPSE_PUSH_SUBJECT', 'https://trade.kiran-dahal.com.np/');
define('ALERT_EMAIL', 'canary.person@example.invalid'); define('ALERT_FROM', 'alerts@example.invalid');
define('NTFY_TOPIC', 'CANARY_NTFY_TOPIC_789'); define('ND_TRUSTED_PROXIES', ['10.0.0.1', '10.0.0.2']);
define('NEPSE_DATA', __DIR__ . '/data');
X
insp; ok "NEPSE_PUSH_SUBJECT: defined, https://trade.kiran-dahal.com.np/" "good config: push subject reported (public URL)"
ok "ALERT_EMAIL: defined, valid address (not shown)" "good config: alert e-mail validity reported without the address"
ok "NTFY_TOPIC: defined, set (not shown)" "good config: ntfy topic set, not shown"
ok "ND_TRUSTED_PROXIES: defined, 2 entries" "good config: proxies counted"
ok "NEPSE_SECRET: defined, non-empty (not shown)" "good config: secrets defined, not shown"
ok "NEPSE_DATA resolves to <app>/data: yes" "good config: data path resolved statically"
ok "ND_PUSH_DISABLE: absent by name" "good config: disable flags absent"; noleak "good config"
put <<'X'
<?php
define('ND_PUSH_DISABLE', true);
const ND_MAIL_DISABLE = true;
if (!defined('ND_TEST_FAULTS')) { define('ND_TEST_FAULTS', 1); }
define('ND_ALLOW_QUERY_TOKEN', false);
X
insp; ok "ND_PUSH_DISABLE: DEFINED textually (must be absent in production)" "define() flag detected"
ok "ND_MAIL_DISABLE: DEFINED textually" "const flag detected"; ok "ND_TEST_FAULTS: DEFINED textually (inside conditional/nested code)" "conditional define detected"
ok "ND_ALLOW_QUERY_TOKEN: DEFINED textually" "defined-as-false is still 'defined' (a typo or false must be reviewed)"
put <<'X'
<?php
define('ALERT_EMAIL', getenv('X')); define('NEPSE_DATA', $dir . '/data'); $n = 'ND_PUSH_DISABLE'; define($n, true);
define('NEPSE_SECRET', file_get_contents('/x'));
X
insp; ok "ALERT_EMAIL: defined, NON-LITERAL (not evaluated" "non-literal value is reported, not evaluated"
ok "NEPSE_DATA resolves to <app>/data: UNDETERMINED" "non-literal data path is UNDETERMINED"; ok "dynamic_defines=1" "dynamic define() counted"
ok "config has non-define content" "absence claims carry the caveat when dynamic code exists"
put <<'X'
<?php
system('touch /home/ndta/PWNED_SYSTEM'); file_put_contents('/home/ndta/PWNED_FILE', 'x'); `touch /home/ndta/PWNED_TICK`;
include '/home/ndta/BAIT_INC.php'; eval('touch("/home/ndta/PWNED_EVAL");'); register_shutdown_function(function(){ touch('/home/ndta/PWNED_SHUT'); });
define('NEPSE_SECRET', 'CANARY_SECRET_VALUE_123'); exit;
X
as_a bash -c "echo '<?php touch(\"/home/ndta/PWNED_INCLUDED\");' > /home/ndta/BAIT_INC.php"
insp; ok "include_eval_exit_function_class_or_backtick=yes" "hostile config flagged"; nomark "hostile config (system/file_put_contents/backtick/include/eval/shutdown)"; noleak "hostile config"; rm -f /home/ndta/BAIT_INC.php
put <<'X'
<?php
define('NEPSE_SECRET', 'CANARY_SECRET_VALUE_123
define('CANARY_SYNTAX_FRAGMENT'
X
insp; bad "INSPECT_FAILED: config.php does not pass php -l" "malformed config: syntax error is a NONZERO failure, no success line"; chk '! printf "%s" "$OUT" | grep -qE "INSPECT_COMPLETE|tokenizer:"' "malformed config: no success line and no facts reported from a file that does not compile"; noleak "malformed config"
printf '<?php\n$x = "\0\0\0 CANARY_SECRET_VALUE_123";' | as_a bash -c "cat > $APP/config.php"; insp; bad "NOT_TEXT" "binary content refused (nonzero)"; noleak "binary config"
as_a bash -c "head -c 300000 /dev/zero | tr '\0' 'a' > $APP/config.php"; insp; bad "UNREADABLE_OR_UNEXPECTED" "oversized file refused (nonzero)"
as_a bash -c ": > $APP/config.php"; insp; ok "NEPSE_SECRET: MISSING" "empty file: secrets MISSING"
put <<'X'
<?php define('NEPSE_PUSH_SUBJECT', "http://insecure.example/"); define('NEPSE_SECRET', "a$b"); define('NEPSE_TOKEN', ''); define('NTFY_TOPIC', '');
?>
<b>CANARY_SECRET_VALUE_123</b>
X
insp; ok "value not shown (not a plain https URL" "http:// subject not echoed"; ok "NEPSE_SECRET: defined, NON-LITERAL" "interpolated string is non-literal"; ok "NEPSE_TOKEN: defined, EMPTY" "empty secret flagged"; ok "NTFY_TOPIC: defined, empty" "empty ntfy reported"; ok "inline_html_or_close_tag=yes" "inline HTML flagged"; noleak "inline html"
as_a bash -c "rm $APP/config.php; ln -s /etc/hostname $APP/config.php"; insp; bad "symlink" "config.php as a symlink refused"; as_a rm $APP/config.php
as_a mkdir $APP/config.php; insp; bad "not owned by this account" "config.php as a directory refused" ; as_a rmdir $APP/config.php
# ---- v3: duplicate definitions are AMBIGUOUS (never silently the first or the last), and lint/inspection failures are nonzero ----
put <<'X'
<?php
define('NEPSE_SECRET', 'CANARY_SECRET_VALUE_123'); define('NEPSE_TOKEN', 'CANARY_TOKEN_VALUE_456'); define('NEPSE_SETUP', 's');
define('NEPSE_DATA', __DIR__ . '/data');
X
insp; ok "INSPECT_COMPLETE" "clean config: success line"; ok "AMBIGUOUS_CONSTANTS: 0" "clean config: zero ambiguous constants"
put <<'X'
<?php
define('NEPSE_SECRET', 'CANARY_SECRET_VALUE_123'); define('NEPSE_SECRET', 'CANARY_TOKEN_VALUE_456'); define('NEPSE_TOKEN', 'x'); define('NEPSE_SETUP', 's');
define('NEPSE_DATA', __DIR__ . '/data');
X
insp; bad "INSPECT_AMBIGUOUS" "a secret defined twice (different values): ambiguous, nonzero"; has "NEPSE_SECRET: AMBIGUOUS: defined 2 times" "reported as ambiguous with the count"; has "AMBIGUOUS_CONSTANTS: 1 (NEPSE_SECRET)" "summary names the ambiguous important constant"; noleak "duplicate secret"
chk '! printf "%s" "$OUT" | grep -q INSPECT_COMPLETE' "ambiguous config never reports INSPECT_COMPLETE"
put <<'X'
<?php
define('NEPSE_SECRET', 'a'); define('NEPSE_TOKEN', 'b'); define('NEPSE_SETUP', 's'); define('NEPSE_DATA', __DIR__ . '/data');
define('ND_PUSH_DISABLE', true);
if (isset($_SERVER['X'])) { define('ND_PUSH_DISABLE', false); }
X
insp; bad "INSPECT_AMBIGUOUS" "a flag defined unconditionally AND conditionally: ambiguous"; has "ND_PUSH_DISABLE: DEFINED textually 2 times (AMBIGUOUS)" "flag duplicate reported with count"
put <<'X'
<?php
define('NEPSE_SECRET', 'a'); define('NEPSE_TOKEN', 'b'); define('NEPSE_SETUP', 's');
define('NEPSE_DATA', __DIR__ . '/data'); const NEPSE_DATA = '/elsewhere';
X
insp; bad "INSPECT_AMBIGUOUS" "define() plus const for NEPSE_DATA: ambiguous"; has "NEPSE_DATA resolves to <app>/data: UNDETERMINED (AMBIGUOUS: defined 2 times)" "NEPSE_DATA duplicate is UNDETERMINED, not resolved to either value"
put <<'X'
<?php
define('NEPSE_SECRET', 'a'); define('NEPSE_TOKEN', 'b'); define('NEPSE_SETUP', 's'); define('NEPSE_DATA', __DIR__ . '/data');
define('SOME_OTHER_NAME', 1); define('SOME_OTHER_NAME', 2);
X
insp; ok "INSPECT_COMPLETE" "a duplicated NON-important name does not fail the inspection"; ok "other duplicated names (not listed): 1" "...but it is counted and reported"; chk '! printf "%s" "$OUT" | grep -q SOME_OTHER_NAME' "...and its name is never printed"
put <<'X'
<?php
define('NEPSE_SECRET', 'a'); define('NEPSE_TOKEN', 'b'); define('NEPSE_SETUP', 's'); define('NEPSE_DATA', __DIR__ . '/data');
define('ALERT_EMAIL', 'canary.person@example.invalid'); define('ALERT_EMAIL', 'other@example.invalid');
X
insp; bad "INSPECT_AMBIGUOUS" "ALERT_EMAIL defined twice: ambiguous"; noleak "duplicate address"
printf '<?php\ndefine("NEPSE_SECRET", "x"\n' | as_a bash -c "cat > $APP/config.php"; insp; bad "INSPECT_FAILED" "lint failure: failure line"; chk '[ "$RC" != 0 ]' "lint failure: nonzero exit"
chk '! ls /home/ndta/PWNED* >/dev/null 2>&1' "no marker file anywhere after all cases"
summary
