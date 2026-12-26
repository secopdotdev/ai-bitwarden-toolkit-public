#!/usr/bin/env bash
# bw-find search: one check per rule on the search fixture
# tests/stub/items-search.json (copied over the sandbox items.json). Dummy values only; every secret-looking fixture value contains `dummy-secret`.
# SMOKE11_TREE=<dir with bin/ and lib/> runs the same checks against another copy of the tree (for example a mutant).
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=${SMOKE11_TREE:-$STUB_TK}; touch "$STUB_DIR/loggedin"
cp "$STUB_ROOT/tests/stub/items-search.json" "$STUB_DIR/items.json"   # bwc__clean drops STUB_ITEMS from bw's environment, so the fixture replaces items.json
F=$R/bin/bw-find; REALPY=$(command -v python3); STUBBW=$STUB_ROOT/tests/stub/bw
isjson() { jq -e "$1" "$T/out" >/dev/null; }                    # jq predicate on the last output
nlines() { [[ $(wc -l <"$T/out") == "$1" ]]; }
NOFOUND="not found (0 matches)"; NEXT="list everything with bw-find, or bw-status --sync if the entry was just added or moved; else ask the operator (it may be trashed)"

echo "-- fast path: no status call, unlock once from a locked vault, failures map to 70"
chk first-call-without-session 0 "$F" alpha; has "Alpha Portal"                 # no session yet: the existing unlock path runs
: >"$STUB_DIR/calls.log"
chk fast-path 0 "$F" alpha
ok "fast path: exactly 'list folders' then 'list items' (no status, no unlock)" test "$(cat "$STUB_DIR/calls.log")" = $'list folders\nlist items'
"$STUB_ROOT/bin/bw-lock" --quiet >/dev/null 2>&1; : >"$STUB_DIR/calls.log"
chk after-lock 0 "$F" alpha; has "Alpha Portal"
ok "locked vault: exactly one unlock, then success" test "$(grep -c '^unlock' "$STUB_DIR/calls.log")" = 1
mkdir -p "$T/shim" "$T/pyjunk"
printf '#!/usr/bin/env bash\nif [[ $1 == list ]]; then exit 1; fi\nexec "%s" "$@"\n' "$STUBBW" >"$T/shim/bw"; chmod +x "$T/shim/bw"
chk failing-bw-list 70 env PATH="$T/shim:$PATH" "$F"; hasnot "Alpha Portal"
printf '#!/bin/sh\ncase "$*" in *version_info*) exec "%s" "$@" ;; esac\ncase "$*" in *bw_find.py*) cat >/dev/null; echo junk; exit 1 ;; esac\nexec "%s" "$@"\n' "$REALPY" "$REALPY" >"$T/pyjunk/python3"; chmod +x "$T/pyjunk/python3"
chk failing-python-helper 70 env PATH="$T/pyjunk:$PATH" "$F" alpha

echo "-- terms: AND, --any, normalization, ranking"
chk and-hit 0 "$F" alpha portal --format ids; has a1b2c3d4-0001
chk and-miss 6 "$F" alpha beta
chk any 0 "$F" alpha beta --any --format ids; has a1b2c3d4-0001; has b2c3d4e5-0002
chk one-arg-split-on-whitespace 0 "$F" "dup   name" --format ids; ok "both entries named Dup Name (duplicate names are all returned)" nlines 2
chk normalized-accents-and-separators 0 "$F" c-a_f.e CREME --format lines; has "Café Crème"
chk normalized-username-accent 0 "$F" ZOE --format lines; has "Café Crème"
chk rank-more-terms-first 0 "$F" portal e --any --format ids; ok "2 terms (name+username) before any 1-term entry" test "$(head -1 "$T/out")" = a1b2c3d4-0001-4000-8000-000000000001
chk rank-name-before-username 0 "$F" e --any --format ids; ok "username-only hit (Alpha Portal) after every name hit" test "$(tail -1 "$T/out")" = a1b2c3d4-0001-4000-8000-000000000001
ok "rank: ties by name (names ascending among the name hits)" bash -c "'$F' e --any --format lines | head -n -1 | cut -f2 | LC_ALL=C sort -c"

echo "-- every searchable key hits (matched names the key)"
chk key-name 0 "$F" alpha; ok "name hit" isjson '.[0].id|startswith("a1b2c3d4")' ; ok "name hit: matched" isjson '.[0].matched==["name"]'
chk key-username 0 "$F" alice; ok "username hit" isjson '.[0].matched==["username"]'
chk key-host 0 "$F" host-beta; ok "host hit" isjson '.[0].name=="Beta Userinfo" and .[0].matched==["host"]'
chk key-folder 0 "$F" sub; ok "folder name hit" isjson 'length==1 and .[0].name=="Nested Entry" and .[0].matched==["folder"]'
chk key-field-name 0 "$F" HiddenFieldName; ok "custom field NAME hit" isjson '.[0].name=="Alpha Portal" and .[0].matched==["field"]'
chk key-type 0 "$F" passport; ok "type name hit" isjson 'length==1 and .[0].name=="Type Eight Item" and .[0].matched==["type"]'

echo "-- never searched: each of these tokens exists in the fixture and must give exit 6, with one stderr line"
for p in notes:uniquenotetoken securenote-notes:sntoken field-value-text:dummy-secret-text-alpha field-value-hidden:dummy-secret-hidden-alpha \
         password:REPLACE-me:dummy-secret-pw-alpha totp:dummy-secret-totp-alpha path-token:dummy-secret-path-alpha path-segment:admin query-token:dummy-secret-query-alpha \
         userinfo:dummy-secret-userinfo-beta userinfo-name:svc scheme-less-path:dummy-secret-path-gamma card-number:4111111111111111 card-code:dummy-secret-card-code \
         card-holder:Holder identity-data:Idfirst ssh-private:dummy-secret-ssh-private ssh-public:dummypublickey password-history:REPLACE-me:dummy-secret-oldpw-alpha \
         attachment-name:alpha-attach canary:dummy-secret; do
  chk "no-search-${p%%:*}" 6 "$F" "${p#*:}"; ok "no-search-${p%%:*}: one stderr line" nlines 1
done
chk miss-message 6 "$F" no-such-thing; has "$NOFOUND"; has "$NEXT"; ok "exit 6 stderr is one line" nlines 1
chk miss-partial-hint 6 "$F" alpha zzzz; has "$NOFOUND"; has "1 entries match some of the terms: retry with --any"; has "$NEXT"; ok "partial miss: one stderr line" nlines 1

echo "-- --url: host, subdomain both ways, port, path prefix on a segment boundary, scheme-less, IP, non-http, query ignored"
chk url-host 0 "$F" --url example.test --format lines; has "Beta Userinfo"; has "Nested Entry"; hasnot "Alpha Portal"; has "Other Folder"      # other.example.test is in folder other: the whole vault is searched
chk url-subdomain-stored 0 "$F" --url corp.example --format lines; has "Alpha Portal"                 # stored host login.corp.example is below the query
chk url-subdomain-query 0 "$F" --url sub.login.corp.example --format lines; has "Alpha Portal"          # the query is below the stored host
chk url-not-a-dot-suffix 6 "$F" --url orp.example
chk url-scheme-in-query 0 "$F" --url https://host-beta.example.test --format lines; has "Beta Userinfo"
chk url-scheme-less-stored 0 "$F" --url scheme-less.example.test --format lines; has "Gamma Bare"
chk url-scheme-less-stored-path 0 "$F" --url scheme-less.example.test/dummy-secret-path-gamma --format lines; has "Gamma Bare"
chk url-non-http-stored 0 "$F" --url git.example.test:22 --format lines; has "Epsilon Nonhttp"
chk url-ip 0 "$F" --url 192.0.2.10 --format lines; has "Delta IP"
chk url-ip-equal-only 6 "$F" --url 0.2.10
chk url-ip-port-and-path 0 "$F" --url 192.0.2.10:8080/admin --format lines; has "Delta IP"
chk url-ip-wrong-port 6 "$F" --url 192.0.2.10:80
chk url-port 0 "$F" --url login.corp.example:8443 --format lines; has "Alpha Portal"
chk url-port-wrong 6 "$F" --url login.corp.example:443
chk url-no-port-means-any 0 "$F" --url login.corp.example --format lines; has "Alpha Portal"
chk url-path-prefix 0 "$F" --url login.corp.example:8443/dummy-secret-path-alpha --format lines; has "Alpha Portal"; hasnot dummy-secret
chk url-path-two-segments 0 "$F" --url login.corp.example:8443/dummy-secret-path-alpha/x --format lines; has "Alpha Portal"
chk url-path-not-a-segment-boundary 6 "$F" --url login.corp.example:8443/dummy-secret-path
chk url-path-wrong 6 "$F" --url login.corp.example:8443/other
chk url-query-ignored 0 "$F" --url 'login.corp.example:8443/dummy-secret-path-alpha/x?tok=zzz' --format lines; has "Alpha Portal"
chk url-other-folder 0 "$F" --url other.example.test --format lines; has "Other Folder Entry"

echo "-- --user, --field, --type, --folder, --limit"
chk user 0 "$F" --user alice --format ids; ok "one entry" nlines 1
chk user-and-term 6 "$F" beta --user alice
chk user-miss 6 "$F" --user no-such-user
chk field 0 "$F" --field texTfieldname --format ids; has a1b2c3d4-0001
chk field-miss 6 "$F" --field no-such-field
chk field-value-not-a-name 6 "$F" --field dummy-secret-text-alpha
chk field-and-term 6 "$F" beta --field TextFieldName
chk type-login 0 "$F" --type login --format lines; ok "14 logins (claude, claudeX, other, re-prompt, no folder), all typed login" bash -c "[[ \$(wc -l <'$T/out') == 14 && \$(cut -f4 '$T/out' | sort -u) == login ]]"
for p in note:8f96a7b8 card:90a7b8c9 identity:a1b8c9da ssh:b2c9daeb bank:c3daebfc license:d4ebfc0d passport:e5fc0d1e; do
  chk "type-${p%%:*}" 0 "$F" --type "${p%%:*}" --format lines; ok "type-${p%%:*}: exactly that entry, typed ${p%%:*}" bash -c "[[ \$(wc -l <'$T/out') == 1 && \$(cut -f1 '$T/out') == ${p#*:}* && \$(cut -f4 '$T/out') == ${p%%:*} ]]"
done
chk type-and-term 6 "$F" alpha --type note
chk folder-claude 0 "$F" --folder claude --format ids; ok "claude and below: 17 entries (16 usable + the re-prompt one)" nlines 17
chk folder-sub 0 "$F" --folder claude/sub --format ids; has 4b526374-0011; ok "only the nested entry" nlines 1
chk folder-other 0 "$F" --folder other --format ids; has 3a415263-0010; has 07182930-0007; ok "exactly the two entries of folder other (the trashed one is gone)" nlines 2
chk folder-sibling 0 "$F" --folder claudeX --format ids; has ab0c1d2e-0023; ok "--folder claudeX is the sibling folder only (not claude, not claude/sub)" nlines 1
chk folder-claude-excludes-sibling 0 "$F" --folder claude --format ids; hasnot ab0c1d2e-0023
chk folder-prefix-sibling 6 "$F" --folder claudeXX      # no such folder: nothing, not a refusal (lookups have no folder policy)
chk folder-no-such 6 "$F" --folder no-such-folder
chk limit 0 "$F" --limit 3 --format ids; ok "3 lines" nlines 3
chk limit-after-ranking 0 "$F" portal e --any --limit 1 --format ids; ok "the top ranked entry survives the cap" test "$(cat "$T/out")" = a1b2c3d4-0001-4000-8000-000000000001

echo "-- scope: the whole vault is searched (any folder, no folder, re-prompt); trashed entries are never returned; each record says if it is usable"
chk list-all 0 "$F" --format ids; ok "21 entries: claude, claude/sub, claudeX, other, no folder, re-prompt (trashed gone)" nlines 21
chk vw-other 0 "$F" "other folder"; ok "an entry outside claude is found, folder other, usable=false, reprompt=false" isjson 'length==1 and .[0].id=="3a415263-0010-4000-8000-000000000010" and .[0].folder=="other" and .[0].usable==false and .[0].reprompt==false'
chk vw-other-accent 0 "$F" résumé --format ids; has 07182930-0007
chk vw-other-by-user 0 "$F" --user otheruser --format ids; has 3a415263-0010
chk vw-sibling 0 "$F" "sibling folder"; ok "an entry in the sibling folder claudeX (a prefix of the name claude is not a folder below claude) is usable=false" isjson 'length==1 and .[0].id=="ab0c1d2e-0023-4000-8000-000000000023" and .[0].folder=="claudeX" and .[0].usable==false'
chk vw-nofolder 0 "$F" orphan; ok "an entry with no folder is found: folder null, usable=false" isjson 'length==1 and .[0].id=="7e8596a7-0014-4000-8000-000000000014" and .[0].folder==null and .[0].usable==false and .[0].reprompt==false'
chk vw-nofolder-lines 0 "$F" orphan --format lines; ok "no folder: lines carry an empty folder and usable=false (7 fields)" test "$(cat "$T/out")" = $'7e8596a7-0014-4000-8000-000000000014\tOrphan NoFolder\torphanuser\tlogin\t\t\tfalse'
chk vw-reprompt 0 "$F" "reprompt entry"; ok "a re-prompt entry is found with reprompt=true, usable=false (folder claude)" isjson 'length==1 and .[0].id=="6d748596-0013-4000-8000-000000000013" and .[0].reprompt==true and .[0].usable==false and .[0].folder=="claude"'
chk vw-usable 0 "$F" alpha; ok "usable=true for an entry in claude with re-prompt off" isjson '.[0].usable==true and .[0].reprompt==false'
chk vw-usable-sub 0 "$F" nested; ok "usable=true for an entry in claude/sub" isjson '.[0].folder=="claude/sub" and .[0].usable==true'
chk vw-usable-lines 0 "$F" alpha --format lines; ok "lines: ends with folder and usable=true" bash -c "[[ \$(cut -f6,7 '$T/out') == \$'claude\ttrue' ]]"
chk vw-usable-all 0 "$F"; ok "16 usable entries; the rest are in folder other, no folder or re-prompt" isjson '([.[]|select(.usable)]|length)==16 and ([.[]|select(.usable|not)|.folder]|map(. // "none")|unique|sort)==["claude","claudeX","none","other"]'
chk vw-usable-rule 0 "$F"; ok "usable == (folder is claude or claude/...) and not reprompt, for every record" isjson 'all(.[]; .usable == ((.folder != null and (.folder=="claude" or (.folder|startswith("claude/")))) and (.reprompt|not)))'
chk vw-age-full 0 "$F" alpha; ok "creation_date, revision_date, password_revision_date appear" isjson '.[0].creation_date=="2026-01-01T00:00:00.000Z" and .[0].revision_date=="2026-01-02T00:00:00.000Z" and .[0].password_revision_date=="2026-01-03T00:00:00.000Z"'
chk vw-age-partial 0 "$F" "other folder"; ok "a missing password revision date is null, the others are kept" isjson '.[0].creation_date=="2025-05-01T00:00:00.000Z" and .[0].revision_date=="2025-06-02T00:00:00.000Z" and .[0].password_revision_date==null'
chk vw-age-null 0 "$F" orphan; ok "no dates in the item: all three are null" isjson '.[0]|has("creation_date") and has("revision_date") and has("password_revision_date") and .creation_date==null and .revision_date==null and .password_revision_date==null'
chk vw-trashed-bin 6 "$F" trashed; chk vw-trashed-other-bin 6 "$F" trashedother
# the stub bw drops trashed items from `list items` like the real one, so the engine is also fed the raw fixture (trashed items included)
FOLDERS='[{"id":"f1","name":"claude"},{"id":"f2","name":"other"},{"id":"f3","name":"claude/sub"}]'
engine() { # LIBDIR FORMAT SCOPE [TERM...]: the engine of LIBDIR on the raw fixture; stdout+stderr in $T/out, status in $?
  local lib=$1 fmt=$2 scope=$3; shift 3
  python3 -I -B "$lib/bw_find.py" 3< <(printf '%s\0' "$scope" "$FOLDERS" 0 '' '' '' '' '' "$fmt" "$@") <"$STUB_ROOT/tests/stub/items-search.json" >"$T/out" 2>&1
}
trashed_leak() { local lib=$1 rc=0; engine "$lib" ids '' >/dev/null; grep -qE '5c637485|9a0b1c2d' "$T/out" && return 0; engine "$lib" ids '' trashed; grep -qE '5c637485|9a0b1c2d' "$T/out"; }
ok "a trashed entry (claude or other) is never listed, searched or filtered, even when the engine is fed it" bash -c "$(declare -f engine trashed_leak); R='$R'; STUB_ROOT='$STUB_ROOT'; T='$T'; FOLDERS='$FOLDERS'; ! trashed_leak '$R/lib' && ! engine '$R/lib' ids other trashed && ! engine '$R/lib' ids '' trashedother"
ok "control: the same trashed entries are returned once their deletedDate is cleared" bash -c "$(declare -f engine); T='$T'; FOLDERS='$FOLDERS'; jq '[.[]|.deletedDate=null]' '$STUB_ROOT/tests/stub/items-search.json' >'$T/untrashed.json'; python3 -I -B '$R/lib/bw_find.py' 3< <(printf '%s\0' '' '$FOLDERS' 0 '' '' '' '' '' ids trashed) <'$T/untrashed.json' | grep -q 5c637485"
chk vw-folder-other-json 0 "$F" --folder other; ok "bw-find --folder other works and narrows: folder other, not usable" isjson 'length==2 and all(.[]; .folder=="other" and .usable==false)'
chk vw-folder-and-term 0 "$F" --folder other resume --format ids; has 07182930-0007; ok "--folder + term" nlines 1
chk vw-folder-claude-term-miss 6 "$F" --folder claude orphan
chk vw-nofolder-not-in-folder 6 "$F" --folder other orphan
chk vw-usage-folder-missing-arg 2 "$F" --folder

echo "-- secret USE is unchanged: entries outside claude / re-prompt / no folder are still refused (exit 5), found or not"
for p in other:3a415263-0010-4000-8000-000000000010:"outside folder 'claude'" sibling:ab0c1d2e-0023-4000-8000-000000000023:"outside folder 'claude'" nofolder:7e8596a7-0014-4000-8000-000000000014:"outside folder 'claude'" reprompt:6d748596-0013-4000-8000-000000000013:"re-prompt"; do
  n=${p%%:*}; r=${p#*:}; id=${r%%:*}; why=${r#*:}
  chk "use-envset-$n" 5 "$R/bin/bw-env-set" X "bw://$id/password" --file ".env-$n" --create; has "refused by policy"; has "$why"; ok "use-envset-$n: nothing written" test ! -e ".env-$n"
  chk "use-run-$n" 125 "$R/bin/bw-run" -e "A=bw://$id/password" -- sh -c 'echo SHOULD-NOT-RUN'; has "code 5"; has "$why"; hasnot SHOULD-NOT-RUN
done
chk use-envset-control 0 "$R/bin/bw-env-set" X "bw://a1b2c3d4-0001-4000-8000-000000000001/password" --file .env-ok --create; ok "control: the claude entry is written" test -s .env-ok
chk use-run-control 0 "$R/bin/bw-run" -e "A=bw://a1b2c3d4-0001-4000-8000-000000000001/password" -- sh -c 'echo RAN-OK'; has RAN-OK

echo "-- output: formats and the allow-list"
chk json 0 "$F" alpha; ok "json: one entry, keys are exactly the allow-list plus matched" isjson 'length==1 and (.[0]|keys|sort)==["attachments","creation_date","field_names","field_types","folder","has_attachments","has_notes","has_password","has_totp","id","matched","name","password_revision_date","reprompt","revision_date","sites","type","usable","username"]'
ok "json: field_types text|hidden|boolean|linked, flags true, type login" isjson '.[0]|(.field_types|map(.type))==["text","hidden","boolean","linked"] and .has_password and .has_totp and .has_notes and .has_attachments and .type=="login" and .folder=="claude"'
ok "json: sites carry the port only (no userinfo, path or query)" isjson '.[0].sites==["https://login.corp.example:8443"]'
chk json-no-terms 0 "$F"; ok "json without terms: no matched key" isjson 'all(.[]; has("matched")|not) and length==21'
chk json-userinfo 0 "$F" beta; ok "userinfo and path dropped from sites" isjson '.[0].sites==["https://host-beta.example.test"]'
chk json-sites-many 0 "$F" epsilon; ok "non-http sites kept as scheme://host[:port]" isjson '.[0].sites==["androidapp://com.android.example","ssh://git.example.test:22"]'
chk json-ip-port 0 "$F" delta; ok "IP site with port" isjson '.[0].sites==["http://192.0.2.10:8080"]'
chk lines 0 "$F" alpha --format lines; ok "lines: id<TAB>name<TAB>username<TAB>type<TAB>sites<TAB>folder<TAB>usable" test "$(cat "$T/out")" = $'a1b2c3d4-0001-4000-8000-000000000001\tAlpha Portal\talice@corp.example\tlogin\thttps://login.corp.example:8443\tclaude\ttrue'
chk lines-all 0 "$F" --format lines; ok "lines: every line has 7 tab separated fields" bash -c "awk -F'\t' 'NF!=7{exit 1}' '$T/out'"
chk ids 0 "$F" --format ids; ok "ids: one UUID per line" bash -c "! grep -qvE '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\$' '$T/out'"
chk usage-bad-format 2 "$F" --format xml; has "usage: bw-find"; has "see docs/AGENT-SEARCH.md"
chk usage-bad-type 2 "$F" --type nope; has "usage: bw-find"
chk usage-bad-limit 2 "$F" --limit 0
chk usage-missing-argument 2 "$F" --url
chk usage-unknown-flag 2 "$F" --bogus; has "usage: bw-find"; has "see docs/AGENT-SEARCH.md"
chk removed-has 2 "$F" --has totp; has "usage: bw-find"; has "see docs/AGENT-SEARCH.md"
chk removed-id 2 "$F" --id a1b2c3d4; has "usage: bw-find"; has "see docs/AGENT-SEARCH.md"
chk removed-format-names 2 "$F" --format names; has "usage: bw-find"; has "see docs/AGENT-SEARCH.md"

echo "-- scan: the canary 'dummy-secret' and every never-printed fixture string, in stdout and stderr of every mode and many queries"
: >"$T/scan"; n=0
scan1() { "$F" "$@" >>"$T/scan" 2>&1 || true; n=$((n+1)); }
for m in json lines ids; do
  scan1 --format "$m"
  for t in alpha "alpha portal" "alpha zzzz" "e --any" "a --any" dummy dup corp example test login note passport; do read -ra w <<<"$t"; scan1 "${w[@]}" --format "$m"; done
  for p in uniquenotetoken sntoken dummy-secret-text-alpha dummy-secret-hidden-alpha REPLACE-me:dummy-secret-pw-alpha dummy-secret-totp-alpha dummy-secret-path-alpha admin \
           dummy-secret-query-alpha dummy-secret-userinfo-beta svc dummy-secret-path-gamma 4111111111111111 dummy-secret-card-code Holder Idfirst \
           dummy-secret-ssh-private dummypublickey REPLACE-me:dummy-secret-oldpw-alpha alpha-attach dummy-secret; do scan1 "$p" --format "$m"; done
  for u in example.test corp.example login.corp.example:8443/dummy-secret-path-alpha 'login.corp.example:8443/x?tok=1' scheme-less.example.test/dummy-secret-path-gamma \
           192.0.2.10:8080/admin git.example.test:22 https://host-beta.example.test; do scan1 --url "$u" --format "$m"; done
  scan1 --user alice --format "$m"; scan1 --field HiddenFieldName --format "$m"; scan1 --folder claude/sub --format "$m"; scan1 --folder other --format "$m"
  for t in login note card identity ssh bank license passport; do scan1 --type "$t" --format "$m"; done
done
ok "scan ran ($n invocations) and saw real output" bash -c "(( $n > 150 )) && grep -q 'Alpha Portal' '$T/scan' && grep -q 'not found' '$T/scan'"
for s in dummy-secret uniquenotetoken sntoken 4111 Visa Holder Idfirst id@example ssh-ed25519 dummypublickey dummyfingerprint example.test/att '10 Bytes' /admin 'tok=' 'svc' ':dummy'; do
  ok "scan: output never contains '$s'" bash -c "! grep -qF -e '$s' '$T/scan'"
done
# the attachment file name is listed on purpose, but only by --format json (id, name, size); lines and ids never carry it
ok "attachment name: printed by --format json" bash -c "'$F' alpha --format json | jq -e '.[0].attachments==[{\"id\":\"att-alpha\",\"name\":\"alpha-attach.txt\",\"size\":10}]'"
ok "attachment name: not printed by --format lines or ids" bash -c "! { '$F' alpha --format lines; '$F' alpha --format ids; } 2>&1 | grep -q alpha-attach"

echo "-- --scan-notes (opt-in): one batched gitleaks run over the notes of the result entries; only rule ids come back"
# Fake secrets are generated here, at run time, so no committed file holds a scanner-detectable string.
rnd() { head -c 4000 /dev/urandom | tr -dc A-Za-z0-9 | head -c "$1"; }
TOK1="ghp_$(rnd 36)"; TOK2="ghp_$(rnd 36)"; PEMB=$(head -c 900 /dev/urandom | base64 -w64 | head -n 6); PEMB2=$(head -c 900 /dev/urandom | base64 -w64 | head -n 6); STRB=$(head -c 900 /dev/urandom | base64 -w64 | head -n 4)
BEGINK="-----BEGIN RSA PRIVATE ""KEY-----"; ENDK="-----END RSA PRIVATE ""KEY-----"
REALGL=$(command -v gitleaks) || { echo "FAIL gitleaks is required for the --scan-notes checks"; STUB_FAILED=1; REALGL=false; }
jq --arg t1 "api note
token: $TOK1" --arg t2 "keep this # gitleaks:allow $TOK2" --arg clean "only plain words, nothing to find here" --arg pem "$BEGINK
$PEMB
$ENDK" --arg sa "start
$BEGINK
$STRB" --arg sb "a full key in the note after the unterminated block
$BEGINK
$PEMB2
$ENDK" --arg sc "$ENDK
the end of nothing" '
  map(if .name=="Beta Userinfo" then .notes=$t1 elif .name=="Gamma Bare" then .notes=$clean elif .name=="Delta IP" then .notes=$t2
      elif .name=="Epsilon Nonhttp" then .notes=$pem
      elif .name=="Café Crème" then .notes=$sa elif (.name|startswith("RÉSUMÉ")) then .notes=$sb elif .id=="18293041-0008-4000-8000-000000000008" then .notes=$sc else . end)' \
  "$STUB_ROOT/tests/stub/items-search.json" >"$STUB_DIR/items.json"
rules() { jq -c --arg n "$1" '[.[]|select(.name==$n)|.notes_secret_rules]' "$T/out"; }
mkdir -p "$T/glshim"; GLLOG=$T/gl.log
mklogshim() { printf '#!/bin/sh\ncase "$*" in *--help*) exec "%s" "$@" ;; esac\n{ echo "ARGV: $*"; echo "CWD: $PWD"; tr "\\0" "\\n" </proc/$$/environ | sed "s/^/ENV: /"; echo "IFACES: $(tail -n +3 /proc/net/dev | wc -l)"; echo "---"; } >>"%s"\nexec "%s" "$@"\n' "$REALGL" "$GLLOG" "$REALGL" >"$T/glshim/gitleaks"; chmod +x "$T/glshim/gitleaks"; }
mklogshim
glshim() { printf '#!/bin/sh\ncase "$*" in *--help*) echo "usage: gitleaks stdin [flags] --redact --ignore-gitleaks-allow"; exit 0 ;; esac\ncat >/dev/null\n%s\n' "$1" >"$T/glshim/gitleaks"; chmod +x "$T/glshim/gitleaks"; }
: >"$GLLOG"
GITLEAKS_CONFIG=/nonexistent GITLEAKS_CONFIG_TOML='[extend]' PATH="$T/glshim:$PATH" chk scan-notes 0 "$F" --scan-notes --type login
cp "$T/out" "$T/scan1.out"
ok "a note with a fake token gives its rule id" test "$(rules Beta\ Userinfo)" = '[["github-pat"]]'
ok "a clean note gives []" test "$(rules Gamma\ Bare)" = '[[]]'
ok "an entry whose notes hold no secret-looking text (Alpha: dummy-secret words) gives []" test "$(rules Alpha\ Portal)" = '[[]]'
: >"$GLLOG"; chk scan-notes-all 0 env PATH="$T/glshim:$PATH" "$F" --scan-notes; cp "$T/out" "$T/scan2.out"
ok "an entry with no notes (Orphan NoFolder) gives []" test "$(jq -c '[.[]|select(.name=="Orphan NoFolder")|.notes_secret_rules]' "$T/scan2.out")" = '[[]]'
ok "'# gitleaks:allow' on the secret's line does not hide it (still flagged)" test "$(rules Delta\ IP)" = '[["github-pat"]]'
ok "a complete private key block is flagged (private-key)" test "$(rules Epsilon\ Nonhttp)" = '[["private-key"]]'
ok "an unterminated key block in one note must not hide the full key of the NEXT note: first note [], next note [private-key], third (starts with the END line) []" bash -c "[[ \$(jq -c '[.[]|select(.name==\"Café Crème\" or (.name|startswith(\"RÉSUMÉ\")) or .id==\"18293041-0008-4000-8000-000000000008\")|.notes_secret_rules]' '$T/scan2.out') == '[[],[\"private-key\"],[]]' ]]"
ok "the same note scanned alone gives the same answer (batch result == per-note result)" bash -c "[[ \$('$F' --scan-notes resume | jq -c '[.[0].notes_secret_rules]') == '[[\"private-key\"]]' ]]"
ok "every record has notes_secret_rules: a sorted, deduplicated array of rule ids" jq -e 'all(.[]; (.notes_secret_rules|type)=="array" and .notes_secret_rules==(.notes_secret_rules|unique))' "$T/scan2.out"
ok "records are the normal allow-list plus notes_secret_rules only" jq -e 'all(.[]; (keys|sort)==["attachments","creation_date","field_names","field_types","folder","has_attachments","has_notes","has_password","has_totp","id","name","notes_secret_rules","password_revision_date","reprompt","revision_date","sites","type","usable","username"])' "$T/scan2.out"
for part in "${TOK1:4:12}" "${TOK1:16:12}" "${TOK1:28:12}" "${TOK2:4:12}" "${TOK2:20:16}" "$(sed -n 2p <<<"$PEMB")" "$(sed -n 1p <<<"$STRB")" "$(sed -n 5p <<<"$PEMB")"; do
  ok "no part of a fake secret in stdout or stderr: ${part:0:6}..." bash -c "! grep -qF -- '$part' '$T/scan1.out' '$T/scan2.out'"
done
ok "no scanner field (Secret, Match, Fingerprint, StartLine, REDACTED) in the output" bash -c "! grep -qE 'Secret|Match|Fingerprint|StartLine|REDACTED|Entropy' '$T/scan1.out' '$T/scan2.out'"
ok "the full run made exactly three gitleaks calls: the batch and one rescan for each of the two notes the straddling match spans (first note and the note holding its end)" bash -c "[[ \$(grep -c '^---' '$GLLOG') == 3 ]]"
ok "argv of every gitleaks call: bare --redact, --ignore-gitleaks-allow, no -c (embedded default config), stdin; no secret and no note text" bash -c "! grep '^ARGV' '$GLLOG' | grep -q -- ' -c ' && grep '^ARGV' '$GLLOG' | grep -q -- ' --redact ' && ! grep '^ARGV' '$GLLOG' | grep -q -- '--redact=' && grep '^ARGV' '$GLLOG' | grep -q -- '--ignore-gitleaks-allow' && grep '^ARGV' '$GLLOG' | grep -q -- 'stdin' && ! grep '^ARGV' '$GLLOG' | grep -qE -- '$TOK1|$TOK2|plain words|BEGIN'"
ok "the gitleaks environment holds no GITLEAKS_* variable (the ambient GITLEAKS_CONFIG* were dropped) and no secret" bash -c "! grep '^ENV:' '$GLLOG' | grep -qE 'GITLEAKS_|$TOK1|$TOK2' && grep -q '^ENV: PATH=' '$GLLOG'"
ok "the gitleaks cwd is / (root-owned: no .gitleaks.toml / .gitleaksignore the user or a repo could plant)" bash -c "grep -q '^CWD: /\$' '$GLLOG' && ! grep '^CWD:' '$GLLOG' | grep -qv '^CWD: /\$'"
if unshare -rn true 2>/dev/null; then ok "gitleaks ran in an empty network namespace (only lo)" bash -c "! grep '^IFACES' '$GLLOG' | grep -qv 'IFACES: 1$'"; else echo "SKIP network namespace check: unshare -rn does not work here"; fi
ok "no temp file or directory is created for the scan (the engine no longer imports tempfile)" bash -c "! grep -q 'tempfile' '$R/lib/bw_find.py'"
: >"$GLLOG"; chk scan-notes-one 0 env PATH="$T/glshim:$PATH" "$F" --scan-notes alpha; ok "one entry: exactly one gitleaks call" bash -c "[[ \$(grep -c '^---' '$GLLOG') == 1 ]]"
: >"$GLLOG"; chk no-flag-no-scan 0 env PATH="$T/glshim:$PATH" "$F" --type login; ok "default (no --scan-notes): gitleaks is not run and there is no notes_secret_rules key" bash -c "[[ ! -s '$GLLOG' ]] && jq -e 'all(.[]; has(\"notes_secret_rules\")|not)' '$T/out' >/dev/null"
chk scan-notes-lines 2 "$F" --scan-notes --format lines; has "usage: bw-find"
chk scan-notes-ids 2 "$F" --scan-notes --format ids
chk scan-notes-miss 6 "$F" --scan-notes no-such-thing
glshim 'echo "gitleaks internal detail dummy-detail" >&2; exit 126'
chk scan-gitleaks-fails 70 env PATH="$T/glshim:$PATH" "$F" --scan-notes; has "gitleaks failed (exit 126"; hasnot notes_secret_rules; hasnot "[]"; hasnot dummy-detail
# a failing gitleaks is never "clean". Real gitleaks exits 1 with an empty stdout on its own fatal errors; a clean run prints [] with exit 0.
for c in "exit-0-garbage:echo 'not json'; exit 0" "exit-1-empty:exit 1" "exit-1-garbage:echo 'fatal: boom dummy-detail' >&2; echo garbage; exit 1" "exit-1-empty-list:echo '[]'; exit 1" \
         "exit-0-empty:exit 0" "exit-0-object:echo '{}'; exit 0" "exit-1-object:echo '{\"RuleID\":\"x\"}'; exit 1" "exit-0-not-findings:echo '[1,2]'; exit 0"; do
  glshim "${c#*:}"
  chk "-${c%%:*}" 70 env PATH="$T/glshim:$PATH" "$F" --scan-notes; has "no usable report"; hasnot notes_secret_rules; hasnot "[]"; hasnot dummy-detail
done
glshim 'echo "[]"; exit 0'; chk -control-clean-run 0 env PATH="$T/glshim:$PATH" "$F" --scan-notes alpha; ok "control: exit 0 with [] is a clean run" isjson '.[0].notes_secret_rules==[]'
# an old gitleaks (no `stdin` command, like the Ubuntu 8.16 package: exit 1, nothing on stdout) is refused with a message naming the version
printf '#!/bin/sh\necho "Error: unknown command \\"stdin\\" for \\"gitleaks\\"" >&2\nexit 1\n' >"$T/glshim/gitleaks"
chk -old-gitleaks 70 env PATH="$T/glshim:$PATH" "$F" --scan-notes; has "needs gitleaks 8.30 or newer"; hasnot notes_secret_rules; hasnot "[]"
if [[ -x /usr/bin/gitleaks ]] && ! /usr/bin/gitleaks stdin --help 2>&1 | grep -q -- --ignore-gitleaks-allow; then
  printf '[remote "o"]\n' >/dev/null
  ok "this host's real old /usr/bin/gitleaks is refused with exit 70 (not an empty list)" bash -c "PATH=/usr/bin:/bin '$REALPY' -I -B '$R/lib/bw_find.py' 3< <(printf '%s\0' '' '[]' 0 '' '' '' '' '' json+scan-notes) <'$STUB_DIR/items.json' >'$T/out' 2>&1; rc=\$?; [[ \$rc == 70 ]] && grep -q 'needs gitleaks 8.30' '$T/out'"
else echo "SKIP real old gitleaks check: no old /usr/bin/gitleaks on this host"; fi
# No configuration the user or a repo can write is consulted. gitleaks 8.30.1 reads configuration only from --config, GITLEAKS_CONFIG,
# GITLEAKS_CONFIG_TOML and `.gitleaks.toml` / `.gitleaksignore` in its cwd (strace of a stdin scan: nothing under $HOME or $XDG_CONFIG_HOME).
# Each is planted below. Control: the plant silences a plain gitleaks run that reads it. Then bw-find --scan-notes must still report the token.
PLANT=$T/plant; mkdir -p "$PLANT" "$HOME/.config/gitleaks" "$XDG_CONFIG_HOME/gitleaks"
printf '[extend]\nuseDefault = true\n[allowlist]\nregexes = [".*"]\n' >"$PLANT/allow.toml"; seq 1 400 | sed 's/^/:github-pat:/' >"$PLANT/ignore.txt"
printf 'x\ntoken: %s\n' "$TOK1" >"$T/plant-note.txt"
plain_gl() { ( cd "$T/repo" && env -i PATH="$PATH" HOME=/nonexistent LC_ALL=C.UTF-8 "$@" "$REALGL" stdin --no-banner --redact --ignore-gitleaks-allow -l error -f json -r - <"$T/plant-note.txt" 2>/dev/null | grep -c RuleID ); }
unplant() { rm -f "$T/repo/.gitleaks.toml" "$T/repo/.gitleaksignore" "$HOME/.gitleaks.toml" "$HOME/.config/gitleaks/config.toml" "$HOME/.config/gitleaks/gitleaks.toml" "$XDG_CONFIG_HOME/gitleaks/gitleaks.toml" "$XDG_CONFIG_HOME/gitleaks/config.toml"; }
for c in cwd-toml cwd-ignore env-config env-config-toml home-xdg; do
  unplant; PE=()
  case $c in cwd-toml) cp "$PLANT/allow.toml" "$T/repo/.gitleaks.toml" ;; cwd-ignore) cp "$PLANT/ignore.txt" "$T/repo/.gitleaksignore" ;;
    env-config) PE=("GITLEAKS_CONFIG=$PLANT/allow.toml") ;; env-config-toml) PE=("GITLEAKS_CONFIG_TOML=$(cat "$PLANT/allow.toml")") ;;
    home-xdg) for f in "$HOME/.gitleaks.toml" "$HOME/.config/gitleaks/config.toml" "$HOME/.config/gitleaks/gitleaks.toml" "$XDG_CONFIG_HOME/gitleaks/gitleaks.toml" "$XDG_CONFIG_HOME/gitleaks/config.toml"; do cp "$PLANT/allow.toml" "$f"; done ;; esac
  ctl=$(plain_gl "${PE[@]}"); got=$(cd "$T/repo" && env "${PE[@]}" "$F" --scan-notes Beta 2>/dev/null | jq -c '.[0].notes_secret_rules')
  if [[ $c == home-xdg ]]; then ok "control ($c): gitleaks does not read these locations either (still finds the token with the plants in place)" test "$(plain_gl)" = 1
  else ok "control ($c): a gitleaks run that reads this location is silenced by the plant" test "$ctl" = 0; fi
  ok "($c): with the plant in place bw-find --scan-notes still reports the token (the plant has no effect)" test "$got" = '["github-pat"]'
done
unplant
# rule ids are kept only as short lowercase words
glshim 'printf %s "[{\"RuleID\":\"Evil_Text.Upper\",\"StartLine\":1,\"EndLine\":1},{\"RuleID\":\"ok-rule-1\",\"StartLine\":1,\"EndLine\":1},{\"RuleID\":\"github-pat\\n\",\"StartLine\":1,\"EndLine\":1},{\"RuleID\":\"a-65-char-id-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"StartLine\":1,\"EndLine\":1},{\"RuleID\":7,\"StartLine\":1,\"EndLine\":1}]"; exit 1\'
chk scan-ruleid-shape 0 env PATH="$T/glshim:$PATH" "$F" --scan-notes alpha; ok "a rule id that is not [a-z0-9-]{1,64} becomes unknown-rule; a short lowercase one is kept" isjson '.[0].notes_secret_rules==["ok-rule-1","unknown-rule"]'
mkdir -p "$T/mut14" "$T/mut15" "$T/mut16" "$T/mut17"; for m in mut14 mut15 mut16 mut17; do cp -r "$R/bin" "$R/lib" "$T/$m/"; done
sed -i 's/folder_name.startswith(USABLE_FOLDER + "\/")/folder_name.startswith(USABLE_FOLDER)/' "$T/mut14/lib/bw_find.py"
sed -i 's/cwd=GITLEAKS_CWD/cwd=None/' "$T/mut15/lib/bw_find.py"
sed -i 's/^RULE_SHAPE = .*/RULE_SHAPE = re.compile(r"^[A-Za-z0-9_.\\-]{1,100}$")/' "$T/mut16/lib/bw_find.py"
sed -i 's/redo.update(range(i, j + 1))/redo.add(i)/' "$T/mut17/lib/bw_find.py"
ok "mutants 14 to 17 differ from the engine" bash -c "for m in mut14 mut15 mut16 mut17; do ! cmp -s '$R/lib/bw_find.py' '$T'/\$m/lib/bw_find.py || exit 1; done"
ok "mutant 14 (usable by plain prefix): claudeX reads usable=true (the sibling check FAILS on it)" bash -c "'$T/mut14/bin/bw-find' 'sibling folder' | jq -e '.[0].usable == true' >/dev/null"
cp "$PLANT/allow.toml" "$T/repo/.gitleaks.toml"
ok "mutant 15 (cwd inherited): the planted .gitleaks.toml silences the scan (the plant check FAILS on it)" bash -c "cd '$T/repo' && [[ \$('$T/mut15/bin/bw-find' --scan-notes Beta | jq -c '.[0].notes_secret_rules') == '[]' ]]"
unplant
PATH="$T/glshim:$PATH" bash -c "cd '$T/repo' && '$T/mut16/bin/bw-find' --scan-notes alpha | jq -e '.[0].notes_secret_rules | index(\"Evil_Text.Upper\")' >/dev/null" && echo "PASS mutant 16 (old rule id shape): the odd rule id reaches the output (the shape check FAILS on it)" || { echo "FAIL mutant 16 did not leak the odd rule id"; STUB_FAILED=1; }
ok "mutant 17 (rescan only the first note): the full key after the unterminated block is missed (the unterminated-block check FAILS on it)" bash -c "[[ \$('$T/mut17/bin/bw-find' --scan-notes --type login | jq -c '[.[]|select(.name|startswith(\"RÉSUMÉ\"))|.notes_secret_rules]') == '[[]]' ]]"
# a missing gitleaks (engine called directly with a PATH that holds none; the host also has an old /usr/bin/gitleaks, so bin/bw-find's own PATH cannot be emptied)
mkdir -p "$T/emptybin"
noglrun() { # ENGINE-LIB-DIR: the raw fixture, --scan-notes, PATH without gitleaks; output in $T/out
  PATH="$T/emptybin" "$REALPY" -I -B "$1/bw_find.py" 3< <(printf '%s\0' '' "$FOLDERS" 0 '' '' '' '' '' json+scan-notes) <"$STUB_DIR/items.json" >"$T/out" 2>&1
}
chk_missing() { local rc=0; noglrun "$R/lib" || rc=$?; [[ $rc == 70 ]]; }
if chk_missing; then echo "PASS missing gitleaks: exit 70"; else echo "FAIL missing gitleaks: exit 70"; STUB_FAILED=1; fi
has "needs gitleaks"; has "not on the PATH"; hasnot notes_secret_rules; hasnot "[]"
# mutants: each must make a check above fail
mkdir -p "$T/mut6" "$T/mut7" "$T/mut8" "$T/mut9"; for m in mut6 mut7 mut8 mut9; do cp -r "$R/bin" "$R/lib" "$T/$m/"; done
sed -i 's/"--redact", "--ignore-gitleaks-allow", //' "$T/mut6/lib/bw_find.py"
sed -i -e 's/"--redact", //' -e 's/rules\[idxs\[i\]\].add(rule_of(f))/rules[idxs[i]].add(rule_of(f) + str(f.get("Secret")))/' "$T/mut7/lib/bw_find.py"
sed -i 's/^            if i != j:$/            if False:/' "$T/mut8/lib/bw_find.py"
sed -i 's/^    if exe is None:$/    if exe is None:\n        return [[] for _ in items]/' "$T/mut9/lib/bw_find.py"
ok "mutants 6 to 9 differ from the engine" bash -c "for m in mut6 mut7 mut8 mut9; do ! cmp -s '$R/lib/bw_find.py' '$T'/\$m/lib/bw_find.py || exit 1; done"
ok "mutant 6 (no --ignore-gitleaks-allow): the allow-comment note is NOT flagged (the check above FAILS on it)" bash -c "[[ \$('$T/mut6/bin/bw-find' --scan-notes 'Delta' | jq -c '[.[]|.notes_secret_rules]') == '[[]]' ]]"
ok "mutant 7 (no --redact, Secret copied): the fake token reaches the output (the no-secret check FAILS on it)" bash -c "'$T/mut7/bin/bw-find' --scan-notes Beta | grep -qF -- '${TOK1:4:12}'"
ok "mutant 8 (no straddle handling): the unterminated key block flags a note (the straddle check FAILS on it)" bash -c "[[ \$('$T/mut8/bin/bw-find' --scan-notes --type login | jq -c '[.[]|select(.name==\"Café Crème\")|.notes_secret_rules]') != '[[]]' ]]"
ok "mutant 9 (missing gitleaks gives []): exit 0 instead of 70 (the missing check FAILS on it)" bash -c "$(declare -f noglrun); REALPY='$REALPY' T='$T' FOLDERS='$FOLDERS' STUB_DIR='$STUB_DIR'; noglrun '$T/mut9/lib'"
# A wide straddle (unterminated block, 50 entries without notes, a note with a full key) takes a bounded number of gitleaks calls
cp "$STUB_DIR/items.json" "$T/items.scan"
jq -n --arg a "start
$BEGINK
$STRB" --arg z "$BEGINK
$PEMB2
$ENDK" '[range(0;52) | {"object":"item","id":("dd0e1f20-\(1000+.)-4000-8000-000000000001"),"folderId":"f1","type":1,"name":"WS \(.)","notes":(if .==0 then $a elif .==51 then $z else null end),"reprompt":0,"login":{"username":"ws","password":"REPLACE-me:dummy-secret-pw-ws","uris":[]},"fields":[],"deletedDate":null}]' >"$STUB_DIR/items.json"
mklogshim; : >"$GLLOG"; chk wide-straddle 0 env PATH="$T/glshim:$PATH" "$F" --scan-notes WS
ok "the full key at the end of a wide straddle is flagged, every other entry is []" isjson 'length==52 and ([.[]|select(.notes_secret_rules!=[])|.name]==["WS 51"]) and ([.[]|select(.name=="WS 51")|.notes_secret_rules]==[["private-key"]])'
ok "a straddle over 50 empty entries makes a bounded number of gitleaks calls (at most 4, not one per entry)" bash -c "[[ \$(grep -c '^---' '$GLLOG') -le 4 && \$(grep -c '^---' '$GLLOG') -ge 3 ]]"
cp "$T/items.scan" "$STUB_DIR/items.json"
# mutants: old exit-code handling, no capability check, per-note rescans of every entry (the earlier behaviour), no fullmatch
mkdir -p "$T/mut20" "$T/mut21" "$T/mut22" "$T/mut23"; for m in mut20 mut21 mut22 mut23; do cp -r "$R/bin" "$R/lib" "$T/$m/"; done
sed -i -e 's/^        out = json.loads(p.stdout)$/        out = json.loads(p.stdout) if p.stdout.strip() else []/' -e 's/ or (p.returncode == 1 and not out)//' "$T/mut20/lib/bw_find.py"
sed -i 's/^    check_gitleaks(exe)$/    pass/' "$T/mut21/lib/bw_find.py"
sed -i -e 's/^            scan_group(\[idxs\[k\] for k in redo\[1:\]\])$/            for k in redo[1:]:\n                scan_group([idxs[k]])/' -e 's/if n.strip()\])$/if True])/' "$T/mut22/lib/bw_find.py"
sed -i 's/RULE_SHAPE.fullmatch(r)/RULE_SHAPE.match(r)/; s/^RULE_SHAPE = re.compile(r"\[a-z0-9-\]{1,64}")/RULE_SHAPE = re.compile(r"^[a-z0-9-]{1,64}$")/' "$T/mut23/lib/bw_find.py"
ok "mutants 20 to 23 differ from the engine" bash -c "for m in mut20 mut21 mut22 mut23; do ! cmp -s '$R/lib/bw_find.py' '$T'/\$m/lib/bw_find.py || exit 1; done"
glshim 'exit 1'
ok "mutant 20 (old handling: empty stdout is [], exit 1 accepted): a gitleaks that exits 1 with nothing gives exit 0 and an empty list (the exit-code checks FAIL on it)" bash -c "PATH='$T/glshim':\$PATH '$T/mut20/bin/bw-find' --scan-notes alpha | jq -e '.[0].notes_secret_rules==[]' >/dev/null"
printf '#!/bin/sh\necho "Error: unknown command \\"stdin\\" for \\"gitleaks\\"" >&2\nexit 1\n' >"$T/glshim/gitleaks"
ok "mutant 21 (no capability check): the old gitleaks is not recognised (no 'needs gitleaks 8.30' message; the old-gitleaks check FAILS on it)" bash -c "! PATH='$T/glshim':\$PATH '$T/mut21/bin/bw-find' --scan-notes alpha 2>&1 | grep -q 'needs gitleaks 8.30'"
cp "$STUB_DIR/items.json" "$T/items.scan"; jq -n --arg a "start
$BEGINK
$STRB" --arg z "$BEGINK
$PEMB2
$ENDK" '[range(0;52) | {"object":"item","id":("dd0e1f20-\(1000+.)-4000-8000-000000000001"),"folderId":"f1","type":1,"name":"WS \(.)","notes":(if .==0 then $a elif .==51 then $z else null end),"reprompt":0,"login":{"username":"ws","password":"REPLACE-me:dummy-secret-pw-ws","uris":[]},"fields":[],"deletedDate":null}]' >"$STUB_DIR/items.json"
mklogshim; : >"$GLLOG"; PATH="$T/glshim:$PATH" "$T/mut22/bin/bw-find" --scan-notes WS >/dev/null 2>&1
ok "mutant 22 (one rescan per entry): the wide straddle takes far more than 4 calls ($(grep -c '^---' "$GLLOG")) (the bound check FAILS on it)" bash -c "[[ \$(grep -c '^---' '$GLLOG') -gt 10 ]]"
cp "$T/items.scan" "$STUB_DIR/items.json"
glshim 'printf %s "[{\"RuleID\":\"github-pat\\n\",\"StartLine\":1,\"EndLine\":1}]"; exit 1'
ok "mutant 23 (match, not fullmatch): a rule id with a trailing newline passes the shape (the shape check FAILS on it)" bash -c "PATH='$T/glshim':\$PATH '$T/mut23/bin/bw-find' --scan-notes alpha | jq -e '.[0].notes_secret_rules==[\"github-pat\\n\"]' >/dev/null"
glshim 'printf %s "[{\"RuleID\":\"github-pat\\n\",\"StartLine\":1,\"EndLine\":1}]"; exit 1'; chk newline-rule-id 0 env PATH="$T/glshim:$PATH" "$F" --scan-notes alpha; ok "a rule id with a trailing newline is unknown-rule (fullmatch)" isjson '.[0].notes_secret_rules==["unknown-rule"]'
# restore the plain search fixture for the sections below
cp "$STUB_ROOT/tests/stub/items-search.json" "$STUB_DIR/items.json"

echo "-- env: an ambient export of BWC_ITEMS must not carry the vault JSON into the python child's environment"
mkdir -p "$T/pysh"
printf '#!/bin/sh\ntr "\\0" "\\n" </proc/$$/environ | grep "^BWC_ITEMS=" | grep -c dummy-secret >>%s/envlog\nexec %s "$@"\n' "$T" "$REALPY" >"$T/pysh/python3"; chmod +x "$T/pysh/python3"
envleak() { # BW-FIND-PATH -> sets ENVRUNS (python children seen) and ENVLEAK (children whose environment holds the item JSON)
  : >"$T/envlog"; env PATH="$T/pysh:$PATH" BWC_ITEMS=AMBIENT "$1" >/dev/null 2>&1
  ENVRUNS=$(wc -l <"$T/envlog"); ENVLEAK=$(awk '{s+=$1} END{print s+0}' "$T/envlog")
}
envleak "$F"; ok "bw-find with an ambient BWC_ITEMS: python children ran ($ENVRUNS), none had the item JSON in its environment ($ENVLEAK)" bash -c "(( $ENVRUNS > 0 && $ENVLEAK == 0 ))"
mkdir -p "$T/mut3"; cp -r "$R/bin" "$R/lib" "$T/mut3/"
sed -i 's/^unset items out folders BWC_ITEMS /unset items out folders /' "$T/mut3/bin/bw-find"; sed -i 's/ BWC_FOLDERS BWC_ITEMS BWC_FIDS/ BWC_FOLDERS BWC_FIDS/' "$T/mut3/lib/bw-common.sh"
ok "mutant 3 (BWC_ITEMS not unset) differs from the tree" bash -c "! cmp -s '$R/lib/bw-common.sh' '$T/mut3/lib/bw-common.sh' && ! cmp -s '$R/bin/bw-find' '$T/mut3/bin/bw-find'"
envleak "$T/mut3/bin/bw-find"; ok "mutant 3: the ambient export reaches the python child (the check above FAILS on it): $ENVLEAK" bash -c "(( $ENVLEAK > 0 ))"

echo "-- mutants: the checks above must catch a leak at each boundary (scratch copy of the tree, the original is untouched)"
leaks_notes() { local f=$1 t; for t in uniquenotetoken sntoken; do "$f" "$t" --format ids >/dev/null 2>&1 && return 0; done; return 1; }
ok "control: the real engine returns no trashed entry" bash -c "$(declare -f engine trashed_leak); R='$R'; STUB_ROOT='$STUB_ROOT'; T='$T'; FOLDERS='$FOLDERS'; ! trashed_leak '$R/lib'"
ok "control: the real engine does not search notes" bash -c "$(declare -f leaks_notes); ! leaks_notes '$F'"
mkdir -p "$T/mut1" "$T/mut2" "$T/mut4" "$T/mut5"; for m in mut1 mut2 mut4 mut5; do cp -r "$R/bin" "$R/lib" "$T/$m/"; done
# mutant 1: the trash guard removed (a trashed entry would be matched, in any folder)
sed -i 's/^        if it.get("deletedDate") is not None:$/        if False:/' "$T/mut1/lib/bw_find.py"
ok "mutant 1 (trash guard removed) differs from the engine" bash -c "! cmp -s '$R/lib/bw_find.py' '$T/mut1/lib/bw_find.py'"
ok "mutant 1: the trashed check FAILS (a trashed entry is returned)" bash -c "$(declare -f engine trashed_leak); R='$R'; STUB_ROOT='$STUB_ROOT'; T='$T'; FOLDERS='$FOLDERS'; trashed_leak '$T/mut1/lib'"
# mutant 4: every record claims usable=true; mutant 5: --folder ignored (the whole vault is returned)
sed -i 's/^    return in_folder and reprompt_ok(item)$/    return True/' "$T/mut4/lib/bw_find.py"
sed -i 's/^            if not scope or f\["name"\] == scope or f\["name"\].startswith(scope + "\/"):$/            if True:/' "$T/mut5/lib/bw_find.py"
ok "mutant 4 (usable always true) and mutant 5 (scope ignored) differ from the engine" bash -c "! cmp -s '$R/lib/bw_find.py' '$T/mut4/lib/bw_find.py' && ! cmp -s '$R/lib/bw_find.py' '$T/mut5/lib/bw_find.py'"
ok "mutant 4: the usable checks FAIL (the entry outside claude reads usable=true)" bash -c "'$T/mut4/bin/bw-find' 'other folder' | jq -e '.[0].usable == true' >/dev/null"
ok "mutant 5: the --folder check FAILS (--folder other returns more than the 2 entries)" bash -c "[[ \$('$T/mut5/bin/bw-find' --folder other --format ids | wc -l) -gt 2 ]]"
# mutant 2: notes made searchable
sed -i -e 's/^KEY_ORDER = ("name"/KEY_ORDER = ("notes", "name"/' -e 's/^WEIGHT = {"name"/WEIGHT = {"notes": 1, "name"/' \
  -e 's/^        "type": \[norm(type_name(item))\],$/        "type": [norm(type_name(item))], "notes": [norm(item.get("notes"))],/' "$T/mut2/lib/bw_find.py"
ok "mutant 2 (notes searchable) differs from the engine" bash -c "! cmp -s '$R/lib/bw_find.py' '$T/mut2/lib/bw_find.py'"
ok "mutant 2: the never-searched checks FAIL (a notes token finds an entry)" bash -c "$(declare -f leaks_notes); leaks_notes '$T/mut2/bin/bw-find'"
stub_down
