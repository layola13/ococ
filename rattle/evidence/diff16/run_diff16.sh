#!/bin/bash
# Differential slice 16: frozen OCaml oracle vs Rattle
# port, byte for byte. Modules: shell_result /
# auth_models / ai_media_outcomes (+ stream_sse subset of
# stream.ml). Oracle builds the Credential store for real;
# Rattle injects Credential.list with the same store-order
# entries. Tui_util decode stub copied from diff6 (fuzzy
# dependency, full tui_util needs Notty).
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/message.ml" "$LIB/credential.ml" \
   "$LIB/fuzzy_accents.ml" "$LIB/fuzzy.ml" "$LIB/stream.ml" \
   "$LIB/shell_result.ml" "$LIB/auth_models.ml" \
   "$LIB/ai_media_outcomes.ml" .
cp ../diff6/tui_util.ml .
"$OCAMLC" -w -a -thread -I +unix -o oracle16 \
  unix.cma threads.cma json.ml message.ml credential.ml \
  tui_util.ml fuzzy_accents.ml fuzzy.ml stream.ml \
  shell_result.ml auth_models.ml ai_media_outcomes.ml \
  oracle_main16.ml
./oracle16 > oracle16.out 2>&1
../build.sh ococ_rattle16 src/main16.rt ococ_rattle16
../ococ_rattle16 > rattle16.out 2>&1
diff oracle16.out rattle16.out
echo "DIFF_ZERO $(wc -l < oracle16.out) lines"
md5sum oracle16.out rattle16.out
