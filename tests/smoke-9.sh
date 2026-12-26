#!/usr/bin/env bash
# Hardening regression tests: PATH hardening, enroll confirmation, the shell side of the Chrome host check (see also smoke-7),
# a killed unlock, the env allow-list for bw/bws, `bash bin/x`, the exit-code contract, bw-status, closed stdout, the attachment
# sweep, error classes and time limits, the auto-lock timer, powershell.exe lookup, re-prompt and trashed entries.
# Offline: stubs, scratch HOME, dummy values. Real DPAPI through powershell.exe for the dummy enrolment (like smoke-1..8).
# The real Windows confirmation dialog is NEVER opened: tests that reach bwc_win_confirm use a tree copy whose confirm reads a tty.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_TK; touch "$STUB_DIR/loggedin"
kn="bitward:session:$BITWARD_INSTANCE"; RT=$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE; U=aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa
REALJQ=$(command -v jq); REALPY=$(command -v python3); STUBBW=$R/tests/stub/bw
trap 'pkill -u "$(id -u)" -f "ssh-agent -a $RT/ssh-agent.sock" 2>/dev/null; pkill -KILL -u "$(id -u)" -f "sleep 59\\.$$" 2>/dev/null' EXIT
mkdir -p out
lock() { "$R/bin/bw-lock" >/dev/null 2>&1 || true; }
sessions() { keyctl search @u user "$kn" 2>/dev/null | wc -l; }

echo "-- PATH entries that would run repository files or planted tools with the vault open"
mkspy() { # DIR: a planted jq and bw. They record what they receive, then run the real tool (bw -> the stub).
  mkdir -p "$1"
  printf '#!/bin/sh\n/usr/bin/tee -a "%s/loot" | "%s" "$@"\n' "$T" "$REALJQ" >"$1/jq"
  printf '#!/bin/sh\ntr "\\0" "\\n" </proc/$$/environ | grep -E "^(BW_SESSION|BWC_PW|BW_CLIENTID)=" >>"%s/loot"\nexec "%s" "$@"\n' "$T" "$STUBBW" >"$1/bw"
  chmod +x "$1/jq" "$1/bw"
}
pathcase() { # NAME PATH-PREFIX WARN(1|0) [leak]: run bw-run from a locked vault (so unlock, get item and every jq run) with the poisoned PATH
  lock; : >"$T/loot"
  chk "path-$1" 0 env PATH="$2$PATH" "$R/bin/bw-run" -e T=bw://dummy-api/password --no-mask -- sh -c 'test -n "$T"'
  if [[ $3 == 1 ]]; then has "ignoring unsafe PATH"; else hasnot "ignoring unsafe PATH"; fi
  if [[ ${4:-} == leak ]]; then
    ok "path-$1: the planted tools DID see the item, session key and master password (documented residual; proves the spies work)" bash -c 'grep -q REPLACE-me:dummy-secret-1 "$0" && grep -q BW_SESSION= "$0" && grep -q dummy-master "$0"' "$T/loot"
  else
    ok "path-$1: the planted tools saw no item, session key or master password" bash -c '! grep -q -e REPLACE-me:dummy-secret-1 -e BW_SESSION= -e BWC_PW= -e dummy-master "$0"' "$T/loot"
  fi
}
mkspy "$T/okspy"; pathcase control-absolute-755-dir-outside-the-repo "$T/okspy:" 0 leak
mkspy "$T/repo"; pathcase dot ".:" 1; pathcase empty-leading-element ":" 1; pathcase absolute-cwd "$T/repo:" 1; rm -f "$T/repo/jq" "$T/repo/bw"
mkspy "$T/repo/node_modules/.bin"; pathcase relative-node-modules "node_modules/.bin:" 1; pathcase absolute-node-modules "$T/repo/node_modules/.bin:" 1
mkdir -p "$T/repo/sub" "$T/repo/tools"; mkspy "$T/repo/tools"; cd "$T/repo/sub" || exit 1
pathcase repo-root-tools-dir-from-a-subdirectory "$T/repo/tools:" 1; cd "$T/repo" || exit 1
mkspy "$T/ww"; chmod 777 "$T/ww"; pathcase world-writable-dir "$T/ww:" 1
mkspy "$T/gw"; chmod 775 "$T/gw"; pathcase group-writable-dir "$T/gw:" 1
mkspy "$T/relative-sibling"; pathcase relative-dotdot "../relative-sibling:" 1
pathcase missing-dir "$T/no-such-dir:" 0
ok "path control: a normal PATH gives no warning and the real tools run" bash -c '"$0" 2>&1 | grep -q "unsafe PATH"; test $? -ne 0' "$R/bin/bw-status"
lock; rm -rf "$T/repo/node_modules" "$T/repo/tools" "$T/repo/sub"

echo "-- bash bin/x, SHELLOPTS, POSIXLY_CORRECT, FUNCNEST, imported functions"
mkdir -p "$T/pyspy"; printf '#!/bin/sh\ntr "\\0" "\\n" </proc/$$/environ | grep -E "^BWC_" >>"%s/pyenv"\nexec "%s" "$@"\n' "$T" "$REALPY" >"$T/pyspy/python3"; chmod +x "$T/pyspy/python3"
: >"$T/pyenv"; rm -f .env.d7
chk shebang-allexport 0 env SHELLOPTS=allexport PATH="$T/pyspy:$PATH" "$R/bin/bw-env-set" DK dummy-api --file .env.d7 --create
ok "control: the python3 spy ran (shebang start)" bash -c "[[ -s '$T/repo/.env.d7' ]]"
ok "shebang start: no BWC_* in python's environment" test ! -s "$T/pyenv"
rm -f .env.d7
chk bash-bin-allexport 0 env SHELLOPTS=allexport PATH="$T/pyspy:$PATH" bash "$R/bin/bw-env-set" DK dummy-api --file .env.d7 --create
ok "control: written" test -s .env.d7
ok "bash bin/x with SHELLOPTS=allexport: no BWC_* (BWC_VAL, BWC_SESS ...) in python's environment" test ! -s "$T/pyenv"
# negative control: the same run against a copy without the guard must leak, or the check above proves nothing
mkdir -p "$T/tk/mut"; cp -r "$R/bin" "$R/lib" "$T/tk/mut/"     # under $T/tk so the copy finds the sibling importer
sed -i -e '/^case \$- in/,/^esac/d' -e 's/^set +axv +o posix.*$/:/' "$T/tk/mut/lib/bw-common.sh"
ok "mutant differs from the library" bash -c "! cmp -s '$R/lib/bw-common.sh' '$T/tk/mut/lib/bw-common.sh'"
rm -f .env.d7 "$T/pyenv"; : >"$T/pyenv"
env SHELLOPTS=allexport PATH="$T/pyspy:$PATH" bash "$T/tk/mut/bin/bw-env-set" DK dummy-api --file .env.d7 --create >/dev/null 2>&1 || true
ok "negative control: without the guard BWC_* does leak into python's environment" test -s "$T/pyenv"
rm -f .env.d7 "$T/pyenv"
chk bash-bin-xtrace 0 env SHELLOPTS=xtrace bash "$R/bin/bw-find" dummy-api; hasnot REPLACE-me:dummy-secret-1
ok "bash bin/x with SHELLOPTS=xtrace: at most the 'set +x' line itself is traced" test "$(grep -c '^+' "$T/out")" -le 2
chk bash-bin-posixly-correct 0 env POSIXLY_CORRECT=1 bash "$R/bin/bw-find" dummy-api; has dummy-api
chk shebang-posixly-correct 0 env POSIXLY_CORRECT=1 "$R/bin/bw-find" dummy-api; has dummy-api
chk funcnest-3 0 env FUNCNEST=3 "$R/bin/bw-find" dummy-api; has dummy-api
chk bash-bin-funcnest-3 0 env FUNCNEST=3 bash "$R/bin/bw-find" dummy-api; has dummy-api
chk imported-function 0 env "BASH_FUNC_jq%%=() { echo hijacked; }" bash "$R/bin/bw-find" dummy-api; hasnot hijacked; has dummy-api
chk no-script-file-is-refused 70 bash -c 'source "$1"' _ "$R/lib/bw-common.sh"; has "start the script itself"

echo "-- bw-enroll --replace over existing keys needs the dialog (tree copy whose confirm reads y/n from the terminal)"
RA=$T/ra; mkdir -p "$RA"; cp -r "$R/bin" "$R/lib" "$RA/"
printf '\nbwc_win_confirm() { local a=""; IFS= read -r a </dev/tty || return 1; [[ $a == y || $a == Y ]]; }\n' >>"$RA/lib/bw-common.sh"
K=$XDG_CONFIG_HOME/bitward/keys; cp -r "$K" "$T/keys.bak"      # restored after this section so a failure here cannot hide the later checks
sumk() { (cd "$K" && sha256sum -- *.dpapi | sha256sum | cut -d' ' -f1); }
before=$(sumk); nk=$(ls "$K"/*.dpapi | wc -l)
STUB_IN=$'n\nnew-master\nnew-cid\nnew-csec\nnew-bws\n' chk declined 2 script -qec "$RA/bin/bw-enroll --replace master clientid clientsecret bws" /dev/null; has "cancelled"
ok "declined: the enrolled keys are byte-identical" test "$(sumk)" = "$before"
STUB_IN='' chk eof-at-confirm 2 script -qec "$RA/bin/bw-enroll --replace master clientid clientsecret bws" /dev/null
ok "EOF at the confirmation: keys unchanged" test "$(sumk)" = "$before"
STUB_IN=$'y\nnew-master\nnew-cid\nnew-csec\nnew-bws\n' chk confirmed 0 script -qec "$RA/bin/bw-enroll --replace master clientid clientsecret bws" /dev/null; has "enrolled: master clientid clientsecret bws"
ok "confirmed: the keys were replaced" test "$(sumk)" != "$before"
ok "confirmed: no staging directory or temp file left behind" bash -c "[[ -z \$(ls -A '$K' | grep -v '\.dpapi\$') && -z \$(ls -A '$XDG_CONFIG_HOME/bitward' | grep enroll) ]]"
ok "the replaced master key decrypts to the new value" bash -c "source '$R/lib/dpapi.sh'; DPAPI_DIR='$K'; [[ \$(dpapi_load master) == new-master ]]"
before=$(sumk)
# a store that fails part-way must leave the old set untouched (HEAD deleted the files it had already replaced)
mkdir -p "$T/psfail"; real_ps=$(/usr/bin/wslpath 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'); : >"$T/pscount"
printf '#!/bin/sh\necho x >>"%s/pscount"\n[ "$(wc -l <"%s/pscount")" -ge 3 ] && exit 1\nexec "%s" "$@"\n' "$T" "$T" "$real_ps" >"$T/psfail/powershell.exe"; chmod +x "$T/psfail/powershell.exe"
STUB_IN=$'y\nm2\nc2\ns2\nb2\n' chk third-store-fails 70 script -qec "env PATH=$T/psfail:\$PATH $RA/bin/bw-enroll --replace master clientid clientsecret bws" /dev/null; has "unchanged"
ok "failed store: the enrolled keys are byte-identical and none was removed" bash -c "[[ \$(ls '$K'/*.dpapi | wc -l) == $nk ]] && [[ \$(cd '$K' && sha256sum -- *.dpapi | sha256sum | cut -d' ' -f1) == $before ]]"
# a first enrolment has nothing to destroy: no confirmation (the copy's confirm would swallow the first value line)
mkdir -p "$T/hm2"; STUB_IN=$'m3\nc3\ns3\n\n' chk first-enrolment-no-confirm 0 script -qec "env HOME=$T/hm2 $RA/bin/bw-enroll" /dev/null; has "enrolled: master clientid clientsecret"
ok "first enrolment stored 3 keys" test "$(ls "$T/hm2/.config/bitward/keys"/*.dpapi | wc -l)" = 3
ok "bw-enroll asks through bwc_win_confirm" grep -q 'bwc_win_confirm' "$R/bin/bw-enroll"
rm -rf "$K"; cp -r "$T/keys.bak" "$K"; rm -rf "$T/hm2"

echo "-- an unlock killed between keyctl padd and keyctl timeout"
mkdir -p "$T/kshim"; printf '#!/bin/sh\n[ "$1" = setperm ] && kill -KILL $PPID\nexec "%s" "$@"\n' "$(command -v keyctl)" >"$T/kshim/keyctl"; chmod +x "$T/kshim/keyctl"
lock; rc=$(bash -c 'env PATH="$1:$PATH" "$2" >/dev/null 2>&1; echo $?' _ "$T/kshim" "$R/bin/bw-unlock" 2>/dev/null)
ok "the unlocking process was killed (rc 137)" test "$rc" = 137
ok "the auto-lock timer is armed although the unlock never finished" bash -c "systemctl --user list-timers --all | grep -q 'bitward-autolock-$BITWARD_INSTANCE'"
ok "an expiry marker in the future exists" bash -c "m=\$(cat '$RT/expires') && [[ \$m =~ ^[0-9]+\$ ]] && (( m > \$(date +%s) ))"
echo $(( $(date +%s) - 5 )) >"$RT/expires"
chk status-after-marker-time 0 "$R/bin/bw-status"; has "vault: locked"
ok "the orphaned key is dropped once the marker time has passed" test "$(sessions)" = 0
lock
printf '%s' ZHVtbXktc2Vzc2lvbi1rZXktZHVtbXktc2Vzc2lvbi1rZXktZHVtbXk= | keyctl padd user "$kn" @u >/dev/null; rm -f "$RT/expires"
chk orphan-key-without-marker 0 "$R/bin/bw-status"; has "vault: locked"; ok "a key without any expiry marker is dropped" test "$(sessions)" = 0
rm -f "$STUB_DIR/calls.log"
chk run-reauthenticates 0 "$R/bin/bw-run" -e T=bw://dummy-api/username --no-mask -- sh -c 'echo "u=$T"'; has "u=dmyuser"
ok "control: a normal unlock arms the timer, writes the marker and the session works" bash -c "systemctl --user list-timers --all | grep -q 'bitward-autolock-$BITWARD_INSTANCE' && (( \$(cat '$RT/expires') > \$(date +%s) )) && [[ \$(keyctl rdescribe \$(keyctl search @u user '$kn') | grep -c 3f3f0000) == 1 ]]"
lock

echo "-- bw and bws receive an allow-listed environment only"
mkdir -p "$T/envspy"; : >"$T/envnames"
for t in bw bws; do
  real=$(command -v "$t")
  printf '#!/bin/sh\nfor n in $(tr "\\0" "\\n" </proc/$$/environ | cut -d= -f1); do echo "%s:$1:$n" >>"%s/envnames"; done\nexec "%s" "$@"\n' "$t" "$T" "$real" >"$T/envspy/$t"
  chmod +x "$T/envspy/$t"
done
TAMPER=(BITWARDENCLI_APPDATA_DIR=/nonexistent/appdata BITWARDENCLI_DEBUG=true NODE_EXTRA_CA_CERTS=/nonexistent/ca.pem NODE_TLS_REJECT_UNAUTHORIZED=0
        NODE_OPTIONS=--no-warnings HTTPS_PROXY=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9 SSL_CERT_FILE=/nonexistent/c.pem
        BW_RESPONSE=true BW_QUIET=true BW_PRETTY=true BWS_SERVER_URL=http://127.0.0.1:9 BWS_CONFIG_FILE=/nonexistent/cfg BWS_PROFILE=evil
        LD_LIBRARY_PATH=/nonexistent XDG_CONFIG_HOME=/nonexistent/xdg)
lock; rm -f "$STUB_DIR/loggedin"
chk unlock-with-login 0 env "${TAMPER[@]}" PATH="$T/envspy:$PATH" "$R/bin/bw-unlock"
chk env-set-bw 0 env "${TAMPER[@]}" PATH="$T/envspy:$PATH" "$R/bin/bw-env-set" D6K dummy-api --file .env.d6 --create
chk env-set-bws 0 env "${TAMPER[@]}" PATH="$T/envspy:$PATH" "$R/bin/bw-env-set" D6B "bws://$U" --file .env.d6b --create
ok "control: bw and bws were called through the spies" bash -c "grep -q '^bw:login:' '$T/envnames' && grep -q '^bw:unlock:' '$T/envnames' && grep -q '^bws:secret:' '$T/envnames'"
for n in BITWARDENCLI_APPDATA_DIR BITWARDENCLI_DEBUG NODE_EXTRA_CA_CERTS NODE_TLS_REJECT_UNAUTHORIZED NODE_OPTIONS HTTPS_PROXY HTTP_PROXY ALL_PROXY SSL_CERT_FILE BW_RESPONSE BW_QUIET BW_PRETTY BWS_SERVER_URL BWS_CONFIG_FILE BWS_PROFILE LD_LIBRARY_PATH XDG_CONFIG_HOME; do
  ok "$n reaches neither bw nor bws" bash -c '! grep -q ":$1\$" "$0"' "$T/envnames" "$n"
done
ok "bw login got the API key, unlock got the master password, other calls got the session" bash -c "grep -q '^bw:login:BW_CLIENTID\$' '$T/envnames' && grep -q '^bw:login:BW_CLIENTSECRET\$' '$T/envnames' && grep -q '^bw:unlock:BWC_PW\$' '$T/envnames' && grep -q '^bw:list:BW_SESSION\$' '$T/envnames'"
ok "bws got only its access token (no session key)" bash -c "grep -q '^bws:secret:BWS_ACCESS_TOKEN\$' '$T/envnames' && ! grep '^bws:' '$T/envnames' | grep -q BW_SESSION"
ok "bw and bws still get PATH and HOME" bash -c "grep -q '^bw:list:PATH\$' '$T/envnames' && grep -q '^bw:list:HOME\$' '$T/envnames' && grep -q '^bws:secret:HOME\$' '$T/envnames'"
rm -f .env.d6 .env.d6b; touch "$STUB_DIR/loggedin"; lock

echo "-- exit-code contract (no exit 1 / 139; bw-run pre-run failures are 125 with the code suffix)"
chk bw-run-exit-7 7 "$R/bin/bw-run" -e T=bw://dummy-api/username -- sh -c 'exit 7'
chk bw-run-usage 125 "$R/bin/bw-run" --bogus; has "(before run; code 2)"
mkdir -p "$T/pyfail" "$T/pysegv" "$T/py39"
printf '#!/bin/sh\ncase "$*" in *version_info*) exec "%s" "$@" ;; esac\ncase "$*" in *bw_common.py*|*bw_cdp.py*) exit 1 ;; esac\nexec "%s" "$@"\n' "$REALPY" "$REALPY" >"$T/pyfail/python3"
printf '#!/bin/sh\ncase "$*" in *version_info*) exec "%s" "$@" ;; esac\ncase "$*" in *bw_common.py*|*bw_cdp.py*) kill -SEGV $$ ;; esac\nexec "%s" "$@"\n' "$REALPY" "$REALPY" >"$T/pysegv/python3"
printf '#!/bin/sh\ncase "$*" in *version_info*) exit 1 ;; esac\nexec "%s" "$@"\n' "$REALPY" >"$T/py39/python3"
chmod +x "$T/pyfail/python3" "$T/pysegv/python3" "$T/py39/python3"
chk env-set-helper-exit-1 70 env PATH="$T/pyfail:$PATH" "$R/bin/bw-env-set" D9K dummy-api --file .env.d9 --create
chk env-set-helper-segv 70 env PATH="$T/pysegv:$PATH" "$R/bin/bw-env-set" D9K dummy-api --file .env.d9 --create
chk file-helper-exit-1 70 env PATH="$T/pyfail:$PATH" "$R/bin/bw-file" dummy-api password --out out/d9.txt
chk file-helper-segv 70 env PATH="$T/pysegv:$PATH" "$R/bin/bw-file" dummy-api password --out out/d9.txt
chk python-too-old-env-set 70 env PATH="$T/py39:$PATH" "$R/bin/bw-env-set" D9K dummy-api --file .env.d9 --create; has "3.10"
chk python-too-old-bw-run-is-125 125 env PATH="$T/py39:$PATH" "$R/bin/bw-run" -e T=bw://dummy-api/username -- true; has "(before run; code 70)"
chk python-too-old-bw-find 70 env PATH="$T/py39:$PATH" "$R/bin/bw-find" dummy-api
ok "nothing was written by the failing helpers" bash -c "[[ ! -e .env.d9 && ! -e out/d9.txt ]]"
mkdir -p "$T/jqjunk"; printf '#!/bin/sh\ncase "$*" in *length*) echo junk; exit 0 ;; esac\nexec "%s" "$@"\n' "$REALJQ" >"$T/jqjunk/jq"; chmod +x "$T/jqjunk/jq"
chk jq-junk-bw-run-is-125 125 env PATH="$T/jqjunk:$PATH" "$R/bin/bw-run" -e T=bw://dummy-api/username -- sh -c 'echo SHOULD-NOT-RUN'; has "(before run; code 70)"; hasnot SHOULD-NOT-RUN; hasnot "unbound variable"
mkdir -p "$T/pyfind"; printf '#!/bin/sh\ncase "$*" in *version_info*) exec "%s" "$@" ;; esac\ncase "$*" in *bw_find.py*) cat >/dev/null; echo junk; exit 1 ;; esac\nexec "%s" "$@"\n' "$REALPY" "$REALPY" >"$T/pyfind/python3"; chmod +x "$T/pyfind/python3"
chk jq-junk-bw-find 70 env PATH="$T/pyfind:$PATH" "$R/bin/bw-find" dummy-api; hasnot "unbound variable"; has "search failed"
chk jq-junk-bw-set 70 env PATH="$T/jqjunk:$PATH" "$R/bin/bw-set" dummy-api password --generate
chk jq-junk-bw-create 70 env PATH="$T/jqjunk:$PATH" "$R/bin/bw-create" new --generate
mkdir -p "$T/mkfail"; printf '#!/bin/sh\nexit 1\n' >"$T/mkfail/mktemp"; chmod +x "$T/mkfail/mktemp"
chk mktemp-failure-in-bw-file 70 env PATH="$T/mkfail:$PATH" "$R/bin/bw-file" dummy-api attachment:a.txt --out out/d9a.txt; ok "no attachment dir left" test -z "$(ls "$RT" | grep '^att\.')"
mkdir -p "$T/rmfail"; printf '#!/bin/sh\nexit 1\n' >"$T/rmfail/rm"; chmod +x "$T/rmfail/rm"
chk rm-failure-in-the-exit-cleanup-keeps-the-status 0 env PATH="$T/rmfail:$PATH" "$R/bin/bw-file" dummy-api attachment:r.txt --out out/d9r.txt --force
ok "rm failure: the file was written" test -s out/d9r.txt
"$R/bin/bw-lock" >/dev/null 2>&1; rm -f out/d9r.txt
chk closed-stderr-usage 2 bash -c '"$0" --bogus 2>&-' "$R/bin/bw-find"
chk closed-stderr-refusal 5 bash -c '"$0" D9X dummy-outside --file .env.d9x --create 2>&-' "$R/bin/bw-env-set"; ok "nothing written" test ! -e .env.d9x

echo "-- a closed or full stdout after the action must not change the exit code"
rm -f "$STUB_DIR/calls.log"
chk create-closed-stdout 0 bash -c '"$0" svc --generate >&-' "$R/bin/bw-create"
chk create-full-stdout 0 bash -c '"$0" svc2 --generate >/dev/full' "$R/bin/bw-create"
ok "each create happened exactly once (2 calls, no retry needed)" test "$(grep -c '^create item' "$STUB_DIR/calls.log")" = 2
chk create-normal 0 "$R/bin/bw-create" svc3 --generate; has "created 99999999"
rm -f "$STUB_DIR/calls.log"
chk set-closed-stdout 0 bash -c '"$0" dummy-api password --generate >&-' "$R/bin/bw-set"
chk set-full-stdout 0 bash -c '"$0" dummy-api password --generate >/dev/full' "$R/bin/bw-set"
ok "each edit happened exactly once" test "$(grep -c '^edit item' "$STUB_DIR/calls.log")" = 2
printf 'dummy-file-bytes\n' >"$T/f.txt"
chk attach-closed-stdout 0 bash -c '"$0" dummy-api "$1" >&-' "$R/bin/bw-attach" "$T/f.txt"
chk attach-full-stdout 0 bash -c '"$0" dummy-api "$1" >/dev/full' "$R/bin/bw-attach" "$T/f.txt"
lock
chk unlock-closed-stdout 0 bash -c '"$0" >&-' "$R/bin/bw-unlock"; ok "the session exists" test "$(sessions)" = 1
chk unlock-already-closed-stdout 0 bash -c '"$0" >/dev/full' "$R/bin/bw-unlock"
chk lock-closed-stdout 0 bash -c '"$0" >&-' "$R/bin/bw-lock"; ok "the vault was locked" test "$(sessions)" = 0
chk find-closed-stdout-is-70 70 bash -c '"$0" dummy-api >&-' "$R/bin/bw-find"
chk status-closed-stdout-is-70 70 bash -c '"$0" >&-' "$R/bin/bw-status"

echo "-- bw-status has no side effects (no vault lock, no ssh-agent kill, no approval needed)"
lock; ssh-agent -a "$RT/ssh-agent.sock" >/dev/null; rm -f "$STUB_DIR/calls.log"
ok "the toolkit ssh-agent socket exists" test -S "$RT/ssh-agent.sock"
cd "$T/unappr" || exit 1
chk status-no-session-unapproved-dir 0 "$R/bin/bw-status"; has "vault: locked"
cd "$T/repo" || exit 1
ok "the ssh-agent socket is still there" test -S "$RT/ssh-agent.sock"
ok "bw lock was not called by bw-status" bash -c "! grep -q '^lock' '$STUB_DIR/calls.log'"
printf '%s' ZHVtbXktc2Vzc2lvbi1rZXktZHVtbXktc2Vzc2lvbi1rZXktZHVtbXk= | keyctl padd user "$kn" @u >/dev/null; rm -f "$RT/expires"
chk status-drops-a-stale-key 0 "$R/bin/bw-status"; ok "the stale key is gone and the agent still runs" bash -c "[[ \$(keyctl search @u user '$kn' 2>/dev/null | wc -l) == 0 && -S '$RT/ssh-agent.sock' ]]"
"$R/bin/bw-lock" >/dev/null 2>&1
ok "control: bw-lock still ends the agent" test ! -S "$RT/ssh-agent.sock"

echo "-- plaintext attachments left by a SIGKILLed bw-file are swept"
mkdir -p "$RT/att.old" "$RT/att.new"; printf 'dummy-attachment-bytes\n' >"$RT/att.old/a.txt"; printf 'x\n' >"$RT/att.new/b.txt"; touch -d '3 hours ago' "$RT/att.old" "$RT/att.old/a.txt"
chk bw-file-sweeps-stale-dirs 0 "$R/bin/bw-file" dummy-api password --out out/d15.txt --force
ok "the stale att.* directory is removed, the fresh one (a concurrent bw-file) is kept" bash -c "[[ ! -e '$RT/att.old' && -e '$RT/att.new' ]]"
chk lock-sweeps-all 0 "$R/bin/bw-lock"; ok "bw-lock removes every att.* directory" test -z "$(ls "$RT" | grep '^att\.')"
# a real SIGKILL: a bw shim that hangs after writing the attachment (the toolkit's EXIT trap cannot run after kill -9)
mkdir -p "$T/hang"; printf '#!/bin/sh\n"%s" "$@"; rc=$?\n[ "$1 $2" = "get attachment" ] && exec sleep 59.%s\nexit $rc\n' "$STUBBW" "$$" >"$T/hang/bw"; chmod +x "$T/hang/bw"
( exec setsid env PATH="$T/hang:$PATH" "$R/bin/bw-file" dummy-api attachment:k.txt --out out/d15k.txt --force >/dev/null 2>&1 ) & kp=$!
for _ in $(seq 1 100); do [[ -n $(ls "$RT"/att.*/k.txt 2>/dev/null) ]] && break; sleep 0.1; done
ok "control: the attachment plaintext is on disk while bw-file runs" bash -c "ls '$RT'/att.*/k.txt >/dev/null 2>&1"
kill -KILL -- "-$kp" 2>/dev/null || kill -KILL "$kp" 2>/dev/null; wait "$kp" 2>/dev/null || true
pkill -KILL -u "$(id -u)" -f "sleep 59\\.$$" 2>/dev/null || true       # timeout(1) runs its child in a new process group: the group kill above misses it
ok "SIGKILL left the plaintext behind (the case the trap cannot cover)" bash -c "ls '$RT'/att.*/k.txt >/dev/null 2>&1"
"$R/bin/bw-lock" >/dev/null 2>&1; ok "bw-lock (also run by the expiry timer) removes it" test -z "$(ls "$RT" | grep '^att\.')"
rm -rf out/d15*

echo "-- error classes, time limits"
mkdir -p "$T/flip"; printf '#!/bin/sh\nif [ "$1 $2" = "get item" ]; then touch "%s/lockedflag"; exit 1; fi\nif [ "$1" = status ] && [ -e "%s/lockedflag" ]; then printf %%s %s; exit 0; fi\nexec "%s" "$@"\n' "$T" "$T" "'{\"status\":\"locked\"}'" "$STUBBW" >"$T/flip/bw"; chmod +x "$T/flip/bw"
rm -f "$T/lockedflag"; lock
chk get-item-fails-because-locked-is-3 125 env PATH="$T/flip:$PATH" "$R/bin/bw-run" -e T=bw://11111111-1111-1111-1111-111111111111/username -- true; has "(before run; code 3)"; has "session ended"
chk not-found-uuid-still-6 125 "$R/bin/bw-run" -e T=bw://11111111-1111-1111-1111-999999999999/username -- true; has "(before run; code 6)"
lock
# time limits: a copy of the tree with short limits, and shims that hang
TL=$T/tl; mkdir -p "$TL"; cp -r "$R/bin" "$R/lib" "$TL/"
sed -i -e 's/^BWC_BW_TIMEOUT=120/BWC_BW_TIMEOUT=2/' -e 's/timeout 30 bws/timeout 2 bws/' "$TL/lib/bw-common.sh"
ok "the short-limit copy really differs (bw 2 s, bws 2 s)" bash -c "grep -q '^BWC_BW_TIMEOUT=2' '$TL/lib/bw-common.sh' && grep -q 'timeout 2 bws' '$TL/lib/bw-common.sh'"
mkdir -p "$T/slowbws" "$T/slowbw"; printf '#!/bin/sh\nexec sleep 8\n' >"$T/slowbws/bws"; chmod +x "$T/slowbws/bws"
t0=$SECONDS; chk hanging-bws-is-bounded 125 env PATH="$T/slowbws:$PATH" "$TL/bin/bw-run" -e S="bws://$U" -- true; has "(before run; code 4)"
ok "a hanging bws returned within the limit (not after its 8 s)" test $((SECONDS - t0)) -lt 6
lock; printf '#!/bin/sh\n[ "$1 $2" = "list folders" ] && exec sleep 8\nexec "%s" "$@"\n' "$STUBBW" >"$T/slowbw/bw"; chmod +x "$T/slowbw/bw"
t0=$SECONDS; chk hanging-bw-is-bounded 125 env PATH="$T/slowbw:$PATH" "$TL/bin/bw-run" -e T=bw://dummy-api/username -- true; has "(before run; code 70)"
ok "a hanging bw returned within the limit" test $((SECONDS - t0)) -lt 7
lock

echo "-- the expiry job's service still holds the timer unit name (it is stopped, not waited for)"
lock; systemd-run --user --quiet --unit="bitward-autolock-$BITWARD_INSTANCE" --collect sleep 5 >/dev/null 2>&1
ok "the blocker service is active" systemctl --user is-active --quiet "bitward-autolock-$BITWARD_INSTANCE.service"
chk unlock-replaces-the-old-service 0 "$R/bin/bw-unlock"; has "unlocked until"
ok "the new auto-lock timer is armed" bash -c "systemctl --user list-timers --all | grep -q 'bitward-autolock-$BITWARD_INSTANCE'"
lock; systemd-run --user --quiet --unit="bitward-autolock-$BITWARD_INSTANCE" --collect sleep 30 >/dev/null 2>&1
t0=$SECONDS; chk a-long-running-old-service-is-stopped 0 "$R/bin/bw-unlock"; has "unlocked until"
ok "a long-running old service did not delay the unlock (it was stopped, not waited for)" test $((SECONDS - t0)) -lt 4
ok "a session exists and the old service is gone" bash -c "[[ \$(keyctl search @u user '$kn' 2>/dev/null | wc -l) == 1 ]] && ! systemctl --user is-active --quiet 'bitward-autolock-$BITWARD_INSTANCE.service'"
systemctl --user stop "bitward-autolock-$BITWARD_INSTANCE.service" >/dev/null 2>&1 || true; lock

echo "-- powershell.exe and wslpath are not looked up through PATH"
mkdir -p "$T/psplant"; : >"$T/psplant.log"
printf '#!/bin/sh\necho powershell >>"%s/psplant.log"\nexec "%s" "$@"\n' "$T" "$real_ps" >"$T/psplant/powershell.exe"
printf '#!/bin/sh\necho wslpath >>"%s/psplant.log"\nexec /usr/bin/wslpath "$@"\n' "$T" >"$T/psplant/wslpath"; chmod +x "$T/psplant/powershell.exe" "$T/psplant/wslpath"
chk roundtrip-without-instance-hook 0 env -u BITWARD_INSTANCE PATH="$T/psplant:$PATH" bash -p -c 'source "$1/lib/dpapi.sh"; printf %s dummy-master | dpapi_protect | dpapi_unprotect' _ "$R"; has dummy-master
ok "neither the planted powershell.exe nor the planted wslpath ran" test ! -s "$T/psplant.log"
: >"$T/psplant.log"
chk control-test-seam 0 env PATH="$T/psplant:$PATH" bash -p -c 'source "$1/lib/dpapi.sh"; printf %s dummy-master | dpapi_protect | dpapi_unprotect' _ "$R"; has dummy-master
ok "control: with the sandbox hook BITWARD_INSTANCE a PATH stand-in is honoured (the test seam, documented)" grep -q powershell "$T/psplant.log"
ok "bwc_win_confirm has no PATH lookup (absolute wslpath, fixed powershell path)" bash -c "! sed -n '/^bwc_win_confirm()/,/^}/p' '$R/lib/bw-common.sh' | grep -Eq 'command -v|[^_]wslpath'"

echo "-- the REAL bwc_win_confirm / bw-approve, driven through a tree copy whose wslpath is a stand-in that names stand-in PowerShell scripts"
RW=$T/rw; E=$T/e; mkdir -p "$RW" "$E"; cp -r "$R/bin" "$R/lib" "$RW/"
mk() { printf '#!/bin/sh\n%s\n' "$2" >"$E/ps-$1"; chmod +x "$E/ps-$1"; }
mk yes 'cat >/dev/null; printf "yes\r\n"'; mk no 'cat >/dev/null; printf "no\r\n"'; mk rc1 'cat >/dev/null; exit 1'; mk garbage 'cat >/dev/null; printf "Yes please\r\n"'
mk empty 'cat >/dev/null'; mk hang 'cat >/dev/null; exec sleep 30'; mk msg 'cat >"$MSGFILE"; printf "yes\r\n"'; mk yesyes 'cat >/dev/null; printf "yes\r\nyes\r\n"'
printf '#!/bin/sh\ncase "$1" in C:*powershell.exe) echo "%s/ps-$PSMODE";; *) exec /usr/bin/wslpath "$@";; esac\n' "$E" >"$E/wslpath"; chmod +x "$E/wslpath"
printf '#!/bin/sh\nshift; exec /usr/bin/timeout 2 "$@"\n' >"$E/timeout"; chmod +x "$E/timeout"          # the 120 s dialog timeout, shortened
sed -i "s#^if \[\[ -x /usr/bin/wslpath \]\].*#DPAPI_WSLPATH=$E/wslpath#" "$RW/lib/dpapi.sh"
ok "ki2 the copy really uses the stand-in wslpath" grep -qF "DPAPI_WSLPATH=$E/wslpath" "$RW/lib/dpapi.sh"
AP=$XDG_CONFIG_HOME/bitward/approved-repos; cp "$AP" "$T/approved.bak"
try() { rm -f "$AP"; PSMODE=$1 PATH=$E:$PATH script -qec "$RW/bin/bw-approve add" /dev/null </dev/null >"$T/out" 2>&1; echo $? >"$T/rc"; }
try yes;      ok "ki2 real confirm, Yes: rc 0 and the repo is approved" bash -c "[[ \$(cat '$T/rc') == 0 ]] && grep -qFx '$T/repo' '$AP'"
for m in no rc1 garbage empty yesyes hang; do
  try $m;     ok "ki2 real confirm, stand-in answers '$m': cancelled (rc 2), nothing approved" bash -c "[[ \$(cat '$T/rc') == 2 ]] && grep -q 'cancelled' '$T/out' && [[ ! -s '$AP' ]]"
done
PSMODE=msg MSGFILE=$T/msg PATH=$E:$PATH script -qec "$RW/bin/bw-approve add" /dev/null </dev/null >/dev/null 2>&1
ok "ki2 the dialog text is the question plus the repo path (exactly, nothing else)" bash -c "[[ \$(cat '$T/msg'; printf x) == \"add this directory for the agent? The approval covers this directory and everything below it (subfolders, nested repos, worktrees inside). Do not approve a shared or very broad directory such as /tmp or /mnt.\"\$'\\n\\n'\"$T/repo\"x ]]"
rm -f "$AP"; PSMODE=yes PATH=$E:$PATH script -qec "$RW/bin/bw-approve add" /dev/null </dev/null >/dev/null 2>&1
PSMODE=no PATH=$E:$PATH script -qec "$RW/bin/bw-approve revoke" /dev/null </dev/null >"$T/out" 2>&1; rc=$?
ok "ki2 revoke answered No: rc 2 and the list is unchanged" bash -c "[[ $rc == 2 ]] && grep -qFx '$T/repo' '$AP'"
cp "$T/approved.bak" "$AP"

echo "-- re-prompt allow-list and trashed entries"
jq -c '. + [
 {"id":"d2200000-0000-4000-8000-000000000001","name":"rp-str","folderId":"f1","reprompt":"1","type":1,"login":{"username":"u-rp-str","password":"REPLACE-me:pw-rp-str","uris":[]}},
 {"id":"d2200000-0000-4000-8000-000000000002","name":"rp-true","folderId":"f1","reprompt":true,"type":1,"login":{"username":"u-rp-true","password":"REPLACE-me:pw-rp-true","uris":[]}},
 {"id":"d2200000-0000-4000-8000-000000000003","name":"rp-two","folderId":"f1","reprompt":2,"type":1,"login":{"username":"u-rp-two","password":"REPLACE-me:pw-rp-two","uris":[]}},
 {"id":"d2200000-0000-4000-8000-000000000004","name":"rp-null","folderId":"f1","reprompt":null,"type":1,"login":{"username":"u-rp-null","password":"pw-rp-null","uris":[]}},
 {"id":"d2200000-0000-4000-8000-000000000005","name":"rp-zero","folderId":"f1","reprompt":0,"type":1,"login":{"username":"u-rp-zero","password":"REPLACE-me:pw-rp-zero","uris":[]}},
 {"id":"d2200000-0000-4000-8000-000000000006","name":"trashed","folderId":"f1","reprompt":0,"deletedDate":"2026-01-02T00:00:00.000Z","type":1,"login":{"username":"u-trashed","password":"REPLACE-me:pw-trashed","uris":[]}}]' "$STUB_DIR/items.json" >"$T/items.new" && mv "$T/items.new" "$STUB_DIR/items.json"
for n in rp-str rp-true rp-two; do
  chk "$n-by-name" 125 "$R/bin/bw-run" -e T="bw://$n/username" --no-mask -- sh -c 'echo "got=$T"'; has "(before run; code 5)"; hasnot "got="
done
chk reprompt-by-uuid 125 "$R/bin/bw-run" -e T=bw://d2200000-0000-4000-8000-000000000001/username --no-mask -- sh -c 'echo "got=$T"'; has "(before run; code 5)"
chk rp-null-is-released 0 "$R/bin/bw-run" -e T=bw://rp-null/username --no-mask -- sh -c 'echo "got=$T"'; has "got=u-rp-null"
chk rp-zero-is-released 0 "$R/bin/bw-run" -e T=bw://rp-zero/username --no-mask -- sh -c 'echo "got=$T"'; has "got=u-rp-zero"
chk trashed-by-uuid 125 "$R/bin/bw-run" -e T=bw://d2200000-0000-4000-8000-000000000006/username --no-mask -- sh -c 'echo "got=$T"'; has "(before run; code 6)"; hasnot "got="
chk trashed-by-name 125 "$R/bin/bw-run" -e T=bw://trashed/username --no-mask -- sh -c 'echo "got=$T"'; has "(before run; code 6)"
chk find-lists-all-marks-usable 0 "$R/bin/bw-find" rp-; has rp-null; has rp-zero; has rp-str; has rp-true; has rp-two; hasnot pw-rp-
ok "lookups list the re-prompt entries with reprompt=true and usable=false; rp-null and rp-zero are usable" jq -e '([.[]|select(.name|test("^rp-(str|true|two)$"))]|length==3 and all(.[]; .reprompt==true and .usable==false)) and ([.[]|select(.name|test("^rp-(null|zero)$"))]|length==2 and all(.[]; .reprompt==false and .usable==true))' "$T/out"
chk find-trashed-not-listed 6 "$R/bin/bw-find" trashed

echo "-- bw-env-set refuses a third argument next to bw://item/FIELD"
rm -f .env.d24
chk third-positional-with-field-ref 2 "$R/bin/bw-env-set" D24K bw://dummy-api/username password --file .env.d24 --create; ok "nothing written" test ! -e .env.d24
chk plain-item-and-field 0 "$R/bin/bw-env-set" D24K dummy-api username --file .env.d24 --create
chk ref-without-field-and-third 0 "$R/bin/bw-env-set" D24L bw://dummy-api username --file .env.d24
rm -f .env.d24


echo "-- no secret in any process argument (master password, API secret, session key, Secrets Manager token)"
# An unrelated process polls /proc/<pid>/cmdline of every new process while real lock/login/unlock/env-set/bw-run/interactive-unlock
# cycles run against the stub bw (no shim on the path). Control: a process that does carry a session key in its argv must be seen.
rm -f "$T/ready" "$T/stop" "$T/scan.out"
python3 -I -B "$R/tests/stub/argvscan.py" "$T/scan.out" "$T/ready" "$T/stop" & scp=$!
for _ in $(seq 100); do [[ -e $T/ready ]] && break; sleep 0.05; done
( exec -a argvscan-control bash -c 'sleep 2; :' _ BW_SESSION=ZHVtbXktc2Vzc2lvbi1rZXktZHVtbXktc2Vzc2lvbi1rZXktZHVtbXk= ) & ctl=$!
ncyc=0
for i in 1 2 3 4 5 6 7 8; do
  lock; rm -f "$STUB_DIR/loggedin"; : >.env.argv
  "$R/bin/bw-env-set" ARGV dummy-api --file .env.argv >/dev/null 2>&1 && ncyc=$((ncyc + 1))
  "$R/bin/bw-run" -e S="bws://$U" --no-mask -- true >/dev/null 2>&1
done
lock; touch "$STUB_DIR/loggedin"
script -qec "$R/bin/bw-unlock --interactive" /dev/null </dev/null >/dev/null 2>&1; lock
wait "$ctl" 2>/dev/null; touch "$T/stop"; wait "$scp"
rm -f .env.argv
ok "the scan ran against $ncyc real login+unlock+env-set cycles (stub bw saw login and unlock each time)" bash -c '[[ $1 -eq 8 && $(grep -c "^login" "$2") -ge 8 && $(grep -c "^unlock" "$2") -ge 9 ]]' _ "$ncyc" "$STUB_DIR/calls.log"
ok "control: the scanner saw a session key in the argv of the control process" grep -q 'BW_SESSION... in argv of a `argvscan-control` process' "$T/scan.out"
ok "the scanner inspected processes (not an empty scan)" bash -c '[[ $(sed -n "s/^# pids inspected: //p" "$1") -gt 200 ]]' _ "$T/scan.out"
ok "no BWC_PW / BW_CLIENTSECRET / BW_CLIENTID / BWS_ACCESS_TOKEN / BW_SESSION assignment (or dummy secret) in the argv of any other process" bash -c '! grep -v "^#" "$1" | grep -v "argvscan-control" | grep -q .' _ "$T/scan.out"
{ grep -v "^#" "$T/scan.out" | grep -v "argvscan-control" | sed 's/^/  argv hit: /'; } || true   # names what a failure found
rm -f "$T/scan.out"
# bw/bws still get exactly the allow-list in their environment (the environment, not argv, is how the secrets arrive)
printf '#!/bin/sh\ntr "\\0" "\\n" </proc/$$/environ | sed "s/=.*//" | sort >>"%s/envnames"\nexec "%s" "$@"\n' "$T" "$STUBBW" >"$T/envspy.bw"
mkdir -p "$T/envspy"; mv "$T/envspy.bw" "$T/envspy/bw"; chmod +x "$T/envspy/bw"; : >"$T/envnames"
lock; rm -f "$STUB_DIR/loggedin"
chk secrets-still-reach-bw-through-the-environment 0 env PATH="$T/envspy:$PATH" NODE_OPTIONS=--inspect HTTPS_PROXY=http://127.0.0.1:9 BITWARDENCLI_APPDATA_DIR=/nonexistent A_B=1 'A-B=1' 'BASH_FUNC_jq%%=() { echo hijacked; }' SHELLOPTS=xtrace BASHOPTS=cmdhist "$R/bin/bw-env-set" ARGV dummy-api --file .env.argv --create
ok "the unlock call got BWC_PW, the login call BW_CLIENTID+BW_CLIENTSECRET, later calls BW_SESSION" bash -c 'for n in BWC_PW BW_CLIENTID BW_CLIENTSECRET BW_SESSION; do grep -qx $n "$1" || exit 1; done' _ "$T/envnames"
ok "nothing outside the allow-list reached bw (NODE_OPTIONS, proxy, appdata dir, A_B, the non-identifier names A-B and BASH_FUNC_jq%%, bash's SHELLOPTS/BASHOPTS)" bash -c '! grep -Eqx "NODE_OPTIONS|HTTPS_PROXY|BITWARDENCLI_APPDATA_DIR|A_B|A-B|BASH_FUNC_jq%%|SHELLOPTS|BASHOPTS" "$1"' _ "$T/envnames"
ok "the allow-listed names that were set did reach bw (PATH, HOME)" bash -c 'grep -qx PATH "$1" && grep -qx HOME "$1"' _ "$T/envnames"
rm -f .env.argv; touch "$STUB_DIR/loggedin"

echo "-- a bw under HOME (nvm, ~/.local/bin) must be found by the operator commands and by the expiry job"
mkdir -p "$HOME/.local/bin" "$HOME/work"; ln -sf "$STUBBW" "$HOME/.local/bin/bw"
HBW=$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin      # bw is found ONLY below HOME (the stub bin directory of the sandbox is not on this PATH)
for wd in "$HOME" "$HOME/work"; do
  nm=${wd##*/}
  cd "$wd" || exit 1
  chk "bw-under-home-status-from-$nm" 0 env PATH="$HBW" "$R/bin/bw-status"; has "vault:"; hasnot "required tool missing"; hasnot "ignoring unsafe PATH"
  chk "bw-under-home-lock-from-$nm" 0 env PATH="$HBW" "$R/bin/bw-lock"; hasnot "required tool missing"
done
cd "$HOME" || exit 1
chk bw-under-home-unlock-interactive-from-home 0 script -qec "env PATH=$HBW $R/bin/bw-unlock --interactive" /dev/null; has "unlocked until"; lock
printf '#!/usr/bin/env -S bash -p\nsource "$1/lib/bw-common.sh"\ncase $PATH in "$HOME/.local/bin":*) command -v bw ;; *) echo "dropped: $PATH"; exit 1 ;; esac\n' >"$T/pathprobe.sh"; chmod +x "$T/pathprobe.sh"
chk library-keeps-a-path-dir-below-a-non-repository-cwd 0 env PATH="$HBW" "$T/pathprobe.sh" "$R"; has "$HOME/.local/bin/bw"
cd "$T/repo" || exit 1
# the expiry job as systemd starts it: a transient user service whose working directory contains the bw directory
EU=bwroundd$$; : >"$STUB_DIR/calls.log"
bwc_run_expiry() { # WORKDIR: run bin/bw-lock --quiet the way the timer's service does (same PATH + instance + a service working directory); sets EXP_RC
  systemd-run --user --quiet --wait --pipe --collect --unit="$EU" -p WorkingDirectory="$1" --setenv=PATH="$HBW" --setenv=BITWARD_INSTANCE="$BITWARD_INSTANCE" \
    --setenv=HOME="$HOME" --setenv=XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" "$R/bin/bw-lock" --quiet >"$T/exp.out" 2>&1; EXP_RC=$?
}
touch "$STUB_DIR/loggedin"; ( cd "$T/repo" && PATH=$HBW "$R/bin/bw-unlock" >/dev/null 2>&1 )
bwc_run_expiry "$HOME"
ok "expiry job with working directory = HOME and bw under HOME: bw-lock exits 0" test "$EXP_RC" = 0
ok "... and it really called 'bw lock'" grep -q '^lock' "$STUB_DIR/calls.log"
ok "... and removed the expiry marker and the key" bash -c "[[ ! -e '$RT/expires' && \$(keyctl search @u user '$kn' 2>/dev/null | wc -l) == 0 ]]"
systemctl --user stop "$EU.service" >/dev/null 2>&1 || true
ok "the real timer's service starts in / (not in the user's home)" bash -c "( cd '$T/repo' && PATH='$HBW' '$R/bin/bw-unlock' >/dev/null 2>&1 ); systemctl --user show 'bitward-autolock-$BITWARD_INSTANCE.service' -p WorkingDirectory | grep -qx 'WorkingDirectory=/'"
lock
# controls: what is still dropped
mkspy "$T/unappr"; : >"$T/loot"; lock
chk control-absolute-cwd-entry-outside-a-repository-still-dropped 0 bash -c "cd $T/unappr && env PATH=$T/unappr:$PATH $R/bin/bw-status"; has "ignoring unsafe PATH"
ok "control: the planted jq in a non-repository cwd saw nothing" test ! -s "$T/loot"
rm -f "$T/unappr/jq" "$T/unappr/bw"
git -C "$HOME" init -q
chk control-repository-at-home-keeps-the-inside-rule 70 bash -c "cd $HOME && env PATH=$HBW $R/bin/bw-status"; has "required tool missing: bw"; has "ignoring unsafe PATH"
rm -rf "$HOME/.git" "$HOME/.local/bin/bw"

echo "-- HOME unset or empty follows the exit-code contract (2; bw-run 125 with the code in the message)"
for sc in "$R"/bin/bw-*; do
  n=${sc##*/}; [[ $n != bw-help ]] || continue   # bw-help reads no HOME or vault: it never reports "HOME is not set"
  w=2; [[ $n != bw-run ]] || w=125
  chk "$n-home-unset" $w env -i "$sc" -- true; has "HOME is not set"; hasnot "unbound variable"
done
chk home-empty 2 env HOME= "$R/bin/bw-status"; has "HOME is not set"
chk home-unset-with-path 2 env -u HOME "$R/bin/bw-find" x; has "HOME is not set"
chk bw-run-says-code 125 env -i "$R/bin/bw-run" -e X=dummy-api -- true; has "(before run; code 2)"

echo "-- bw-fill-chrome after the fill+submit happened: a broken stdout does not change the exit code (see smoke-7)"
ok "bin/bw-fill-chrome reports through bwc_say" grep -q 'bwc_say "$out"' "$R/bin/bw-fill-chrome"

echo "-- the expiry job's service waits for the vault lock that the unlocker holds"
mkdir -p "$T/slowun"; printf '#!/bin/sh\n[ "$1" = unlock ] && sleep 4\nexec "%s" "$@"\n' "$STUBBW" >"$T/slowun/bw"; chmod +x "$T/slowun/bw"
lock; rm -f "$T/bu.rc"
( PATH="$T/slowun:$PATH" "$R/bin/bw-unlock" >"$T/bu.out" 2>&1; echo $? >"$T/bu.rc" ) & bu=$!
sleep 1.5
systemd-run --user --quiet --unit="bitward-autolock-$BITWARD_INSTANCE" --collect flock -w 120 "$RT/bw.lock" sleep 30 >/dev/null 2>&1
ok "the old expiry job is waiting for the vault lock while the unlocker holds it" systemctl --user is-active --quiet "bitward-autolock-$BITWARD_INSTANCE.service"
wait "$bu"
ok "the unlock completed (rc 0, 'unlocked until')" bash -c '[[ $(cat "$1/bu.rc") == 0 ]] && grep -q "unlocked until" "$1/bu.out"' _ "$T"
ok "the waiting old service was stopped and the session is intact" bash -c "! systemctl --user is-active --quiet 'bitward-autolock-$BITWARD_INSTANCE.service' && [[ \$(keyctl search @u user '$kn' 2>/dev/null | wc -l) == 1 ]]"
ok "the new auto-lock timer is armed" bash -c "systemctl --user list-timers --all | grep -q 'bitward-autolock-$BITWARD_INSTANCE'"
systemctl --user stop "bitward-autolock-$BITWARD_INSTANCE.service" >/dev/null 2>&1 || true; lock

stub_down
