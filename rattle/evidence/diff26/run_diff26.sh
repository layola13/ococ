#!/bin/bash
# Differential slice 26: frozen OCaml oracle vs Rattle
# port, byte for byte. Module: plugin_transform domain
# segments (oracle lines 1-572 and 816-1174; State
# 573-815 covered by slices 10/17, batch FIFO notify
# order re-covered here through apply_snapshot events).
# Oracle .ml copied verbatim from cat-sla/lib below.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/plugin_transform.ml" .
python3 gen_drivers.py
"$OCAMLC" -w -a -thread -I +unix -o oracle26 \
  unix.cma threads.cma json.ml plugin_transform.ml \
  oracle_main26.ml
./oracle26 > oracle26.out 2>&1
../build.sh ococ_rattle26 src/main26.rt ococ_rattle26
../ococ_rattle26 > rattle26.out 2>&1
diff oracle26.out rattle26.out
echo "DIFF_ZERO $(wc -l < oracle26.out) lines"
md5sum oracle26.out rattle26.out
