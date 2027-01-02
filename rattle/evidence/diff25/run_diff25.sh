#!/bin/bash
# Differential slice 25: frozen OCaml oracle vs Rattle port,
# byte for byte. Modules: deps / file_access /
# oauth_refresh (full). Oracle .ml copied verbatim from
# cat-sla/lib below, except oauth_refresh_dep_message.ml
# (deterministic Identifier.ascending substitute, oracle
# shape lib/message.ml:13-53) renamed to message.ml.
# deps/file_access oracle fragments use real FS fixtures
# under /tmp (xhj_rattle25_deps_fix, fa-diff25), rebuilt
# at entry and cleaned at exit.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/credential.ml" "$LIB/which_util.ml" \
   "$LIB/deps.ml" "$LIB/file_access.ml" \
   "$LIB/oauth_refresh.ml" .
cp oauth_refresh_dep_message.ml message.ml
python3 gen_drivers.py
"$OCAMLC" -w -a -thread -I +unix -o oracle25 \
  unix.cma threads.cma json.ml message.ml credential.ml \
  which_util.ml deps.ml file_access.ml oauth_refresh.ml \
  oracle_main25.ml
./oracle25 > oracle25.out 2>&1
../build.sh ococ_rattle25 src/main25.rt ococ_rattle25
../ococ_rattle25 > rattle25.out 2>&1
diff oracle25.out rattle25.out
echo "DIFF_ZERO $(wc -l < oracle25.out) lines"
md5sum oracle25.out rattle25.out
