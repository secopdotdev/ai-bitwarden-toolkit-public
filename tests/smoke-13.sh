#!/usr/bin/env bash
# Smoke: an approval covers the approved directory and everything below it (bwc_cover_root), stub sandbox only. Dummy values only.
# The gate command is bw-suggest: exit 5 when the cwd's repo is not approved. Past the gate a repo without hints exits 6
# ("no hints"), which the `gate` wrapper below reports as 0 (approved); any other code passes through unchanged.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_ROOT; touch "$STUB_DIR/loggedin"
AP=$XDG_CONFIG_HOME/bitward/approved-repos
GATE=$T/gate.sh
printf '#!/usr/bin/env bash\ncd "$1" || exit 99\n"${GATE_BIN:-%s/bin/bw-suggest}" >/dev/null 2>&1; rc=$?\ncase $rc in 0|6) exit 0 ;; *) exit $rc ;; esac\n' "$R" >"$GATE"; chmod +x "$GATE"
COVER=$T/cover.sh   # prints bwc_cover_root's output and rc for a directory ($2 = approve instead: bwc_approved's rc)
printf '#!/usr/bin/env -S bash -p\nsource "%s/lib/bw-common.sh"\ncd "$1" || exit 99\nif [[ ${2:-} == approved ]]; then bwc_approved; echo "rc=$?"; exit 0; fi\no=$(bwc_cover_root); r=$?; echo "out=[$o] rc=$r"\n' "$R" >"$COVER"; chmod +x "$COVER"
git_() { git -c user.name=t -c user.email=t@t "$@"; }
mkrepo() { mkdir -p "$1"; ( cd "$1" && git init -q && printf 'x\n' >f && git add f && git_ commit -qm init ); }
approve() { : >"$AP"; local p; for p in "$@"; do printf '%s\n' "$p" >>"$AP"; done; }    # exact lines, no sorting, blanks kept

B=$(mkdir -p "$T/c" && cd "$T/c" && pwd -P)
A=$B/repo; mkrepo "$A"
mkdir -p "$A/sub/deep"
git_ -C "$A" worktree add -q -b wt-in "$A/.claude/worktrees/x"
mkdir -p "$A/vendor"; mkrepo "$A/vendor/inner"
mkrepo "$B/repo2"
git_ -C "$A" worktree add -q -b wt-out "$B/awt"
mkrepo "$B/other"; git_ -C "$B/other" worktree add -q -b wt-o "$B/other-wt"
mkdir -p "$B/plain"; ln -s "$B/repo2" "$A/link-repo"; ln -s "$B/plain" "$A/link-plain"
mkdir -p "$B/forged"; printf 'gitdir: %s/.git/worktrees/x\n' "$A" >"$B/forged/.git"

approve "$A"
chk "control: the approved repo itself passes" 0 "$GATE" "$A"
chk "control: an unapproved repo is refused (5)" 5 "$GATE" "$B/other"
chk "subdir covered" 0 "$GATE" "$A/sub/deep"
chk "worktree inside covered" 0 "$GATE" "$A/.claude/worktrees/x"
chk "nested repo covered" 0 "$GATE" "$A/vendor/inner"
chk "name-prefix sibling refused" 5 "$GATE" "$B/repo2"
chk "outside worktree refused (a worktree of the approved repo placed outside it)" 5 "$GATE" "$B/awt"
chk "outside worktree refused (a worktree of an unapproved repo)" 5 "$GATE" "$B/other-wt"
chk "symlink out refused (link to a repo)" 5 "$GATE" "$A/link-repo"
chk "symlink out refused (link to a plain directory)" 5 "$GATE" "$A/link-plain"
chk "forged gitdir refused" 5 "$GATE" "$B/forged"

echo "-- mutant: name-prefix comparison without the boundary"
mkdir -p "$T/mut1"; cp -r "$R/bin" "$R/lib" "$T/mut1/"
sed -i 's|"\$a"/\*|"$a"*|g' "$T/mut1/lib/bw-common.sh"
ok "mutant 1 differs from the tree" bash -c "! cmp -s '$R/lib/bw-common.sh' '$T/mut1/lib/bw-common.sh' && grep -qF '\"\$a\"*' '$T/mut1/lib/bw-common.sh'"
GATE_BIN=$T/mut1/bin/bw-suggest chk "mutant 1: the sibling repo2 is covered (the name-prefix check FAILS on it)" 0 "$GATE" "$B/repo2"
GATE_BIN=$T/mut1/bin/bw-suggest chk "mutant 1 control: a real subdirectory is still covered" 0 "$GATE" "$A/sub"

echo "-- plain parent"
P=$B/pp; mkdir -p "$P/dir"; mkrepo "$P/r1"; mkrepo "$P/dir/r2"; git_ -C "$P/r1" worktree add -q -b wt-p "$P/w1"
approve "$P"
chk "plain parent covers repos: the parent itself (no .git)" 0 "$GATE" "$P"
chk "plain parent covers repos: r1" 0 "$GATE" "$P/r1"
chk "plain parent covers repos: r2 two levels down" 0 "$GATE" "$P/dir/r2"
chk "plain parent covers repos: a worktree" 0 "$GATE" "$P/w1"
chk "plain parent: the name-prefix sibling of the parent is refused" 5 "$GATE" "$(mkdir -p "$B/pp2/r" && cd "$B/pp2/r" && git init -q && pwd -P)"
chk "plain parent: an unrelated repo is refused" 5 "$GATE" "$B/other"

echo "-- blanket lines never cover"
HP=$(cd "$HOME" && pwd -P)
mkrepo "$HP/proj"; mkrepo "$B/anc"; mkdir -p "$HP/plaindir"
approve "/" "$HP" "$T" "" "relative/path" "$B/anc/.." "$T/c/nonexistent-root"
chk "blanket: nothing below / ... a repo under the sandbox is refused" 5 "$GATE" "$B/other"
chk "blanket: a repo under \$HOME is refused" 5 "$GATE" "$HP/proj"
chk "blanket: \$HOME itself (a plain directory) is refused" 5 "$GATE" "$HP"
chk "blanket: a plain directory under \$HOME is refused" 5 "$GATE" "$HP/plaindir"
chk "blanket: a repo under an ancestor of \$HOME is refused" 5 "$GATE" "$B/repo"
chk "blanket: a repo under an ancestor, via the empty line, is refused" 5 "$GATE" "$B/anc"
chk "blanket: / itself is refused (a line / never covers the root directory)" 5 "$GATE" /
mkdir -p "$T/mut2"; cp -r "$R/bin" "$R/lib" "$T/mut2/"
cp "$R/lib/bw-common.sh" "$T/mut2/lib/bw-common.sh.orig"
python3 -I - "$T/mut2/lib/bw-common.sh" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
m = re.search(r'^bwc_cover_root\(\).*?^}\n', s, re.S | re.M)
body = m.group(0)
out = [l for l in body.split('\n') if 'never-cover' not in l]
open(p, 'w').write(s.replace(body, '\n'.join(out)))
PY
ok "mutant 2 (never-covering rule removed) differs from the tree" bash -c "! cmp -s '$R/lib/bw-common.sh' '$T/mut2/lib/bw-common.sh'"
GATE_BIN=$T/mut2/bin/bw-suggest chk "mutant 2: a repo under \$HOME is covered (the blanket check FAILS on it)" 0 "$GATE" "$HP/proj"
GATE_BIN=$T/mut2/bin/bw-suggest chk "mutant 2: a repo under an ancestor of \$HOME is covered" 0 "$GATE" "$B/repo"
approve "$A/" "$A/./sub" "$B/repo2/.."
chk "odd lines (trailing slash, dot, dot-dot) match no physical root" 5 "$GATE" "$B/other"
chk "odd lines: the repo the trailing-slash line names is refused" 5 "$GATE" "$A"
chk "odd lines: the subdirectory the dot line names is refused" 5 "$GATE" "$A/sub"
approve "$B/gone"; chk "vanished approved root: nothing covered" 5 "$GATE" "$A"

echo "-- symlinked HOME: the physical home and its parent never cover"
LH=$T/lh; ln -s "$HP" "$LH"
approve "$HP" "$(dirname "$HP")"
HOME=$LH chk "symlinked HOME: the physical home line does not cover a repo below it" 5 "$GATE" "$HP/proj"
HOME=$LH chk "symlinked HOME: the physical home line does not cover the home itself" 5 "$GATE" "$HP"
HOME=$LH chk "symlinked HOME: the physical parent line does not cover a repo below it" 5 "$GATE" "$B/anc"
approve "$A"
HOME=$LH chk "symlinked HOME control: an ordinary line still covers (the symlinked HOME reaches the gate)" 0 "$GATE" "$A/sub"

echo "-- longest prefix and exact match, status of the library function"
approve "$B" "$A" "$A/sub"
chk "several covering lines: still approved" 0 "$GATE" "$A/sub/deep"
chk "bwc_cover_root prints the exact match when there is one" 0 "$COVER" "$A/sub"; has "out=[$A] rc=0"
approve "$B" "$A/sub" "$A/vendor" "$A/vendor/in"
chk "bwc_cover_root prints the longest covering prefix (not a name-prefix line)" 0 "$COVER" "$A/vendor/inner"; has "out=[$A/vendor] rc=0"
approve "$B"
chk "bwc_cover_root prints the covering parent for a nested repo" 0 "$COVER" "$A/vendor/inner"; has "out=[$B] rc=0"
approve "$A"
chk "bwc_cover_root returns 1 and prints nothing when nothing covers" 0 "$COVER" "$B/other"; has "out=[] rc=1"
chk "bwc_approved agrees: covered gives rc 0" 0 "$COVER" "$A/sub" approved; has "rc=0"
chk "bwc_approved agrees: not covered gives rc 1" 0 "$COVER" "$B/other" approved; has "rc=1"
approve "$B"

echo "-- revoke uncovers"
RA=$T/ra; mkdir -p "$RA"; cp -r "$R/bin" "$R/lib" "$RA/"
printf '\nbwc_win_confirm() { local a=""; IFS= read -r a </dev/tty || return 1; [[ $a == y || $a == Y ]]; }\n' >>"$RA/lib/bw-common.sh"
approve "$A"
chk "revoke control: the worktree is covered before the revoke" 0 "$GATE" "$A/.claude/worktrees/x"
STUB_IN=$'y\n' chk "revoke the parent (the stub confirms)" 0 script -qec "cd $A && $RA/bin/bw-approve revoke" /dev/null
ok "the parent line is gone" bash -c "! grep -qxF '$A' '$AP'"
chk "revoke uncovers: the worktree is refused" 5 "$GATE" "$A/.claude/worktrees/x"
chk "revoke uncovers: a subdirectory is refused" 5 "$GATE" "$A/sub"

stub_down
