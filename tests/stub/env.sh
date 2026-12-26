# shellcheck shell=bash
# Tests assume NO controlling terminal (bwc_need_tty probes /dev/tty). From a real terminal, re-exec the calling test in a new
# session without one. Cases that need a terminal use `script -qec`, which makes its own pty. Children inherit SMOKE_DETACHED.
if [[ -z ${SMOKE_DETACHED:-} ]] && ( : </dev/tty ) 2>/dev/null; then
  command -v setsid >/dev/null 2>&1 || { echo "tests/stub/env.sh: setsid (util-linux) is required to run the tests from a terminal" >&2; exit 1; }
  [[ -f $0 ]] || { echo "tests/stub/env.sh: run the tests as scripts (bash tests/smoke-N.sh), not sourced into a terminal shell" >&2; return 1 2>/dev/null || exit 1; }
  export SMOKE_DETACHED=1; exec setsid -w "$BASH" "$0" "$@"
fi
# Source me:  . tests/stub/env.sh ; stub_up ; ...checks... ; stub_down
# Builds a throwaway sandbox: stub bw/bws on PATH, private config dir, instance-suffixed keyring/timer.
# Dummy values only. Real DPAPI is used for the dummy enrolment (needs powershell.exe).
STUB_HERE=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
STUB_ROOT=$(cd "$STUB_HERE/../.." && pwd -P)
stub_up() { # [enroll]  creates $T, exports the sandbox env, approves $T/repo (a git repo)
  T=$(mktemp -d "${XDG_RUNTIME_DIR:?}/bitward-test.XXXXXX")
  # The toolkit reads its config from $HOME/.config/bitward (no env override), so the sandbox is a scratch HOME.
  # XDG_CONFIG_HOME is only a name the checks use for that directory.
  export STUB_OLDHOME=$HOME; export HOME=$T/hm; export STUB_DIR=$T/stub XDG_CONFIG_HOME=$T/hm/.config BITWARD_INSTANCE=t$$ BITWARD_TTL=2m
  mkdir -p "$STUB_DIR" "$XDG_CONFIG_HOME/bitward/keys" "$T/repo" "$T/bin" "$T/unappr"   # unappr: a cwd that is not an approved repo (and not $T, which holds the stub bin that PATH hardening drops under the cwd)
  cp "$STUB_HERE/items.json" "$STUB_DIR/items.json"
  mkdir -p "$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE"; printf '%s' "$STUB_DIR" >"$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/stub-dir"
  ln -s "$STUB_HERE/bw" "$T/bin/bw"; ln -s "$STUB_HERE/bws" "$T/bin/bws"
  export PATH=$T/bin:$PATH
  # bw-env-set loads its merge helper from <toolkit root>/../ai-dotenv-cli-toolkit/src (no env override), so tests that
  # run it use a scratch copy of the toolkit ($STUB_TK) with a private copy of that sibling beside it ($STUB_IMP).
  # bw_common.py refuses a group/world-writable tree. The real sibling is only read, never modified; ENV_TOOLKIT_REAL
  # (test stub only) names another place to copy its src/ from.
  export STUB_TK=$T/tk/ai-bitwarden-toolkit STUB_IMP=$T/tk/ai-dotenv-cli-toolkit/src
  mkdir -p "$STUB_TK" "${STUB_IMP%/src}" && cp -r "$STUB_ROOT/bin" "$STUB_ROOT/lib" "$STUB_ROOT/tests" "$STUB_TK/" \
    && cp -r "${ENV_TOOLKIT_REAL:-$STUB_ROOT/../ai-dotenv-cli-toolkit/src}" "$STUB_IMP" \
    && rm -rf "$STUB_IMP/env_toolkit/__pycache__" && chmod -R go-w "$T/tk"
  ( cd "$T/repo" && git init -q && printf '.env*\nout/\n' >.gitignore && git add .gitignore \
    && git -c user.name=t -c user.email=t@t commit -qm init )
  printf '%s\n' "$(cd "$T/repo" && pwd -P)" >"$XDG_CONFIG_HOME/bitward/approved-repos"
  if [[ ${1:-} == enroll ]]; then
    ( DPAPI_DIR=$XDG_CONFIG_HOME/bitward/keys; source "$STUB_ROOT/lib/dpapi.sh"
      printf '%s' dummy-master-pw | dpapi_store master && printf '%s' dummy-client-id | dpapi_store clientid \
        && printf '%s' dummy-client-secret | dpapi_store clientsecret && printf '%s' dummy-bws-token | dpapi_store bws ) || {
      echo "tests/stub/env.sh: the dummy enrolment failed (DPAPI through powershell.exe); stopping, run the test again" >&2
      STUB_FAILED=1; stub_down; exit 1; }
  fi
  cd "$T/repo" || return 1
}
chk() { # [STUB_IN=text | STUB_INFILE=path] chk DESC WANT_RC cmd...   stdin = text/file (default empty); output kept in $T/out
  local desc=$1 want=$2 rc=0; shift 2
  if [[ -n ${STUB_INFILE:-} ]]; then "$@" <"$STUB_INFILE" >"$T/out" 2>&1 || rc=$?
  else printf '%s' "${STUB_IN:-}" | "$@" >"$T/out" 2>&1 || rc=$?; fi
  if [[ $rc == "$want" ]]; then echo "PASS $desc"; else echo "FAIL $desc (rc=$rc, want $want)"; STUB_FAILED=1; fi
}
ok() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "PASS $d"; else echo "FAIL $d"; STUB_FAILED=1; fi; }
has() { if grep -qF -- "$1" "$T/out"; then echo "PASS output has: $1"; else echo "FAIL output lacks: $1"; STUB_FAILED=1; fi; }
hasnot() { if grep -qF -- "$1" "$T/out"; then echo "FAIL output has: $1"; STUB_FAILED=1; else echo "PASS output lacks: $1"; fi; }
# Exported-secret helpers: shims that log which ambient-style lowercase variables (name=value) were exported to a child.
# Every name is pre-set to AMBIENT; a child that sees any other value was handed a toolkit secret through an exported variable.
STUB_LEAK_VARS="s cid csec j out old fresh json res list ok pw note existing tmpl sval master bwst b c v"
stub_leakenv() { local v; for v in $STUB_LEAK_VARS; do printf '%s=AMBIENT ' "$v"; done; }   # word-split into `env` args
stub_leakshims() { # LOGFILE DIR: DIR/<cmd> logs any STUB_LEAK_VARS name exported to <cmd>, then runs the real one; prepend DIR to PATH
  local log=$1 dir=$2 n real re=${STUB_LEAK_VARS// /|}
  mkdir -p "$dir"; : >"$log"
  for n in bw keyctl jq base64 flock systemd-run systemctl powershell.exe; do
    real=$(command -v "$n" 2>/dev/null) || continue
    printf '#!/bin/sh\ntr "\\0" "\\n" </proc/$$/environ | grep -E "^(%s)=" >>"%s"\nexec "%s" "$@"\n' "$re" "$log" "$real" >"$dir/$n"
    chmod +x "$dir/$n"
  done
}
stub_down() {
  cd "$STUB_ROOT" || return 1
  keyctl search @u user "bitward:session:$BITWARD_INSTANCE" 2>/dev/null | xargs -r keyctl invalidate >/dev/null 2>&1
  systemctl --user stop "bitward-autolock-$BITWARD_INSTANCE.timer" >/dev/null 2>&1
  [[ -n ${T:-} && $T == */bitward-test.* ]] && rm -rf "$T" "$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE"
  export HOME=$STUB_OLDHOME; unset STUB_DIR STUB_TK STUB_IMP BITWARD_INSTANCE BITWARD_TTL XDG_CONFIG_HOME STUB_OLDHOME T
  if [[ -n ${STUB_FAILED:-} ]]; then echo "SOME FAILED"; return 1; fi
  echo "ALL PASS"
}
