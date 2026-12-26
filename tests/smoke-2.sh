#!/usr/bin/env bash
# Smoke: bw-approve, bw-enroll, bw-login, bw-lock, bw-unlock, bw-status. Terminal prompts are driven through `script`.
# Optional: EXPIRY=1 adds a ~70 s check that the auto-lock timer locks by itself.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up; R=$STUB_ROOT; kn="bitward:session:$BITWARD_INSTANCE"; k=$XDG_CONFIG_HOME/bitward/keys; f=$XDG_CONFIG_HOME/bitward/approved-repos
Y=$'y\n'; rm -f "$f"
# bw-approve's confirmation is a Windows dialog (bwc_win_confirm); the checks drive it through a copy of the tree whose
# confirm reads y/n from the terminal. The real function is checked statically below (it would pop a dialog here).
RA=$T/ra; mkdir -p "$RA"; cp -r "$R/bin" "$R/lib" "$RA/"
printf '\nbwc_win_confirm() { local a=""; printf x >>"%s/confirm.log"; IFS= read -r a </dev/tty || return 1; [[ $a == y || $a == Y ]]; }\n' "$T" >>"$RA/lib/bw-common.sh"
echo "-- approve"
chk approve-no-tty 2 "$R/bin/bw-approve" add; has "no terminal"
chk approve-list-empty 0 "$R/bin/bw-approve" list; has "(none)"
STUB_IN=$'n\n' chk approve-declined 2 script -qec "$RA/bin/bw-approve add" /dev/null
STUB_IN=$Y chk approve 0 script -qec "$RA/bin/bw-approve add" /dev/null; has "add: $T/repo"; ok "approvals file 600" test "$(stat -c %a "$f")" = 600
chk list-current 0 "$R/bin/bw-approve" list; has "$T/repo  (current)"
STUB_IN=$Y chk refuse-home 5 script -qec "cd $HOME && $RA/bin/bw-approve add" /dev/null
ok "approve uses the Windows confirm, not a terminal prompt" bash -c "grep -q bwc_win_confirm '$R/bin/bw-approve' && ! grep -q bwc_prompt '$R/bin/bw-approve'"
ok "Windows confirm uses the fixed System32 path and the absolute wslpath, not PATH" bash -c "sed -n '/^bwc_win_confirm()/,/^}/p' '$R/lib/bw-common.sh' | grep -q \"DPAPI_WSLPATH\\\" 'C:.Windows.System32\" && ! sed -n '/^bwc_win_confirm()/,/^}/p' '$R/lib/bw-common.sh' | grep -Eq 'command -v|[^_]wslpath' && grep -qF 'DPAPI_WSLPATH=/usr/bin/wslpath' '$R/lib/dpapi.sh'"
echo "-- enroll"
chk enroll-no-tty 2 "$R/bin/bw-enroll"; ok "nothing stored" test -z "$(ls -A "$k")"
STUB_IN=$'\ncid\ncsec\n\n' chk enroll-needs-master 2 script -qec "$R/bin/bw-enroll" /dev/null; ok "nothing stored" test -z "$(ls -A "$k")"
STUB_IN=$'dummy-master\ndummy-cid\ndummy-csec\ndummy-bwst\n' chk enroll 0 script -qec "$R/bin/bw-enroll" /dev/null; has "enrolled: master clientid clientsecret bws"
for n in master clientid clientsecret bws; do ok "$n.dpapi 600 and not plaintext" bash -c "[[ \$(stat -c %a '$k/$n.dpapi') == 600 ]] && ! grep -q dummy '$k/$n.dpapi'"; done
echo "-- login"
chk login-no-tty 2 "$R/bin/bw-login"; ok "no login without terminal" test ! -e "$STUB_DIR/loggedin"
chk login 0 script -qec "$R/bin/bw-login" /dev/null; has "logged in"; ok "stub saw API-key login" test -e "$STUB_DIR/loggedin"
chk login-again 0 script -qec "$R/bin/bw-login" /dev/null; has "already logged in"
echo "-- lock (no session)"
chk lock-idempotent 0 "$R/bin/bw-lock"; has locked; chk lock-bad-arg 2 "$R/bin/bw-lock" --nope
echo "-- unlock"
chk unlock-unapproved 5 bash -c "cd $T/unappr && $R/bin/bw-unlock"; has "not approved"
chk unlock-bad-ttl 2 "$R/bin/bw-unlock" --ttl 5x
chk unlock-auto 0 "$R/bin/bw-unlock" --ttl 5m; has "unlocked until"; hasnot dummy-master
ok "keyring perm 3f3f0000" bash -c "keyctl rdescribe \$(keyctl search @u user '$kn') | grep -q ';3f3f0000;'"
d=$(( $(cat "$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/expires") - $(date +%s) )); ok "ttl 5m honoured" test "$d" -gt 290 -a "$d" -le 300
ok "auto-lock timer armed" bash -c "systemctl --user list-timers --all | grep -q 'bitward-autolock-$BITWARD_INSTANCE'"
chk unlock-idempotent 0 "$R/bin/bw-unlock"; has "already unlocked"; ok "one bw unlock call" test "$(grep -c '^unlock' "$STUB_DIR/calls.log")" = 1
echo "-- status"
chk status 0 "$R/bin/bw-status"; has "vault: unlocked"; has "last-sync: 2026-01-01"; hasnot dummy@example.test; has "$T/repo approved"
chk status-sync 0 "$R/bin/bw-status" --sync; has synced
chk status-bad-arg 2 "$R/bin/bw-status" --nope
echo "-- lock (with session)"
chk lock 0 "$R/bin/bw-lock"
ok "session cleared" bash -c "! keyctl search @u user '$kn'"; ok "timer stopped" bash -c "! systemctl --user is-active --quiet 'bitward-autolock-$BITWARD_INSTANCE.timer'"
ok "expiry marker removed" test ! -e "$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/expires"
chk status-locked 0 "$R/bin/bw-status"; has "vault: locked"
mkdir -p "$T/failbw"; printf '#!/bin/sh\nexit 1\n' >"$T/failbw/bw"; chmod +x "$T/failbw/bw"
"$R/bin/bw-unlock" >/dev/null 2>&1; chk lock-failing-bw 70 env PATH="$T/failbw:$PATH" "$R/bin/bw-lock"; has "bw lock"; ok "key still invalidated" bash -c "! keyctl search @u user '$kn'"
"$R/bin/bw-lock" >/dev/null 2>&1; rm -f "$STUB_DIR/calls.log"
echo "-- concurrent auto-unlock, unusable Windows key, not enrolled, interactive"
for i in 1 2 3; do ( "$R/bin/bw-unlock" >/dev/null 2>&1 ) & done; wait; ok "3 concurrent unlocks -> 1 bw unlock" test "$(grep -c '^unlock' "$STUB_DIR/calls.log")" = 1
"$R/bin/bw-lock" >/dev/null 2>&1; mkdir -p "$T/psdown"; ln -sf "$R/tests/stub/powershell.exe" "$T/psdown/powershell.exe"
chk windows-session-unavailable 3 env PATH="$T/psdown:$PATH" "$R/bin/bw-unlock"; has "Windows login session unavailable"; ok "no session left" bash -c "! keyctl search @u user '$kn'"
"$R/bin/bw-lock" >/dev/null 2>&1; mkdir -p "$T/pshang"; printf '#!/bin/sh\nexec sleep 30\n' >"$T/pshang/powershell.exe"; chmod +x "$T/pshang/powershell.exe"
t0=$SECONDS; chk dpapi-hang-times-out 3 timeout 20 env BITWARD_DPAPI_TIMEOUT=2 PATH="$T/pshang:$PATH" "$R/bin/bw-unlock"; has "cannot be decrypted"
ok "dpapi hang: ended by the toolkit's own limit, well before the stub returns" test $((SECONDS - t0)) -lt 15
ok "dpapi hang: no session left" bash -c "! keyctl search @u user '$kn'"
ok "dpapi hang: the vault lock is free again" flock -n "$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/bw.lock" true
# a TERM to the script's process group during a hang must end PowerShell too: it holds the inherited lock descriptor
"$R/bin/bw-lock" >/dev/null 2>&1; vl=$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/bw.lock
printf '#!/bin/sh\n: >"%s"\nexec sleep 20\n' "$T/ps.started" >"$T/pshang/powershell.exe"
BITWARD_DPAPI_TIMEOUT=20 PATH="$T/pshang:$PATH" setsid "$R/bin/bw-unlock" >/dev/null 2>&1 </dev/null & pg=$!
for (( i = 0; i < 100; i++ )); do [[ -e $T/ps.started ]] && break; sleep 0.1; done
ok "dpapi group TERM: the stand-in is running and the vault lock is held" bash -c "[[ -e '$T/ps.started' ]] && ! flock -n '$vl' true"
kill -TERM -- "-$pg"
ok "dpapi group TERM: the vault lock is free within 3 s" flock -w 3 "$vl" true
wait "$pg" 2>/dev/null
# the same for a hung bw call: a TERM to the group must end bw too (R1)
"$R/bin/bw-lock" >/dev/null 2>&1; mkdir -p "$T/bwhang"
printf '#!/bin/sh\nif [ "$1" = unlock ]; then : >"%s"; exec sleep 20; fi\nexec "%s" "$@"\n' "$T/bw.started" "$R/tests/stub/bw" >"$T/bwhang/bw"; chmod +x "$T/bwhang/bw"
PATH="$T/bwhang:$PATH" setsid "$R/bin/bw-unlock" >/dev/null 2>&1 </dev/null & pg=$!
for (( i = 0; i < 300; i++ )); do [[ -e $T/bw.started ]] && break; sleep 0.1; done
ok "bw group TERM: the stand-in is running and the vault lock is held" bash -c "[[ -e '$T/bw.started' ]] && ! flock -n '$vl' true"
kill -TERM -- "-$pg"
ok "bw group TERM: the vault lock is free within 3 s" flock -w 3 "$vl" true
wait "$pg" 2>/dev/null
# the limit is read from the environment only in the test instance; `timeout` is shadowed here, so no PowerShell runs
limit() { env "$@" bash -c 'source "$1/lib/dpapi.sh"; timeout() { printf "%s\n" "$4"; }; dpapi__ps x </dev/null' _ "$R"; }
ok "dpapi limit: 60 s by default" test "$(limit -u BITWARD_DPAPI_TIMEOUT)" = 60
ok "dpapi limit: the override is ignored without BITWARD_INSTANCE" test "$(limit -u BITWARD_INSTANCE BITWARD_DPAPI_TIMEOUT=999)" = 60
mkdir -p "$T/empty/bitward"; cp "$f" "$T/empty/bitward/"
mkdir -p "$T/empty/.config/bitward"; cp "$f" "$T/empty/.config/bitward/"
chk not-enrolled 3 env HOME="$T/empty" "$R/bin/bw-unlock"; has "not enrolled"
chk interactive-no-tty 2 "$R/bin/bw-unlock" --interactive
chk interactive 0 script -qec "$R/bin/bw-unlock --interactive --ttl 3m" /dev/null; has "unlocked until"
"$R/bin/bw-lock" >/dev/null 2>&1
if [[ -n ${EXPIRY:-} ]]; then
  "$R/bin/bw-unlock" --ttl 1m >/dev/null 2>&1; rm -f "$STUB_DIR/calls.log"; sleep 70
  ok "session gone after ttl" bash -c "! keyctl search @u user '$kn'"
  ok "timer ran bw-lock" bash -c "grep -q '^lock' '$STUB_DIR/calls.log' && [[ ! -e '$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/expires' ]]"
fi
echo "-- core.worktree spoof; approval gate comes before the already-unlocked answer"
git init -q "$T/o2"; git -C "$T/o2" config core.worktree "$T/repo"
chk spoof-core-worktree 5 bash -c "cd $T/o2 && $R/bin/bw-unlock"; has "not approved"
chk spoof-status-real-repo 0 bash -c "cd $T/o2 && $R/bin/bw-status"; has "repo: $T/o2 not-approved"
mkdir -p "$T/repo/sub"; chk subdir-of-approved 0 bash -c "cd $T/repo/sub && $R/bin/bw-status"; has "repo: $T/repo approved"
mkdir -p "$T/unappr/nested"; git init -q "$T/unappr/nested"; chk nested-unapproved-repo 5 bash -c "cd $T/unappr/nested && $R/bin/bw-unlock"   # a nested repo inside an approved directory is covered since parent-approval (tests/smoke-13.sh)
( cd "$T/repo" && "$R/bin/bw-unlock" --ttl 3m >/dev/null 2>&1 ); git init -q "$T/o3"
chk early-exit-unapproved 5 bash -c "cd $T/o3 && $R/bin/bw-unlock"; has "not approved"
chk early-exit-interactive-no-tty 2 bash -c "cd $T/o3 && $R/bin/bw-unlock --interactive"
chk early-exit-approved-ok 0 bash -c "cd $T/repo && $R/bin/bw-unlock"; has "already unlocked"
"$R/bin/bw-lock" >/dev/null 2>&1
echo "-- prompt EOF, newline paths, login/enroll env"
STUB_IN='' chk prompt-eof-approve 2 script -qec "$RA/bin/bw-approve add" /dev/null; has cancelled
# (an empty scratch HOME: with the keys of this sandbox enrolled, bw-enroll has nothing to ask and exits 0)
mkdir -p "$T/hm0"; STUB_IN='' chk prompt-eof-enroll 2 script -qec "env HOME=$T/hm0 $R/bin/bw-enroll" /dev/null; has cancelled
cp "$f" "$T/approved.before"
NL="$T/nl"$'\n'"dir"; mkdir -p "$NL"
STUB_IN=$Y chk approve-newline-path 2 script -qec "cd '$NL' && $RA/bin/bw-approve add" /dev/null; has "bad directory"
ok "approved-repos unchanged after the newline refusal" cmp -s "$f" "$T/approved.before"
SIB="$T/repo"$'\n'"x"; mkdir -p "$SIB"
chk gate-newline-sibling 5 bash -c 'cd "$1" && "$2" dummy' _ "$SIB" "$R/bin/bw-find"; has "not approved"
SIB2="$T/repo"$'\n'; mkdir -p "$SIB2"
chk gate-trailing-newline 5 bash -c 'cd "$1" && "$2" dummy' _ "$SIB2" "$R/bin/bw-find"; has "not approved"
stub_leakshims "$T/envleak" "$T/envshim"; LK=$(stub_leakenv)
"$R/bin/bw-lock" >/dev/null 2>&1; rm -f "$STUB_DIR/loggedin"
chk login 0 script -qec "env $LK PATH=$T/envshim:\$PATH $R/bin/bw-login" /dev/null; has "logged in"
ok "bw-login: no toolkit value reached any child through an exported lowercase name" bash -c '! grep -qv "=AMBIENT\$" "$0"' "$T/envleak"
# keys are enrolled by now: replacing them (--replace) asks for the Windows confirmation; run the copy whose confirm reads y from the terminal (never the real dialog)
STUB_IN=$'y\ndummy-master\ndummy-cid\ndummy-csec\ndummy-bwst\n' chk enroll 0 script -qec "env $LK PATH=$T/envshim:\$PATH $RA/bin/bw-enroll --replace master clientid clientsecret bws" /dev/null; has "enrolled:"
ok "bw-enroll: no toolkit value reached any child through an exported lowercase name" bash -c '! grep -qv "=AMBIENT\$" "$0"' "$T/envleak"
echo "-- bw-enroll: reuse what is enrolled, ask only for what is missing, --replace needs the confirmation"
# Every run over enrolled keys goes through $RA (its confirm is the terminal stub that logs one byte per call to $T/confirm.log); the real dialog never opens.
H4=$T/hm4; K4=$H4/.config/bitward/keys; mkdir -p "$H4"
snap() { ( cd "$K4" && for x in *.dpapi; do [[ -e $x ]] && printf '%s %s %s\n' "$x" "$(sha256sum <"$x" | cut -c1-64)" "$(stat -c '%i %Y %s' "$x")"; done; printf 'LS %s\n' "$(ls -A | tr '\n' ' ')" ) 2>&1; }
dec() { ( source "$R/lib/dpapi.sh"; DPAPI_DIR=$K4; dpapi_load "$1" ); }
ne() { env HOME="$H4" "$@"; }
asked() { [[ -s $T/confirm.log ]]; }
: >"$T/confirm.log"
STUB_IN=$'e-master\ne-cid\ne-csec\ne-bws\n' chk e1-first-enrol 0 script -qec "env HOME=$H4 $RA/bin/bw-enroll" /dev/null; has "enrolled: master clientid clientsecret bws"
ok "e1 first enrolment: no confirmation (nothing to destroy)" test ! -s "$T/confirm.log"
ok "e1 four key files, mode 600, no plaintext" bash -c "[[ \$(ls '$K4'/*.dpapi | wc -l) == 4 ]] && [[ \$(stat -c %a '$K4'/*.dpapi | sort -u) == 600 ]] && ! grep -q 'e-' '$K4'/*.dpapi"
b1=$(snap); : >"$T/confirm.log"
STUB_IN='' chk e2-all-enrolled 0 script -qec "env HOME=$H4 $RA/bin/bw-enroll" /dev/null; has "already enrolled"; has "master clientid clientsecret bws"
hasnot "e-master"; hasnot "Vault master password"; hasnot "client_id"
ok "e2 all enrolled: no Windows confirmation was asked" test ! -s "$T/confirm.log"
ok "e2 all enrolled: key files byte-identical, same inodes and mtimes, nothing added" test "$(snap)" = "$b1"
# partial state: only the missing name is asked for
rm -f "$K4/clientsecret.dpapi"; b3=$(snap)
STUB_IN=$'e-csec2\n' chk e3-partial 0 script -qec "env HOME=$H4 $RA/bin/bw-enroll" /dev/null; has "enrolled: clientsecret"; has "API client_secret"; has "reused as they are: master clientid bws"
hasnot "Vault master password"; hasnot "API client_id"; hasnot "Secrets Manager"
ok "e3 partial: no confirmation, the new clientsecret decrypts to what was typed" bash -c '[[ ! -s "$1/confirm.log" ]] && [[ $(source "$2/lib/dpapi.sh"; DPAPI_DIR=$3; dpapi_load clientsecret) == e-csec2 ]]' _ "$T" "$R" "$K4"
ok "e3 partial: the other three keys are byte-identical (same inode and mtime)" bash -c '[[ $(grep -v "^clientsecret" <<<"$1" | grep -E "^[a-z]+[.]dpapi " | sort) == $(grep -v "^clientsecret" <<<"$2" | grep -E "^[a-z]+[.]dpapi " | sort) ]]' _ "$(snap)" "$b3"
ok "e3 partial: no staging directory left" test -z "$(ls -A "$H4/.config/bitward" | grep enroll)"
# the optional bws token is asked for only when it is not enrolled; an empty answer skips it and changes nothing
rm -f "$K4/bws.dpapi"; b4=$(snap)
STUB_IN=$'\n' chk e4-bws-skipped 0 script -qec "env HOME=$H4 $RA/bin/bw-enroll" /dev/null; has "Secrets Manager access token (optional"; has "nothing to store"; hasnot "Vault master password"
ok "e4 bws skipped: key files unchanged, no confirmation" bash -c '[[ $(cat "$1") == "$2" ]]' _ <(snap) "$b4"
STUB_IN=$'e-bws2\n' chk e4b-bws-added 0 script -qec "env HOME=$H4 $RA/bin/bw-enroll" /dev/null; has "enrolled: bws"
ok "e4 bws added: decrypts to what was typed, still no confirmation" bash -c '[[ ! -s "$1/confirm.log" ]] && [[ $(source "$2/lib/dpapi.sh"; DPAPI_DIR=$3; dpapi_load bws) == e-bws2 ]]' _ "$T" "$R" "$K4"
# --replace NAME: keeps the confirmation, prompts only for the named values, changes only them
b5=$(snap); : >"$T/confirm.log"
STUB_IN=$'n\nx-master\n' chk e5-replace-declined 2 script -qec "env HOME=$H4 $RA/bin/bw-enroll --replace master" /dev/null; has "cancelled"
ok "e5 declined: the confirmation was asked once, nothing changed" bash -c '[[ $(wc -c <"$1/confirm.log") == 1 ]] && [[ $(cat "$2") == "$3" ]]' _ "$T" <(snap) "$b5"
: >"$T/confirm.log"
STUB_IN=$'y\ne-master2\n' chk e5-replace-master 0 script -qec "env HOME=$H4 $RA/bin/bw-enroll --replace master" /dev/null; has "enrolled: master"; has "Vault master password"
hasnot "API client_id"; hasnot "API client_secret"
ok "e5 replace: the confirmation was asked once" test "$(wc -c <"$T/confirm.log")" = 1
ok "e5 replace: master decrypts to the new value" bash -c '[[ $(source "$1/lib/dpapi.sh"; DPAPI_DIR=$2; dpapi_load master) == e-master2 ]]' _ "$R" "$K4"
ok "e5 replace: only master changed (clientid, clientsecret, bws byte-identical)" bash -c '[[ $(grep -v "^master" <<<"$1" | grep -E "^[a-z]+[.]dpapi " | sort) == $(grep -v "^master" <<<"$2" | grep -E "^[a-z]+[.]dpapi " | sort) ]] && [[ $(grep "^master" <<<"$1") != $(grep "^master" <<<"$2") ]]' _ "$(snap)" "$b5"
# usage errors never reach the confirmation and never change a file
b6=$(snap); : >"$T/confirm.log"
rm -f "$K4/bws.dpapi"; b6=$(snap)
STUB_IN=$'y\nz\n' chk e6-replace-not-enrolled 2 script -qec "env HOME=$H4 $RA/bin/bw-enroll --replace bws" /dev/null; has "bws is not enrolled"
STUB_IN=$'y\nz\n' chk e6-replace-one-not-enrolled 2 script -qec "env HOME=$H4 $RA/bin/bw-enroll --replace master bws" /dev/null; has "bws is not enrolled"
STUB_IN=$'y\nz\n' chk e6-unknown-name 2 script -qec "env HOME=$H4 $RA/bin/bw-enroll --replace master nosuch" /dev/null; has "unknown name 'nosuch'"
STUB_IN=$'y\nz\n' chk e6-duplicate-name 2 script -qec "env HOME=$H4 $RA/bin/bw-enroll --replace master master" /dev/null; has "duplicate name 'master'"
STUB_IN=$'y\nz\n' chk e6-replace-without-name 2 script -qec "env HOME=$H4 $RA/bin/bw-enroll --replace" /dev/null; has "usage: bw-enroll [--replace master|clientid|clientsecret|bws"
STUB_IN=$'y\nz\n' chk e6-bare-name 2 script -qec "env HOME=$H4 $RA/bin/bw-enroll master" /dev/null; has "usage: bw-enroll [--replace master|clientid|clientsecret|bws"
STUB_IN=$'y\nz\n' chk e6-unknown-option 2 script -qec "env HOME=$H4 $RA/bin/bw-enroll --force" /dev/null; has "usage: bw-enroll [--replace master|clientid|clientsecret|bws"
ok "e6 usage errors: no confirmation asked, no key file touched" bash -c '[[ ! -s "$1/confirm.log" ]] && [[ $(cat "$2") == "$3" ]]' _ "$T" <(snap) "$b6"
chk e6-usage-needs-no-terminal 2 env HOME="$H4" "$R/bin/bw-enroll" --replace nosuch; has "unknown name"
# ambient variables are never values: with clientid missing the ambient BW_CLIENTID/BW_CLIENTSECRET/BW_PASSWORD do not count
rm -f "$K4/clientid.dpapi"; : >"$T/confirm.log"
STUB_IN=$'e-cid3\ne-bws3\n' chk e7-ambient-does-not-satisfy 0 script -qec "env HOME=$H4 BW_CLIENTID=amb-cid BW_CLIENTSECRET=amb-csec BW_PASSWORD=amb-pw BWS_ACCESS_TOKEN=amb-bws $RA/bin/bw-enroll" /dev/null
has "API client_id"; has "enrolled: clientid"; hasnot "amb-cid"
ok "e7 ambient BW_CLIENTID: asked for client_id anyway, the stored value is the typed one, not the ambient one" bash -c '[[ $(source "$1/lib/dpapi.sh"; DPAPI_DIR=$2; dpapi_load clientid) == e-cid3 ]]' _ "$R" "$K4"
ok "e7 ambient BWS_ACCESS_TOKEN did not satisfy bws either: bws was asked for and holds the typed value" bash -c '[[ $(source "$1/lib/dpapi.sh"; DPAPI_DIR=$2; dpapi_load bws) == e-bws3 ]]' _ "$R" "$K4"
# an empty scratch HOME with the ambient names exported: all three required values are asked for
mkdir -p "$T/hm7"; STUB_IN=$'\n' chk e7-ambient-only-nothing-enrolled 2 script -qec "env HOME=$T/hm7 BW_CLIENTID=amb-cid BW_CLIENTSECRET=amb-csec BW_PASSWORD=amb-pw $RA/bin/bw-enroll" /dev/null; has "Vault master password"
ok "e7 nothing was stored from the ambient values" test -z "$(ls "$T/hm7/.config/bitward/keys" 2>/dev/null)"
stub_down
