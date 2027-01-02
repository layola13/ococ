#!/bin/bash
# Differential slice 27: frozen OCaml oracle vs Rattle
# port, byte for byte. Modules: identity_wire (full;
# Identity/Mcp_wiring subsets verbatim-extracted into
# identity.ml/mcp_wiring.ml stubs by gen_stubs.py, other
# dependency shapes stubbed) / jsonc_edit + config_update
# (full, oracle verbatim; Global_paths/Config_discovery
# stub subsets) / tui_util width-ansi-path segment
# (oracle 50-88 + 937-1656 over the diff18 graphemes
# extract). Oracle update() runs on real FS fixtures
# under /tmp/xhj_rattle27_*; Rattle side mirrors with a
# fake FS.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
python3 gen_stubs.py >/dev/null
cp "$LIB/json.ml" "$LIB/jsonc_edit.ml" "$LIB/config_update.ml" \
   "$LIB/identity_wire.ml" .
python3 gen_drivers.py
"$OCAMLC" -w -a -thread -I +unix -o oracle27 \
  unix.cma threads.cma json.ml credential.ml auth_models.ml \
  auth_login.ml connect.ml oauth_exec.ml identity.ml config.ml \
  mcp.ml mcp_wiring.ml global_paths.ml config_discovery.ml \
  jsonc_edit.ml config_update.ml identity_wire.ml tui_util.ml \
  oracle_main27.ml
./oracle27 > oracle27.out 2>&1
../build.sh ococ_rattle27 src/main27.rt ococ_rattle27
../ococ_rattle27 > rattle27.out 2>&1
diff oracle27.out rattle27.out
echo "DIFF_ZERO $(wc -l < oracle27.out) lines"
md5sum oracle27.out rattle27.out
