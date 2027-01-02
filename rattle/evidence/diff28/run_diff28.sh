#!/bin/bash
# Differential slice 28: frozen OCaml oracle vs Rattle
# port, byte for byte. Modules: generation (full) /
# tool_schema_projection (full) / tui_util remainder
# (timing/clamp/utf8 + 1657-2291, full-module closure).
# Oracle modules verbatim from cat-sla/lib; per-piece
# probes and inc pairs in generation/ tsp/ tui/.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/generation.ml" \
   "$LIB/tool_schema_projection.ml" "$LIB/tui_util.ml" .
python3 gen_drivers.py
"$OCAMLC" -w -a -thread -I +unix -o oracle28 \
  unix.cma threads.cma json.ml generation.ml \
  tool_schema_projection.ml tui_util.ml oracle_main28.ml
./oracle28 > oracle28.out 2>&1
../build.sh ococ_rattle28 src/main28.rt ococ_rattle28
../ococ_rattle28 > rattle28.out 2>&1
diff oracle28.out rattle28.out
echo "DIFF_ZERO $(wc -l < oracle28.out) lines"
md5sum oracle28.out rattle28.out
