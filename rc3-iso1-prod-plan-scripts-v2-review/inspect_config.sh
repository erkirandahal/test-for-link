# READ-ONLY. Static inspection of config.php: the file is NEVER executed (cfg_facts.php lexes it as text). Needs: APP PHP CFGPHP (verified source of cfg_facts.php).
set -euo pipefail; umask 077
: "${APP:?}" "${PHP:?}" "${CFGPHP:?}"
ident_app; php_ok || die "PHP binary check failed"
c=$APP/config.php
[ -f "$c" ] && [ ! -L "$c" ] && [ "$(stat -c %u -- "$c")" = "$UIDN" ] || die "config.php missing, a symlink, or not owned by this account"
if "$PHP" -l "$c" >/dev/null 2>&1; then say "syntax (php -l: compile only, output suppressed): ok"; else say "syntax (php -l): ERROR (details suppressed: they can quote config text)"; fi
rc=0; "$PHP" -d display_errors=0 -d log_errors=0 -d error_reporting=0 -r "${CFGPHP#<?php}" -- "$c" 2>/dev/null || rc=$?
[ "$rc" = 0 ] || say "inspection status $rc (2=unreadable/unexpected file, 3=extension missing)"
