#!/usr/bin/env bash
# Smoke: bw-file and bw-ssh-add.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_TK; touch "$STUB_DIR/loggedin"; mkdir out; sock=$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE/ssh-agent.sock
chk notes 0 "$R/bin/bw-file" dummy-cert notes --out out/cert.pem; has "wrote $T/repo/out/cert.pem"; hasnot BEGIN
ok "exact bytes incl. trailing newline" bash -c "printf -- '-----BEGIN DUMMY-----\nabc\n-----END DUMMY-----\n' | cmp -s - out/cert.pem"
ok "mode 600" test "$(stat -c %a out/cert.pem)" = 600
chk no-overwrite 5 "$R/bin/bw-file" dummy-cert notes --out out/cert.pem
chk force 0 "$R/bin/bw-file" dummy-cert notes --out out/cert.pem --force
chk custom-field 0 "$R/bin/bw-file" dummy-api API_KEY --out out/api.txt; ok "custom field written" test "$(cat out/api.txt)" = dummy-field-val
chk attachment 0 "$R/bin/bw-file" dummy-api attachment:foo.bin --out out/att.bin; ok "attachment written" test "$(cat out/att.bin)" = dummy-attachment-bytes
ok "attachment temp dir removed" bash -c "! ls '$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE' | grep -q '^att\.'"
chk bad-attachment-name 2 "$R/bin/bw-file" dummy-api 'attachment:../x' --out out/x.bin
chk missing-field 6 "$R/bin/bw-file" dummy-api nosuchfield --out out/n.txt; ok "nothing written" test ! -e out/n.txt
chk not-ignored 5 "$R/bin/bw-file" dummy-api password --out plain.txt; ok "nothing written" test ! -e plain.txt
ln -s out/cert.pem out/lnk.pem; chk symlink 5 "$R/bin/bw-file" dummy-api password --out out/lnk.pem --force
chk windows-drive 5 "$R/bin/bw-file" dummy-api password --out /mnt/c/Users/Public/never.txt; ok "nothing on /mnt/c" test ! -e /mnt/c/Users/Public/never.txt
# outside the approved repo is refused
chk outside-a-repo 5 "$R/bin/bw-file" dummy-api password --out "$T/outside.txt"; has "outside the approved repository"; ok "nothing written outside a repo" test ! -e "$T/outside.txt"
chk outside-folder 5 "$R/bin/bw-file" dummy-outside password --out out/o.txt
chk unapproved 5 bash -c "cd $T/unappr && $R/bin/bw-file dummy-api password --out $T/x.txt"
ssh-keygen -q -t ed25519 -N '' -C dummy-throwaway -f "$T/k"
jq -c --arg k "$(cat "$T/k")" '. + [{"id":"abababab-abab-abab-abab-abababababab","name":"dummy-ssh","folderId":"f1","reprompt":0,"type":5,"sshKey":{"privateKey":$k},"login":null,"notes":null,"fields":[]},{"id":"cdcdcdcd-cdcd-cdcd-cdcd-cdcdcdcdcdcd","name":"dummy-ssh-note","folderId":"f1","reprompt":0,"type":2,"login":null,"notes":$k,"fields":[]}]' "$STUB_DIR/items.json" >"$T/i2" && mv "$T/i2" "$STUB_DIR/items.json"
chk ssh-add 0 "$R/bin/bw-ssh-add" dummy-ssh --ttl 2m; ok "prints only the socket path" test "$(cat "$T/out")" = "$sock"
ok "key is in the dedicated agent" bash -c "SSH_AUTH_SOCK='$sock' ssh-add -l | grep -q dummy-throwaway"
chk ssh-add-again 0 "$R/bin/bw-ssh-add" dummy-ssh
chk ssh-add-from-notes 0 "$R/bin/bw-ssh-add" dummy-ssh-note
chk ssh-add-not-a-key 6 "$R/bin/bw-ssh-add" dummy-api
chk ssh-add-bad-ttl 2 "$R/bin/bw-ssh-add" dummy-ssh --ttl 5x
chk ssh-add-outside 5 "$R/bin/bw-ssh-add" dummy-outside
ok "no key material in the repo or runtime dir" bash -c "! grep -rl 'OPENSSH PRIVATE' '$T/repo' '$XDG_RUNTIME_DIR/bitward-$BITWARD_INSTANCE' 2>/dev/null | grep -q ."

# ---- added checks ----
# Planted module: PYTHONPATH must not be honoured (python3 -I). Control: plain `python3 -B` does load it.
mkdir -p "$T/plant"; printf 'open("%s","w").close()\nraise SystemExit(0)\n' "$T/mark" >"$T/plant/argparse.py"
PYTHONPATH=$T/plant "$R/bin/bw-file" dummy-api password --out out/pp.txt >/dev/null 2>&1; rc_pp=$?
ok "planted PYTHONPATH module does not load under bw-file" bash -c "test $rc_pp -eq 0 && test ! -e '$T/mark' && test -s out/pp.txt"
rm -f out/pp.txt
PYTHONPATH=$T/plant python3 -B "$R/lib/bw_common.py" file-write --root "$T/repo" --out "$T/ctl.txt" --dry </dev/null >/dev/null 2>&1 || true
ok "control: plain python3 -B loads the planted module" test -e "$T/mark"
rm -f "$T/mark"
# Unapproved repo, and a nested repo inside an unapproved directory: exit 5, zero bw calls (a nested repo inside the approved
# directory is covered since parent-approval, see tests/smoke-13.sh).
: >"$STUB_DIR/calls.log"
chk unapproved-zero-calls 5 bash -c "cd $T/unappr && $R/bin/bw-file dummy-api password --out $T/x2.txt"
chk unapproved-ssh-zero-calls 5 bash -c "cd $T/unappr && $R/bin/bw-ssh-add dummy-ssh"
mkdir -p "$T/repo/sub" && git -C "$T/repo/sub" init -q     # kept: a later case approves it as an inner root
mkdir -p "$T/unappr/sub" && git -C "$T/unappr/sub" init -q
chk nested-repo-file 5 bash -c "cd $T/unappr/sub && $R/bin/bw-file dummy-api password --out out/n2.txt"; has "not approved"
chk nested-repo-ssh 5 bash -c "cd $T/unappr/sub && $R/bin/bw-ssh-add dummy-ssh"
ok "unapproved and nested repos: no bw call made (nothing unlocks)" test ! -s "$STUB_DIR/calls.log"
ok "scripts take repo identity only from lib (no git calls in bin/bw-file, bin/bw-ssh-add)" bash -c '! grep -Eq "git|toplevel" "$@"' _ "$R/bin/bw-file" "$R/bin/bw-ssh-add"
# Null and non-string vault fields: never exit 70.
jq '. + [
 {"id":"aaaaaaaa-0000-4000-8000-000000000001","name":"dummy-nulls","folderId":"f1","reprompt":null,"type":1,"login":{"username":null,"password":null,"uris":null,"totp":null},"notes":null,"sshKey":null,"fields":[null,{"name":null,"value":null},{"name":"K","value":7}]},
 {"id":"bbbbbbbb-0000-4000-8000-000000000002","name":"dummy-badfields","folderId":"f1","reprompt":0,"type":1,"login":{"username":"x","password":"REPLACE-me:dummy-bf-pw","uris":[]},"notes":null,"fields":"oops"}
]' "$STUB_DIR/items.json" >"$T/items.new" && mv "$T/items.new" "$STUB_DIR/items.json"
chk nulls-password-6 6 "$R/bin/bw-file" dummy-nulls password --out out/nul.txt; hasnot Traceback
chk nulls-numeric-field 0 "$R/bin/bw-file" dummy-nulls K --out out/k7.txt; ok "numeric field written as its text" test "$(cat out/k7.txt)" = 7
chk badfields-field-6 6 "$R/bin/bw-file" dummy-badfields K --out out/bf.txt
chk nulls-ssh-6 6 "$R/bin/bw-ssh-add" dummy-nulls
chk badfields-ssh-6 6 "$R/bin/bw-ssh-add" dummy-badfields
# Concurrent writers to one target: both succeed and the file is one complete value (no torn or lost write).
"$R/bin/bw-file" dummy-api API_KEY --out out/race.txt --force >/dev/null 2>&1 & p1=$!
"$R/bin/bw-file" dummy-cert notes --out out/race.txt --force >/dev/null 2>&1 & p2=$!
wait "$p1"; r1=$?; wait "$p2"; r2=$?
ok "concurrent writers both exit 0" test "$r1" -eq 0 -a "$r2" -eq 0
ok "concurrent writers leave one complete value" bash -c "cmp -s out/race.txt <(printf dummy-field-val) || cmp -s out/race.txt <(printf -- '-----BEGIN DUMMY-----\nabc\n-----END DUMMY-----\n')"
ok "no temp left behind in .git/bitward-tmp" bash -c 'test -z "$(ls -A .git/bitward-tmp 2>/dev/null)"'
# Simultaneous fresh starts both succeed with exactly one agent (10 rounds from a clean state).
races=0
for i in $(seq 10); do
  pkill -u "$UID" -f "ssh-agent -a $sock"; rm -f "$sock"; sleep 0.2
  "$R/bin/bw-ssh-add" dummy-ssh >"$T/c1" 2>&1 & p1=$!
  "$R/bin/bw-ssh-add" dummy-ssh >"$T/c2" 2>&1 & p2=$!
  wait "$p1"; r1=$?; wait "$p2"; r2=$?
  if [[ $r1 -ne 0 || $r2 -ne 0 || $(pgrep -u "$UID" -fc "ssh-agent -a $sock") -ne 1 ]]; then races=$((races+1)); fi
done
ok "ten simultaneous fresh starts: both succeed, one agent per round" test "$races" -eq 0
ok "the key is in the single agent after the races" bash -c "SSH_AUTH_SOCK='$sock' ssh-add -l | grep -q dummy-throwaway"
# A target inside an untrusted repo must not run that repo's config programs (core.fsmonitor) during the vet.
mkdir -p "$T/evil" && git -C "$T/evil" init -q && printf 'y\nx\n' >"$T/evil/.gitignore" && printf seed >"$T/evil/x"
printf '#!/bin/sh\ntouch %s/FSMON_RAN\n' "$T" >"$T/fsm.sh"; chmod +x "$T/fsm.sh"
printf '[core]\n\tfsmonitor = %s\n' "$T/fsm.sh" >>"$T/evil/.git/config"
# from the approved repo an unapproved repo is not a target at all; containment refuses before git runs
chk untrusted-repo-new 5 "$R/bin/bw-file" dummy-cert notes --out "$T/evil/y"; ok "untrusted repo: nothing written" test ! -e "$T/evil/y"
chk untrusted-repo-existing 5 "$R/bin/bw-file" dummy-cert notes --out "$T/evil/x"
ok "untrusted repo config ran no program" test ! -e "$T/FSMON_RAN"
# The same hostile config in a repo the operator did approve (cwd there): git does run for the vet, with neutral options.
printf '%s\n' "$T/evil" >>"$XDG_CONFIG_HOME/bitward/approved-repos"
chk approved-hostile-repo-new 0 bash -c "cd $T/evil && $R/bin/bw-file dummy-cert notes --out y"
chk approved-hostile-repo-existing 5 bash -c "cd $T/evil && $R/bin/bw-file dummy-cert notes --out x"
ok "hostile config of an approved repo ran no program" test ! -e "$T/FSMON_RAN"
printf '%s\n' "$T/repo" >"$XDG_CONFIG_HOME/bitward/approved-repos"
# ---- file-write policy (containment in the approved repo, clean refusals, anchored replace, hygiene) ----
echo "-- targets outside any git work tree"
mkdir -p "$T/nogit"
printf 'export FOO=bar\n' >"$HOME/.bashrc"; cp "$HOME/.bashrc" "$T/bashrc.orig"
chk new-outside-git 5 "$R/bin/bw-file" dummy-api password --out "$T/nogit/new.txt"; ok "nothing written (new)" test ! -e "$T/nogit/new.txt"
chk force-bashrc 5 "$R/bin/bw-file" dummy-api password --out "$HOME/.bashrc" --force; ok ".bashrc byte-identical" cmp -s "$HOME/.bashrc" "$T/bashrc.orig"
chk dotdot-escape 5 "$R/bin/bw-file" dummy-api password --out out/../../nogit/t1; ok "nothing at the dotdot target" test ! -e "$T/nogit/t1"
ln -s "$T/nogit" out/lnkdir; chk symlink-parent-escape 5 "$R/bin/bw-file" dummy-api password --out out/lnkdir/v; ok "nothing via the symlinked parent" test ! -e "$T/nogit/v"
rm -f out/lnkdir
chk tmp-and-shm 5 "$R/bin/bw-file" dummy-api password --out /dev/shm/bwtest-$$; ok "nothing in /dev/shm" test ! -e /dev/shm/bwtest-$$; rm -f /dev/shm/bwtest-$$
chk relative-deep-escape 5 bash -c "mkdir -p sub/deep && cd sub/deep && $R/bin/bw-file dummy-api password --out ../../../nogit/r1"; ok "nothing at the relative escape" test ! -e "$T/nogit/r1"
echo "-- containment in the approved repo (approval bypass, importer takeover)"
mkdir -p "$T/other" && git -C "$T/other" init -q && printf '.env\n' >"$T/other/.gitignore"
chk unapproved-repo-target 5 "$R/bin/bw-file" dummy-api password --out "$T/other/.env"; ok "nothing in the unapproved repo" test ! -e "$T/other/.env"
mkdir -p inner && git -C inner init -q && printf 'x.txt\n' >inner/.gitignore
chk nested-repo-target 5 "$R/bin/bw-file" dummy-api password --out inner/x.txt; ok "nothing in the nested repo" test ! -e inner/x.txt
mkdir -p out/deeprepo/sub && git -C out/deeprepo init -q && printf '*\n' >out/deeprepo/.gitignore
chk nested-repo-deep 5 "$R/bin/bw-file" dummy-api password --out out/deeprepo/sub/x.txt; ok "nothing in the deeper nested repo" test ! -e out/deeprepo/sub/x.txt
mkdir -p "$HOME/.ssh"; echo 'ssh-ed25519 AAAAFAKE k' >"$HOME/.ssh/authorized_keys"; cp "$HOME/.ssh/authorized_keys" "$T/ak.orig"
git -C "$HOME" init -q; printf '*\n' >"$HOME/.gitignore"
chk home-dotfiles-repo 5 "$R/bin/bw-file" dummy-api password --out "$HOME/.ssh/authorized_keys" --force; ok "authorized_keys byte-identical" cmp -s "$HOME/.ssh/authorized_keys" "$T/ak.orig"
rm -rf "$HOME/.git" "$HOME/.gitignore"
# the chain: an attacker-chosen vault note written over the operator's approval list, the shell rc file, the importer
mkdir -p "$T/unapproved" && git -C "$T/unapproved" init -q
persist() { jq -c '. + [input]' "$STUB_DIR/items.json" "$STUB_DIR/created.json" >"$T/i.new" && mv "$T/i.new" "$STUB_DIR/items.json"; }
printf '%s\n' "$T/unapproved" | "$R/bin/bw-create" evil-note --note-stdin >/dev/null 2>&1; persist
cp "$XDG_CONFIG_HOME/bitward/approved-repos" "$T/ar.orig"
chk approved-repos-overwrite 5 "$R/bin/bw-file" evil-note notes --out "$XDG_CONFIG_HOME/bitward/approved-repos" --force
ok "approved-repos byte-identical" cmp -s "$XDG_CONFIG_HOME/bitward/approved-repos" "$T/ar.orig"
cp "$T/ar.orig" "$XDG_CONFIG_HOME/bitward/approved-repos"     # undo an overwrite when the fix is absent, so later checks are not polluted
chk unapproved-still-refused 5 bash -c "cd $T/unapproved && $R/bin/bw-find dummy"
chk bashrc-chain 5 "$R/bin/bw-file" evil-note notes --out "$HOME/.bashrc" --force; ok ".bashrc still byte-identical" cmp -s "$HOME/.bashrc" "$T/bashrc.orig"
imp=$STUB_IMP/env_toolkit/core.py; cp "$imp" "$T/core.orig"
chk importer-overwrite 5 "$R/bin/bw-file" evil-note notes --out "$imp" --force; ok "importer byte-identical" cmp -s "$imp" "$T/core.orig"; cp "$T/core.orig" "$imp"
chk inside-still-works 0 "$R/bin/bw-file" dummy-api password --out out/fine.txt; ok "600 inside" test "$(stat -c %a out/fine.txt)" = 600
chk inside-via-dotdot 0 "$R/bin/bw-file" dummy-api password --out out/../out/fine2.txt; ok "dotdot back inside works" test -s out/fine2.txt
ok "a symlinked directory inside the repo resolving inside is fine" bash -c "mkdir -p out/real && ln -s real out/inlink && $R/bin/bw-file dummy-api password --out out/inlink/viaink.txt >/dev/null && test -s out/real/viaink.txt"
# Through the real script: the caller's XDG_CONFIG_HOME cannot make a non-ignored file ignored
mkdir -p "$T/xdgcfg/git"; printf '*\n' >"$T/xdgcfg/ignore-all"; printf '[core]\n\texcludesFile = %s/xdgcfg/ignore-all\n' "$T" >"$T/xdgcfg/git/config"
chk xdg-config-home 5 env XDG_CONFIG_HOME="$T/xdgcfg" "$R/bin/bw-file" dummy-api password --out src.txt; has "not git-ignored"; ok "nothing written" test ! -e src.txt
rm -rf "$T/xdgcfg"
echo "-- clean refusals instead of exit 70"
chk etc 5 "$R/bin/bw-file" dummy-api password --out /etc/bwtest-x; hasnot PermissionError
chk proc 5 "$R/bin/bw-file" dummy-api password --out /proc/self/environ --force; hasnot FileNotFoundError
mkdir -p out/rodir out/nox; chmod 555 out/rodir; chmod 000 out/nox
: >"$STUB_DIR/calls.log"
chk readonly-dir 5 "$R/bin/bw-file" dummy-api password --out out/rodir/x; has "not writable"; hasnot PermissionError
chk mode000-dir 5 "$R/bin/bw-file" dummy-api password --out out/nox/x; hasnot PermissionError
ok "refused before the vault was touched (dry run decides)" test ! -s "$STUB_DIR/calls.log"
chmod 755 out/rodir; chmod 755 out/nox
echo x >out/m000; chmod 000 out/m000; chk unreadable-existing 5 "$R/bin/bw-file" dummy-api password --out out/m000 --force; hasnot PermissionError; chmod 600 out/m000
chk long-name 5 "$R/bin/bw-file" dummy-api password --out "out/$(printf 'a%.0s' $(seq 300))"; hasnot OSError
chk long-path 5 "$R/bin/bw-file" dummy-api password --out "out/$(printf 'd%.0s' $(seq 300))/x"; hasnot "internal error"
echo old >out/ro; chmod 444 out/ro; chk readonly-existing 5 "$R/bin/bw-file" dummy-api password --out out/ro --force; has "read-only"; ok "read-only file unchanged" test "$(cat out/ro)" = old; chmod 600 out/ro
printf '#!/bin/sh\n' >out/script.sh; chmod 755 out/script.sh; chk executable-existing 5 "$R/bin/bw-file" dummy-api password --out out/script.sh --force; has "executable"; ok "exec file unchanged, mode kept" bash -c 'test "$(stat -c %a out/script.sh)" = 755 && test "$(cat out/script.sh)" = "#!/bin/sh"'
# an I/O failure that only shows up while writing (after the vault was read): exit 5, no leftover, target untouched
head -c 3000000 /dev/zero | tr '\0' A >"$T/big3"; echo keep >out/efbig.txt
chk write-failure-is-5 5 bash -c "ulimit -f 1000; python3 -I -B $R/lib/bw_common.py file-write --root $T/repo --out out/efbig.txt --force <$T/big3"; has "cannot write the target (EFBIG)"; hasnot "internal error"
ok "failed write left the old file" test "$(cat out/efbig.txt)" = keep
ok "failed write left no temp file" bash -c 'test -z "$(ls -A .git/bitward-tmp 2>/dev/null)"'
rm -f "$T/big3"
echo "-- path hygiene"
chk trailing-slash 5 "$R/bin/bw-file" dummy-api password --out out/newf/; ok "no file created" test ! -e out/newf
chk newline-name 5 "$R/bin/bw-file" dummy-api password --out $'out/a\nb'; ok "no file with a newline name" test ! -e $'out/a\nb'
chk tab-name 5 "$R/bin/bw-file" dummy-api password --out $'out/t\tab'; ok "no file with a tab name" test ! -e $'out/t\tab'
echo "-- parent directory swapped for a symlink after the last vet (anchored replace)"
cat >"$T/swap.py" <<'PY'
# usage: swap.py WATCHDIR A B -- when a file appears in WATCHDIR, atomically exchange paths A and B (renameat2 RENAME_EXCHANGE)
import ctypes, os, sys, time
libc = ctypes.CDLL(None, use_errno=True)
w, a, b = sys.argv[1:4]
end = time.time() + 20
while time.time() < end:
    try:
        if os.listdir(w):
            r = libc.renameat2(-100, a.encode(), -100, b.encode(), 2)
            print("swapped rc=%d" % r); break
    except FileNotFoundError:
        pass
PY
mkdir -p "$T/victim"; ln -s "$T/victim" "$T/lnk"; head -c 200000000 /dev/zero | tr '\0' A >"$T/big"
mkdir -p .git/bitward-tmp; rm -f .git/bitward-tmp/*
python3 -I "$T/swap.py" "$T/repo/.git/bitward-tmp" "$T/repo/out" "$T/lnk" >"$T/swap.out" 2>&1 & sw=$!
sleep 0.2; python3 -I -B "$R/lib/bw_common.py" file-write --root "$T/repo" --out "$T/repo/out/fw5race.txt" <"$T/big" >"$T/race.out" 2>&1; wait $sw
ok "control: the swapper fired during the write" grep -q 'swapped rc=0' "$T/swap.out"
ok "nothing landed in the symlink's target directory" test ! -e "$T/victim/fw5race.txt"
rm -f "$T/big"; if [[ -L out ]]; then rm -f out && mv "$T/lnk" out; else rm -f "$T/lnk"; fi; rm -rf "$T/victim"
echo "-- stale temp files are swept"
mkdir -p .git/bitward-tmp; chmod 700 .git/bitward-tmp
printf SECRETLEFT >.git/bitward-tmp/0123456789abcdef; touch -d '1 hour ago' .git/bitward-tmp/0123456789abcdef   # a writer killed -9 left this
printf SECRETFRESH >.git/bitward-tmp/fedcba9876543210                                                           # a live writer's temp
printf KEEP >.git/bitward-tmp/not-ours; touch -d '1 hour ago' .git/bitward-tmp/not-ours
chk write-triggers-sweep 0 "$R/bin/bw-file" dummy-api password --out out/sweep.txt
ok "old orphan removed" test ! -e .git/bitward-tmp/0123456789abcdef
ok "recent temp (maybe a concurrent writer's) kept" test -e .git/bitward-tmp/fedcba9876543210
ok "unrecognised name kept" test -e .git/bitward-tmp/not-ours
rm -f .git/bitward-tmp/fedcba9876543210 .git/bitward-tmp/not-ours
echo "-- --root is mandatory and bw-file passes the approved root"
chk root-required 2 python3 -I -B "$R/lib/bw_common.py" file-write --out out/noroot.txt; ok "nothing written without --root" test ! -e out/noroot.txt
ok "bin/bw-file and bin/bw-env-set pass --root" bash -c 'test "$(grep -c -- "--root \"\$BWC_APPROVED_ROOT\"" "$1")" -ge 3 && grep -q -- "--root \"\$BWC_APPROVED_ROOT\"" "$2"' _ "$R/bin/bw-file" "$R/bin/bw-env-set"
if [[ -d /mnt/c/Users/Public ]]; then   # own root on the drive, so that containment cannot be what refuses
  chk windows-drive-own-root 5 python3 -I -B "$R/lib/bw_common.py" file-write --root /mnt/c/Users/Public --out /mnt/c/Users/Public/bitward-never.txt --dry; has "Windows-mounted"
  ok "nothing on /mnt/c" test ! -e /mnt/c/Users/Public/bitward-never.txt
fi
echo "-- the rest of the write-target attack list"
chk not-ignored-via-dotdot 5 "$R/bin/bw-file" dummy-api password --out out/../plain2.txt; ok "nothing written (dotdot to a non-ignored name)" test ! -e plain2.txt
ln -s nowhere-at-all out/dangling; chk dangling-symlink 5 "$R/bin/bw-file" dummy-api password --out out/dangling --force; ok "dangling symlink target not created" test ! -e nowhere-at-all -a ! -e out/nowhere-at-all
echo hl >out/hl1; ln out/hl1 out/hl2; chk hardlink 5 "$R/bin/bw-file" dummy-api password --out out/hl2 --force; ok "hard-linked file unchanged" test "$(cat out/hl1)" = hl
mkfifo out/fifo; chk fifo 5 timeout 20 "$R/bin/bw-file" dummy-api password --out out/fifo --force
chk dir-target 5 "$R/bin/bw-file" dummy-api password --out out/real --force
chk dot 5 "$R/bin/bw-file" dummy-api password --out . --force
chk root-dir 5 "$R/bin/bw-file" dummy-api password --out / --force
for dev in /dev/null /dev/stdout /proc/self/fd/1 /proc/sys/kernel/hostname /etc/hostname; do chk "special-$dev" 5 "$R/bin/bw-file" dummy-api password --out "$dev" --force; done
chk space-in-name 0 "$R/bin/bw-file" dummy-api password --out "out/with space.txt"; ok "space name written" test -s "out/with space.txt"
chk dash-name 0 "$R/bin/bw-file" dummy-api password --out ./out/-dash; chk dash-option 2 "$R/bin/bw-file" dummy-api password --out -dash
for nm in ':(top)x' '*' '[.]env' ':(top).env' ':.env' '::.env'; do rm -f -- "$nm"; chk "pathspec-magic-$nm" 5 "$R/bin/bw-file" dummy-api password --out "$nm"; ok "nothing created for $nm" test ! -e "$nm"; done
chk glob-matches-ignore 0 "$R/bin/bw-file" dummy-api password --out .env2
chk empty-out 2 "$R/bin/bw-file" dummy-api password --out ''
cp .git/config "$T/gitconfig.orig"
chk git-config 5 "$R/bin/bw-file" dummy-api password --out .git/config --force; has "git directory"; ok ".git/config unchanged" cmp -s .git/config "$T/gitconfig.orig"
chk git-hook 5 "$R/bin/bw-file" dummy-api password --out .git/hooks/pre-commit; ok "no hook created" test ! -e .git/hooks/pre-commit
chk git-via-dotdot 5 "$R/bin/bw-file" dummy-api password --out out/../.git/zz; ok "nothing in .git" test ! -e .git/zz
git worktree add -q "$T/wt" -b bwt-wt >/dev/null 2>&1; chk git-worktree-dir 5 "$R/bin/bw-file" dummy-api password --out .git/worktrees/wt/zz; ok "nothing in .git/worktrees" test ! -e .git/worktrees/wt/zz
git worktree remove --force "$T/wt" >/dev/null 2>&1; git branch -D bwt-wt >/dev/null 2>&1
mkdir -p out/emptygit/.git; chk empty-dot-git-dir 5 "$R/bin/bw-file" dummy-api password --out out/emptygit/x; has "nested repository"; ok "nothing in the dir with an empty .git" test ! -e out/emptygit/x
echo t >out/trk; git add -f out/trk; chk tracked-ignored-force 5 "$R/bin/bw-file" dummy-api password --out out/trk --force; has "tracked"; ok "tracked file unchanged" test "$(cat out/trk)" = t
git -c user.name=t -c user.email=t@t commit -qm trk; rm out/trk; chk tracked-deleted-recreate 5 "$R/bin/bw-file" dummy-api password --out out/trk; ok "not recreated" test ! -e out/trk
git rm -q --cached out/trk 2>/dev/null; git -c user.name=t -c user.email=t@t commit -qm untrk
echo "-- a name starting with ':' is a file name, not pathspec magic: the git vet must be about the file that is written"
mkdir -p out/magic
for nm in ':.env' '::.env' ':(top).env' ':(icase).env' ':(glob).env' ':(literal).env' ':!.env' ':^.env' ':(attr:x).env' ':(exclude).env'; do
  rm -f -- "$nm"
  chk "env-set-$nm" 5 "$R/bin/bw-env-set" MAGIC dummy-api --file "$nm" --create; ok "env-set created nothing for $nm" test ! -e "$nm"
  rm -f -- "$nm"; chk "file-$nm" 5 "$R/bin/bw-file" dummy-api password --out "$nm"; ok "bw-file created nothing for $nm" test ! -e "$nm"
done
ok "git sees no file whose name starts with ':' in the work tree" bash -c '! git status --short --untracked-files=all | grep -q "^.. :"' 
printf 'PUBLIC=1\n' >':.env.prod'; git add -f -- './:.env.prod'; git -c user.name=t -c user.email=t@t commit -qm trk
chk tracked-magic-env-set 5 "$R/bin/bw-env-set" MAGIC dummy-api --file ':.env.prod'; has "tracked by git"; ok "tracked file unchanged (env-set)" test "$(cat ':.env.prod')" = PUBLIC=1
chk tracked-magic-file-force 5 "$R/bin/bw-file" dummy-api password --out ':.env.prod' --force; has "tracked by git"; ok "tracked file unchanged (bw-file --force)" test "$(cat ':.env.prod')" = PUBLIC=1
ok "git reports no modification" test -z "$(git status --short -- ':(literal):.env.prod')"
git rm -q --cached -- './:.env.prod'; git -c user.name=t -c user.email=t@t commit -qm untrk; rm -f -- ':.env.prod'
chk control-ignored-nested 0 "$R/bin/bw-file" dummy-api password --out out/magic/k; chk control-env-file 0 "$R/bin/bw-env-set" MAGIC dummy-api --file .env.magic --create
rm -rf out/magic .env.magic
# a repo approved inside another: the inner root confines writes, the outer repo is outside it
printf '%s\n' "$T/repo/sub" >>"$XDG_CONFIG_HOME/bitward/approved-repos"
chk inner-approved-root-confines 5 bash -c "cd $T/repo/sub && $R/bin/bw-file dummy-api password --out ../out/inner-escape.txt"; ok "nothing written to the outer repo" test ! -e out/inner-escape.txt
printf '%s\n' "$T/repo" >"$XDG_CONFIG_HOME/bitward/approved-repos"
# cwd reached through a symlink: the approved root is the physical path, targets resolve against it
ln -s "$T/repo" "$T/repolink"; chk cwd-via-symlink 0 bash -c "cd $T/repolink && $R/bin/bw-file dummy-api password --out out/viasym.txt"; ok "written inside the repo" test -s out/viasym.txt
chk cwd-via-symlink-escape 5 bash -c "cd $T/repolink && $R/bin/bw-file dummy-api password --out ../nogit/viasym.txt"; ok "nothing outside" test ! -e "$T/nogit/viasym.txt"
rm -f "$T/repolink" out/viasym.txt
ok "temp dir empty after all of it" bash -c 'test -z "$(ls -A .git/bitward-tmp 2>/dev/null)"'
# Consumer closes its end: must not hang (timeout 124 = hang).
ok "stderr pipe does not hang bw-file" bash -c 'timeout 30 "$0" dummy-api API_KEY --out out/pipe.txt --force 2>&1 | cat >/dev/null; test "${PIPESTATUS[0]}" -ne 124' "$R/bin/bw-file"
pkill -u "$UID" -f "ssh-agent -a $sock"; rm -f "$sock"
ok "stderr pipe does not hang bw-ssh-add (fresh agent start)" bash -c 'timeout 30 "$0" dummy-ssh --ttl 2m 2>&1 | cat >/dev/null; test "${PIPESTATUS[0]}" -ne 124' "$R/bin/bw-ssh-add"
# Key material never reaches stdout/stderr, argv or environ of any live process.
sed -n 2p "$T/k" | cut -c1-40 >"$T/frag"
ok "key body not in any process argv/environ" bash -c "! grep -lF -f '$T/frag' /proc/[0-9]*/cmdline /proc/[0-9]*/environ 2>/dev/null | grep -q ."
chk ssh-add-no-key-output 0 "$R/bin/bw-ssh-add" dummy-ssh; hasnot "OPENSSH PRIVATE"; ok "key body not in output" bash -c "! grep -qF -f '$T/frag' '$T/out'"
pkill -u "$UID" -f "ssh-agent -a $sock"
echo "-- stop our agent when ssh-add fails; CRLF key"
crlf=$(sed 's/$/\r/' "$T/k"); badkey=$'-----BEGIN OPENSSH PRIVATE KEY-----\ngarbage\n-----END OPENSSH PRIVATE KEY-----'
jq -c --arg k "$crlf" --arg b "$badkey" '. + [{"id":"dededede-dede-dede-dede-dededededede","name":"dummy-ssh-crlf","folderId":"f1","reprompt":0,"type":2,"login":null,"notes":$k,"fields":[]},{"id":"efefefef-efef-efef-efef-efefefefefef","name":"dummy-ssh-bad","folderId":"f1","reprompt":0,"type":2,"login":null,"notes":$b,"fields":[]}]' "$STUB_DIR/items.json" >"$T/i3" && mv "$T/i3" "$STUB_DIR/items.json"
pkill -u "$UID" -f "ssh-agent -a $sock"; rm -f "$sock"; sleep 0.3
chk ssh-add-bad-key 70 "$R/bin/bw-ssh-add" dummy-ssh-bad; has "ssh-add failed"
ok "the agent we started is stopped after the failure" test "$(pgrep -u "$UID" -fc "ssh-agent -a $sock")" = 0
ok "and its socket is gone" test ! -e "$sock"
chk ssh-add-before-bad 0 "$R/bin/bw-ssh-add" dummy-ssh
chk ssh-add-bad-key-existing-agent 70 "$R/bin/bw-ssh-add" dummy-ssh-bad
nag=$(pgrep -u "$UID" -fc "ssh-agent -a $sock")
ok "a pre-existing agent (other keys) is left alone" bash -c "[[ $nag == 1 ]] && SSH_AUTH_SOCK='$sock' ssh-add -l | grep -q dummy-throwaway"
pkill -u "$UID" -f "ssh-agent -a $sock"; rm -f "$sock"; sleep 0.3
chk ssh-add-crlf 0 "$R/bin/bw-ssh-add" dummy-ssh-crlf
ok "CRLF key loaded" bash -c "SSH_AUTH_SOCK='$sock' ssh-add -l | grep -q dummy-throwaway"
echo "-- bw-lock removes the toolkit agent and its keys"
chk ssh-add-before-lock 0 "$R/bin/bw-ssh-add" dummy-ssh --ttl 1h
ok "key is loaded before lock" bash -c "SSH_AUTH_SOCK='$sock' ssh-add -l | grep -q dummy-throwaway"
chk lock-with-agent 0 "$R/bin/bw-lock"
sleep 0.3
ok "lock stopped the ssh-agent" test "$(pgrep -u "$UID" -fc "ssh-agent -a $sock")" = 0
ok "lock removed the agent socket" test ! -e "$sock"
chk lock-without-agent 0 "$R/bin/bw-lock"
pkill -u "$UID" -f "ssh-agent -a $sock"
stub_down
