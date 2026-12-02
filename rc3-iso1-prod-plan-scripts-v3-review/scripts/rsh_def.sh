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
# REMOTE RECEIVER (fixed text, contains no single quote; sent as the ssh command, NOT as part of the payload).
# The payload arrives on stdin into a private 0700 temp dir; its length and SHA-256 were announced OUT OF BAND as command-line arguments (N, H).
# Anything but exactly N bytes with digest H (EOF, disconnect, truncation, extra bytes, mismatch, write failure) exits BEFORE any payload byte is interpreted.
# The payload is never passed to eval or to a pipe-fed shell: it is run only as a file, after verification, with stdin closed (/dev/null).
RSH_BOOT='N=$1; H=$2
case $N in ""|*[!0-9]*) echo "rsh-remote: bad length argument: NOTHING EXECUTED"; exit 90;; esac
[ ${#N} -le 7 ] && [ "$N" -ge 1 ] && [ "$N" -le 4194304 ] || { echo "rsh-remote: length out of range: NOTHING EXECUTED"; exit 90; }
case $H in *[!0-9a-f]*) echo "rsh-remote: bad digest argument: NOTHING EXECUTED"; exit 90;; esac
[ ${#H} -eq 64 ] || { echo "rsh-remote: bad digest length: NOTHING EXECUTED"; exit 90; }
umask 077
D=$(mktemp -d "${TMPDIR:-/tmp}/ndrsh.XXXXXXXX") || { echo "rsh-remote: cannot create a private temp dir: NOTHING EXECUTED"; exit 91; }
trap "rm -rf \"$D\"" EXIT
trap "" HUP PIPE
timeout 300 head -c $((N+1)) > "$D/p" || { echo "rsh-remote: payload receive failed or timed out: NOTHING EXECUTED"; exit 94; }
S=$(wc -c < "$D/p" | tr -d " ")
[ "$S" = "$N" ] || { echo "rsh-remote: received $S bytes, announced $N: NOTHING EXECUTED"; exit 92; }
G=$(sha256sum < "$D/p" | cut -d" " -f1)
[ "$G" = "$H" ] || { echo "rsh-remote: SHA-256 of the payload does not match the announced digest: NOTHING EXECUTED"; exit 93; }
chmod 400 "$D/p" || { echo "rsh-remote: cannot lock the payload file: NOTHING EXECUTED"; exit 95; }
G=$(sha256sum < "$D/p" | cut -d" " -f1)
[ "$G" = "$H" ] || { echo "rsh-remote: payload changed after verification: NOTHING EXECUTED"; exit 93; }
bash "$D/p" < /dev/null
exit $?'
rsh() {   # usage: rsh script.sh VAR1 VAR2 ...   (named LOCAL variables are sent with safe quoting; approved.env pins are always sent and cannot be overridden)
  local name=$1 v line pre P N H cmd
  shift
  [ "${PLAN_LOADED:-0}" = 1 ] || { echo "rsh: run plan_load first"; return 1; }
  case "$name" in *.sh) ;; *) echo "rsh: not a script"; return 1;; esac
  [ -n "${PLAN_TXT[$name]+x}" ] || { echo "rsh: '$name' is not in the verified inventory"; return 1; }
  pre=$PLAN_APPROVED
  for v in "$@"; do
    [[ $v =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "rsh: bad variable name"; return 1; }
    case "$v" in APPROVED_*|PLAN_*|MIN_DRAIN_SECONDS|BASE_SHA|ISO_SHA) echo "rsh: '$v' is pinned by approved.env and cannot be passed"; return 1;; esac
    printf -v line '%s=%q\n' "$v" "${!v-}"; pre+=$line
  done
  # The complete payload (pins + variables + common.sh + the one verified script) is built in memory, measured and hashed HERE; the length and digest travel in the ssh command line,
  # the bytes travel on stdin. The remote side executes nothing unless both match exactly (see RSH_BOOT).
  P=$(printf '%s' "$pre"; printf '%s\n' "${PLAN_TXT[common.sh]}"; printf '%s\n' "${PLAN_TXT[$name]}"; printf x) || return 1; P=${P%x}
  N=$(printf '%s' "$P" | wc -c | tr -d ' '); H=$(printf '%s' "$P" | sha256sum | cut -d' ' -f1)
  [[ $N =~ ^[1-9][0-9]{0,6}$ ]] && [ "$N" -le 4194304 ] && [[ $H =~ ^[0-9a-f]{64}$ ]] || { echo "rsh: payload length/digest could not be established"; return 1; }
  cmd="bash -c '$RSH_BOOT' ndrsh $N $H"
  printf '%s' "$P" | "${SSH[@]}" "$cmd"
  return "${PIPESTATUS[1]}"
}
