#!/usr/bin/env bash
# Smoke: bw-approve limits (refuses /, $HOME and any ancestor of $HOME; any other directory approvable; the dialog says the
# approval covers everything below; revoke removes only the named line), stub sandbox only. Dummy values only.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up; R=$STUB_ROOT
AP=$XDG_CONFIG_HOME/bitward/approved-repos
# bw-approve's confirmation is a Windows dialog (bwc_win_confirm). The checks drive it through a copy of the tree whose confirm
# records the message it was given, then reads y/n from the terminal (the sandbox has no Windows).
mkcopy() { # DIR: a copy of the tree whose bwc_win_confirm logs its message to $T/confirm.msg
  mkdir -p "$1"; cp -r "$R/bin" "$R/lib" "$1/"
  printf '\nbwc_win_confirm() { local a=""; printf %%s "$1" >>"%s/confirm.msg"; printf x >>"%s/confirm.log"; IFS= read -r a </dev/tty || return 1; [[ $a == y || $a == Y ]]; }\n' "$T" "$T" >>"$1/lib/bw-common.sh"
}
RA=$T/ra; mkcopy "$RA"
approve() { STUB_IN=$'y\n' chk "$1" "$2" script -qec "cd '$3' && $4/bin/bw-approve add" /dev/null; }   # DESC WANT_RC DIR TREE

echo "-- approve refuses blanket"
HOME_P=$(cd "$HOME" && pwd -P); ANC=$(dirname "$HOME_P")
[[ $ANC == "$T" ]] || { echo "FAIL sandbox layout: the parent of \$HOME is not \$T"; STUB_FAILED=1; }
rm -f "$AP"; : >"$T/confirm.log"
approve "approve refuses blanket: / (exit 5)" 5 / "$RA"; has "refused by policy"
approve "approve refuses blanket: the sandbox HOME (exit 5)" 5 "$HOME_P" "$RA"; has "refused by policy"
approve "approve refuses blanket: an ancestor of HOME (exit 5)" 5 "$ANC" "$RA"; has "refused by policy"
mkdir -p "$HOME_P/sub"
ln -s "$ANC" "$T/lnk-anc"; STUB_IN=$'y\n' chk "approve refuses blanket: through a symlink to the ancestor (exit 5)" 5 script -qec "cd '$T/lnk-anc' && $RA/bin/bw-approve add" /dev/null
ok "approve refuses blanket: no Windows dialog was shown for any refusal" test ! -s "$T/confirm.log"
ok "approve refuses blanket: nothing was written to approved-repos" test ! -e "$AP"
# control: a directory below HOME is not a blanket directory
approve "control: a directory below HOME is approved" 0 "$HOME_P/sub" "$RA"
ok "control: approved-repos holds exactly that directory" test "$(cat "$AP")" = "$HOME_P/sub"

# mutant: the same tree without the ancestor refusal must let the ancestor through (the exit-5 check above FAILS on it)
MU=$T/mut; mkcopy "$MU"
sed -i 's| \&\& \$HOME_P != "\$root"/\*||' "$MU/bin/bw-approve"
ok "mutant differs from the tree" bash -c "! cmp -s '$R/bin/bw-approve' '$MU/bin/bw-approve'"
rm -f "$AP"
STUB_IN=$'y\n' chk "mutant (no ancestor refusal) approves the ancestor, so the exit-5 check fails on it" 0 script -qec "cd '$ANC' && $MU/bin/bw-approve add" /dev/null
rm -f "$AP"

echo "-- plain dir approvable"
PL=$T/plain; mkdir -p "$PL/deep/proj/.git"
rm -f "$AP"; : >"$T/confirm.msg"
approve "plain dir approvable: a directory with no .git holding a repo below it (exit 0)" 0 "$PL" "$RA"; has "add: $PL"
ok "plain dir approvable: approved-repos holds exactly that directory" test "$(cat "$AP")" = "$PL"
ok "plain dir approvable: the file is one line" test "$(wc -l <"$AP")" = 1

echo "-- dialog warns below"
ok "dialog warns below: the add dialog says everything below" grep -qF "everything below" "$T/confirm.msg"
ok "dialog warns below: it names the directory" grep -qF "$PL" "$T/confirm.msg"
DLG="add this directory for the agent? The approval covers this directory and everything below it (subfolders, nested repos, worktrees inside). Do not approve a shared or very broad directory such as /tmp or /mnt."
ok "dialog text is exact: the question, the shared-directory sentence, a blank line, the path" test "$(cat "$T/confirm.msg"; printf x)" = "$DLG"$'\n\n'"$PL"x
ok "dialog warns below: it names subfolders, nested repos and worktrees" bash -c "grep -qF subfolders '$T/confirm.msg' && grep -qF 'nested repos' '$T/confirm.msg' && grep -qF worktrees '$T/confirm.msg'"
ok "the docstring says the same" bash -c "grep '^#: ' '$R/bin/bw-approve' | grep -qF 'everything below'"
ok "the docstring names the refusal of ancestors of HOME" bash -c "grep '^#: ' '$R/bin/bw-approve' | grep -qF 'ancestor'"

echo "-- revoke named only"
rm -f "$AP"; mkdir -p "$PL/deep/proj/inner"
approve "revoke named only: approve the parent" 0 "$PL" "$RA"
approve "revoke named only: approve the nested directory" 0 "$PL/deep" "$RA"
ok "revoke named only: both lines are present" test "$(cat "$AP")" = "$(printf '%s\n%s\n' "$PL" "$PL/deep")"
: >"$T/confirm.msg"
STUB_IN=$'y\n' chk "revoke named only: revoke the parent (exit 0)" 0 script -qec "cd '$PL' && $RA/bin/bw-approve revoke" /dev/null
ok "revoke named only: the parent line is gone" bash -c "! grep -qxF '$PL' '$AP'"
ok "revoke named only: the nested line stays" grep -qxF "$PL/deep" "$AP"
ok "revoke named only: nothing else changed" test "$(cat "$AP")" = "$PL/deep"


echo "-- revoke inside a covered directory"
CV=$T/cv; mkdir -p "$CV/plain"; mkdir -p "$CV/vend" && ( cd "$CV/vend" && git init -q )
printf '%s\n' "$CV" >"$AP"; : >"$T/confirm.log"
STUB_IN=$'y\n' chk "revoke from a repo covered only by a parent line: exit 6" 6 script -qec "cd '$CV/vend' && $RA/bin/bw-approve revoke" /dev/null
has "no approval line for $CV/vend; covered by $CV, revoke that line to uncover it"
ok "revoke without a line: no Windows dialog was shown" test ! -s "$T/confirm.log"
ok "revoke without a line: approved-repos is unchanged" test "$(cat "$AP")" = "$CV"
STUB_IN=$'y\n' chk "revoke with no line and nothing covering: exit 6" 6 script -qec "cd '$T/unappr' && $RA/bin/bw-approve revoke" /dev/null
has "no approval line for $T/unappr"; hasnot "covered by"
printf '%s\n%s\n' "$CV" "$CV/vend" >"$AP"
STUB_IN=$'y\n' chk "revoke a nested line while the parent still covers: exit 0" 0 script -qec "cd '$CV/vend' && $RA/bin/bw-approve revoke" /dev/null
has "revoke: $CV/vend"; has "still covered by $CV"
ok "revoke nested: only the nested line is gone" test "$(cat "$AP")" = "$CV"
printf '%s\n' "$CV/vend" >"$AP"
STUB_IN=$'y\n' chk "revoke the only line: exit 0 and no warning" 0 script -qec "cd '$CV/vend' && $RA/bin/bw-approve revoke" /dev/null
hasnot "still covered"

echo "-- revoke accepts a stale ancestor line"
printf '%s\n%s\n' "$ANC" "$HOME_P" >"$AP"; : >"$T/confirm.log"
STUB_IN=$'y\n' chk "revoke a stale ancestor-of-HOME line (exit 0)" 0 script -qec "cd '$ANC' && $RA/bin/bw-approve revoke" /dev/null
ok "stale ancestor line: gone, the other line stays" test "$(cat "$AP")" = "$HOME_P"
STUB_IN=$'y\n' chk "revoke an exact \$HOME line named by DIR (exit 0)" 0 script -qec "cd '$T/unappr' && $RA/bin/bw-approve revoke '$HOME_P'" /dev/null
ok "stale HOME line: gone" test ! -s "$AP"
ok "stale lines: the dialog was shown for both" test "$(wc -c <"$T/confirm.log")" = 2

echo "-- list marks"
printf '%s\n' "$CV" "$T/unappr" >"$AP"
chk "list from a covered repo" 0 bash -c "cd '$CV/vend' && '$R/bin/bw-approve' list"
ok "list marks the covering line" grep -qxF "$CV  (covers current)  (plain: covers all below)" "$T/out"
ok "list marks a plain line" grep -qxF "$T/unappr  (plain: covers all below)" "$T/out"
printf '%s\n' "$CV" "$CV/vend" >"$AP"
chk "list from a repo with its own line" 0 bash -c "cd '$CV/vend' && '$R/bin/bw-approve' list"
ok "list marks the exact line current and a repo line carries no plain mark" grep -qxF "$CV/vend  (current)" "$T/out"
ok "list: the parent is not marked as covering when the exact line exists" grep -qxF "$CV  (plain: covers all below)" "$T/out"

printf '%s\n' "$CV" "/" "$HOME_P" "$ANC" "$T/gone-dir" "relative/dir" >"$AP"
chk "list with lines that never cover" 0 bash -c "cd '$CV/vend' && '$R/bin/bw-approve' list"
ok "list: / never covers" grep -qxF "/  (never covers)" "$T/out"
ok "list: \$HOME never covers (and is not called plain)" grep -qxF "$HOME_P  (never covers)" "$T/out"
ok "list: an ancestor of \$HOME never covers" grep -qxF "$ANC  (never covers)" "$T/out"
ok "list: a relative line never covers" grep -qxF "relative/dir  (never covers)" "$T/out"
ok "list: a vanished directory is missing, not plain" grep -qxF "$T/gone-dir  (missing)" "$T/out"
ok "list: a real plain covering line is still marked" grep -qxF "$CV  (covers current)  (plain: covers all below)" "$T/out"

printf '%s\n' "$T/gone/box" >"$AP"
chk "list with a vanished path ending in x" 0 bash -c "cd '$CV/vend' && '$R/bin/bw-approve' list"
ok "list: a vanished directory whose path ends in x is missing, not never covers" grep -qxF "$T/gone/box  (missing)" "$T/out"

echo "-- list marks spellings that never cover; control characters are not printed raw"
mkdir -p "$CV/sym-target"; ln -s "$CV/sym-target" "$T/sym-line"; ln -s "$CV" "$T/sym-parent"
printf '%s\n' "$CV/" "$T//cv" "$CV/./vend" "$CV/plain/.." "$T/sym-line" "$T/sym-parent/plain" "$T/gone-dir/" "$CV/plain" >"$AP"
chk "list with non-canonical spellings" 0 bash -c "cd '$CV/vend' && '$R/bin/bw-approve' list"
for l in "$CV/" "$T//cv" "$CV/./vend" "$CV/plain/.." "$T/sym-line" "$T/sym-parent/plain" "$T/gone-dir/"; do
  ok "list: never covers: ${l#"$T"}" grep -qxF "$l  (never covers)" "$T/out"
done
ok "list: the canonical spelling of a plain directory is not marked never covers" grep -qxF "$CV/plain  (plain: covers all below)" "$T/out"
# control: the coverage rule really skips every marked line
printf '%s\n' "$CV/" "$T//cv" "$CV/./vend" "$T/sym-parent" >"$AP"
chk "control: none of those spellings covers the repo" 0 bash -c "cd '$CV/vend' && '$R/bin/bw-status'"; has "not-approved"
CTL=$T/$'ctl\e[31m\tx\rz'; mkdir -p "$CTL"
printf '%s\n' "$CTL" >"$AP"
chk "list with control characters in a line" 0 "$R/bin/bw-approve" list; has 'ctl\E[31m\tx\rz'
ok "list: no raw control character in the output" bash -c '! LC_ALL=C grep -q "[[:cntrl:]]" "$1"' _ "$T/out"

echo "-- symlinked HOME"
LH=$T/lh; ln -s "$HOME_P" "$LH"; rm -f "$AP"; : >"$T/confirm.log"
STUB_IN=$'y\n' HOME=$LH chk "symlinked HOME: add of the physical home is refused (exit 5)" 5 script -qec "cd '$HOME_P' && $RA/bin/bw-approve add" /dev/null
STUB_IN=$'y\n' HOME=$LH chk "symlinked HOME: add through the symlink is refused (exit 5)" 5 script -qec "cd '$LH' && $RA/bin/bw-approve add" /dev/null
ok "symlinked HOME: no dialog and nothing written" bash -c "test ! -s '$T/confirm.log' && test ! -e '$AP'"

stub_down
