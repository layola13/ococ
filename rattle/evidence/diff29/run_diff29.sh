#!/bin/bash
# Differential slice 29: frozen OCaml oracle vs Rattle
# port, byte for byte. json float_of_string_opt leading
# C isspace fix (+ generation duration VT cases after
# wrapper removal) / usage_limits / server9 / ai_speech
# (full modules). Oracle modules verbatim from cat-sla/lib;
# credential/identity/connect are verbatim-subset stubs
# from usage_limits/; per-piece probes and inc pairs in
# jsonfix/ usage_limits/ server9/ ai_speech/.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/generation.ml" "$LIB/usage_limits.ml" \
   "$LIB/server9.ml" "$LIB/ai_speech.ml" .
cp usage_limits/credential.ml usage_limits/identity.ml \
   usage_limits/connect.ml .
python3 gen_drivers.py
"$OCAMLC" -w -a -thread -I +unix -o oracle29 \
  unix.cma threads.cma json.ml credential.ml identity.ml \
  connect.ml generation.ml usage_limits.ml server9.ml \
  ai_speech.ml oracle_main29.ml
./oracle29 > oracle29.out 2>&1
../build.sh ococ_rattle29 src/main29.rt ococ_rattle29
../ococ_rattle29 > rattle29.out 2>&1
diff oracle29.out rattle29.out
echo "DIFF_ZERO $(wc -l < oracle29.out) lines"
md5sum oracle29.out rattle29.out
