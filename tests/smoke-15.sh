#!/usr/bin/env bash
# Smoke: bw-status shows the covering approved root; bw-suggest uses the map rows of the covering root. Stub sandbox only. Dummy values only.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_ROOT; touch "$STUB_DIR/loggedin"
cp "$STUB_HERE/items-search.json" "$STUB_DIR/items.json"
AP=$XDG_CONFIG_HOME/bitward/approved-repos
A1=a1b2c3d4-0001-4000-8000-000000000001
# a copy of the tree carries the fixture map (the map path is a constant of the lib directory)
MT=$T/mapt; mkdir -p "$MT"; cp -r "$R/bin" "$R/lib" "$MT/"
printf 'dev/par\tPAR_VAR\tapi\t%s\tuse\thigh\ndev\tABOVE_VAR\tapi\t%s\tuse\thigh\n' $A1 $A1 >"$MT/lib/bw-suggest-map.tsv"    # ABOVE_VAR: a row for ~/dev, a directory above every approved tree except the plain ~/dev line
for d in par other; do mkdir -p "$HOME/dev/$d"; ( cd "$HOME/dev/$d" && git init -q ); done
P=$(cd "$HOME/dev/par" && pwd -P); printf '%s\n' "$P" >>"$AP"
printf '%s\n' "$(cd "$HOME/dev/other" && pwd -P)" >>"$AP"
git_() { git -c user.name=t -c user.email=t@t "$@"; }
git_ -C "$P" commit -q --allow-empty -m init
git_ -C "$P" worktree add -q -b wt-x "$P/.claude/worktrees/x"        # a real worktree: its .git is a file
W=$(cd "$P/.claude/worktrees/x" && pwd -P)
ok "setup: the worktree has a .git file" test -f "$W/.git"
inrepo() { local d=$1; shift; ( cd "$d" && "$@" ); }

chk status-worktree 0 inrepo "$W" "$MT/bin/bw-status"
ok "status shows via: the worktree line names the approved parent" grep -qxF "repo: $W approved (via $P)" "$T/out"
chk status-parent 0 inrepo "$P" "$MT/bin/bw-status"
ok "status shows via: the parent itself has no via" grep -qxF "repo: $P approved" "$T/out"
chk status-sandbox-repo 0 "$MT/bin/bw-status"
ok "status shows via: an approved repo with its own approval has no via" bash -c "grep -q '^repo: .* approved\$' '$T/out' && ! grep -q via '$T/out'"

chk suggest-worktree 0 inrepo "$W" "$MT/bin/bw-suggest"
ok "suggest uses parent rows: the worktree gets the parent's row" grep -qP "^@map\tPAR_VAR\tapi\t$A1\tclaude\ttrue\tuse\thigh\tAlpha Portal\$" "$T/out"
ok "suggest stays inside the approved tree: no row keyed to ~/dev (above the approved repo) for the worktree" bash -c "! grep -q ABOVE_VAR '$T/out'"
chk suggest-other 6 inrepo "$HOME/dev/other" "$MT/bin/bw-suggest"
ok "suggest uses parent rows: an unrelated approved repo does not get them" bash -c "! grep -q PAR_VAR '$T/out'"
chk suggest-parent 0 inrepo "$P" "$MT/bin/bw-suggest"
ok "suggest rows not doubled: from the parent each row is printed once" test "$(grep -c '^@map' "$T/out")" = 1
chk suggest-worktree-json 0 inrepo "$W" "$MT/bin/bw-suggest" --format json
ok "suggest rows not doubled: json from the worktree has one map object" jq -e '[.[]|select(.source=="map")]|length==1' "$T/out"

echo "-- (a) a plain approved ~/dev line, no line for the parent repo or the worktree"
D=$(cd "$HOME/dev" && pwd -P); printf '%s\n' "$D" >"$AP"
chk suggest-plain-line-worktree 0 inrepo "$W" "$MT/bin/bw-suggest"
ok "plain line: the worktree gets the parent repo's row exactly once" test "$(grep -cP "^@map\tPAR_VAR\t" "$T/out")" = 1
ok "plain line control: the ~/dev row is printed once (the line is ~/dev itself)" test "$(grep -cP "^@map\tABOVE_VAR\t" "$T/out")" = 1
chk suggest-plain-line-worktree-json 0 inrepo "$W" "$MT/bin/bw-suggest" --format json
ok "plain line: json has one map object for the parent row" jq -e '[.[]|select(.source=="map" and .var=="PAR_VAR")]|length==1' "$T/out"
chk suggest-plain-line-other 0 inrepo "$HOME/dev/other" "$MT/bin/bw-suggest"
ok "plain line: an unrelated repo under the same line gets no PAR_VAR row" bash -c "! grep -q PAR_VAR '$T/out'"
chk status-plain-line-worktree 0 inrepo "$W" "$MT/bin/bw-status"
ok "plain line: status shows the covering line for the real worktree" grep -qxF "repo: $W approved (via $D)" "$T/out"

echo "-- (b) the worktree's own line next to the parent repo's line"
printf '%s\n%s\n' "$P" "$W" >"$AP"
chk suggest-own-line-worktree 0 inrepo "$W" "$MT/bin/bw-suggest"
ok "own line: the worktree still gets the parent repo's row exactly once" test "$(grep -cP "^@map\tPAR_VAR\t" "$T/out")" = 1
ok "own line: no row keyed to ~/dev (above the approved lines)" bash -c "! grep -q ABOVE_VAR '$T/out'"
chk status-own-line-worktree 0 inrepo "$W" "$MT/bin/bw-status"
ok "own line: status shows the exact line, no via" grep -qxF "repo: $W approved" "$T/out"
stub_down
[[ -z ${STUB_FAILED:-} ]]
