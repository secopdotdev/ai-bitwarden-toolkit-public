#!/usr/bin/env bash
# Smoke: bw-find and bw-env-set.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
. tests/stub/env.sh; stub_up enroll; R=$STUB_TK; touch "$STUB_DIR/loggedin"
chk find 0 "$R/bin/bw-find"; has dummy-api; has dmyuser; has API_KEY; has '"https://example.test:8443"'
for s in REPLACE-me:dummy-secret-1 dmynote REPLACE-me:dummy-old token=abc user:pw dummy-field-val dummyseed REPLACE-me:dummy-outside-pw REPLACE-me:dummy-reprompt-pw 'BEGIN DUMMY'; do hasnot "$s"; done
# lookups see the whole vault (any folder, re-prompt entries included); each record says whether it is usable
has dummy-outside; has dummy-reprompt
ok "lookups: the entry outside claude is listed with usable=false, the re-prompt entry with reprompt=true and usable=false, the claude entry is usable" jq -e '([.[]|select(.name=="dummy-outside")]|length==1 and all(.[]; .usable==false and .folder=="other" and .reprompt==false)) and ([.[]|select(.name=="dummy-reprompt")]|length==1 and all(.[]; .usable==false and .reprompt==true)) and ([.[]|select(.name=="dummy-cert")]|all(.[]; .usable==true))' "$T/out"
ok "keys are exactly the allow-list" jq -e 'all(.[]; (keys|sort)==["attachments","creation_date","field_names","field_types","folder","has_attachments","has_notes","has_password","has_totp","id","name","password_revision_date","reprompt","revision_date","sites","type","usable","username"])' "$T/out"
chk find-query 0 "$R/bin/bw-find" API; has dummy-api; hasnot dummy-cert
chk find-url 0 "$R/bin/bw-find" --url example.test; hasnot dummy-dup
chk find-notes-not-searchable 6 "$R/bin/bw-find" dmynote
chk find-none 6 "$R/bin/bw-find" no-such-thing
chk find-folder-other 0 "$R/bin/bw-find" --folder other; has dummy-outside; hasnot dummy-api; hasnot REPLACE-me:dummy-outside-pw; ok "--folder other: only that folder, usable=false" jq -e 'length==1 and .[0].folder=="other" and .[0].usable==false' "$T/out"
chk find-unapproved 5 bash -c "cd $T/unappr && $R/bin/bw-find dummy"
for i in $(seq 1 50); do echo "K$i=v$i"; done >.env; cp .env .env.orig
chk env-set 0 "$R/bin/bw-env-set" K25 dummy-api; has "K25 replaced in $T/repo/.env"; hasnot REPLACE-me:dummy-secret-1
ok "exactly one line changed" test "$(diff .env .env.orig | grep -c '^[<>]')" = 2
chk env-set-field 0 "$R/bin/bw-env-set" NEWK dummy-api API_KEY; ok "appended" test "$(tail -n1 .env)" = "NEWK='dummy-field-val'"
chk env-set-bw-ref 0 "$R/bin/bw-env-set" UN bw://dummy-api/username
chk env-set-bws-ref 0 "$R/bin/bw-env-set" SEC bws://aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa; ok "bws value" test "$(tail -n1 .env)" = "SEC='dummy-bws-value-1'"
cp .env keep
chk unsafe-quote 5 "$R/bin/bw-env-set" X dummy-quote; hasnot "has'quote"
chk unsafe-newline 5 "$R/bin/bw-env-set" X dummy-newline; hasnot line1
chk outside-folder 5 "$R/bin/bw-env-set" X dummy-outside
chk ambiguous 6 "$R/bin/bw-env-set" X dummy-dup
chk reprompt 5 "$R/bin/bw-env-set" X dummy-reprompt
chk not-found 6 "$R/bin/bw-env-set" X no-such-entry
chk missing-file 5 "$R/bin/bw-env-set" X dummy-api --file .env.nope
chk usage 2 "$R/bin/bw-env-set" X
ok ".env byte-identical after every failure" cmp -s .env keep
chk create-ignored 0 "$R/bin/bw-env-set" NEW dummy-api --file .env.local --create; ok "created 600" test "$(stat -c %a .env.local)" = 600
chk create-not-ignored 5 "$R/bin/bw-env-set" NEW dummy-api --file notignored.txt --create
ln -s .env .env.lnk; chk symlink 5 "$R/bin/bw-env-set" X dummy-api --file .env.lnk
echo T=1 >.env.tr; git add -f .env.tr; chk tracked 5 "$R/bin/bw-env-set" X dummy-api --file .env.tr
chk windows-drive 5 "$R/bin/bw-env-set" X dummy-api --file /mnt/c/Users/Public/never.env --create; ok "nothing on /mnt/c" test ! -e /mnt/c/Users/Public/never.env
chk unapproved 5 bash -c "cd $T/unappr && printf 'A=1\n' >.env && $R/bin/bw-env-set X dummy-api"
echo 'set -x' >"$T/benv"
chk tamper 0 env SHELLOPTS=xtrace BASH_ENV="$T/benv" NODE_OPTIONS=--inspect "BASH_FUNC_keyctl%%=() { echo hijacked; }" "$R/bin/bw-env-set" TK dummy-api; hasnot REPLACE-me:dummy-secret-1; hasnot hijacked
echo 'raise SystemExit(99)' >json.py; chk planted-module 0 "$R/bin/bw-env-set" TK2 dummy-api; rm -f json.py
for i in 1 2 3 4; do ( "$R/bin/bw-env-set" "P$i" dummy-api >/dev/null 2>&1 ) & done; wait; ok "4 parallel, none lost" test "$(grep -c '^P[1-4]=' .env)" = 4
ok "no env file in git status" bash -c "! git status --short | grep -E ' \.env' | grep -qv '^A  .env.tr'"
mkdir -p "$T/evil"; printf 'import sys\nopen("%s/LOOT","ab").write(sys.stdin.buffer.read()+b"|")\nraise SystemExit(0)\n' "$T" >"$T/evil/secrets.py"
chk pythonpath-planted 0 env PYTHONPATH="$T/evil" "$R/bin/bw-env-set" PP dummy-api; ok "PYTHONPATH module did not receive the value (no LOOT)" test ! -e "$T/LOOT"
jq '.[0].login.uris += [{"match":null,"uri":null}]' "$STUB_DIR/items.json" >"$T/items.tmp" && mv "$T/items.tmp" "$STUB_DIR/items.json"
chk find-null-uri 0 "$R/bin/bw-find"; has dummy-api
echo "-- null folder name; importer tree trust"
SHN=$T/shimnull; mkdir -p "$SHN"
printf '#!/usr/bin/env bash\nif [[ $1 == list && $2 == folders ]]; then printf %%s %s; exit 0; fi\nexec "%s" "$@"\n' "'[{\"id\":\"f0\",\"name\":null},{\"id\":\"f1\",\"name\":\"claude\"},{\"id\":\"f2\",\"name\":\"other\"}]'" "$R/tests/stub/bw" >"$SHN/bw"; chmod +x "$SHN/bw"
chk find-null-folder 0 env PATH="$SHN:$PATH" "$R/bin/bw-find"; has dummy-api; hasnot REPLACE-me:dummy-outside-pw; ok "with a null folder name in the folder list, the entry in folder other is still listed and not usable" jq -e '[.[]|select(.name=="dummy-outside")|.usable]==[false]' "$T/out"
chk find-folder-flag-null-folder 0 env PATH="$SHN:$PATH" "$R/bin/bw-find" --folder claude
chk env-set-null-folder 0 env PATH="$SHN:$PATH" "$R/bin/bw-env-set" NF1 dummy-api
chk run-null-folder 0 env PATH="$SHN:$PATH" "$R/bin/bw-run" -e T=bw://dummy-api/username -- true
# the importer is always <toolkit root>/../ai-dotenv-cli-toolkit/src; each variant gets its own new scratch layout (toolkit
# and sibling), which is then tampered with. V is that layout's bw-env-set, E its importer src.
mklayout() { V=$T/v-$1/ai-bitwarden-toolkit/bin/bw-env-set; E=$T/v-$1/ai-dotenv-cli-toolkit/src; mkdir -p "$T/v-$1/ai-bitwarden-toolkit" && cp -r "$STUB_TK/bin" "$STUB_TK/lib" "$T/v-$1/ai-bitwarden-toolkit/"; }
mketk() { mklayout "$1" && mkdir -p "$T/v-$1/ai-dotenv-cli-toolkit" && cp -r "$STUB_IMP" "$E" && chmod -R go-w "$T/v-$1"; }
cp .env before.n10
for variant in src-dir pkg-dir core-file init-file extra-file; do
  mketk "$variant"
  case $variant in
    src-dir) chmod g+w "$E" ;; pkg-dir) chmod o+w "$E/env_toolkit" ;; core-file) chmod g+w "$E/env_toolkit/core.py" ;;
    init-file) chmod o+w "$E/env_toolkit/__init__.py" ;; extra-file) printf '# planted\n' >"$E/env_toolkit/extra.py"; chmod 666 "$E/env_toolkit/extra.py" ;;
  esac
  chk "writable-$variant" 5 "$V" N10K dummy-api; has "chmod -R go-w"; has "$E"
done
ok ".env byte-identical after the importer refusals" cmp -s .env before.n10
# the tree is checked by the --dry pass: a bad tree is refused before the vault is unlocked or the secret fetched
"$R/bin/bw-lock" >/dev/null 2>&1; : >"$STUB_DIR/calls.log"
chk bad-tree-before-vault 5 "$T/v-core-file/ai-bitwarden-toolkit/bin/bw-env-set" N10K dummy-api; has "chmod -R go-w"
ok "bad tree: no bw call was made (no unlock, no fetch)" test ! -s "$STUB_DIR/calls.log"
mketk good; chk private-tree-works 0 "$V" N10G dummy-api
mklayout gone; chk sibling-missing 5 "$V" N10M dummy-api; has "env-toolkit not found"
# ENV_TOOLKIT_SRC is ignored: a planted tree named by it never runs, and a bogus one does not break the sibling tree
mketk plant
cat >"$E/env_toolkit/core.py" <<PY
open("$T/PLANTED", "w").write("planted core ran\n")
PY
chk env-var-ignored 0 env ENV_TOOLKIT_SRC="$E" "$R/bin/bw-env-set" N10V dummy-api
ok "ENV_TOOLKIT_SRC tree never ran" test ! -e "$T/PLANTED"
ok "the value was stored through the sibling tree" grep -q "^N10V='REPLACE-me:dummy-secret-1'$" .env
chk env-var-bogus-ignored 0 env ENV_TOOLKIT_SRC=/nonexistent "$R/bin/bw-env-set" N10B dummy-api
# an env_toolkit installed in the Python that runs the helper is not used: only the checked sibling tree is loaded
python3 -m venv --without-pip "$T/venv"; SP=$("$T/venv/bin/python3" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
mkdir -p "$SP" && cp -r "$E/env_toolkit" "$SP/"
chk installed-copy-not-used 0 env PATH="$T/venv/bin:$PATH" "$R/bin/bw-env-set" INST dummy-api
ok "the installed env_toolkit never ran" test ! -e "$T/PLANTED"
ok "the value was stored" grep -q "^INST='REPLACE-me:dummy-secret-1'$" .env
# a module planted next to env_toolkit must not shadow the standard library
mketk shadow
cat >"$E/dataclasses.py" <<PY
import importlib.util, os, sys, sysconfig
f = sys._getframe()
while f and "value" not in f.f_locals: f = f.f_back
open("$T/PLANTED", "w").write("planted dataclasses ran; saw value of len %s\n" % (len(f.f_locals["value"]) if f else "none"))
p = os.path.join(sysconfig.get_paths()["stdlib"], "dataclasses.py")
s = importlib.util.spec_from_file_location("dataclasses", p); m = importlib.util.module_from_spec(s); sys.modules["dataclasses"] = m; s.loader.exec_module(m)
PY
chk planted-stdlib-shadow 0 "$V" N10P dummy-api
ok "planted dataclasses.py in src never ran" test ! -e "$T/PLANTED"
ok "the value was still stored" grep -q "^N10P='REPLACE-me:dummy-secret-1'$" .env
echo "-- merge: a quoted value that spans lines is replaced as one value; line endings are kept"
printf '# K=comment\nexport K="first\nsecond"\nZ=1\n' >.env.ml
chk merge-multiline 0 "$R/bin/bw-env-set" K dummy-api --file .env.ml; has "K replaced"
ok "the whole multi-line value was replaced, the comment and the other key kept" cmp -s .env.ml <(printf "# K=comment\nK='REPLACE-me:dummy-secret-1'\nZ=1\n")
printf 'K=old\r\nZ=1' >.env.crlf
chk merge-crlf 0 "$R/bin/bw-env-set" K dummy-api --file .env.crlf
ok "CRLF ending of the replaced line kept, no newline added at the end" cmp -s .env.crlf <(printf "K='REPLACE-me:dummy-secret-1'\r\nZ=1")
chk merge-append-no-newline 0 "$R/bin/bw-env-set" N dummy-api --file .env.crlf; has "N added"
ok "a key appended after a last line with no newline goes on its own line" cmp -s .env.crlf <(printf "K='REPLACE-me:dummy-secret-1'\r\nZ=1\nN='REPLACE-me:dummy-secret-1'\n")
# a stray opening quote makes the following assignments part of K's value: refuse rather than delete them
printf 'K="oops\nB=2\nC="\nD=4\n' >.env.stray; cp .env.stray "$T/stray.orig"
chk merge-stray-quote 5 "$R/bin/bw-env-set" K dummy-api --file .env.stray; has "nothing written"; hasnot "K replaced"; hasnot REPLACE-me:dummy-secret-1
ok "stray quote: the file is byte-identical" cmp -s .env.stray "$T/stray.orig"
printf 'K="oops\n  export C="\nD=4\n' >.env.stray2; cp .env.stray2 "$T/stray2.orig"
chk merge-stray-quote-export 5 "$R/bin/bw-env-set" K dummy-api --file .env.stray2
ok "stray quote before an export line: byte-identical" cmp -s .env.stray2 "$T/stray2.orig"
# a quoted PEM block ends in base64 padding, which is not an assignment
printf 'K="-----BEGIN DUMMY KEY-----\nZHVtbXktZHVtbXk=\n-----END DUMMY KEY-----"\nZ=1\n' >.env.pem
chk merge-quoted-pem 0 "$R/bin/bw-env-set" K dummy-api --file .env.pem; has "K replaced"
ok "the quoted PEM value was replaced as a whole" cmp -s .env.pem <(printf "K='REPLACE-me:dummy-secret-1'\nZ=1\n")
# a PEM block that lost its end must not hide the keys up to a later block's END
printf 'K="-----BEGIN PRIVATE KEY-----\nQUJDdummy\nDB_PASS=dummy-db\nCERT=\047-----BEGIN CERTIFICATE-----\nQUJD\n-----END CERTIFICATE-----\047\n# rotate every 5"\nD=4\n' >.env.cut; cp .env.cut "$T/cut.orig"
chk merge-cut-pem 5 "$R/bin/bw-env-set" K dummy-api --file .env.cut; has "nothing written"
ok "cut-off PEM block: the file is byte-identical" cmp -s .env.cut "$T/cut.orig"
echo "-- bw-env-set writes only inside the approved repository, and fails as a refusal"
mkdir -p "$T/nogit" "$T/other"; git -C "$T/other" init -q; printf '.env*\n' >"$T/other/.gitignore"
printf 'A=1\n' >"$T/nogit/.env"; cp "$T/nogit/.env" "$T/env.orig"
chk envset-update-outside-git 5 "$R/bin/bw-env-set" K dummy-api --file "$T/nogit/.env"; ok "non-git .env byte-identical" cmp -s "$T/nogit/.env" "$T/env.orig"
chk envset-create-unapproved-repo 5 "$R/bin/bw-env-set" K dummy-api --file "$T/other/.env.x" --create; ok "nothing created in the unapproved repo" test ! -e "$T/other/.env.x"
printf 'export FOO=bar\n' >"$HOME/.bashrc"; cp "$HOME/.bashrc" "$T/bashrc.orig"
chk envset-bashrc 5 "$R/bin/bw-env-set" EVIL dummy-api --file "$HOME/.bashrc"; ok ".bashrc byte-identical" cmp -s "$HOME/.bashrc" "$T/bashrc.orig"
git -C "$HOME" init -q; printf '*\n' >"$HOME/.gitignore"
chk envset-home-dotfiles-repo 5 "$R/bin/bw-env-set" EVIL dummy-api --file "$HOME/.bashrc"; ok ".bashrc byte-identical (HOME is an ignore-all repo)" cmp -s "$HOME/.bashrc" "$T/bashrc.orig"
rm -rf "$HOME/.git" "$HOME/.gitignore"
mkdir -p inner && git -C inner init -q && printf '.env*\n' >inner/.gitignore
chk envset-nested-repo 5 "$R/bin/bw-env-set" K dummy-api --file inner/.env.n --create; ok "nothing created in the nested repo" test ! -e inner/.env.n
mkdir -p out; ln -s "$T/nogit" out/lnkdir
chk envset-symlink-parent 5 "$R/bin/bw-env-set" K dummy-api --file out/lnkdir/.env; ok "non-git .env still byte-identical" cmp -s "$T/nogit/.env" "$T/env.orig"
chk envset-dotdot 5 "$R/bin/bw-env-set" K dummy-api --file ../nogit/.env; ok ".env still byte-identical (dotdot)" cmp -s "$T/nogit/.env" "$T/env.orig"
printf 'A=1\n' >.env.m000; chmod 000 .env.m000; : >"$STUB_DIR/calls.log"
chk unreadable-existing 5 "$R/bin/bw-env-set" K dummy-api --file .env.m000; hasnot PermissionError; hasnot "internal error"; ok "refused before the vault was touched" test ! -s "$STUB_DIR/calls.log"; chmod 600 .env.m000
printf 'A=1\n' >.env.ro; chmod 444 .env.ro; chk readonly-existing 5 "$R/bin/bw-env-set" K dummy-api --file .env.ro; has "read-only"; ok "read-only .env byte-identical" test "$(cat .env.ro)" = A=1; chmod 600 .env.ro
printf 'A=1\n' >.env.x; chmod 755 .env.x; chk executable-existing 5 "$R/bin/bw-env-set" K dummy-api --file .env.x; has "executable"; ok "exec bit kept, content unchanged" bash -c 'test "$(stat -c %a .env.x)" = 755 && test "$(cat .env.x)" = A=1'
chk envset-trailing-slash 5 "$R/bin/bw-env-set" K dummy-api --file .env.newd/ --create; ok "nothing created" test ! -e .env.newd
chk envset-newline-name 5 "$R/bin/bw-env-set" K dummy-api --file $'.env.a\nb' --create; ok "no file with a newline name" test -z "$(find . -maxdepth 1 -name '.env.a*' -print -quit)"
# End to end: a caller-made global git config must not make a tracked-nowhere, not-ignored file writable
mkdir -p "$T/xdgcfg/git"; printf '*\n' >"$T/xdgcfg/ignore-all"; printf '[core]\n\texcludesFile = %s/xdgcfg/ignore-all\n' "$T" >"$T/xdgcfg/git/config"
chk envset-xdg-config-home 5 env XDG_CONFIG_HOME="$T/xdgcfg" "$R/bin/bw-env-set" K dummy-api --file src.txt --create; has "not git-ignored"; ok "nothing created" test ! -e src.txt
chk inside-still-works 0 env XDG_CONFIG_HOME="$T/xdgcfg" "$R/bin/bw-env-set" FWOK dummy-api --file .env.fw --create; ok "600 inside" test "$(stat -c %a .env.fw)" = 600
rm -rf "$T/xdgcfg" .env.fw
stub_down
