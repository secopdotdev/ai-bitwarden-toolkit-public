#!/usr/bin/env bash
# Smoke: the failure log. A failed bw or DPAPI call leaves ONE line in ~/.local/state/bitward/failures.log: time, tool, verb,
# exit code, seconds and a class. Never a further argument, never the stderr text. Sandbox only: stand-in bw and powershell.exe, dummy values.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up; R=$STUB_ROOT; S=$STUB_DIR; D=$R/tests/drv.sh
LOG=$HOME/.local/state/bitward/failures.log
RUN=$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE

mkdir -p "$T/shim" "$T/spy"; chmod 755 "$T/shim" "$T/spy"
# stand-in bw: keeps its stdin, notes any stderr file still visible by name, writes $S/bw.err to stderr, prints a line, exits $S/bw.rc
printf '#!/bin/sh\n[ -t 0 ] || cat >"%s/bw.in"\nls "%s" | grep "^err\\." >>"%s/visible"\nprintf "partial-stdout\\n"\ncat "%s/bw.err" >&2\n[ -f "%s/bw.sleep" ] && exec sleep 5\nexit "$(cat "%s/bw.rc")"\n' "$S" "$RUN" "$S" "$S" "$S" "$S" >"$T/shim/bw"
# stand-in powershell.exe (honoured because BITWARD_INSTANCE is set)
printf '#!/bin/sh\ncat >/dev/null\ncat "%s/ps.err" >&2\n[ -f "%s/ps.sleep" ] && exec sleep 5\nexit "$(cat "%s/ps.rc")"\n' "$S" "$S" "$S" >"$T/shim/powershell.exe"
chmod +x "$T/shim/bw" "$T/shim/powershell.exe"
export PATH=$T/shim:$PATH

bwfail() { printf '%s\n' "$1" >"$S/bw.err"; printf '%s' "$2" >"$S/bw.rc"; rm -f "$LOG"; }
psfail() { printf '%s\n' "$1" >"$S/ps.err"; printf '%s' "$2" >"$S/ps.rc"; rm -f "$LOG"; }
lines() { if [[ -f $LOG ]]; then wc -l <"$LOG"; else echo 0; fi; }
# one line, in exactly this shape: line TOOL VERB RC CLASS
line() { [[ $(lines) == 1 ]] && grep -Eqx "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}[+-][0-9]{4} $1 \"$2\" rc=$3 secs=[0-9]+ class=$4" "$LOG"; }
nosecret() { ! grep -q dummy-secret "$LOG"; }
CALL='rc=0; out=$(bwc_bw get item dummy-secret-arg) || rc=$?; echo "rc=$rc out=$out"'

# ---- a success logs nothing ----
bwfail '' 0
chk bw-success 0 "$D" "$CALL"; has "rc=0 out=partial-stdout"
ok "a successful bw call logs nothing" test ! -e "$LOG"

# ---- a failing bw: one classed line; exit code and stdout as before; stderr neither shown nor logged ----
: >"$S/visible"; bwfail 'dummy-secret-stderr: Vault is locked.' 3
chk bw-fail 0 "$D" "$CALL"; has "rc=3 out=partial-stdout"; hasnot dummy-secret
ok "one line: bw, get item, rc 3, locked" line bw 'get item' 3 locked
ok "no argument and no stderr text in the log" nosecret
ok "the log is mode 600" test "$(stat -c %a "$LOG")" = 600
ok "the stderr file was unlinked before the call ran" test ! -s "$S/visible"
ok "no stderr file is left behind" bash -c "! compgen -G '$RUN/err.*'"
bwfail 'x' 3
chk bw-fail-direct 0 "$D" 'bwc_bw list folders >/dev/null || echo "rc=$?"; bwc_bw list folders >/dev/null || echo "again=$?"'; has rc=3; has again=3
ok "two calls in the main shell: two lines" test "$(lines)" = 2
bwfail 'x' 1
chk bw-fail-set-e 70 "$D" 'bwc_bw sync; echo NOT-REACHED'; hasnot NOT-REACHED
ok "an unchecked failing call still ends the script (70), with its line" line bw sync 1 other
bwfail 'dummy-secret-stderr' 1
chk bw-in-fail 0 "$D" 'printf dummy-payload | bwc_bw_in edit item dummy-secret-id || echo "rc=$?"'; has rc=1
ok "one line: bw, edit item" line bw 'edit item' 1 other
ok "bwc_bw_in still hands stdin to bw" test "$(cat "$S/bw.in")" = dummy-payload

# ---- the classes ----
while IFS='|' read -r want code msg; do
  bwfail "$msg" "$code"
  chk "class-$want-$code" 0 "$D" "$CALL"; has "rc=$code "
  ok "class $want (rc $code)" line bw 'get item' "$code" "$want"
done <<'EOF'
interop|1|<3>WSL (123 - ) ERROR: UtilAcceptVsock:250: accept4 failed 110
interop|1|<3>WSL (123 - ) ERROR: UtilBindVsock:300: socket operation failed
timeout|124|
timeout|137|
locked|1|locked
locked|1|Vault is locked.
logged-out|1|You are not logged in.
not-found|1|Not found.
network|1|request to https://vault.example.test failed, reason: connect ECONNREFUSED 127.0.0.1:443
memory|134|FATAL ERROR: Reached heap limit Allocation failed - JavaScript heap out of memory
other|1|dummy-secret-stderr something odd
EOF
bwfail '' 1; : >"$S/bw.sleep"
chk bw-real-timeout 0 "$D" 'BWC_BW_TIMEOUT=1; rc=0; bwc_bw sync >/dev/null || rc=$?; echo "rc=$rc"'; has rc=124
ok "a timed-out call: class timeout, its seconds counted" bash -c "grep -Eq ' bw \"sync\" rc=124 secs=[1-9][0-9]* class=timeout\$' '$LOG'"
rm -f "$S/bw.sleep"

# ---- the verb never carries a further argument ----
verb() { # WANT args...
  local want=$1; shift; bwfail x 1
  chk "verb-$want" 0 "$D" "bwc_bw $* >/dev/null || true"
  ok "verb of 'bw $*' is $want" line bw "$want" 1 other
  ok "no argument of 'bw $*' in the log" nosecret
}
verb 'list items' list items --search dummy-secret-name
verb 'get totp' get totp dummy-secret-id
verb 'get' get dummy-secret-thing
verb 'login' login --apikey dummy-secret-arg
verb 'unlock' unlock --passwordenv dummy-secret-arg --raw
verb 'other' dummy-secret-word

# ---- the secrets passed to bw in its environment reach none of the helpers that log ----
for t in rm stat chmod tail mv; do
  printf '#!/bin/sh\necho %s >>"%s/spy.ran"\ntr "\\0" "\\n" </proc/$$/environ | grep -E "^(BWC_PW|BW_CLIENTID|BW_CLIENTSECRET|BWS_ACCESS_TOKEN|BW_SESSION)=" >>"%s/spy.leak"\nexec "%s" "$@"\n' "$t" "$T" "$T" "$(command -v "$t")" >"$T/spy/$t"; chmod +x "$T/spy/$t"
done
bwfail x 1; yes 'old line' | head -c 70000 >"$LOG"; : >"$T/spy.ran"; : >"$T/spy.leak"
PATH="$T/spy:$PATH" chk env-leak 0 "$D" 'BWC_PW=dummy-secret-pw BW_CLIENTID=dummy-secret-ci BW_CLIENTSECRET=dummy-secret-cs bwc_bw unlock --raw >/dev/null || true'
ok "the helpers did run (rm, and the trim of the full log)" bash -c "grep -qx rm '$T/spy.ran' && grep -qx tail '$T/spy.ran'"
ok "none of them saw a secret in its environment" test ! -s "$T/spy.leak"

# ---- the log stays under 64 KiB and keeps the newest lines ----
bwfail x 1; yes 'old line' | head -c 70000 >"$LOG"
chk trim 0 "$D" "$CALL"
ok "the log is under 64 KiB" test "$(stat -c %s "$LOG")" -lt 65536
ok "no trim file is left behind" bash -c "! compgen -G '$LOG.*'"
ok "the newest line is the last one" bash -c "tail -n 1 '$LOG' | grep -q 'class=other\$'"
ok "older lines are kept, whole ones only" bash -c "[[ \$(head -n 1 '$LOG') == 'old line' && \$(grep -c '^old line\$' '$LOG') -gt 100 ]]"
ok "still mode 600" test "$(stat -c %a "$LOG")" = 600

# ---- a failure to log is silent and changes nothing ----
bwfail x 3; mkdir "$LOG"
chk log-is-a-directory 0 "$D" "$CALL"
ok "same exit code and stdout, not a word more" test "$(cat "$T/out")" = "rc=3 out=partial-stdout"
rmdir "$LOG"; bwfail x 3; : >"$T/victim"; ln -s "$T/victim" "$LOG"
chk log-is-a-symlink 0 "$D" "$CALL"
ok "same output" test "$(cat "$T/out")" = "rc=3 out=partial-stdout"
ok "nothing is written through a symlink" test ! -s "$T/victim"
rm -f "$LOG"; : >"$LOG"; chmod 400 "$LOG"
chk log-read-only 0 "$D" "$CALL"
ok "same output" test "$(cat "$T/out")" = "rc=3 out=partial-stdout"
rm -f "$LOG"

# ---- DPAPI: a failing powershell.exe ----
psfail '<3>WSL (123 - ) ERROR: UtilAcceptVsock:250: accept4 failed 110 dummy-secret-stderr' 3
chk dpapi-protect-fail 0 "$D" 'rc=0; out=$(printf %s dummy-secret-plain | dpapi_protect) || rc=$?; echo "rc=$rc out=$out"'; has "rc=3 out="; hasnot dummy-secret
ok "one line: dpapi, protect, rc 3, interop" line dpapi protect 3 interop
ok "no plaintext and no stderr text in the log" nosecret
psfail 'dummy-secret-stderr Key not valid for use in specified state.' 1
chk dpapi-unprotect-fail 0 "$D" 'rc=0; printf %s ZHVtbXk= | dpapi_unprotect || rc=$?; echo "rc=$rc"'; has rc=1; hasnot dummy-secret
ok "one line: dpapi, unprotect, rc 1, other" line dpapi unprotect 1 other
ok "no stderr file is left behind" bash -c "! compgen -G '$RUN/err.*'"
psfail '' 0
chk dpapi-success 0 "$D" 'printf %s dummy-secret-plain | dpapi_protect'
ok "a successful DPAPI call logs nothing" test ! -e "$LOG"
psfail '' 0; : >"$S/ps.sleep"
BITWARD_DPAPI_TIMEOUT=1 chk dpapi-timeout 0 "$D" 'rc=0; printf %s dummy-secret-plain | dpapi_protect || rc=$?; echo "rc=$rc"'; has rc=124
ok "one line: dpapi, protect, rc 124, timeout" line dpapi protect 124 timeout
rm -f "$S/ps.sleep"

# ---- the interactive unlock keeps its stderr on the terminal; the failure is still logged (classed by exit code alone) ----
bwfail 'dummy-tty-text' 1
chk interactive-unlock-fail 3 script -qec "'$D' bwc_unlock_interactive" /dev/null; has dummy-tty-text
ok "the unlock failure has its line" bash -c "grep -Eq ' bw \"unlock\" rc=1 secs=[0-9]+ class=other\$' '$LOG'"
ok "and no terminal text is in the log" bash -c "! grep -q dummy-tty '$LOG'"
stub_down
