# READ-ONLY on production. Streams a tar of data/daily to STDOUT (all messages go to stderr). Refuses links/special files. Pipe it into a local tar; see readiness.sh. Needs: APP
set -euo pipefail; SAY_FD=2
: "${APP:?}"
ident_app
D=$APP/data/daily
[ -d "$D" ] && [ ! -L "$D" ] && [ -r "$D" ] || die "data/daily is missing, a symlink or unreadable"
[ -z "$(find "$D" ! -type f ! -type d -print -quit)" ] || die "data/daily holds a symlink or special file: not exporting"
n=$(find "$D" -type f | wc -l); [ "$n" -ge 1 ] || die "data/daily holds zero files: nothing to check (hard failure)"
say "exporting $n file(s) from data/daily (read-only)"
exec tar -C "$APP/data" --numeric-owner -cf - daily
