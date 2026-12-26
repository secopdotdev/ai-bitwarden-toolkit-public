#!/usr/bin/env bash
# Deliverables present, conventions held, then every other smoke again (several minutes).
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
fail=0
. tests/stub/env.sh
tree_digest() { # content + mode + layout of DIR (independent of mtimes and of anything outside DIR); "none" if DIR is missing
  [[ -d $1 ]] || { echo none; return 0; }
  ( cd "$1" && { find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum; find . -printf '%y %m %P\n' | LC_ALL=C sort; } | sha256sum | cut -d' ' -f1 )
}
# The sibling importer tree the toolkit loads (read-only for the tests; they work on a private copy). A time-based check
# (find -newer) was a false failure whenever git refreshed .git/index there: compare content digests instead.
REALSRC=${ENV_TOOLKIT_REAL:-$STUB_ROOT/../ai-dotenv-cli-toolkit/src}; realdigest=$(tree_digest "$REALSRC")
stub_up enroll; R=$STUB_ROOT; touch "$STUB_DIR/loggedin"; cd "$R"
stamp=$T/stamp; touch "$stamp"; sleep 1.1
for s in bw-enroll bw-approve bw-login bw-unlock bw-lock bw-status bw-find bw-suggest bw-env-set bw-run bw-fill-chrome bw-capture-chrome bw-file bw-ssh-add bw-create bw-set bw-attach bw-delete bw-restore bw-help; do
  ok "$s executable with the bash -p shebang" bash -c "[[ -x bin/$s && \$(head -1 bin/$s) == '#!/usr/bin/env -S bash -p' ]] && bash -n bin/$s"
  ok "$s listed in docs/INDEX.md" grep -q "\`$s\`" docs/INDEX.md
done
for f in lib/bw_common.py lib/bw_run.py lib/bw_cdp.py; do ok "$f parses" python3 -B -c "import ast,sys; ast.parse(open('$f').read())"; done
ok "lib shell files parse" bash -n lib/bw-common.sh lib/dpapi.sh lib/resolve-windows-host
ok "lib/resolve-windows-host is executable" test -x lib/resolve-windows-host
ok "no hardcoded /home or /Users paths" bash -c "! grep -rnE '/home/|/Users/' bin lib docs/INDEX.md README.md AGENT-GUIDE.md tests/stub/env.sh tests/stub/bw"
ok "no set -x in scripts" bash -c "! grep -rn 'set -x' bin lib"
ok "README documents bw-enroll and bw-approve" grep -q 'bw-enroll' README.md
ok "README and INDEX state bw-run 125 and the stderr code suffix" bash -c "grep -qF '(before run; code N)' README.md && grep -qF '(before run; code N)' docs/INDEX.md"
# the importer is really loaded by a bw-env-set run, then the scratch copy must be untouched since setup (no bytecode, no edits)
ok "bw-env-set runs against the scratch importer copy" bash -c "cd '$T/repo' && '$STUB_TK/bin/bw-unlock' && '$STUB_TK/bin/bw-env-set' K dummy-api --file .env.n --create"
IMP=$STUB_IMP
ok "scratch importer copy untouched since setup (nothing newer than the stamp)" test -z "$(find "${IMP%/src}" -newer "$stamp")"
d0=$(tree_digest "$IMP")
echo x >>"$IMP/env_toolkit/core.py"; d1=$(tree_digest "$IMP")
ok "digest control A: appending one line to core.py changes the digest" test "$d0" != "$d1"
sed -i '$d' "$IMP/env_toolkit/core.py"; d2=$(tree_digest "$IMP")
ok "digest control B: restoring the content restores the digest (mtime-insensitive)" test "$d0" = "$d2"
touch "$IMP/env_toolkit/core.py"; d3=$(tree_digest "$IMP")
ok "digest control C: a mere touch (the git-index kind of change) does not change the digest" test "$d0" = "$d3"
mkdir "$IMP/env_toolkit/__pycache__"; d4=$(tree_digest "$IMP")
ok "digest control D: a created __pycache__ directory (the realistic write) is detected" test "$d0" != "$d4"
rmdir "$IMP/env_toolkit/__pycache__"
touch "$IMP/env_toolkit/zz"
ok "stamp control E: a new file in the scratch copy is found by the stamp check" test -n "$(find "${IMP%/src}" -newer "$stamp")"
rm -f "$IMP/env_toolkit/zz"
( cd "$T" && PYTHONDONTWRITEBYTECODE= python3 -c "import sys; sys.path.insert(0, '$IMP'); import env_toolkit.core" >/dev/null 2>&1 )
ok "digest control F: python3 without -B really writes bytecode into the importer tree (so there is something to catch)" test "$(tree_digest "$IMP")" != "$d0"
rm -rf "$IMP/env_toolkit/__pycache__"
ok "digest control: the digest is back to the original after cleanup" test "$(tree_digest "$IMP")" = "$d0"
ok "lib/bw_cdp.py is mode 644 like the other lib helpers (working tree, and the git index when there is one)" bash -c "m=\$(git ls-files -s lib/bw_cdp.py 2>/dev/null | cut -c1-6); [[ ! -x lib/bw_cdp.py && ( -z \$m || \$m == 100644 ) ]]"
ok "README and INDEX list the pre-run codes 2, 3, 4, 5, 6 or 70" bash -c "grep -qF 'N is 2, 3, 4, 5, 6 or 70' README.md && grep -qF 'N is 2, 3, 4, 5, 6 or 70' docs/INDEX.md"
# docs: statements that must stay true and present
dchk() { local d=$1 f=$2 t=$3; ok "$d" grep -qF -- "$t" "$f"; }
dchk "INDEX FIELD list has ssh-key" docs/INDEX.md '`notes`, `uri`, `ssh-key`, or a custom field name'
dchk "INDEX says bw-set/bw-capture-chrome cannot set uri or ssh-key" docs/INDEX.md 'cannot set `uri` or `ssh-key` (exit 2)'
dchk "INDEX documents bw-approve add|revoke [DIR]" docs/INDEX.md 'bw-approve add\|revoke [DIR]'
dchk "INDEX states the file-writer preconditions" docs/INDEX.md 'git-ignored, untracked, not a symlink'
dchk "INDEX says bw-env-set needs --create" docs/INDEX.md 'needs `--create` for a file that does not exist yet'
dchk "INDEX Chrome rows name the open-page precondition" docs/INDEX.md "the page must already be open in the automation Chrome"
dchk "README rule: do not read the written files" README.md 'Do not read, `cat`, `grep` or `diff` the files that `bw-env-set` and `bw-file` write'
dchk "README python 3.10" README.md '3.10 or newer'
dchk "INDEX env-toolkit report shows value shape" docs/INDEX.md 'the shape of each value'
dchk "README capture checks before and after the read" README.md 'the capture checks it before and after reading the value'
dchk "README setup mentions bw-login" README.md 'run `bw-login` once'
dchk "INDEX MCP row reconciled with the .mcp.json rule" docs/INDEX.md 'the agent does not edit `.mcp.json`'
dchk "INDEX AWS row warns bw-find shows usernames" docs/INDEX.md 'usernames are shown by `bw-find`'
dchk "README names the importer chmod remedy" README.md 'chmod -R go-w'
dchk "README names the sibling importer module" README.md 'ai-dotenv-cli-toolkit/src/env_toolkit/core.py'
ok "README states the XDG_RUNTIME_DIR rule" grep -qF 'XDG_RUNTIME_DIR` must be a real directory owned by you' README.md
# stale or unbacked claims must be gone, the corrected ones present
ok "README does not say 'Not run: TOTP fill'" bash -c "! grep -q 'Not run: TOTP fill' README.md"
ok "no 'unverified against live Chrome' in README or the helper" bash -c "! grep -q 'unverified against live Chrome' README.md lib/bw_cdp.py"
dchk "README lists what is not verified (dialog No click, bws)" README.md 'the dialog'"'"'s No click, any `bws://` path'
dchk "README: file writes only inside the approved repository" README.md 'inside the approved repository (never in a nested repository'
dchk "README: Chrome fill acts on a pinned document" README.md 'Chrome fill and capture act on a pinned document'
dchk "README: the Windows host resolver has no environment override" README.md 'no environment variable changes where that resolver is'
dchk "README: Chrome port rule" README.md 'never 9222'
dchk "README: approval is a confirmation, not a lock (approved-repos is editable by the agent's uid)" README.md 'Approval is a confirmation against accidents, not a lock'
dchk "README: TTL is a default and a caller input, not a cap" README.md 'the 8h is a default, not a cap'
dchk "README: base64 masking covers 76-column wrapping, not other widths" README.md 'It does not catch base64 wrapped at another width'
dchk "README: bw/bws get an allow-listed environment" README.md '`bw` and `bws` get an allow-listed environment'
dchk "README: PATH sanitising and its residual" README.md 'PATH is sanitised, not trusted'
dchk "README: existence oracle (exit 5 vs 6) documented" README.md 'Existence of an entry outside the folder can be probed'
dchk "README: bw-run helper crash after exec" README.md 'a crash of that helper (an interpreter fault) is reported with the crash'
dchk "README: git ignore decision uses the repository only" README.md "Git's ignore decision uses the repository only"
dchk "README: no exit 1/139 and closed stdout" README.md 'No script exits with 1 or 139'
dchk "INDEX: write targets resolve inside the approved repository" docs/INDEX.md 'resolve inside the approved repository'
dchk "INDEX: Chrome endpoint must be loopback/private, no redirects" docs/INDEX.md 'loopback/private IPv4 literal, the CDP endpoint is plain'
dchk "INDEX: Chrome fill pinned document" docs/INDEX.md 'pinned to the verified document'
dchk "AGENT-GUIDE: bw-file path inside the approved repo" AGENT-GUIDE.md 'PATH inside this approved repo'
dchk "INDEX: write targets stay outside nested repositories" docs/INDEX.md 'resolve inside the approved repository, outside any nested repository'
dchk "README: the Chrome origin check is atomic with each action" README.md 'atomically with each action'
dchk "tests/README admits what the tests need (powershell.exe, systemd, importer)" tests/README.md 'not hermetic'
dchk "tests/README lists smoke-9" tests/README.md '`smoke-9.sh`'
ok "tests/README: powershell.exe, systemd user manager and the sibling checkout named" bash -c "grep -q 'powershell.exe' tests/README.md && grep -q 'systemd user manager' tests/README.md && grep -qF 'ai-dotenv-cli-toolkit' tests/README.md"
dchk "README: bw-enroll reuses enrolled keys and --replace is explicit" README.md 'bw-enroll --replace NAME [NAME...]'
dchk "README: ambient variables are never enrolment values" README.md 'Ambient `BW_*` / `BWS_*` variables and dotenv files are never read as values'
dchk "INDEX: bw-enroll reuse and --replace" docs/INDEX.md 'Replacing one needs `--replace NAME [NAME...]`'
dchk "README: what the shipped tests run against" README.md 'The shipped tests run against stand-ins'
dchk "tests/README: sandbox only" tests/README.md 'Sandbox only.'
ok "AGENT-GUIDE.md operator-only line unchanged" grep -qF 'Operator only (terminal): `bw-enroll`, `bw-login`, `bw-approve`. (`bw-approve` and replacing keys with `bw-enroll` also need the operator'"'"'s Yes click in a Windows dialog; `bw-login` is guarded by the terminal check only.)' AGENT-GUIDE.md
ok "smoke-8 runs smoke-9" grep -qF '1 2 3 4 5 6 7 9' tests/smoke-8.sh
stub_down || fail=1
# Run every other smoke again. SMOKES overrides the list (default 1..7, 9..20 and bw-help). The exit status is non-zero if any inner smoke failed.
O8=$(mktemp -d)
for n in ${SMOKES:-1 2 3 4 5 6 7 9 10 11 12 13 14 15 16 17 18 19 20 bw-help}; do
  echo "== smoke-$n"
  r=0; bash "tests/smoke-$n.sh" >"$O8/out" 2>&1 || r=$?
  grep -v '^PASS' "$O8/out"
  if (( r != 0 )); then echo "FAILED: smoke-$n exited $r"; fail=1; fi
done
# Regression: from a real pty (controlling terminal) smoke-2's "no terminal" cases must still see no terminal (env.sh detaches).
rp=0; env -u SMOKE_DETACHED script -qec "bash tests/smoke-2.sh" /dev/null >"$O8/pty" 2>&1 || rp=$?
if (( rp == 0 )) && ! grep -aq 'FAIL' "$O8/pty"; then echo "PASS smoke-2 under a real pty: exit 0, no FAIL"; else echo "FAIL smoke-2 under a real pty (rc=$rp)"; grep -a FAIL "$O8/pty"; STUB_FAILED=1; fi
rm -rf "$O8"
ok "sibling importer src unchanged by the whole run (content digest of the real tree; git metadata is not part of it)" test "$(tree_digest "$REALSRC")" = "$realdigest"
[[ -z ${STUB_FAILED:-} ]] || { echo "SOME FAILED"; fail=1; }
exit "$fail"
