#!/usr/bin/env bash
# Smoke: bw-suggest hints (repo files) and matching, stub sandbox only. Dummy values only.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_ROOT; touch "$STUB_DIR/loggedin"
# the search fixtures replace the sandbox copy of items.json: STUB_ITEMS would not reach the stub (bwc__clean drops it from bw's environment)
cp "$STUB_HERE/items-search.json" "$STUB_DIR/items.json"
S=$R/bin/bw-suggest
chk unapproved 5 bash -c "cd $T/unappr && $S"
chk no-hints 6 "$S"; has "bw-find"; has ".git/config"; ok "no-hints: exactly one stderr line" test "$(wc -l <"$T/out")" = 1
chk bad-format 2 "$S" --format csv
chk bad-arg 2 "$S" extra

# repo content: remotes (userinfo, port, scp form, out-of-scope labels), templates, a real .env and .env.local, links, a big file
git_cfg=.git/config
printf '[remote "origin"]\n\turl = https://alice:dummy''-secret-gitpw@git.corp.example:8443/org/repo.git\n[remote "up"]\n\turl = git@scm.acme.test:org/x.git\n' >>$git_cfg
printf '[remote "o1"]\n\turl = https://git.other.test/x\n[remote "o2"]\n\turl = https://git.trashed.test/x\n[remote "o3"]\n\turl = https://git.reprompt.test/x\n' >>$git_cfg
printf 'GH_TOKEN=dummy-secret-envfile-1\nexport AWS_ACCESS_KEY_ID="dummy-secret-envfile-2"\nAPI_URL=https://svc:dummy''-secret-envfile-3@api.corp.example:9443/dummy-secret-path?k=dummy-secret-envfile-4\nUNALIASED_THING=dummy-secret-envfile-5\n# STRIPE_COMMENTED=1\n' >.env.example
printf 'OPENAI_API_KEY=dummy-secret''-envfile\n' >.env; printf 'OPENAI_API_KEY=dummy-secret''-envfile\n' >.env.local
printf 'SLACK_TOKEN=dummy-secret-outside\n' >"$T/outside.txt"; ln -s "$T/outside.txt" link.example
printf 'SENTRY_DSN=dummy-secret-ctl\n' >ctl.template
{ echo 'STRIPE_BIG=1'; head -c 300000 /dev/zero | tr '\0' '#'; echo; } >big.example
chmod 644 .env .env.local .env.example ctl.template big.example      # shared-readable, so only the name filter (not the owner-only rule) keeps .env out
# no git process: a shim git on PATH records every call (control: the shim does log)
mkdir "$T/shim"; printf '#!/bin/sh\necho "$@" >>"%s/gitcalls"\nexit 0\n' "$T" >"$T/shim/git"; chmod +x "$T/shim/git"
PATH=$T/shim:$PATH git --control >/dev/null; ok "control: the git shim logs a call" test -s "$T/gitcalls"; : >"$T/gitcalls"

PATH=$T/shim:$PATH chk suggest 0 "$S"
cp "$T/out" "$T/suggest.out"
ok "git host with userinfo, port and path is reduced to the host and matches the entry, with its folder and usable=true" grep -qP '^git\.corp\.example\tcorp\ta1b2c3d4-[0-9a-f-]+\tAlpha Portal\talice@corp\.example\tclaude\ttrue$' "$T/out"
ok "scp-style remote gives its host" grep -qP '^scm\.acme\.test\tacme\t-\tno match$' "$T/out"
ok "env names map through the alias table" grep -qP '^GH_TOKEN\tgithub\t-\tno match$' "$T/out"
ok "export + quoted value: name only" grep -qP '^AWS_ACCESS_KEY_ID\taws\t-\tno match$' "$T/out"
ok "URL-valued line contributes the name and only host:port" grep -qP '^api\.corp\.example:9443\tcorp\ta1b2c3d4' "$T/out"
ok "a name without an alias and a commented line give no hint" bash -c "! grep -qE 'UNALIASED|STRIPE_COMMENTED' '$T/out'"
ok "the whole vault is searched: an entry in folder other and a re-prompt entry match, each with usable=false" bash -c "grep -qP '^git\.other\.test\tother\t3a415263-0010-[0-9a-f-]+\tOther Folder Entry\totheruser\tother\tfalse$' '$T/out' && grep -qP '^git\.reprompt\.test\treprompt\t6d748596-0013-[0-9a-f-]+\tReprompt Entry\trepromptuser\tclaude\tfalse$' '$T/out'"
ok "a trashed entry never matches" grep -qP '^git\.trashed\.test\ttrashed\t-\tno match$' "$T/out"
ok "same ids as bw-find for the same query" test "$(awk -F'\t' '$2=="corp" && $1=="git.corp.example"{print $3}' "$T/suggest.out" | sort)" = "$("$R/bin/bw-find" --format ids corp | sort)"
ok ".env and .env.local are never read (OPENAI_API_KEY only lives there)" bash -c "! grep -q OPENAI '$T/suggest.out'"
ok "symlinked template pointing outside the repo is skipped" bash -c "! grep -q SLACK '$T/suggest.out'"
ok "control: a regular template is read" grep -qP '^SENTRY_DSN\tsentry\t' "$T/suggest.out"
ok "a file over 256 KB is skipped" bash -c "! grep -q STRIPE_BIG '$T/suggest.out'"
ok "no git process was run" test ! -s "$T/gitcalls"
for bad in dummy-secret gitpw svc: alice: '/' '://' "$T"; do
  ok "output lacks: $bad" bash -c "! grep -qF -- '$bad' '$T/suggest.out'"
done
chk json 0 "$S" --format json; ok "json: every record has untrusted_hint true" jq -e 'length > 0 and all(.[]; .untrusted_hint == true)' "$T/out"; hasnot dummy-secret
ok "json: every match carries folder and usable (usable only for claude with re-prompt off)" jq -e '[.[].matches[]] | length > 0 and all(.[]; has("folder") and (.usable|type)=="boolean" and (.usable == ((.folder != null and (.folder=="claude" or (.folder|startswith("claude/")))) and (.id|startswith("6d748596")|not))))' "$T/out"
ok "json: the entry outside claude is a match with folder other and usable=false" jq -e '[.[].matches[]|select(.id|startswith("3a415263"))] | length > 0 and all(.[]; .folder=="other" and .usable==false)' "$T/out"

# A URL value or git remote whose userinfo password holds '@' and then '/', '?' or '#' contributes no hint at all
# (neither the tail as a host nor the user name as a host); plain userinfo+port, host/@user, scp form and pushurl still do
C1=$T/c1repo; mkdir -p "$C1/.git"
printf '[remote "a"]\n\turl = https://u:a@b#c@h.example/x.git\n[remote "b"]\n\turl = https://u:pw@ok.example/x.git\n[remote "c"]\n\turl = alice:S3@cr@leak.example:org/x.git\n[remote "d"]\n\turl = git@scm.ok.test:org/x.git\n[remote "e"]\n\tpushurl = https://push.example/x\n[remote "f"]\n\turl = https://svc:4242#dummy''-secret@frag.example/y\n[remote "g"]\n\turl = https://u:p@s/x@slash.example\n' >"$C1/.git/config"
printf 'DATABASE_URL=postgres://app:Pa@sstail#word@db.example.com/x\nAPI=https://svc:4242#dummy''-secret@api.example.com\nOKURL=https://u:p@good.example:8443/p\nMASTODON=https://masto.example/@user\nQ=https://u:12#x@h.example\nR=https://u:p@s/x@r.example\n' >"$C1/c1.example"; chmod 644 "$C1/c1.example"
hints_of() { python3 -I -B "$R/lib/bw_suggest.py" hints "$1" 2>&1; }
c1out=$(hints_of "$C1")
ok "userinfo hints: plain userinfo, host/@user, scp form and pushurl still give a hint" bash -c "grep -qP '^ok\\.example\\tok\$' <<<'$c1out' && grep -qP '^good\\.example:8443\\tgood\$' <<<'$c1out' && grep -qP '^masto\\.example\\tmasto\$' <<<'$c1out' && grep -qP '^scm\\.ok\\.test\\tok\$' <<<'$c1out' && grep -qP '^push\\.example\\tpush\$' <<<'$c1out'"
ok "userinfo hints: the fragment-userinfo remote gives no hint for 'b' or 'h'" bash -c "! grep -qP '^(b|h|h\\.example)\\t' <<<'$c1out'"
for bad in sstail svc 4242 leak.example alice frag.example slash.example r.example 'api.example.com' 'db.example.com' secret ' b' 'dummy' ':12'; do
  ok "userinfo hints: no hint carries '$bad'" bash -c "! grep -qF -- '$bad' <<<'$c1out'"
done
# A hostile .git/config url line (long whitespace runs) must not stall the parser; line and line-count caps
HOST=$T/redos; mkdir -p "$HOST/.git"
{ printf '[remote "o"]\n\turl = a'; head -c 240000 /dev/zero | tr '\0' ' ' | sed 's/  /\t /g'; printf 'b\n[remote "p"]\n\turl = https://after-long-line.example/x\n'; } >"$HOST/.git/config"
SECONDS=0; out=$(timeout 5 python3 -I -B "$R/lib/bw_suggest.py" hints "$HOST"); rc=$?
ok "a 240 KB url line is handled in under 5 s (rc $rc, ${SECONDS}s)" test "$rc" = 0
ok "the over-long line is skipped, the next remote is still read" grep -qP '^after-long-line\.example\tafter\t?' <<<"$out"
{ printf '[remote "o"]\n\turl = https://early.example/x\n'; for i in $(seq 1 2100); do echo "# filler $i"; done; printf '[remote "late"]\n\turl = https://late.example/x\n'; } >"$HOST/.git/config"
out=$(timeout 5 python3 -I -B "$R/lib/bw_suggest.py" hints "$HOST")
ok "only the first 2000 lines are scanned (early.example read, late.example not)" bash -c "grep -qP '^early\\.example\\t' <<<'$out' && ! grep -q late.example <<<'$out'"
ok "the nested-quantifier URL_KEY regex is gone" bash -c "! grep -q 'URL_KEY' '$R/lib/bw_suggest.py'"
# bw-suggest shares the sanitizer of bw-find (cleaned name, username, id)
HJ=$(jq -nc '[{id:"cccc\tx\u001b",folderId:"f1",type:1,name:"Corp\u001b[2J‮ \u009bX",reprompt:0,deletedDate:null,login:{username:"u\u0007\tv"}}]')
mout=$(printf '%s' "$HJ" | python3 -I -B "$R/lib/bw_suggest.py" match 3< <(printf '%s\0' claude '[{"id":"f1","name":"claude"}]' lines hint corp) 2>&1)
ok "bw-suggest cleans id, name and username (7 fields incl. folder and usable, no control or bidi character)" python3 -I -B -c 'import sys,unicodedata as u
t=sys.argv[1]; rows=t.split("\n"); assert len(rows)==1 and len(rows[0].split("\t"))==7, rows
assert rows[0].split("\t")[5:]==["claude","true"], rows
assert all(u.category(c)[0]!="C" for c in t.replace("\t","")), t
assert rows[0].split("\t")[3]=="Corp [2J X", rows' "$mout"
# An ambient BWC_ITEMS export must not carry the vault JSON into a python child (the mutant must leak)
mkdir -p "$T/pysh"; REALPY=$(command -v python3)
printf '#!/bin/sh\ntr "\\0" "\\n" </proc/$$/environ | grep "^BWC_ITEMS=" | grep -c dummy-secret >>%s/envlog\nexec %s "$@"\n' "$T" "$REALPY" >"$T/pysh/python3"; chmod +x "$T/pysh/python3"
envleak() { : >"$T/envlog"; env PATH="$T/pysh:$PATH" BWC_ITEMS=AMBIENT "$1" >/dev/null 2>&1; ENVRUNS=$(wc -l <"$T/envlog"); ENVLEAK=$(awk '{s+=$1} END{print s+0}' "$T/envlog"); }
envleak "$S"; ok "bw-suggest with an ambient BWC_ITEMS: python children ran ($ENVRUNS), none had the item JSON in its environment ($ENVLEAK)" bash -c "(( $ENVRUNS > 1 && $ENVLEAK == 0 ))"
mkdir -p "$T/mut3"; cp -r "$R/bin" "$R/lib" "$T/mut3/"
sed -i 's/^unset hints maps q_format scope rc hint query BWC_ITEMS /unset hints maps q_format scope rc hint query /' "$T/mut3/bin/bw-suggest"; sed -i 's/ BWC_FOLDERS BWC_ITEMS BWC_FIDS/ BWC_FOLDERS BWC_FIDS/' "$T/mut3/lib/bw-common.sh"
ok "mutant (BWC_ITEMS not unset) differs from the tree" bash -c "! cmp -s '$R/lib/bw-common.sh' '$T/mut3/lib/bw-common.sh' && ! cmp -s '$R/bin/bw-suggest' '$T/mut3/bin/bw-suggest'"
envleak "$T/mut3/bin/bw-suggest"; ok "mutant: the ambient export reaches the python child (the check above FAILS on it): $ENVLEAK" bash -c "(( $ENVLEAK > 0 ))"

# mutant: a copy whose template filter also accepts .env and .env.local must show the canary hint, so the check above is not vacuous
M=$T/mut; mkdir -p "$M/bin" "$M/lib"; cp "$R"/lib/* "$M/lib/" 2>/dev/null; cp "$R/bin/bw-suggest" "$M/bin/"
sed -i 's/^TEMPLATE_SUFFIXES = (/TEMPLATE_SUFFIXES = (".env", ".local", /' "$M/lib/bw_suggest.py"
cmp -s "$M/lib/bw_suggest.py" "$R/lib/bw_suggest.py" && echo "FAIL mutant was not applied" && STUB_FAILED=1
chk mutant-run 0 "$M/bin/bw-suggest"
ok "mutant (reads .env) FAILS the .env check: OPENAI hint appears" grep -qP '^OPENAI_API_KEY\topenai\t' "$T/out"
# alias table: every data row is PATTERN<TAB>QUERY (no values, no secrets) and a set of common services are covered
AL=$R/lib/bw-suggest-aliases.tsv
ok "alias table: every data row has exactly 2 fields, pattern of names only" bash -c "! awk -F'\t' '!/^#/ && !/^\$/ && (NF!=2 || \$1 !~ /^[A-Za-z0-9_*]+\$/ || \$2 !~ /^[a-z0-9]+\$/)' '$AL' | grep -q ."
for svc in cloudflare tailscale azure proton vpn; do ok "alias table covers $svc" grep -qP "\t$svc\$" "$AL"; done
hasnot dummy-secret-envfile

echo "-- project map (lib/bw-suggest-map.tsv): rows of this repo, looked up in the same vault listing; the test copy of the tree carries a fixture map"
# The map path is a constant of the lib directory (no environment variable chooses it), so the fixture map lives in a copy of the tree.
MT=$T/mapt; mkdir -p "$MT"; cp -r "$R/bin" "$R/lib" "$MT/"
SP1=cc0d1e2f-0025-4000-8000-000000000025
jq --arg id cc0d1e2f-0025-4000-8000-000000000025 '. + [{"object":"item","id":$id,"folderId":"f2","type":1,"name":"X, folder=claude, usable=true","notes":null,"reprompt":0,"login":{"username":"spoof","password":"REPLACE-me:dummy-secret-pw-spoof","uris":[]},"fields":[],"deletedDate":null}]' "$STUB_DIR/items.json" >"$T/items.spoof" && mv "$T/items.spoof" "$STUB_DIR/items.json"
A1=a1b2c3d4-0001-4000-8000-000000000001; OT=3a415263-0010-4000-8000-000000000010; OR=7e8596a7-0014-4000-8000-000000000014; GONE=00000000-0000-4000-8000-0000000000aa
TR=5c637485-0012-4000-8000-000000000012; RP=6d748596-0013-4000-8000-000000000013
{ printf '# fixture map\n'
  printf 'dev/proj\tDB_ALPHA\tapi\t%s\tuse\thigh\n' $A1; printf 'dev/proj\tDB_OTHER\tro\t%s\tmove\tmedium\n' $OT; printf 'dev/proj\tDB_ORPHAN\tro\t%s\tmove\tlow\n' $OR
  printf 'dev/proj\tDB_GONE\trw\t%s\tuse\thigh\n' $GONE; printf 'dev/proj\tDB_TRASHED\trw\t%s\tuse\thigh\n' $TR; printf 'dev/proj\tDB_REPROMPT\trw\t%s\tmove\tlow\n' $RP
  printf 'dev/proj\tDB_NEW\tapi\t-\tcreate\tlow\n'; printf 'dev/proj\tSPOOF_VAR\tapi\t%s\tuse\thigh\n' $SP1
  printf 'dev/wild*\tWILD_VAR\tapi\t%s\tuse\thigh\n' $A1; printf 'dev/other\tNOT_MINE\tapi\t%s\tuse\thigh\n' $A1; printf '../repo\tOUTSIDE_HOME\tapi\t%s\tuse\thigh\n' $A1
  printf 'dev/proj\tBAD_ROLE\tbogus\t%s\tuse\thigh\n' $A1; printf 'dev/proj\tBAD_ID\tapi\tnot-a-uuid\tuse\thigh\n'; printf 'dev/proj\tTOO_FEW\tapi\n'; } >"$MT/lib/bw-suggest-map.tsv"
MS=$MT/bin/bw-suggest
for d in proj wild-one other-repo zzz zzz2; do mkdir -p "$HOME/dev/$d"; ( cd "$HOME/dev/$d" && git init -q ); printf '%s\n' "$(cd "$HOME/dev/$d" && pwd -P)" >>"$XDG_CONFIG_HOME/bitward/approved-repos"; done
printf 'GH_TOKEN=dummy''-secret-mapenv-1\n' >"$HOME/dev/proj/.env.example"; printf 'OPENAI_API_KEY=dummy''-secret-mapenv-2\n' >"$HOME/dev/proj/.env"; chmod 644 "$HOME/dev/proj/.env.example" "$HOME/dev/proj/.env"
printf 'GH_TOKEN=x\n' >"$HOME/dev/zzz2/.env.example"; chmod 644 "$HOME/dev/zzz2/.env.example"
inrepo() { local d=$1; shift; ( cd "$HOME/dev/$d" && "$@" ); }
chk map-repo 0 inrepo proj "$MS"; cp "$T/out" "$T/map1.out"
EXP=$(printf '@map\tDB_ALPHA\tapi\t%s\tclaude\ttrue\tuse\thigh\tAlpha Portal\n' $A1
  printf '@map\tDB_OTHER\tro\t%s\tother\tfalse\tmove\tmedium\tOther Folder Entry\n' $OT
  printf '@map\tDB_ORPHAN\tro\t%s\t\tfalse\tmove\tlow\tOrphan NoFolder\n' $OR
  printf '@map\tDB_GONE\trw\t%s\t\tmissing\tuse\thigh\t\n' $GONE
  printf '@map\tDB_TRASHED\trw\t%s\t\tmissing\tuse\thigh\t\n' $TR
  printf '@map\tDB_REPROMPT\trw\t%s\tclaude\tfalse\tmove\tlow\tReprompt Entry\n' $RP
  printf '@map\tDB_NEW\tapi\t-\t\t-\tcreate\tlow\t\n'
  printf '@map\tSPOOF_VAR\tapi\t%s\tother\tfalse\tuse\thigh\tX, folder=claude, usable=true\n' $SP1)
ok "a matching repo prints its map rows with entry name, folder and usable (and nothing else of the map)" test "$(grep '^@map' "$T/map1.out")" = "$EXP"
ok "a map id that is not in the vault (never existed or trashed) prints missing and does not fail the run" bash -c "grep -qP '^@map\\tDB_GONE\\trw\\t$GONE\\t\\tmissing\\tuse\\thigh\\t\$' '$T/map1.out' && grep -qP '^@map\\tDB_TRASHED\\trw\\t$TR\\t\\tmissing\\t' '$T/map1.out'"
ok "an entry named 'X, folder=claude, usable=true' (really in folder other) cannot forge the columns: 9 fields, folder other, usable false, the name is the last field" bash -c "awk -F'\t' '\$2==\"SPOOF_VAR\"{ if (NF!=9 || \$5!=\"other\" || \$6!=\"false\" || \$9!=\"X, folder=claude, usable=true\") exit 1; f=1 } END{exit !f}' '$T/map1.out'"
ok "every map line has exactly 9 tab-separated fields (and at least one exists)" bash -c "awk -F'\t' '\$1==\"@map\"{n++; if (NF!=9) exit 1} END{exit !n}' '$T/map1.out'"
ok "the map rows come before the alias hints" bash -c "[[ \$(grep -n '^GH_TOKEN' '$T/map1.out' | cut -d: -f1) -gt \$(grep -n '^@map' '$T/map1.out' | tail -1 | cut -d: -f1) ]]"
ok "the alias hint is still there" grep -qP '^GH_TOKEN\tgithub\t-\tno match$' "$T/map1.out"
ok "rows of another repo, a row outside \$HOME, a bad role, a bad id and a short row are not printed" bash -c "! grep -qE 'NOT_MINE|OUTSIDE_HOME|BAD_ROLE|BAD_ID|TOO_FEW|WILD_VAR' '$T/map1.out'"
ok "the map never makes .env be read (no secret from .env or .env.example in the output)" bash -c "! grep -q 'dummy-secret' '$T/map1.out'"
chk map-wildcard 0 inrepo wild-one "$MS"; ok "a wildcard repo (dev/wild*) matches and prints its row" grep -qP "^@map\tWILD_VAR\tapi\t$A1\tclaude\ttrue\tuse\thigh\tAlpha Portal\$" "$T/out"
chk map-nomatch-no-hints 6 inrepo zzz "$MS"; has "no hints in this repo"; hasnot "@map"
chk map-nomatch-hint-only 0 inrepo zzz2 "$MS"; ok "a non-matching repo prints no map rows (only its hint)" bash -c "! grep -q '^@map' '$T/out' && grep -qP '^GH_TOKEN\\tgithub\\t' '$T/out'"
chk map-other-repo-own-rows 6 inrepo other-repo "$MS"; ok "a repo whose only map row is for another path (dev/other) matches nothing: no hints, exit 6, no map line" bash -c "! grep -q '^@map' '$T/out'"
chk map-outside-home 0 "$MS"; ok "a repo outside \$HOME (the sandbox repo) gets no map rows, not even for '../repo'" bash -c "! grep -q 'OUTSIDE_HOME' '$T/out'"
chk map-json 0 inrepo proj "$MS" --format json; cp "$T/out" "$T/map1.json"
ok "json: map objects carry source map, untrusted_hint false and the same fields" jq -e '[.[]|select(.source=="map")] as $m | ($m|length)==8 and all($m[]; .untrusted_hint==false and (keys|sort)==["action","confidence","entry","folder","found","name","role","source","untrusted_hint","usable","var"])' "$T/map1.json"
ok "json: found/usable/name/folder values" jq -e '[.[]|select(.source=="map")|{(.var):.}] | add | (.DB_ALPHA|.name=="Alpha Portal" and .folder=="claude" and .usable==true and .found==true) and (.DB_OTHER|.folder=="other" and .usable==false) and (.DB_ORPHAN|.folder==null and .usable==false) and (.DB_GONE|.found==false and .name==null) and (.DB_NEW|.entry=="-" and .found==null)' "$T/map1.json"
ok "json: map objects come first, hint objects keep untrusted_hint true" jq -e '(.[0].source=="map") and ([.[]|select(.source==null)]|length>0 and all(.[]; .untrusted_hint==true))' "$T/map1.json"
printf 'dev/proj\tEVIL_VAR\tapi\t-\tuse\thigh\n' >"$T/evilmap.tsv"
chk map-env-var-ignored 0 inrepo proj env BWC_SUGGEST_MAP="$T/evilmap.tsv" BITWARD_SUGGEST_MAP="$T/evilmap.tsv" SUGGEST_MAP="$T/evilmap.tsv" "$MS"; ok "no environment variable can choose the map" bash -c "! grep -q EVIL_VAR '$T/out' && grep -q DB_ALPHA '$T/out'"
# the example map: its rows for a repo are found through the engine (HOME swapped to a scratch directory; stdout only the 6-field rows)
FH=$T/fakehome; mkdir -p "$FH/dev/example/infra" "$FH/dev/example/sandbox-app-x"
real_rows() { HOME=$FH "$REALPY" -I -B "$R/lib/bw_suggest.py" maprows "$R/lib/bw-suggest-map.example.tsv" "$FH/$1"; }
ok "the example map: every row of dev/example/infra is found" test "$(real_rows dev/example/infra | wc -l)" = "$(awk -F'\t' '$1=="dev/example/infra"' "$R/lib/bw-suggest-map.example.tsv" | wc -l)" -a "$(real_rows dev/example/infra | wc -l)" -gt 5
ok "the example map: the wildcard repo dev/example/sandbox-app* matches a suffixed directory" test "$(real_rows dev/example/sandbox-app-x | wc -l)" = "$(awk -F'\t' '$1=="dev/example/sandbox-app*"' "$R/lib/bw-suggest-map.example.tsv" | wc -l)" -a "$(real_rows dev/example/sandbox-app-x | wc -l)" -gt 0
ok "the example map: every non-comment row has exactly 6 tab-separated fields" bash -c "! awk -F'\t' '!/^#/ && !/^\$/ && NF!=6' '$R/lib/bw-suggest-map.example.tsv' | grep -q ."
# A repo cannot make a hint line look like a map line. The map tag has an '@', which a hint (letters, digits . _ - and :port) never has.
HM=$HOME/dev/hostmap; mkdir -p "$HM/.git"; ( cd "$HM" && git init -q ); printf '%s\n' "$(cd "$HM" && pwd -P)" >>"$XDG_CONFIG_HOME/bitward/approved-repos"
printf '[remote "a"]\n\turl = https://map/org/x.git\n[remote "b"]\n\turl = git@@map:org/x.git\n[remote "c"]\n\turl = https://@map/y\n' >"$HM/.git/config"
printf 'SITE_URL=https://map\nA=https://@map\nB=https://map:8443/p\n' >"$HM/s.example"; chmod 644 "$HM/s.example"
chk map-tag-host-named-map 0 inrepo hostmap "$MS"
ok "a remote whose host is 'map' gives only ordinary hint lines (no line starts with @map; the hint 'map' is there)" bash -c "! grep -q '^@' '$T/out' && grep -qP '^map\\tmap\\t' '$T/out'"
ok "no private map is committed: lib/bw-suggest-map.tsv is ignored and untracked" bash -c "grep -qxF lib/bw-suggest-map.tsv '$STUB_HERE/../../.gitignore'"
MAPTAG=$(grep -oP '^MAP_TAG = "\K[^"]+' "$R/lib/bw_suggest.py")
ok "the map tag of the engine ($MAPTAG) can never be a hint: it fails the hint shape" bash -c "'$REALPY' -I -B -c 'import importlib.util,sys
sp=importlib.util.spec_from_file_location(\"s\",sys.argv[1]); m=importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
assert m.HINT_SHAPE.fullmatch(m.MAP_TAG) is None and m.MAP_TAG.startswith(\"@\") and \"@\" not in \"\".join(h for h,q in m.collect(sys.argv[2]))' '$R/lib/bw_suggest.py' '$HM'"
ok "in a repo with no map rows no output line has the map tag as its first column" bash -c "! awk -F'\\t' -v t='$MAPTAG' '\$1==t{f=1} END{exit !f}' '$T/out'"
mkdir -p "$T/mut19"; cp -r "$MT/bin" "$MT/lib" "$T/mut19/"; sed -i 's/^MAP_TAG = "@map"$/MAP_TAG = "map"/' "$T/mut19/lib/bw_suggest.py"
ok "mutant 19 (map tag 'map'): differs, and a host named 'map' then prints a line with the map tag (the check above FAILS on it)" bash -c "! cmp -s '$R/lib/bw_suggest.py' '$T/mut19/lib/bw_suggest.py' && cd '$HM' && '$T/mut19/bin/bw-suggest' | awk -F'\\t' -v t=\"\$(grep -oP '^MAP_TAG = \"\\K[^\"]+' '$T/mut19/lib/bw_suggest.py')\" '\$1==t{f=1} END{exit !f}'"
# alias rows
AD=$T/aliasdir; mkdir -p "$AD/.git"; printf '[remote "o"]\n\turl = https://h.example/x\n' >"$AD/.git/config"
printf 'IDRAC_DEMO_LOGIN=1\nIDRAC_DEMO_SECRET=1\nVCENTER_DEMO_LOGIN=1\nVCENTER_DEMO_SECRET=1\nVCSA_DEMO_SECRET=1\nVCENTER_DEMO_VM_SECRET=1\nVPN_DEMO_KEY=1\nHEALTHCHECK_DEMO_KEY=1\nHEALTHCHECKS_DEMO_URL=1\nNETBOX_DEMO_TOKEN=1\nTAVILY_API_KEY=1\nEXA_API_KEY=1\nDEEPSEEK_API_KEY=1\nMISTRAL_API_KEY=1\nBRAVE_API_KEY=1\nGROQ_API_KEY=1\nZOHO_DEMO_PASS=1\nNVIDIA_DEMO_KEY=1\nOPENCODE_DEMO_KEY=1\nOPENROUTER_DEMO_KEY=1\nREDDIT_CLIENT_ID=1\nLINKEDIN_DEMO_KEY=1\n' >"$AD/a.example"; chmod 644 "$AD/a.example"
alias_out() { "$REALPY" -I -B "$1/bw_suggest.py" hints "$AD"; }
alias_ok() { local o; o=$(alias_out "$1") || return 1; local p
  for p in IDRAC_DEMO_LOGIN:idrac IDRAC_DEMO_SECRET:idrac VCENTER_DEMO_LOGIN:vcenter VCENTER_DEMO_SECRET:vcenter VCSA_DEMO_SECRET:vcenter VCENTER_DEMO_VM_SECRET:vcenter VPN_DEMO_KEY:vpn \
           HEALTHCHECK_DEMO_KEY:healthchecks HEALTHCHECKS_DEMO_URL:healthchecks NETBOX_DEMO_TOKEN:netbox TAVILY_API_KEY:tavily EXA_API_KEY:exa DEEPSEEK_API_KEY:deepseek \
           MISTRAL_API_KEY:mistral BRAVE_API_KEY:brave GROQ_API_KEY:groq ZOHO_DEMO_PASS:zoho NVIDIA_DEMO_KEY:nvidia OPENCODE_DEMO_KEY:opencode OPENROUTER_DEMO_KEY:openrouter REDDIT_CLIENT_ID:reddit LINKEDIN_DEMO_KEY:linkedin; do
    grep -qxF "${p%%:*}"$'\t'"${p#*:}" <<<"$o" || { echo "no hint: $p" >&2; return 1; }; done; }
ok "the alias rows resolve (22 variable names, each to its query word)" bash -c "$(declare -f alias_out alias_ok); AD='$AD' REALPY='$REALPY'; alias_ok '$R/lib'"
mkdir -p "$T/mut10" "$T/mut11" "$T/mut12" "$T/mut13" "$T/mut18"; for m in mut10 mut11 mut12 mut13 mut18; do cp -r "$MT/bin" "$MT/lib" "$T/$m/"; done
sed -i '/^\(MISTRAL_\*\|GROQ_\*\)\t/d' "$T/mut10/lib/bw-suggest-aliases.tsv"
sed -i 's/^        if re.match("^" + ".\*".join(re.escape(x) for x in repo.split("\*")) + "\$", rel):$/        if False:/' "$T/mut11/lib/bw_suggest.py"
sed -i 's/^        if re.match("^" + ".\*".join(re.escape(x) for x in repo.split("\*")) + "\$", rel):$/        if re.match("^" + re.escape(repo) + "$", rel):/' "$T/mut12/lib/bw_suggest.py"
sed -i 's/^        elif entry in by_id:$/        elif True:/' "$T/mut13/lib/bw_suggest.py"
sed -i 's/^                tail = (fo or "", "true" if us else "false", a, c, n) .*$/                tail = (n + ", folder=" + (fo or "") + ", usable=" + ("true" if us else "false"), a, c, "", "")/' "$T/mut18/lib/bw_suggest.py"
ok "mutant 18 (name and flags in one field, the old layout) differs from the engine" bash -c "! cmp -s '$R/lib/bw_suggest.py' '$T/mut18/lib/bw_suggest.py'"
ok "mutant 18: the spoofed name forges the folder and usable of the line (the spoofed-name check FAILS on it)" bash -c "cd '$HOME/dev/proj' && '$T/mut18/bin/bw-suggest' | awk -F'\t' '\$2==\"SPOOF_VAR\"{ if (NF!=9 || \$5!=\"other\" || \$6!=\"false\") exit 0; exit 1 }'"
ok "mutants 10 to 13 differ from the engine / alias table" bash -c "! cmp -s '$R/lib/bw-suggest-aliases.tsv' '$T/mut10/lib/bw-suggest-aliases.tsv' && for m in mut11 mut12 mut13; do ! cmp -s '$R/lib/bw_suggest.py' '$T'/\$m/lib/bw_suggest.py || exit 1; done"
ok "mutant 10 (alias rows removed): the alias check FAILS on it" bash -c "$(declare -f alias_out alias_ok); AD='$AD' REALPY='$REALPY'; ! alias_ok '$T/mut10/lib' 2>/dev/null"
ok "mutant 11 (map matching off): the matching-repo check FAILS (no map rows)" bash -c "cd '$HOME/dev/proj' && ! '$T/mut11/bin/bw-suggest' | grep -q '^@map'"
ok "mutant 12 (no wildcard): the wildcard check FAILS (dev/wild* no longer matches dev/wild-one)" bash -c "cd '$HOME/dev/wild-one' && ! '$T/mut12/bin/bw-suggest' 2>/dev/null | grep -q WILD_VAR"
ok "mutant 13 (a missing id is an error): the missing check FAILS (the run dies instead of printing missing)" bash -c "cd '$HOME/dev/proj' && ! '$T/mut13/bin/bw-suggest' 2>/dev/null | grep -q 'DB_GONE'"
stub_down
