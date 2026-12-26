#!/usr/bin/env bash
# bw-help and the single guide (AGENT-GUIDE.md). No vault, no stubs, no network.
cd "$(dirname "$(readlink -f "$0")")/.." || exit 1
fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }
n=$(wc -c <AGENT-GUIDE.md)
(( n <= 3000 )) && ok "guide is $n B (max 3000)" || bad "guide is $n B (max 3000)"
miss=0
for t in $(grep -oE 'bw-[a-z][a-z-]*[a-z]' AGENT-GUIDE.md | sort -u); do [[ -f bin/$t ]] || { echo "  no bin/$t"; miss=1; }; done
(( miss == 0 )) && ok "every bw-* token in the guide exists in bin/" || bad "guide names a command missing from bin/"
out=$(env -i PATH=/usr/bin:/bin bin/bw-help --list </dev/null); rc=$?
[[ $rc == 0 ]] && ok "--list exits 0" || bad "--list exit $rc"
for f in bin/bw-*; do s=${f##*/}; l=$(grep -m1 '^#: ' "$f"); [[ $'\n'"$out"$'\n' == *$'\n'"${l#'#: '}"$'\n'* ]] && ok "--list covers $s" || bad "--list misses $s"; done
[[ $(env -i PATH=/usr/bin:/bin bin/bw-help </dev/null | cmp - AGENT-GUIDE.md; echo $?) == 0 ]] && ok "no argument prints AGENT-GUIDE.md" || bad "no argument differs from AGENT-GUIDE.md"
[[ $(env -i PATH=/usr/bin:/bin bin/bw-help bw-status </dev/null) == "$(env -i PATH=/usr/bin:/bin bin/bw-status --help </dev/null)" ]] && ok "bw-help bw-status equals bw-status --help" || bad "bw-help bw-status differs"
for a in ../x bw-nope BW-find "bw-find x" /bin/ls; do
  env -i PATH=/usr/bin:/bin bin/bw-help "$a" >/dev/null 2>&1 </dev/null; rc=$?
  [[ $rc == 2 ]] && ok "bw-help $a exits 2" || bad "bw-help $a exit $rc (want 2)"
done
env -i PATH=/usr/bin:/bin bin/bw-help bw-find x >/dev/null 2>&1 </dev/null; rc=$?
[[ $rc == 2 ]] && ok "bw-help bw-find x (two arguments) exits 2" || bad "bw-help bw-find x exit $rc (want 2)"
for a in ../AGENT-GUIDE.md ../tests/README.md; do
  env -i PATH=/usr/bin:/bin bin/bw-help "$a" >/dev/null 2>&1 </dev/null; rc=$?
  [[ $rc == 2 ]] && ok "bw-help $a (exists outside bin/) exits 2" || bad "bw-help $a exit $rc (want 2)"
done
H=$(mktemp -d); trap 'rm -rf "$H"' EXIT; cp -a bin AGENT-GUIDE.md "$H"/
ln -s bw-status "$H/bin/bw-link"; cp "$H/bin/bw-status" "$H/bin/bw-Upper"; mkdir "$H/bin/bw-d"
for a in bw-link bw-Upper bw-d/../bw-status; do
  env -i PATH=/usr/bin:/bin "$H/bin/bw-help" "$a" >/dev/null 2>&1 </dev/null; rc=$?
  [[ $rc == 2 ]] && ok "bw-help $a (exists in bin/) exits 2" || bad "bw-help $a exit $rc (want 2)"
done
[[ $(wc -l <<<"$out") == $(ls bin/bw-* | wc -l) ]] && ok "--list prints one line per command" || bad "--list line count differs from bin/bw-*"
hits=$(rg -n -i "(never|don't|do not|not to)[^.]{0,20}bw-find --help" AGENT-GUIDE.md README.md docs/AGENT-SEARCH.md docs/INDEX.md docs/USER-GUIDE.md); rc=$?
case $rc in 1) ok "no bw-find --help ban in the docs";; 0) bad "bw-find --help ban remains: $hits";; *) bad "rg failed (rc $rc)";; esac
exit $fail
