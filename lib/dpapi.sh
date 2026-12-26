# shellcheck shell=bash
# Windows DPAPI (CurrentUser) from WSL via powershell.exe. Plaintext only ever on stdin/stdout, never argv.
# Ciphertext files: ${DPAPI_DIR}/NAME.dpapi, mode 600. Sourced; do not run.
set +x
# `local` keeps the export attribute of an inherited variable: an ambient `export b=x` would put the base64 of the plaintext
# (b) or the ciphertext (c) into the environment of powershell.exe and base64. err and e hold a failed call's stderr.
unset b c err e
DPAPI_DIR=${DPAPI_DIR:-$HOME/.config/bitward/keys}

# wslpath by absolute path (a planted wslpath would name the PowerShell that sees the plaintext at enrolment)
if [[ -x /usr/bin/wslpath ]]; then DPAPI_WSLPATH=/usr/bin/wslpath; else DPAPI_WSLPATH=wslpath; fi

# ---- failure log (for the PowerShell call below and for the bw calls in bw-common.sh) ----
# A failed call leaves one line in failures.log (mode 600, kept under 64 KiB): time, tool, verb, exit code, seconds and a class.
# Its stderr goes to a 600 file under BWC_RUN that is unlinked before the call starts, is matched for the class and is never written.
bwc__errfile() { # sets BWC_EF: a new empty mode 600 file for one call's stderr, /dev/null when there is none to have
  local f
  BWC_EF=/dev/null
  [[ -n ${BWC_RUN:-} ]] || return 0
  f=$BWC_RUN/err.$BASHPID.$RANDOM
  if ( umask 077; set -C; : >"$f" ) 2>/dev/null; then BWC_EF=$f; fi
}
# a caller's `VAR=secret bwc_bw ...` stays exported for everything started inside that call: drop these before starting a helper
bwc__nosecrets() { unset BWC_PW BW_CLIENTID BW_CLIENTSECRET BWS_ACCESS_TOKEN BW_SESSION; }
bwc__errdrop() { # unlinks BWC_EF; the descriptors already open on it keep working
  [[ $BWC_EF == /dev/null ]] || ( bwc__nosecrets; exec rm -f -- "$BWC_EF" ) >/dev/null 2>&1 || true
}
# $1 bw|dpapi, $2 exit code, $3 $SECONDS at the start, $4 the call's stderr, $5.. the call's words (only the verb is kept).
# Never changes the caller's exit code or stdout; a failure to log is silent.
bwc__faillog() {
  (
    umask 077; bwc__nosecrets
    case ${5:-} in
      get|list|create|edit|delete|restore) v=$5; case ${6:-} in item|items|folders|template|totp|attachment) v+=" $6" ;; esac ;;
      status|login|logout|unlock|lock|sync|generate|encode|protect|unprotect) v=$5 ;;
      *) v=other ;;
    esac
    e=$'\n'${4,,}
    if [[ $e == *utilacceptvsock* || $e == *accept4* || $e == *utilbindvsock* ]]; then c=interop
    elif [[ $2 == 124 || $2 == 137 ]]; then c=timeout
    elif [[ $e == *'not logged in'* || $e == *'logged out'* ]]; then c=logged-out
    elif [[ $e == *'vault is locked'* || $e == *'master password is required'* || $e == *$'\n'locked* ]]; then c=locked
    elif [[ $e == *'out of memory'* || $e == *'cannot allocate memory'* || $e == *enomem* || $e == *outofmemory* ]]; then c=memory
    elif [[ $e == *econnrefused* || $e == *econnreset* || $e == *enotfound* || $e == *etimedout* || $e == *eai_again* || $e == *ehostunreach* \
         || $e == *enetunreach* || $e == *getaddrinfo* || $e == *'fetch failed'* || $e == *'socket hang up'* ]]; then c=network
    elif [[ $e == *'not found.'* ]]; then c=not-found
    else c=other; fi
    d=$HOME/.local/state/bitward; f=$d/failures.log      # not the config directory: agents may never read that one, and they must read this
    [[ -d $d ]] || mkdir -p -- "$d" || exit 0
    [[ ! -L $d && ! -L $f ]] && [[ ! -e $f || -f $f ]] || exit 0
    printf -v now '%(%Y-%m-%dT%H:%M:%S%z)T' -1
    printf '%s %s "%s" rc=%s secs=%s class=%s\n' "$now" "$1" "$v" "$2" "$(( SECONDS - $3 ))" "$c" >>"$f" || exit 0
    chmod 600 -- "$f"
    n=$(stat -c %s -- "$f") && (( n >= 65536 )) || exit 0
    t=$f.$BASHPID      # taken here: inside the pipeline BASHPID is another process
    tail -c 32768 -- "$f" | tail -n +2 >"$t" && mv -f -- "$t" "$f" || rm -f -- "$t"
  ) </dev/null >/dev/null 2>&1 || true
}

dpapi__ps() { # $1 = fixed PowerShell text (no secrets), $2 protect|unprotect (for the failure log); stdin passes through; stdout = result
  local ps='' limit=60 err='' rc=0 st=0 t0=$SECONDS # limit, seconds: a hung PowerShell would hold the vault lock for every agent; a timeout is an ordinary DPAPI failure
  [[ -z ${BITWARD_INSTANCE:-} ]] || limit=${BITWARD_DPAPI_TIMEOUT:-60}      # test seam only, like the stand-in below
  # powershell.exe is NOT looked up through PATH (a planted one would see the master password and API key at bw-enroll).
  # Test seam only: with BITWARD_INSTANCE set (the sandbox hook) a PATH stand-in is honoured first.
  [[ -z ${BITWARD_INSTANCE:-} ]] || ps=$(command -v powershell.exe 2>/dev/null || true)
  [[ -n $ps ]] || ps=$("$DPAPI_WSLPATH" 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe') || return 1
  # --foreground: PowerShell stays in the caller's process group, so Ctrl-C or a TERM to the group ends it and frees the vault lock
  bwc__errfile
  { bwc__errdrop
    if ( cd "$("$DPAPI_WSLPATH" 'C:\')" && timeout --foreground -k 5 "$limit" "$ps" -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "$1" 2>&4 4>&- 5<&- ) | tr -d '\r'
    then rc=0 st=${PIPESTATUS[0]}; else rc=$? st=${PIPESTATUS[0]}; fi
    (( st == 0 )) || IFS= read -r -d '' -n 16384 -u 5 err || true
  } 4>"$BWC_EF" 5<"$BWC_EF"
  (( st == 0 )) || bwc__faillog dpapi "$st" "$t0" "$err" "$2"
  return "$rc"
}

dpapi_protect() { # stdin plaintext -> stdout base64 ciphertext; rc 2 on empty input
  local b
  b=$(base64 -w0)
  [[ -n $b ]] || return 2
  printf '%s' "$b" | dpapi__ps 'Add-Type -AssemblyName System.Security; $b=[Convert]::FromBase64String([Console]::In.ReadToEnd().Trim()); [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect($b,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser))' protect
}

dpapi_unprotect() { # stdin base64 ciphertext -> stdout plaintext bytes; rc != 0 on any failure
  local c
  c=$(cat)
  [[ -n $c ]] || return 2
  printf '%s' "$c" | dpapi__ps 'Add-Type -AssemblyName System.Security; $b=[Convert]::FromBase64String([Console]::In.ReadToEnd().Trim()); [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Unprotect($b,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser))' unprotect | base64 -d
}

dpapi_store() { # $1 name [a-z0-9-]+ ; stdin plaintext ; writes $DPAPI_DIR/NAME.dpapi (600) atomically
  local n=$1 t
  [[ $n =~ ^[a-z0-9-]+$ ]] || return 2
  ( umask 077; mkdir -p "$DPAPI_DIR" ) || return 1
  t=$(mktemp "$DPAPI_DIR/.$n.XXXXXX") || return 1
  if dpapi_protect >"$t" && [[ -s $t ]]; then
    chmod 600 "$t" && mv -f "$t" "$DPAPI_DIR/$n.dpapi"
  else
    rm -f "$t"; return 1
  fi
}

dpapi_load() { # $1 name ; stdout plaintext ; rc 1 if missing or undecryptable
  [[ $1 =~ ^[a-z0-9-]+$ && -f $DPAPI_DIR/$1.dpapi ]] || return 1
  dpapi_unprotect <"$DPAPI_DIR/$1.dpapi"
}
