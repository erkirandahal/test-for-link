# READ-ONLY. MODE=mark prints ELOG_STATE=<dev:inode:size:headlen:headsha:taillen:tailsha>. MODE=since needs ELOG_STATE from the mark and prints COUNTS only (never log text).
# Continuity is PROVEN only if the file identity is unchanged AND the first/last 4 KiB fingerprints still match AND the file only grew. Otherwise the verdict is UNVERIFIED (not a pass).
# LIMITS: a log rotated away (error_log.1, .gz) is not read; an in-place rewrite that preserves the fingerprinted bytes cannot be detected. Needs: APP ELOG MODE [ELOG_STATE]
set -euo pipefail; SAY_FD=1
: "${APP:?}" "${ELOG:?}" "${MODE:?}"
ident_app; ok_path "$ELOG" || die "ELOG has an unsafe form"
[ -f "$ELOG" ] && [ ! -L "$ELOG" ] && [ -r "$ELOG" ] || { say "ERRLOG_VERDICT=UNAVAILABLE (log missing, a symlink or unreadable: not a pass)"; exit 3; }
[ "$(readlink -e -- "$ELOG")" = "$ELOG" ] && case "$ELOG" in "$HOMEC"/*) ;; *) false;; esac || die "ELOG is not canonical or lies outside the account home"
[ "$(stat -c %u -- "$ELOG")" = "$UIDN" ] || die "ELOG not owned by this account"
fp() { local from=$1 len=$2; if [ "$len" = 0 ]; then printf 'e'; else tail -c +"$((from+1))" -- "$ELOG" 2>/dev/null | head -c "$len" | sha256sum | cut -c1-64; fi; }
read -r dev ino size < <(stat -c '%d %i %s' -- "$ELOG")
if [ "$MODE" = mark ]; then
  hl=$(( size < 4096 ? size : 4096 )); tl=$hl
  say "ELOG_STATE=$dev:$ino:$size:$hl:$(fp 0 "$hl"):$tl:$(fp $((size - tl)) "$tl")"; exit 0
fi
[ "$MODE" = since ] && [ -n "${ELOG_STATE:-}" ] || die "MODE=since needs ELOG_STATE"
IFS=: read -r odev oino osize ohl ohs otl ots <<< "$ELOG_STATE"
case "$odev$oino$osize$ohl$otl" in ''|*[!0-9]*) die "ELOG_STATE is malformed";; esac
why=""
if [ "$dev" != "$odev" ] || [ "$ino" != "$oino" ]; then why="the file was replaced or rotated (identity changed)"
elif [ "$size" -lt "$osize" ]; then why="the file was truncated"
elif [ "$(fp 0 "$ohl")" != "$ohs" ]; then why="the beginning of the file changed"
elif [ "$(fp $((osize - otl)) "$otl")" != "$ots" ]; then why="the bytes just before the mark changed"
fi
if [ -z "$why" ]; then start=$((osize + 1)); cont=intact; else start=1; cont=BROKEN; say "continuity BROKEN: $why. Counting the WHOLE current file; events in a rotated-away file are not included."; fi
fatal=$(tail -c +"$start" -- "$ELOG" | grep -cE 'PHP (Fatal|Parse)' || true); other=$(tail -c +"$start" -- "$ELOG" | grep -cE 'PHP (Warning|Notice|Deprecated)' || true)
say "continuity=$cont since_mark: fatal/parse=$fatal warning/notice/deprecated=$other"
if [ "$cont" != intact ]; then say "ERRLOG_VERDICT=UNVERIFIED (check any rotated log manually)"; exit 4; fi
if [ "$fatal" != 0 ]; then say "ERRLOG_VERDICT=NEW_FATAL_ERRORS"; exit 5; fi
say "ERRLOG_VERDICT=CLEAN_OF_FATALS_SINCE_MARK"
