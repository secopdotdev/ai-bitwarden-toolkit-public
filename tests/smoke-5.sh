#!/usr/bin/env bash
# Smoke: bw-create, bw-set, bw-attach.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_ROOT; touch "$STUB_DIR/loggedin"; e=$STUB_DIR/edited.json; c=$STUB_DIR/created.json
STUB_IN=REPLACE-me:dmy-given-pw chk create 0 "$R/bin/bw-create" new-svc --url https://svc.example.test --username bob --password-stdin
has "created 99999999-9999-9999-9999-999999999999"; hasnot REPLACE-me:dmy-given-pw
ok "created in folder claude with the given fields" jq -e '.name=="new-svc" and .folderId=="f1" and .login.username=="bob" and .login.password=="REPLACE-me:dmy-given-pw" and .login.uris[0].uri=="https://svc.example.test"' "$c"
chk create-generated 0 "$R/bin/bw-create" gen-svc --generate=20; hasnot dmyGenerated
ok "generated password stored in the payload" jq -e '.login.password=="REPLACE-me:dmyGenerated-Pw-0123456789abcdef"' "$c"
ok "bw generate -ulns --length 20" grep -q 'generate -ulns --length 20' "$STUB_DIR/calls.log"
chk create-duplicate 5 "$R/bin/bw-create" dummy-api --generate
chk create-folder-outside 5 "$R/bin/bw-create" x --folder other --generate
chk create-folder-sibling 5 "$R/bin/bw-create" x-sib --folder claudeX --generate; has "refused by policy"      # claudeX is a sibling of claude, not a folder below it
# mutant: the prefix rule of bwc_folder_id weakened to "claude*": the sibling folder would then accept the entry (the check above FAILS on it)
mkdir -p "$T/mutsib"; cp -r "$R/bin" "$R/lib" "$T/mutsib/"; sed -i 's|case $1 in "$BWC_FOLDER"\|"$BWC_FOLDER"/\*) ;; \*) bwc_die 5 "refused by policy: folder outside|case $1 in "$BWC_FOLDER"\|"$BWC_FOLDER"*) ;; *) bwc_die 5 "refused by policy: folder outside|' "$T/mutsib/lib/bw-common.sh"
ok "mutant (claude* prefix) differs from the library" bash -c "! cmp -s '$R/lib/bw-common.sh' '$T/mutsib/lib/bw-common.sh'"
ok "mutant: bw-create --folder claudeX is accepted into folder f4 (so the sibling check above FAILS on it)" bash -c "'$T/mutsib/bin/bw-create' x-sib2 --folder claudeX --generate >/dev/null 2>&1 && jq -e '.folderId==\"f4\"' '$c' >/dev/null"
chk create-subfolder 0 "$R/bin/bw-create" x-sub --folder claude/sub --generate; ok "subfolder id" jq -e '.folderId=="f3"' "$c"
chk create-no-secret 2 "$R/bin/bw-create" x
STUB_IN= chk create-empty-stdin 5 "$R/bin/bw-create" empty-svc --password-stdin
STUB_IN=$'REPLACE-me:rotated-pw\n' chk set-keep-previous 0 "$R/bin/bw-set" dummy-api password --stdin --keep-previous; has "updated 11111111-1111-1111-1111-111111111111 field password"; hasnot REPLACE-me:rotated-pw
ok "new value set, old kept in a hidden field, others intact" jq -e '.login.password=="REPLACE-me:rotated-pw" and ([.fields[]|select(.name=="previous-password")|(.value,.type)]==["REPLACE-me:dummy-secret-1",1]) and .fields[0].name=="API_KEY"' "$e"
STUB_IN=tok chk set-custom 0 "$R/bin/bw-set" dummy-api API_KEY --stdin; ok "custom field replaced" jq -e '[.fields[]|select(.name=="API_KEY")|.value]==["tok"]' "$e"
chk set-field-prefix 0 "$R/bin/bw-set" dummy-api field:password --generate=16; ok "field: forces custom" jq -e '.login.password=="REPLACE-me:dummy-secret-1" and ([.fields[]|select(.name=="password")|.value]==["REPLACE-me:dmyGenerated-Pw-0123456789abcdef"])' "$e"
printf 'from-file-value' >"$T/v.txt"; chk set-from-file 0 "$R/bin/bw-set" dummy-api notes --from-file "$T/v.txt"; ok "from-file" jq -e '.notes=="from-file-value"' "$e"
cp "$e" "$T/e.before"
STUB_IN= chk set-empty 5 "$R/bin/bw-set" dummy-api password --stdin
STUB_IN=$'\n' chk set-only-newline 5 "$R/bin/bw-set" dummy-api password --stdin
ok "nothing changed after refusals" cmp -s "$e" "$T/e.before"
STUB_IN=x chk set-uri 2 "$R/bin/bw-set" dummy-api uri --stdin
STUB_IN=x chk set-outside 5 "$R/bin/bw-set" dummy-outside password --stdin
STUB_IN=x chk set-ambiguous 6 "$R/bin/bw-set" dummy-dup password --stdin
chk set-no-mode 2 "$R/bin/bw-set" dummy-api password
printf 'dummy-file-bytes\n' >"$T/f.txt"
chk attach 0 "$R/bin/bw-attach" dummy-api "$T/f.txt"; has "attached att-1 to 11111111-1111-1111-1111-111111111111"
ok "bw create attachment called" grep -q 'create attachment --file .*f.txt --itemid 11111111' "$STUB_DIR/calls.log"
chk attach-missing 2 "$R/bin/bw-attach" dummy-api "$T/nope.txt"
chk attach-outside 5 "$R/bin/bw-attach" dummy-outside "$T/f.txt"
chk unapproved 5 bash -c "cd $T/unappr && printf x | $R/bin/bw-set dummy-api password --stdin"

# ---- added checks ----
# Unapproved repo: exit 5 and no bw call at all (so nothing unlocks).
: >"$STUB_DIR/calls.log"
chk unapproved-create 5 bash -c "cd $T/unappr && $R/bin/bw-create zz-svc --generate"
STUB_IN=x chk unapproved-set 5 bash -c "cd $T/unappr && $R/bin/bw-set dummy-api password --stdin"
chk unapproved-attach 5 bash -c "cd $T/unappr && $R/bin/bw-attach dummy-api $T/f.txt"
ok "unapproved repo: no bw call made (nothing unlocks)" test ! -s "$STUB_DIR/calls.log"
# Repo identity comes from the nearest .git (a nested repo inside an unapproved directory is refused; one inside an approved
# directory is covered by that approval since parent-approval, see tests/smoke-13.sh).
mkdir -p "$T/unappr/sub" && git -C "$T/unappr/sub" init -q
STUB_IN=x chk nested-repo-set 5 bash -c "cd $T/unappr/sub && $R/bin/bw-set dummy-api password --stdin"
chk nested-repo-create 5 bash -c "cd $T/unappr/sub && $R/bin/bw-create nest-svc --generate"
ok "scripts take repo identity only from the lib (no git calls in bin/)" bash -c '! grep -Eq "git|toplevel" "$@"' _ "$R/bin/bw-create" "$R/bin/bw-set" "$R/bin/bw-attach"
# Lock: a writer holding the vault lock makes bw-set wait for it (the read-modify-write is serialized).
L=$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/bw.lock
( exec 8>"$L"; flock 8; : >"$T/held"; sleep 2 ) &
H=$!
until [[ -e $T/held ]]; do sleep 0.05; done
t0=$(date +%s%N)
STUB_IN=lockval chk lock-held-waits 0 "$R/bin/bw-set" dummy-api notes --stdin
t1=$(date +%s%N); wait "$H"
ok "bw-set waited for the vault lock held by another process" test $(( (t1 - t0) / 1000000 )) -ge 1500
ok "bw-set wrote after the lock was released" jq -e '.notes=="lockval"' "$e"
# Null and non-string vault fields must not crash the scripts (controller: exit 70 at worst).
jq '. + [
 {"id":"aaaaaaaa-0000-4000-8000-000000000001","name":"dummy-nulls","folderId":"f1","reprompt":0,"type":1,"login":{"username":null,"password":12345,"uris":[{"uri":null}]},"notes":null,"fields":[{"name":null,"value":null,"type":1},{"name":"K","value":7,"type":0}]},
 {"id":"bbbbbbbb-0000-4000-8000-000000000002","name":"dummy-badfields","folderId":"f1","reprompt":0,"type":1,"login":{"username":"x","password":"REPLACE-me:dummy-bf-pw","uris":[]},"notes":null,"fields":"oops"}
]' "$STUB_DIR/items.json" >"$T/items.new" && mv "$T/items.new" "$STUB_DIR/items.json"
STUB_IN=v chk nulls-set-password 0 "$R/bin/bw-set" dummy-nulls password --stdin; ok "non-string password replaced" jq -e '.login.password=="v"' "$e"
STUB_IN=v chk nulls-set-custom 0 "$R/bin/bw-set" dummy-nulls field:K --stdin
ok "null field names and numeric values survive a custom set" jq -e '([.fields[]|select(.name=="K")|.value]==["v"]) and any(.fields[]; .name==null)' "$e"
STUB_IN=v chk nulls-keep-previous 0 "$R/bin/bw-set" dummy-nulls password --stdin --keep-previous
ok "numeric old value kept as text" jq -e '[.fields[]|select(.name=="previous-password")|.value]==["12345"]' "$e"
STUB_IN=v chk badfields-password 0 "$R/bin/bw-set" dummy-badfields password --stdin
STUB_IN=v chk badfields-custom-70 70 "$R/bin/bw-set" dummy-badfields field:K --stdin
has "update failed"; hasnot Traceback
# Consumer closes stdout early: must not hang.
ok "closed stdout does not hang bw-create" bash -c 'timeout 20 "$0" closed-svc --generate | head -c0; test "${PIPESTATUS[0]}" -ne 124' "$R/bin/bw-create"
echo "-- leading-zero lengths, empty names, conflicting modes"
for g in 08 09 010; do
  chk "create-generate-$g" 0 "$R/bin/bw-create" "lz-$g" "--generate=$g"; hasnot "value too great"
done
ok "bw generate asked for 8, 9 and 10 (not 08/09/010)" bash -c "grep -c 'generate -ulns --length \(8\|9\|10\)$' '$STUB_DIR/calls.log' | grep -qx 3"
chk set-generate-09 0 "$R/bin/bw-set" dummy-api password --generate=09; hasnot "value too great"
ok "bw-set generate 09 -> length 9" grep -q 'generate -ulns --length 9$' "$STUB_DIR/calls.log"
chk create-generate-5-digits 2 "$R/bin/bw-create" lz-big --generate=00032; hasnot "value too great"
chk create-generate-7 2 "$R/bin/bw-create" lz-small --generate=007
printf d >"$T/repo/-dash"
chk attach-dash-name 0 "$R/bin/bw-attach" dummy-api -dash; hasnot "invalid option"; has "attached att-1"
ok "bw was handed ./-dash, not an option-looking word" grep -q 'create attachment --file ./-dash ' "$STUB_DIR/calls.log"
cp "$e" "$T/e.before"
STUB_IN=z chk set-empty-field-name 2 "$R/bin/bw-set" dummy-api '' --stdin
STUB_IN=z chk set-empty-field-prefix 2 "$R/bin/bw-set" dummy-api 'field:' --stdin
ok "nothing changed after the empty-name refusals" cmp -s "$e" "$T/e.before"
STUB_IN=z chk set-stdin-then-generate 2 "$R/bin/bw-set" dummy-api password --stdin --generate
STUB_IN=z chk set-generate-then-stdin 2 "$R/bin/bw-set" dummy-api password --generate --stdin
STUB_IN=z chk set-file-and-stdin 2 "$R/bin/bw-set" dummy-api password --from-file "$T/v.txt" --stdin
ok "nothing changed after the conflicting-mode refusals" cmp -s "$e" "$T/e.before"
STUB_IN=z chk set-same-mode-twice 0 "$R/bin/bw-set" dummy-api notes --stdin --stdin
# ---- the locked re-read repeats the policy check (bw-set, bw-attach) ----
# Refs are UUIDs: the first `get item` is then the lookup, and the stub's race hook changes the entry right after it, before the locked re-read.
A=11111111-1111-1111-1111-111111111111
cp "$STUB_DIR/items.json" "$T/items.clean"; : >"$STUB_DIR/calls.log"
race() { cp "$T/items.clean" "$STUB_DIR/items.json"; : >"$STUB_DIR/$1"; rm -f "$e"; }
for h in race-move race-reprompt; do
  race "$h"; STUB_IN=zz chk "set-$h" 5 "$R/bin/bw-set" "$A" password --stdin; has "refused by policy"
  ok "set-$h: nothing written" test ! -e "$e"
  race "$h"; chk "attach-$h" 5 "$R/bin/bw-attach" "$A" "$T/f.txt"; has "refused by policy"
done
race race-after-get; chk attach-race-trashed 6 "$R/bin/bw-attach" "$A" "$T/f.txt"
ok "no attachment was uploaded after any race" bash -c "! grep -q 'create attachment' '$STUB_DIR/calls.log'"
cp "$T/items.clean" "$STUB_DIR/items.json"
# an archived entry is not written: without Premium bw unarchives it and prints a notice before the JSON, so a stored value reads as a failure
jq --arg id "$A" 'map(if .id==$id then .archivedDate="2026-01-02T00:00:00.000Z" else . end)' "$T/items.clean" >"$STUB_DIR/items.json"; rm -f "$e"; : >"$STUB_DIR/calls.log"
STUB_IN=zz chk set-archived 5 "$R/bin/bw-set" "$A" password --stdin; has "the entry is archived"; hasnot zz
ok "set-archived: nothing written" bash -c "test ! -e '$e' && ! grep -q '^edit ' '$STUB_DIR/calls.log'"
: >"$STUB_DIR/calls.log"
chk create-duplicate-of-archived 5 "$R/bin/bw-create" dummy-api --generate; has "already exists"
ok "create-duplicate-of-archived: nothing created" bash -c "! grep -q '^create ' '$STUB_DIR/calls.log'"
: >"$STUB_DIR/calls.log"; : >"$STUB_DIR/list-empty"
chk create-empty-list 70 "$R/bin/bw-create" dummy-api --generate
ok "create-empty-list: nothing created" bash -c "! grep -q '^create ' '$STUB_DIR/calls.log'"
rm -f "$STUB_DIR/list-empty"
cp "$T/items.clean" "$STUB_DIR/items.json"
chk attach-by-id 0 "$R/bin/bw-attach" "$A" "$T/f.txt"; has "attached att-1 to $A"
# ---- bw-create enforces the naming rule of bwc_name_ok (a name it refuses cannot be addressed or renamed to) ----
: >"$STUB_DIR/calls.log"
chk create-name-slash 2 "$R/bin/bw-create" 'svc/prod' --generate
chk create-name-leading-space 2 "$R/bin/bw-create" ' svc-lead' --generate
chk create-name-trailing-space 2 "$R/bin/bw-create" 'svc-trail ' --generate
ok "refused names made no bw call" test ! -s "$STUB_DIR/calls.log"
chk create-name-convention 0 "$R/bin/bw-create" 'OPNsense firewall | prod | read-only' --generate
stub_down
