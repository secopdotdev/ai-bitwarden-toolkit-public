#!/usr/bin/env bash
# Lib smoke: resolver, refs, approval gate, env tampering, and the shared writer. Dummy values only.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_TK; drv=$R/tests/drv.sh; py=(python3 -B -P "$R/lib/bw_common.py")
touch "$STUB_DIR/loggedin"; U=aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa
printf '%s' ZHVtbXktc2Vzc2lvbi1rZXktZHVtbXktc2Vzc2lvbi1rZXktZHVtbXk= | keyctl padd user "bitward:session:$BITWARD_INSTANCE" @u >/dev/null
# a session key is only valid with an expiry marker in the future: write the marker the planted key would have had
mkdir -p "$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE"; printf '%s' $(( $(date +%s) + 7200 )) >"$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/expires"
chk ttl 0 "$drv" 'bwc_ttl_secs 8h; echo $BWC_TTL_SECS'; has 28800
chk ttl-bad 2 "$drv" 'bwc_ttl_secs 10s'
chk ref 0 "$drv" 'bwc_parse_ref bw://svc/username; echo "$BWC_RI|$BWC_RF"'; has 'svc|username'
chk ref-bws-bad 2 "$drv" 'bwc_parse_ref bws://not-a-uuid'
( cd "$T/unappr" && chk gate-unapproved 5 "$drv" 'bwc_gate' )
chk by-name 0 "$drv" 'bwc_get_item dummy-api; echo $BWC_ITEM_ID'; has 11111111-1111-1111-1111-111111111111
chk outside-folder 5 "$drv" 'bwc_get_item dummy-outside'
chk ambiguous 6 "$drv" 'bwc_get_item dummy-dup'; has '2 matches'
chk reprompt 5 "$drv" 'bwc_get_item dummy-reprompt'
chk substring-no-match 6 "$drv" 'bwc_get_item dummy-ap'
chk value 0 "$drv" 'bwc_value dummy-api; [[ $BWC_VAL == REPLACE-me:dummy-secret-1 ]] && echo MATCH'; has MATCH
chk value-custom 0 "$drv" 'bwc_value dummy-api API_KEY; [[ $BWC_VAL == dummy-field-val ]] && echo MATCH'; has MATCH
chk totp-exact 0 "$drv" 'bwc_value dummy-api totp; printf %s "$BWC_VAL"'; ok "totp has no newline" test "$(cat "$T/out")" = 123456
chk notes-exact 0 "$drv" 'bwc_value dummy-cert notes; printf %s "$BWC_VAL"'; ok "notes keep trailing newline" bash -c "printf -- '-----BEGIN DUMMY-----\nabc\n-----END DUMMY-----\n' | cmp -s - '$T/out'"
chk bws 0 "$drv" "bwc_value bws://$U; [[ \$BWC_VAL == dummy-bws-value-1 ]] && echo MATCH"; has MATCH
mkdir -p "$T/empty/.config/bitward"; cp "$XDG_CONFIG_HOME/bitward/approved-repos" "$T/empty/.config/bitward/"
chk bws-not-enrolled 4 env HOME="$T/empty" "$drv" "bwc_value bws://$U"
chk folder-env-ignored 5 env BITWARD_FOLDER=other "$drv" 'bwc_value bw://dummy-outside'
chk xdg-config-ignored 0 env XDG_CONFIG_HOME="$T/empty/.config" "$drv" 'bwc_value bw://dummy-api; echo MATCH'; has MATCH
chk ambient-ignored 0 env BW_SESSION=bogus "$drv" 'echo "[${BW_SESSION:-}]"'; has 'ignoring ambient BW_SESSION'; hasnot bogus
chk tamper-env 0 env SHELLOPTS=xtrace BASH_ENV=/dev/null "BASH_FUNC_keyctl%%=() { echo hijacked; }" "$drv" 'bwc_value dummy-api'; hasnot hijacked; hasnot REPLACE-me:dummy-secret-1
# writer
printf 'A=1\n# c\nAPI_KEY=old\nB=2' >.env; for i in $(seq 1 50); do echo "K$i=v$i"; done >.env.big; cp .env.big .env.big.orig
STUB_IN='dmy value #1 $HOME' chk replace 0 "${py[@]}" env-set --root "$T/repo" --file .env --key API_KEY; has "API_KEY replaced in"
ok "only that line changed, mode 600" bash -c "[[ \$(sed -n 3p .env) == \"API_KEY='dmy value #1 \\\$HOME'\" && \$(sed -n 1p .env) == A=1 && \$(tail -n1 .env) == B=2 && \$(stat -c %a .env) == 600 ]]"
STUB_IN=zzzz chk add 0 "${py[@]}" env-set --root "$T/repo" --file .env --key NEWK; has "NEWK added in"
STUB_IN=new chk fifty-lines 0 "${py[@]}" env-set --root "$T/repo" --file .env.big --key K25; ok "exactly one line changed" test "$(diff .env.big .env.big.orig | grep -c '^[<>]')" = 2
cp .env before.keep
for bad in $'a\nb' 'a${HOME}' "a'b" 'a\b' '' $'a\rb'; do STUB_IN=$bad chk unsafe-value 5 "${py[@]}" env-set --root "$T/repo" --file .env --key X; done
STUB_IN=v chk bad-key 2 "${py[@]}" env-set --root "$T/repo" --file .env --key 'A B'
STUB_IN=v chk missing-no-create 5 "${py[@]}" env-set --root "$T/repo" --file .env.nope --key X
STUB_IN=v chk create-ignored 0 "${py[@]}" env-set --root "$T/repo" --file .env.new --key X --create; ok "created 600" test "$(stat -c %a .env.new)" = 600
STUB_IN=v chk create-not-ignored 5 "${py[@]}" env-set --root "$T/repo" --file other.txt --key X --create
ln -s .env .env.lnk; STUB_IN=v chk symlink 5 "${py[@]}" env-set --root "$T/repo" --file .env.lnk --key X
echo T=1 >.env.tr; git add -f .env.tr; STUB_IN=v chk tracked 5 "${py[@]}" env-set --root "$T/repo" --file .env.tr --key X
echo T=1 >plain.txt; STUB_IN=v chk not-ignored 5 "${py[@]}" env-set --root "$T/repo" --file plain.txt --key X
ln .env .env.hl; STUB_IN=v chk hard-linked 5 "${py[@]}" env-set --root "$T/repo" --file .env --key X; rm .env.hl
STUB_IN=v chk windows-drive 5 "${py[@]}" env-set --root "$T/repo" --file /mnt/c/Users/Public/bitward-never.env --key X --create; ok "nothing on /mnt/c" test ! -e /mnt/c/Users/Public/bitward-never.env
ok ".env unchanged after refusals" cmp -s .env before.keep
for i in 1 2 3 4 5 6; do ( printf 'v%s' "$i" | "${py[@]}" env-set --root "$T/repo" --file .env --key "C$i" >/dev/null 2>&1 ) & done; wait
ok "6 concurrent writers, none lost" test "$(grep -c '^C[1-6]=' .env)" = 6
echo 'raise SystemExit(99)' >json.py; STUB_IN=v chk planted-json-py 0 "${py[@]}" env-set --root "$T/repo" --file .env --key HJ; rm -f json.py
mkdir -p "$T/lone/ai-bitwarden-toolkit"; cp -r "$R/lib" "$T/lone/ai-bitwarden-toolkit/"   # a copy of the toolkit with no sibling checkout
STUB_IN=v chk bad-toolkit-path 5 python3 -I -B "$T/lone/ai-bitwarden-toolkit/lib/bw_common.py" env-set --root "$T/repo" --file .env --key X; has "ai-dotenv-cli-toolkit"
ok "no env file in git status" bash -c "! git status --short | grep -E ' \.env' | grep -qv '^A  .env.tr'"
ok "no stray temp outside .git" test -z "$(find . -name '.bitward-tmp-*' -not -path './.git/*')"
mkdir out; STUB_IN=$'cert\n' chk file-write 0 "${py[@]}" file-write --root "$T/repo" --out out/c.pem; ok "file 600" test "$(stat -c %a out/c.pem)" = 600
STUB_IN=x chk no-overwrite 5 "${py[@]}" file-write --root "$T/repo" --out out/c.pem
STUB_IN=c2 chk force 0 "${py[@]}" file-write --root "$T/repo" --out out/c.pem --force
# a target outside the approved root is refused even where it would be writable
STUB_IN=x chk outside-repo 5 "${py[@]}" file-write --root "$T/repo" --out "$T/outside.pem"; has "outside the approved repository"; ok "nothing written outside the repo" test ! -e "$T/outside.pem"
STUB_IN=x chk unignored-file 5 "${py[@]}" file-write --root "$T/repo" --out unignored.txt
STUB_IN=x chk root-required 2 "${py[@]}" file-write --out out/noroot.pem; ok "root-required: nothing written" test ! -e out/noroot.pem
STUB_IN=x chk root-required-env-set 2 "${py[@]}" env-set --file .env --key X
STUB_IN=x chk narrower-root-refuses-repo-target 5 "${py[@]}" env-set --root "$T/repo/out" --file .env --key X
STUB_IN=x chk root-must-exist 5 "${py[@]}" file-write --root "$T/no-such-root" --out out/noroot.pem
# The caller's XDG_CONFIG_HOME / global git config must not make a file "git-ignored". Control: git itself is fooled by it.
mkdir -p "$T/xdgcfg/git" "$T/gcfg"; printf '*\n' >"$T/xdgcfg/ignore-all"
printf '[core]\n\texcludesFile = %s/xdgcfg/ignore-all\n' "$T" >"$T/xdgcfg/git/config"; cp "$T/xdgcfg/git/config" "$T/gcfg/config"
ok "control: git honours XDG_CONFIG_HOME excludesFile (the bypass is real)" env XDG_CONFIG_HOME="$T/xdgcfg" git -C "$T/repo" check-ignore -q src.txt
rm -f src.txt; STUB_IN=x chk xdg-config-home 5 env XDG_CONFIG_HOME="$T/xdgcfg" "${py[@]}" file-write --root "$T/repo" --out src.txt; has "not git-ignored"; ok "xdg: nothing written" test ! -e src.txt
rm -f src.txt; STUB_IN=x chk xdg-config-home-env-set 5 env XDG_CONFIG_HOME="$T/xdgcfg" "${py[@]}" env-set --root "$T/repo" --file src.txt --key X --create; ok "xdg env-set: nothing written" test ! -e src.txt
rm -f src.txt; STUB_IN=x chk git-config-global 5 env GIT_CONFIG_GLOBAL="$T/gcfg/config" "${py[@]}" file-write --root "$T/repo" --out src.txt; ok "GIT_CONFIG_GLOBAL: nothing written" test ! -e src.txt
rm -f src.txt; STUB_IN=x chk git-config-count 5 env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.excludesFile GIT_CONFIG_VALUE_0="$T/xdgcfg/ignore-all" "${py[@]}" file-write --root "$T/repo" --out src.txt; ok "GIT_CONFIG_COUNT: nothing written" test ! -e src.txt
cp "$T/xdgcfg/git/config" "$HOME/.gitconfig"
rm -f src.txt; STUB_IN=x chk home-gitconfig 5 "${py[@]}" file-write --root "$T/repo" --out src.txt; ok "~/.gitconfig: nothing written" test ! -e src.txt
rm -f "$HOME/.gitconfig"; mkdir -p "$HOME/.config/git"; printf '*\n' >"$HOME/.config/git/ignore"
rm -f src.txt; STUB_IN=x chk default-global-ignore 5 "${py[@]}" file-write --root "$T/repo" --out src.txt; ok "~/.config/git/ignore: nothing written" test ! -e src.txt
rm -rf "$HOME/.config/git"
git config core.excludesFile "$T/xdgcfg/ignore-all"
rm -f src.txt; STUB_IN=x chk repo-local-excludesfile 5 "${py[@]}" file-write --root "$T/repo" --out src.txt; ok "repo-local core.excludesFile: nothing written" test ! -e src.txt
git config --unset core.excludesFile
STUB_IN=x chk control-ignored-still-works 0 env XDG_CONFIG_HOME="$T/xdgcfg" "${py[@]}" file-write --root "$T/repo" --out out/d8.pem; ok "control: a really ignored path is written" test -s out/d8.pem
STUB_IN=x chk repo-gitignore-still-honoured 0 env XDG_CONFIG_HOME="$T/xdgcfg" "${py[@]}" env-set --root "$T/repo" --file .env.d8 --key X --create
rm -rf out/d8.pem .env.d8 "$T/xdgcfg" "$T/gcfg"
# Windows-mounted drive (the root is set to the drive so that containment cannot be what refuses)
if [[ -d /mnt/c/Users/Public ]]; then
  STUB_IN=v chk windows-drive-own-root 5 "${py[@]}" file-write --root /mnt/c/Users/Public --out /mnt/c/Users/Public/bitward-never.txt; has "Windows-mounted"; ok "nothing on /mnt/c (own root)" test ! -e /mnt/c/Users/Public/bitward-never.txt
fi
# ---- Concurrency. Scratch copy of lib/ with a dummy bin/bw-lock. Shim delays bw calls.
C=$T/copy; SH=$T/shim; mkdir -p "$C/bin" "$C/tests" "$SH"
cp -r "$R/lib" "$C/"; cp "$R/tests/drv.sh" "$C/tests/drv.sh"
printf '#!/usr/bin/env bash\nexit 0\n' >"$C/bin/bw-lock"; chmod +x "$C/bin/bw-lock"
cat >"$SH/bw" <<'SHIM'
#!/usr/bin/env bash
# Test shim around the stub bw. The toolkit hands bw an allow-listed environment only, so the shim's settings come from
# files next to it: unlock_delay delays unlock, edit_delay delays a persisted `edit item`: after the delay the edited item replaces
# the one in $STUB_DIR/items.json (stateful); `stub` names the real stub.
S=$(dirname "$(readlink -f "$0")"); SHIM_STUB=$(cat "$S/stub")
SHIM_UNLOCK_DELAY=$(cat "$S/unlock_delay" 2>/dev/null || echo 0); SHIM_EDIT_DELAY=$(cat "$S/edit_delay" 2>/dev/null || echo 0)
d=$(cat "$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/stub-dir")
case $1 in
  unlock) sleep "${SHIM_UNLOCK_DELAY:-0}"; exec "$SHIM_STUB" "$@" ;;
  edit) [[ ${2:-} == item ]] || exec "$SHIM_STUB" "$@"
    p=$(mktemp "$d/.edit.XXXXXX"); cat >"$p"
    sleep "${SHIM_EDIT_DELAY:-0}"
    base64 -d <"$p" >"$d/new-item.json" || { rm -f "$p"; exit 1; }
    jq -c --slurpfile n "$d/new-item.json" 'map(if .id == $n[0].id then $n[0] else . end)' "$d/items.json" >"$d/items.tmp" \
      && mv -f "$d/items.tmp" "$d/items.json"
    "$SHIM_STUB" "$@" <"$p"; rc=$?; rm -f "$p"; exit "$rc" ;;
  *) exec "$SHIM_STUB" "$@" ;;
esac
SHIM
chmod +x "$SH/bw"; printf '%s' "$R/tests/stub/bw" >"$SH/stub"
# A second agent must not lock the vault after the first agent's unlock (unlock delayed to force the overlap)
keyctl search @u user "bitward:session:$BITWARD_INSTANCE" 2>/dev/null | xargs -r keyctl invalidate
printf 3 >"$SH/unlock_delay"
( export PATH=$SH:$PATH
  "$C/tests/drv.sh" 'bwc_need_bw; echo A-ready' >"$T/a.out" 2>&1 &
  sleep 1; "$C/tests/drv.sh" 'bwc_need_bw; echo B-ready' >"$T/b.out" 2>&1 & wait )
ok "both agents ready" bash -c "grep -qx A-ready '$T/a.out' && grep -qx B-ready '$T/b.out'"
ok "unlock ran" grep -q '^unlock' "$T/stub/calls.log"
ok "no lock after an unlock" awk '/^unlock/{u=1} u && /^lock$/{bad=1} END{exit bad}' "$T/stub/calls.log"
# adopt: a second adopt replaces the key in place (padd on the same description) and must leave one live key
chk adopt-replace 0 "$C/tests/drv.sh" 'bwc_sess_adopt ZHVtbXkta2V5LWFkb3B0LWNoZWNrLTAwMDAwMDA=; bwc_sess_load; [[ $BWC_SESS == ZHVtbXkta2V5LWFkb3B0LWNoZWNrLTAwMDAwMDA= ]] && echo MATCH'; has MATCH
ok "adopt leaves exactly one key" test "$(keyctl search @u user "bitward:session:$BITWARD_INSTANCE" 2>/dev/null | wc -l)" = 1
# A write must not revert a concurrent write. B snapshots the item, pauses outside any bw call, then writes;
# A writes its password in that gap. Both edits must survive.
cp "$R/tests/stub/items.json" "$STUB_DIR/items.json"
rm -f "$SH/unlock_delay"
( export PATH=$SH:$PATH
  "$C/tests/drv.sh" 'bwc_get_item dummy-api; sleep 3; BWC_NEW=NEWUSER; bwc_item_set_field username 0; echo rc=$?' >"$T/b2.out" 2>&1 &
  sleep 1; "$C/tests/drv.sh" 'bwc_get_item dummy-api; BWC_NEW=NEWPW; bwc_item_set_field password 0; echo rc=$?' >"$T/a2.out" 2>&1 & wait )
ok "both writers report rc=0" bash -c "grep -qx rc=0 '$T/a2.out' && grep -qx rc=0 '$T/b2.out'"
ok "no lost update" test "$(jq -r '.[]|select(.id=="11111111-1111-1111-1111-111111111111")|.login.password+" "+.login.username' "$STUB_DIR/items.json")" = "NEWPW NEWUSER"
# An ambient exported BWC_VAL must not reach any child's environment (probe: a python3 shim records its own environ).
mkdir -p "$T/shim3"; realpy=$(command -v python3); SHIMOUT=$T/pyenv
printf '#!/bin/sh\ntr "\\0" "\\n" </proc/$$/environ | grep "^BWC_VAL=" >>"$SHIMOUT"\nexec "%s" "$@"\n' "$realpy" >"$T/shim3/python3"; chmod +x "$T/shim3/python3"
: >"$T/pyenv"; env BWC_VAL=preset PATH="$T/shim3:$PATH" SHIMOUT="$T/pyenv" "$R/bin/bw-env-set" PROBEK dummy-api password --file .env.probe --create >/dev/null 2>&1
ok "exported BWC_VAL reaches no child env (shim saw nothing)" test ! -s "$T/pyenv"
ok "the probe really ran python children (control)" bash -c "grep -q '^PROBEK=' .env.probe"
# ======== directory trust, null fields, exported variables ========
echo "-- runtime/config dir trust"
FW=$T/fw; INST=$BITWARD_INSTANCE; mkdir -p "$FW"
mkdir "$FW/rt777"; chmod 777 "$FW/rt777"
chk world-writable-runtime 2 env XDG_RUNTIME_DIR="$FW/rt777" HOME="$FW/hm1" "$drv" 'echo INIT-OK'; has XDG_RUNTIME_DIR; hasnot INIT-OK
ok "world-writable runtime dir: nothing created" bash -c "[[ -z \$(ls -A '$FW/rt777') && ! -e '$FW/hm1/.config' ]]"
chk bin-refuses-world-writable 2 env XDG_RUNTIME_DIR="$FW/rt777" HOME="$FW/hm1" "$R/bin/bw-status"
mkdir "$FW/rt770"; chmod 770 "$FW/rt770"
chk group-writable-runtime 2 env XDG_RUNTIME_DIR="$FW/rt770" HOME="$FW/hm1" "$drv" 'echo INIT-OK'
mkdir "$FW/rt700"; chmod 700 "$FW/rt700"; ln -s "$FW/rt700" "$FW/rtlink"
chk symlinked-runtime 2 env XDG_RUNTIME_DIR="$FW/rtlink" HOME="$FW/hm1" "$drv" 'echo INIT-OK'
for sfx in / // /. /./; do      # `-L link/` follows the link: a trailing slash must not let the symlink pass
  chk "symlinked-runtime$sfx" 2 env XDG_RUNTIME_DIR="$FW/rtlink$sfx" HOME="$FW/hm1" "$drv" 'echo INIT-OK'; hasnot INIT-OK
done
chk real-runtime-trailing-slash 0 env XDG_RUNTIME_DIR="$FW/rt700/" HOME="$FW/hm1" "$drv" 'echo INIT-OK'; has INIT-OK
chk foreign-owned-runtime 2 env XDG_RUNTIME_DIR=/usr HOME="$FW/hm1" "$drv" 'echo INIT-OK'
mkdir -p "$FW/rtA" "$FW/hmA/.config"; chmod 700 "$FW/rtA"; mkdir -m 755 "$FW/rtA/bitward-$INST" "$FW/hmA/.config/bitward"; chmod 755 "$FW/rtA/bitward-$INST" "$FW/hmA/.config/bitward"
chk tightens-existing 0 env XDG_RUNTIME_DIR="$FW/rtA" HOME="$FW/hmA" "$drv" 'echo INIT-OK'; has INIT-OK
ok "pre-existing 0755 run dir and config dir are 0700 afterwards" test "$(stat -c %a "$FW/rtA/bitward-$INST" "$FW/hmA/.config/bitward" | paste -sd' ')" = "700 700"
mkdir -p "$FW/rtB" "$FW/victim"; chmod 700 "$FW/rtB"; chmod 755 "$FW/victim"; ln -s "$FW/victim" "$FW/rtB/bitward-$INST"
chk symlinked-run-dir 2 env XDG_RUNTIME_DIR="$FW/rtB" HOME="$FW/hmB" "$drv" 'echo INIT-OK'; hasnot INIT-OK
ok "symlink target untouched" bash -c "[[ \$(stat -c %a '$FW/victim') == 755 && -z \$(ls -A '$FW/victim') ]]"
mkdir -p "$FW/rtC" "$FW/hmC/.config" "$FW/victim2"; chmod 700 "$FW/rtC"; chmod 755 "$FW/victim2"; ln -s "$FW/victim2" "$FW/hmC/.config/bitward"
chk symlinked-config-dir 2 env XDG_RUNTIME_DIR="$FW/rtC" HOME="$FW/hmC" "$drv" 'echo INIT-OK'; hasnot INIT-OK
mkdir "$FW/rt500"; chmod 500 "$FW/rt500"
chk mkdir-failure 70 env XDG_RUNTIME_DIR="$FW/rt500" HOME="$FW/hmD" "$drv" 'echo INIT-OK'; hasnot 'mkdir:'
chmod 700 "$FW/rt500"
echo "-- null-safe origins and folder filters"
chk origins-null-safe 0 "$drv" "BWC_ITEM='{\"login\":{\"uris\":[{\"uri\":null},{\"uri\":5},null,{\"uri\":\"https://example.test:8443/x\"},{\"uri\":\"ftp://nope\"}]}}'; bwc_item_origins; echo \"O=\$BWC_ORIGINS\""; has 'O=["https://example.test:8443"]'
chk origins-login-null 0 "$drv" "BWC_ITEM='{\"login\":null}'; bwc_item_origins; echo \"O=\$BWC_ORIGINS\""; has 'O=[]'
chk origins-uris-null 0 "$drv" "BWC_ITEM='{\"login\":{\"uris\":null}}'; bwc_item_origins; echo \"O=\$BWC_ORIGINS\""; has 'O=[]'
SHN=$T/shimnull; mkdir -p "$SHN"
printf '#!/usr/bin/env bash\nif [[ $1 == list && $2 == folders ]]; then printf %%s %s; exit 0; fi\nexec "%s" "$@"\n' "'[{\"id\":\"f0\",\"name\":null},{\"id\":\"f1\",\"name\":\"claude\"},{\"id\":\"f2\",\"name\":\"other\"}]'" "$R/tests/stub/bw" >"$SHN/bw"; chmod +x "$SHN/bw"
chk folder-ids-null-name 0 env PATH="$SHN:$PATH" "$drv" 'bwc_need_bw; bwc_folder_ids claude; echo "F=$BWC_FIDS"'; has 'F=["f1"]'
chk get-item-null-folder 0 env PATH="$SHN:$PATH" "$drv" 'bwc_get_item dummy-api; echo "ID=$BWC_ITEM_ID"'; has ID=11111111
echo "-- ambient exported lowercase names must reach no child"
stub_leakshims "$T/envleak" "$T/envshim"; LK=$(stub_leakenv)
"$R/bin/bw-lock" >/dev/null 2>&1
chk unlock-path 0 env $LK PATH="$T/envshim:$PATH" "$R/bin/bw-unlock" --ttl 2m
ok "unlock path: no toolkit value reached any child through an exported lowercase name" bash -c '! grep -qv "=AMBIENT\$" "$0"' "$T/envleak"
: >"$T/envleak"
chk create 0 env $LK PATH="$T/envshim:$PATH" "$R/bin/bw-create" svc --generate
ok "bw-create: no toolkit value reached any child through an exported lowercase name" bash -c '! grep -qv "=AMBIENT\$" "$0"' "$T/envleak"
: >"$T/envleak"
chk bw-run-stdin 0 env $LK "$R/bin/bw-run" --no-mask --stdin bw://dummy-api/password -- sh -c 'cat >/dev/null; env | grep -c "^sval=" || true'; ok "bw-run: stdin secret not exported as sval" test "$(cat "$T/out")" = 0
chk bw-set 0 env $LK PATH="$T/envshim:$PATH" "$R/bin/bw-set" dummy-api password --generate
ok "bw-set: no toolkit value reached any child through an exported lowercase name" bash -c '! grep -qv "=AMBIENT\$" "$0"' "$T/envleak"
echo "-- dpapi_protect/dpapi_unprotect must not export their locals (b, c) to powershell.exe/base64"
: >"$T/envleak"
chk dpapi-roundtrip 0 env $LK PATH="$T/envshim:$PATH" "$drv" 'printf %s dummy-master | dpapi_protect | dpapi_unprotect'; has dummy-master
ok "dpapi: no toolkit value reached any child through an exported lowercase name (via bw-common)" bash -c '! grep -qv "=AMBIENT\$" "$0"' "$T/envleak"
: >"$T/envleak"
chk dpapi-standalone 0 env $LK PATH="$T/envshim:$PATH" bash -p -c 'source "$1/lib/dpapi.sh"; printf %s dummy-master | dpapi_protect | dpapi_unprotect' _ "$R"; has dummy-master
ok "dpapi.sh sourced alone: no toolkit value reached any child through an exported lowercase name" bash -c '! grep -qv "=AMBIENT\$" "$0"' "$T/envleak"
stub_down
