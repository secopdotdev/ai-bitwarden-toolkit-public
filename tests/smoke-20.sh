#!/usr/bin/env bash
# Smoke: a vault call that waited for the vault lock reads the session key AFTER it has the lock. A second process (the
# "holder") takes the lock, lets the caller queue behind it, replaces the key or locks the vault, then lets go. Dummy values only.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_ROOT; S=$STUB_DIR; D=$R/tests/drv.sh; L=$S/calls.log
touch "$S/loggedin" "$S/lock-kills"      # lock-kills: a `bw lock` makes the old key useless until the next unlock
KEYS=$XDG_CONFIG_HOME/bitward/keys
GOOD=ZHVtbXktc2Vzc2lvbi1rZXktZHVtbXktc2Vzc2lvbi1rZXktZHVtbXk=
STALE=ZHVtbXktc3RhbGUta2V5LWR1bW15LXN0YWxlLWtleQ==
API=11111111-1111-1111-1111-111111111111
NONE=12345678-1234-1234-1234-123456789012

waitfor() { printf 'until [[ -f %q ]]; do sleep 0.1; done' "$1"; }
# the holder: waits for FILE, takes the vault lock (and says so), waits for FILE2, gives the caller time to queue, runs ACTION, lets go
holder() { # FILE FILE2 ACTION
  timeout 90 "$D" "$(waitfor "$1"); exec 9>\"\$BWC_LOCK\"; flock 9; BWC_HOLD=1; : >'$T/held'; $(waitfor "$2"); sleep 1; $3; exec 9>&-" >"$T/holder.out" 2>&1 &
  HPID=$!
}
# race DESC WANT_RC PREP CALL ACTION: PREP runs before the holder has the lock, CALL while the holder has it
race() {
  rm -f "$T/ready" "$T/held" "$T/calling"
  holder "$T/ready" "$T/calling" "$5"
  chk "$1" "$2" timeout 90 "$D" "$3; : >'$T/ready'; $(waitfor "$T/held"); : >'$T/calling'; $4"
  ok "$1: the holder did its part" wait "$HPID"
}
# queued DESC WANT_RC ACTION CMD...: a real command started while the holder has the lock; its first vault call queues behind it
queued() {
  local desc=$1 want=$2 act=$3; shift 3
  rm -f "$T/go" "$T/held" "$T/calling"; : >"$T/go"
  holder "$T/go" "$T/calling" "$act"
  eval "$(waitfor "$T/held")"; : >"$T/calling"
  chk "$desc" "$want" timeout 90 "$@"
  ok "$desc: the holder did its part" wait "$HPID"
}
fresh() { rm -f "$S/vault-locked" "$S/unlock-fail"; chk "fresh-$1" 0 "$D" 'bwc_need_bw'; : >"$L"; }
times() { [[ $(grep -c -- "^$2" "$L") == "$1" ]]; }                     # exactly $1 calls starting with $2
never() { ! sed -n '/^lock$/,$p' "$L" | grep -q -- "^$1"; }              # no such call after the holder's lock

# ---- the key is replaced while the call waits ----
fresh replaced
race replaced-key 0 "bwc_sess_adopt $STALE; bwc_sess_load" 'rc=0; out=$(bwc_bw list folders) || rc=$?; echo "rc=$rc"' "bwc_sess_adopt $GOOD"
has rc=0
ok "replaced key: one 'list folders', no unlock" bash -c "[[ \$(grep -c '^list folders' '$L') == 1 ]] && ! grep -q '^unlock' '$L'"
chk replaced-key-is-read 0 "$D" 'bwc_need_bw; BWC_SESS=stale; bwc_get_item dummy-api; echo "id=$BWC_ITEM_ID"'; has "id=$API"
# the main shell's copy of the key is stale: "not found" must still be 6, not "locked" (3)
: >"$L"
chk stale-copy-not-found 6 "$D" "bwc_need_bw; BWC_SESS=stale; bwc_get_item $NONE"; has "not found"
ok "the failed 'get item' ran once" times 1 'get item'

# ---- the vault is locked while the call waits: unlock once, then the call, once ----
fresh locked-by-name
race locked-by-name 0 'bwc_need_bw' 'bwc_get_item dummy-api; echo "id=$BWC_ITEM_ID"' 'bwc_lock_all'
has "id=$API"
ok "one unlock" times 1 unlock
ok "one 'list items --search'" times 1 'list items --search'
fresh locked-by-id
race locked-by-id 0 'bwc_need_bw' "bwc_get_item $API; echo \"id=\$BWC_ITEM_ID\"" 'bwc_lock_all'
has "id=$API"
ok "one unlock, one 'get item'" bash -c "[[ \$(grep -c '^unlock' '$L') == 1 && \$(grep -c '^get item' '$L') == 1 ]]"
fresh locked-totp
race locked-totp 0 "bwc_get_item $API" 'bwc_item_value totp; echo "val=$BWC_VAL"' 'bwc_lock_all'
has "val=123456"
ok "one unlock, one 'get totp'" bash -c "[[ \$(grep -c '^unlock' '$L') == 1 && \$(grep -c '^get totp' '$L') == 1 ]]"
fresh locked-find
queued locked-bw-find 0 'bwc_lock_all' "$R/bin/bw-find" dummy
ok "bw-find: one unlock, and no list call had to fail first" bash -c "[[ \$(grep -c '^unlock' '$L') == 1 && \$(grep -c '^list folders' '$L') == 1 && \$(grep -c '^list items' '$L') == 1 ]]"

# ---- a failing unlock exits as before, and the call is not run ----
fresh fail-name
race fail-by-name 3 'bwc_need_bw' 'bwc_get_item dummy-api; echo NOT-REACHED' "bwc_lock_all; : >'$S/unlock-fail'"
has "unlock failed"; hasnot NOT-REACHED
ok "one unlock attempt" times 1 unlock
ok "the list call did not run" never list
fresh fail-id
race fail-by-id 3 'bwc_need_bw' "bwc_get_item $API; echo NOT-REACHED" "bwc_lock_all; : >'$S/unlock-fail'"
has "unlock failed"; hasnot NOT-REACHED
ok "'get item' did not run" never 'get item'
fresh fail-totp
race fail-totp 3 "bwc_get_item $API" 'bwc_item_value totp; echo NOT-REACHED' "bwc_lock_all; : >'$S/unlock-fail'"
hasnot NOT-REACHED
ok "'get totp' did not run" never 'get totp'
fresh fail-find
queued fail-bw-find 3 "bwc_lock_all; : >'$S/unlock-fail'" "$R/bin/bw-find" dummy
ok "one unlock attempt" times 1 unlock
ok "no list call ran" never list
# bw-run replaces bwc_die (125, with the code in the message) and the exit trap: the unlock's code must survive the detour
fresh fail-run
race fail-as-bw-run 125 'bwc_need_bw; bwc__exit() { :; }; bwc_die() { local c=$1; shift; echo "(before run; code $c) $*" >&2; exit 125; }' \
  'bwc_get_item dummy-api' "bwc_lock_all; : >'$S/unlock-fail'"
has "code 3"; hasnot "code 70"
ok "the list call did not run" never list
# the file-download call runs in the main shell, not in $(...): same rule
fresh attach
race locked-attachment 0 "bwc_get_item $API" 'mkdir "$BWC_RUN/att.t"; bwc_bw get attachment k.txt --itemid "$BWC_ITEM_ID" --output "$BWC_RUN/att.t/" >/dev/null; cat "$BWC_RUN/att.t/k.txt"' 'bwc_lock_all'
has dummy-attachment-bytes
ok "one unlock, one 'get attachment'" bash -c "[[ \$(grep -c '^unlock' '$L') == 1 && \$(grep -c '^get attachment' '$L') == 1 ]]"
# an unlock that ends in "unauthenticated" keeps its 4
fresh fail-unauth
cp "$KEYS/clientid.dpapi" "$T/clientid.bak"
race fail-unauthenticated 4 'bwc_need_bw' 'bwc_get_item dummy-api' "bwc_lock_all; rm -f '$S/loggedin' '$KEYS/clientid.dpapi'"
ok "the list call did not run" never list
cp "$T/clientid.bak" "$KEYS/clientid.dpapi"; touch "$S/loggedin"

# ---- no unlock beyond what a command that needed the vault does ----
fresh ungated
chk lock-it 0 "$R/bin/bw-lock" --quiet
: >"$L"
chk no-gate-no-unlock 0 "$D" 'rc=0; bwc_bw list folders >/dev/null || rc=$?; echo "rc=$rc"'; has rc=1
ok "a call from a command that never passed the gate does not unlock" times 0 unlock
chk unapproved-no-unlock 5 env -C "$T/unappr" "$D" "bwc_get_item dummy-api"
ok "an unapproved repo does not unlock" times 0 unlock
fresh template
chk template-no-unlock 0 "$D" 'bwc_need_bw; bwc_key_drop; bwc_bw get template item >/dev/null || true'      # the stub wants a key even here
ok "'get template' needs no session: no unlock" times 0 unlock

# ---- the lock is released after the call, with and without an unlock on the way ----
fresh released
chk lock-released 0 "$D" 'bwc_need_bw; bwc_bw list folders >/dev/null; flock -n "$BWC_LOCK" true && echo FREE-1; bwc_key_drop; bwc_bw list folders >/dev/null; flock -n "$BWC_LOCK" true && echo FREE-2'
has FREE-1; has FREE-2

# ---- a new key with every unlock (as the real bw does): the command's own locked section must use the newest key ----
touch "$S/rekey" "$S/edit-apply"
fresh rekeyed
race rekeyed-set 0 'bwc_need_bw' 'bwc_get_item dummy-api; BWC_NEW=NEWUSER; rc=0; bwc_item_set_field username 0 || rc=$?; echo "rc=$rc"' 'bwc_lock_all'
has rc=0
ok "one unlock while waiting, the write followed" bash -c "[[ \$(grep -c '^unlock' '$L') == 1 && \$(grep -c '^edit item' '$L') == 1 ]]"
# each write command: another process's unlock replaces the key after the command's first read, before it takes the lock
rotated() { # DESC get-kind cmd...
  local desc=$1; printf '%s' "$2" >"$S/rotate-after"; shift 2
  STUB_IN=dmy-rot-value chk "$desc" 0 timeout 90 "$@"
  ok "$desc: the key was replaced on the way" test ! -e "$S/rotate-after"
}
echo dummy-bytes >"$T/repo/rot.txt"
Q=77777777-7777-7777-7777-777777777777
rotated rekeyed-rename item "$R/bin/bw-rename" "$API" rn-rekeyed
rotated rekeyed-delete item "$R/bin/bw-delete" "$Q"
rotated rekeyed-restore item "$R/bin/bw-restore" "$Q"
rotated rekeyed-attach item "$R/bin/bw-attach" "$API" rot.txt
rotated rekeyed-create template "$R/bin/bw-create" rn-rekeyed-new --password-stdin
# ---- a write command locked out while it waits for its own lock: unlock once, then write ----
# lock-after: the vault is locked right after the last call the command makes before it takes its write lock
lockedout() { # DESC last-call cmd...
  local desc=$1; fresh "$desc"; printf '%s' "$2" >"$S/lock-after"; shift 2
  STUB_IN=dmy-lock-value chk "$desc" 0 timeout 90 "$@"
  ok "$desc: the vault was locked on the way" test ! -e "$S/lock-after"
  ok "$desc: one unlock" times 1 unlock
}
lockedout lockedout-rename 'list folders' "$R/bin/bw-rename" "$API" rn-lockedout
lockedout lockedout-delete 'list folders' "$R/bin/bw-delete" "$Q"
lockedout lockedout-restore 'list folders' "$R/bin/bw-restore" "$Q"
lockedout lockedout-attach 'list folders' "$R/bin/bw-attach" "$API" rot.txt
lockedout lockedout-create 'get template' "$R/bin/bw-create" rn-lockedout-new --password-stdin
lockedout lockedout-set 'list folders' "$D" "bwc_get_item $API; BWC_NEW=NEWUSER; bwc_item_set_field username 0"
fresh lockedout-fail
printf 'list folders' >"$S/lock-after"; : >"$S/unlock-fail-later"
chk lockedout-unlock-fails 3 timeout 90 "$R/bin/bw-rename" "$API" rn-never
has "unlock failed"
ok "lockedout-unlock-fails: nothing written" times 0 'edit item'
rm -f "$S/unlock-fail-later" "$S/lock-after"

# ---- bw-status --sync: the key is read under the lock ----
fresh sync-stale
chk sync-stale-copy 0 "$D" 'bwc_need_bw; BWC_SESS=stale; bwc_bw sync >/dev/null; echo SYNCED'; has SYNCED
fresh sync-locked
race sync-locked 0 'bwc_need_bw' 'bwc_bw sync >/dev/null; echo SYNCED' 'bwc_lock_all'
has SYNCED
ok "one unlock, one 'sync'" bash -c "[[ \$(grep -c '^unlock' '$L') == 1 && \$(grep -c '^sync' '$L') == 1 ]]"
fresh sync-rotated
: >"$S/rotate-after-sync"
chk sync-then-rotated 0 "$R/bin/bw-status" --sync; has "vault: unlocked"; has synced
fresh sync-fail
printf 'status ' >"$S/lock-after"; : >"$S/unlock-fail-later"
chk sync-unlock-fails 3 "$R/bin/bw-status" --sync
ok "sync did not run" times 0 sync
rm -f "$S/unlock-fail-later" "$S/lock-after"
# locked between the command's last check and the sync itself: the sync's own unlock fails, and its code is 3, not 70
fresh sync-call-fail
printf 'status ' >"$S/lock-after"; echo 1 >"$S/lock-after-skip"; : >"$S/unlock-fail-later"
chk sync-call-unlock-fails 3 "$R/bin/bw-status" --sync
ok "sync-call-unlock-fails: the vault was locked on the way" test ! -e "$S/lock-after"
ok "sync-call-unlock-fails: sync did not run" times 0 sync
rm -f "$S/unlock-fail-later" "$S/lock-after" "$S/lock-after-skip"

# ---- a lock-wait timeout inside the automatic unlock is 70, not "not found" (6) ----
rm -f "$S/rekey" "$S/key"      # one fixed key again, so the unfixed code ends in exit 6 here
fresh ulock
# stand-in for the timeout: the unlock's own flock fails, while the process that holds the lock has unlocked the vault again
chk unlock-lock-timeout 70 "$D" "bwc_need_bw; bwc_key_drop
  flock() { if [[ \${FUNCNAME[1]} == bwc_unlock_auto ]]; then bwc_sess_adopt $GOOD; return 1; fi; command flock \"\$@\"; }
  bwc_get_item $API"
has "timed out waiting for the vault lock"; hasnot "not found"
# ---- a call that hits its time limit is 70, not "not found" (6) ----
fresh timedout
printf 'get item' >"$S/times-out"
chk timeout-get-by-id 70 "$D" "bwc_get_item $API"; has "timed out"; hasnot "not found"
printf 'get totp' >"$S/times-out"
chk timeout-totp 70 "$D" "bwc_get_item $API; bwc_item_value totp || bwc_die 6 'field not found or empty'"; has "timed out"
printf 'get attachment' >"$S/times-out"
mkdir -p out
chk timeout-attachment 70 "$R/bin/bw-file" "$API" attachment:k.txt --out out/timeout.bin; has "timed out"
printf 'get item' >"$S/times-out"; echo 137 >"$S/times-out-code"
chk killed-get-by-id 70 "$D" "bwc_get_item $API"; hasnot "not found"
rm -f "$S/times-out-code"
printf 'list items' >"$S/times-out"; : >"$L"
chk timeout-bw-find 70 "$R/bin/bw-find" dummy
ok "bw-find: a timed-out list is retried once" times 2 'list items'
rm -f "$S/times-out"
stub_down
