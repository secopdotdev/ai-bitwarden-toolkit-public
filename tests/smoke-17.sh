#!/usr/bin/env bash
# Smoke: bw-delete (entry -> trash, or one attachment) and bw-restore. Sandbox only: stub bw, dummy values.
# The stub's `bw delete` refuses --permanent / -p, and calls.log (argv only) must never show either.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_ROOT; touch "$STUB_DIR/loggedin"; I=$STUB_DIR/items.json; L=$STUB_DIR/calls.log
A=11111111-1111-1111-1111-111111111111       # dummy-api, folder claude
OUT=22222222-2222-2222-2222-222222222222     # dummy-outside, folder other
RP=55555555-5555-5555-5555-555555555555      # dummy-reprompt
X=aaaaaaaa-0000-4000-8000-0000000000
TM=${X}01 DT=${X}02 DL=${X}03 TO=${X}04 TR=${X}05 AT=${X}06 RS=${X}07 NM=${X}08 SB=${X}09 RD=${X}10 TRC=${X}11 WP=${X}12 DO=${X}13 DOL=${X}14
TS=2026-01-02T00:00:00.000Z
jq --arg tm "$TM" --arg dt "$DT" --arg dl "$DL" --arg to "$TO" --arg tr "$TR" --arg at "$AT" --arg rs "$RS" --arg nm "$NM" --arg sb "$SB" --arg rd "$RD" --arg trc "$TRC" --arg wp "$WP" --arg do "$DO" --arg dol "$DOL" --arg ts "$TS" '. + [
 {"id":$tm,"name":"trash-me","folderId":"f1","reprompt":0,"type":1,"login":{"username":"t","password":"REPLACE-me:dummy-tm-pw","uris":[]},"notes":null,"fields":[],"attachments":[{"id":"att-1","fileName":"a.txt"},{"id":"att-2","fileName":"b.txt"}],"deletedDate":null},
 {"id":$dt,"name":"dup-trash","folderId":"f1","reprompt":0,"type":1,"login":{"username":"d1","password":"REPLACE-me:dummy-dt-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts},
 {"id":$dl,"name":"dup-trash","folderId":"f1","reprompt":0,"type":1,"login":{"username":"d2","password":"REPLACE-me:dummy-dl-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$to,"name":"trash-out","folderId":"f2","reprompt":0,"type":1,"login":{"username":"o","password":"REPLACE-me:dummy-to-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts},
 {"id":$tr,"name":"trash-rp","folderId":"f1","reprompt":1,"type":1,"login":{"username":"r","password":"REPLACE-me:dummy-tr-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts},
 {"id":$at,"name":"already-trashed","folderId":"f1","reprompt":0,"type":1,"login":{"username":"a","password":"REPLACE-me:dummy-at-pw","uris":[]},"notes":null,"fields":[],"attachments":[{"id":"att-9","fileName":"c.txt"}],"deletedDate":$ts},
 {"id":$rs,"name":"race-set","folderId":"f1","reprompt":0,"type":1,"login":{"username":"s","password":"REPLACE-me:dummy-rs-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$nm,"name":"noop-me","folderId":"f1","reprompt":0,"type":1,"login":{"username":"n","password":"REPLACE-me:dummy-nm-pw","uris":[]},"notes":null,"fields":[],"attachments":[{"id":"att-n","fileName":"n.txt"}],"deletedDate":null},
 {"id":$sb,"name":"sub-entry","folderId":"f3","reprompt":0,"type":1,"login":{"username":"s","password":"REPLACE-me:dummy-sb-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$rd,"name":"race-del","folderId":"f1","reprompt":0,"type":1,"login":{"username":"s","password":"REPLACE-me:dummy-rd-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$trc,"name":"trash-clean","folderId":"f1","reprompt":0,"type":1,"login":{"username":"c","password":"REPLACE-me:dummy-trc-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$wp,"name":"wipe-me","folderId":"f1","reprompt":0,"type":1,"login":{"username":"w","password":"REPLACE-me:dummy-wp-pw","uris":[]},"notes":null,"fields":[],"attachments":[{"id":"att-w1","fileName":"w1.txt"},{"id":"att-w2","fileName":"w2.txt"}],"deletedDate":null},
 {"id":$do,"name":"dup-out","folderId":"f1","reprompt":0,"type":1,"login":{"username":"d","password":"REPLACE-me:dummy-do-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts},
 {"id":$dol,"name":"dup-out","folderId":"f2","reprompt":0,"type":1,"login":{"username":"d","password":"REPLACE-me:dummy-dol-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null}
]' "$I" >"$T/i2" && mv "$T/i2" "$I"
# second batch of fixtures: policy races and lock probes (live entries to delete, trashed entries to restore; all in folder claude)
DM=${X}15 DR=${X}16 DK1=${X}17 DK2=${X}18 RM2=${X}19 RR2=${X}20 RG2=${X}21 RK1=${X}22 RK2=${X}23
jq --arg dm "$DM" --arg dr "$DR" --arg dk1 "$DK1" --arg dk2 "$DK2" --arg rm2 "$RM2" --arg rr2 "$RR2" --arg rg2 "$RG2" --arg rk1 "$RK1" --arg rk2 "$RK2" --arg ts "$TS" '. + [
 {"id":$dm,"name":"x17-race-move","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-dm-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$dr,"name":"x17-race-reprompt","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-dr-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$dk1,"name":"x17-lock-reread","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-dk1-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$dk2,"name":"x17-lock-write","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-dk2-pw","uris":[]},"notes":null,"fields":[],"deletedDate":null},
 {"id":$rm2,"name":"x17-rrace-move","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-rm2-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts},
 {"id":$rr2,"name":"x17-rrace-reprompt","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-rr2-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts},
 {"id":$rg2,"name":"x17-rrace-undeleted","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-rg2-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts},
 {"id":$rk1,"name":"x17-rlock-reread","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-rk1-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts},
 {"id":$rk2,"name":"x17-rlock-write","folderId":"f1","reprompt":0,"type":1,"login":{"username":"q","password":"REPLACE-me:dummy-rk2-pw","uris":[]},"notes":null,"fields":[],"deletedDate":$ts}
]' "$I" >"$T/i3" && mv "$T/i3" "$I"
pw() { jq -r --arg id "$1" '.[]|select(.id==$id)|.login.password' "$I"; }       # a password fixture (dummy values only)
dd() { jq -r --arg id "$1" '.[]|select(.id==$id)|.deletedDate // "null"' "$I"; }
trashed() { [[ $(dd "$1") != null ]]; }
live() { [[ $(dd "$1") == null ]]; }
nopermanent() { ! grep -Eq '(^| )(--permanent|-p)( |$)' "$L"; }

# ---- delete an entry: by name ----
cp "$I" "$T/i.before"; pw "$A" >"$T/pw.A"
chk help-delete 0 "$R/bin/bw-delete" --help; has "usage: bw-delete"
chk help-restore 0 "$R/bin/bw-restore" --help; has "usage: bw-restore"
chk delete-name 0 "$R/bin/bw-delete" dummy-api; has "deleted $A (in the trash for 30 days; restore with bw-restore $A)"; hasnot REPLACE-me:dummy-secret-1
ok "entry is in the trash" trashed "$A"
ok "bw was called with: delete item ID" grep -qx "delete item $A" "$L"
ok "no --permanent and no -p anywhere in calls.log" nopermanent
ok "every delete call is exactly 'delete item ID' or 'delete attachment AID --itemid ID'" bash -c "! grep '^delete ' '$L' | grep -Evq '^delete (item [0-9a-f-]{36}|attachment [A-Za-z0-9-]+ --itemid [0-9a-f-]{36})\$'"
ok "no other entry changed" bash -c "jq -e --slurpfile b '$T/i.before' --arg id $A 'map(select(.id!=\$id)) == (\$b[0]|map(select(.id!=\$id)))' '$I'"
ok "bw-find no longer lists it" bash -c "! '$R/bin/bw-find' dummy-api --format ids | grep -qx $A"
STUB_IN=x chk set-after-delete-name 6 "$R/bin/bw-set" dummy-api password --stdin
STUB_IN=x chk set-after-delete-id 6 "$R/bin/bw-set" "$A" password --stdin
chk run-after-delete 125 "$R/bin/bw-run" -e "V=bw://$A/password" -- true; has "code 6"
chk delete-again-name 6 "$R/bin/bw-delete" dummy-api
chk delete-again-id 6 "$R/bin/bw-delete" "$A"
chk delete-already-trashed 6 "$R/bin/bw-delete" "$AT"
chk delete-missing-id 6 "$R/bin/bw-delete" 12345678-1234-1234-1234-123456789012
chk delete-missing-name 6 "$R/bin/bw-delete" no-such-entry
# ---- refusals change nothing ----
cp "$I" "$T/i.refuse"
chk delete-outside 5 "$R/bin/bw-delete" dummy-outside
chk delete-outside-id 5 "$R/bin/bw-delete" "$OUT"
chk delete-reprompt 5 "$R/bin/bw-delete" dummy-reprompt
chk delete-ambiguous 6 "$R/bin/bw-delete" dummy-dup
ok "nothing changed after the refusals" cmp -s "$I" "$T/i.refuse"
# ---- two entries share a name, one trashed ----
chk delete-same-name 0 "$R/bin/bw-delete" dup-trash; has "deleted $DL"
ok "the live one is now in the trash" trashed "$DL"
ok "the already trashed one kept its own date" test "$(dd "$DT")" = "$TS"
ok "bw delete named the live id only" bash -c "grep -c '^delete item' '$L' | grep -qx 2 && grep -qx 'delete item $DL' '$L' && ! grep -qx 'delete item $DT' '$L'"
# ---- sub folder, by UUID ----
chk delete-subfolder-id 0 "$R/bin/bw-delete" "$SB"; ok "sub-folder entry trashed" trashed "$SB"
# ---- attachments ----
cp "$I" "$T/i.att"
chk attach-unknown 6 "$R/bin/bw-delete" trash-me --attachment att-nope
ok "nothing deleted for an unknown attachment id" cmp -s "$I" "$T/i.att"
ok "no delete attachment call was made" bash -c "! grep -q '^delete attachment' '$L'"
chk attach-on-trashed-item 6 "$R/bin/bw-delete" "$AT" --attachment att-9
chk attach-on-outside-item 5 "$R/bin/bw-delete" dummy-outside --attachment att-1
chk delete-attachment 0 "$R/bin/bw-delete" trash-me --attachment att-1; has "deleted attachment att-1 from $TM (permanent: attachments have no trash)"
ok "attachment att-1 gone, att-2 kept, entry still live" jq -e --arg id "$TM" '.[]|select(.id==$id)|([.attachments[].id]==["att-2"]) and .deletedDate==null' "$I"
ok "bw was called with: delete attachment att-1 --itemid ID" grep -qx "delete attachment att-1 --itemid $TM" "$L"
chk delete-attachment-again 6 "$R/bin/bw-delete" "$TM" --attachment att-1
chk delete-attachment-first 0 "$R/bin/bw-delete" --attachment att-2 "$TM"; has "deleted attachment att-2 from $TM"
ok "no --permanent and no -p after the attachment deletes" nopermanent
# ---- restore ----
chk restore-name 2 "$R/bin/bw-restore" dummy-api
chk restore-id 0 "$R/bin/bw-restore" "$A"; has "restored $A"; hasnot REPLACE-me:dummy-secret-1
ok "deletedDate is null again" live "$A"
ok "bw was called with: restore item ID" grep -qx "restore item $A" "$L"
pw "$A" >"$T/pw.A2"; ok "password byte-equal to before the delete" cmp -s "$T/pw.A" "$T/pw.A2"
ok "entry unchanged apart from the restore" bash -c "jq -e --slurpfile b '$T/i.before' --arg id $A '(.[]|select(.id==\$id)|del(.deletedDate)) == (\$b[0][]|select(.id==\$id)|del(.deletedDate))' '$I'"
ok "bw-find lists it again" bash -c "'$R/bin/bw-find' dummy-api --format ids | grep -qx $A"
STUB_IN=x chk set-after-restore 0 "$R/bin/bw-set" dummy-api notes --stdin
chk restore-live 6 "$R/bin/bw-restore" "$A"
chk restore-live-other 6 "$R/bin/bw-restore" "$TM"
chk restore-missing 6 "$R/bin/bw-restore" 12345678-1234-1234-1234-123456789012
chk restore-dup-live 0 "$R/bin/bw-restore" "$DL"; has "restored $DL"
cp "$I" "$T/i.rest"
chk restore-same-name-live 5 "$R/bin/bw-restore" "$DT"; has "same name"
ok "restore with a live same-name entry changed nothing" cmp -s "$I" "$T/i.rest"
chk restore-outside 5 "$R/bin/bw-restore" "$TO"
chk restore-reprompt 5 "$R/bin/bw-restore" "$TR"
ok "refused restores changed nothing" cmp -s "$I" "$T/i.rest"
chk delete-dup-live-again 0 "$R/bin/bw-delete" dup-trash; has "deleted $DL"
chk restore-after-name-free 0 "$R/bin/bw-restore" "$DT"; has "restored $DT"
ok "restored one is live, the other trashed again" bash -c "[[ \$(jq -r --arg id $DT '.[]|select(.id==\$id)|.deletedDate' '$I') == null && \$(jq -r --arg id $DL '.[]|select(.id==\$id)|.deletedDate' '$I') != null ]]"
# ---- usage errors (no bw delete / restore call is made) ----
: >"$L"
chk usage-delete-none 2 "$R/bin/bw-delete"
chk usage-delete-extra 2 "$R/bin/bw-delete" dummy-api extra
chk usage-delete-permanent 2 "$R/bin/bw-delete" dummy-api --permanent
chk usage-delete-p 2 "$R/bin/bw-delete" dummy-api -p
chk usage-delete-permanent-only 2 "$R/bin/bw-delete" --permanent
chk usage-delete-attachment-noarg 2 "$R/bin/bw-delete" dummy-api --attachment
chk usage-delete-attachment-option 2 "$R/bin/bw-delete" dummy-api --attachment --permanent
chk usage-delete-attachment-twice 2 "$R/bin/bw-delete" dummy-api --attachment a --attachment b
chk usage-delete-attachment-eq 2 "$R/bin/bw-delete" dummy-api --attachment=att-1 --permanent
chk usage-delete-attachment-chars 2 "$R/bin/bw-delete" dummy-api --attachment 'a b'
chk usage-delete-empty 2 "$R/bin/bw-delete" ''
chk usage-restore-none 2 "$R/bin/bw-restore"
chk usage-restore-extra 2 "$R/bin/bw-restore" "$A" extra
chk usage-restore-permanent 2 "$R/bin/bw-restore" "$A" --permanent
chk usage-restore-p 2 "$R/bin/bw-restore" -p
ok "usage errors made no bw call at all" test ! -s "$L"
# ---- unapproved repo: exit 5 and no bw call ----
chk unapproved-delete 5 bash -c "cd $T/unappr && $R/bin/bw-delete $TRC"
chk unapproved-restore 5 bash -c "cd $T/unappr && $R/bin/bw-restore $TO"
ok "unapproved repo: no bw call made" test ! -s "$L"
# ---- the vault lock is honoured ----
LK=$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/bw.lock
( exec 8>"$LK"; flock 8; : >"$T/held"; sleep 2 ) &
H=$!
until [[ -e $T/held ]]; do sleep 0.05; done
t0=$(date +%s%N)
chk lock-held-waits 0 "$R/bin/bw-delete" "$TRC"
t1=$(date +%s%N); wait "$H"
ok "bw-delete waited for the vault lock held by another process" test $(( (t1 - t0) / 1000000 )) -ge 1500
ok "and then deleted" trashed "$TRC"
# ---- races: the entry is deleted by someone else between the check and the write ----
printf 1 >"$STUB_DIR/race-after-get"           # stub: the next `bw get item` serves the entry, then trashes it
STUB_IN=x chk race-bw-set 70 "$R/bin/bw-set" "$RS" password --stdin
ok "bw-set did not write back (no edit call) and the delete stands" bash -c "! grep -q '^edit ' '$L' && [[ \$(jq -r --arg id $RS '.[]|select(.id==\$id)|.deletedDate' '$I') != null ]]"
printf 1 >"$STUB_DIR/race-after-get"
chk race-bw-delete 6 "$R/bin/bw-delete" "$RD"
ok "bw-delete did not call delete on an entry that was already trashed" bash -c "! grep -qx 'delete item $RD' '$L'"
# the entry moves out of claude / gets re-prompt / is restored by someone else between the check and the write (addressed by UUID: the first
# `get item` is the check, the second the re-read under the lock): refused, no write call
printf 1 >"$STUB_DIR/race-move"
chk race-moved-delete 5 "$R/bin/bw-delete" "$DM"; has "the entry changed"; has "nothing changed"
ok "the move hook fired (a vacuous race would prove nothing)" test ! -e "$STUB_DIR/race-move"
ok "moved entry: no delete call, still live" bash -c "! grep -qx 'delete item $DM' '$L' && [[ \$(jq -r --arg id $DM '.[]|select(.id==\$id)|.deletedDate' '$I') == null ]]"
printf 1 >"$STUB_DIR/race-reprompt"
chk race-reprompt-delete 5 "$R/bin/bw-delete" "$DR"; has "the entry changed"
ok "the re-prompt hook fired" test ! -e "$STUB_DIR/race-reprompt"
ok "re-prompt entry: no delete call, still live" bash -c "! grep -qx 'delete item $DR' '$L' && [[ \$(jq -r --arg id $DR '.[]|select(.id==\$id)|.deletedDate' '$I') == null ]]"
printf 1 >"$STUB_DIR/race-move"
chk race-moved-restore 5 "$R/bin/bw-restore" "$RM2"; has "the entry changed"
ok "the move hook fired (restore)" test ! -e "$STUB_DIR/race-move"
ok "moved trashed entry: no restore call, still in the trash" bash -c "! grep -qx 'restore item $RM2' '$L' && [[ \$(jq -r --arg id $RM2 '.[]|select(.id==\$id)|.deletedDate' '$I') != null ]]"
printf 1 >"$STUB_DIR/race-reprompt"
chk race-reprompt-restore 5 "$R/bin/bw-restore" "$RR2"; has "the entry changed"
ok "the re-prompt hook fired (restore)" test ! -e "$STUB_DIR/race-reprompt"
ok "re-prompt trashed entry: no restore call, still in the trash" bash -c "! grep -qx 'restore item $RR2' '$L' && [[ \$(jq -r --arg id $RR2 '.[]|select(.id==\$id)|.deletedDate' '$I') != null ]]"
printf 1 >"$STUB_DIR/race-undelete"
chk race-undeleted-restore 6 "$R/bin/bw-restore" "$RG2"
ok "the undelete hook fired" test ! -e "$STUB_DIR/race-undelete"
ok "restored by someone else: no restore call made" bash -c "! grep -qx 'restore item $RG2' '$L'"
# lock proof: a competitor starts WAITING for the vault lock while the script is inside a bw call (its re-read, its write). It may take the
# lock only after the script is done: COMPETITOR must be the last line of calls.log, once. A script that does not hold the lock across re-read,
# write and postcheck lets it in earlier (bwc_get_item's own per-call lock cannot tell the difference).
lockprobe() { # FLAG EXPECTED-WRITE-CALL command...
  local flag=$1 call=$2 i; shift 2
  rm -f "$STUB_DIR/competitor.done" "$STUB_DIR/get.n"; : >"$STUB_DIR/$flag"; : >"$L"
  chk "lock-held-until-done-$flag-${1##*/}" 0 "$@"
  for i in $(seq 100); do [[ -e $STUB_DIR/competitor.done ]] && break; sleep 0.1; done
  ok "$flag ${1##*/}: the competitor got the lock (and the hook fired)" test -e "$STUB_DIR/competitor.done"
  ok "$flag ${1##*/}: the write call ran and was followed by the postcheck read" bash -c "grep -qx '$call' '$L' && [[ \$(tail -2 '$L' | head -1) == 'get item ${call##* }' ]]"
  ok "$flag ${1##*/}: the competitor came in only AFTER the last bw call (lock held across re-read, write, postcheck)" bash -c "[[ \$(grep -c '^COMPETITOR\$' '$L') == 1 && \$(tail -1 '$L') == COMPETITOR ]]"
}
lockprobe compete-get2 "delete item $DK1" "$R/bin/bw-delete" "$DK1"
lockprobe compete-write "delete item $DK2" "$R/bin/bw-delete" "$DK2"
lockprobe compete-get2 "restore item $RK1" "$R/bin/bw-restore" "$RK1"
lockprobe compete-write "restore item $RK2" "$R/bin/bw-restore" "$RK2"
# ---- postcheck: a write that did nothing is exit 70 ----
: >"$STUB_DIR/noop"
chk postcheck-delete 70 "$R/bin/bw-delete" "$NM"
chk postcheck-restore 70 "$R/bin/bw-restore" "$AT"
chk postcheck-attachment 70 "$R/bin/bw-delete" "$NM" --attachment att-n
ok "stub no-op left the entries as they were" bash -c "[[ \$(jq -r --arg id $NM '.[]|select(.id==\$id)|.deletedDate' '$I') == null ]]"
rm -f "$STUB_DIR/noop"
: >"$STUB_DIR/wipe-att"       # stub: the attachment delete also removes the other attachments
chk postcheck-attachment-others 70 "$R/bin/bw-delete" wipe-me --attachment att-w1
rm -f "$STUB_DIR/wipe-att"
chk restore-same-name-other-folder 5 "$R/bin/bw-restore" "$DO"; has "same name"
ok "restore refused by a live same-name entry in another folder changed nothing" bash -c "[[ \$(jq -r --arg id $DO '.[]|select(.id==\$id)|.deletedDate' '$I') != null ]]"
# ---- mutants: --permanent added to the delete call is caught (the stub refuses it) ----
mkdir -p "$T/mut"; cp -r "$R/bin" "$R/lib" "$T/mut/"
sed -i 's|delete item "\$BWC_ITEM_ID"|delete item "$BWC_ITEM_ID" --permanent|' "$T/mut/bin/bw-delete"
ok "mutant (--permanent) differs from bin/bw-delete" bash -c "! cmp -s '$R/bin/bw-delete' '$T/mut/bin/bw-delete'"
chk mutant-permanent 70 "$T/mut/bin/bw-delete" "$NM"
ok "the stub saw --permanent and refused it, the entry is not trashed" bash -c "grep -Eq '(^| )--permanent( |\$)' '$L' && [[ \$(jq -r --arg id $NM '.[]|select(.id==\$id)|.deletedDate' '$I') == null ]]"
sed -i 's|delete item "\$BWC_ITEM_ID" --permanent|delete item "$BWC_ITEM_ID" -p|' "$T/mut/bin/bw-delete"
chk mutant-p 70 "$T/mut/bin/bw-delete" "$NM"
ok "the stub saw -p and refused it, the entry is not trashed" bash -c "grep -Eq '(^| )-p( |\$)' '$L' && [[ \$(jq -r --arg id $NM '.[]|select(.id==\$id)|.deletedDate' '$I') == null ]]"
stub_down
