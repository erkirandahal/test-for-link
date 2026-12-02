# LOCAL ONLY. Checks a COPY of production data/daily with the authenticated ISO1 code. It never touches production and never repairs or modifies any data.
# Needs: W REL DAILY_TAR (from export_daily.sh) and ONE coverage basis: EXPECT_MIN_SYMBOLS=<n> and/or EXPECTED_SYMBOLS_FILE=<one symbol per line>. Optional PHP_LOCAL.
# HARD FAILURES: tar with anything but plain daily/*.json files, zero files, fewer than the expected symbols, missing expected symbols, a rejected file, or checked != present.
set -euo pipefail
: "${W:?}" "${REL:?}" "${DAILY_TAR:?}"; PHPL=${PHP_LOCAL:-php}
fail() { echo "READINESS_FAIL: $*"; exit 1; }
[ -n "${EXPECT_MIN_SYMBOLS:-}" ] || [ -n "${EXPECTED_SYMBOLS_FILE:-}" ] || fail "no coverage basis: set EXPECT_MIN_SYMBOLS and/or EXPECTED_SYMBOLS_FILE"
[ -z "${EXPECT_MIN_SYMBOLS:-}" ] || case "$EXPECT_MIN_SYMBOLS" in ''|*[!0-9]*|0) fail "EXPECT_MIN_SYMBOLS must be a positive whole number";; esac
case "$W" in /*) ;; *) fail "W must be absolute";; esac
[ -d "$W/iso/$REL" ] && [ ! -L "$W/iso/$REL" ] || fail "authenticated ISO1 tree not found under W"
[ -f "$DAILY_TAR" ] && [ ! -L "$DAILY_TAR" ] || fail "DAILY_TAR missing or a symlink"
C="$W/chk"; [ ! -e "$C" ] || fail "$C already exists: remove it deliberately and rerun"
mkdir -m 700 "$C" "$C/data" "$C/site"
tar -tvf "$DAILY_TAR" > "$C/list.txt" 2>/dev/null || fail "unreadable tar"
[ -n "$(awk '{print}' "$C/list.txt")" ] || fail "empty tar"
if grep -qv '^[-d]' "$C/list.txt"; then fail "tar holds links or special files"; fi
tar -tf "$DAILY_TAR" > "$C/names.txt"
if grep -vqE '^daily/?$|^daily/[A-Z0-9]{2,12}\.json$' "$C/names.txt"; then fail "tar holds a malformed or unexpected path (only daily/ and daily/<SYMBOL>.json with SYMBOL matching [A-Z0-9]{2,12}, the application's own rule, are accepted)"; fi
tar -xf "$DAILY_TAR" -C "$C/data" --no-same-owner
D="$C/data/daily"; [ -d "$D" ] && [ ! -L "$D" ] && [ -r "$D" ] || fail "daily directory missing or unreadable after extraction"
[ -z "$(find "$D" ! -type f ! -type d -print -quit)" ] && [ -z "$(find "$D" -mindepth 1 -type d -print -quit)" ] || fail "unexpected entry type after extraction"
N=$(find "$D" -type f | wc -l); [ "$N" -ge 1 ] || fail "zero files to check"
for f in "$D"/*.json; do [ -r "$f" ] || fail "unreadable file in daily/"; done
if [ -n "${EXPECT_MIN_SYMBOLS:-}" ] && [ "$N" -lt "$EXPECT_MIN_SYMBOLS" ]; then fail "only $N symbol files, expected at least $EXPECT_MIN_SYMBOLS"; fi
if [ -n "${EXPECTED_SYMBOLS_FILE:-}" ]; then
  [ -f "$EXPECTED_SYMBOLS_FILE" ] || fail "EXPECTED_SYMBOLS_FILE not found"
  grep -vqE '^[A-Z0-9]{2,12}$' "$EXPECTED_SYMBOLS_FILE" && fail "EXPECTED_SYMBOLS_FILE has a malformed line"
  miss=0; while IFS= read -r s; do [ -f "$D/$s.json" ] || { miss=$((miss+1)); [ "$miss" -gt 20 ] || echo "MISSING SYMBOL FILE: $s"; }; done < "$EXPECTED_SYMBOLS_FILE"
  [ "$miss" = 0 ] || fail "$miss expected symbol file(s) missing"
fi
for f in lib engine engine_pos users notify dq; do cp -- "$W/iso/$REL/$f.php" "$C/site/$f.php"; done
cat > "$C/site/config.php" <<'PHPEOF'
<?php
define('NEPSE_DATA', getenv('ND_CHK_DATA')); define('NEPSE_SECRET', 'x'); define('NEPSE_TOKEN', 'y'); define('NEPSE_SETUP', 'z'); define('ND_PUSH_DISABLE', true); define('ND_MAIL_DISABLE', true);
PHPEOF
cat > "$C/chk.php" <<'PHPEOF'
<?php
require $argv[1] . '/lib.php'; $bad = 0; $n = 0; $present = (int)$argv[2];
$files = scandir(NEPSE_DATA . '/daily'); foreach ($files as $fn) { if (substr($fn, -5) !== '.json') continue; $sym = substr($fn, 0, -5); $s = nd_daily_state($sym, true); $n++;
  if (($s['state'] ?? '') !== 'ok') { $bad++; echo "REJECTED $sym: " . ($s['state'] ?? '?') . ' (' . ($s['why'] ?? '') . ")\n"; } }
echo "checked $n of $present symbol files, rejected $bad\n";
if ($n === 0 || $n !== $present) { echo "READINESS_FAIL: checked count is zero or differs from the files present\n"; exit(1); }
exit($bad ? 1 : 0);
PHPEOF
ND_CHK_DATA="$C/data" "$PHPL" -d display_errors=1 "$C/chk.php" "$C/site" "$N" || fail "see lines above"
echo "READINESS_OK ($N symbol files checked, 0 rejected, coverage basis satisfied)"
