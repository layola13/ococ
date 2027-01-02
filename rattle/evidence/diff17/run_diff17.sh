#!/bin/bash
# Differential slice 17: frozen OCaml oracle vs Rattle
# port, byte for byte. Modules: tool_output (real FS
# fixture /tmp/xhj_rattle17_tool, Rattle fake FS mirror,
# graphemes injected test double; oracle tui_util.ml here
# is the graphemes dependency subset extracted verbatim) /
# credential (full module, store included) /
# plugin_transform State group machinery.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/message.ml" "$LIB/credential.ml" \
   "$LIB/tool_output.ml" "$LIB/plugin_transform.ml" .
python3 gen_drivers.py
"$OCAMLC" -w -a -thread -I +unix -o oracle17 \
  unix.cma threads.cma json.ml message.ml credential.ml \
  tui_util.ml tool_output.ml plugin_transform.ml \
  oracle_main17.ml
./oracle17 > oracle17.out 2>&1
../build.sh ococ_rattle17 src/main17.rt ococ_rattle17
../ococ_rattle17 > rattle17.out 2>&1
diff oracle17.out rattle17.out
echo "DIFF_ZERO $(wc -l < oracle17.out) lines"
md5sum oracle17.out rattle17.out
