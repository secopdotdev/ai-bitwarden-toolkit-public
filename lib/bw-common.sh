# shellcheck shell=bash
# Shared helpers. Sourced by every bin/ script (after its own shebang/set lines). Never run directly.
# Rules: no secret in argv; no secret on stdout/stderr; no here-strings/heredocs carrying secrets;
# secrets live in shell variables only (BWC_VAL, BWC_NEW, BWC_SECRET, BWC_SESS, BWC_ITEM) and are
# piped with the printf builtin. Never call bwc_die inside $(...) (it would only exit the subshell).
set +x
# `bash bin/x` (no shebang) honours SHELLOPTS, POSIXLY_CORRECT, FUNCNEST and imported functions: restart privileged (-p) so a
# caller cannot export every variable to every child (SHELLOPTS=allexport) or push the scripts into posix mode.
case $- in
  *p*) ;;
  *) if [[ -f ${BASH_SOURCE[1]:-} ]]; then exec "$BASH" -p "${BASH_SOURCE[1]}" "$@"; fi
     printf '%s: start the script itself, not through a pipe or `source` (it needs bash -p)\n' "${0##*/}" >&2; exit 70 ;;
esac
set +axv +o posix 2>/dev/null
unset POSIXLY_CORRECT FUNCNEST BASH_XTRACEFD CDPATH GLOBIGNORE
# PATH hardening: a relative or empty entry, an entry inside the current directory or repository, and an entry any
# other user can write to would let a planted jq/bw/python3 run with the vault open. Only absolute, existing, not
# group/world-writable directories outside the working repository stay. `stat` is called by absolute path for this reason.
# "The working repository" is the nearest directory holding a .git entry above the cwd. Outside any repository only an entry
# equal to the cwd itself (the absolute spelling of `.`) is dropped, never its subtree and never when the cwd is $HOME: the
# expiry job (a systemd user service) starts in the home directory, where bw usually lives (nvm, ~/.local/bin).
# (Bash itself and dirname/readlink on the script's first lines are found through the caller's PATH before this runs; that
# residual cannot be closed from inside the script. A directory the agent owns with mode 755 on PATH is also not detected.)
bwc_clean_path() {
  local d p m res cwd root='' hp out='' seen=: rest dropped=0
  cwd=$(pwd -P) || cwd=/
  hp=$(cd -P -- "${HOME:-/}" 2>/dev/null && pwd -P) || hp=/
  d=$cwd
  while :; do
    if [[ -e $d/.git ]]; then root=$d; break; fi
    [[ $d != / ]] || break
    d=${d%/*}; [[ -n $d ]] || d=/
  done
  rest=$PATH:
  while [[ -n $rest ]]; do
    d=${rest%%:*}; rest=${rest#*:}
    if [[ $d != /* ]]; then dropped=1; continue; fi
    res=$(cd -P -- "$d" 2>/dev/null && pwd -P && /usr/bin/stat -L -c %a . 2>/dev/null) || { continue; }      # a missing directory is not a warning
    p=${res%$'\n'*}; m=${res##*$'\n'}
    [[ $m =~ ^[0-7]+$ && $p == /* && $p != *$'\n'* ]] || { dropped=1; continue; }
    if (( 8#$m & 8#022 )); then [[ $p == /mnt/* ]] || dropped=1; continue; fi      # Windows mounts report 777: dropped without a warning
    if [[ -n $root ]]; then
      if [[ $root != / && ( $p == "$root" || $p == "$root"/* ) ]]; then dropped=1; continue; fi
    elif [[ $p == "$cwd" && $cwd != "$hp" && $cwd != / ]]; then dropped=1; continue; fi
    [[ $seen != *:"$p":* ]] || continue
    seen+=$p:; out+=${out:+:}$d
  done
  [[ -n $out ]] || out=/usr/bin:/bin
  if (( dropped )); then
    printf '%s: warning: ignoring unsafe PATH entries (relative, empty, inside the working repository, or group/world-writable)\n' "${0##*/}" >&2 || true
  fi
  PATH=$out
}
bwc_clean_path
# With HOME unset or empty every path below is wrong and `set -u` would abort with status 1 (exit-code contract: usage/environment is 2;
# bw-run reports its pre-run failures as 125 with the code in the message).
if [[ -z ${HOME:-} ]]; then
  if [[ ${0##*/} == bw-run ]]; then printf '%s: HOME is not set (before run; code 2)\n' "${0##*/}" >&2 || true; exit 125; fi
  printf '%s: HOME is not set\n' "${0##*/}" >&2 || true; exit 2
fi
BWC_LIB=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
BWC_ROOT=$(dirname "$BWC_LIB")
BWC_PROG=$(basename "$0")
# Policy paths and names come from $HOME and constants, never from XDG_CONFIG_HOME / BITWARD_FOLDER: those are
# caller-controlled and would let the caller widen the released folder or point at its own approved-repos.
BWC_CONF=$HOME/.config/bitward
DPAPI_DIR=$BWC_CONF/keys
# BITWARD_INSTANCE is a test hook: it suffixes the runtime dir, keyring name and timer unit.
BWC_INST=${BITWARD_INSTANCE:+-$BITWARD_INSTANCE}
BWC_KEYNAME=bitward:session${BITWARD_INSTANCE:+:$BITWARD_INSTANCE}
BWC_UNIT=bitward-autolock$BWC_INST
BWC_FOLDER=claude
# An ambient export (BWC_VAL=... bin/x) would otherwise survive the assignments below and reach every child's env.
unset BWC_SESS BWC_READY BWC_GATED BWC_UCODE BWC_HOLD BWC_VAL BWC_NEW BWC_SECRET BWC_ITEM BWC_ITEM_ID BWC_STATE BWC_TTL_SECS BWC_RK BWC_RI BWC_RF BWC_SJ BWC_FOLDERS BWC_ITEMS BWC_FIDS BWC_FID BWC_ORIGINS BWC_CDP
# Same for the lowercase names the library functions use for secrets and item JSON: `local` keeps the export attribute of
# an inherited variable, so an ambient `s=x bw-unlock` would export the session key to every child.
unset s cid j out old fresh json res list ok v
BWC_SESS='' BWC_READY=0 BWC_GATED=0 BWC_UCODE=0 BWC_HOLD=0 BWC_VAL='' BWC_NEW='' BWC_SECRET='' BWC_ITEM='' BWC_ITEM_ID=''
BWC_STATE=unknown BWC_TTL_SECS=28800 BWC_RK='' BWC_RI='' BWC_RF=''
# shellcheck source=dpapi.sh
source "$BWC_LIB/dpapi.sh"

# A closed or full stderr must not change the exit code (set -e would otherwise turn the failed printf into exit 1).
bwc_die() { local c=$1; shift; printf '%s: %s\n' "$BWC_PROG" "$*" >&2 || true; exit "$c"; }
bwc_warn() { printf '%s: warning: %s\n' "$BWC_PROG" "$*" >&2 || true; }
bwc_usage() { printf 'usage: %s\n' "$*" >&2 || true; exit 2; }
# Final status line of an action that already happened (vault write, lock, approval): a closed or full stdout, or a reader
# that went away, must not turn the exit code into a failure and invite a retry (the printer runs in a subshell so that a
# SIGPIPE kills only it; `trap '' PIPE` would be inherited by bw-run commands).
bwc_say() { ( printf '%s\n' "$*" ) 2>/dev/null || true; }
# Exit-code contract (README): every exit is 0, 2, 3, 4, 5, 6 or 70 (bw-run: 125, or the command's code). A crashing helper,
# a failing rm/mktemp or a set -e abort would otherwise leak 1 or 139. Signals (129, 130, 141, 143) pass through.
bwc__exit() { local c=${1:-$?}; case $c in 0|2|3|4|5|6|70|129|130|141|143) ;; *) exit 70 ;; esac; }
# Numeric guard for jq counts: `[[ $n -ge 1 ]]` evaluates its operand as arithmetic and aborts with an unbound-variable error on junk.
bwc_count() { [[ $1 =~ ^[0-9]{1,9}$ ]] || bwc_die 70 "jq failed"; BWC_N=$((10#$1)); }      # sets BWC_N; junk (not a count) is an internal error, never a bash abort

bwc_init() {
  local v t
  trap bwc__exit EXIT
  [[ -z ${BITWARD_INSTANCE:-} || $BITWARD_INSTANCE =~ ^[A-Za-z0-9]+$ ]] || bwc_die 2 "bad BITWARD_INSTANCE"
  [[ -n ${XDG_RUNTIME_DIR:-} && -d $XDG_RUNTIME_DIR ]] || bwc_die 2 "XDG_RUNTIME_DIR is not set; refusing to fall back to /tmp"
  # The runtime dir holds the vault lock, the expiry marker and the ssh-agent socket: it must be ours alone.
  t=$XDG_RUNTIME_DIR; while [[ $t == */ || $t == */. ]]; do t=${t%.}; t=${t%/}; done      # `-L link/` follows the link
  [[ -O $XDG_RUNTIME_DIR && ! -L $t ]] || bwc_die 2 "XDG_RUNTIME_DIR must be a directory owned by you and not a symlink"
  t=$(stat -c %a -- "$XDG_RUNTIME_DIR" 2>/dev/null) && [[ $t =~ ^[0-7]+$ ]] && (( (8#$t & 8#022) == 0 )) \
    || bwc_die 2 "XDG_RUNTIME_DIR must not be group- or world-writable (mode $t)"
  for t in bw jq keyctl flock python3 git timeout; do command -v "$t" >/dev/null 2>&1 || bwc_die 70 "required tool missing: $t"; done
  # websockets 16 and the helpers need 3.10; an older python3 would die with a traceback (exit 1) after the vault was read
  python3 -I -B -c 'import sys; sys.exit(sys.version_info < (3, 10))' >/dev/null 2>&1 || bwc_die 70 "python3 3.10 or newer is required"
  BWC_RUN=$XDG_RUNTIME_DIR/bitward$BWC_INST
  BWC_LOCK=$BWC_RUN/bw.lock
  # mkdir -m applies to the last component only (SC2174), so the modes are set explicitly after the checks below
  ( umask 077; mkdir -p -- "$BWC_RUN" "$BWC_CONF" ) 2>/dev/null || bwc_die 70 "cannot create the runtime or config directory"
  for t in "$BWC_RUN" "$BWC_CONF"; do
    [[ -d $t && ! -L $t && -O $t ]] || bwc_die 2 "refusing $t: it must be a real directory owned by you"
    chmod 700 -- "$t" 2>/dev/null || bwc_die 70 "cannot restrict $t to mode 700"
  done
  for v in BW_SESSION BW_PASSWORD BW_CLIENTID BW_CLIENTSECRET BWS_ACCESS_TOKEN; do
    if [[ -n ${!v+x} ]]; then bwc_warn "ignoring ambient $v"; unset "$v"; fi
  done
  bwc_ttl_secs "${BITWARD_TTL:-8h}"
}

bwc_win_confirm() { # $1 message (no secrets); rc 0 only if the operator clicks Yes in a Windows dialog (an agent in WSL cannot)
  local ps ans
  ps=$("$DPAPI_WSLPATH" 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe') || return 1    # fixed path, not PATH
  ans=$(printf '%s' "$1" | ( cd "$("$DPAPI_WSLPATH" 'C:\')" && timeout 120 "$ps" -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command \
    'Add-Type -AssemblyName System.Windows.Forms; $m=[Console]::In.ReadToEnd(); $f=New-Object System.Windows.Forms.Form -Property @{TopMost=$true}; if([System.Windows.Forms.MessageBox]::Show($f,$m,"ai-bitwarden-toolkit approval","YesNo","Warning","Button2") -eq "Yes"){"yes"}else{"no"}' \
    2>/dev/null ) | tr -d '\r') || return 1
  [[ $ans == yes ]]
}

bwc_need_tty() { ( : </dev/tty ) 2>/dev/null || bwc_die 2 "no terminal: run this from an interactive terminal"; }

bwc_ttl_secs() { # $1 = 90s|30m|8h|2d|<seconds>; sets BWC_TTL_SECS (60..604800)
  local s=${1:-} n m=1
  [[ $s =~ ^([0-9]{1,7})([smhd]?)$ ]] || bwc_die 2 "bad ttl (use e.g. 30m, 8h, 2d)"
  n=$((10#${BASH_REMATCH[1]}))
  case ${BASH_REMATCH[2]} in m) m=60 ;; h) m=3600 ;; d) m=86400 ;; esac
  n=$((n * m))
  (( n >= 60 && n <= 604800 )) || bwc_die 2 "ttl out of range (1m..7d)"
  BWC_TTL_SECS=$n
}

# ---- repo approval -------------------------------------------------------
bwc_repo_root() { # prints the approval key for the cwd: the nearest directory holding a .git entry, else the physical cwd
  # Walks up from the physical cwd instead of asking git: git's --show-toplevel honours repo-local core.worktree,
  # which lets an unapproved repo claim an approved path.
  local d; d=$(pwd -P; printf x); d=${d%x}; d=${d%$'\n'}      # exact: $(...) alone would eat a trailing newline in a directory name
  while :; do
    if [[ -e $d/.git ]]; then printf '%s\n' "$d"; return 0; fi
    [[ $d != / ]] || break
    d=${d%/*}; [[ -n $d ]] || d=/
  done
  pwd -P
}
# Coverage rule: an approval covers the approved directory and everything below it. The cwd's repo root (bwc_repo_root) is approved
# when it equals a line of approved-repos or lies below one, by physical path prefix on a "/" boundary; the approved directory may
# be any directory, repo or not, so approving ~/dev covers every repo, nested repo and worktree under it. Only the physical path
# counts (a forged .git file or core.worktree is never read, a symlink out of the tree leads out of it). A line that is empty,
# relative, "/", $HOME or an ancestor of $HOME never covers and never matches. Prints the covering root (an exact match wins, else
# the longest covering prefix), rc 1 and nothing when none covers. The writers still confine themselves to the cwd's own root.
bwc_cover_root() {
  local root home a best=''
  root=$(bwc_repo_root; printf x); root=${root%x}; root=${root%$'\n'}   # exact path: $(...) alone would eat a trailing newline in a directory name
  [[ $root != *$'\n'* ]] || return 1       # a path with a newline cannot be an approval key (the file is one path per line)
  [[ -f $BWC_CONF/approved-repos ]] || return 1
  home=$(cd "$HOME" 2>/dev/null && pwd -P; printf x) || return 1; home=${home%x}; home=${home%$'\n'}   # physical $HOME, as bw-approve computes it
  [[ -n $home ]] || return 1
  while IFS= read -r a || [[ -n $a ]]; do
    [[ $a == /* && $a != / ]] || continue                  # never-cover: empty, relative and "/" lines
    [[ $home != "$a" && $home != "$a"/* ]] || continue     # never-cover: $HOME and its ancestors
    if [[ $root == "$a" ]]; then printf '%s\n' "$a"; return 0; fi
    if [[ $root == "$a"/* && ${#a} -gt ${#best} ]]; then best=$a; fi
  done <"$BWC_CONF/approved-repos"
  [[ -n $best ]] || return 1
  printf '%s\n' "$best"
}
bwc_approved() { bwc_cover_root >/dev/null; }
bwc_root_exact() { # sets BWC_APPROVED_ROOT to the exact approval key of the cwd (same walk as bwc_approved); the writers confine targets to it
  local r; r=$(bwc_repo_root; printf x); r=${r%x}; BWC_APPROVED_ROOT=${r%$'\n'}
}
bwc_gate() { bwc_approved || bwc_die 5 "refused by policy: this repo is not approved (operator: run bw-approve here)"; }

# ---- bw wrapper ----------------------------------------------------------
BWC_BW_TIMEOUT=120      # seconds a non-interactive bw call may run (a hung network call would hold the vault lock forever)
bwc__prep() { [[ -z $BWC_SESS ]] || export BW_SESSION=$BWC_SESS; export BW_NOINTERACTION=true; }
# exec "$@" with only an allow-list of exported variables. The caller's BITWARDENCLI_*, NODE_* (NODE_EXTRA_CA_CERTS,
# NODE_TLS_REJECT_UNAUTHORIZED, NODE_OPTIONS), *_PROXY, BW_* / BWS_* (BWS_SERVER_URL, BW_RESPONSE ...), LD_* and
# XDG_CONFIG_HOME select where bw / bws send the master password, API key and access token, so none of them is passed on.
# The per-call secrets (BWC_PW, BW_CLIENTID, BW_CLIENTSECRET, BWS_ACCESS_TOKEN) and the session key arrive as `VAR=x cmd`
# assignments or from bwc__prep. BITWARD_INSTANCE (a test hook, alphanumeric only) is passed for the stub.
# Everything else is unset in this (sub)shell and the command is exec'd directly: the secrets stay in the environment and are
# never put into an argument list, which any local user can read from /proc/<pid>/cmdline (so never `env -i VAR=secret ...`).
# Two kinds of entries survive `unset`: bash's own readonly SHELLOPTS / BASHOPTS, and entries whose names are not shell
# identifiers (`A-B=1`, `BASH_FUNC_jq%%=() {...}`, which a bash child such as a wrapper script would import as a function). Their
# NAMES (never values, never a secret) go to `env --unset=NAME` in front of the command; without such entries `env` is not run.
bwc__clean() {
  local n e k IFS=$'\n'
  local -a drop=()
  for n in $(compgen -e); do
    case $n in
      PATH|HOME|USER|LOGNAME|LANG|LC_ALL|LC_CTYPE|TERM|TMPDIR|XDG_RUNTIME_DIR|BITWARD_INSTANCE|BW_SESSION|BW_NOINTERACTION|BWC_PW|BW_CLIENTID|BW_CLIENTSECRET|BWS_ACCESS_TOKEN) ;;
      *) unset -v -- "$n" 2>/dev/null || drop+=("--unset=$n") ;;
    esac
  done
  # the process's initial environment is what bash passes on for entries it does not manage (a fork keeps it)
  { while IFS= read -r -d '' e; do k=${e%%=*}; [[ $k =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || drop+=("--unset=$k"); done; } </proc/self/environ \
    || bwc_die 70 "cannot read the process environment"
  if (( ${#drop[@]} )); then exec env "${drop[@]}" "$@"; fi
  exec "$@"
}
bwc__run() { # internal: exec bw in a clean env, under the vault lock unless we already hold it
  bwc__prep
  if [[ $BWC_HOLD == 1 ]]; then
    bwc__clean timeout --foreground -k 5 "$BWC_BW_TIMEOUT" bw "$@"
  else
    bwc__clean flock -w 120 "$BWC_LOCK" timeout --foreground -k 5 "$BWC_BW_TIMEOUT" bw "$@"
  fi
}
bwc__needs_session() { # $@ = bw's words; `get template` reads nothing from the vault
  case ${1:-} in
    get) [[ ${2:-} != template ]] ;;
    list|create|edit|delete|restore|sync) return 0 ;;
    *) return 1 ;;
  esac
}
# A session call made without the vault lock: take the lock FIRST, then read the key, so a lock or unlock another process did
# while we waited has taken effect (a key read before the wait may be gone by now). The subshell frees the lock and leaves the
# caller's BWC_SESS alone. If the key is gone and this command passed the repo gate to use the vault (BWC_GATED), the automatic
# unlock runs once, with our lock released (it takes the lock itself). The bw call itself is never repeated. Returns bw's code,
# or, when the call was not run, 100 + the exit code (103, 104, 170; a bw-run unlock failure is 125): see bwc_unlock_rc.
bwc__session_call() {
  (
    local t0=$SECONDS tried=0 rc=0
    while :; do
      exec 9>"$BWC_LOCK"
      flock -w 120 9 || { bwc_warn "timed out waiting for the vault lock"; bwc__faillog bw 1 "$t0" '' "$@"; exit 170; }
      if bwc_sess_load || [[ $BWC_GATED != 1 ]]; then break; fi
      exec 9>&-
      (( tried == 0 )) || { bwc_warn "no session after unlock"; exit 103; }
      tried=1
      # bwc__ufail sets BWC_UCODE: the trap keeps the unlock's own code apart from bw's codes
      ( BWC_UCODE=0; trap 'exit $(( BWC_UCODE ? 100 + BWC_UCODE : $? ))' EXIT; bwc_unlock_auto ) </dev/null >/dev/null || rc=$?
      (( rc == 0 )) || exit "$rc"
    done
    BWC_HOLD=1
    bwc__logged "$@"
  )
}
# A write command's locked section: takes the vault lock (fd 9) and reads the key under it. A key that another process's lock
# removed while we waited is renewed once by the automatic unlock, run with our lock released (it takes the lock itself), as in
# bwc__session_call. Returns with the lock held and BWC_HOLD=1; the caller releases both.
bwc_hold_vault() {
  local tried=0
  while :; do
    exec 9>"$BWC_LOCK"
    flock -w 120 9 || bwc_die 70 "timed out waiting for the vault lock"
    if bwc_sess_load || [[ $BWC_GATED != 1 ]]; then break; fi
    exec 9>&-
    (( tried++ == 0 )) || bwc_die 3 "locked: no session after unlock"
    bwc_unlock_auto </dev/null >/dev/null
  done
  BWC_HOLD=1
}
# $1 = status of a failed vault call made without the lock: exits when the call was not run because it could not get a session
# (through bwc_die, so bw-run keeps its 125 form), or when it was killed at its time limit;
# returns for every other code of bw's own.
bwc_unlock_rc() {
  case $1 in
    103) bwc_die 3 "locked: the vault could not be unlocked" ;;
    104) bwc_die 4 "unauthenticated: the vault could not be unlocked" ;;
    125) exit 125 ;;                                   # bw-run: the unlock already printed its code
    170) bwc_die 70 "the vault call could not start" ;;
    124|137) bwc_die 70 "the vault call timed out or was killed" ;;      # no answer is not "no such entry" (6)
  esac
}
bwc__logged() { # internal: bwc__run with stderr kept off the terminal; a failure leaves a classed line (dpapi.sh). Exit code and stdout are bw's.
  if [[ $BWC_HOLD != 1 ]] && bwc__needs_session "$@"; then bwc__session_call "$@"; return $?; fi
  local err='' rc=0 t0=$SECONDS
  bwc__errfile
  { bwc__errdrop
    ( bwc__run "$@" ) 2>&4 4>&- 5<&- || rc=$?
    (( rc == 0 )) || IFS= read -r -d '' -n 16384 -u 5 err || true
  } 4>"$BWC_EF" 5<"$BWC_EF"
  (( rc == 0 )) || bwc__faillog bw "$rc" "$t0" "$err" "$@"
  return "$rc"
}
bwc_bw() { bwc__logged "$@" </dev/null; }                   # no stdin; stderr only classed for the failure log
bwc_bw_in() { bwc__logged "$@"; }                           # stdin inherited; stderr only classed for the failure log
bwc_jq() { jq "$@" 2>/dev/null; }

# ---- session in the kernel keyring --------------------------------------
bwc_sess_load() { # sets BWC_SESS from keyring @u; rc 1 if absent/expired
  local id e now; BWC_SESS=''
  id=$(keyctl search @u user "$BWC_KEYNAME" 2>/dev/null) || return 1
  BWC_SESS=$(keyctl pipe "$id" 2>/dev/null) || { BWC_SESS=''; return 1; }
  [[ -n $BWC_SESS ]] || return 1
  # A key is valid only while the expiry marker (written BEFORE the key, see bwc_sess_adopt) is in the future. A key without
  # one is an orphan of an unlock that was killed between `padd` and `timeout` (it would never expire): drop it.
  e=$(cat "$BWC_RUN/expires" 2>/dev/null) || e=''
  printf -v now '%(%s)T' -1
  if ! [[ $e =~ ^[0-9]{1,12}$ ]] || (( 10#$e <= now )); then
    keyctl invalidate "$id" >/dev/null 2>&1 || true; BWC_SESS=''; return 1
  fi
}
bwc_state() { # sets BWC_STATE: unauthenticated|locked|unlocked|unknown ; BWC_SJ = raw `bw status` json (no secrets)
  local j; BWC_STATE=unknown BWC_SJ=''
  j=$(bwc_bw status) || return 0
  BWC_SJ=$j
  BWC_STATE=$(printf '%s' "$j" | bwc_jq -r '.status // "unknown"') || BWC_STATE=unknown
}
bwc_until() { # prints HH:MM of the session expiry, or "-"
  local e; e=$(cat "$BWC_RUN/expires" 2>/dev/null) || { printf -- '-'; return 0; }
  [[ $e =~ ^[0-9]+$ ]] && date -d "@$e" +%H:%M || printf -- '-'
}
bwc_prompt() { # $1 var, $2 label, $3 secret? (default 1): read from /dev/tty only
  local v
  printf '%s: ' "$2" >/dev/tty
  # EOF (Ctrl-D) or a read error is a cancel (exit 2), not a bare rc 1 under set -e
  if [[ ${3:-1} == 1 ]]; then IFS= read -rs v </dev/tty || { printf '\n' >/dev/tty; bwc_die 2 "cancelled"; }; printf '\n' >/dev/tty
  else IFS= read -r v </dev/tty || bwc_die 2 "cancelled"; fi
  printf -v "$1" '%s' "$v"
}
bwc_timer_start() {
  local -a se=(--setenv=PATH="$PATH")
  local i
  [[ -z ${BITWARD_INSTANCE:-} ]] || se+=(--setenv=BITWARD_INSTANCE="$BITWARD_INSTANCE")
  # The unit name is fixed. Callers hold the vault lock (bwc_unlock_auto, bwc_unlock_interactive), so a previous expiry job's
  # bw-lock service that is still running cannot be inside its `bw lock` step: it is at most waiting for this very lock
  # or finishing its clean-up, and it would lock the session this call is about to create. Stop it together with the old
  # timer instead of waiting for it.
  systemctl --user stop "$BWC_UNIT.timer" >/dev/null 2>&1 || true
  systemctl --user stop "$BWC_UNIT.service" >/dev/null 2>&1 || true
  # A unit that is still being torn down can keep the name for a moment: retry for up to 5 s while the service is active.
  # The job starts in / (a systemd user service defaults to the user's home, which would be the working directory of the
  # PATH check in bw-lock). `-p WorkingDirectory=/`, not `--working-directory=/`: systemd 255 drops the option in timer mode.
  for (( i = 0; i < 50; i++ )); do
    systemd-run --user --quiet --unit="$BWC_UNIT" --on-active="${BWC_TTL_SECS}s" -p WorkingDirectory=/ \
      --timer-property=AccuracySec=1s --collect "${se[@]}" "$BWC_ROOT/bin/bw-lock" --quiet >/dev/null 2>&1 && return 0
    systemctl --user is-active --quiet "$BWC_UNIT.service" 2>/dev/null || return 1
    sleep 0.1
  done
  return 1
}
bwc_key_drop() { # invalidates the session key in @u if present (idempotent); clears BWC_SESS
  local id
  if id=$(keyctl search @u user "$BWC_KEYNAME" 2>/dev/null); then keyctl invalidate "$id" >/dev/null 2>&1 || true; fi
  BWC_SESS=''
}
bwc_sess_adopt() { # $1 = session key string from bw unlock --raw; stores it with TTL + auto-lock timer
  local s=$1 id old='' now
  [[ $s =~ ^[A-Za-z0-9+/]{20,}={0,2}$ ]] || return 1
  # Order matters: the expiry marker and the lock timer exist BEFORE the key does, so a process killed anywhere in
  # here can leave a timer and a marker but never a key that has no expiry (padd -> setperm -> timeout are separate steps).
  printf -v now '%(%s)T' -1
  printf '%s' $(( now + BWC_TTL_SECS )) >"$BWC_RUN/expires" || return 1
  bwc_timer_start || return 1
  old=$(keyctl search @u user "$BWC_KEYNAME" 2>/dev/null) || old=''
  id=$(printf '%s' "$s" | keyctl padd user "$BWC_KEYNAME" @u 2>/dev/null) || return 1
  # padd on an existing description updates that key in place (same id): invalidating it then would kill the new key
  if [[ -n $old && $old != "$id" ]]; then keyctl invalidate "$old" >/dev/null 2>&1 || true; fi
  keyctl setperm "$id" 0x3f3f0000 >/dev/null 2>&1 || return 1
  keyctl timeout "$id" "$BWC_TTL_SECS" >/dev/null 2>&1 || return 1
  BWC_SESS=$s
}
bwc_lock_all() { # idempotent; names each failed step on stderr; rc 1 if any failed
  local id fail=0
  if id=$(keyctl search @u user "$BWC_KEYNAME" 2>/dev/null); then
    keyctl invalidate "$id" >/dev/null 2>&1 || { bwc_warn "step failed: keyring invalidate"; fail=1; }
  fi
  BWC_SESS=''
  bwc_bw lock >/dev/null || { bwc_warn "step failed: bw lock"; fail=1; }
  if systemctl --user is-active --quiet "$BWC_UNIT.timer" 2>/dev/null; then
    systemctl --user stop "$BWC_UNIT.timer" >/dev/null 2>&1 || { bwc_warn "step failed: stop timer"; fail=1; }
  fi
  if [[ -S $BWC_RUN/ssh-agent.sock ]]; then            # keys from bw-ssh-add must not outlive the vault session
    SSH_AUTH_SOCK=$BWC_RUN/ssh-agent.sock ssh-add -D >/dev/null 2>&1 || true
    pkill -u "$(id -u)" -f -- "ssh-agent -a $BWC_RUN/ssh-agent.sock" >/dev/null 2>&1 || true
    rm -f "$BWC_RUN/ssh-agent.sock" || { bwc_warn "step failed: remove ssh-agent socket"; fail=1; }
  fi
  rm -f "$BWC_RUN/expires" || { bwc_warn "step failed: remove expiry marker"; fail=1; }
  rm -rf -- "$BWC_RUN"/att.* 2>/dev/null || true       # plaintext attachments left by a bw-file that was killed (SIGKILL skips its trap)
  return "$fail"
}

# ---- DPAPI-stored keys ---------------------------------------------------
bwc_dpapi_get() { # $1 name ; sets BWC_SECRET (exact bytes); rc 1 on missing/undecryptable
  local out; BWC_SECRET=''
  out=$(dpapi_load "$1" && printf x) || return 1
  BWC_SECRET=${out%x}
  [[ -n $BWC_SECRET ]]
}

# ---- unlock --------------------------------------------------------------
bwc__ufail() { # caller holds the vault lock: lock everything while still holding it, then release
  local c=$1; shift; BWC_UCODE=$c BWC_SECRET=''; bwc_lock_all >/dev/null 2>&1 || true; BWC_HOLD=0; exec 9>&-; bwc_die "$c" "$@"; }
bwc_unlock_auto() { # renew the session from the enrolled keys; exits 3/4/70 on failure
  local cid s
  exec 9>"$BWC_LOCK"
  flock -w 120 9 || { BWC_UCODE=70; bwc_die 70 "timed out waiting for the vault lock"; }   # the code is the unlock's own, not bw's
  BWC_HOLD=1
  [[ -f $DPAPI_DIR/master.dpapi ]] || bwc__ufail 3 "locked: not enrolled (operator: run bw-enroll, or bw-unlock --interactive)"
  if bwc_sess_load; then
    bwc_state
    if [[ $BWC_STATE == unlocked ]]; then BWC_HOLD=0; exec 9>&-; return 0; fi
  fi
  # re-check under the lock failed: drop any leaked or expired key before logging in again
  bwc_key_drop
  bwc_state
  if [[ $BWC_STATE == unauthenticated ]]; then
    bwc_dpapi_get clientid || bwc__ufail 4 "unauthenticated: stored API key cannot be read"
    cid=$BWC_SECRET
    bwc_dpapi_get clientsecret || bwc__ufail 4 "unauthenticated: stored API key cannot be read"
    BW_CLIENTID=$cid BW_CLIENTSECRET=$BWC_SECRET bwc_bw login --apikey >/dev/null || bwc__ufail 4 "unauthenticated: API-key login failed"
    BWC_SECRET=''
  fi
  bwc_dpapi_get master || bwc__ufail 3 "locked: stored master password cannot be decrypted (Windows login session unavailable?)"
  s=$(BWC_PW=$BWC_SECRET bwc_bw unlock --passwordenv BWC_PW --raw) || bwc__ufail 3 "locked: unlock failed"
  BWC_SECRET=''
  bwc_sess_adopt "$s" || bwc__ufail 70 "could not store the session"
  s=''; BWC_HOLD=0; exec 9>&-
}
bwc_unlock_interactive() { # operator terminal: bw prompts on /dev/tty; master password never enters this script
  local s rc t0
  exec 9>"$BWC_LOCK"
  flock -w 120 9 || bwc_die 70 "timed out waiting for the vault lock"
  BWC_HOLD=1
  bwc_state
  [[ $BWC_STATE != unauthenticated ]] || bwc__ufail 4 "unauthenticated: run bw-login first"
  t0=$SECONDS      # stderr stays on the terminal, so the failure log can class this call by its exit code only
  s=$( ( bwc__prep; unset BW_NOINTERACTION; bwc__clean bw unlock --raw ) </dev/tty 2>/dev/tty ) \
    || { rc=$?; bwc__faillog bw "$rc" "$t0" '' unlock; bwc__ufail 3 "locked: unlock failed"; }
  bwc_sess_adopt "$s" || bwc__ufail 70 "could not store the session"
  s=''; BWC_HOLD=0; exec 9>&-
}
bwc_need_bw() { # idempotent: approved repo + unlocked vault (auto-unlock), else exit 5/3/4
  [[ $BWC_READY == 1 ]] && return 0
  bwc_gate
  BWC_GATED=1                                 # from here a session call that finds the key gone may unlock (bwc__session_call)
  if bwc_sess_load; then
    bwc_state
    if [[ $BWC_STATE == unlocked ]]; then BWC_READY=1; return 0; fi
  fi
  bwc_unlock_auto                             # all lock-protected work (incl. dropping stale keys) happens there
  bwc_sess_load || bwc_die 3 "locked: no session after unlock"
  BWC_READY=1
}
bwc__list_rc() { [[ $1 == 124 || $1 == 137 ]] || bwc_unlock_rc "$1"; return 1; }      # a timed-out list keeps its one retry below
bwc_list_fast() { # fast read for bw-find: approved repo, session from the keyring, `list folders` + `list items`, NO `bw status`
  # sets BWC_FOLDERS and BWC_ITEMS (two JSON arrays). If the session or either call fails: the existing unlock path once
  # (bwc_unlock_auto, which re-checks under the lock), one retry, then `bw status` maps the failure to exit 3/4, else 70.
  # stdout of a failed call is never used; rc 0 alone is not enough, both answers must be JSON arrays.
  local out list n=0
  BWC_FOLDERS='' BWC_ITEMS=''
  bwc_gate
  BWC_GATED=1
  while :; do
    if bwc_sess_load && { out=$(bwc_bw list folders) || bwc__list_rc $?; } \
       && { list=$(bwc_bw list items) || bwc__list_rc $?; } \
       && printf '%s' "$out" | bwc_jq -e 'type == "array"' >/dev/null && printf '%s' "$list" | bwc_jq -e 'type == "array"' >/dev/null; then
      BWC_FOLDERS=$out BWC_ITEMS=$list; BWC_READY=1; return 0
    fi
    out='' list=''
    if (( n++ )); then break; fi
    bwc_unlock_auto
  done
  bwc_sess_load || true                       # the key may have been replaced since it was read
  bwc_state
  case $BWC_STATE in
    unauthenticated) bwc_die 4 "unauthenticated: run bw-login first" ;;
    locked) bwc_die 3 "locked: the vault could not be unlocked" ;;
    *) bwc_die 70 "bw list failed" ;;
  esac
}

# ---- resolver ------------------------------------------------------------
bwc_folder_ids() { # $1 scope folder name; sets BWC_FOLDERS (json) and BWC_FIDS (json array of in-scope ids)
  BWC_FOLDERS=$(bwc_bw list folders) || { bwc_unlock_rc $?; bwc_die 70 "bw list folders failed"; }
  BWC_FIDS=$(printf '%s' "$BWC_FOLDERS" | S="$1" bwc_jq -c '[.[]|select(.name==$ENV.S or ((.name // "")|startswith($ENV.S+"/")))|.id]') || bwc_die 70 "jq failed"
}
bwc_folder_id() { # $1 folder name (must be the designated folder or below it); sets BWC_FID
  case $1 in "$BWC_FOLDER"|"$BWC_FOLDER"/*) ;; *) bwc_die 5 "refused by policy: folder outside '$BWC_FOLDER'" ;; esac
  bwc_need_bw
  BWC_FOLDERS=$(bwc_bw list folders) || { bwc_unlock_rc $?; bwc_die 70 "bw list folders failed"; }
  BWC_FID=$(printf '%s' "$BWC_FOLDERS" | N="$1" bwc_jq -r '[.[]|select(.name==$ENV.N)|.id][0] // empty') || BWC_FID=''
  [[ -n $BWC_FID ]] || bwc_die 6 "folder not found"
}
bwc_get_item() { # $1 exact name or UUID, $2 optional `trashed`; sets BWC_ITEM, BWC_ITEM_ID. Exit 5 (outside folder/reprompt), 6 (none/ambiguous)
  # Default: live entries only. `trashed` (bw-restore): only entries in the trash, and only by UUID (a name is exit 2).
  local ref=$1 mode=${2:-live} list ok n m
  [[ $mode == live || $mode == trashed ]] || bwc_die 70 "bad lookup mode"
  bwc_need_bw
  if [[ $ref =~ ^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$ ]]; then
    list=$(bwc_bw get item "$ref") || {
      bwc_unlock_rc $?
      # a vault that was locked or expired between the checks and this call is not "no such entry" (exit 6 would let the
      # caller carry on, e.g. create a duplicate); only an unlocked vault can say "not found". The key is read again: ours may
      # be older than the one the call used.
      bwc_sess_load || true
      bwc_state; [[ $BWC_STATE == unlocked ]] || bwc_die 3 "locked: the session ended while reading the entry"
      bwc_die 6 "not found (0 matches)"
    }
    list=$(printf '%s' "$list" | bwc_jq -c '[.]') || bwc_die 70 "jq failed"
  else
    [[ $mode == live ]] || bwc_die 2 "a UUID is required for an entry in the trash"
    list=$(bwc_bw list items --search "$ref") || { bwc_unlock_rc $?; bwc_die 70 "bw list items failed"; }
    list=$(printf '%s' "$list" | N="$ref" bwc_jq -c '[.[]|select(.name==$ENV.N)]') || bwc_die 70 "jq failed"
  fi
  # an entry in the trash is not an entry (bw get item returns trashed items by UUID); `trashed` selects the opposite set
  list=$(printf '%s' "$list" | M=$mode bwc_jq -c '[.[]|select((.deletedDate == null) == ($ENV.M == "live"))]') || bwc_die 70 "jq failed"
  n=$(printf '%s' "$list" | bwc_jq 'length') || bwc_die 70 "jq failed"
  bwc_count "$n"; (( BWC_N >= 1 )) || bwc_die 6 "not found (0 matches)"
  bwc_folder_ids "$BWC_FOLDER"
  ok=$(printf '%s' "$list" | IDS="$BWC_FIDS" bwc_jq -c '($ENV.IDS|fromjson) as $ids | [.[]|select(.folderId as $f | any($ids[]; .==$f))]') || bwc_die 70 "jq failed"
  m=$(printf '%s' "$ok" | bwc_jq 'length') || bwc_die 70 "jq failed"
  bwc_count "$m"; (( BWC_N >= 1 )) || bwc_die 5 "refused by policy: entry is outside folder '$BWC_FOLDER'"
  (( BWC_N == 1 )) || bwc_die 6 "ambiguous ($m matches)"
  # allow-list, not a deny-list: only reprompt null/absent/0 is released ("1", true, 2 ... all count as "asks again")
  printf '%s' "$ok" | bwc_jq -e '.[0] | (.reprompt == null or .reprompt == 0)' >/dev/null || bwc_die 5 "refused by policy: entry requires master-password re-prompt"
  BWC_ITEM=$(printf '%s' "$ok" | bwc_jq -c '.[0]') || bwc_die 70 "jq failed"
  BWC_ITEM_ID=$(printf '%s' "$BWC_ITEM" | bwc_jq -r '.id') || bwc_die 70 "jq failed"
}
bwc_item_value() { # $1 field spec; sets BWC_VAL (exact bytes, no added newline); rc 1 if missing/empty
  local spec=$1 f out name; BWC_VAL=''
  case $spec in
    password) f='.login.password' ;;
    username) f='.login.username' ;;
    notes) f='.notes' ;;
    uri) f='[.login.uris[]?|objects|.uri|strings][0]' ;;
    ssh-key) f='.sshKey.privateKey' ;;
    totp)
      out=$(bwc_bw get totp "$BWC_ITEM_ID" && printf x) || { bwc_unlock_rc $?; return 1; }
      out=${out%x}; BWC_VAL=${out%$'\n'}; [[ -n $BWC_VAL ]]; return ;;
    *) name=${spec#field:}; f='[.fields[]?|select(.name==$ENV.FN)|.value][0]' ;;
  esac
  out=$(printf '%s' "$BWC_ITEM" | FN="${name:-}" bwc_jq -j "$f // empty" && printf x) || return 1
  BWC_VAL=${out%x}
  [[ -n $BWC_VAL ]]
}
bwc_parse_ref() { # $1 = bw://item[/field] | bws://uuid | item ; $2 = optional field. Sets BWC_RK/RI/RF
  local rest
  BWC_RK=bw BWC_RI='' BWC_RF=${2:-password}
  case $1 in
    bws://*) BWC_RK=bws; BWC_RI=${1#bws://}; BWC_RF=''
      [[ -z ${2:-} && $BWC_RI =~ ^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$ ]] || bwc_die 2 "bad bws:// reference (needs a secret UUID, no field)" ;;
    bw://*) rest=${1#bw://}; BWC_RI=${rest%%/*}
      if [[ $rest == */* ]]; then BWC_RF=${rest#*/}; else BWC_RF=${2:-password}; fi ;;
    *) BWC_RI=$1 ;;
  esac
  [[ -n $BWC_RI ]] || bwc_die 2 "empty reference"
}
bwc_bws_get() { # $1 secret UUID; sets BWC_VAL from Secrets Manager. Exit 4 on any bws failure
  local j out; BWC_VAL=''
  bwc_gate
  command -v bws >/dev/null 2>&1 || bwc_die 4 "unauthenticated: bws is not installed"
  bwc_dpapi_get bws || bwc_die 4 "unauthenticated: Secrets Manager token not enrolled or unreadable"
  # clean environment (no BWS_SERVER_URL / proxy / CA redirect) and a time limit: a hung request must not hang the caller
  j=$( ( BWS_ACCESS_TOKEN=$BWC_SECRET bwc__clean timeout 30 bws secret get "$1" ) </dev/null 2>/dev/null ) || { BWC_SECRET=''; bwc_die 4 "unauthenticated: Secrets Manager request failed"; }
  BWC_SECRET=''
  out=$(printf '%s' "$j" | bwc_jq -j '.value // empty' && printf x) || bwc_die 70 "jq failed"
  BWC_VAL=${out%x}
  [[ -n $BWC_VAL ]] || bwc_die 6 "not found (empty secret)"
}
bwc_value() { # $1 ref|item, $2 optional field; sets BWC_VAL; exits with the contract codes on failure
  bwc_parse_ref "$@"
  if [[ $BWC_RK == bws ]]; then
    bwc_bws_get "$BWC_RI"
  else
    bwc_get_item "$BWC_RI"
    bwc_item_value "$BWC_RF" || bwc_die 6 "field not found or empty: $BWC_RF"
  fi
}

# ---- vault writes (used by bw-set and bw-capture-chrome) -----------------
# jq program: set one field on the item JSON. Inputs via $ENV (never argv): FN field, FC 1=force custom,
# NV new value, KEEP 1=keep previous, HAVEOLD 1=OLD is meaningful, OLD previous value.
BWC_JQ_SET='
def setf($n; $v; $custom):
  if ($custom|not) and $n=="password" then .login.password=$v
  elif ($custom|not) and $n=="username" then .login.username=$v
  elif ($custom|not) and $n=="totp" then .login.totp=$v
  elif ($custom|not) and $n=="notes" then .notes=$v
  else .fields=((.fields // []) | if any(.[]; .name==$n) then map(if .name==$n then .value=$v else . end) else . + [{name:$n,value:$v,type:1}] end) end;
($ENV.FC=="1") as $c
| setf($ENV.FN; $ENV.NV; $c)
| if $ENV.KEEP=="1" and $ENV.HAVEOLD=="1" then setf("previous-"+$ENV.FN; $ENV.OLD; true) else . end'
bwc_item_set_field() { # $1 field spec ("field:NAME" forces a custom field), $2 keep-previous 0|1. New value in BWC_NEW, item in BWC_ITEM
  local spec=$1 keep=${2:-0} fc=0 fn=$1 rc=0
  case $spec in uri|ssh-key) bwc_die 2 "field not settable: $spec" ;; field:*) fc=1; fn=${spec#field:} ;; esac
  [[ -n $fn ]] || bwc_die 2 "field name is empty"
  [[ -n $BWC_NEW ]] || bwc_die 5 "refused by policy: empty value; nothing changed"
  (( ${#BWC_NEW} <= 100000 )) || bwc_die 5 "refused by policy: value too large for a field (use bw-attach)"
  bwc_need_bw
  # read-modify-write under the vault lock: the item is re-read here so a concurrent writer's change is never reverted
  bwc_hold_vault
  bwc__set_locked "$spec" "$keep" "$fc" "$fn" || rc=$?
  BWC_HOLD=0; exec 9>&-
  BWC_VAL=''
  return "$rc"
}
bwc_recheck_policy() { # $1 fresh JSON of BWC_ITEM_ID, read under the vault lock; exit 5 when folder or re-prompt changed since bwc_get_item
  printf '%s' "$1" | IDS=$BWC_FIDS bwc_jq -e '(.reprompt == null or .reprompt == 0) and (.folderId as $f | any(($ENV.IDS|fromjson)[]; . == $f))' >/dev/null \
    || bwc_die 5 "refused by policy: the entry changed (folder or re-prompt) since it was read; nothing changed"
}
bwc__set_locked() { # caller holds the vault lock (BWC_HOLD=1); rebuilds from a fresh read, not the caller's snapshot
  local spec=$1 keep=$2 fc=$3 fn=$4 old='' haveold=0 json res fresh
  fresh=$(bwc_bw get item "$BWC_ITEM_ID") || return 1
  printf '%s' "$fresh" | ID=$BWC_ITEM_ID bwc_jq -e '.id == $ENV.ID and .deletedDate == null' >/dev/null || return 1      # an entry trashed since the check is not written back
  bwc_recheck_policy "$fresh"
  # without Premium `bw edit item` unarchives the entry and prints a notice before the JSON: the value is stored but reads as a failure
  printf '%s' "$fresh" | bwc_jq -e '.archivedDate == null' >/dev/null \
    || bwc_die 5 "refused by policy: the entry is archived (unarchive it in the Bitwarden app first); nothing changed"
  BWC_ITEM=$(printf '%s' "$fresh" | bwc_jq -c '.') || return 1
  if [[ $keep == 1 ]] && bwc_item_value "$spec"; then old=$BWC_VAL; haveold=1; fi
  BWC_VAL=''
  json=$(printf '%s' "$BWC_ITEM" | FN=$fn FC=$fc NV=$BWC_NEW OLD=$old HAVEOLD=$haveold KEEP=$keep bwc_jq -c "$BWC_JQ_SET") || return 1
  printf '%s' "$json" | bwc_item_write || return 1
}
bwc_item_write() { # stdin: the complete item JSON; writes it back to BWC_ITEM_ID with `bw edit item`. Caller holds the vault lock. rc 1 on failure
  local res
  res=$(base64 -w0 | bwc_bw_in edit item "$BWC_ITEM_ID") || return 1
  printf '%s' "$res" | ID=$BWC_ITEM_ID bwc_jq -e '.id == $ENV.ID' >/dev/null || return 1
}
# Entry name rule for bw-rename (usage error, exit 2): 1..120 printable ASCII characters (0x20-0x7E, the documented naming rule: no
# look-alike letters, no U+2028, no control, bidi or format character), no `/`, no leading or trailing space, and not UUID-shaped
# (bwc_get_item reads any UUID-shaped ITEM as an id, so such a name could never be addressed by name). Pure bash: no python3 needed.
bwc_name_ok() { # $1 candidate name; rc 0 ok, 1 not allowed
  local LC_ALL=C
  [[ -n $1 && ${#1} -le 120 && $1 != */* && $1 != " "* && $1 != *" " ]] || return 1
  [[ $1 =~ ^[\ -~]+$ ]] || return 1
  if [[ $1 =~ ^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$ ]]; then return 1; fi
  return 0
}

# ---- Chrome helpers ---------------------------------------------------------
bwc__private_host() { # localhost or a strict dotted-quad IPv4 literal in 127/8, 10/8, 172.16/12, 192.168/16 (the set lib/bw_cdp.py enforces)
  local o1 o2 o3 o4
  [[ $1 == localhost ]] && return 0
  [[ $1 =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] || return 1
  o1=${BASH_REMATCH[1]} o2=${BASH_REMATCH[2]} o3=${BASH_REMATCH[3]} o4=${BASH_REMATCH[4]}
  (( o1 <= 255 && o2 <= 255 && o3 <= 255 && o4 <= 255 )) || return 1
  (( o1 == 127 || o1 == 10 || (o1 == 172 && o2 >= 16 && o2 <= 31) || (o1 == 192 && o2 == 168) ))
}
bwc_cdp_url() { # sets BWC_CDP. Never launches or kills Chrome.
  # The resolver is part of this toolkit, never a caller-supplied path or environment variable: its answer decides where
  # the typed values go.
  local resolver=$BWC_ROOT/lib/resolve-windows-host host port=${BITWARD_CDP_PORT:-19222}
  [[ -x $resolver ]] || bwc_die 70 "lib/resolve-windows-host is missing or not executable"
  # 1024..65535 and not 9222: 9222 is the conventional port of a real-profile Chrome; the automation Chrome uses its own (19222)
  [[ $port =~ ^[0-9]{1,5}$ ]] && (( 10#$port >= 1024 && 10#$port <= 65535 && 10#$port != 9222 )) \
    || bwc_die 2 "bad BITWARD_CDP_PORT (use a port number 1024..65535, not 9222)"
  # env -i keeps BASH_ENV, ENV, SHELLOPTS, BASHOPTS and BASH_FUNC_* from reaching the resolver, since its answer decides
  # where the typed values go.
  host=$(env -i PATH="$PATH" HOME="$HOME" "$resolver" 2>/dev/null | bwc_jq -r '.windows_target // empty') || host=''
  [[ $host =~ ^[A-Za-z0-9.-]+$ ]] || bwc_die 70 "cannot resolve the Windows host"
  bwc__private_host "$host" || bwc_die 70 "the Windows host is not a loopback or private IPv4 address; refusing to send values there"
  BWC_CDP=http://$host:$((10#$port))
  curl -s --noproxy '*' -m 3 -o /dev/null "$BWC_CDP/json/version" || bwc_die 70 "automation Chrome is not running (or not reachable); start it and open the page first"
}
bwc_item_origins() { # sets BWC_ORIGINS: json array of scheme://host[:port] from the item's http(s) URIs (userinfo/path dropped; a URI with '@' after the authority cut and '@' or ':' in the authority is dropped, same rule as lib/bw_find.py)
  # null or non-string URIs, a null login or a non-array uris list are skipped, never an error
  BWC_ORIGINS=$(printf '%s' "$BWC_ITEM" | bwc_jq -c '[(.login|objects|.uris|arrays|.[]|objects|.uri|strings)
    | select(test("^[^:/]+://[^/?#]*[@:][^/?#]*[/?#].*@"; "s") | not)
    | capture("^(?<s>https?)://(?:[^/?#]*@)?(?<h>[A-Za-z0-9._-]+|\\[[0-9A-Fa-f:.]+\\])(?::(?<p>[0-9]+))?")
    | "\(.s)://\(.h)" + (if .p then ":" + .p else "" end)] | unique') || bwc_die 70 "jq failed"
}
