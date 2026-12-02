#!/bin/bash
# Runs every sandbox test group and the mutation check, saving each group's COMPLETE output. Sandbox only (users ndta/ndtb, synthetic trees). Usage: run_all.sh <output dir>
T=/home/claude/rc3/v2; O=${1:?output dir}; mkdir -p "$O"; : > "$O/SUMMARY.txt"
for t in t00_happy t10_identity t20_interrupt t30_datachange t40_deploy t50_integrity t60_config t70_readiness t80_misc t90_transport t91_limits; do
  bash $T/tests/$t.sh > "$O/$t.txt" 2>&1; printf '%-16s %s\n' "$t" "$(grep -E '^RESULT' "$O/$t.txt" | tail -1)" >> "$O/SUMMARY.txt"
done
bash $T/tests/mutation_check.sh > "$O/mutation_check.txt" 2>&1; printf '%-16s %s\n' mutation_check "$(grep -c ' caught' "$O/mutation_check.txt") caught, $(grep -c SURVIVED "$O/mutation_check.txt") survived" >> "$O/SUMMARY.txt"
echo ALL_DONE >> "$O/SUMMARY.txt"
