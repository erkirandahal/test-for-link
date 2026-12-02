# Separately authorized. Restores ONLY the ten files from the sealed app-before copy, inside the closed tree, and reopens atomically. Never touches data/, config.php or .user.ini.
# Verifies the CURRENT release state first (each of the ten must be exactly baseline or exactly ISO1; anything else is refused). Not time-gated (recovery action) and has no override variable.
# Works from an open site OR from a site left closed by an interrupted run. Needs: APP BK SEAL_SHA CHG DRAIN_SECONDS [MAX_CLOSED_SECONDS] [TAKEOVER_STALE=<stamp>]   Pass line: ROLLBACK_VERIFIED
set -euo pipefail; umask 077
: "${APP:?}" "${BK:?}" "${SEAL_SHA:?}" "${CHG:?}" "${DRAIN_SECONDS:?}"; MAX_CLOSED_SECONDS=${MAX_CLOSED_SECONDS:-600}
case "$DRAIN_SECONDS$MAX_CLOSED_SECONDS" in ''|*[!0-9]*) die "DRAIN_SECONDS / MAX_CLOSED_SECONDS must be whole numbers";; esac
[ "$DRAIN_SECONDS" -ge "$MIN_DRAIN_SECONDS" ] || die "DRAIN_SECONDS is below the pinned minimum ($MIN_DRAIN_SECONDS)"
CL=$BK/closed
if [ -e "$APP" ] || [ -L "$APP" ]; then WAS_OPEN=1; ident_app; else WAS_OPEN=0; ident_app closed; fi
ident_bkroot exist; ident_bk exist
[ "$WAS_OPEN" = 1 ] || { [ -d "$CL" ] && [ ! -L "$CL" ] || die "the site is closed but there is no closed tree in this backup"; APP_DEVINO=$(bind_get APP_DEVINO); }
bind_check; seal_check
[ "$WAS_OPEN" = 0 ] || [ ! -e "$CL" ] || die "a closed tree exists although the application path is present: manual review"
OLD_TEN=$(cat "$BK/old-ten.sha256"); NEW_TEN=$(cat "$BK/new-ten.sha256"); UNCH_TEN=$(cat "$BK/unchanged-ten.sha256")
lock_acquire "$BKROOT/.deploy.lock"
LOG=$BK/rollback.log; JOURNAL=$BK/journal; CLOSED_NOW=$((1 - WAS_OPEN)); PHASE=pre
on_exit() {
  local rc=$?; trap - EXIT INT TERM
  if [ "$CLOSED_NOW" = 1 ] && [ "$PHASE" = pre ] && [ "$WAS_OPEN" = 1 ]; then
    if gate_open "$CL"; then CLOSED_NOW=0; say "site reopened exactly as it was: nothing had been changed"; fi
  fi
  if [ "$CLOSED_NOW" = 1 ]; then say "SITE REMAINS CLOSED. State of the ten files: $(release_state "$CL" 2>/dev/null || echo unknown). Re-run rollback.sh (idempotent) or investigate."; else lock_release; fi
  [ "$rc" = 0 ] || say "ROLLBACK_NOT_COMPLETE"
  exit "$rc"
}
trap on_exit EXIT; trap 'exit 130' INT TERM
if [ "$WAS_OPEN" = 1 ]; then gate_close "$CL"; CLOSED_NOW=1; fi
T0=$SECONDS
if [ "$WAS_OPEN" = 1 ]; then drain "$CL" || die "in-flight processes did not drain; nothing changed"; fi
S=$(release_state "$CL"); say "current release state of the ten files: $S  (O=baseline N=ISO1 ?=other)"
case "$S" in *'?'*) die "a replaced file is neither the baseline nor ISO1: refusing to touch it (the site stays closed for review)";; esac
( cd "$CL" && printf '%s\n' "$UNCH_TEN" | sha256sum -c --quiet - >/dev/null 2>&1 ) || die "an unchanged file differs from the baseline: unknown change, refusing"
left=$(find "$CL" -maxdepth 1 -name '*.deploytmp.*' -type f | wc -l); [ "$left" = 0 ] || { find "$CL" -maxdepth 1 -name '*.deploytmp.*' -type f -delete; say "removed $left leftover temp copy(ies) of an interrupted deploy"; }
manifest "$CL" > "$BK/tree-prerollback.tsv"; modes "$CL" > "$BK/modes-prerollback.tsv"
code "$BK/tree-before.tsv" > "$BK/c-before.tsv"; code "$BK/tree-prerollback.tsv" > "$BK/c-prerb.tsv"
d=$( { chgd "$BK/c-before.tsv" "$BK/c-prerb.tsv"; miss "$BK/c-before.tsv" "$BK/c-prerb.tsv"; newf "$BK/c-before.tsv" "$BK/c-prerb.tsv"; } | LC_ALL=C sort -u )
allowed=$( { printf './%s\n' $CHG; echo ./config.php; } | LC_ALL=C sort )
extra=$(printf '%s\n' "$d" | grep -v '^$' | LC_ALL=C sort | LC_ALL=C comm -23 - <(printf '%s\n' "$allowed") || true)
[ -z "$extra" ] || { say "code files other than the ten (and config.php) differ from the backup:"; say "$extra"; die "unknown change: refusing"; }
[ -z "$(miss "$BK/tree-before.tsv" "$BK/tree-prerollback.tsv")" ] || die "files vanished since the backup"
PHASE=swap; jlog "ROLLBACK_SWAPPING state=$S"
for i in $(seq 1 10); do f=$(printf '%s\n' $CHG | sed -n "${i}p"); c=$(printf '%s' "$S" | cut -c"$i")
  [ "$c" = O ] && continue
  t="$CL/$f.rbtmp.$$"; cp -p -- "$BK/app-before/$f" "$t"; chmod --reference="$CL/$f" -- "$t"; mv -T -- "$t" "$CL/$f"
done
sync; jlog "ROLLBACK_SWAPPED"
ok=1
[ "$(release_state "$CL")" = OOOOOOOOOO ] || { say "FAIL: the ten files are not all baseline"; ok=0; }
( cd "$CL" && sha256sum -c --quiet "$BK/baseline-all.sha256" >/dev/null 2>&1 ) || { say "FAIL: not all 20 files equal the baseline"; ok=0; }
manifest "$CL" > "$BK/tree-postrollback.tsv"; modes "$CL" > "$BK/modes-postrollback.tsv"; code "$BK/tree-postrollback.tsv" > "$BK/c-rb.tsv"
d2=$( { chgd "$BK/c-before.tsv" "$BK/c-rb.tsv"; miss "$BK/c-before.tsv" "$BK/c-rb.tsv"; newf "$BK/c-before.tsv" "$BK/c-rb.tsv"; } | LC_ALL=C sort -u )
{ [ -z "$d2" ] || [ "$d2" = "./config.php" ]; } || { say "FAIL: code state differs from the backup beyond config.php:"; say "$d2"; ok=0; }
[ "$(grep -F "./.user.ini$TAB" "$BK/tree-prerollback.tsv")" = "$(grep -F "./.user.ini$TAB" "$BK/tree-postrollback.tsv")" ] && [ "$(grep -F "./config.php$TAB" "$BK/tree-prerollback.tsv")" = "$(grep -F "./config.php$TAB" "$BK/tree-postrollback.tsv")" ] || { say "FAIL: config.php/.user.ini changed"; ok=0; }
cmp -s "$BK/modes-prerollback.tsv" "$BK/modes-postrollback.tsv" || { say "FAIL: permissions/owners/types changed"; ok=0; }
cmp -s <(data "$BK/tree-prerollback.tsv") <(data "$BK/tree-postrollback.tsv") || { say "FAIL: runtime data differs across the rollback swap"; ok=0; }
[ -z "$(find "$CL" -name '*.rbtmp.*' -print -quit)" ] || { say "FAIL: leftover temp files"; ok=0; }
[ "$ok" = 1 ] || die "ROLLBACK_VERIFICATION_FAILED (site stays closed)"
gate_open "$CL" || die "could not reopen"; CLOSED_NOW=0
[ "$(release_state "$APP")" = OOOOOOOOOO ] || die "after reopening, the served tree is not the baseline"
rm -f -- "$BK/DEPLOYED"; printf 'seal=%s\n' "$SEAL_SHA" > "$BK/ROLLED_BACK"
say "site reopened after $((SECONDS - T0))s. Runtime data was NOT restored (by design); config.php and .user.ini were not touched."
say "ROLLBACK_VERIFIED"
