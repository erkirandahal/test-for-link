# Writes only inside $BK (release.tgz is uploaded there by the owner beforehand). Authorization 1 scope. Needs: APP BK SEAL_SHA ISO_SHA REL CHG NEW_TEN UNCH_TEN LINT PHP
# Pass line: STAGE_VERIFIED
set -euo pipefail; umask 077
: "${APP:?}" "${BK:?}" "${SEAL_SHA:?}" "${ISO_SHA:?}" "${REL:?}" "${CHG:?}" "${NEW_TEN:?}" "${UNCH_TEN:?}" "${LINT:?}" "${PHP:?}"
ok_path "/x/$REL" && case "$REL" in */*) false;; *) true;; esac || die "REL has an unsafe form"
ident_app; ident_bkroot exist; ident_bk exist; bind_check; seal_check
php_ok || die "PHP binary is not an absolute, root-owned, executable PHP ${PHP_EXPECT:-8.2}"
[ -f "$BK/release.tgz" ] && [ ! -L "$BK/release.tgz" ] && [ "$(stat -c %u -- "$BK/release.tgz")" = "$UIDN" ] || die "release.tgz missing, a symlink, or not owned by this account"
[ ! -e "$BK/stage" ] && [ ! -e "$BK/closed" ] && [ ! -e "$BK/STAGED" ] || die "stage/closed/STAGED already exists"
lock_acquire "$BKROOT/.deploy.lock"; trap 'lock_release' EXIT
LOG=$BK/stage.log; JOURNAL=$BK/journal
[ "$(hash_of "$BK/release.tgz")" = "$ISO_SHA" ] || die "release.tgz SHA-256 differs from the pinned ISO1 hash (checked BEFORE extraction)"
tar -tzf "$BK/release.tgz" > "$BK/release.names"
if grep -qE '(^/|(^|/)\.\.(/|$))' "$BK/release.names"; then die "unsafe entry names"; fi
[ -z "$(tar -tvzf "$BK/release.tgz" | grep -v '^[-d]' || true)" ] || die "links, hardlinks or special files in the archive"
[ "$(tar -tvzf "$BK/release.tgz" | awk '{s+=$3} END{print (s<50000000)?1:0}')" = 1 ] || die "archive unpacks to more than 50 MB"
[ "$(cut -d/ -f1 "$BK/release.names" | LC_ALL=C sort -u)" = "$REL" ] || die "unexpected top-level folder"
mkdir -m 700 -- "$BK/stage"; tar -xzf "$BK/release.tgz" -C "$BK/stage" --no-same-owner
R="$BK/stage/$REL"
( cd "$R" && sha256sum -c --quiet SHA256SUMS >/dev/null 2>&1 ) || die "staged SHA256SUMS check failed"
find "$R" -type f | sed "s|^$R/||" | LC_ALL=C sort > "$BK/found.txt"
{ awk '{print $2}' "$R/SHA256SUMS"; echo SHA256SUMS; } | LC_ALL=C sort > "$BK/listed.txt"
cmp -s "$BK/found.txt" "$BK/listed.txt" || die "staged tree is not exactly the listed files"
[ -z "$(find "$R" ! -type f ! -type d -print -quit)" ] || die "non-regular entry in the stage"
( cd "$R" && printf '%s\n' "$NEW_TEN" | sha256sum -c --quiet - >/dev/null 2>&1 && printf '%s\n' "$UNCH_TEN" | sha256sum -c --quiet - >/dev/null 2>&1 ) || die "ten replaced / ten unchanged hashes do not match the stage"
# the ten "unchanged" lines must also be exactly the baseline's lines (sealed)
while IFS= read -r l; do grep -qxF -- "$l" "$BK/baseline-all.sha256" || die "an 'unchanged' file differs from the sealed baseline"; done <<< "$UNCH_TEN"
for f in $LINT; do "$PHP" -l "$R/$f" >/dev/null 2>&1 || die "LINT FAIL $f"; done
printf '%s\n' "$NEW_TEN" > "$BK/new-ten.sha256"; printf '%s\n' "$UNCH_TEN" > "$BK/unchanged-ten.sha256"
awk -v list="$CHG" 'BEGIN{n=split(list,a," ");for(i=1;i<=n;i++)w[a[i]]=1} ($2 in w)' "$BK/baseline-all.sha256" > "$BK/old-ten.sha256"
[ "$(wc -l < "$BK/old-ten.sha256")" = 10 ] && [ "$(wc -l < "$BK/new-ten.sha256")" = 10 ] || die "ten-file lists are not ten lines"
printf 'seal=%s iso=%s\n' "$SEAL_SHA" "$ISO_SHA" > "$BK/STAGED"; jlog "STAGED"
say "STAGE_VERIFIED"
