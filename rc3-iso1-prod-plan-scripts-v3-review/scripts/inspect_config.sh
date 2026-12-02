# READ-ONLY. Static inspection of config.php: the file is NEVER executed (cfg_facts.php lexes it as text). Needs: APP PHP CFGPHP (verified source of cfg_facts.php).
set -euo pipefail; umask 077
: "${APP:?}" "${PHP:?}" "${CFGPHP:?}"
ident_app; php_ok || die "PHP binary check failed"
c=$APP/config.php
[ -f "$c" ] && [ ! -L "$c" ] && [ "$(stat -c %u -- "$c")" = "$UIDN" ] || die "config.php missing, a symlink, or not owned by this account"
lint=0; "$PHP" -l "$c" >/dev/null 2>&1 || lint=1
if [ "$lint" = 1 ]; then
  say "syntax (php -l): ERROR (details suppressed: they can quote config text)"
  say "INSPECT_FAILED: config.php does not pass php -l; no facts are reported from a file that does not compile. This is NOT a pass."
  exit 1
fi
say "syntax (php -l: compile only, output suppressed): ok"
rc=0; facts=$("$PHP" -d display_errors=0 -d log_errors=0 -d error_reporting=0 -r "${CFGPHP#<?php}" -- "$c" 2>/dev/null) || rc=$?
[ -z "$facts" ] || say "$facts"
case "$rc" in
  0) say "INSPECT_COMPLETE (static facts only; nothing executed; no ambiguous definitions; review every line above: MISSING, UNDETERMINED and DEFINED items are reported, not judged)";;
  4) say "INSPECT_AMBIGUOUS: at least one important constant is defined more than once. This is NOT a pass: the owner must resolve the duplicate definitions."; exit 4;;
  *) say "INSPECT_FAILED: inspection status $rc (2=unreadable/unexpected file, 3=extension missing). This is NOT a pass."; exit "$rc";;
esac
