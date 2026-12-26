#!/usr/bin/env bash
# Smoke: with a parent approval covering a nested repo or worktree, bw-env-set and bw-file write only inside the cwd's own
# repo root and refuse a target aimed at the approved parent's root. Stub sandbox only. Dummy values only.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_TK; touch "$STUB_DIR/loggedin"
git_() { git -c user.name=t -c user.email=t@t "$@"; }
P=$(cd "$T/repo" && pwd -P)       # the approved parent (stub_up approved exactly this directory)
# the parent ignores the same names, so a refusal below comes from the root confinement, not from the ignore rule
printf '.env*\nout/\nf\n' >"$P/.gitignore"; git_ -C "$P" commit -qam "ignore f"
N=$P/vendor/inner; mkdir -p "$N"; ( cd "$N" && git init -q && printf '.env*\nf\nout/\n' >.gitignore && git add .gitignore && git_ commit -qm init )
W=$P/.claude/worktrees/x; git_ -C "$P" worktree add -q -b wt-x "$W"
cat "$XDG_CONFIG_HOME/bitward/approved-repos" | grep -qxF "$P" || { echo "FAIL setup: parent not the approval line"; STUB_FAILED=1; }
ok "setup: the nested repo and the worktree are below the approved parent and are not approved themselves" bash -c "! grep -qxF '$N' '$XDG_CONFIG_HOME/bitward/approved-repos' && ! grep -qxF '$W' '$XDG_CONFIG_HOME/bitward/approved-repos' && test -e '$N/.git' && test -f '$W/.git'"

# run one case set from a cwd with the given tree ($1 = tree root, $2 = cwd, $3 = label)
cases() {
  local tree=$1 cwd=$2 l=$3
  rm -f "$P/.env" "$P/f"
  chk "$l: env write into own root (control)" 0 bash -c "cd '$cwd' && '$tree/bin/bw-env-set' KEY1 dummy-api --file '$cwd/.env' --create"
  ok "$l: control created the .env in the own root" test -f "$cwd/.env"
  chk "$l: env write aimed at the approved parent's root" 5 bash -c "cd '$cwd' && '$tree/bin/bw-env-set' KEY1 dummy-api --file '$P/.env' --create"; has "outside the approved repository"
  ok "$l: env refusal created nothing in the parent" test ! -e "$P/.env"
  chk "$l: file write into own root (control)" 0 bash -c "cd '$cwd' && '$tree/bin/bw-file' dummy-api password --out '$cwd/f'"
  ok "$l: control created the file in the own root" test -f "$cwd/f"
  chk "$l: file write aimed at the approved parent's root" 5 bash -c "cd '$cwd' && '$tree/bin/bw-file' dummy-api password --out '$P/f'"; has "outside the approved repository"
  ok "$l: file refusal created nothing in the parent" test ! -e "$P/f"
}
cases "$R" "$N" "nested repo"
cases "$R" "$W" "worktree"

# mutant: confinement root widened to the covering root (bwc_cover_root); the refusal checks must FAIL on it
M=$T/tk/mut; mkdir -p "$M"; cp -r "$R/bin" "$R/lib" "$M/"     # under $T/tk so the copy finds the sibling importer
sed -i '/^bwc_root_exact()/,/^}/c\bwc_root_exact() { BWC_APPROVED_ROOT=$(bwc_cover_root); }' "$M/lib/bw-common.sh"
ok "mutant differs from the library" bash -c "! cmp -s '$R/lib/bw-common.sh' '$M/lib/bw-common.sh' && grep -q 'BWC_APPROVED_ROOT=\$(bwc_cover_root)' '$M/lib/bw-common.sh'"
rm -f "$P/.env" "$P/f"
chk "mutant: the parent-root env write is accepted from the nested repo (the refusal check FAILS on it)" 0 bash -c "cd '$N' && '$M/bin/bw-env-set' KEY1 dummy-api --file '$P/.env' --create"
ok "mutant: the parent .env now exists" test -f "$P/.env"
chk "mutant: the parent-root file write is accepted from the worktree (the refusal check FAILS on it)" 0 bash -c "cd '$W' && '$M/bin/bw-file' dummy-api password --out '$P/f'"
ok "mutant: the parent file now exists" test -f "$P/f"
rm -f "$P/.env" "$P/f"
stub_down
[[ -z ${STUB_FAILED:-} ]] || exit 1
