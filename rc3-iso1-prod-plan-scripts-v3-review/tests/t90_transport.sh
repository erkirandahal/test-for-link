. /home/claude/rc3/v2/tests/steps.sh
echo "== T90 transport integrity: the remote side executes NOTHING unless it received exactly the announced bytes with the announced SHA-256 =="
setup || exit 1
# a marker bundle: php_facts.sh is replaced by a script whose execution is unmistakable (output + a file) and which records how it was started
TBM=$T/work/tbm; rm -rf $TBM; cp -r $TB $TBM
cat > $TBM/php_facts.sh <<'XEOF'
echo "EXEC_MARKER_RAN"
touch /home/ndta/EXEC_MARK
echo "SELF_MODE=$(stat -c %a "$0") DIR_MODE=$(stat -c %a "$(dirname "$0")") STDIN_BYTES=$(cat | wc -c) SELF_NAME=$(basename "$0")"
XEOF
PLAN_ROOT_SHA=$($T/tests/make_sums.sh $TBM); export PLAN_ROOT_SHA; PLANDIR=$TBM; unset PLAN_LOADED; . $TBM/rsh_def.sh; plan_load >/dev/null || { echo "marker bundle failed to load"; exit 1; }
rm -f /home/ndta/EXEC_MARK*
leftovers() { ls -d /tmp/ndrsh.* 2>/dev/null | wc -l; }
nothing_ran() { [ ! -e /home/ndta/EXEC_MARK ] && [ ! -e /home/ndta/EXEC_MARK2 ] && ! printf '%s' "$OUT" | grep -q EXEC_MARKER_RAN; }
fault() { export SSH_FAULT="$1"; run php_facts.sh APP; unset SSH_FAULT; }
rcis() { [ "$RC" = "$1" ]; }
# ---- control: the verified payload runs, once, as a locked file in a private directory, with stdin closed, and cleans up ----
rm -f /home/ndta/EXEC_MARK; run php_facts.sh APP; ok "EXEC_MARKER_RAN" "control: a complete, correct payload executes"
chk '[ -e /home/ndta/EXEC_MARK ]' "control: the script's side effect happened"
chk 'printf "%s" "$OUT" | grep -q "SELF_MODE=400 DIR_MODE=700 STDIN_BYTES=0 SELF_NAME=p"' "control: runs from a 0400 file in a 0700 private directory with an empty stdin (not from a pipe, not via eval)"
chk '[ "$(leftovers)" = 0 ]' "control: the private temp directory is removed afterwards"
chk '! printf "%s" "$RSH_BOOT" | grep -qw eval && ! grep -qE "bash -s|\| *bash|eval \"\\\$" $TBM/rsh_def.sh' "the receiver contains no eval and no piped shell: the payload is only ever run as a verified file"
# ---- truncation / disconnect at the beginning, middle and end of the payload ----
for w in zero begin mid end; do rm -f /home/ndta/EXEC_MARK*; fault "trunc:$w"
  chk '[ "$RC" != 0 ] && printf "%s" "$OUT" | grep -q "NOTHING EXECUTED" && printf "%s" "$OUT" | grep -q "announced" && nothing_ran' "truncation at $w of the payload: refused, zero execution"
  chk '[ "$(leftovers)" = 0 ]' "truncation at $w: no temp directory left behind"
done
# ---- extra bytes ----
rm -f /home/ndta/EXEC_MARK*; fault "extra:x"; chk '[ "$RC" != 0 ] && printf "%s" "$OUT" | grep -q "received .* announced" && nothing_ran' "one extra byte after the payload: refused, zero execution"
fault "extra:"$'\n''touch /home/ndta/EXEC_MARK2'$'\n'; chk '[ "$RC" != 0 ] && nothing_ran' "an appended command line after the payload: refused, never executed"
fault "extra:$(head -c 5000 /dev/zero | tr '\0' 'x')"; chk '[ "$RC" != 0 ] && nothing_ran' "5000 extra bytes: refused, zero execution"
# ---- same length, different content (hash mismatch) at the beginning, middle and end ----
for w in begin mid end; do rm -f /home/ndta/EXEC_MARK*; fault "flip:$w"
  chk '[ "$RC" != 0 ] && printf "%s" "$OUT" | grep -q "does not match the announced digest" && nothing_ran' "one byte changed at $w (same length): SHA-256 mismatch, zero execution"
done
# ---- announced length / digest wrong or malformed ----
for f in badn:plus badn:minus badn:huge badn:zero baddigest cmdjunk; do rm -f /home/ndta/EXEC_MARK*; fault "$f"
  chk '[ "$RC" != 0 ] && printf "%s" "$OUT" | grep -q "NOTHING EXECUTED" && nothing_ran' "announced length/digest fault '$f': refused, zero execution"
done
# ---- SIGHUP (and head killed) while the payload is still arriving, at the beginning, middle and end ----
for w in begin mid end; do rm -f /home/ndta/EXEC_MARK*; fault "hup:$w"
  chk '[ "$RC" != 0 ] && nothing_ran' "SIGHUP during receipt at $w of the payload (stream then ends early): zero execution"
  chk '[ "$(leftovers)" = 0 ]' "HUP at $w: no temp directory left behind"
done
# ---- EPIPE: the receiver exits before reading anything (cannot create its private dir); the sender must stop cleanly and report failure ----
rm -f /home/ndta/EXEC_MARK*; TEST_ENV="TMPDIR=/nonexistent"; S0=$SECONDS; run php_facts.sh APP; TEST_ENV=""
chk '[ "$RC" = 91 ] && printf "%s" "$OUT" | grep -q "cannot create a private temp dir" && nothing_ran && [ $((SECONDS-S0)) -lt 30 ]' "receiver exits early (EPIPE toward the sender): rsh returns the failure promptly, zero execution"
# ---- a failing receiver step never falls through to execution ----
TEST_ENV="TMPDIR=/proc"; run php_facts.sh APP; TEST_ENV=""; chk '[ "$RC" != 0 ] && nothing_ran' "unwritable temp location: refused, zero execution"
# ---- the sender builds length+digest from the SAME in-memory bytes it sends, and still refuses what is not in the verified inventory ----
run evil.sh APP; bad "not in the verified inventory" "a script outside the verified inventory is never transmitted"
chk '[ "$(leftovers)" = 0 ]' "no temp directories remain after the whole group"
rm -f /home/ndta/EXEC_MARK*
summary
