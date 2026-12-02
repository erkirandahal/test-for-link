# RECOVERY (needs authorization): reopens a site left CLOSED by an interrupted/failed backup, deploy or rollback - but ONLY if the closed tree is in a uniform, verified state
# (all ten files baseline, or all ten ISO1 with lint ok; everything else equals the baseline). A mixed or unknown state is refused: use rollback.sh.
# Needs: APP BK CHG LINT PHP BASE_ALL OLD_TEN NEW_TEN UNCH_TEN [SEAL_SHA for a published backup] [TAKEOVER_STALE=<stamp>]     Pass line: REOPEN_VERIFIED
set -euo pipefail; umask 077
: "${APP:?}" "${BK:?}" "${CHG:?}" "${LINT:?}" "${PHP:?}" "${BASE_ALL:?}" "${OLD_TEN:?}" "${NEW_TEN:?}" "${UNCH_TEN:?}"
ident_app closed-nocheck; ident_bkroot exist
case "$BK" in "$BKROOT"/rc3-iso1-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]) STAMP=${BK##*/rc3-iso1-};; *) die "BK has the wrong form";; esac
if [ -d "$BK" ] && [ ! -L "$BK" ]; then
  BKX=$BK; : "${SEAL_SHA:?a published backup needs SEAL_SHA}"; ident_bk exist; APP_DEVINO=$(bind_get APP_DEVINO); bind_check; seal_check
elif [ -d "$BK.incomplete" ] && [ ! -L "$BK.incomplete" ]; then
  BKX=$BK.incomplete; [ "$(stat -c %u -- "$BKX")" = "$UIDN" ] || die "incomplete backup folder not owned by this account"
  APP_DEVINO=$(sed -n 's/.*devino=\([0-9]*:[0-9]*\).*/\1/p' "$BKX/journal" | tail -1); [ -n "$APP_DEVINO" ] || die "no recorded directory identity in the journal"
else die "neither $BK nor $BK.incomplete exists"; fi
CL=$BKX/closed
if [ -e "$APP" ] || [ -L "$APP" ]; then
  if [ ! -d "$CL" ] && [ "$(stat -c %d:%i -- "$APP" 2>/dev/null || true)" = "$APP_DEVINO" ]; then say "the application path is the original directory and no closed tree exists: the site is already open; nothing to do"; exit 0; fi
  die "STRAY: a different directory/file exists at the application path while the real tree is closed at $CL. It may hold writes made during the closure. NOT reopening; inspect it and decide (nothing was deleted)."
fi
[ -d "$CL" ] && [ ! -L "$CL" ] || die "there is no closed tree to reopen"
[ "$(stat -c %d:%i -- "$CL")" = "$APP_DEVINO" ] || die "the closed tree is not the directory that was closed (device:inode differs)"
REOPENED=0
lock_acquire "$BKROOT/.deploy.lock"; trap 'if [ "$REOPENED" = 1 ]; then lock_release; else say "lock kept: the site is still closed"; fi' EXIT   # a refused reopen must not remove the stale-lock guard
LOG=$BKX/reopen.log; JOURNAL=$BKX/journal
manifest "$CL" > /dev/null || die "strict tree scan of the closed tree failed"
S=$(release_state "$CL"); say "release state of the ten files: $S (O=baseline N=ISO1 ?=other)"
case "$S" in OOOOOOOOOO|NNNNNNNNNN) ;; *) die "state is mixed or unknown: NOT reopening. Use rollback.sh (published backup) to restore the baseline.";; esac
( cd "$CL" && printf '%s\n' "$UNCH_TEN" | sha256sum -c --quiet - >/dev/null 2>&1 ) || die "an unchanged file differs from the baseline: NOT reopening"
[ -z "$(find "$CL" \( -name '*.deploytmp.*' -o -name '*.rbtmp.*' \) -print -quit)" ] || die "leftover temp files from an interrupted run: NOT reopening (rollback.sh removes them)"
if [ "$S" = NNNNNNNNNN ]; then php_ok || die "PHP binary check failed"; for f in $LINT; do "$PHP" -l "$CL/$f" >/dev/null 2>&1 || die "lint failed for $f: NOT reopening"; done; fi
gate_open "$CL" || die "could not reopen"; REOPENED=1
[ "$(release_state "$APP")" = "$S" ] || die "state changed while reopening"
[ "$S" != NNNNNNNNNN ] || { [ "$BKX" = "$BK" ] && printf 'seal=%s state=%s via=reopen\n' "$SEAL_SHA" "$S" > "$BK/DEPLOYED" || true; }
say "REOPEN_VERIFIED state=$S"
