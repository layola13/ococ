#!/bin/bash
# Differential slice 19: frozen OCaml oracle vs Rattle port,
# byte for byte. Modules: ai_llm_request (full) /
# managed_policy (full) + permission managed/wildcard subset /
# flag_service (full) + server_seed flags subset /
# ai_tool_stream (full) + ai_core parse_partial subset.
# Oracle substitutes in this directory are verbatim subset
# extracts; managed_policy.ml carries the effect_ rename
# (OCaml 5.3 keyword) and must not be plain-copied over.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/ai_llm_request.ml" "$LIB/ai_tool_stream.ml" \
   "$LIB/flag_service.ml" .
python3 gen_drivers.py
"$OCAMLC" -w -a -custom -thread -I +unix -o oracle19 \
  unix.cma threads.cma json.ml config.ml config_load.ml \
  credential.ml permission.ml managed_policy.ml server_seed.ml \
  flag_service.ml ai_core.ml ai_llm_request.ml ai_tool_stream.ml \
  oracle_main19.ml
./oracle19 > oracle19.out 2>&1
../build.sh ococ_rattle19 src/main19.rt ococ_rattle19
../ococ_rattle19 > rattle19.out 2>&1
diff oracle19.out rattle19.out
echo "DIFF_ZERO $(wc -l < oracle19.out) lines"
md5sum oracle19.out rattle19.out
