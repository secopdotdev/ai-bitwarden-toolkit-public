#!/usr/bin/env bash
# Smoke (offline): lib/bw_cdp.py, bw-fill-chrome and bw-capture-chrome against tests/stub/fake_cdp.py.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_ROOT; touch "$STUB_DIR/loggedin"; log=$T/ins.log; port=$((20000 + RANDOM % 20000)); cdp=http://127.0.0.1:$port
REAL_PY=$(command -v python3)
# dummy vault entry whose URI list holds a null and a number (both must be ignored, not crash)
jq -c '. + [{"id":"cccccccc-cccc-cccc-cccc-cccccccccccc","name":"dummy-nulluri","folderId":"f1","reprompt":0,"type":1,"login":{"username":"dmyuser","password":"REPLACE-me:dummy-nulluri-pw","uris":[{"uri":null},{"uri":5},{"uri":"https://example.test:8443/x"}]},"notes":null,"fields":[]}]' "$STUB_DIR/items.json" >"$T/i2" && mv "$T/i2" "$STUB_DIR/items.json"
# child-process recorder: the python3 that the scripts run logs its argv and env (no secret values here), then runs the real python3
printf '#!/bin/bash\n{ printf "ARGV"; printf " [%%s]" "$@"; printf "\\n"; env; echo ENDENV; } >>"%s"\nexec "%s" "$@"\n' "$T/child.log" "$REAL_PY" >"$T/bin/python3"; chmod +x "$T/bin/python3"
cat >"$T/probe.py" <<'PY'
import runpy, sys
runpy.run_path(sys.argv[1], run_name="probe")
print(sys.modules["websockets"].__file__)
PY
mkdir -p "$T/plant/websockets"; printf 'print("PLANTED-websockets")\n' >"$T/plant/websockets/__init__.py"
VEND="$R/lib/vendor/websockets/__init__.py"
ok "websockets resolves to lib/vendor (helper's own import)" test "$(python3 -I -B "$T/probe.py" "$R/lib/bw_cdp.py" | tail -1)" = "$VEND"
ok "planted PYTHONPATH websockets not loaded" bash -c "PYTHONPATH='$T/plant' python3 -I -B '$T/probe.py' '$R/lib/bw_cdp.py' >'$T/pp.out' 2>&1; ! grep -q PLANTED '$T/pp.out' && tail -1 '$T/pp.out' | grep -qxF '$VEND'"
ok "planted cwd websockets not loaded" bash -c "cd '$T/plant' && python3 -I -B '$T/probe.py' '$R/lib/bw_cdp.py' >'$T/cw.out' 2>&1; ! grep -q PLANTED '$T/cw.out' && tail -1 '$T/cw.out' | grep -qxF '$VEND'"
ok "no logging config in helper" bash -c "! grep -q 'logging.basicConfig' '$R/lib/bw_cdp.py'"
python3 -I -B "$R/tests/stub/fake_cdp.py" "$port" https://example.test:8443 "$log" 2>/dev/null & fp=$!; sleep 1.5
HELPER=${SMOKE7_HELPER:-$R/lib/bw_cdp.py}     # SMOKE7_HELPER: run the checks against another copy of the helper (e.g. git HEAD) to prove they can fail
h=(python3 -I -B "$HELPER")
meta() { jq -cn --arg cdp "$cdp" --argjson o "$1" --argjson f "$2" --arg s "${3:-}" '{cdp:$cdp,target:"",origins:$o,fields:$f,submit:(if $s=="" then null else $s end),sel:"#tok"}'; }
O='["https://example.test:8443"]'
printf '%s\0%s\0%s\0' "$(meta "$O" '[{"sel":"#u"},{"sel":"#p"}]' '#go')" dmyuser dmy-pass-1 >"$T/in"
STUB_INFILE=$T/in chk helper-fill 0 "${h[@]}" fill; has "filled 2 fields on https://example.test:8443"; hasnot dmy-pass-1
ok "typed 2 values then clicked" test "$(cat "$log")" = $'insert len=7\ninsert len=10\nclick'
rm -f "$log"; printf '%s\0%s\0' "$(meta '["https://other.test"]' '[{"sel":"#u"}]')" dmyuser >"$T/in"
STUB_INFILE=$T/in chk helper-origin-mismatch 5 "${h[@]}" fill; has "origin mismatch"; ok "nothing typed" test ! -e "$log"
printf '%s\0%s\0%s\0' "$(meta "$O" '[{"sel":"#u"},{"sel":"#nope"}]')" a b >"$T/in"
STUB_INFILE=$T/in chk helper-bad-second-field 5 "${h[@]}" fill; ok "nothing typed (pass 1 checks all)" test ! -e "$log"
printf '%s\0%s\0%s\0' "$(meta "$O" '[{"sel":"#u"},{"sel":"#p"}]' '#nope')" a b >"$T/in"
STUB_INFILE=$T/in chk helper-bad-submit 5 "${h[@]}" fill; ok "nothing typed (submit checked before typing)" test ! -e "$log"
printf '%s\0%s\0' "$(meta '[]' '[{"sel":"#u"}]')" a >"$T/in"; STUB_INFILE=$T/in chk helper-no-origins 5 "${h[@]}" fill
printf '%s\0' "$(meta '[]' '[]')" >"$T/in"; STUB_INFILE=$T/in chk helper-capture-no-origins 5 "${h[@]}" capture
printf '%s\0' "$(meta "$O" '[]')" >"$T/in"; STUB_INFILE=$T/in chk helper-capture 0 "${h[@]}" capture; ok "capture prints the page value" test "$(head -c 18 "$T/out")" = dmy-captured-token
printf '%s\0' "$(jq -cn '{cdp:"http://127.0.0.1:1",origins:["https://a.test"],fields:[{sel:"#u"}]}')" x >"$T/in"; STUB_INFILE=$T/in chk helper-unreachable 70 "${h[@]}" fill
printf '%s\0%s\0' "$(meta "$O" '[{"sel":"#u"}]')" a >"$T/in"; export PYTHONPATH=$T/plant; STUB_INFILE=$T/in chk helper-planted-pythonpath 0 "${h[@]}" fill; unset PYTHONPATH
hasnot PLANTED; has "filled 1 fields"
# An ambient proxy must never see the websocket (the logging listener records any connection or bytes)
pp=$((20000 + RANDOM % 20000)); [[ $pp != "$port" ]] || pp=$((pp + 1))
cat >"$T/lis.py" <<'LISTENER'
import socket, sys
port, out = int(sys.argv[1]), sys.argv[2]
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", port)); s.listen(5); s.settimeout(60)
while True:
    try: c, _ = s.accept()
    except socket.timeout: break
    c.settimeout(2)
    try: data = c.recv(4096)
    except Exception: data = b""
    open(out, "ab").write(data or b"<connected, no bytes>\n")
    c.close()
LISTENER
python3 -I -B "$T/lis.py" "$pp" "$T/proxy.log" 2>/dev/null & lp=$!; sleep 0.5
PX=http://127.0.0.1:$pp
printf '%s\0%s\0' "$(meta "$O" '[{"sel":"#u"}]')" dmyuser >"$T/in"
export http_proxy=$PX HTTP_PROXY=$PX https_proxy=$PX HTTPS_PROXY=$PX ALL_PROXY=$PX all_proxy=$PX ws_proxy=$PX WS_PROXY=$PX
STUB_INFILE=$T/in chk helper-ambient-proxy-fill 0 "${h[@]}" fill; has "filled 1 fields"
printf '%s\0' "$(meta "$O" '[]')" >"$T/in"; STUB_INFILE=$T/in chk helper-ambient-proxy-capture 0 "${h[@]}" capture; has "captured"
unset http_proxy HTTP_PROXY https_proxy HTTPS_PROXY ALL_PROXY all_proxy ws_proxy WS_PROXY
ok "ambient proxy received nothing (fill and capture)" test ! -e "$T/proxy.log"
kill "$lp" 2>/dev/null; wait "$lp" 2>/dev/null || true
# The page's own JS forges the origin (claims example.test); the browser-side frame URL is evil.test -> nothing typed
ff_port=$((20000 + RANDOM % 20000)); [[ $ff_port != "$port" && $ff_port != "$pp" ]] || ff_port=$((ff_port + 2))
python3 -I -B "$R/tests/stub/fake_cdp.py" "$ff_port" https://evil.test:8443 "$T/forge.ins" https://example.test:8443 2>/dev/null & ff=$!; sleep 1.5
fmeta() { jq -cn --arg cdp "http://127.0.0.1:$ff_port" --argjson o "$O" --argjson f '[{"sel":"#u"},{"sel":"#p"}]' '{cdp:$cdp,target:"",origins:$o,fields:$f,submit:null,sel:"#tok"}'; }
printf '%s\0%s\0%s\0' "$(fmeta)" dmyuser dmy-pass-2 >"$T/in"
STUB_INFILE=$T/in chk helper-forged-origin-fill 5 "${h[@]}" fill; has "origin mismatch: page is https://evil.test:8443"; hasnot dmy-pass-2
ok "forged origin: nothing typed" test ! -e "$T/forge.ins"
printf '%s\0' "$(fmeta)" >"$T/in"; STUB_INFILE=$T/in chk helper-forged-origin-capture 5 "${h[@]}" capture; has "origin mismatch"; hasnot dmy-captured-token
ok "forged origin: capture refused" test ! -s "$T/forge.ins"
kill "$ff" 2>/dev/null
# The Windows host resolver is part of the toolkit (lib/resolve-windows-host, no environment override): run the scripts from
# a copy of the tree $T/tree whose resolver is a stub.
TR=$T/tree; mkdir -p "$TR/tests"; cp -r "$R/bin" "$R/lib" "$TR/"; cp "$R/tests/drv.sh" "$TR/tests/drv.sh"
RES=$TR/lib/resolve-windows-host
printf '#!/usr/bin/env bash\necho "{\\"windows_target\\":\\"127.0.0.1\\"}"\n' >"$RES"; chmod +x "$RES"
# Is something listening on 127.0.0.1:$1? Time-limited: in WSL mirrored networking a connect to a free loopback port can
# hang for minutes instead of being refused.
port_open() { timeout 1 bash -c 'exec 3<>"/dev/tcp/127.0.0.1/$1"' _ "$1" 2>/dev/null; }
# a port with no listener, for the "Chrome is not running" cases (BITWARD_CDP_PORT must be 1024..65535 and not 9222)
dead=$((45000 + RANDOM % 10000)); while port_open "$dead"; do dead=$((dead + 1)); done
export BITWARD_CDP_PORT=$port; rm -f "$log" "$T/child.log"
export BWC_NEW=dummy-ambient-leak BWC_VAL=dummy-ambient-leak BWC_ITEM=dummy-ambient-leak BWC_CDP=http://127.0.0.1:1
chk fill 0 "$TR/bin/bw-fill-chrome" dummy-api --field '#u=username' --field 'input[type=password]=password' --totp '#otp' --submit '#go'
unset BWC_NEW BWC_VAL BWC_ITEM BWC_CDP
has "filled 3 fields on https://example.test:8443"; hasnot REPLACE-me:dummy-secret-1; hasnot 123456
ok "typed username(7) password(25) totp(6), clicked" test "$(cat "$log")" = $'insert len=7\ninsert len=25\ninsert len=6\nclick'
ok "no secret, username, TOTP or ambient BWC_* in any child argv/env" bash -c "[[ -s '$T/child.log' ]] && ! grep -q -e REPLACE-me:dummy-secret-1 -e dummy-field-val -e dmy-captured-token -e dummy-ambient-leak -e dmy-pass -e REPLACE-me:dummy-nulluri-pw -e '123456' -e dmyuser -e 'BWC_NEW=' -e 'BWC_VAL=' -e 'BWC_ITEM=' '$T/child.log'"
rm -f "$log"
ok "closed stdout does not hang the fill, and the fill happened and exits 0" bash -c "timeout 60 '$TR/bin/bw-fill-chrome' dummy-api --field '#u=username' >&- 2>/dev/null; rc=\$?; [ \$rc -eq 0 ] && [ \"\$(cat '$log')\" = 'insert len=7' ]"
rm -f "$log"
chk fill-null-uri 0 "$TR/bin/bw-fill-chrome" dummy-nulluri --field '#u=username'; has "filled 1 fields on https://example.test:8443"
rm -f "$log"
chk fill-bad-selector 5 "$TR/bin/bw-fill-chrome" dummy-api --field '#u=username' --field '#nope=password'; ok "nothing typed" test ! -e "$log"
chk fill-bad-submit 5 "$TR/bin/bw-fill-chrome" dummy-api --field '#u=username' --submit '#nope'; ok "nothing typed" test ! -e "$log"
chk fill-no-uri 5 "$TR/bin/bw-fill-chrome" dummy-cert --field '#u=notes'; has "no http(s) address"
chk fill-outside-folder 5 "$TR/bin/bw-fill-chrome" dummy-outside --field '#u=username'
chk fill-missing-field 6 "$TR/bin/bw-fill-chrome" dummy-api --field '#u=username' --field '#p=nosuchfield'; ok "nothing typed" test ! -e "$log"
chk fill-bad-arg 2 "$TR/bin/bw-fill-chrome" dummy-api --field 'input[type=password]'
chk fill-chrome-down 70 env BITWARD_CDP_PORT=$dead "$TR/bin/bw-fill-chrome" dummy-api --field '#u=username'; has "not running"
rm -f "$STUB_DIR/calls.log"
chk fill-unapproved 5 bash -c "cd $T/unappr && $TR/bin/bw-fill-chrome dummy-api --field '#u=username'"; ok "unapproved: zero bw calls" test ! -e "$STUB_DIR/calls.log"
chk capture-unapproved 5 bash -c "cd $T/unappr && $TR/bin/bw-capture-chrome '#tok' dummy-api API_KEY"; ok "unapproved capture: zero bw calls" test ! -e "$STUB_DIR/calls.log"
chk capture 0 "$TR/bin/bw-capture-chrome" '#tok' dummy-api API_KEY; has "stored in 11111111-1111-1111-1111-111111111111 field API_KEY"; hasnot dmy-captured-token
ok "token in vault payload" jq -e '[.fields[]|select(.name=="API_KEY")|.value]==["dmy-captured-token"]' "$STUB_DIR/edited.json"
cp "$STUB_DIR/edited.json" "$T/e.before"
chk capture-bad-selector 5 "$TR/bin/bw-capture-chrome" '#nope' dummy-api API_KEY; ok "vault untouched" cmp -s "$STUB_DIR/edited.json" "$T/e.before"
chk capture-unknown-entry 6 "$TR/bin/bw-capture-chrome" '#tok' no-such-entry token
chk capture-outside-folder 5 "$TR/bin/bw-capture-chrome" '#tok' dummy-outside token
chk capture-usage 2 "$TR/bin/bw-capture-chrome" '#tok' dummy-api
echo "-- resolver child env / port / proxy, field before page, hostile verdict text"
drv=$TR/tests/drv.sh
printf 'case $0 in *resolve-windows-host) echo "{\\"windows_target\\":\\"localhost\\"}"; exit 0 ;; esac\n' >"$T/benv"
chk cdp-url-plain 0 "$drv" 'bwc_cdp_url; echo "CDP=$BWC_CDP"'; has "CDP=http://127.0.0.1:$port"
chk cdp-url-ignores-bash-env 0 env BASH_ENV="$T/benv" "$drv" 'bwc_cdp_url; echo "CDP=$BWC_CDP"'; has "CDP=http://127.0.0.1:$port"; hasnot localhost
chk fill-ignores-bash-env 0 env BASH_ENV="$T/benv" "$TR/bin/bw-fill-chrome" dummy-api --field '#u=username'; has "filled 1 fields on https://example.test:8443"
for bp in '80@evil.test' 0 65536 abc 123456 -1 '1 2' 1 80 1023 9222 09222; do chk "cdp-url-bad-port-$bp" 2 env BITWARD_CDP_PORT="$bp" "$drv" 'bwc_cdp_url'; done
pp2=$((20000 + RANDOM % 20000)); python3 -I -B "$T/lis.py" "$pp2" "$T/proxy2.log" 2>/dev/null & lp2=$!; sleep 0.5
chk cdp-url-ignores-proxy 0 env http_proxy=http://127.0.0.1:$pp2 HTTP_PROXY=http://127.0.0.1:$pp2 ALL_PROXY=http://127.0.0.1:$pp2 "$drv" 'bwc_cdp_url; echo "CDP=$BWC_CDP"'; has "CDP=http://127.0.0.1:$port"
ok "ambient proxy received nothing from the curl probe" test ! -e "$T/proxy2.log"
kill "$lp2" 2>/dev/null; wait "$lp2" 2>/dev/null || true
echo "-- no environment override for the resolver, resolver host must be private, closed stdout after a capture"
# (1) no environment variable redirects the resolver: an alternative that leaves a marker must not even be executed
mkdir -p "$T/evilres/bin" "$T/evilres/lib"; printf '#!/usr/bin/env bash\ntouch "%s/evilres.ran"\necho "{\\"windows_target\\":\\"127.0.0.1\\"}"\n' "$T" >"$T/evilres/lib/resolve-windows-host"; chmod +x "$T/evilres/lib/resolve-windows-host"
cp "$T/evilres/lib/resolve-windows-host" "$T/evilres/bin/resolve-windows-host"
chk resolver-env-ignored 0 env RESOLVER_OVERRIDE="$T/evilres" BWC_ROOT="$T/evilres" "$drv" 'bwc_cdp_url; echo "CDP=$BWC_CDP"'; has "CDP=http://127.0.0.1:$port"
ok "resolver-env-ignored: the resolver named by a variable never ran" test ! -e "$T/evilres.ran"
mv "$RES" "$RES.keep"
chk resolver-missing-is-70 70 env RESOLVER_OVERRIDE="$T/evilres" "$drv" 'bwc_cdp_url'; has "resolve-windows-host is missing"
ok "resolver-missing: the variable's resolver never ran" test ! -e "$T/evilres.ran"
mv "$RES.keep" "$RES"
# (2) the resolver's answer must be localhost or a private IPv4 literal; curl is a logging stand-in so that "the probe was sent" is observable
mkdir -p "$T/curlshim"; printf '#!/bin/sh\necho "$*" >>"%s/curl.calls"\nexit 0\n' "$T" >"$T/curlshim/curl"; chmod +x "$T/curlshim/curl"
printf '#!/usr/bin/env bash\ncat "$(dirname "$0")/../answer.json"\n' >"$RES"
for hh in cdp.public-host.example 8.8.8.8 172.32.0.1 172.15.0.1 192.169.1.1 0.0.0.0 169.254.169.254 100.64.0.1 127.1 010.0.0.1 300.1.1.1 localhost.evil.test 127.0.0.1.evil.test 11.0.0.1 '1.2.3'; do
  printf '{"windows_target":"%s"}\n' "$hh" >"$TR/answer.json"; rm -f "$T/curl.calls"
  chk "cdp-host-refused-$hh" 70 env PATH="$T/curlshim:$PATH" "$drv" 'bwc_cdp_url; echo "CDP=$BWC_CDP"'; hasnot "CDP="
  ok "cdp-host-refused-$hh: no probe was sent to it" test ! -e "$T/curl.calls"
done
for hh in localhost 127.0.0.1 127.5.5.5 10.1.2.3 172.16.0.1 172.31.255.255 192.168.1.1; do
  printf '{"windows_target":"%s"}\n' "$hh" >"$TR/answer.json"; rm -f "$T/curl.calls"
  chk "cdp-host-accepted-$hh" 0 env PATH="$T/curlshim:$PATH" "$drv" 'bwc_cdp_url; echo "CDP=$BWC_CDP"'; has "CDP=http://$hh:$port"
  ok "cdp-host-accepted-$hh: probe sent" test -s "$T/curl.calls"
done
printf '#!/usr/bin/env bash\necho "{\\"windows_target\\":\\"127.0.0.1\\"}"\n' >"$RES"
chk fill-still-works-after-resolver-checks 0 "$TR/bin/bw-fill-chrome" dummy-api --field '#u=username'; has "filled 1 fields on https://example.test:8443"
echo "-- lib/resolve-windows-host: mirrored -> 127.0.0.1, nat -> the default-route gateway, every other mode fails closed"
# The resolver calls fixed system paths, so these cases run a scratch copy whose two paths point at stand-ins.
NS=$T/netshim; mkdir -p "$NS"
printf '#!/bin/sh\n[ "$*" = --networking-mode ] || exit 2\n[ -f "%s/mode" ] || exit 1\ncat "%s/mode"\n' "$NS" "$NS" >"$NS/wslinfo"
printf '#!/bin/sh\n[ "$*" = "-4 route show default" ] || exit 2\n[ -f "%s/route" ] || exit 1\ncat "%s/route"\n' "$NS" "$NS" >"$NS/ip"
chmod +x "$NS/wslinfo" "$NS/ip"
RS=$T/resolver-under-test
sed -e "s|/usr/bin/wslinfo|$NS/wslinfo|g" -e "s|/usr/sbin/ip|$NS/ip|g" "$R/lib/resolve-windows-host" >"$RS"
sed -e "s|/usr/bin/wslinfo|$T/no-such-wslinfo|g" -e "s|/usr/sbin/ip|$NS/ip|g" "$R/lib/resolve-windows-host" >"$RS.nowsl"
chmod +x "$RS" "$RS.nowsl"
ok "the scratch resolver points at both stand-ins" bash -c "grep -qF '$NS/wslinfo' '$RS' && grep -qF '$NS/ip ' '$RS'"
rw() { env -i PATH="$NS:/usr/bin:/bin" HOME="$HOME" "$RS"; }
answers() { [[ $(rw) == "{\"windows_target\":\"$1\"}" ]]; }
refuses() { local o rc=0; o=$(rw) || rc=$?; [[ $rc == 1 && -z $o ]]; }
echo mirrored >"$NS/mode"; rm -f "$NS/route"; ok "mirrored: 127.0.0.1, no route needed" answers 127.0.0.1
echo nat >"$NS/mode"; echo "default via 172.16.0.1 dev eth0 proto kernel" >"$NS/route"; ok "nat: the default-route gateway" answers 172.16.0.1
printf 'default via 10.0.0.1 dev eth1\ndefault via 10.9.9.9 dev eth2 metric 100\n' >"$NS/route"; ok "nat: two default routes, the first one is used" answers 10.0.0.1
: >"$NS/route"; ok "nat: no default route fails closed" refuses
echo "default dev tun0 scope link" >"$NS/route"; ok "nat: a default route with no gateway fails closed" refuses
echo "default via fe80::1 dev eth0" >"$NS/route"; ok "nat: a non-IPv4 gateway fails closed" refuses
rm -f "$NS/route"; ok "nat: a failing ip command fails closed" refuses
echo "default via 10.0.0.1 dev eth0" >"$NS/route"; rm -f "$NS/mode"; ok "a failing wslinfo fails closed" refuses
: >"$NS/mode"; ok "an empty networking mode fails closed" refuses
# a default route exists, so only the mode decides: in these modes its gateway need not be the Windows host
for m in bridged virtioproxy none Mirrored; do echo "$m" >"$NS/mode"; ok "networking mode $m fails closed" refuses; done
ok "no wslinfo (not WSL): fails closed, whatever the routes say" bash -c "! env -i PATH='$NS:/usr/bin:/bin' HOME='$HOME' '$RS.nowsl' >'$T/nowsl.out' 2>&1 && ! grep -q windows_target '$T/nowsl.out'"
# stand-ins planted on PATH must not choose the target: neither for the scratch copy nor for the shipped file
EV=$T/evilnet; mkdir -p "$EV"
printf '#!/bin/sh\ntouch "%s/ran"\necho nat\n' "$EV" >"$EV/wslinfo"
printf '#!/bin/sh\ntouch "%s/ran"\necho "default via 192.168.66.66 dev eth0"\n' "$EV" >"$EV/ip"
chmod +x "$EV/wslinfo" "$EV/ip"
echo mirrored >"$NS/mode"
ok "stand-ins on PATH are ignored: the fixed path's answer is used" test "$(env -i PATH="$EV:/usr/bin:/bin" HOME="$HOME" "$RS")" = '{"windows_target":"127.0.0.1"}'
ok "the shipped resolver, unchanged, never uses the PATH stand-ins' gateway" bash -c "! env -i PATH='$EV:/usr/bin:/bin' HOME='$HOME' '$R/lib/resolve-windows-host' | grep -qF 192.168.66.66"
ok "no PATH stand-in was ever run" test ! -e "$EV/ran"
cp "$RS" "$RES"; echo mirrored >"$NS/mode"
chk resolver-mirrored-end-to-end 0 env PATH="$EV:$PATH" "$TR/bin/bw-fill-chrome" dummy-api --field '#u=username'; has "filled 1 fields on https://example.test:8443"
ok "no PATH stand-in was run by the fill either" test ! -e "$EV/ran"
printf '#!/usr/bin/env bash\necho "{\\"windows_target\\":\\"127.0.0.1\\"}"\n' >"$RES"
# (3) closed or full stdout after the capture was stored: the vault write happened, so the exit code stays 0 (no retry)
rm -f "$STUB_DIR/edited.json"
chk c-capture-closed-stdout 0 bash -c '"$0" "#tok" dummy-api API_KEY >&-' "$TR/bin/bw-capture-chrome"
ok "c-capture-closed-stdout: the token was stored" jq -e '[.fields[]|select(.name=="API_KEY")|.value]==["dmy-captured-token"]' "$STUB_DIR/edited.json"
rm -f "$STUB_DIR/edited.json"
chk c-capture-full-stdout 0 bash -c '"$0" "#tok" dummy-api API_KEY >/dev/full' "$TR/bin/bw-capture-chrome"
ok "c-capture-full-stdout: the token was stored" jq -e '[.fields[]|select(.name=="API_KEY")|.value]==["dmy-captured-token"]' "$STUB_DIR/edited.json"
# (4) the fill and the submit click happened, so a closed or full stdout, or a reader
# that went away, must not change the exit code (a retry would submit the form again). The check includes the actions themselves.
FA=(--field '#u=username' --field 'input[type=password]=password' --submit '#go'); FACT=$'insert len=7\ninsert len=25\nclick'
rm -f "$log"; chk c-fill-closed-stdout 0 bash -c '"$0" dummy-api "${@}" >&-' "$TR/bin/bw-fill-chrome" "${FA[@]}"
ok "c-fill-closed-stdout: both values typed and the submit clicked, once" test "$(cat "$log")" = "$FACT"
rm -f "$log"; chk c-fill-full-stdout 0 bash -c '"$0" dummy-api "${@}" >/dev/full' "$TR/bin/bw-fill-chrome" "${FA[@]}"
ok "c-fill-full-stdout: both values typed and the submit clicked, once" test "$(cat "$log")" = "$FACT"
rm -f "$log"; chk c-fill-reader-gone 0 bash -c '"$0" dummy-api "${@}" | true; exit ${PIPESTATUS[0]}' "$TR/bin/bw-fill-chrome" "${FA[@]}"
ok "c-fill-reader-gone: both values typed and the submit clicked, once" test "$(cat "$log")" = "$FACT"
rm -f "$log"; chk c-fill-stdout-normal 0 "$TR/bin/bw-fill-chrome" dummy-api "${FA[@]}"; has "filled 2 fields on https://example.test:8443"
chk c-fill-refused-stays-5 5 "$TR/bin/bw-fill-chrome" dummy-api --field '#nope=username'
chk capture-uri-field-before-page 2 env BITWARD_CDP_PORT=$dead "$TR/bin/bw-capture-chrome" '#tok' dummy-api uri
chk capture-ssh-key-field-before-page 2 env BITWARD_CDP_PORT=$dead "$TR/bin/bw-capture-chrome" '#tok' dummy-api ssh-key
chk capture-empty-field-before-page 2 env BITWARD_CDP_PORT=$dead "$TR/bin/bw-capture-chrome" '#tok' dummy-api ''
chk capture-field-prefix-only-before-page 2 env BITWARD_CDP_PORT=$dead "$TR/bin/bw-capture-chrome" '#tok' dummy-api 'field:'
hp=$((20000 + RANDOM % 20000)); FAKE_CDP_R='PAGE-SUPPLIED-TEXT' python3 -I -B "$R/tests/stub/fake_cdp.py" "$hp" https://example.test:8443 "$T/hostile.ins" 2>/dev/null & hf=$!; sleep 1.5
hmeta=$(jq -cn --arg cdp "http://127.0.0.1:$hp" --argjson o "$O" '{cdp:$cdp,target:"",origins:$o,fields:[{sel:"#u"}],submit:null,sel:"#tok"}')
printf '%s\0%s\0' "$hmeta" a >"$T/in"; STUB_INFILE=$T/in chk helper-hostile-verdict-fill 5 "${h[@]}" fill; hasnot PAGE-SUPPLIED-TEXT; has "selector #u: unexpected"
printf '%s\0' "$hmeta" >"$T/in"; STUB_INFILE=$T/in chk helper-hostile-verdict-capture 5 "${h[@]}" capture; hasnot PAGE-SUPPLIED-TEXT
kill "$hf" 2>/dev/null
echo "-- document-pinned fill and capture (navigation, ABA, frame swap, iframe, CDP endpoint); evil origin = https://evil.test:8443"
EV=https://evil.test:8443; AL=https://example.test:8443
nlog=$T/n.log; ntrace=$T/n.trace
nfake() { # ORIGIN SPEC [VAR=val ...]: fresh fake CDP on a free port (nport, pid nfp) with empty log and trace
  local origin=$1 spec=$2 i; shift 2; rm -f "$nlog" "$ntrace"
  while :; do nport=$((20000 + RANDOM % 20000)); port_open "$nport" || break; done
  env FAKE_NAV="$spec" FAKE_TRACE="$ntrace" "$@" python3 -I -B "$R/tests/stub/fake_cdp.py" "$nport" "$origin" "$nlog" 2>/dev/null & nfp=$!
  for i in $(seq 100); do port_open "$nport" && break; sleep 0.05; done
}
nstop() { kill "$nfp" 2>/dev/null; wait "$nfp" 2>/dev/null || true; }
nmeta() { jq -cn --arg cdp "${NCDP:-http://127.0.0.1:$nport}" --argjson o "$O" --argjson f "$1" --arg s "${2:-}" '{cdp:$cdp,target:"",origins:$o,fields:$f,submit:(if $s=="" then null else $s end),sel:"#tok"}'; }
F3='[{"sel":"#u"},{"sel":"#p"},{"sel":"#otp"}]'; F2='[{"sel":"#u"},{"sel":"#p"}]'
in3() { printf '%s\0%s\0%s\0%s\0' "$(nmeta "$F3" '#go')" dmyuser dmy-pass-3 123456 >"$T/in"; }       # inputs always name the CURRENT fake's port
in2() { printf '%s\0%s\0%s\0' "$(nmeta "$F2" '#go')" dmyuser dmy-pass-4 >"$T/in"; }
incap() { printf '%s\0' "$(nmeta '[]')" >"$T/in"; }
atevil() { grep -E "^(insertText|setvalue|click|read) .*origin=$EV" "$ntrace"; }
fill_nav() { # LABEL SPEC TYPED [fake env...]: 3 fields + submit; the page navigates per SPEC; want exit 5, TYPED values set, nothing at the evil origin
  local lab=$1 spec=$2 typed=$3; shift 3
  nfake $AL "$spec" "$@"
  in3
  STUB_INFILE=$T/in chk "$lab: refused" 5 "${h[@]}" fill
  hasnot "filled 3 fields"; hasnot dmy-pass-3; has "page changed"
  ok "$lab: the navigation really happened" grep -q '^NAVIGATED' "$ntrace"
  ok "$lab: nothing set, typed or clicked in the evil origin" bash -c "! grep -qE '^(insertText|setvalue|click|read) .*origin=$EV' '$ntrace'"
  ok "$lab: $typed value(s) set, no submit click" bash -c "[ \"\$(cat '$nlog' 2>/dev/null | grep -c '^insert')\" = $typed ] && ! grep -q '^click' '$nlog' 2>/dev/null"
  nstop
}
fill_nav "fill nav before type 1" "pre@type:1:$EV" 0
fill_nav "fill nav before type 2" "pre@type:2:$EV" 1
fill_nav "fill nav before type 3" "pre@type:3:$EV" 2
fill_nav "fill nav before the submit click" "pre@click:1:$EV" 3
fill_nav "fill nav right after the first frame read" "Page.getFrameTree:1:$EV" 0
fill_nav "fill nav between pinning the world and the first check" "Page.createIsolatedWorld:1:$EV" 0
fill_nav "fill nav right after type 1 (nothing left to type safely)" "type:1:$EV" 1
fill_nav "fill frame swap before type 2" "pre@type:2:swap=$EV" 1
fill_nav "fill frame swap right after the first frame read" "Page.getFrameTree:1:swap=$EV" 0
fill_nav "fill ABA (evil, then back) around type 2" "pre@type:2:$EV,type:2:$AL" 1
fill_nav "fill ABA (evil and back) right after type 1" "type:1:$EV,type:1:$AL" 1
fill_nav "fill nav before type 2, contexts never die" "pre@type:2:$EV" 1 FAKE_CTX_STICKY=1
fill_nav "fill nav before the click, contexts never die" "pre@click:1:$EV" 3 FAKE_CTX_STICKY=1
# same origin again after the detour and contexts that never die: the origin test passes, the loaderId re-check must still refuse
fill_nav "fill ABA, contexts never die (document identity)" "type:1:$EV,type:1:$AL" 3 FAKE_CTX_STICKY=1
# control: no navigation -> assigned in the pinned document, never via Input.insertText
nfake $AL ""; in3
STUB_INFILE=$T/in chk "fill control: no navigation" 0 "${h[@]}" fill; has "filled 3 fields on $AL"; hasnot dmy-pass-3
ok "fill control: values set in the pinned document (setvalue), then one click" bash -c "[ \"\$(grep -c '^setvalue len=.* origin=$AL gen=0 frame=main' '$ntrace')\" = 3 ] && ! grep -q '^insertText' '$ntrace' && [ \"\$(tail -1 '$nlog')\" = click ]"
nstop
ok "helper never calls Input.insertText" bash -c "! grep -q 'call(\"Input.insertText\"' '$HELPER'"
# capture: the read runs in the pinned document
cap_nav() { # LABEL SPEC [fake env...]: capture; the page navigates per SPEC; want exit 5, nothing printed
  local lab=$1 spec=$2; shift 2
  nfake $AL "$spec" "$@"
  incap
  STUB_INFILE=$T/in chk "$lab: refused" 5 "${h[@]}" capture
  hasnot dmy-captured-token; has "page changed"
  ok "$lab: the navigation really happened" grep -q '^NAVIGATED' "$ntrace"
  ok "$lab: nothing read in the evil origin" bash -c "! grep -qE '^read .*origin=$EV' '$ntrace'"
  nstop
}
cap_nav "capture ABA (read at evil, back right after)" "pre@read:1:$EV,read:1:$AL"
cap_nav "capture ABA (evil after the frame read, back after the first script)" "Page.getFrameTree:1:$EV,Runtime.evaluate:1:$AL"
cap_nav "capture ABA, contexts never die (document identity)" "Page.getFrameTree:1:$EV,Page.createIsolatedWorld:1:$AL" FAKE_CTX_STICKY=1
cap_nav "capture nav right after the read" "read:1:$EV"
cap_nav "capture frame swap before the read" "pre@read:1:swap=$EV"
cap_nav "capture nav before the read, contexts never die" "pre@read:1:$EV" FAKE_CTX_STICKY=1
nfake $AL ""; incap
STUB_INFILE=$T/in chk "capture control: no navigation" 0 "${h[@]}" capture; has "captured 18 chars from $AL"
ok "capture control: read in the pinned document" grep -q "^read origin=$AL gen=0 frame=main" "$ntrace"; nstop
# iframes: the top-level frame is the document; a child frame is never used
nfake $AL "" FAKE_CHILD=$EV; in2
STUB_INFILE=$T/in chk "iframe at evil origin inside the allowed page: fill goes to the top document" 0 "${h[@]}" fill; has "filled 2 fields on $AL"
ok "iframe: nothing set in the iframe, no world made for it" bash -c "! grep -qE 'origin=$EV|frame=C1|world frame=C1' '$ntrace'"; nstop
nfake $AL "" FAKE_CHILD=$EV FAKE_FOCUS_STEAL=1; in2
STUB_INFILE=$T/in chk "iframe steals keyboard focus after the check: nothing may land there" 0 "${h[@]}" fill; has "filled 2 fields on $AL"
ok "iframe focus steal: nothing typed in the evil iframe" bash -c "! grep -qE '^(insertText|setvalue|click|read) .*(origin=$EV|frame=C1)' '$ntrace'"
ok "iframe focus steal: both values set in the top document" bash -c "[ \"\$(grep -c '^setvalue .* origin=$AL gen=0 frame=main' '$ntrace')\" = 2 ]"; nstop
nfake $EV "" FAKE_CHILD=$AL; in2       # the attacker frames the allowed site: the top document is evil
STUB_INFILE=$T/in chk "evil top page framing the allowed origin: refused" 5 "${h[@]}" fill; has "origin mismatch: page is $EV"
ok "evil top page: nothing typed" test ! -e "$nlog"; nstop
nfake $AL "" FAKE_CHILD=$AL FAKE_WORLD_IN_CHILD=1; in2       # the world lands in a same-origin iframe: window.top guard
STUB_INFILE=$T/in chk "world created in an (allowed-origin) iframe: refused" 5 "${h[@]}" fill; has "not the top-level frame"
ok "iframe world: nothing set" bash -c "! grep -qE '^(insertText|setvalue|click|read)' '$ntrace'"; nstop
nfake $AL "" FAKE_CHILD=$EV FAKE_WORLD_IN_CHILD=1; in2       # the world lands in an evil iframe
STUB_INFILE=$T/in chk "world created in an evil iframe: refused" 5 "${h[@]}" fill
ok "evil iframe world: nothing set" bash -c "! grep -qE '^(insertText|setvalue|click|read)' '$ntrace'"; nstop
# negative controls: copies of the helper with one guard removed MUST let the matching scenario through (the checks above can fail)
mkdir -p "$T/mut"
mutant() { # NAME SED-EXPR: $T/mut/NAME/bw_cdp.py = helper with the expression applied (vendor linked); must differ from the helper
  mkdir -p "$T/mut/$1"; sed -e "$2" "$R/lib/bw_cdp.py" >"$T/mut/$1/bw_cdp.py"; ln -sfn "$R/lib/vendor" "$T/mut/$1/vendor"
  ok "mutant $1 differs from the helper" bash -c "! cmp -s '$R/lib/bw_cdp.py' '$T/mut/$1/bw_cdp.py'"
}
mutant noorigin 's/location\.origin !== expect/false/'
mutant notop 's/window\.top !== window/false/'
mutant noloader 's/if main_frame(self\.c) != (self\.frame, self\.loader, self\.origin):/if False:/'
nfake $AL "pre@type:2:$EV" FAKE_CTX_STICKY=1; in3
STUB_INFILE=$T/in chk "mutant noorigin + contexts never die: runs (refused only by the later identity check)" 5 python3 -I -B "$T/mut/noorigin/bw_cdp.py" fill
ok "mutant noorigin: the value DID land in the evil origin" atevil; nstop
nfake $AL "" FAKE_CHILD=$AL FAKE_WORLD_IN_CHILD=1; in3
STUB_INFILE=$T/in chk "mutant notop + world in iframe: runs" 0 python3 -I -B "$T/mut/notop/bw_cdp.py" fill
ok "mutant notop: the value DID land in the iframe" grep -q '^setvalue .* frame=C1' "$ntrace"; nstop
nfake $AL "type:1:$EV,type:1:$AL" FAKE_CTX_STICKY=1; in3
STUB_INFILE=$T/in chk "mutant noloader + ABA + contexts never die: success claimed" 0 python3 -I -B "$T/mut/noloader/bw_cdp.py" fill; has "filled 3 fields"; nstop
nfake $AL "Page.getFrameTree:1:$EV,Page.createIsolatedWorld:1:$AL" FAKE_CTX_STICKY=1; incap
STUB_INFILE=$T/in chk "mutant noloader + capture ABA + contexts never die: value released" 0 python3 -I -B "$T/mut/noloader/bw_cdp.py" capture; has dmy-captured-token; nstop
nfake $AL "pre@read:1:$EV" FAKE_CTX_STICKY=1; incap
STUB_INFILE=$T/in chk "mutant noorigin + capture at evil + contexts never die: read happened (dropped only by the later identity check)" 5 python3 -I -B "$T/mut/noorigin/bw_cdp.py" capture
ok "mutant noorigin: the value was READ at the evil origin" grep -qE "^read .*origin=$EV" "$ntrace"; nstop
# page function, executed by node against a minimal DOM model (guards, selectors, native setter + events, click, capture)
cat >"$T/pagefn.js" <<'JS'
const fn = eval('(' + process.argv[2] + ')');
let fails = 0, passes = 0;
const t = (name, cond) => { if (cond) passes++; else { fails++; console.log('FAIL ' + name); } };
function world(o) {            // o: {origin, top, els:{sel:[el]}}
  const W = {}; W.top = o.top === false ? {} : W; globalThis.window = W;
  globalThis.location = { origin: o.origin || 'https://example.test:8443' };
  globalThis.document = { activeElement: null, querySelectorAll: (s) => (o.els || {})[s] || [] };
  globalThis.Event = class { constructor(type, init) { this.type = type; this.init = init; } };
}
class Inp { constructor(type, extra) { this.tagName = 'INPUT'; this.type = type; this._v = ''; this.events = []; this.clicked = 0; Object.assign(this, extra || {}); }
  focus() { document.activeElement = this; } dispatchEvent(ev) { this.events.push(ev.type); } click() { this.clicked++; } }
Object.defineProperty(Inp.prototype, 'value', { get() { return this._v; }, set(x) { this._v = x; }, configurable: true });
globalThis.HTMLInputElement = Inp;
class Ta extends Inp { constructor() { super('textarea'); this.tagName = 'TEXTAREA'; } }
Object.defineProperty(Ta.prototype, 'value', Object.getOwnPropertyDescriptor(Inp.prototype, 'value')); globalThis.HTMLTextAreaElement = Ta;
const call = (sel, expect, text, mode) => JSON.parse(fn(sel, expect, text, mode));
const A = 'https://example.test:8443';
let e = new Inp('password'); world({ els: { '#p': [e] } });
t('set ok', call('#p', A, 'dmy-pw', 'set').r === 'ok' && e.value === 'dmy-pw');
t('set fires input and change', e.events.join() === 'input,change');
e = new Inp('password'); world({ els: { '#p': [e] }, origin: 'https://evil.test:8443' });
t('origin mismatch refuses', call('#p', A, 'dmy-pw', 'set').r === 'origin' && e.value === '' && e.events.length === 0);
t('origin mismatch refuses check/click/capture too', ['check', 'click', 'capture', 'checksubmit'].every((m) => call('#p', A, '', m).r === 'origin'));
e = new Inp('password'); world({ els: { '#p': [e] }, top: false });
t('not top-level refuses', call('#p', A, 'dmy-pw', 'set').r === 'frame' && e.value === '');
t('no origin string "null" equals the pin', (() => { world({ els: { '#p': [new Inp('text')] }, origin: 'null' }); return call('#p', 'null2', 'x', 'set').r === 'origin'; })());
world({ els: {} }); t('missing', call('#x', A, 'v', 'set').r === 'missing');
world({ els: { '#x': [new Inp('text'), new Inp('text')] } }); t('ambiguous', call('#x', A, 'v', 'set').r === 'ambiguous');
for (const ty of ['checkbox', 'file', 'hidden', 'radio']) { e = new Inp(ty); world({ els: { '#x': [e] } }); t('badtype ' + ty, call('#x', A, 'v', 'set').r === 'badtype' && e.value === ''); }
e = new Inp('text', { disabled: true }); world({ els: { '#x': [e] } }); t('disabled refused', call('#x', A, 'v', 'set').r === 'badtype');
e = new Inp('text', { readOnly: true }); world({ els: { '#x': [e] } }); t('readonly refused', call('#x', A, 'v', 'set').r === 'badtype');
e = new Inp('text'); world({ els: { '#x': [e] } }); t('check sets nothing', call('#x', A, 'v', 'check').r === 'ok' && e.value === '' && e.events.length === 0);
const ta = new Ta(); world({ els: { '#x': [ta] } }); t('textarea ok', call('#x', A, 'line', 'set').r === 'ok' && ta.value === 'line');
const shadow = new Inp('password'); let hooked = 0; Object.defineProperty(shadow, 'value', { get() { return 'x'; }, set() { hooked++; }, configurable: true });
world({ els: { '#x': [shadow] } }); call('#x', A, 'dmy', 'set');
t('native prototype setter used, instance hook bypassed', hooked === 0 && Object.getOwnPropertyDescriptor(Inp.prototype, 'value').get.call(shadow) === 'dmy');
const btn = new Inp('submit', { tagName: 'BUTTON' }); world({ els: { '#go': [btn] } });
t('click submit button', call('#go', A, '', 'checksubmit').r === 'ok' && btn.clicked === 0 && call('#go', A, '', 'click').r === 'ok' && btn.clicked === 1);
e = new Inp('text'); world({ els: { '#go': [e] } }); t('click refuses a text input', call('#go', A, '', 'click').r === 'badtype' && e.clicked === 0);
world({ els: { '#go': [btn] }, origin: 'https://evil.test:8443' }); btn.clicked = 0; t('click refuses at another origin', call('#go', A, '', 'click').r === 'origin' && btn.clicked === 0);
e = new Inp('text'); e._v = '  tok-1  '; world({ els: { '#t': [e] } }); const cr = call('#t', A, '', 'capture'); t('capture trims', cr.r === 'ok' && cr.v === 'tok-1');
e = new Inp('text'); world({ els: { '#t': [e] } }); t('capture empty', call('#t', A, '', 'capture').r === 'empty');
e = new Inp('text'); e._v = 'x'.repeat(8193); world({ els: { '#t': [e] } }); t('capture too long', call('#t', A, '', 'capture').r === 'toolong');
const div = { tagName: 'DIV', textContent: ' from-text ' }; world({ els: { '#t': [div] } }); t('capture text content', call('#t', A, '', 'capture').v === 'from-text');
console.log((fails ? 'FAILED ' : 'PASSED ') + passes + ' passed, ' + fails + ' failed');
process.exit(fails ? 1 : 0);
JS
if command -v node >/dev/null 2>&1; then
  fn=$(python3 -I -B -c 'import runpy,sys; print(runpy.run_path(sys.argv[1], run_name="probe")["PAGE_FN"])' "$HELPER" 2>/dev/null)
  ok "page function source extracted from the helper" test -n "$fn"
  ok "page function: guards, selectors, native setter + events, click, capture (node, DOM model)" node "$T/pagefn.js" "$fn"
else echo "SKIP page function checks: node not installed"; fi
# CDP endpoint: typed values only go to http://localhost|loopback|private-IPv4:port, no redirects
cat >"$T/ep.py" <<'EP'
import runpy, sys
m = runpy.run_path(sys.argv[1], run_name="probe")
try:
    m["check_endpoint"](sys.argv[3])
    got = "accept"
except m["Refuse"]:
    got = "reject"
sys.exit(0 if got == sys.argv[2] else 1)
EP
for u in http://127.0.0.1:19222 http://localhost:9 http://10.1.2.3:1 http://172.16.0.1:80 http://172.31.255.255:80 http://192.168.1.1:80 http://127.5.5.5:1 http://127.0.0.1:19222/; do
  ok "endpoint accepted: $u" python3 -I -B "$T/ep.py" "$HELPER" accept "$u"; done
for u in http://8.8.8.8:19222 http://172.32.0.1:80 http://192.169.0.1:80 http://cdp.public-host.example:19222 http://localhost.evil.test:1 http://127.0.0.1.evil.test:1 http://0.0.0.0:1 'http://[::1]:1' https://127.0.0.1:1 http://u@127.0.0.1:1 http://u:p@127.0.0.1:1 http://127.0.0.1 http://127.0.0.1:0 http://127.0.0.1:99999 http://127.0.0.1:1/x 'http://127.0.0.1:1?x' 'http://127.0.0.1:1#x' 127.0.0.1:1 '' http://127.1:1 http://2130706433:1 ws://127.0.0.1:1 http://100.64.0.1:1 http://169.254.169.254:80; do
  ok "endpoint refused: ${u:-(empty)}" python3 -I -B "$T/ep.py" "$HELPER" reject "$u"; done
nfake $AL ""      # a real listener behind each local spelling that a host-only regex would let through
printf '%s\0%s\0' "$(NCDP=x nmeta '[{"sel":"#u"}]')" dmyuser >/dev/null
for u in "http://0.0.0.0:$nport" "http://u:p@127.0.0.1:$nport" "http://127.0.0.1:$nport/x" "https://127.0.0.1:$nport" "http://[::1]:$nport"; do
  rm -f "$nlog"; printf '%s\0%s\0' "$(NCDP=$u nmeta '[{"sel":"#u"}]')" dmyuser >"$T/in"
  STUB_INFILE=$T/in chk "helper end to end, endpoint $u: refused" 5 "${h[@]}" fill; has "CDP endpoint"; ok "endpoint $u: nothing typed" test ! -e "$nlog"; done
nstop
rp=$((20000 + RANDOM % 20000))      # a second fake that must never be asked for anything (redirect target)
FAKE_TRACE=$T/redir.trace python3 -I -B "$R/tests/stub/fake_cdp.py" "$rp" $AL "$T/redir.log" 2>/dev/null & rfp=$!
for i in $(seq 100); do port_open "$rp" && break; sleep 0.05; done
nfake $AL "" FAKE_REDIRECT=$rp
printf '%s\0%s\0' "$(nmeta '[{"sel":"#u"}]')" dmyuser >"$T/in"
STUB_INFILE=$T/in chk "endpoint redirecting /json elsewhere: not followed, helper fails closed" 70 "${h[@]}" fill; hasnot "filled"
ok "redirect target never contacted, nothing typed" bash -c "! grep -q 'http GET' '$T/redir.trace' 2>/dev/null && [ ! -e '$nlog' ] && [ ! -e '$T/redir.log' ]"
nstop; kill "$rfp" 2>/dev/null; wait "$rfp" 2>/dev/null || true
kill "$fp" 2>/dev/null
stub_down
