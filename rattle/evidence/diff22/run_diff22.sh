#!/bin/bash
# Differential slice 22: frozen OCaml oracle vs Rattle port,
# byte for byte. Modules: bus / session_blob / fs_search
# (full), plus mime base64 subset. Oracle substitutes in
# this directory: provider_bedrock.ml is the verbatim
# sha256 subset extract (lib/provider_bedrock.ml 47-186),
# tool_glob.ml is the rg seam double (rg_outcome type
# verbatim), tui_util.ml is the diff6 decode subset; other
# .ml copied verbatim from cat-sla/lib below. The fixture
# /tmp/xhj_rattle22_fix is reset before each side; both
# sides run on the real FS.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/bus.ml" "$LIB/message.ml" \
   "$LIB/message_json.ml" "$LIB/mime.ml" "$LIB/session_blob.ml" \
   "$LIB/fuzzy.ml" "$LIB/fuzzy_accents.ml" "$LIB/fs_search.ml" .
{ echo '(* Oracle stub: Provider_bedrock sha256 subset verbatim lib/provider_bedrock.ml lines 47-186. *)'
  sed -n '47,186p' "$LIB/provider_bedrock.ml"; } > provider_bedrock.ml
cp ../diff6/tui_util.ml .
python3 gen_drivers.py
reset_fixture() {
  FIX=/tmp/xhj_rattle22_fix
  rm -rf "$FIX"
  mkdir -p "$FIX/tree/src" "$FIX/tree/test" "$FIX/tree/.git" \
    "$FIX/plain/src" "$FIX/plain/test" \
    "$FIX/rgtree" "$FIX/rgtree2" "$FIX/rgtree3" "$FIX/rgtree4/walkdir"
  for d in tree plain; do
    printf x > "$FIX/$d/src/main.ml"
    printf x > "$FIX/$d/src/foo_bar.ml"
    printf x > "$FIX/$d/test/test_main.ml"
    printf x > "$FIX/$d/README.md"
    printf x > "$FIX/$d/.gitignore"
  done
  printf x > "$FIX/tree/.git/config"
  printf x > "$FIX/rgtree/walk.txt"
  printf x > "$FIX/rgtree4/walkdir/walk.txt"
  printf x > "$FIX/rgtree4/top.txt"
  ln -s src/main.ml "$FIX/plain/link.ml"
  ln -s src "$FIX/plain/linkdir"
}
"$OCAMLC" -w -a -thread -I +unix -o oracle22 \
  unix.cma threads.cma json.ml bus.ml message.ml message_json.ml \
  mime.ml provider_bedrock.ml session_blob.ml tui_util.ml \
  fuzzy_accents.ml fuzzy.ml tool_glob.ml fs_search.ml \
  oracle_main22.ml
reset_fixture
HOME=/root ./oracle22 > oracle22.out 2>&1
../build.sh ococ_rattle22 src/main22.rt ococ_rattle22
reset_fixture
../ococ_rattle22 > rattle22.out 2>&1
diff oracle22.out rattle22.out
echo "DIFF_ZERO $(wc -l < oracle22.out) lines"
md5sum oracle22.out rattle22.out
