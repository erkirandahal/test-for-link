# SOURCE on the OWNER'S machine after setting:  PLANDIR (this folder), PLAN_ROOT_SHA (sha256 of SHA256SUMS, published out-of-band), PROD (user@host).
# Nothing is ever sent that was not (a) listed in the exact bundle inventory and (b) hash-verified from the SAME in-memory copy that is transmitted.
PLAN_EXPECT="SHA256SUMS approved.env backup.sh cfg_facts.php common.sh cron_classify.sh deploy.sh errlog.sh export_daily.sh inspect_config.sh local_prep.sh php_facts.sh preflight.sh readiness.sh reopen.sh rollback.sh rsh_def.sh stage.sh"
SSH=(ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=20 "$PROD")
plan_load() {
  local n c h found want listed sums l k v
  : "${PLANDIR:?}" "${PLAN_ROOT_SHA:?}" "${PROD:?}"
  [ -d "$PLANDIR" ] && [ ! -L "$PLANDIR" ] || { echo "plan_load: PLANDIR missing or a symlink"; return 1; }
  found=$(find "$PLANDIR" -mindepth 1 -printf '%y %f\n' | LC_ALL=C sort)
  want=$(for n in $PLAN_EXPECT; do echo "f $n"; done | LC_ALL=C sort)
  [ "$found" = "$want" ] || { echo "plan_load: the folder is not EXACTLY the expected inventory (extra, missing, non-regular or nested entries)"; return 1; }
  unset PLAN_TXT; declare -gA PLAN_TXT=()
  for n in $PLAN_EXPECT; do c=$(cat -- "$PLANDIR/$n"; printf x) || return 1; PLAN_TXT[$n]=${c%x}; done
  h=$(printf '%s' "${PLAN_TXT[SHA256SUMS]}" | sha256sum | cut -d' ' -f1)
  [ "$h" = "$PLAN_ROOT_SHA" ] || { echo "plan_load: SHA256SUMS does not match PLAN_ROOT_SHA"; return 1; }
  listed=$(printf '%s' "${PLAN_TXT[SHA256SUMS]}" | awk '{print $2}' | LC_ALL=C sort)
  want=$(for n in $PLAN_EXPECT; do [ "$n" = SHA256SUMS ] || echo "$n"; done | LC_ALL=C sort)
  [ "$listed" = "$want" ] || { echo "plan_load: SHA256SUMS does not list exactly the expected files"; return 1; }
  for n in $PLAN_EXPECT; do [ "$n" = SHA256SUMS ] && continue
    h=$(printf '%s' "${PLAN_TXT[$n]}" | sha256sum | cut -d' ' -f1)
    [ "$h" = "$(printf '%s' "${PLAN_TXT[SHA256SUMS]}" | awk -v n="$n" '$2==n{print $1}')" ] || { echo "plan_load: hash mismatch: $n"; return 1; }
  done
  PLAN_APPROVED=""
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    [[ $l =~ ^([A-Z_]+)=([A-Za-z0-9._/-]+)$ ]] || { echo "plan_load: malformed approved.env line"; return 1; }
    k=${BASH_REMATCH[1]}; v=${BASH_REMATCH[2]}; printf -v c '%s=%q\n' "$k" "$v"; PLAN_APPROVED+=$c
    printf -v "PLAN_$k" '%s' "$v"
  done <<< "${PLAN_TXT[approved.env]}"
  PLAN_LOADED=1; echo "PLAN_LOADED: $(printf '%s\n' $PLAN_EXPECT | wc -l) files verified against SHA256SUMS (root $PLAN_ROOT_SHA)"
}
rsh() {   # usage: rsh script.sh VAR1 VAR2 ...   (named LOCAL variables are sent with safe quoting; approved.env pins are always sent and cannot be overridden)
  local name=$1 v line pre; shift
  [ "${PLAN_LOADED:-0}" = 1 ] || { echo "rsh: run plan_load first"; return 1; }
  case "$name" in *.sh) ;; *) echo "rsh: not a script"; return 1;; esac
  [ -n "${PLAN_TXT[$name]+x}" ] || { echo "rsh: '$name' is not in the verified inventory"; return 1; }
  pre=$PLAN_APPROVED
  for v in "$@"; do
    [[ $v =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "rsh: bad variable name"; return 1; }
    case "$v" in APPROVED_*|PLAN_*|MIN_DRAIN_SECONDS|BASE_SHA|ISO_SHA) echo "rsh: '$v' is pinned by approved.env and cannot be passed"; return 1;; esac
    printf -v line '%s=%q\n' "$v" "${!v-}"; pre+=$line
  done
  # line 1 makes the remote shell ignore HUP/PIPE and swallow the WHOLE verified stream before running any of it (a dropped SSH link cannot truncate a script half-way)
  { printf '%s\n' 'trap "" HUP PIPE; __B=$(cat); eval "$__B"'; printf '%s' "$pre"; printf '%s\n' "${PLAN_TXT[common.sh]}"; printf '%s\n' "${PLAN_TXT[$name]}"; } | "${SSH[@]}" bash -s
}
