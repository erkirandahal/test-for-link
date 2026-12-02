# Authorization 3. The ten files are swapped INSIDE the closed (renamed-away) application folder, verified there, and become visible in ONE atomic rename.
# Requests, cron and CLI callers therefore see either the complete old release or the complete new one (or a 404/"cannot open file" while closed), never a mixture.
# Needs: APP BK SEAL_SHA ISO_SHA REL CHG LINT PHP DRAIN_SECONDS [MAX_CLOSED_SECONDS].   There is no market-hours override.   Pass line: DEPLOY_VERIFIED
set -euo pipefail; umask 077
: "${APP:?}" "${BK:?}" "${SEAL_SHA:?}" "${ISO_SHA:?}" "${REL:?}" "${CHG:?}" "${LINT:?}" "${PHP:?}" "${DRAIN_SECONDS:?}"; MAX_CLOSED_SECONDS=${MAX_CLOSED_SECONDS:-600}
case "$DRAIN_SECONDS$MAX_CLOSED_SECONDS" in ''|*[!0-9]*) die "DRAIN_SECONDS / MAX_CLOSED_SECONDS must be whole numbers";; esac
[ "$DRAIN_SECONDS" -ge "$MIN_DRAIN_SECONDS" ] || die "DRAIN_SECONDS is below the pinned minimum ($MIN_DRAIN_SECONDS)"
ident_app; ident_bkroot exist; ident_bk exist; bind_check; seal_check
php_ok || die "PHP binary is not an absolute, root-owned, executable PHP ${PHP_EXPECT:-8.2}"
[ -f "$BK/STAGED" ] && [ ! -e "$BK/DEPLOYED" ] && [ ! -e "$BK/closed" ] || die "state: needs a staged backup, not yet deployed, with no closed tree"
R="$BK/stage/$REL"; OLD_TEN=$(cat "$BK/old-ten.sha256"); NEW_TEN=$(cat "$BK/new-ten.sha256"); UNCH_TEN=$(cat "$BK/unchanged-ten.sha256")
[ "$(hash_of "$BK/release.tgz")" = "$ISO_SHA" ] || die "release.tgz changed since staging"
( cd "$R" && sha256sum -c --quiet SHA256SUMS >/dev/null 2>&1 && printf '%s\n' "$NEW_TEN" | sha256sum -c --quiet - >/dev/null 2>&1 ) || die "the staged release is no longer intact"
time_gate $((MAX_CLOSED_SECONDS + DRAIN_SECONDS + 120))
lock_acquire "$BKROOT/.deploy.lock"
CL=$BK/closed; LOG=$BK/deploy.log; JOURNAL=$BK/journal; CLOSED_NOW=0; PHASE=pre
on_exit() {
  local rc=$?; trap - EXIT INT TERM
  if [ "$CLOSED_NOW" = 1 ] && [ "$PHASE" = pre ]; then
    find "$CL" -maxdepth 1 -name '*.deploytmp.*' -type f -delete 2>/dev/null || true       # only our own not-yet-used temp copies
    if gate_open "$CL"; then CLOSED_NOW=0; say "site reopened: nothing had been replaced"; else say "SITE REMAINS CLOSED (nothing replaced). Recover with reopen.sh."; fi
  fi
  if [ "$CLOSED_NOW" = 1 ]; then
    say "SITE REMAINS CLOSED at the backup's closed tree. Release state of the ten files: $(release_state "$CL" 2>/dev/null || echo unknown)  (O=baseline N=ISO1 ?=other)"
    say "NEXT (each needs its own authorization): rollback.sh restores the ten files and reopens; reopen.sh reopens only a uniform, verified state. The site is NOT served in a mixed state."
  else lock_release; fi
  [ "$rc" = 0 ] || say "DEPLOY_NOT_COMPLETE"
  exit "$rc"
}
trap on_exit EXIT; trap 'exit 130' INT TERM
( cd "$APP" && sha256sum -c --quiet "$BK/baseline-all.sha256" >/dev/null 2>&1 ) || die "production no longer equals the authenticated baseline (checked while open; nothing changed)"
say "closing the site now (atomic rename) at $(date -u +%H:%M:%SZ)"
gate_close "$CL"; CLOSED_NOW=1; T0=$SECONDS
drain "$CL" || die "in-flight processes did not drain; nothing replaced"
S=$(release_state "$CL"); [ "$S" = OOOOOOOOOO ] || die "the ten files are not all the baseline version before the swap (state $S)"
( cd "$CL" && printf '%s\n' "$UNCH_TEN" | sha256sum -c --quiet - >/dev/null 2>&1 ) || die "an unchanged file differs from the baseline"
manifest "$CL" > "$BK/tree-predeploy.tsv"; modes "$CL" > "$BK/modes-predeploy.tsv"
code "$BK/tree-before.tsv" > "$BK/c-before.tsv"; code "$BK/tree-predeploy.tsv" > "$BK/c-pre.tsv"
d=$( { chgd "$BK/c-before.tsv" "$BK/c-pre.tsv"; miss "$BK/c-before.tsv" "$BK/c-pre.tsv"; newf "$BK/c-before.tsv" "$BK/c-pre.tsv"; } | LC_ALL=C sort -u )
{ [ -z "$d" ] || [ "$d" = "./config.php" ]; } || { say "code/config state changed since the backup (only config.php may differ):"; say "$d"; die "unexpected change since the backup"; }
[ -z "$(miss "$BK/tree-before.tsv" "$BK/tree-predeploy.tsv")" ] || die "files vanished since the backup"
for f in ./config.php ./.user.ini; do [ "$(grep -F "$f$TAB" "$BK/modes-before.tsv" | head -1)" = "$(grep -F "$f$TAB" "$BK/modes-predeploy.tsv" | head -1)" ] || die "$f permissions/owner changed since the backup"; done
for f in $CHG; do t="$CL/$f.deploytmp.$$"; cp -- "$R/$f" "$t"; chmod --reference="$CL/$f" -- "$t"
  [ "$(hash_of "$t")" = "$(printf '%s\n' "$NEW_TEN" | awk -v n="$f" '$2==n{print $1}')" ] || die "temp copy mismatch: $f (nothing replaced yet)"; done
PHASE=swap; jlog "SWAPPING"
for f in $CHG; do mv -T -- "$CL/$f.deploytmp.$$" "$CL/$f"; done
sync; jlog "SWAPPED"; say "APPLIED: 10 files replaced inside the closed tree (not visible to anyone yet)"
# ---- explicit verification, still closed ----
ok=1
[ "$(release_state "$CL")" = NNNNNNNNNN ] || { say "FAIL: a replaced file does not match ISO1"; ok=0; }
( cd "$CL" && printf '%s\n' "$UNCH_TEN" | sha256sum -c --quiet - >/dev/null 2>&1 ) || { say "FAIL: an unchanged file does not match the baseline"; ok=0; }
for f in $LINT; do "$PHP" -l "$CL/$f" >/dev/null 2>&1 || { say "FAIL: lint $f"; ok=0; }; done
manifest "$CL" > "$BK/tree-postdeploy.tsv"; modes "$CL" > "$BK/modes-postdeploy.tsv"; code "$BK/tree-postdeploy.tsv" > "$BK/c-post.tsv"
printf './%s\n' $CHG | LC_ALL=C sort > "$BK/expected-changed.txt"
chgd "$BK/c-pre.tsv" "$BK/c-post.tsv" | LC_ALL=C sort | cmp -s - "$BK/expected-changed.txt" || { say "FAIL: the set of changed code files is not exactly the ten"; ok=0; }
[ -z "$(miss "$BK/tree-predeploy.tsv" "$BK/tree-postdeploy.tsv")" ] || { say "FAIL: files missing after deploy"; ok=0; }
[ -z "$(newf "$BK/c-pre.tsv" "$BK/c-post.tsv")" ] || { say "FAIL: new code files appeared"; ok=0; }
for f in ./config.php ./.user.ini; do [ "$(grep -F "$f$TAB" "$BK/tree-predeploy.tsv")" = "$(grep -F "$f$TAB" "$BK/tree-postdeploy.tsv")" ] || { say "FAIL: $f content changed"; ok=0; }; done
cmp -s "$BK/modes-predeploy.tsv" "$BK/modes-postdeploy.tsv" || { say "FAIL: permissions/owners/types changed"; ok=0; }
[ -z "$(find "$CL" -name '*.deploytmp.*' -print -quit)" ] || { say "FAIL: leftover temp files"; ok=0; }
data "$BK/tree-predeploy.tsv" > "$BK/d-pre.tsv"; data "$BK/tree-postdeploy.tsv" > "$BK/d-post.tsv"
cmp -s "$BK/d-pre.tsv" "$BK/d-post.tsv" || { say "FAIL: runtime data differs before/after the swap (nothing may write while closed)"; ok=0; }
[ "$(stat -c %d:%i -- "$CL")" = "$APP_DEVINO" ] || { say "FAIL: closed tree identity"; ok=0; }
[ "$ok" = 1 ] || die "DEPLOY_VERIFICATION_FAILED: the ISO1 files are NOT being served"
jlog "VERIFIED_CLOSED"
gate_open "$CL" || die "verification passed but the site could not be reopened"; CLOSED_NOW=0
[ "$(release_state "$APP")" = NNNNNNNNNN ] || die "after reopening, the served tree is not the ISO1 release"
CLOSED_SECONDS=$((SECONDS - T0)); printf 'seal=%s state=NNNNNNNNNN closed_seconds=%s\n' "$SEAL_SHA" "$CLOSED_SECONDS" > "$BK/DEPLOYED"
[ "$CLOSED_SECONDS" -le "$MAX_CLOSED_SECONDS" ] || say "WARNING: closed ${CLOSED_SECONDS}s, longer than the ${MAX_CLOSED_SECONDS}s authorized budget"
say "site reopened after ${CLOSED_SECONDS}s. LIMIT: PHP OPcache may serve old bytecode until its revalidation interval passes (see php_facts.sh output); it cannot be observed from here."
say "DEPLOY_VERIFIED"
