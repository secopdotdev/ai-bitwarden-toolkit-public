#!/usr/bin/env bash
# Smoke: bw-rename (rename ONE entry) and the attachment list of bw-find --format json. Sandbox only: stub bw, dummy values.
# The stub's `edit item` is opted in to keep state (flag file edit-apply), so a rename really changes the fixture and the postcheck has
# something to compare. Hand mutants (no collision check, no postcheck, wrong field) must be caught.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_ROOT; touch "$STUB_DIR/loggedin"; I=$STUB_DIR/items.json; L=$STUB_DIR/calls.log
: >"$STUB_DIR/edit-apply"
OUT=22222222-2222-2222-2222-222222222222     # dummy-outside, folder other
RP=55555555-5555-5555-5555-555555555555      # dummy-reprompt
X=aaaaaaaa-0000-4000-8000-0000000000
RA=${X}01 RB=${X}02 RC=${X}03 RD=${X}04 RE=${X}05 RF=${X}06 RG=${X}07 RH=${X}08 RI=${X}09 RJ=${X}10 RK=${X}11
M1=${X}12 M2=${X}13 M3=${X}14 M4=${X}15 RN=${X}16 RO=${X}17
TS=2026-01-02T00:00:00.000Z
HOST=$(printf 'a\033[31m\342\200\256\tb.txt\n')   # file name with ESC, a bidi override, TAB and newline
SECRET_URL=https://files.example.test/SECRETTOKEN-dl
jq --arg ra "$RA" --arg rb "$RB" --arg rc "$RC" --arg rd "$RD" --arg re "$RE" --arg rf "$RF" --arg rg "$RG" --arg rh "$RH" --arg ri "$RI" \
   --arg rj "$RJ" --arg rk "$RK" --arg m1 "$M1" --arg m2 "$M2" --arg m3 "$M3" --arg m4 "$M4" --arg rn "$RN" --arg ro "$RO" --arg ts "$TS" \
   --arg host "$HOST" --arg url "$SECRET_URL" '. + [
 {"id":$ra,"name":"rename-me","folderId":"f1","reprompt":0,"type":1,"favorite":true,"organizationId":null,"collectionIds":null,
  "login":{"username":"ruser","password":"REPLACE-me:dummy-ra-pw","totp":"dummyseed-ra","uris":[{"match":null,"uri":"https://ra.example.test/p?x=1"}]},
  "notes":"ra note line","fields":[{"name":"API_KEY","value":"dummy-ra-field","type":1},{"name":"aka-router","value":"x","type":0}],
  "passwordHistory":[{"lastUsedDate":"2025-01-01T00:00:00.000Z","password":"REPLACE-me:dummy-ra-old"}],
  "attachments":[{"id":"att-1","fileName":"a.txt","size":"1234","sizeName":"1.21 KB","url":$url},{"id":"att-2","fileName":$host,"size":42,"url":$url},{"id":"att-3","fileName":"c.bin"}],
  "creationDate":"2025-12-01T00:00:00.000Z","revisionDate":"2026-01-01T00:00:00.000Z","deletedDate":null},
 {"id":$rb,"name":"rename-taken","folderId":"f1","reprompt":0,"type":1,"login":{"username":"b","password":"REPLACE-me:dummy-rb-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$rc,"name":"rename-ghost","folderId":"f1","reprompt":0,"type":1,"login":{"username":"c","password":"REPLACE-me:dummy-rc-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts},
 {"id":$rd,"name":"vendor-other","folderId":"f2","reprompt":0,"type":1,"login":{"username":"d","password":"REPLACE-me:dummy-rd-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$re,"name":"rename-trashed","folderId":"f1","reprompt":0,"type":1,"login":{"username":"e","password":"REPLACE-me:dummy-re-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts},
 {"id":$rf,"name":"rename-sub","folderId":"f3","reprompt":0,"type":1,"login":{"username":"f","password":"REPLACE-me:dummy-rf-pw","uris":[]},"notes":null,"fields":[],"attachments":[],"deletedDate":null},
 {"id":$rg,"name":"rename-pc-drop","folderId":"f1","reprompt":0,"type":1,"login":{"username":"g","password":"REPLACE-me:dummy-rg-pw","uris":[]},"notes":"pcnote","fields":[],"deletedDate":null},
 {"id":$rh,"name":"rename-pc-noop","folderId":"f1","reprompt":0,"type":1,"login":{"username":"h","password":"REPLACE-me:dummy-rh-pw","uris":[]},"notes":"pcnote","fields":[],"deletedDate":null},
 {"id":$ri,"name":"rename-race","folderId":"f1","reprompt":0,"type":1,"login":{"username":"i","password":"REPLACE-me:dummy-ri-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$rj,"name":"rename-lock","folderId":"f1","reprompt":0,"type":1,"login":{"username":"j","password":"REPLACE-me:dummy-rj-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$rk,"name":"rename-len","folderId":"f1","reprompt":0,"type":1,"login":{"username":"k","password":"REPLACE-me:dummy-rk-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$m1,"name":"mut-coll","folderId":"f1","reprompt":0,"type":1,"login":{"username":"m","password":"REPLACE-me:dummy-m1-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$m2,"name":"mut-pc","folderId":"f1","reprompt":0,"type":1,"login":{"username":"m","password":"REPLACE-me:dummy-m2-pw","uris":[]},"notes":"pcnote","fields":[],"deletedDate":null},
 {"id":$m3,"name":"mut-field","folderId":"f1","reprompt":0,"type":1,"login":{"username":"m","password":"REPLACE-me:dummy-m3-pw","uris":[]},"notes":"keepnote","fields":[],"deletedDate":null},
 {"id":$m4,"name":"mut-both","folderId":"f1","reprompt":0,"type":1,"login":{"username":"m","password":"REPLACE-me:dummy-m4-pw","uris":[]},"notes":"keepnote","fields":[],"deletedDate":null},
 {"id":$rn,"name":"rename-noattach","folderId":"f1","reprompt":0,"type":1,"login":{"username":"n","password":"REPLACE-me:dummy-rn-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$ro,"name":"rename-oddatt","folderId":"f1","reprompt":0,"type":1,"login":{"username":"o","password":"REPLACE-me:dummy-ro-pw","uris":[]},"notes":null,"fields":[],
  "attachments":["junk",null,{"id":5,"fileName":null,"size":"12ab"},{"id":"att-x","fileName":"x","size":-3},{"id":"att-y","fileName":"y","size":true},{"id":"att-z","fileName":"z","size":"0"}],"deletedDate":null}
]' "$I" >"$T/i2" && mv "$T/i2" "$I"
# second batch of fixtures: races, lock probes, post-write failures, odd stored names (all in folder claude, no other entry mentions them)
RM=${X}18 RR=${X}19 L1=${X}20 L2=${X}21 L3=${X}22 TF=${X}23 TA=${X}24 TT=${X}25 NL=${X}26 HO=${X}27 CV=${X}28 OS=${X}29 GD=${X}30 CO=${X}31 CR=${X}32
jq --arg co "$CO" --arg cr "$CR" --arg rm "$RM" --arg rr "$RR" --arg l1 "$L1" --arg l2 "$L2" --arg l3 "$L3" --arg tf "$TF" --arg ta "$TA" --arg tt "$TT" --arg nl "$NL" --arg ho "$HO" \
   --arg cv "$CV" --arg os "$OS" --arg gd "$GD" --arg nlname $'rn-nl\n' --arg honame $'rn-hostile\033[31m\342\200\256\tname' \
   --arg osname 'rn-old/odd name ' '. + [
 {"id":$co,"name":"rn-colon: taken","folderId":"f2","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-co-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$cr,"name":"rn-colon-src","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-cr-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$rm,"name":"rn-race-move","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-rm-pw","uris":[]},"notes":"keep","fields":[],"deletedDate":null},
 {"id":$rr,"name":"rn-race-reprompt","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-rr-pw","uris":[]},"notes":"keep","fields":[],"deletedDate":null},
 {"id":$l1,"name":"rn-lock-reread","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-l1-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$l2,"name":"rn-lock-list","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-l2-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$l3,"name":"rn-lock-edit","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-l3-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$tf,"name":"rn-fail-before","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-tf-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$ta,"name":"rn-fail-after","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-ta-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$tt,"name":"rn-tamper","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-tt-pw","uris":[]},"notes":"keep","fields":[],"deletedDate":null},
 {"id":$nl,"name":$nlname,"folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-nl-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$ho,"name":$honame,"folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-ho-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$cv,"name":"rn-case-me","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-cv-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$os,"name":$osname,"folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-os-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$gd,"name":"rn-good-old","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-gd-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null}
]' "$I" >"$T/i3" && mv "$T/i3" "$I"
nm() { jq -r --arg id "$1" '.[]|select(.id==$id)|.name' "$I"; }                  # the current name of an entry
edits() { grep -c '^edit item' "$L" || true; }
NEW='OPNsense firewall | prod | read-only'
rest() { jq -c --arg id "$1" '.[]|select(.id==$id)|del(.name,.revisionDate)' "$I"; }   # everything but the name and revisionDate

# ---- help and usage errors: no bw call at all ----
chk help 0 "$R/bin/bw-rename" --help; has "usage: bw-rename ITEM NEW-NAME"
ok "bw-help --list names bw-rename" bash -c "'$R/bin/bw-help' --list | grep -q '^bw-rename - '"
: >"$L"
chk usage-none 2 "$R/bin/bw-rename"
chk usage-one-arg 2 "$R/bin/bw-rename" rename-me
chk usage-three-args 2 "$R/bin/bw-rename" rename-me x y
chk usage-option 2 "$R/bin/bw-rename" --force rename-me x
chk usage-name-dash 2 "$R/bin/bw-rename" rename-me -x
chk usage-empty-item 2 "$R/bin/bw-rename" '' x
chk usage-empty-name 2 "$R/bin/bw-rename" rename-me ''
chk usage-slash 2 "$R/bin/bw-rename" x 'a/b'
chk usage-slash-only 2 "$R/bin/bw-rename" rename-me /
chk usage-leading-space 2 "$R/bin/bw-rename" rename-me ' lead'
chk usage-trailing-space 2 "$R/bin/bw-rename" rename-me 'trail '
chk usage-tab 2 "$R/bin/bw-rename" rename-me $'a\tb'
chk usage-newline 2 "$R/bin/bw-rename" rename-me $'a\nb'
chk usage-trailing-newline 2 "$R/bin/bw-rename" rename-me $'ab\n'
chk usage-escape 2 "$R/bin/bw-rename" rename-me $'a\033[31mb'
chk usage-del 2 "$R/bin/bw-rename" rename-me $'a\177b'
chk usage-c1 2 "$R/bin/bw-rename" rename-me "$(printf 'a\302\205b')"
chk usage-bidi 2 "$R/bin/bw-rename" rename-me "$(printf 'a\342\200\256b')"
chk usage-bad-utf8 2 "$R/bin/bw-rename" rename-me "$(printf 'a\377b')"
chk usage-121 2 "$R/bin/bw-rename" rename-me "$(printf 'n%.0s' $(seq 121))"
chk usage-nbsp 2 "$R/bin/bw-rename" rename-me "$(printf 'a\302\240b')"
chk usage-cyrillic-lookalike 2 "$R/bin/bw-rename" rename-me "$(printf 'Rename-T\320\260ken')"          # U+0430 next to the live name Rename-Taken
chk usage-u2028 2 "$R/bin/bw-rename" rename-me "$(printf 'a\342\200\250b')"
chk usage-u2029 2 "$R/bin/bw-rename" rename-me "$(printf 'a\342\200\251b')"
chk usage-non-ascii-letter 2 "$R/bin/bw-rename" rename-me "$(printf 'caf\303\251')"
chk usage-uuid-shaped 2 "$R/bin/bw-rename" rename-me 12345678-aaaa-bbbb-cccc-123456789abc
chk usage-uuid-shaped-upper 2 "$R/bin/bw-rename" rename-me 12345678-AAAA-BBBB-CCCC-123456789ABC
chk usage-dash-dash 2 "$R/bin/bw-rename" -- rename-me x
chk usage-name-dash-dash 2 "$R/bin/bw-rename" rename-me -- x
LC_ALL=C chk usage-c1-c-locale 2 "$R/bin/bw-rename" rename-me "$(printf 'a\302\205b')"
LC_ALL=C chk usage-cyrillic-c-locale 2 "$R/bin/bw-rename" rename-me "$(printf 'Rename-T\320\260ken')"
ok "usage errors made no bw call at all" test ! -s "$L"
ok "usage errors changed nothing: the entry keeps its name" test "$(nm "$RA")" = rename-me

# ---- happy path: name with | and spaces; the rest of the entry stays byte-equal ----
rest "$RA" >"$T/ra.rest"; cp "$I" "$T/i.before"
chk rename-name 0 "$R/bin/bw-rename" rename-me "$NEW"; has "renamed $RA rename-me -> $NEW"; hasnot REPLACE-me:dummy-ra-pw; hasnot REPLACE-me:dummy-secret-1
ok "the entry has the new name" test "$(nm "$RA")" = "$NEW"
ok "everything but name and revisionDate is identical (fields, notes, URIs, attachments, folder, password history)" test "$(rest "$RA")" = "$(cat "$T/ra.rest")"
ok "revisionDate moved (a real write happened)" bash -c "[[ \$(jq -r --arg id $RA '.[]|select(.id==\$id)|.revisionDate' '$I') != 2026-01-01T00:00:00.000Z ]]"
ok "exactly one edit call, for that entry" bash -c "[[ \$(grep -c '^edit item' '$L') == 1 ]] && grep -qx 'edit item $RA' '$L'"
ok "no other entry changed" bash -c "jq -e --slurpfile b '$T/i.before' --arg id $RA 'map(select(.id!=\$id)) == (\$b[0]|map(select(.id!=\$id)))' '$I'"
ok "the written payload carries the new name and the old password" bash -c "jq -e --arg n '$NEW' '.name==\$n and .login.password==\"REPLACE-me:dummy-ra-pw\"' '$STUB_DIR/edited.json'"
ok "bw-find finds it by the new name" bash -c "'$R/bin/bw-find' --format ids firewall | grep -qx $RA"
chk find-old-name-gone 6 "$R/bin/bw-rename" rename-me again
chk exact-new-name-resolves 0 "$R/bin/bw-rename" "$NEW" "$NEW"; has "unchanged $RA"
ok "unchanged: no second edit call" test "$(edits)" = 1
# ---- rename back by UUID: undo ----
chk rename-back-id 0 "$R/bin/bw-rename" "$RA" rename-me; has "renamed $RA $NEW -> rename-me"
ok "name restored" test "$(nm "$RA")" = rename-me
ok "after the round trip the rest of the entry is still identical" test "$(rest "$RA")" = "$(cat "$T/ra.rest")"
# ---- same name = unchanged, nothing written ----
n0=$(edits)
chk same-name 0 "$R/bin/bw-rename" rename-me rename-me; has "unchanged $RA"
ok "same name: no edit call" test "$(edits)" = "$n0"
# ---- collisions (live entry anywhere in the vault) ----
cp "$I" "$T/i.coll"
chk collision-same-folder 5 "$R/bin/bw-rename" rename-me rename-taken; has "already exists"; hasnot rename-taken
chk collision-other-folder 5 "$R/bin/bw-rename" rename-me vendor-other
chk collision-dummy-api 5 "$R/bin/bw-rename" rename-me dummy-api
chk collision-by-id 5 "$R/bin/bw-rename" "$RA" rename-taken
ok "collisions changed nothing" cmp -s "$I" "$T/i.coll"
ok "collisions made no edit call" test "$(edits)" = "$n0"
: >"$STUB_DIR/list-empty"
chk collision-empty-list 70 "$R/bin/bw-rename" "$RA" rename-taken
rm -f "$STUB_DIR/list-empty"
ok "collision-empty-list: nothing changed, no edit call" bash -c "cmp -s '$I' '$T/i.coll' && [[ $(edits) == $n0 ]]"
# an ambient export of the helper variables does not reach a child
STUB_LEAK_VARS="dups old" stub_leakshims "$T/leak.log" "$T/leakbin"
chk ambient-helper-names 5 env dups=AMBIENT old=AMBIENT PATH="$T/leakbin:$PATH" "$R/bin/bw-rename" "$RA" rename-taken
ok "ambient-helper-names: no child saw dups or old" test ! -s "$T/leak.log"
# the collision check reads the whole live list and compares names in jq: a `list items --search` that cannot find a name with a colon must not hide a duplicate
: >"$STUB_DIR/search-blind-colon"
chk collision-search-blind 5 "$R/bin/bw-rename" "$CR" 'rn-colon: taken'; has "already exists"
rm -f "$STUB_DIR/search-blind-colon"
ok "nothing renamed" test "$(nm "$CR")" = rn-colon-src
chk trashed-same-name-does-not-block 0 "$R/bin/bw-rename" rename-me rename-ghost; has "renamed $RA rename-me -> rename-ghost"
ok "the trashed entry kept its name and date" bash -c "[[ \$(jq -r --arg id $RC '.[]|select(.id==\$id)|.name+\"|\"+.deletedDate' '$I') == 'rename-ghost|$TS' ]]"
chk trashed-name-collides-no-more 0 "$R/bin/bw-rename" "$RA" rename-me
ok "no note when the old name could be restored with bw-rename" bash -c "! grep -q 'cannot be restored' '$T/out'"
# a name that merely contains a UUID, or is a case variant of a live name, is a different name and fine
chk uuid-plus-text-ok 0 "$R/bin/bw-rename" "$CV" 12345678-aaaa-bbbb-cccc-123456789abc-x; ok "UUID plus text accepted" test "$(nm "$CV")" = 12345678-aaaa-bbbb-cccc-123456789abc-x
chk case-variant-of-live-name 0 "$R/bin/bw-rename" "$CV" Rename-Taken; has "renamed $CV"
ok "a case variant of a live name is another name (exact compare): renamed, both entries live" bash -c "[[ \$(jq -r --arg id $CV '.[]|select(.id==\$id)|.name' '$I') == Rename-Taken && \$(jq -r --arg id $RB '.[]|select(.id==\$id)|.name' '$I') == rename-taken ]]"
# a stored name that ends in a newline is not the same name as the one without it
chk newline-old-name 0 "$R/bin/bw-rename" "$NL" rn-nl; hasnot unchanged; has "renamed $NL"
ok "the stored name lost its newline (a real write happened, not a false 'unchanged')" bash -c "[[ \$(jq -r --arg id $NL '.[]|select(.id==\$id)|.name==\"rn-nl\"' '$I') == true ]]"
has "note: the old name cannot be restored with bw-rename"
# F10: a hostile OLD name never reaches the terminal raw
chk hostile-old-name 0 "$R/bin/bw-rename" "$HO" rn-hostile-new; has "renamed $HO rn-hostile"
ok "no ESC, TAB or U+202E in the output" bash -c "! LC_ALL=C grep -q -e \$'\\033' -e \$'\\t' -e \$'\\342\\200\\256' '$T/out'"
ok "the hostile old name is shown with blanks in place of the control and bidi characters" bash -c "grep -q 'rn-hostile .*name -> rn-hostile-new' '$T/out'"
# the old name cannot be typed back (slash, trailing space): a note says so; a good old name gets none
chk old-name-not-restorable 0 "$R/bin/bw-rename" "$OS" rn-ok-new; has "note: the old name cannot be restored with bw-rename"
chk rename-back-refused-for-bad-old-name 2 "$R/bin/bw-rename" "$OS" 'rn-old/odd name '
chk old-name-restorable-no-note 0 "$R/bin/bw-rename" "$GD" rn-good-new; hasnot "cannot be restored"
# ---- a hyphen, a bar and a space are fine; 120 characters are fine ----
chk vendor-name 0 "$R/bin/bw-rename" rename-sub 'Acme-Cloud portal | Acme Corp (prod) | service-account ci-bot'
ok "sub-folder entry renamed" test "$(nm "$RF")" = 'Acme-Cloud portal | Acme Corp (prod) | service-account ci-bot'
LONG=$(printf 'n%.0s' $(seq 120))
chk len-120 0 "$R/bin/bw-rename" rename-len "$LONG"; ok "120 characters accepted" test "$(nm "$RK")" = "$LONG"
# ---- refusals: policy and lookup; nothing changes ----
cp "$I" "$T/i.refuse"; n1=$(edits)
chk outside-name 5 "$R/bin/bw-rename" dummy-outside new-outside
chk outside-id 5 "$R/bin/bw-rename" "$OUT" new-outside
chk reprompt 5 "$R/bin/bw-rename" dummy-reprompt new-reprompt
chk reprompt-id 5 "$R/bin/bw-rename" "$RP" new-reprompt
chk unknown-name 6 "$R/bin/bw-rename" no-such-entry x
chk unknown-id 6 "$R/bin/bw-rename" 12345678-1234-1234-1234-123456789012 x
chk trashed-id 6 "$R/bin/bw-rename" "$RE" rename-fresh
chk trashed-name 6 "$R/bin/bw-rename" rename-trashed rename-fresh
chk ambiguous 6 "$R/bin/bw-rename" dummy-dup x
ok "refusals changed nothing" cmp -s "$I" "$T/i.refuse"
ok "refusals made no edit call" test "$(edits)" = "$n1"
# ---- races: the entry is trashed by someone else between the check and the write ----
printf 1 >"$STUB_DIR/race-after-get"
chk race-trashed 6 "$R/bin/bw-rename" "$RI" rename-race-new
ok "no edit call after the race and the entry stays in the trash" bash -c "[[ \$(grep -c '^edit item' '$L') == $n1 ]] && [[ \$(jq -r --arg id $RI '.[]|select(.id==\$id)|.name+\"|\"+(.deletedDate // \"null\")' '$I') == 'rename-race|2026-01-03T00:00:00.000Z' ]]"
# the entry moves out of claude, or gets master-password re-prompt, between the check and the write (addressed by UUID, so the first
# `get item` is the policy check and the second the re-read under the lock): refused (5), nothing written
n2=$(edits)
printf 1 >"$STUB_DIR/race-move"
chk race-moved-out 5 "$R/bin/bw-rename" "$RM" rn-race-move-new; has "the entry changed"; has "nothing changed"
ok "the move hook fired (a vacuous race would prove nothing)" test ! -e "$STUB_DIR/race-move"
ok "moved entry: no edit call, name unchanged, it stays in folder other" bash -c "[[ \$(grep -c '^edit item' '$L') == $n2 && \$(jq -r --arg id $RM '.[]|select(.id==\$id)|.name+\"|\"+.folderId' '$I') == 'rn-race-move|f2' ]]"
printf 1 >"$STUB_DIR/race-reprompt"
chk race-reprompt-on 5 "$R/bin/bw-rename" "$RR" rn-race-reprompt-new; has "the entry changed"; has "nothing changed"
ok "the re-prompt hook fired" test ! -e "$STUB_DIR/race-reprompt"
ok "re-prompt entry: no edit call, name unchanged" bash -c "[[ \$(grep -c '^edit item' '$L') == $n2 && \$(jq -r --arg id $RR '.[]|select(.id==\$id)|.name+\"|\"+(.reprompt|tostring)' '$I') == 'rn-race-reprompt|1' ]]"
# lock proof: a competitor process starts WAITING for the vault lock while bw-rename is inside a bw call (its re-read, its whole-vault list,
# its edit). It may take the lock only after bw-rename is done: COMPETITOR must be the last line of calls.log. A bw-rename that does not hold
# the lock across re-read, collision check, write and postcheck lets it in earlier (bw_get_item's own per-call lock cannot tell the difference).
lockprobe() { # FLAG ID NEWNAME
  rm -f "$STUB_DIR/competitor.done"; : >"$STUB_DIR/$1"; : >"$L"; rm -f "$STUB_DIR/get.n"
  chk "lock-held-until-done-$1" 0 "$R/bin/bw-rename" "$2" "$3"
  local i; for i in $(seq 100); do [[ -e $STUB_DIR/competitor.done ]] && break; sleep 0.1; done
  ok "$1: the competitor got the lock (and the hook fired)" test -e "$STUB_DIR/competitor.done"
  ok "$1: bw-rename wrote the new name (edit and postcheck read ran)" bash -c "grep -qx 'edit item $2' '$L' && [[ \$(tail -2 '$L' | head -1) == 'get item $2' ]]"
  ok "$1: the competitor came in only AFTER the last bw call of bw-rename (lock held across re-read, collision check, write, postcheck)" bash -c "[[ \$(grep -c '^COMPETITOR\$' '$L') == 1 && \$(tail -1 '$L') == COMPETITOR ]]"
}
lockprobe compete-get2 "$L1" rn-lock-reread-new
lockprobe compete-list "$L2" rn-lock-list-new
lockprobe compete-write "$L3" rn-lock-edit-new
# ---- postcheck: a write that changed something else, or nothing, is exit 70 ----
: >"$STUB_DIR/edit-drop-notes"
chk postcheck-field-dropped 70 "$R/bin/bw-rename" rename-pc-drop pc-new-name; hasnot pc-new-name; hasnot rename-pc-drop; has "postcheck failed"; has "entry $RG"; has "the name is now the NEW name"
rm -f "$STUB_DIR/edit-drop-notes"
: >"$STUB_DIR/edit-noop"
chk postcheck-noop 70 "$R/bin/bw-rename" rename-pc-noop pc-noop-new; hasnot pc-noop-new; has "entry $RH"; has "the name is unchanged"
ok "the no-op stub left the entry as it was" test "$(nm "$RH")" = rename-pc-noop
rm -f "$STUB_DIR/edit-noop"
# ---- a failure past the edit call says what the name is now (ids and states, never the names), and the exit code stays 70 ----
: >"$STUB_DIR/edit-fail"
chk fail-edit-not-stored 70 "$R/bin/bw-rename" "$TF" rn-fail-new; has "rename failed"; has "entry $TF"; has "the name is unchanged"; hasnot rn-fail-new; hasnot rn-fail-before
ok "the failed edit stored nothing" test "$(nm "$TF")" = rn-fail-before
rm -f "$STUB_DIR/edit-fail"
: >"$STUB_DIR/edit-fail-after"
chk fail-edit-stored-then-failed 70 "$R/bin/bw-rename" "$TA" rn-fail-after-new; has "rename failed"; has "entry $TA"; has "the name is now the NEW name"; hasnot rn-fail-after-new
ok "the edit that failed after storing did rename the entry (the message told the truth)" test "$(nm "$TA")" = rn-fail-after-new
rm -f "$STUB_DIR/edit-fail-after"
: >"$STUB_DIR/tamper-read"
chk fail-postcheck-tamper 70 "$R/bin/bw-rename" "$TT" rn-tamper-new; has "postcheck failed"; has "entry $TT"; has "the name is now the NEW name"; hasnot rn-tamper-new
ok "the tampered write did rename the entry" test "$(nm "$TT")" = rn-tamper-new
rm -f "$STUB_DIR/tamper-read" "$STUB_DIR/tamper-on"
# ---- unapproved repo: exit 5 and no bw call ----
: >"$L"
chk unapproved 5 bash -c "cd $T/unappr && $R/bin/bw-rename $RN x-unappr"
ok "unapproved repo: no bw call made" test ! -s "$L"
# ---- the vault lock is honoured, and held across check and write ----
LK=$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/bw.lock
( exec 8>"$LK"; flock 8; : >"$T/held"; sleep 2 ) &
H=$!
until [[ -e $T/held ]]; do sleep 0.05; done
t0=$(date +%s%N)
chk lock-held-waits 0 "$R/bin/bw-rename" "$RJ" rename-lock-new
t1=$(date +%s%N); wait "$H"
ok "bw-rename waited for the vault lock held by another process" test $(( (t1 - t0) / 1000000 )) -ge 1500
ok "and then renamed" test "$(nm "$RJ")" = rename-lock-new
# ---- bw-find: attachments list ----
chk find-attachments 0 "$R/bin/bw-find" --format json rename-me
ok "attachments: id, name, size per attachment (size a number or null); hostile file name cleaned" jq -e '.[0].attachments == [{"id":"att-1","name":"a.txt","size":1234},{"id":"att-2","name":"a [31m b.txt","size":42},{"id":"att-3","name":"c.bin","size":null}]' "$T/out"
ok "has_attachments is unchanged (true)" jq -e '.[0].has_attachments == true' "$T/out"
ok "no control or format character anywhere in an attachment name" jq -e 'all(.[0].attachments[]; (.name|test("[\\p{C}]")|not) and (.id|test("[\\p{C}]")|not))' "$T/out"
ok "no URL and no key in the output" bash -c "! grep -Eqi 'SECRETTOKEN|files\.example|\"url\"|\"key\"|sizeName' '$T/out'"
chk find-no-attachments 0 "$R/bin/bw-find" --format json rename-noattach
ok "no attachments: empty list, has_attachments false" jq -e '.[0].attachments == [] and .[0].has_attachments == false' "$T/out"
chk find-odd-attachments 0 "$R/bin/bw-find" --format json rename-oddatt
ok "odd attachment records: non-objects skipped, bad sizes null, a digit string is a number" jq -e '.[0].attachments == [{"id":"","name":"","size":null},{"id":"att-x","name":"x","size":null},{"id":"att-y","name":"y","size":null},{"id":"att-z","name":"z","size":0}]' "$T/out"
chk find-lines 0 "$R/bin/bw-find" --format lines rename-me
ok "lines output unchanged: one line, 7 TAB fields, no attachment data" bash -c "[[ \$(wc -l <'$T/out') == 1 && \$(awk -F'\t' '{print NF}' '$T/out') == 7 ]] && ! grep -q 'att-' '$T/out'"
chk find-ids 0 "$R/bin/bw-find" --format ids rename-me; ok "ids output unchanged" test "$(cat "$T/out")" = "$RA"
ok "every record of a whole-vault listing has the attachments key as a list" bash -c "'$R/bin/bw-find' --format json | jq -e 'all(.[]; .attachments|type==\"array\")'"
# ---- entries an edit would damage: `bw edit item` keeps only 5 password-history items and can unarchive an archived entry ----
AR=${X}33 H6=${X}34 H5=${X}35
jq --arg ar "$AR" --arg h6 "$H6" --arg h5 "$H5" --arg ts "$TS" '
  def e($id; $n; $hist): {id:$id,name:$n,folderId:"f1",reprompt:0,type:1,login:{username:"u",password:"REPLACE-me:dummy-dmg-pw",uris:[]},notes:null,fields:[],
    passwordHistory:[range($hist)|{lastUsedDate:$ts,password:"REPLACE-me:dummy-old-\(.)"}],deletedDate:null};
  . + [e($ar; "rn-archived"; 0) + {archivedDate:$ts}, e($h6; "rn-hist6"; 6), e($h5; "rn-hist5"; 5)]' "$I" >"$T/i2" && mv "$T/i2" "$I"
cp "$I" "$T/i.dmg"; n0=$(edits)
chk refuse-archived 5 "$R/bin/bw-rename" "$AR" rn-archived-new; has "refused by policy"; has "entry is archived"
chk refuse-history-6 5 "$R/bin/bw-rename" "$H6" rn-hist6-new; has "refused by policy"; has "password history"; hasnot REPLACE-me:dummy-old
ok "refused entries are unchanged" cmp -s "$I" "$T/i.dmg"
ok "refused entries made no edit call" test "$(edits)" = "$n0"
chk history-5-is-renamed 0 "$R/bin/bw-rename" "$H5" rn-hist5-new; ok "history of 5 renamed" test "$(nm "$H5")" = rn-hist5-new
# the CLI matches old hidden fields to new ones by name, first match only: a second one with another value adds a history item on every edit
DF=${X}36 SM=${X}37
jq --arg df "$DF" --arg sm "$SM" '
  def e($id; $n; $v): {id:$id,name:$n,folderId:"f1",reprompt:0,type:1,login:{username:"u",password:"REPLACE-me:dummy-dmg-pw",uris:[]},notes:null,
    fields:[{name:"K",value:"dummy-h1",type:1},{name:"K",value:$v,type:1}],passwordHistory:[],deletedDate:null};
  . + [e($df; "rn-hidden-differ"; "dummy-h2"), e($sm; "rn-hidden-same"; "dummy-h1")]' "$I" >"$T/i2" && mv "$T/i2" "$I"
cp "$I" "$T/i.dmg"; n0=$(edits)
chk refuse-hidden-differ 5 "$R/bin/bw-rename" "$DF" rn-hidden-differ-new; has "refused by policy"; has "hidden fields with the same name"; hasnot dummy-h
ok "two differing hidden fields: entry unchanged and no edit call" bash -c "cmp -s '$I' '$T/i.dmg' && [[ $(edits) == $n0 ]]"
chk hidden-same-value-is-renamed 0 "$R/bin/bw-rename" "$SM" rn-hidden-same-new
n0=$(edits)
chk refuse-name-of-archived 5 "$R/bin/bw-rename" "$SM" rn-archived; has "already exists"
ok "name of an archived entry: no edit call" test "$(edits)" = "$n0"
# ---- bw rewrites the entry's shape on every edit (edit-reshape): no uris -> [], null password/totp left out, absent keys added as null, a new attachment url ----
NU=${X}38 NP=${X}39 WA=${X}40 LV=${X}41
jq --arg nu "$NU" --arg np "$NP" --arg wa "$WA" --arg lv "$LV" '
  def e($id; $n; $login): {id:$id,name:$n,folderId:"f1",reprompt:0,type:1,login:$login,notes:null,fields:[],deletedDate:null};
  def att($i): {id:$i,fileName:"a.txt",size:"1",url:"https://files.example.test/first"};
  . + [e($nu; "rn-shape-nouri"; {username:"u",password:"REPLACE-me:dummy-shape-pw"}),
       e($np; "rn-shape-nopw"; {username:"u",password:null,totp:null,uris:[{match:null,uri:"https://np.example.test"}]}),
       e($wa; "rn-shape-att"; {username:"u",password:"REPLACE-me:dummy-shape-pw",uris:[]}) + {attachments:[att("att-1")]},
       e($lv; "rn-shape-lost"; {username:"u",password:"REPLACE-me:dummy-shape-pw",totp:"dummyseed-lv",uris:[{match:null,uri:"https://lv.example.test"}]})
         + {notes:"dummy-shape-note",fields:[{name:"A",value:"dummy-shape-a",type:0},{name:"B",value:"dummy-shape-b",type:1}],attachments:[att("att-1"),att("att-2")]}]' "$I" >"$T/i2" && mv "$T/i2" "$I"
: >"$STUB_DIR/edit-reshape"
chk reshape-no-url 0 "$R/bin/bw-rename" "$NU" rn-shape-nouri-new; has "renamed $NU"
ok "the reshape hook ran (uris added)" bash -c "jq -e --arg id $NU '.[]|select(.id==\$id)|.login.uris == []' '$I'"
ok "the reshape hook ran (creationDate reissued by the server)" bash -c "jq -e --arg id $NU '.[]|select(.id==\$id)|.creationDate == \"2026-01-05T00:00:00.000Z\"' '$I'"
chk reshape-no-password 0 "$R/bin/bw-rename" "$NP" rn-shape-nopw-new; has "renamed $NP"
ok "the reshape hook ran (null password and totp left out)" bash -c "jq -e --arg id $NP '.[]|select(.id==\$id)|.login|(has(\"password\")|not) and (has(\"totp\")|not)' '$I'"
chk reshape-attachment 0 "$R/bin/bw-rename" "$WA" rn-shape-att-new; has "renamed $WA"
ok "the reshape hook ran (new attachment url)" bash -c "jq -e --arg id $WA '.[]|select(.id==\$id)|.attachments[0].url != \"https://files.example.test/first\"' '$I'"
# a lost or changed non-empty value is still 70 under the same reshaping, and the message names the field path, never a value
: >"$STUB_DIR/edit-drop-notes"
chk reshape-lost-notes 70 "$R/bin/bw-rename" "$LV" rn-shape-lost-1; has "postcheck failed"; has "(differs: notes)"; hasnot dummy-shape
rm -f "$STUB_DIR/edit-drop-notes"
: >"$STUB_DIR/edit-change-field"
chk reshape-changed-field 70 "$R/bin/bw-rename" "$LV" rn-shape-lost-2; has "(differs: fields[1].value)"; hasnot dummy-shape; hasnot changed-by-bw
rm -f "$STUB_DIR/edit-change-field"
: >"$STUB_DIR/edit-drop-values"
chk reshape-lost-values 70 "$R/bin/bw-rename" "$LV" rn-shape-lost-3; has "(differs: attachments, login.password, login.uris)"; hasnot dummy-shape; hasnot example.test
rm -f "$STUB_DIR/edit-drop-values" "$STUB_DIR/edit-reshape"
# ---- hand mutants: each broken variant must misbehave in a way the checks above would flag ----
mkdir -p "$T/mut"; cp -r "$R/bin" "$R/lib" "$T/mut/"
MB=$T/mut/bin/bw-rename
cp "$R/bin/bw-rename" "$T/mut/orig"
# mutant 1: the collision check dropped. The real script refuses (5) above; the mutant renames onto an existing name (0).
sed -i 's/^(( BWC_N == 0 )) || bwc_die 5 .*$/:/' "$MB"
ok "mutant 1 (no collision check) differs from bin/bw-rename" bash -c "! cmp -s '$R/bin/bw-rename' '$MB'"
chk mutant-no-collision 0 "$MB" "$M1" rename-taken
ok "mutant 1 created a duplicate name (the collision test would have failed it)" bash -c "[[ \$(jq -r '[.[]|select(.name==\"rename-taken\" and .deletedDate==null)]|length' '$I') == 2 ]]"
cp "$T/mut/orig" "$MB"
# mutant 2: the postcheck dropped. The real script exits 70 when a field disappears; the mutant says 0.
sed -i 's/^  || failed "postcheck failed: the entry is not .*$/  || true/' "$MB"
ok "mutant 2 (no postcheck) differs from bin/bw-rename" bash -c "! cmp -s '$R/bin/bw-rename' '$MB'"
: >"$STUB_DIR/edit-drop-notes"
chk mutant-no-postcheck 0 "$MB" "$M2" pc-mut-new
ok "mutant 2 lost the notes of the entry and still said ok (the postcheck test would have failed it)" bash -c "[[ \$(jq -r --arg id $M2 '.[]|select(.id==\$id)|.notes' '$I') == null ]]"
rm -f "$STUB_DIR/edit-drop-notes"
cp "$T/mut/orig" "$MB"
# mutant 3: the new name written to a different field. The postcheck still catches it (70) and the name did not change.
sed -i 's/\.name = \$ENV\.N/.notes = $ENV.N/' "$MB"
ok "mutant 3 (wrong field) differs from bin/bw-rename" bash -c "! cmp -s '$R/bin/bw-rename' '$MB'"
chk mutant-wrong-field 70 "$MB" "$M3" wrong-field-new
ok "mutant 3 did not rename the entry" test "$(nm "$M3")" = mut-field
# mutant 3 + 2: wrong field and no postcheck is exit 0 with the name unchanged; only the happy-path name assertion catches that
sed -i 's/^  || failed "postcheck failed: the entry is not .*$/  || true/' "$MB"
chk mutant-wrong-field-no-postcheck 0 "$MB" "$M4" wrong-field-new
ok "mutant 3+2 said ok but the name is unchanged (the 'entry has the new name' assertion would have failed it)" bash -c "[[ \$(jq -r --arg id $M4 '.[]|select(.id==\$id)|.name' '$I') == mut-both ]]"
ok "the real script, on the same input, renames properly" bash -c "'$R/bin/bw-rename' '$M4' real-new >/dev/null 2>&1 && [[ \$(jq -r --arg id $M4 '.[]|select(.id==\$id)|.name' '$I') == real-new ]]"
stub_down
