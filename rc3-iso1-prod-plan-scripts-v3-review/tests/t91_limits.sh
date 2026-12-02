. /home/claude/rc3/v2/tests/steps.sh
echo "== T91 drain model, bounded inputs and fail-closed time gate =="
setup || exit 1
M0=$(manifest_app)
untouched() { [ "$(manifest_app)" = "$M0" ] && [ -d $APP ] && [ ! -e $BK.incomplete ] && [ ! -e $BK ] && [ ! -e $BKROOT/.deploy.lock ] && [ ! -e /home/ndta/EXEC_X ]; }
reload() {   # reload KEY=VALUE ... : rewrite the TEST bundle's approved.env (VALUE '-' removes the key), re-hash, re-verify, re-load
  local kv k v; for kv in "$@"; do k=${kv%%=*}; v=${kv#*=}; grep -v "^$k=" $TB/approved.env > $TB/approved.env.n; [ "$v" = - ] || echo "$k=$v" >> $TB/approved.env.n; mv $TB/approved.env.n $TB/approved.env; done
  PLAN_ROOT_SHA=$($T/tests/make_sums.sh $TB); export PLAN_ROOT_SHA; PLANDIR=$TB; unset PLAN_LOADED; . $TB/rsh_def.sh; plan_load >/dev/null || echo "RELOAD FAILED"
}
unit() { OUT=$(as_a env "PATH=$SHIM_PATH" "FAKE_NOW=${2:-$SAT_NOON}" bash -c ". $TB/common.sh; $1" 2>&1) && RC=0 || RC=$?; }
rm -f /home/ndta/EXEC_X
chk 'grep -q "^APPROVED_WEB_LIFETIME_SECONDS=UNVERIFIED$" $SRC/approved.env && grep -q "^APPROVED_WEB_MARGIN_SECONDS=60$" $SRC/approved.env' "the shipped (production) approved.env has the web lifetime UNVERIFIED: fail closed until the owner records a verified value"
# ---- the drain model must be VERIFIED, not assumed ----
reload APPROVED_WEB_LIFETIME_SECONDS=UNVERIFIED
do_backup; bad "drain model UNVERIFIED" "backup refused while the web request lifetime is UNVERIFIED"; chk untouched "...nothing closed, no lock, no backup directory, application untouched"
SEAL_SHA=$(printf '0%.0s' $(seq 64)); LINT=x; run deploy.sh APP BK SEAL_SHA REL CHG LINT PHP PHP_EXPECT DRAIN_SECONDS MAX_CLOSED_SECONDS DRAIN_EXTRA; bad "drain model UNVERIFIED" "deploy refused while UNVERIFIED"; chk untouched "...deploy: nothing changed"
run rollback.sh APP BK SEAL_SHA CHG DRAIN_SECONDS MAX_CLOSED_SECONDS DRAIN_EXTRA TAKEOVER_STALE; bad "drain model UNVERIFIED" "rollback refused while UNVERIFIED"; chk untouched "...rollback: nothing changed"
reload APPROVED_WEB_LIFETIME_SECONDS=-; do_backup; bad "drain model UNVERIFIED" "backup refused when the lifetime key is absent altogether"; chk untouched "...absent key: nothing changed"
for v in 0 901 01 abc 9999999; do reload APPROVED_WEB_LIFETIME_SECONDS=$v; do_backup; bad "APPROVED_WEB_LIFETIME_SECONDS" "lifetime '$v' refused"; done; chk untouched "...after all bad lifetimes: nothing changed"
reload APPROVED_WEB_LIFETIME_SECONDS=1
for v in 0 601 01 abc; do reload APPROVED_WEB_MARGIN_SECONDS=$v; do_backup; bad "APPROVED_WEB_MARGIN_SECONDS" "margin '$v' refused"; done; chk untouched "...after all bad margins: nothing changed"
# ---- drain must cover lifetime + margin (and the pinned minimum) ----
reload APPROVED_WEB_LIFETIME_SECONDS=3 APPROVED_WEB_MARGIN_SECONDS=1 MIN_DRAIN_SECONDS=1
DRAIN_SECONDS=3 do_backup; bad "at least 4 is required" "DRAIN_SECONDS=3 < lifetime 3 + margin 1: refused"; chk untouched "...nothing closed"
reload MIN_DRAIN_SECONDS=5; DRAIN_SECONDS=4 do_backup; bad "at least 5 is required" "DRAIN_SECONDS below the pinned minimum: refused"; chk untouched "...nothing closed"
reload MIN_DRAIN_SECONDS=1
S0=$SECONDS; DRAIN_SECONDS=4 do_backup; E=$((SECONDS-S0)); ok BACKUP_VERIFIED "DRAIN_SECONDS=4 == lifetime + margin: accepted"; chk '[ $E -ge 4 ]' "...and the drain really waited at least DRAIN_SECONDS (elapsed ${E}s)"
chk 'printf "%s" "$OUT" | grep -qF "DRAIN_MODEL: same-account /proc sampling only (cannot prove in-flight web requests have drained)"' "output states the observation limit"
chk 'printf "%s" "$OUT" | grep -qF "pinned verified web request lifetime 3s + margin 1s <= DRAIN_SECONDS=4s"' "output states the verified lifetime and margin the drain rests on"
chk 'printf "%s" "$OUT" | grep -qF "DRAIN_DONE" && printf "%s" "$OUT" | grep -qF "NOT proof about web requests"' "the drain result is explicitly not claimed as proof about web requests"
chk '! printf "%s" "$OUT" | grep -qiE "all (web )?requests (have )?drained|proves? (that )?(all )?(web )?requests|fully drained"' "no claim that web requests are proven drained"
chk 'printf "%s" "$OUT" | grep -qE "Visible same-account web worker processes \(informational"' "visible web workers are reported as informational only"
setup >/dev/null; M0=$(manifest_app); reload APPROVED_WEB_LIFETIME_SECONDS=1 APPROVED_WEB_MARGIN_SECONDS=1
# ---- bounded numbers: refused BEFORE any arithmetic; nothing touched ----
for v in "" abc -1 -0 +5 1e3 0x10 01 0 1801 99999 1000000 99999999999999999999 9223372036854775807 18446744073709551616 "2 " " 2" "2;touch /home/ndta/EXEC_X" '$(touch /home/ndta/EXEC_X)' '`touch /home/ndta/EXEC_X`' '2
3'; do DRAIN_SECONDS=$v do_backup; chk '[ "$RC" != 0 ] && printf "%s" "$OUT" | grep -qE "DRAIN_SECONDS (must be a plain whole number|is outside)|DRAIN_SECONDS:"' "DRAIN_SECONDS='$(printf '%s' "$v" | tr '\n' '|')' refused"; done
chk untouched "...every bad DRAIN_SECONDS left the application, the lock and the backup area untouched (and no injected command ran)"
for v in 0 3601 abc 00600 -5 99999999999999999999 4294967296 "600;touch /home/ndta/EXEC_X"; do MAX_CLOSED_SECONDS=$v do_backup; bad "MAX_CLOSED_SECONDS" "MAX_CLOSED_SECONDS='$v' refused"; done
MAX_CLOSED_SECONDS=61 do_backup; bad "at least DRAIN_SECONDS + 60" "MAX_CLOSED_SECONDS below DRAIN_SECONDS+60 refused"
for v in 601 abc -1 1.5 99999999999999999999 ""; do DRAIN_EXTRA=$v do_backup; if [ -z "$v" ]; then ok BACKUP_VERIFIED "empty DRAIN_EXTRA falls back to the default 120"; rm -rf $BK; else bad "DRAIN_EXTRA" "DRAIN_EXTRA='$v' refused"; fi; done
chk untouched "...bad MAX_CLOSED_SECONDS / DRAIN_EXTRA values: nothing touched"
MAX_CLOSED_SECONDS=62 do_backup; ok BACKUP_VERIFIED "MAX_CLOSED_SECONDS = DRAIN_SECONDS + 60 accepted"; rm -rf $BK; MAX_CLOSED_SECONDS=600
# ---- the time gate fails closed on an unreadable / implausible clock ----
for v in abc 0 123 -5 1e9 99999999999999999999 99999999999 "17;id"; do FAKE_NOW=$v do_backup; bad "time gate:" "clock value '$v' => time gate refuses (fail closed)"; done; FAKE_NOW=$SAT_NOON
chk untouched "...bad clock values: nothing touched"
for a in "" abc -1 1e3 01 "1 2" 1000000 9999999 99999999999999999999 200001 "5;touch /home/ndta/EXEC_X"; do unit "time_gate '$a'"; chk '[ "$RC" != 0 ] && printf "%s" "$OUT" | grep -q "time gate:"' "time_gate '$a' (direct) refused: invalid duration"; done
unit "time_gate 0"; chk '[ "$RC" = 0 ]' "time_gate 0 on a Saturday: allowed"; unit "time_gate 3600"; chk '[ "$RC" = 0 ]' "time_gate 3600 on a Saturday noon: allowed"
unit "time_gate 60" $WED_NOON; chk '[ "$RC" != 0 ] && printf "%s" "$OUT" | grep -q "session window"' "time_gate 60 on Wednesday 12:00 NPT: refused (no override)"
chk '[ ! -e /home/ndta/EXEC_X ]' "no injected command ran in any bounds test"
# ---- static check for application code that defeats the web time limit ----
W=$T/work/wsc; rm -rf $W; as_a mkdir -p $W/sub; for f in "a.php:<?php set_time_limit(0);" "sub/b.php:<?php  ignore_user_abort(true);" "c.php:<?php set_time_limit( 0 );" "d.php:<?php ignore_user_abort( 1 );"; do printf '%s\n' "${f#*:}" | as_a bash -c "cat > $W/${f%%:*}"; done
for f in a.php sub/b.php c.php d.php; do rm -rf $W/x; as_a mkdir $W/x; as_a cp $W/$f $W/x/t.php; unit "web_static_check $W/x"; chk '[ "$RC" != 0 ] && printf "%s" "$OUT" | grep -q "defeats the PHP time limit"' "web_static_check refuses code like: $f"; done
rm -rf $W/x; as_a mkdir $W/x; printf '<?php set_time_limit(30); ignore_user_abort(false); ini_set("display_errors",0);\n' | as_a bash -c "cat > $W/x/ok.php"; unit "web_static_check $W/x"; chk '[ "$RC" = 0 ]' "web_static_check accepts a finite set_time_limit and ignore_user_abort(false)"
unit "web_static_check $APP"; chk '[ "$RC" = 0 ]' "the real baseline application code passes the static check"
as_a bash -c "echo '<?php set_time_limit(0);' > $APP/zz_unlimited.php"; do_backup; bad "defeats the PHP time limit" "backup refused when application code removes the time limit"; as_a rm -f $APP/zz_unlimited.php
chk '[ ! -e $BK.incomplete ] && [ ! -e $BKROOT/.deploy.lock ] && [ -d $APP ]' "...site stayed open, no lock, no backup directory"
# ---- preflight (read-only) shows the pinned drain model and runs the static time-limit check ----
reload APPROVED_WEB_LIFETIME_SECONDS=UNVERIFIED; run preflight.sh APP BASE_ALL; ok "WEB_DRAIN_MODEL: UNVERIFIED" "preflight reports the UNVERIFIED drain model"; ok PREFLIGHT_OK "...and still completes (it is read-only)"
reload APPROVED_WEB_LIFETIME_SECONDS=1; run preflight.sh APP BASE_ALL; ok "WEB_DRAIN_MODEL: pinned verified web request lifetime 1s + margin 1s" "preflight reports the pinned values"; ok "does not defeat the PHP time limit" "preflight runs the static time-limit check"
as_a bash -c "echo '<?php ignore_user_abort(true);' > $APP/zz2.php"; run preflight.sh APP BASE_ALL; bad "defeats the PHP time limit" "preflight refuses code that defeats the time limit"; as_a rm -f $APP/zz2.php
summary
