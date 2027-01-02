#!/bin/bash
# Differential slice 18: frozen OCaml oracle vs Rattle port,
# byte for byte. Modules: config_observers (full; Config.t
# subset + Snapshot transform extract substitutes in this
# directory) / media_limit + Mime.essence + media_limit_wire
# (full) / tui_util graphemes full table (verbatim extract
# incl. skin-tone extend row missed by diff17 extract).
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/message.ml" "$LIB/mime.ml" \
   "$LIB/media_limit.ml" "$LIB/media_limit_wire.ml" \
   "$LIB/config_observers.ml" "$LIB/tool_output.ml" \
   "$LIB/shell_select.ml" "$LIB/which_util.ml" .
python3 gen_drivers.py
"$OCAMLC" -w -a -custom -thread -I +unix -o oracle18 \
  unix.cma threads.cma json.ml message.ml mime.ml \
  media_limit.ml media_limit_wire.ml config.ml snapshot.ml \
  tui_util.ml which_util.ml shell_select.ml tool_output.ml \
  config_observers.ml oracle_main18.ml uname_stub.c
./oracle18 > oracle18.out 2>&1
../build.sh ococ_rattle18 src/main18.rt ococ_rattle18
../ococ_rattle18 > rattle18.out 2>&1
diff oracle18.out rattle18.out
echo "DIFF_ZERO $(wc -l < oracle18.out) lines"
md5sum oracle18.out rattle18.out
