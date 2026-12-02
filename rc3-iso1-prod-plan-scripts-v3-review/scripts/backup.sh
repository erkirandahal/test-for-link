# WRITES only inside $BK(.incomplete) and CLOSES THE SITE for the duration of the copy (needs separate authorization 1). Needs: APP BK BASE_ALL DRAIN_SECONDS [MAX_CLOSED_SECONDS]
# Consistency claim: CONTENT-CONSISTENT and QUIESCED-BY-RENAME (the whole application folder is renamed away atomically, so no NEW web request or cron/CLI start can reach it; processes this account
# can observe are waited for; in-flight WEB requests are covered only by the pinned verified request lifetime + margin, NOT by observation; hash manifests before and after the tar must be identical). It is NOT a filesystem point-in-time snapshot (no LVM/ZFS/btrfs available to an unprivileged account).
set -euo pipefail; umask 077
: "${APP:?}" "${BK:?}" "${BASE_ALL:?}" "${DRAIN_SECONDS:?}"; MAX_CLOSED_SECONDS=${MAX_CLOSED_SECONDS:-600}
limits_check   # bounds every number BEFORE arithmetic and refuses an unverified web-request drain model
ident_app; web_static_check "$APP"; ident_bkroot create; ident_bk new
time_gate "$CLOSED_BUDGET"
WORK=$BK.incomplete; CL=$WORK/closed; CLOSED_NOW=0
lock_acquire "$BKROOT/.deploy.lock"
mkdir -m 700 -- "$WORK"; LOG=$WORK/backup.log; JOURNAL=$WORK/journal; : > "$LOG"; : > "$JOURNAL"
on_exit() {
  local rc=$?; trap - EXIT INT TERM
  if [ "$CLOSED_NOW" = 1 ]; then
    if gate_open "$CL"; then CLOSED_NOW=0; say "site reopened (nothing in the application was modified by the backup)"; else say "SITE REMAINS CLOSED. Recover with reopen.sh (needs authorization)."; fi
  fi
  [ "$CLOSED_NOW" = 1 ] || lock_release
  [ "$rc" = 0 ] || say "BACKUP_INCOMPLETE: $WORK is NOT a verified backup and is never accepted by stage/deploy/rollback"
  exit "$rc"
}
trap on_exit EXIT; trap 'exit 130' INT TERM
printf '%s\n' "$BASE_ALL" > "$WORK/baseline-all.sha256"
( cd "$APP" && sha256sum -c --quiet "$WORK/baseline-all.sha256" >/dev/null 2>&1 ) || die "production does not equal the authenticated baseline (checked while open; nothing changed)"
manifest "$APP" > /dev/null || die "strict tree scan failed while open (nothing changed)"
say "pre-checks passed; closing the site now (atomic rename) at $(date -u +%H:%M:%SZ)"
gate_close "$CL"; CLOSED_NOW=1; T0=$SECONDS
drain "$CL" || die "observable processes did not drain; backup not taken"
say "drain wait finished (see DRAIN_MODEL above: web requests are covered by the pinned lifetime + margin, not observed); taking manifests"
( cd "$CL" && sha256sum -c --quiet "$WORK/baseline-all.sha256" >/dev/null 2>&1 ) || die "closed tree does not equal the baseline"
manifest "$CL" > "$WORK/tree-before.tsv"; modes "$CL" > "$WORK/modes-before.tsv"
mkdir -- "$WORK/app-before"; while read -r _ n; do cp -p -- "$CL/$n" "$WORK/app-before/$n"; done < "$WORK/baseline-all.sha256"
( cd "$WORK/app-before" && sha256sum -c --quiet "$WORK/baseline-all.sha256" >/dev/null 2>&1 ) || die "app-before copy differs from the baseline"
cp -p -- "$CL/config.php" "$WORK/config.php.pre"; cp -p -- "$CL/.user.ini" "$WORK/user.ini.pre"
rc=0; tar -C "$CL" --numeric-owner -czf "$WORK/site-full.tgz" -- . 2> "$WORK/tar.err" || rc=$?
{ [ "$rc" = 0 ] && [ ! -s "$WORK/tar.err" ]; } || die "tar exit $rc or warnings in tar.err: backup NOT valid"
manifest "$CL" > "$WORK/tree-after.tsv"; modes "$CL" > "$WORK/modes-after.tsv"
cmp -s "$WORK/tree-before.tsv" "$WORK/tree-after.tsv" || { say "INCONSISTENT: files changed during the backup:"; cls "$WORK/tree-before.tsv" "$WORK/tree-after.tsv"; die "backup is not content-consistent"; }
cmp -s "$WORK/modes-before.tsv" "$WORK/modes-after.tsv" || die "permissions/owners/types changed during the backup"
cmp -s -- "$CL/config.php" "$WORK/config.php.pre" && cmp -s -- "$CL/.user.ini" "$WORK/user.ini.pre" || die "config.php or .user.ini changed during the backup"
APP_DEVINO_CL=$(stat -c %d:%i -- "$CL"); [ "$APP_DEVINO_CL" = "$APP_DEVINO" ] || die "closed tree identity differs"
CLOSED_SECONDS=$((SECONDS - T0))
gate_open "$CL" || die "could not reopen the site"; CLOSED_NOW=0
say "site reopened after ${CLOSED_SECONDS}s closed"
[ "$CLOSED_SECONDS" -le "$MAX_CLOSED_SECONDS" ] || say "WARNING: the site was closed ${CLOSED_SECONDS}s, longer than the ${MAX_CLOSED_SECONDS}s authorized budget"
# ---- verification of the archive itself (site is open again; these read only the archive and the sealed manifests) ----
gzip -t "$WORK/site-full.tgz"
[ -z "$(tar -tvzf "$WORK/site-full.tgz" | grep -v '^[-d]' || true)" ] || die "archive holds links or special files"
[ "$(tar -tzf "$WORK/site-full.tgz" | grep -vc '/$')" = "$(wc -l < "$WORK/tree-before.tsv")" ] || die "archive file count differs from the hashed tree"
mkdir -m 700 -- "$WORK/verify"; tar -xzf "$WORK/site-full.tgz" -C "$WORK/verify" --no-same-owner -p
manifest "$WORK/verify" > "$WORK/tree-restore.tsv"
cmp -s "$WORK/tree-before.tsv" "$WORK/tree-restore.tsv" || { say "RESTORE REHEARSAL MISMATCH:"; cls "$WORK/tree-before.tsv" "$WORK/tree-restore.tsv"; die "restore rehearsal failed"; }
modes "$WORK/verify" > "$WORK/modes-restore.tsv"
cmp -s "$WORK/modes-before.tsv" "$WORK/modes-restore.tsv" || die "restore rehearsal: permissions/owners/types differ from the live tree"
rm -rf --one-file-system -- "$WORK/verify" "$WORK/tree-after.tsv" "$WORK/modes-after.tsv" "$WORK/modes-restore.tsv" "$WORK/tree-restore.tsv"   # scratch copy held config.php
# ---- bind and seal ----
( cd "$WORK" && sha256sum site-full.tgz > site-full.sha256 )
{ printf 'SCHEMA=2\nACCOUNT=%s\nUID=%s\nHOST=%s\nAPP=%s\nAPP_DEVINO=%s\nBKROOT=%s\nBK=%s\nSTAMP=%s\nBASE_ALL_SHA=%s\nCREATED=%s\n' \
    "$ACCT" "$UIDN" "$(hostname)" "$APP" "$APP_DEVINO" "$BKROOT" "$BK" "$STAMP" "$(hash_of "$WORK/baseline-all.sha256")" "$(date -u +%Y%m%dT%H%M%SZ)"
  printf 'CONSISTENCY=content-consistent+quiesced-by-atomic-rename (NOT a filesystem snapshot)\nCLOSED_SECONDS=%s\n' "$CLOSED_SECONDS"; } > "$WORK/BINDING"
( cd "$WORK" && sha256sum BINDING baseline-all.sha256 tree-before.tsv modes-before.tsv site-full.sha256 site-full.tgz config.php.pre user.ini.pre app-before/* > SEAL.sha256 \
  && chmod 400 BINDING baseline-all.sha256 tree-before.tsv modes-before.tsv site-full.sha256 site-full.tgz config.php.pre user.ini.pre app-before/* SEAL.sha256 )
SEAL_SHA=$(hash_of "$WORK/SEAL.sha256")
[ ! -e "$CL" ] || die "closed tree still present"
jlog "BACKUP_SEALED seal=$SEAL_SHA"; LOG=""
mv -T -- "$WORK" "$BK"          # publishing: only now does the name $BK exist
lock_release; trap - EXIT INT TERM
say "BACKUP_VERIFIED files=$(wc -l < "$BK/tree-before.tsv") closed_seconds=$CLOSED_SECONDS consistency=content-consistent+quiesced (NOT a filesystem point-in-time snapshot) archive_sha256=$(cut -d' ' -f1 "$BK/site-full.sha256")"
say "SEAL_SHA=$SEAL_SHA   <- record this; stage/deploy/rollback require it"
