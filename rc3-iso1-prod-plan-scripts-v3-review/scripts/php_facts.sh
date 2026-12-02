# READ-ONLY. PHP binary identity, the CLI's effective ini facts (error_log, OPcache, max_execution_time) and candidate log files. The WEB handler may use different values:
# compare with cPanel MultiPHP INI Editor. Prints a whitelist of directives only. Needs: APP PHP
set -euo pipefail; umask 077
: "${APP:?}" "${PHP:?}"
ident_app; php_ok || die "PHP binary is not an absolute, root-owned, executable PHP ${PHP_EXPECT:-8.2}"
say "$("$PHP" -v | head -1)"
"$PHP" -i 2>/dev/null | grep -E '^(Loaded Configuration File|Scan this dir for additional \.ini files|error_log|log_errors|display_errors|max_execution_time|opcache\.(enable|enable_cli|validate_timestamps|revalidate_freq)) =>' | while IFS= read -r l; do say "cli: $l"; done || true
for f in "$APP/.user.ini" "$APP/php.ini"; do [ -f "$f" ] && [ ! -L "$f" ] && grep -nE '^[[:space:]]*(error_log|log_errors|display_errors|max_execution_time|opcache\.[a-z_]+)[[:space:]]*=' "$f" | sed "s|^|override in $(basename "$f"): |" | while IFS= read -r l; do say "$l"; done; done || true
say "candidate log files (newest first):"
find "$APP" "$APPD" -maxdepth 2 -type f \( -name error_log -o -name php_errorlog -o -name '*.log' \) -printf '%TY-%Tm-%Td %TH:%TM %s %p\n' 2>/dev/null | LC_ALL=C sort -r | head -10 | while IFS= read -r l; do say "  $l"; done || true
say "PHP_FACTS_DONE (choose ELOG from this evidence; if it is silent or conflicting, the error check is UNAVAILABLE, not a pass)"
