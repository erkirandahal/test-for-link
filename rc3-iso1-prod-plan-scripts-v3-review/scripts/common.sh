# --- shared helpers (sent ahead of every remote script; part of the verified bundle) ---
TAB=$(printf '\t')
if [ -z "${SAY_FD:-}" ]; then exec 9>&1; SAY_FD=9; fi   # messages go to the ORIGINAL stdout even when a command's stdout is redirected or captured
say() { printf '%s\n' "$*" >&"${SAY_FD:-1}" 2>/dev/null || true; if [ -n "${LOG:-}" ]; then printf '%s\n' "$*" >> "$LOG" 2>/dev/null || true; fi; return 0; }
die() { say "STOP: $*"; exit 1; }
jlog() { if [ -n "${JOURNAL:-}" ]; then printf '%s %s\n' "$(date -u +%Y%m%dT%H%M%SZ)" "$*" >> "$JOURNAL" 2>/dev/null || true; fi; return 0; }

# ---------- paths, identity, ownership ----------
# ident_bkroot modes: exist | create (mkdir -m 700 if absent) | peek (read-only; tolerate absence)
ok_path() { case "$1" in /*) ;; *) return 1;; esac; case "$1" in *[!A-Za-z0-9._/-]*|*//*|*/./*|*/../*|*/.|*/..|*/) return 1;; esac; return 0; }
chain_ok() {   # every component from / down to $1 must be a real directory (no symlink), owned by root or this account, not writable by group/other
  local rest p="" c o m uid; rest=${1#/}; uid=$(id -u)
  while :; do
    c=${rest%%/*}; p="$p/$c"
    if [ ! -d "$p" ] || [ -L "$p" ]; then say "path component missing, not a directory, or a symlink: $p"; return 1; fi
    read -r o m < <(stat -c '%u %a' -- "$p") || return 1
    case "$o" in 0|"$uid") ;; *) say "path component owned by another account: $p"; return 1;; esac
    if [ $(( 8#$m & 8#022 )) -ne 0 ]; then say "path component writable by group/other: $p (mode $m)"; return 1; fi
    case "$rest" in */*) rest=${rest#*/};; *) break;; esac
  done
  return 0
}
ident_app() {   # $1 = closed: the site is already closed by an earlier run (APP must NOT exist; its identity comes from the backup binding/journal)
  local uid acct home
  uid=$(id -u); acct=$(id -un)
  [ "$uid" != 0 ] || die "running as root"
  [ "$acct" = "$APPROVED_ACCOUNT" ] || die "logged in as a different account than the approved one"
  home=$(getent passwd "$acct" | cut -d: -f6); HOMEC=$(readlink -e -- "$home") || die "account home not found"
  [ "$home" = "$HOMEC" ] || die "account home is not a canonical path (symlinked component): $home"
  [ "$APP" = "$APPROVED_APP" ] || die "APP is not the exact approved production path"
  ok_path "$APP" || die "APP has an unsafe form"
  case "$APP" in "$HOMEC"/*) ;; *) die "APP is outside the account home";; esac
  APPD=$(dirname "$APP"); UIDN=$uid; ACCT=$acct
  [ "$(readlink -e -- "$APPD" || true)" = "$APPD" ] || die "parent of APP is missing or not canonical (symlink in path)"
  chain_ok "$APPD" || die "parent of APP failed the ownership/permission check"
  [ "$(stat -c %u -- "$APPD")" = "$uid" ] || die "parent of APP is not owned by this account"
  [ -w "$APPD" ] || die "parent of APP is not writable (needed for the atomic close/open rename)"
  APP_DEV=$(stat -c %d -- "$APPD")
  if [ "${1:-open}" = closed-nocheck ]; then return 0; fi   # caller decides what an existing path at APP means
  if [ "${1:-open}" = closed ]; then
    [ ! -e "$APP" ] && [ ! -L "$APP" ] || die "the application path exists although a closed site was expected"
    return 0
  fi
  [ -e "$APP" ] || die "the application path does not exist: the site may be CLOSED by an interrupted run (look for a .deploy.lock, <BK>.incomplete/closed or <BK>/closed under the backup root; recover with reopen.sh or rollback.sh)"
  [ "$(readlink -e -- "$APP" || true)" = "$APP" ] || die "APP is not canonical (a path component is a symlink)"
  chain_ok "$APP" || die "APP path chain failed the ownership/permission check"
  [ "$(stat -c %u -- "$APP")" = "$uid" ] || die "APP is not owned by this account"
  [ "$(stat -c %d -- "$APP")" = "$APP_DEV" ] || die "APP is a mount point or on another filesystem"
  [ -d "$APP/data" ] && [ ! -L "$APP/data" ] && [ "$(stat -c %u -- "$APP/data")" = "$uid" ] || die "APP/data missing, symlinked or not owned by this account"
  [ -z "$(find "$APP" ! -uid "$uid" -print -quit 2>/dev/null)" ] || die "files inside APP owned by another account"
  [ -z "$(find "$APP/data" -perm -o+w ! -type l -print -quit 2>/dev/null)" ] || die "world-writable entry inside APP/data"
  APP_DEVINO=$(stat -c %d:%i -- "$APP")
  return 0
}
ident_bkroot() {   # $1 = create|exist
  local m
  BKROOT=$APPROVED_BKROOT; ok_path "$BKROOT" || die "BKROOT has an unsafe form"
  case "$BKROOT" in "$HOMEC"/*) ;; *) die "backup root is outside this account's home (wrong-account backup path)";; esac
  case "$BKROOT/" in "$APP"/*) die "backup root is inside APP";; esac
  case "$APP/" in "$BKROOT"/*) die "APP is inside the backup root";; esac
  if [ ! -e "$BKROOT" ] && [ ! -L "$BKROOT" ]; then
    chain_ok "$(dirname "$BKROOT")" || die "parent of backup root failed the path check"
    [ "$(stat -c %d -- "$(dirname "$BKROOT")")" = "$APP_DEV" ] || die "backup root would be on another filesystem"
    case "${1:-exist}" in
      peek) say "NOTE: backup root does not exist yet (backup.sh would create it with mode 700)"; return 0;;
      create) mkdir -m 700 -- "$BKROOT" || die "cannot create backup root";;
      *) die "backup root does not exist";;
    esac
  fi
  [ "$(readlink -e -- "$BKROOT" || true)" = "$BKROOT" ] || die "backup root is not canonical (symlink in path)"
  chain_ok "$BKROOT" || die "backup root failed the path check"
  [ "$(stat -c %u -- "$BKROOT")" = "$UIDN" ] || die "backup root not owned by this account"
  m=$(stat -c %a -- "$BKROOT"); [ $(( 8#$m & 8#077 )) -eq 0 ] || die "backup root is accessible to group/other (mode $m)"
  [ "$(stat -c %d -- "$BKROOT")" = "$APP_DEV" ] && [ "$(stat -c %d -- "$APPD")" = "$APP_DEV" ] || die "APP and backup root are on different filesystems: the atomic rename gate cannot be used"
  return 0
}
ident_bk() {   # $1 = exist|new   (BK must be exactly BKROOT/rc3-iso1-YYYYMMDD-HHMMSS)
  local m
  case "$BK" in "$BKROOT"/rc3-iso1-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]) ;; *) die "BK is not BKROOT/rc3-iso1-<YYYYMMDD-HHMMSS>";; esac
  STAMP=${BK##*/rc3-iso1-}
  if [ "$1" = new ]; then
    [ ! -e "$BK" ] && [ ! -L "$BK" ] && [ ! -e "$BK.incomplete" ] && [ ! -L "$BK.incomplete" ] || die "BK or BK.incomplete already exists: use a new stamp"
  else
    [ -d "$BK" ] && [ ! -L "$BK" ] || die "BK missing or symlink (an unfinished backup is never accepted)"
    [ "$(readlink -e -- "$BK" || true)" = "$BK" ] || die "BK not canonical"
    [ "$(stat -c %u -- "$BK")" = "$UIDN" ] || die "BK not owned by this account"
    m=$(stat -c %a -- "$BK"); [ $(( 8#$m & 8#077 )) -eq 0 ] || die "BK accessible to group/other (mode $m)"
  fi
  return 0
}
php_ok() {   # the PHP binary: absolute, executable, root-owned, not group/other writable, PHP 8.2.x
  case "$PHP" in /*) ;; *) return 1;; esac; ok_path "$PHP" || return 1
  [ -x "$PHP" ] && [ -f "$PHP" ] && [ "$(stat -c %u -- "$(readlink -e -- "$PHP")")" = 0 ] || return 1
  [ "$("$PHP" -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null || true)" = "${PHP_EXPECT:-8.2}" ]
}

# ---------- time gate: no override exists ----------
time_gate() {   # $1 = seconds the operation may need; refuses if any minute from now to now+$1+300s lies in Mon-Fri 10:50-15:40 NPT (UTC+5:45). FAILS CLOSED on any invalid input.
  local now t end dow hm days
  [[ ${1-} =~ ^(0|[1-9][0-9]{0,5})$ ]] || die "time gate: the duration argument is not a plain whole number of at most 6 digits (refusing: fail closed)"
  [ "$1" -le 200000 ] || die "time gate: the duration is unreasonably large (refusing: fail closed)"
  now=$(date -u +%s 2>/dev/null) || die "time gate: the clock could not be read (refusing: fail closed)"
  [[ $now =~ ^[1-9][0-9]{9}$ ]] || die "time gate: the clock value is not a plausible epoch time (refusing: fail closed)"
  end=$((now + $1 + 300)); t=$((now + 20700))
  while [ "$t" -le $((end + 20700)) ]; do
    days=$((t / 86400)); dow=$(( (days + 3) % 7 + 1 )); hm=$(( (t % 86400) / 3600 * 100 + (t % 3600) / 60 ))
    if [ "$dow" -le 5 ] && [ "$hm" -ge 1050 ] && [ "$hm" -le 1540 ]; then die "the operation would touch the NEPSE session window (Mon-Fri 10:50-15:40 NPT); there is no override"; fi
    t=$((t + 60))
  done
  return 0
}
num_in() {   # num_in NAME MIN MAX : the value of variable NAME must be plain decimal digits (no sign, spaces or leading zero, at most 6 digits) and inside MIN..MAX. Checked BEFORE any arithmetic.
  local v=${!1-}
  [[ $v =~ ^(0|[1-9][0-9]{0,5})$ ]] || die "$1 must be a plain whole number (digits only, no sign or leading zero, at most 6 digits)"
  [ "$v" -ge "$2" ] && [ "$v" -le "$3" ] || die "$1 is outside the allowed range $2..$3"
}
limits_check() {   # validates the drain / closed-window inputs and the pinned web-request model. Call FIRST in every script that closes the site.
  local need L M
  num_in MIN_DRAIN_SECONDS 0 1800
  L=${APPROVED_WEB_LIFETIME_SECONDS-}; M=${APPROVED_WEB_MARGIN_SECONDS-}
  { [ -n "$L" ] && [ "$L" != UNVERIFIED ]; } || die "drain model UNVERIFIED: approved.env has no verified web request lifetime (APPROVED_WEB_LIFETIME_SECONDS). The scripts cannot observe in-flight web requests, so the site will not be closed until the owner records a verified lifetime in approved.env (runbook gate G3)"
  num_in APPROVED_WEB_LIFETIME_SECONDS 1 900; num_in APPROVED_WEB_MARGIN_SECONDS 1 600
  num_in DRAIN_SECONDS 1 1800; num_in MAX_CLOSED_SECONDS 1 3600
  DRAIN_EXTRA=${DRAIN_EXTRA:-120}; num_in DRAIN_EXTRA 0 600
  need=$((L + M)); [ "$need" -ge "$MIN_DRAIN_SECONDS" ] || need=$MIN_DRAIN_SECONDS
  [ "$DRAIN_SECONDS" -ge "$need" ] || die "DRAIN_SECONDS ($DRAIN_SECONDS) is below the verified web request lifetime ($L) plus the pinned margin ($M): at least $need is required"
  [ "$MAX_CLOSED_SECONDS" -ge $((DRAIN_SECONDS + 60)) ] || die "MAX_CLOSED_SECONDS ($MAX_CLOSED_SECONDS) must be at least DRAIN_SECONDS + 60 (the drain happens while the site is closed)"
  CLOSED_BUDGET=$((MAX_CLOSED_SECONDS + DRAIN_SECONDS + DRAIN_EXTRA + 120))
}
web_static_check() {   # $1 = application tree. Static text check for code that defeats a web request time limit. Reports file NAMES only.
  local hit
  hit=$(grep -rIlE -e 'set_time_limit[[:space:]]*\([[:space:]]*0[[:space:]]*\)' -e 'ignore_user_abort[[:space:]]*\([[:space:]]*(true|1)[[:space:]]*\)' --include='*.php' -- "$1" 2>/dev/null | sed "s|^$1/||" | head -5 | tr '\n' ' ') || true
  [ -z "$hit" ] || die "application code disables or defeats the PHP time limit (file(s): $hit): the verified web request lifetime cannot be relied on"
}
web_workers_visible() {   # INFORMATIONAL ONLY: same-account processes that look like web PHP workers. A host may hide them (CageFS/hidepid), so 0 proves nothing.
  local d c n=0 me; me=$(id -u)
  for d in /proc/[0-9]*; do [ "$(stat -c %u "$d" 2>/dev/null || true)" = "$me" ] || continue; c=$(cat "$d/comm" 2>/dev/null) || continue
    case "$c" in php-fpm*|lsphp*|php-cgi*|litespeed|lshttpd|httpd|apache2) n=$((n+1));; esac; done
  printf '%s' "$n"
}
manifest() {   # $1 root -> "path<TAB>sha256", C-sorted
  local r=$1 x
  [ -d "$r" ] && [ ! -L "$r" ] || { say "manifest: root missing or a symlink"; return 1; }
  x=$(cd "$r" && find . ! -type f ! -type d -printf '%y:%p\n' | head -3 | tr '\n' ' ') || return 1
  [ -z "$x" ] || { say "manifest: symlink or special file present: $x"; return 1; }
  x=$(cd "$r" && find . -name '*[!A-Za-z0-9._-]*' -printf '%p\n' | head -3 | tr '\n' ' ') || return 1
  [ -z "$x" ] || { say "manifest: unusual file name present: $x"; return 1; }
  x=$(cd "$r" && find . -type f -links +1 -printf '%p\n' | head -3 | tr '\n' ' ') || return 1
  [ -z "$x" ] || { say "manifest: hard-linked file present: $x"; return 1; }
  ( set -euo pipefail; cd "$r"
    find . -type f -print0 | LC_ALL=C sort -z | while IFS= read -r -d '' p; do
      h=$(sha256sum < "$p") || exit 1
      printf '%s\t%s\n' "$p" "${h%% *}"
    done | LC_ALL=C sort ) || { say "manifest: a file could not be read"; return 1; }
}
modes() { ( cd "$1" && find . -printf '%p\t%y\t%m\t%u\n' | LC_ALL=C sort ); }   # path, type, mode, owner
miss() { LC_ALL=C join -t "$TAB" --check-order -j1 -v1 "$1" "$2" | cut -f1; }
newf() { LC_ALL=C join -t "$TAB" --check-order -j1 -v2 "$1" "$2" | cut -f1; }
chgd() { LC_ALL=C join -t "$TAB" --check-order -j1 -o 0,1.2,2.2 "$1" "$2" | awk -F"$TAB" '$2!=$3{print $1}'; }
cls()  { say "MISSING:"; miss "$1" "$2" | head -20 | while IFS= read -r l; do say "  $l"; done; say "NEW:"; newf "$1" "$2" | head -20 | while IFS= read -r l; do say "  $l"; done; say "CHANGED:"; chgd "$1" "$2" | head -20 | while IFS= read -r l; do say "  $l"; done; }
code() { awk -F"$TAB" 'index($1,"./data/")!=1' "$1"; }
data() { awk -F"$TAB" 'index($1,"./data/")==1' "$1"; }
hash_of() { local h; h=$(sha256sum < "$1") || return 1; printf '%s' "${h%% *}"; }

# ---------- single-run lock (a dead owner is never stolen automatically) ----------
LOCK_HELD=0
pstart() { sed 's/.*) //' "/proc/$1/stat" 2>/dev/null | awk '{print $20}'; }
lock_acquire() {   # $1 = lock dir inside BKROOT
  LOCKD=$1; local p st b
  if mkdir -m 700 -- "$LOCKD" 2>/dev/null; then
    printf '%s %s %s\n' "$$" "$(pstart $$)" "${STAMP:-none}" > "$LOCKD/owner"; LOCK_HELD=1; return 0
  fi
  read -r p st b < "$LOCKD/owner" 2>/dev/null || die "lock exists but its owner file is unreadable (manual review): $LOCKD"
  if [ -r "/proc/$p/stat" ] && [ "$(pstart "$p")" = "$st" ]; then die "another run is active (pid $p)"; fi
  if [ "${TAKEOVER_STALE:-}" = "$b" ] && [ "$b" = "${STAMP:-none}" ] && [ "$b" != none ]; then
    printf '%s %s %s\n' "$$" "$(pstart $$)" "$b" > "$LOCKD/owner"; LOCK_HELD=1; say "took over a stale lock left by a dead run of the same backup ($b)"; return 0
  fi
  die "STALE LOCK from a dead run of backup '$b': nothing proceeds until it is recovered (reopen.sh / rollback.sh with TAKEOVER_STALE=$b)"
}
lock_release() { if [ "$LOCK_HELD" = 1 ]; then rm -rf --one-file-system -- "$LOCKD"; LOCK_HELD=0; fi; return 0; }

# ---------- quiescence gate: ONE atomic rename of the whole application folder ----------
# While closed, the application path does not exist: web requests get 404, cron/CLI callers cannot open scan.php/update.php,
# and the ten-file swap happens where nothing can see it. Re-opening is one more atomic rename. Same filesystem only (no copy fallback).
gate_close() {   # $1 = destination (inside BK or BK.incomplete)
  [ -d "$APP" ] && [ ! -L "$APP" ] || die "APP missing or a symlink at close time"
  [ ! -e "$1" ] && [ ! -L "$1" ] || die "closed-tree destination already exists"
  [ "$(stat -c %d -- "$(dirname "$1")")" = "$APP_DEV" ] || die "destination is on another filesystem"
  [ "$(stat -c %d:%i -- "$APP")" = "$APP_DEVINO" ] || die "APP changed identity since the identity check"
  jlog "CLOSING dest=$1 devino=$APP_DEVINO"
  mv -T -- "$APP" "$1" || { jlog "CLOSE_FAILED"; die "rename failed (nothing changed)"; }
  [ ! -e "$APP" ] && [ -d "$1" ] || die "close did not take effect as expected"
  jlog "CLOSED"; return 0
}
gate_open() {   # $1 = closed tree
  [ -d "$1" ] && [ ! -L "$1" ] || { say "no closed tree at the expected place"; return 1; }
  if [ -e "$APP" ] || [ -L "$APP" ]; then say "STRAY: something exists at the application path while the site is closed (a process re-created it). NOT reopening; the closed tree is intact at $1"; return 1; fi
  [ "$(stat -c %d:%i -- "$1")" = "$APP_DEVINO" ] || { say "closed tree is not the directory that was closed (device:inode differs)"; return 1; }
  jlog "OPENING"; mv -T -- "$1" "$APP" || { say "reopen rename failed"; return 1; }
  [ "$(stat -c %d:%i -- "$APP")" = "$APP_DEVINO" ] || { say "reopened directory identity differs"; return 1; }
  jlog "REOPENED"; return 0
}
procs_busy() {   # $1 = closed tree. Counts OTHER processes of this account that hold an open file under it or name APP/the tree on their command line
  local d pid n=0 skip=" $$ " pp t fd hit me; me=$(id -u); pp=$$
  while [ "${pp:-0}" -gt 1 ]; do pp=$(sed 's/.*) //' "/proc/$pp/stat" 2>/dev/null | awk '{print $2}'); skip="$skip$pp "; done
  for d in /proc/[0-9]*; do
    pid=${d#/proc/}; case "$skip" in *" $pid "*) continue;; esac
    [ "$(stat -c %u "$d" 2>/dev/null || true)" = "$me" ] || continue
    hit=0
    for fd in "$d"/fd/*; do t=$(readlink "$fd" 2>/dev/null) || continue; case "$t" in "$1"/*|"$1"|"$APP"/*|"$APP") hit=1; break;; esac; done
    if [ "$hit" = 0 ] && tr '\0' ' ' < "$d/cmdline" 2>/dev/null | grep -qF -e "$APP/" -e "$1/"; then hit=1; fi
    [ "$hit" = 0 ] || n=$((n+1))
  done
  printf '%s' "$n"
}
drain() {   # $1 = closed tree.
  # WHAT THIS CAN AND CANNOT PROVE (documented limitation): /proc sampling sees only same-uid processes that hold a file under the tree or name it on their command line.
  # It does NOT prove that in-flight web requests (Apache/LiteSpeed + PHP-FPM/LSAPI/suPHP workers; they may be invisible, or may not have opened a file yet) have finished.
  # The web-request guarantee rests ONLY on: DRAIN_SECONDS >= verified web request lifetime + margin (limits_check), the tree being renamed so NEW requests get 404, and the wait below.
  local t0=$SECONDS n clean=0 max=$((DRAIN_SECONDS + DRAIN_EXTRA)) w
  w=$(web_workers_visible)
  say "DRAIN_MODEL: same-account /proc sampling only (cannot prove in-flight web requests have drained). Safety rests on the pinned verified web request lifetime ${APPROVED_WEB_LIFETIME_SECONDS}s + margin ${APPROVED_WEB_MARGIN_SECONDS}s <= DRAIN_SECONDS=${DRAIN_SECONDS}s. Visible same-account web worker processes (informational; the host may hide them): $w"
  while :; do
    n=$(procs_busy "$1"); if [ "$n" = 0 ]; then clean=$((clean+1)); else clean=0; fi
    if [ $((SECONDS - t0)) -ge "$DRAIN_SECONDS" ] && [ "$clean" -ge 3 ]; then say "DRAIN_DONE: waited $((SECONDS - t0))s; the last samples saw no holder (this is NOT proof about web requests; see DRAIN_MODEL)"; return 0; fi
    if [ $((SECONDS - t0)) -ge "$max" ]; then say "drain timeout: $n process(es) of this account still hold files under the closed tree or run from it"; return 1; fi
    sleep 1
  done
}
release_state() {   # $1 tree; OLD_TEN/NEW_TEN = "sha  name" lists. Prints ten letters: O=baseline N=ISO1 ?=anything else
  local f s="" h o n
  for f in $CHG; do
    if [ ! -f "$1/$f" ] || [ -L "$1/$f" ]; then s="${s}?"; continue; fi
    h=$(hash_of "$1/$f") || { s="${s}?"; continue; }
    o=$(printf '%s\n' "$OLD_TEN" | awk -v n="$f" '$2==n{print $1}'); n=$(printf '%s\n' "$NEW_TEN" | awk -v n="$f" '$2==n{print $1}')
    if [ "$h" = "$o" ]; then s="${s}O"; elif [ "$h" = "$n" ]; then s="${s}N"; else s="${s}?"; fi
  done
  printf '%s' "$s"
}
# ---------- binding and seal ----------
bind_get() { sed -n "s/^$1=//p" "$BK/BINDING" | head -1; }
bind_check() {
  [ -f "$BK/BINDING" ] || die "BINDING missing: not a verified backup"
  [ "$(bind_get SCHEMA)" = 2 ] && [ "$(bind_get ACCOUNT)" = "$ACCT" ] && [ "$(bind_get UID)" = "$UIDN" ] && [ "$(bind_get APP)" = "$APP" ] \
    && [ "$(bind_get BKROOT)" = "$BKROOT" ] && [ "$(bind_get BK)" = "$BK" ] && [ "$(bind_get HOST)" = "$(hostname)" ] || die "backup is bound to a different account, host, application path or backup path"
  [ "$(bind_get APP_DEVINO)" = "$APP_DEVINO" ] || die "backup is bound to a different application directory (device:inode differs)"
  return 0
}
seal_check() {   # SEAL_SHA is the value printed by backup.sh
  [ -f "$BK/SEAL.sha256" ] || die "SEAL missing: not a verified backup"
  [ "$(hash_of "$BK/SEAL.sha256")" = "${SEAL_SHA:-x}" ] || die "SEAL hash differs from the value printed by the backup run"
  ( cd "$BK" && sha256sum -c --quiet SEAL.sha256 >/dev/null 2>&1 ) || die "a sealed backup file changed"
  ( cd "$BK/app-before" && sha256sum -c --quiet "$BK/baseline-all.sha256" >/dev/null 2>&1 ) || die "app-before no longer equals the authenticated baseline"
  return 0
}
