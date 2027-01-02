#!/bin/bash
# Differential slice 30: frozen OCaml oracle vs Rattle
# port, byte for byte. skill_discovery / openapi / qr
# (full modules). Oracle modules verbatim from cat-sla/lib;
# config_discovery/instructions/http_engine are verbatim-
# subset stubs from skill_discovery/, provider_bedrock is a
# sha256 verbatim extract and openapi_snapshot/
# web_shell_snapshot are fake-snapshot stubs from openapi/;
# per-piece probes and inc pairs in the three subdirs.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/global_paths.ml" \
   "$LIB/skill_discovery.ml" "$LIB/which_util.ml" \
   "$LIB/openapi.ml" "$LIB/qr.ml" .
cp skill_discovery/config_discovery.ml \
   skill_discovery/instructions.ml \
   skill_discovery/http_engine.ml .
cp openapi/provider_bedrock.ml openapi/openapi_snapshot.ml \
   openapi/web_shell_snapshot.ml .
python3 gen_drivers.py
"$OCAMLC" -w -a -thread -I +unix -o oracle30 \
  unix.cma threads.cma json.ml global_paths.ml \
  config_discovery.ml instructions.ml http_engine.ml \
  skill_discovery.ml which_util.ml provider_bedrock.ml \
  openapi_snapshot.ml web_shell_snapshot.ml openapi.ml \
  qr.ml oracle_main30.ml
./oracle30 > oracle30.out 2>&1
../build.sh ococ_rattle30 src/main30.rt ococ_rattle30
../ococ_rattle30 > rattle30.out 2>&1
diff oracle30.out rattle30.out
echo "DIFF_ZERO $(wc -l < oracle30.out) lines"
md5sum oracle30.out rattle30.out
