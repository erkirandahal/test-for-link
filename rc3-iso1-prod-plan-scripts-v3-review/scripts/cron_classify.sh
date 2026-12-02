# READ-ONLY. SCOPE: the current account's crontab only (NOT all production callers). Reports recognized, unclassified and unrelated cron entries SEPARATELY, using a fixed vocabulary only.
# NEVER printed: raw cron lines, schedules, tokens, URLs, wrapper paths, recipient addresses, MAILTO. Printed: job number, target, caller type, auth class, PHP binary path + version, flags.
# Discovery: the command itself, plus wrapper scripts it names (absolute, ~/ or $HOME/ paths; up to 3 levels, 8 files, 64 KiB each). Needs: APP [WINDOW_MIN=30]
set -u -o pipefail; set -f
: "${APP:?}"; WINDOW_MIN=${WINDOW_MIN:-30}; case "$WINDOW_MIN" in ''|*[!0-9]*) WINDOW_MIN=30;; esac
ident_app
HOMEV=$HOMEC
tab=$(crontab -l 2>/dev/null) || { say "crontab: none or unreadable (cannot report scheduled callers: NOT a pass)"; exit 3; }
host=$(basename "$(dirname "$APP")")
now=$(date +%s); declare -a WM=() WH=() WD=() WO=() WW=()
for ((k=0; k<=WINDOW_MIN; k++)); do read -r a b c d e < <(date -d "@$((now + 60*k))" '+%-M %-H %-d %-m %w'); WM[k]=$a; WH[k]=$b; WD[k]=$c; WO[k]=$d; WW[k]=$e; done
fmatch() {   # $1 field spec, $2 value, $3 min, $4 max -> 0 match, 1 no match, 2 unknown
  local spec=$1 v=$2 lo=$3 hi=$4 part r s a b; local IFS=,
  for part in $spec; do
    case "$part" in
      '*') return 0;;
      '*/'[0-9]*) s=${part#*/}; [ "$s" -gt 0 ] && [ $(( (v - lo) % s )) -eq 0 ] && return 0;;
      [0-9]*-[0-9]*/[0-9]*) r=${part%/*}; s=${part#*/}; a=${r%-*}; b=${r#*-}; [ "$v" -ge "$a" ] && [ "$v" -le "$b" ] && [ "$s" -gt 0 ] && [ $(( (v - a) % s )) -eq 0 ] && return 0;;
      [0-9]*-[0-9]*) a=${part%-*}; b=${part#*-}; [ "$v" -ge "$a" ] && [ "$v" -le "$b" ] && return 0;;
      [0-9]*) case "$part" in *[!0-9]*) return 2;; esac; [ "$part" -eq "$v" ] && return 0; { [ "$hi" = 6 ] && [ "$part" = 7 ] && [ "$v" = 0 ]; } && return 0;;
      *) return 2;;
    esac
  done
  return 1
}
fires() {   # $1..$5 schedule fields -> yes|no|unknown over the next WINDOW_MIN minutes (server time)
  local k r1 r2 r3 r4 r5 any_unknown=0 dm dw
  for ((k=0; k<=WINDOW_MIN; k++)); do
    fmatch "$1" "${WM[k]}" 0 59; r1=$?; fmatch "$2" "${WH[k]}" 0 23; r2=$?; fmatch "$4" "${WO[k]}" 1 12; r4=$?
    fmatch "$3" "${WD[k]}" 1 31; r3=$?; fmatch "$5" "${WW[k]}" 0 6; r5=$?
    if [ $r1 = 2 ] || [ $r2 = 2 ] || [ $r3 = 2 ] || [ $r4 = 2 ] || [ $r5 = 2 ]; then any_unknown=1; continue; fi
    [ $r1 = 0 ] && [ $r2 = 0 ] && [ $r4 = 0 ] || continue
    if [ "$3" != '*' ] && [ "$5" != '*' ]; then { [ $r3 = 0 ] || [ $r5 = 0 ]; } && { echo yes; return; }; else [ $r3 = 0 ] && [ $r5 = 0 ] && { echo yes; return; }; fi
  done
  [ $any_unknown = 1 ] && echo unknown || echo no
}
pathtoks() { printf '%s\n' "$1" | tr ' \t;|&()<>"'"'"'=' '\n' | grep -E '^(/|~/|\$HOME/|\$\{HOME\}/)' | sed -e "s|^~/|$HOMEV/|" -e "s|^\\\$HOME/|$HOMEV/|" -e "s|^\\\${HOME}/|$HOMEV/|" | grep -E '^/[A-Za-z0-9._/-]+$' || true; }
n=0; rec=0; unc=0; rel0=0; crontz=no
echo "$tab" | grep -qE '^[[:space:]]*CRON_TZ=' && crontz=yes
while IFS= read -r line; do
  case "$line" in ''|'#'*|[[:space:]]'#'*) continue;; esac
  case "$line" in [A-Za-z_]*=*) continue;; esac
  n=$((n+1))
  if [ "${line:0:1}" = '@' ]; then read -r s1 cmd <<< "$line"; sched="@ @ @ @ @"; sp=special; else read -r s1 s2 s3 s4 s5 cmd <<< "$line"; sched="$s1 $s2 $s3 $s4 $s5"; sp=std; fi
  src=$cmd; reasons=""; seen=" "; depth=0; files=0; todo=$(pathtoks "$cmd")
  while [ -n "$todo" ] && [ $depth -lt 3 ]; do
    next=""
    while IFS= read -r p; do
      [ -n "$p" ] || continue; case "$seen" in *" $p "*) continue;; esac; seen="$seen$p "
      case "$p" in *.php|"$APP"/*) continue;; esac
      if [ -f "$p" ] && [ ! -L "$p" ]; then
        if [ ! -r "$p" ] || [ "$(stat -c %s -- "$p")" -gt 65536 ]; then case "$p" in "$HOMEV"/*) reasons="$reasons unreadable-or-large-wrapper";; esac; continue; fi
        files=$((files+1)); [ $files -le 8 ] || { reasons="$reasons wrapper-limit"; break; }
        c=$(head -c 65536 -- "$p" | tr '\0' ' '); src="$src
$c"; next="$next
$(pathtoks "$c")"
      elif [ -L "$p" ]; then case "$p" in "$HOMEV"/*) reasons="$reasons symlinked-wrapper";; esac
      fi
    done <<< "$todo"
    todo=$next; depth=$((depth+1))
  done
  [ -z "$(printf '%s' "$todo" | tr -d '\n')" ] || reasons="$reasons wrapper-depth-exceeded"
  printf '%s' "$cmd" | grep -qE '\$[A-Za-z_{(]' && { printf '%s' "$cmd" | sed -e 's/\$HOME//g' -e 's/\${HOME}//g' | grep -qE '\$[A-Za-z_{(]' && reasons="$reasons unresolvable-expansion"; }
  printf '%s' "$cmd" | grep -qE '(^|[ ;|&])(eval|source|\.)[ ]|(bash|sh|zsh) +-c' && reasons="$reasons inline-shell"
  related=no; tgt=other
  if printf '%s' "$src" | grep -qE "$APP|scan\.php|update\.php|api\.php|$host"; then related=yes; fi
  printf '%s' "$src" | grep -q 'scan\.php' && tgt=scan; { [ $tgt = other ] && printf '%s' "$src" | grep -q 'update\.php'; } && tgt=update; { [ $tgt = other ] && printf '%s' "$src" | grep -q 'api\.php'; } && tgt=api
  if [ $related = yes ] && [ -z "$(printf '%s' "$reasons" | tr -d ' ')" ]; then
    rec=$((rec+1))
    if printf '%s' "$src" | grep -qiE 'curl|wget|https?://'; then typ=http; else typ=cli; fi
    [ "$files" = 0 ] || typ="$typ(via-wrapper)"
    auth=n/a; case "$typ" in http*) if printf '%s' "$src" | grep -qE '[?&]t='; then auth="QUERY-STRING-token(incompatible-with-ISO1)"; elif printf '%s' "$src" | grep -qiE 'x-nepse-token'; then auth="header(compatible)"; else auth="none-detected"; fi;; esac
    bin=""; for tok in $(printf '%s' "$src" | tr ' \t\n;|&()<>"=' '\n\n\n\n\n\n\n\n\n\n\n'); do case "$tok" in */php|*/php[0-9.]*|php|php[0-9.]*) if printf '%s' "$tok" | grep -qE '^(/[A-Za-z0-9._/-]+|php[0-9.]*)$'; then bin=$tok; break; fi;; esac; done
    ver="not-identified"
    if [ -n "$bin" ] && [ "${typ%%(*}" = cli ]; then
      case "$bin" in /*) if [ -x "$bin" ] && [ "$(stat -c %u -- "$bin" 2>/dev/null)" = 0 ]; then ver=$("$bin" -v 2>/dev/null | head -1 | awk '{print $1" "$2}'); [ -n "$ver" ] || ver="not-runnable"; else ver="not-run(not-root-owned-or-not-executable)"; fi;; *) ver="relative-name(not-run)";; esac
    fi
    redir=no; case "$cmd" in *'>'*|*'| '*) redir=yes;; esac
    if [ "$sp" = std ] && [ "$crontz" = no ]; then fw=$(fires "$s1" "$s2" "$s3" "$s4" "$s5"); else fw=unknown; fi
    echo "RECOGNIZED job $n: target=$tgt caller=$typ auth=$auth php=${bin:-n/a} ($ver) output-redirected=$redir fires-in-next-${WINDOW_MIN}min=$fw"
  elif [ -n "$(printf '%s' "$reasons" | tr -d ' ')" ]; then
    unc=$((unc+1)); echo "UNCLASSIFIED job $n: reasons=$(printf '%s' "$reasons" | xargs -n1 | sort -u | tr '\n' ',' | sed 's/,$//') (not analysed further; review by hand)"
  else rel0=$((rel0+1)); fi
done <<< "$tab"
say "entries examined=$n recognized=$rec unclassified=$unc not-related=$rel0 cron-tz-set=$crontz (server clock used for fires-in-window)"
say "SCOPE: this report covers ONLY the output of 'crontab -l' for the account that ran it. It cannot see: cPanel cron entries of other accounts or users, root/system cron (/etc/cron*, /etc/crontab), systemd timers, hosting-provider or CDN schedulers, uptime/monitoring services, external HTTP clients, webhooks, browsers or bookmarks, or any caller that is not a cron entry of this account."
if [ "$unc" = 0 ]; then say "CURRENT_ACCOUNT_CRONTAB_CLASSIFICATION_COMPLETE (this account's crontab only; every entry was classified or judged not related)"; else say "CURRENT_ACCOUNT_CRONTAB_CLASSIFICATION_INCOMPLETE: $unc entr(y/ies) could not be classified; this is NOT a pass"; fi
say "ALL_PRODUCTION_CALLERS_ACCOUNTED: NO (never established by this script; the owner checklist in the runbook, gate G7, must be completed before any token migration is approved)"
