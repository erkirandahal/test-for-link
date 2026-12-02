. /home/claude/rc3/v2/tests/steps.sh
echo "== T70 daily-history readiness (local copy only) =="
setup || exit 1
export W REL; DT=$T/work/daily.tar
rsh export_daily.sh APP 2>/dev/null > $DT; chk '[ -s $DT ] && tar -tf $DT | grep -q "^daily/AAA.json$"' "export_daily streams a tar of data/daily"
P0=$(manifest_app)
ready() { rm -rf $W/chk; OUT=$( DAILY_TAR=$DT bash $TB/readiness.sh 2>&1 ) && RC=0 || RC=$?; }
export EXPECT_MIN_SYMBOLS=3
ready; ok "READINESS_OK" "good data: 3 symbol files checked, 0 rejected"
unset EXPECT_MIN_SYMBOLS; ready; bad "no coverage basis" "no coverage basis => hard failure"
EXPECT_MIN_SYMBOLS=4 ready; bad "expected at least 4" "fewer symbol files than expected => hard failure"
EXPECT_MIN_SYMBOLS=0 ready; bad "positive whole number" "EXPECT_MIN_SYMBOLS=0 refused"
printf 'AAA\nBBB\nZZZ\n' > $T/work/exp.txt; EXPECTED_SYMBOLS_FILE=$T/work/exp.txt ready; bad "MISSING SYMBOL FILE: ZZZ" "an expected symbol with no file => hard failure"
printf 'AAA\nbad name\n' > $T/work/exp.txt; EXPECTED_SYMBOLS_FILE=$T/work/exp.txt ready; bad "malformed entries" "malformed expected-symbols file refused"
printf 'AAA\nBBB\nCCC\n' > $T/work/exp.txt; EXPECTED_SYMBOLS_FILE=$T/work/exp.txt ready; ok "READINESS_OK" "all expected symbols present"; unset EXPECTED_SYMBOLS_FILE
# ---- v3 regression tests: the coverage basis itself must be sound ----
X=$T/work/exp.txt; unset EXPECT_MIN_SYMBOLS; export EXPECTED_SYMBOLS_FILE=$X
: > $X; ready; bad "is empty" "REGRESSION: an EMPTY expected-symbols file is refused (it used to pass with zero symbols)"
printf '\n' > $X; ready; bad "malformed entries" "a file holding only a blank line is refused"
printf '\n\n\n' > $X; ready; bad "malformed entries" "a file of only blank lines is refused (zero real symbols)"
printf 'AAA\nAAA\nBBB\n' > $X; ready; bad "duplicate symbol(s): AAA" "REGRESSION: duplicate symbols refused"
printf 'AAA\nBBB\nAAA\nCCC\n' > $X; ready; bad "duplicate symbol(s): AAA" "duplicate symbols that are not adjacent are refused"
printf 'AAA\naaa\n' > $X; ready; bad "malformed entries" "lower-case entry refused"
printf 'AAA\nBB B\n' > $X; ready; bad "malformed entries" "entry with an inner space refused"
printf 'AAA \nBBB\n' > $X; ready; bad "malformed entries" "entry with a trailing space refused"
printf 'AAA\r\nBBB\r\n' > $X; ready; bad "malformed entries" "CRLF line endings refused"
printf 'AAA\n\nBBB\n' > $X; ready; bad "malformed entries" "blank line in the middle refused"
printf 'AAA\nB\n' > $X; ready; bad "malformed entries" "1-character symbol refused (application rule is 2-12)"
printf 'AAA\nABCDEFGHIJKLM\n' > $X; ready; bad "malformed entries" "13-character symbol refused"
printf 'AAA\nA-B\n' > $X; ready; bad "malformed entries" "symbol with a punctuation character refused"
printf '../AAA\n' > $X; ready; bad "malformed entries" "path-like entry refused"
printf 'AAA\nBBB' > $X; ready; bad "does not end with a newline" "an unterminated final line is refused instead of silently skipped"
printf 'AAA\nBB\0B\n' > $X; ready; bad "NUL byte" "NUL byte in the file refused"
printf 'AAA\nBBB\nCCC\n' > $T/work/exp_real.txt; rm -f $X; ln -s $T/work/exp_real.txt $X; ready; bad "missing, a symlink or unreadable" "a symlinked expected-symbols file is refused"; rm -f $X
EXPECTED_SYMBOLS_FILE=$T/work/does_not_exist.txt ready; bad "missing, a symlink or unreadable" "a missing expected-symbols file is refused"
export EXPECTED_SYMBOLS_FILE=$X; printf 'AAA\nBBB\nCCC\n' > $X; ready; ok "expected-list=3" "control: a valid list of 3 still passes"
for z in 0 00 000 -1 +3 ' 3' 3x abc 1.5 9999999; do EXPECT_MIN_SYMBOLS=$z ready; bad "positive whole number" "EXPECT_MIN_SYMBOLS='$z' refused (zero/malformed/out-of-range coverage basis)"; done
unset EXPECTED_SYMBOLS_FILE; EXPECT_MIN_SYMBOLS= ready; bad "no coverage basis" "an EMPTY EXPECT_MIN_SYMBOLS alone is not a coverage basis"
export EXPECTED_SYMBOLS_FILE=$X; EXPECT_MIN_SYMBOLS=5 ready; bad "fewer than EXPECT_MIN_SYMBOLS=5" "a list shorter than the declared minimum is refused"
EXPECT_MIN_SYMBOLS=3 ready; ok "READINESS_OK" "list and minimum agree: passes"
unset EXPECTED_SYMBOLS_FILE EXPECT_MIN_SYMBOLS
chk '[ "$(manifest_app)" = "$P0" ]' "readiness never modified the (synthetic) production tree"
mktar() { python3 - "$@" <<'PY'
import sys, tarfile, io
out = sys.argv[1]; t = tarfile.open(out, 'w')
for spec in sys.argv[2:]:
    kind, name = spec.split(':', 1); ti = tarfile.TarInfo(name)
    if kind == 'd': ti.type = tarfile.DIRTYPE; ti.mode = 0o755; t.addfile(ti)
    elif kind == 'l': ti.type = tarfile.SYMTYPE; ti.linkname = '/etc/passwd'; t.addfile(ti)
    elif kind == 'f': data = b'{"symbol":"AAA","b":[["2026-11-01",100,105,99,104,1000]]}'; ti.size = len(data); ti.mode = 0o644; t.addfile(ti, io.BytesIO(data))
    elif kind == 'F': data = b'{"symbol":"AAA","b":[["2099-01-01",100,105,99,104,1000]]}'; ti.size = len(data); ti.mode = 0o644; t.addfile(ti, io.BytesIO(data))
    elif kind == 'J': data = b'not json'; ti.size = len(data); ti.mode = 0o644; t.addfile(ti, io.BytesIO(data))
t.close()
PY
}
export EXPECT_MIN_SYMBOLS=1
mktar $DT d:daily; ready; bad "zero files to check" "tar with an empty daily/ => zero files is a HARD FAILURE"
: > $DT; ready; bad "unreadable tar" "empty tar refused"
echo garbage > $DT; ready; bad "unreadable tar" "garbage tar refused"
mktar $DT d:daily l:daily/AAA.json; ready; bad "links or special files" "symlink member refused"
for bad_name in 'f:daily/../AAA.json' 'f:daily/a b.json' 'f:daily/sub/AAA.json' 'f:daily/aaa.json' 'f:daily/AAA.txt' 'f:/etc/AAA.json' 'f:other/AAA.json' 'f:daily/AAAAAAAAAAAAAAA.json'; do mktar $DT d:daily "$bad_name"; ready; bad "malformed or unexpected path" "malformed path refused: ${bad_name#f:}"; done
mktar $DT d:daily F:daily/AAA.json; ready; bad "REJECTED AAA" "a FUTURE-dated history is REJECTED (would be daily_history_corrupt after deploy)"; chk 'printf "%s" "$OUT" | grep -q "rejected 1"' "rejection counted"
mktar $DT d:daily J:daily/AAA.json; ready; bad "REJECTED AAA" "corrupt JSON is REJECTED"
mktar $DT d:daily f:daily/AAA.json; ready; ok "READINESS_OK" "single good file passes"
chk '[ "$(manifest_app)" = "$P0" ]' "production tree untouched by export + readiness"
# W with quote, dollar and space in its path: the temp config is generated WITHOUT interpolating the path into PHP source
WQ="/tmp/w'q\$z y"; rm -rf "$WQ"; mkdir -p "$WQ"; cp -r $W/iso "$WQ/iso"; W_SAVE=$W; W=$WQ; export W; ready; ok "READINESS_OK" "work path containing quote, dollar and space is safe"; W=$W_SAVE; export W; rm -rf "$WQ"
ln -sf $DT $T/work/daily.link; DT_SAVE=$DT; DT=$T/work/daily.link; ready; bad "missing or a symlink" "DAILY_TAR as a symlink refused"; DT=$DT_SAVE
# production side: zero files / missing dir / symlink are refused at export, before any data leaves
as_a bash -c "mkdir -p $T/work/x; rm -f $APP/data/daily/*.json"; rsh export_daily.sh APP > $T/work/o.tar 2> $T/work/e.txt; chk 'grep -q "zero files" $T/work/e.txt && [ ! -s $T/work/o.tar ]' "export refuses zero files and emits no data"
as_a bash -c "rm -rf $APP/data/daily"; rsh export_daily.sh APP > $T/work/o.tar 2> $T/work/e.txt; chk 'grep -q "missing, a symlink or unreadable" $T/work/e.txt && [ ! -s $T/work/o.tar ]' "export refuses a missing daily directory"
as_a bash -c "mkdir $APP/data/daily; ln -s /etc/passwd $APP/data/daily/AAA.json"; rsh export_daily.sh APP > $T/work/o.tar 2> $T/work/e.txt; chk 'grep -q "symlink or special" $T/work/e.txt && [ ! -s $T/work/o.tar ]' "export refuses a symlink inside daily/ and emits no data"
summary
