# READ-ONLY on production. Identity + layout + baseline equality + strict tree scan. Needs: APP BASE_ALL.   Pass line: PREFLIGHT_OK
set -euo pipefail; umask 077
: "${APP:?}" "${BASE_ALL:?}"
ident_app; ident_bkroot peek
for f in config.php .user.ini .htaccess; do [ -f "$APP/$f" ] && [ ! -L "$APP/$f" ] || die "missing or symlinked $f"; done
say "account=$ACCT approved application path confirmed canonical; filesystem for rename gate OK; parent of APP writable"
[ -f "$APP/data/.htaccess" ] && say "data/.htaccess present" || say "NOTE: data/.htaccess absent (the first request would write it)"
n=$(find "$APP" -type f | wc -l); k=$(du -sk -- "$APP" | cut -f1); say "files=$n size_kib=$k"
if [ -d "$BKROOT" ]; then avail=$(df -Pk -- "$BKROOT" | awk 'NR==2{print $4}'); [ "$avail" -gt $((k * 3 + 10240)) ] || die "free space under the backup root ($avail KiB) is below 3x the application size plus 10 MiB"; say "free_kib=$avail (>= 3x size)"; fi
( cd "$APP" && printf '%s\n' "$BASE_ALL" | sha256sum -c --quiet - >/dev/null 2>&1 ) || die "production does NOT equal the authenticated baseline (20 files)"
say "PROD_EQUALS_BASELINE"
web_static_check "$APP"; say "application code does not defeat the PHP time limit (static text check; names no secrets)"
if [ "${APPROVED_WEB_LIFETIME_SECONDS:-UNVERIFIED}" = UNVERIFIED ]; then say "WEB_DRAIN_MODEL: UNVERIFIED (approved.env records no verified web request lifetime): backup, deploy and rollback will REFUSE to close the site until the owner records one (runbook gate G3)"
else say "WEB_DRAIN_MODEL: pinned verified web request lifetime ${APPROVED_WEB_LIFETIME_SECONDS}s + margin ${APPROVED_WEB_MARGIN_SECONDS:-?}s (in-flight web requests are NOT observable by these scripts; see the runbook limitations)"; fi
manifest "$APP" > /dev/null || die "strict tree scan failed"
say "TREE_STRICT_OK (no symlinks, special files, hardlinks or unusual names; every file readable)"
say "PREFLIGHT_OK"
