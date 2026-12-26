#!/usr/bin/env bash
# Docstring/help regression for `bw-find --help` (it must print and exit, not hang).
# Every bin/ script has a `#:` docstring header; `-h`/`--help` as the first argument prints it and exits 0 BEFORE the shared library
# loads, so it needs no vault, no XDG_RUNTIME_DIR, no HOME and no PATH beyond /usr/bin:/bin. No stubs, no vault, no network, no state.
# HELP_SKIP="bw-NAME ..." skips running (not the static checks of) the named scripts' help. No command is banned: bw-find --help is safe (exit 0, output equals its `#: ` lines).
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
R=$PWD; fail=0; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
ok()   { echo "PASS $1"; }
bad()  { echo "FAIL $1"; fail=1; }
scripts=(bw-help bw-enroll bw-approve bw-login bw-unlock bw-lock bw-status bw-find bw-env-set bw-run bw-fill-chrome bw-capture-chrome bw-file bw-ssh-add bw-create bw-set bw-attach bw-delete bw-restore bw-rename bw-suggest)
# the list must be every executable in bin/ (a new script without a docstring is a failure)
[[ "$(ls bin | sort | tr '\n' ' ')" == "$(printf '%s\n' "${scripts[@]}" | sort | tr '\n' ' ')" ]] && ok "script list matches bin/" || bad "script list differs from bin/ (update this test and add a docstring)"
for s in "${scripts[@]}"; do
  f=bin/$s
  n=$(grep -c '^#: ' "$f")
  (( n >= 3 && n <= 12 )) && ok "$s: docstring is 3-12 lines ($n)" || bad "$s: docstring has $n lines (want 3-12)"
  grep -q "^#: usage: $s" "$f" && ok "$s: docstring has its usage line" || bad "$s: no '#: usage: $s' line"
  head -1 "$f" | grep -q '^#!' && [[ "$(sed -n 2p "$f")" == '#: '* ]] && ok "$s: docstring is directly under the shebang" || bad "$s: docstring is not under the shebang"
  # the handler must come before the library is sourced
  h=$(grep -n -- '-h|--help)' "$f" | head -1 | cut -d: -f1); l=$(grep -n 'source ' "$f" | head -1 | cut -d: -f1)
  # bw-help sources no library by design (it reads no vault): with a handler and no `source`, give it a canary so the order check passes
  [[ $s == bw-help && -n $h && -z $l ]] && l=999999
  [[ -n $h && -n $l ]] && (( h < l )) && ok "$s: help handler runs before the library is sourced" || bad "$s: help handler is not before 'source'"
  [[ " ${HELP_SKIP:-} " == *" $s "* ]] && { echo "SKIP $s: help not executed (HELP_SKIP)"; continue; }
  for flag in --help -h; do
    # bare environment: no HOME, no XDG_RUNTIME_DIR, tiny PATH, no terminal, no stdin, bounded time
    out=$(env -i PATH=/usr/bin:/bin timeout -k2 10 setsid -w "$R/$f" "$flag" </dev/null 2>"$T/err"); rc=$?
    [[ $rc == 0 ]] && ok "$s $flag: exit 0 in a bare environment" || bad "$s $flag: exit $rc (124 = timeout)"
    [[ ! -s $T/err ]] && ok "$s $flag: nothing on stderr" || bad "$s $flag: stderr not empty"
    [[ $out == "$s - "* ]] && ok "$s $flag: first line is '$s - <purpose>'" || bad "$s $flag: first line is wrong"
    grep -q "^usage: $s" <<<"$out" && ok "$s $flag: prints its usage line" || bad "$s $flag: no usage line"
    [[ $(wc -l <<<"$out") == "$n" ]] && ok "$s $flag: prints exactly the $n docstring lines" || bad "$s $flag: line count differs from the header"
  done
done
# help is only the FIRST argument: later it is an ordinary (bad) argument, handled by the normal usage path
for s in bw-status bw-lock; do
  out=$(env -i PATH=/usr/bin:/bin timeout -k2 10 setsid -w "$R/bin/$s" x --help </dev/null 2>/dev/null); rc=$?
  [[ $rc == 2 && -z $out ]] && ok "$s x --help: ordinary usage error (exit 2, empty stdout)" || bad "$s x --help: rc=$rc out='$out'"
done
# URI userinfo must never reach bw-find's `sites` (a password containing '@' must not leak its tail). The live matcher is
# lib/bw_find.py, fed like bin/bw-find does: the item JSON on stdin, NUL separated search metadata on fd 3 (scope, folders, any, user, url, field,
# type, limit, format). Inline dummy items; the negative control runs the old jq pattern and must leak.
ENG=lib/bw_find.py   # the engine under test; the negative controls below point it at a mutated copy
sitesof() { # URI -> the printed sites array of one inline entry, as compact JSON (empty output when the entry is not returned)
  jq -nc --arg u "$1" '[{id:"11111111-1111-1111-1111-111111111111",name:"x",type:1,folderId:"f1",reprompt:0,deletedDate:null,login:{username:null,password:null,totp:null,uris:[{uri:$u}]}}]' \
    | python3 -I -B "$ENG" 3< <(printf '%s\0' claude '[{"id":"f1","name":"claude"}]' 0 '' '' '' '' '' json) 2>/dev/null | jq -c '.[0].sites'
}
for c in 'postgres://app:S3cr@tPw@db.internal/x|["postgres://db.internal"]' 'https://a:b@c@evil.com|["https://evil.com"]' 'https://user:S3cr@tPw@h.example:8443/p|["https://h.example:8443"]'; do
  o=$(sitesof "${c%%|*}"); [[ $o == "${c#*|}" && $o != *tPw* && $o != *S3cr* && $o != *:b@* ]] && ok "bw_find.py drops userinfo with '@' in the password ($o)" || bad "bw_find.py userinfo case: $o"
done
[[ $(sitesof 'https://host.example/a?x=@y') == '["https://host.example"]' ]] && ok "bw_find.py: '@' in the query of a plain host is not userinfo, path dropped" || bad "bw_find.py: query '@' case"
[[ $(sitesof 'https://host.example:8443/a?x=@y') == '[]' ]] && ok "bw_find.py: host:port with a later '@' is dropped (fail closed: cannot be told from userinfo user:12/..@)" || bad "bw_find.py: port + later '@' case"
[[ $(sitesof 'https://host.example/@user') == '["https://host.example"]' ]] && ok "bw_find.py: https://host/@user (no ':' or '@' in the authority) stays" || bad "bw_find.py: host/@user case"
[[ $(sitesof 'https://u:p@h.example:8443/p') == '["https://h.example:8443"]' ]] && ok "bw_find.py: plain userinfo and port, no later '@': host and port kept" || bad "bw_find.py: plain userinfo case"
[[ $(sitesof 'host.example/x') == '["host.example"]' ]] && ok "bw_find.py: scheme-less URI printed as the host only" || bad "bw_find.py: scheme-less"
# A password holding '@' and then '/', '?' or '#' must not leak its tail as host or port. The URI is dropped whole.
C1URIS=('https://u:a@b#c@h.example' 'https://u:12#x@h.example' 'https://u:p@s/x@h.example' 'https://admin:a@b?c@example.com' 'https://admin:dummy@secretpart#rest@example.com'
        'https://svc:12#dummy''-secret@host.example' 'https://adm:p@sstail/xx@h.example' 'admin:p@ss/x@example.com' 'postgres://app:Pa@sstail#word@db.example.com/x')
for u in "${C1URIS[@]}"; do
  [[ $(sitesof "$u") == '[]' ]] && ok "bw_find.py drops '$u' (no site)" || bad "bw_find.py leaks from '$u': $(sitesof "$u")"
done
mkdir -p "$T/mut"; sed '/^    if "@" in tail and/,+1d' lib/bw_find.py >"$T/mut/old_userinfo.py"
cmp -s lib/bw_find.py "$T/mut/old_userinfo.py" && bad "userinfo mutant was not applied" || ok "mutant: the userinfo rule removed from a scratch copy"
ENG=$T/mut/old_userinfo.py
leaked=0; for u in "${C1URIS[@]}"; do [[ $(sitesof "$u") != '[]' ]] && leaked=$((leaked+1)); done
(( leaked >= 6 )) && ok "negative control: without the rule $leaked of ${#C1URIS[@]} fixtures leak a site" || bad "negative control: only $leaked fixtures leak (vacuous)"
ENG=lib/bw_find.py
# the same fixtures, searched as terms and as --url, through the engine: the entry must not be findable by the dropped part
findrc() { # ITEMS_JSON FORMAT [URL] [TERM...] -> stdout in $FINDOUT, exit status in $FINDRC
  local items=$1 fmt=$2 url=$3; shift 3
  FINDOUT=$(printf '%s' "$items" | python3 -I -B "$ENG" 3< <(printf '%s\0' claude '[{"id":"f1","name":"claude"}]' 0 '' "$url" '' '' '' "$fmt" "$@") 2>/dev/null; exit "${PIPESTATUS[1]}") && FINDRC=0 || FINDRC=$?
}
mkitem() { # URI [DELETED] -> one-item array
  jq -nc --arg u "$1" --arg d "${2:-}" '[{id:"22222222-2222-2222-2222-222222222222",name:"Plain",type:1,folderId:"f1",reprompt:0,deletedDate:(if $d=="" then null else $d end),login:{username:null,uris:[{uri:$u}]}}]'
}
for t in secretpart sstail 'svc:12' b; do
  findrc "$(mkitem 'https://admin:dummy@secretpart#rest@example.com')" ids '' "$t"; r1=$FINDRC
  findrc "$(mkitem 'https://adm:p@sstail/xx@h.example')" ids '' "$t"; r2=$FINDRC
  [[ $r1 == 6 && $r2 == 6 ]] && ok "term '$t' does not find an entry through a dropped URI" || bad "term '$t' found an entry through a dropped URI ($r1 $r2)"
done
findrc "$(mkitem 'https://adm:p@sstail/xx@h.example')" ids 'h.example'; [[ $FINDRC == 6 ]] && ok "--url h.example does not match a dropped URI" || bad "--url matched a dropped URI"
findrc "$(mkitem 'https://h.example/@user')" ids 'h.example'; [[ $FINDRC == 0 ]] && ok "control: --url h.example matches https://h.example/@user" || bad "control: host/@user not matchable"
# the reference jq comment of bin/bw-find and the jq filter of bwc_item_origins (lib/bw-common.sh) carry the same rule
hostof_def=$(sed -n 's/^.*same rule): \(def hostof.*\)$/\1/p' bin/bw-find)
[[ -n $hostof_def ]] && ok "the reference jq def hostof is extracted from bin/bw-find" || bad "no reference jq in bin/bw-find"
origins_prog=$(awk '/^bwc_item_origins\(\)/{f=1;next} f&&/BWC_ORIGINS=/{sub(/.*bwc_jq -c \x27/,"");p=1} p{ if ($0 ~ /\| unique\x27\)/){sub(/\x27\).*/,""); print; exit} print}' lib/bw-common.sh)
[[ $origins_prog == *unique* ]] && ok "the bwc_item_origins jq filter is extracted from lib/bw-common.sh" || bad "no bwc_item_origins filter"
for u in "${C1URIS[@]}"; do
  o=$(jq -nr --arg u "$u" "$hostof_def \$u | hostof"); [[ -z $o || $o == null ]] && ok "reference jq drops '$u'" || bad "reference jq leaks from '$u'"
  [[ $(jq -nc --arg u "$u" "{login:{uris:[{uri:\$u}]}} | $origins_prog") == '[]' ]] && ok "bwc_item_origins drops '$u'" || bad "bwc_item_origins leaks from '$u'"
done
[[ $(jq -nr "$hostof_def \"https://u:p@h.example/x@\" | hostof") == '' ]] && ok "reference jq: '@' after the path is dropped" || bad "reference jq: path @"
[[ $(jq -nr "$hostof_def \"https://u:p@h.example:8443/x\" | hostof") == 'https://h.example' ]] && ok "reference jq: plain userinfo stays" || bad "reference jq: plain userinfo"
[[ $(jq -nc '{login:{uris:[{uri:"https://u:p@h.example:8443/x"},{uri:"https://m.example/@user"},{uri:"https://u:12#x@h.example"}]}}|'"$origins_prog") == '["https://h.example:8443","https://m.example"]' ]] && ok "bwc_item_origins: plain userinfo+port and host/@user stay, the fragment case goes" || bad "bwc_item_origins: stay cases"
# A scheme-less stored value is a host only as an IP, localhost or a dotted name whose last label is 2-24 letters
for c in 'abc123.def456|[]' 'a.example1|[]' 'token.x|[]' 'foo|[]' 'a.b.abcdefghijklmnopqrstuvwxyz|[]' 'Host.Example|["host.example"]' 'a.b.abcdefghijklmnopqrstuvwx|["a.b.abcdefghijklmnopqrstuvwx"]' '192.0.2.10:8080|["192.0.2.10:8080"]' 'localhost|["localhost"]' 'abc123.def456:8080/x|[]' 'https://abc123.def456|["https://abc123.def456"]'; do
  o=$(sitesof "${c%%|*}"); [[ $o == "${c#*|}" ]] && ok "scheme-less rule: '${c%%|*}' -> $o" || bad "scheme-less rule: '${c%%|*}' -> $o (want ${c#*|})"
done
# URI fragment tokens are never searched, never printed and never a --url path
for u in 'https://frag.example/#dummy-secret-frag' 'https://frag.example#dummy-secret-frag' 'https://frag.example/a?q=1#dummy-secret-frag'; do
  findrc "$(mkitem "$u")" ids '' dummy-secret-frag; r1=$FINDRC
  findrc "$(mkitem "$u")" ids 'frag.example/dummy-secret-frag'; r2=$FINDRC
  findrc "$(mkitem "$u")" json ''; o=$FINDOUT
  [[ $r1 == 6 && $r2 == 6 && $o != *dummy-secret* && $o != *'#'* ]] && ok "fragment of '$u': not searched, not a path, not printed" || bad "fragment of '$u': $r1 $r2"
done
findrc "$(mkitem 'https://frag.example/#dummy-secret-frag')" ids '' frag; [[ $FINDRC == 0 ]] && ok "control: the host of a fragment URI is searchable" || bad "control: fragment URI host"
# The trashed-entry guard of the python engine itself (the stub's own `list items` already hides trash, so only a direct feed tests it)
findrc "$(mkitem 'https://frag.example' 2026-01-01T00:00:00Z)" ids ''; r1=$FINDRC
findrc "$(mkitem 'https://frag.example' 2026-01-01T00:00:00Z)" ids '' frag; r2=$FINDRC
findrc "$(mkitem 'https://frag.example' 2026-01-01T00:00:00Z)" ids 'frag.example'; r3=$FINDRC
[[ $r1 == 6 && $r2 == 6 && $r3 == 6 ]] && ok "a trashed item fed straight to lib/bw_find.py is excluded (list, term, --url)" || bad "trashed item returned ($r1 $r2 $r3)"
findrc "$(mkitem 'https://frag.example')" ids ''; [[ $FINDRC == 0 ]] && ok "control: the same item, not trashed, is listed" || bad "control: untrashed item not listed"
sed 's/it.get("deletedDate") is not None/False/' lib/bw_find.py >"$T/mut/no_trash.py"; ENG=$T/mut/no_trash.py
cmp -s lib/bw_find.py "$T/mut/no_trash.py" && bad "trash mutant was not applied" || { findrc "$(mkitem 'https://frag.example' 2026-01-01T00:00:00Z)" ids ''; [[ $FINDRC == 0 ]] && ok "mutant: without the trash guard the trashed item IS returned (the check above is not vacuous)" || bad "trash mutant still excluded"; }
ENG=lib/bw_find.py
# One sanitizer for every printed field of lines and ids (C0, DEL, C1 incl. U+009B, bidi controls, TAB, newline); ids are printed cleaned too
HOSTILE=$(jq -nc '[{id:"aaaaaaaa-0001",folderId:"f1",type:1,name:"Inj\tforged\u001b[2J\u001b]0;t\u0007 X\u202eevil\u009b31m\u2066z\u200e",reprompt:0,deletedDate:null,login:{username:"u\u001b[31mred\u007f\r\nrow",uris:[{uri:"https://s.example"}]}},
  {id:"bbbb\tforged\nffffffff-forged-line\u001b",folderId:"f1",type:1,name:"IdInj",reprompt:0,deletedDate:null,login:{username:"x"}}]')
shape() { # lines|ids : every row has the right number of fields and no control/format character in any field
  python3 -I -B -c 'import sys,unicodedata as u
want=7 if sys.argv[1]=="lines" else 1
t=sys.stdin.buffer.read().decode()
rows=t.split("\n"); assert rows.pop()==""
assert len(rows)==2, rows
for r in rows:
    f=r.split("\t"); assert len(f)==want, f
    assert all(u.category(c)[0]!="C" for x in f for c in x), f' "$1"
}
findrc "$HOSTILE" lines ''; lines_out=$FINDOUT
printf '%s\n' "$lines_out" | shape lines && ok "lines: two rows of seven clean fields, no control, bidi or C1 character" || bad "lines: unsanitized output"
[[ $(printf '%s\n' "$lines_out" | cut -f2 | head -1) == 'Inj forged [2J ]0;t X evil 31m z' ]] && ok "lines: the name is cleaned by replacing each control with a space" || bad "lines: name is '$(printf '%s\n' "$lines_out" | cut -f2 | head -1)'"
findrc "$HOSTILE" ids ''; ids_out=$FINDOUT; printf '%s\n' "$ids_out" | shape ids && ok "ids: two rows, one clean field each" || bad "ids: unsanitized output"
ENG=$T/mut/old_clean.py; sed 's/^    return " ".join("".join(" " if unicodedata.category(c)\[0\] == "C" else c for c in v).split())$/    return " ".join(v.split())/' lib/bw_find.py >"$ENG"
cmp -s lib/bw_find.py "$ENG" && bad "sanitizer mutant was not applied" || { findrc "$HOSTILE" lines ''; m_out=$FINDOUT; printf '%s\n' "$m_out" | shape lines 2>/dev/null && bad "sanitizer mutant passes the shape check (vacuous)" || ok "mutant: whitespace-only collapsing (the old one_line) FAILS the shape check"; }
ENG=lib/bw_find.py
# The bw-suggest .git/config parser is timed in smoke-12; the shared sanitizer is the one bw-suggest imports
grep -q 'bf.clean(' lib/bw_suggest.py && ! grep -q '^def clean' lib/bw_suggest.py && ok "bw_suggest.py uses the sanitizer of bw_find.py (no copy of its own)" || bad "bw_suggest.py has its own sanitizer"
old='def hostof: (capture("^(?<s>[A-Za-z][A-Za-z0-9+.-]*)://(?:[^/?#@]*@)?(?<h>[^/?#:]+)") // null) | if . then "\(.s)://\(.h)" else null end;'
[[ $(printf '"postgres://app:S3cr@tPw@db.internal/x"' | jq -r "$old hostof") == *tPw* ]] && ok "negative control: the old pattern does leak" || bad "negative control did not leak (test is vacuous)"
(( fail == 0 )) && echo "ALL PASS" || { echo "FAILED"; exit 1; }
