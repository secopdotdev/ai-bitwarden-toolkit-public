#!/usr/bin/env bash
# Smoke: bw-run.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_ROOT; touch "$STUB_DIR/loggedin"; U=aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa
chk env-masked-code-passed 42 "$R/bin/bw-run" -e TOK=bw://dummy-api/password -e USR=bw://dummy-api/username -- sh -c 'test -n "$TOK" && echo "out:$TOK:$USR" && echo "err:$TOK" >&2; exit 42'
has 'out:***:***'; has 'err:***'; hasnot REPLACE-me:dummy-secret-1; hasnot dmyuser
chk bad-ref-never-runs 125 "$R/bin/bw-run" -e T=bw://no-such/password -- sh -c 'echo SHOULD-NOT-RUN'; hasnot SHOULD-NOT-RUN; has "before run"
chk one-bad-of-two 125 "$R/bin/bw-run" -e A=bw://dummy-api/password -e B=bw://dummy-outside/password -- sh -c 'echo SHOULD-NOT-RUN'; hasnot SHOULD-NOT-RUN
chk unapproved 125 bash -c "cd $T/unappr && $R/bin/bw-run -e T=bw://dummy-api/password -- true"
chk command-not-found 125 "$R/bin/bw-run" -e T=bw://dummy-api/username -- /no/such/cmd; has "(before run; code 70)"
chk no-command 125 "$R/bin/bw-run" -e T=bw://dummy-api/username
chk stdin-feed 0 "$R/bin/bw-run" --stdin bw://dummy-api/password -- sh -c 'read x; test "$x" = REPLACE-me:dummy-secret-1 && echo "stdin-ok:$x"'; has 'stdin-ok:***'
chk bws 0 "$R/bin/bw-run" -e S=bws://$U -- sh -c 'echo "v:$S"'; has 'v:***'
chk multiline-base64 0 "$R/bin/bw-run" -e N=bw://dummy-cert/notes -- sh -c 'echo "$N"; printf %s "$N" | base64 -w0; echo'; hasnot 'BEGIN DUMMY'; hasnot LS0tLS1CRUdJTiBEVU1NWS0tLS0t
# `echo "$S" | base64 -w0` encodes the value with a newline after it
chk base64-with-newline 0 "$R/bin/bw-run" -e T=bw://dummy-api/password -e N=bw://dummy-cert/notes -- sh -c 'echo "a=$(echo "$T" | base64 -w0)"; echo "$N" | base64 -w0; echo'; has 'a=***'; hasnot "$(echo REPLACE-me:dummy-secret-1 | base64 -w0)"; hasnot LS0tLS1CRUdJTiBEVU1NWS0tLS0t
L=$(printf 'q7Zk%.0s' {1..25})      # a 100-byte dummy value for the wrapped-base64 check below
jq --arg v "$L" --argjson i '{"id":"abababab-abab-abab-abab-abababababab","name":"dummy-long","folderId":"f1","reprompt":0,"type":1,"login":{"username":"l","uris":[]},"notes":null,"fields":[]}' '. + [$i | .login.password=$v]' "$STUB_DIR/items.json" >"$T/i" && cp "$T/i" "$STUB_DIR/items.json"
chk echo-base64-newline 0 "$R/bin/bw-run" -e T=bw://dummy-api/password -- sh -c 'echo "$T" | base64'; has '***'; hasnot "$(echo REPLACE-me:dummy-secret-1 | base64)"
# 100 bytes: `base64` wraps at 76 columns, so each output line must be masked
chk echo-base64-wrapped 0 "$R/bin/bw-run" -e T=bw://dummy-long/password -- sh -c 'echo "$T" | base64'; has '***'; while read -r l; do hasnot "$l"; done < <(echo "$L" | base64)
chk toolkit-vars-stripped 0 "$R/bin/bw-run" -e T=bw://dummy-api/username -- sh -c 'env | grep -c "^BW_\|^BWS_\|^BITWARD\|^BWC_" || true'; has 0
chk clean-env 0 env FOO=bar "$R/bin/bw-run" --clean-env -e T=bw://dummy-api/username -- sh -c 'echo "foo=[$FOO]"'; has 'foo=[]'
chk no-mask 0 "$R/bin/bw-run" --no-mask -e T=bw://dummy-api/username -- sh -c 'echo "$T"'; has dmyuser
chk signal 143 "$R/bin/bw-run" -e T=bw://dummy-api/username -- sh -c 'kill -TERM $$'
echo 'set -x' >"$T/benv"
chk tamper 0 env SHELLOPTS=xtrace BASH_ENV="$T/benv" "$R/bin/bw-run" -e T=bw://dummy-api/password -- sh -c 'echo $T'; hasnot REPLACE-me:dummy-secret-1
chk not-in-argv 0 "$R/bin/bw-run" -e T=bw://dummy-api/password -- sh -c 'cat /proc/$PPID/cmdline | tr "\0" " "'; hasnot REPLACE-me:dummy-secret-1
# Consumer closes stdout early: bw-run must exit (timeout guard 10s), with the shell-style 141 for a SIGPIPE'd child.
# 141 (child died of SIGPIPE) or 137 (killed by bw-run after the pipe closed): which one wins is a timing race, both are 128+N
chk broken-pipe-exits 0 bash -c 'timeout 10 "$0" -e T=bw://dummy-api/password -- yes | head -1; rc=${PIPESTATUS[0]}; [[ $rc == 141 || $rc == 137 ]]' "$R/bin/bw-run"; has 'y'; hasnot Traceback
chk broken-pipe-masked 137 bash -c 'timeout 10 "$0" -e T=bw://dummy-api/password -- sh -c "echo v=\$T; yes" | head -1; exit "${PIPESTATUS[0]}"' "$R/bin/bw-run"; has 'v=***'; hasnot REPLACE-me:dummy-secret-1; hasnot Traceback
chk broken-pipe-ignores-sigpipe 137 bash -c 'timeout 10 "$0" -e T=bw://dummy-api/password -- sh -c "trap \"\" PIPE; yes" | head -1; exit "${PIPESTATUS[0]}"' "$R/bin/bw-run"; hasnot Traceback
# Planted stdlib shadow on PYTHONPATH: bw_run.py imports base64, so a loaded shadow would write LOOT.
mkdir -p "$T/evil"; printf 'open("%s/LOOT","a").write("loaded\\n")\nb64encode = None\n' "$T" >"$T/evil/base64.py"
# Control: without -I the shadow is imported (proves the check below can fail).
env PYTHONPATH="$T/evil" python3 -B -c 'import base64' >/dev/null 2>&1 || true
ok "control: planted base64 is loaded without -I" test -e "$T/LOOT"
rm -f "$T/LOOT"
chk pythonpath-planted 0 env PYTHONPATH="$T/evil" "$R/bin/bw-run" -e T=bw://dummy-api/password -- sh -c 'echo "t=$T"'; hasnot REPLACE-me:dummy-secret-1; has 't=***'
ok "bw-run ignores PYTHONPATH shadow (no LOOT)" test ! -e "$T/LOOT"
echo "-- suffix handling, closed stdio, shell variables"
chk usage-suffix 125 "$R/bin/bw-run" -x; has "(before run; code 2)"
chk no-command-suffix 125 "$R/bin/bw-run" -e T=bw://dummy-api/username; has "(before run; code 2)"
chk closed-stdout 3 bash -c '"$0" -e T=bw://dummy-api/username -- sh -c "echo started >&2; exit 3" >&-' "$R/bin/bw-run"; has started; hasnot AttributeError; hasnot "before run"
chk closed-stdout-and-stderr 3 bash -c '"$0" -e T=bw://dummy-api/username -- sh -c "echo started; echo e >&2; exit 3" >&- 2>&-' "$R/bin/bw-run"
printf 'T\0value1234\0' >"$T/rec"
chk helper-closed-stdout 3 bash -c 'python3 -I -B "$0" -- sh -c "echo started >&2; exit 3" 3<"$1" >&-' "$R/lib/bw_run.py" "$T/rec"; has started; hasnot AttributeError
chk helper-closed-stderr-refusal 125 bash -c 'python3 -I -B "$0" -- /no/such/cmd 3<"$1" 2>&-' "$R/lib/bw_run.py" "$T/rec"
chk closed-stderr-cannot-start 125 bash -c '"$0" -e T=bw://dummy-api/username -- /no/such/cmd 2>&-' "$R/bin/bw-run"
printf 'echo BASHENV-RAN >&2\n' >"$T/benv2"
chk shell-vars-stripped 0 env SHELLOPTS=xtrace BASHOPTS=xpg_echo BASH_ENV="$T/benv2" ENV="$T/benv2" "$R/bin/bw-run" -e T=bw://dummy-api/username -- bash -c 'echo "n=$(env | grep -c "^SHELLOPTS=\|^BASHOPTS=\|^BASH_ENV=\|^ENV=" || true)"; false || true; echo after'
has "n=0"; hasnot BASHENV-RAN; has after
stub_down
