# LOCAL ONLY (owner machine). Authenticates both archives by full SHA-256 (pinned in approved.env) BEFORE extraction, extracts each into its own clean private directory, builds the lists.
# Usage: DL=<folder with the two archives> bash local_prep.sh      -> writes ./prep.env (source it afterwards)
set -euo pipefail
: "${DL:?set DL to the folder that holds the two archives}"
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
declare -A P=()
while IFS= read -r l; do [[ $l =~ ^([A-Z_]+)=([A-Za-z0-9._/-]+)$ ]] || { echo "malformed approved.env"; exit 1; }; P[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}; done < "$HERE/approved.env"
BASE_TGZ="$DL/${P[BASE_TGZ_NAME]}"; ISO_TGZ="$DL/${P[ISO_TGZ_NAME]}"; BASE_REL=${P[BASE_REL]}; REL=${P[ISO_REL]}; ISO_SHA=${P[ISO_SHA]}
printf '%s  %s\n' "${P[BASE_SHA]}" "$BASE_TGZ" | sha256sum -c -      # authenticate first
printf '%s  %s\n' "$ISO_SHA"       "$ISO_TGZ"  | sha256sum -c -
W=$(mktemp -d "${TMPDIR:-/tmp}/nepse-rc3.XXXXXXXX"); chmod 700 "$W"; [ -z "$(ls -A "$W")" ] || { echo "work dir not empty"; exit 1; }
extract() {   # $1 archive  $2 label  $3 expected single top-level folder
  mkdir "$W/$2"; tar -tzf "$1" > "$W/$2.names"
  if grep -qE '(^/|(^|/)\.\.(/|$))' "$W/$2.names"; then echo "$2: unsafe entry names"; exit 1; fi
  [ -z "$(tar -tvzf "$1" | grep -v '^[-d]' || true)" ] || { echo "$2: links or special files"; exit 1; }
  [ "$(cut -d/ -f1 "$W/$2.names" | LC_ALL=C sort -u)" = "$3" ] || { echo "$2: unexpected top-level folder"; exit 1; }
  tar -xzf "$1" -C "$W/$2" --no-same-owner
  ( cd "$W/$2/$3" && sha256sum -c --quiet SHA256SUMS \
    && find . -type f | sed 's|^\./||' | LC_ALL=C sort > "$W/$2.found" \
    && { awk '{print $2}' SHA256SUMS; echo SHA256SUMS; } | LC_ALL=C sort > "$W/$2.listed" && cmp "$W/$2.found" "$W/$2.listed" )   # exactly the listed files
}
extract "$BASE_TGZ" base "$BASE_REL"; extract "$ISO_TGZ" iso "$REL"
BASE="$W/base/$BASE_REL"; ISO="$W/iso/$REL"
CHG="api.php desk.html engine.php engine_pos.php index.php lib.php notify.php scan.php update.php users.php"
UNCH=".htaccess apple-touch-icon.png dq.php favicon-32.png icon-192.png icon-512.png icon-maskable-512.png manifest.json offline.html sw.js"
pick() { local s=$1 n l; shift; for n in "$@"; do l=$(awk -v n="$n" '$2==n' "$s"); [ "$(printf '%s\n' "$l" | grep -c .)" = 1 ] || { echo "pick: $n not exactly once in $s" >&2; return 1; }; printf '%s\n' "$l"; done; }
pick "$BASE/SHA256SUMS" $CHG  > "$W/old-ten.sha256";      pick "$ISO/SHA256SUMS" $CHG  > "$W/new-ten.sha256"
pick "$BASE/SHA256SUMS" $UNCH > "$W/unchanged-ten.sha256"; pick "$ISO/SHA256SUMS" $UNCH > "$W/iso-unchanged-ten.sha256"
cmp "$W/unchanged-ten.sha256" "$W/iso-unchanged-ten.sha256"        # the ten "unchanged" files really are identical in baseline and ISO1
cp "$BASE/SHA256SUMS" "$W/baseline-all.sha256"; [ "$(wc -l < "$W/baseline-all.sha256")" = 20 ]
[ "$(awk 'NR==FNR{o[$2]=$1;next} o[$2]==$1{bad++} END{print bad+0}' "$W/old-ten.sha256" "$W/new-ten.sha256")" = 0 ] || { echo "a 'replaced' file has the same hash as before"; exit 1; }
LINT="api.php dq.php engine.php engine_pos.php index.php lib.php notify.php scan.php update.php users.php"
{ printf 'W=%q\nREL=%q\nISO_SHA=%q\nCHG=%q\nLINT=%q\n' "$W" "$REL" "$ISO_SHA" "$CHG" "$LINT"
  printf 'OLD_TEN=%q\nNEW_TEN=%q\nUNCH_TEN=%q\nBASE_ALL=%q\n' "$(cat "$W/old-ten.sha256")" "$(cat "$W/new-ten.sha256")" "$(cat "$W/unchanged-ten.sha256")" "$(cat "$W/baseline-all.sha256")"; } > ./prep.env
echo "PREP_OK: archives authenticated, extracted into $W, lists built; now:  . ./prep.env"
