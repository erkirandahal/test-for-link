#!/bin/bash
# Proves the new tests have teeth: each MUTATION weakens ONE guard in a scratch copy of the bundle; the named test group must then FAIL (at least one failed check).
# Usage: mutation_check.sh   (sandbox only; uses SRC_OVERRIDE so the real bundle is never modified)
T=/home/claude/rc3/v2; M=$T/work/mut_bundle; rc=0
mut() {   # mut "<id>" "<file>" "<python replace: old>" "<new>" "<test script>" "<what it weakens>"
  rm -rf $M; cp -r $T/bundle $M
  python3 - "$M/$2" "$3" "$4" <<'PY' || { echo "MUTATION $1: pattern not found (mutation not applied)"; rc=1; return; }
import sys; p,old,new=sys.argv[1:4]; s=open(p).read()
if old not in s: sys.exit(1)
open(p,'w').write(s.replace(old,new,1))
PY
  out=$(SRC_OVERRIDE=$M bash $T/tests/$5 2>&1); r=$(printf '%s\n' "$out" | sed -n 's/^RESULT: //p')
  if printf '%s' "$r" | grep -qE ' 0 failed'; then echo "MUTATION $1 SURVIVED (tests did not notice): $6   [$r]"; rc=1; else echo "MUTATION $1 caught: $6   [$r]"; fi
}
mut M1 rsh_def.sh '[ "$S" = "$N" ] ||' 'true ||' t90_transport.sh "receiver no longer checks the byte count"
mut M2 rsh_def.sh '[ "$G" = "$H" ] || { echo "rsh-remote: SHA-256 of the payload' 'true || { echo "rsh-remote: SHA-256 of the payload' t90_transport.sh "receiver no longer checks the SHA-256"
mut M4 rsh_def.sh 'bash "$D/p" < /dev/null' 'bash < "$D/p"' t90_transport.sh "payload fed through stdin instead of run as a locked file"
mut M5 readiness.sh '[ -s "$EXPECTED_SYMBOLS_FILE" ] || fail' 'true || fail' t70_readiness.sh "empty expected-symbols file accepted"
mut M6 readiness.sh '[ -z "$dup" ] || fail' 'true || fail' t70_readiness.sh "duplicate symbols accepted"
mut M7 readiness.sh '[ -z "$(tail -c 1 "$EXPECTED_SYMBOLS_FILE")" ] || fail' 'true || fail' t70_readiness.sh "unterminated final line accepted"
mut M8 inspect_config.sh '  exit 1
fi
say "syntax (php -l: compile only' '  true
fi
say "syntax (php -l: compile only' t60_config.sh "lint failure no longer stops the inspection"
mut M9 cfg_facts.php '  $cnt[$name] = ($cnt[$name] ?? 0) + 1;' '' t60_config.sh "duplicate definitions are no longer counted (silently one value wins)"
mut M10 cfg_facts.php 'if ($ambi) exit(4);' '' t60_config.sh "ambiguity no longer fails the inspection"
mut M11 common.sh '  num_in DRAIN_SECONDS 1 1800; num_in MAX_CLOSED_SECONDS 1 3600' '  true' t91_limits.sh "DRAIN_SECONDS / MAX_CLOSED_SECONDS no longer bounded"
mut M12 common.sh '[[ $now =~ ^[1-9][0-9]{9}$ ]] || die' 'true || die' t91_limits.sh "implausible clock accepted by the time gate"
mut M13 common.sh '{ [ -n "$L" ] && [ "$L" != UNVERIFIED ]; } || die' 'true || die' t91_limits.sh "UNVERIFIED web lifetime accepted"
mut M14 common.sh '  [ "$DRAIN_SECONDS" -ge "$need" ] || die' '  true || die' t91_limits.sh "drain shorter than lifetime+margin accepted"
mut M15 cron_classify.sh 'say "ALL_PRODUCTION_CALLERS_ACCOUNTED: NO' 'say "ALL_PRODUCTION_CALLERS_ACCOUNTED: YES' t80_misc.sh "report claims all callers are accounted for"
rm -rf $M; exit $rc
