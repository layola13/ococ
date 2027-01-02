#!/bin/bash
# Differential slice 23: frozen OCaml oracle vs Rattle port,
# byte for byte. Modules: tui_slash / background_jobs /
# debug_log (full). Oracle substitute: tui_input.ml is the
# verbatim lib/tui_input.ml 61-91 subset extract; other .ml
# copied verbatim from cat-sla/lib below. The fixture
# /tmp/xhj_rattle23_fix is reset before each side.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/tui_slash.ml" "$LIB/background_jobs.ml" \
   "$LIB/global_paths.ml" "$LIB/debug_log.ml" .
{ echo '(* Oracle stub: Tui_input subset verbatim lib/tui_input.ml lines 61-91. *)'
  sed -n '61,91p' "$LIB/tui_input.ml"; } > tui_input.ml
python3 gen_drivers.py
reset_fixture() {
  rm -rf /tmp/xhj_rattle23_fix
  mkdir -p /tmp/xhj_rattle23_fix
}
"$OCAMLC" -w -a -thread -I +unix -o oracle23 \
  unix.cma threads.cma json.ml tui_input.ml tui_slash.ml \
  background_jobs.ml global_paths.ml debug_log.ml \
  oracle_main23.ml
reset_fixture
./oracle23 > oracle23.out 2>&1
../build.sh ococ_rattle23 src/main23.rt ococ_rattle23
reset_fixture
../ococ_rattle23 > rattle23.out 2>&1
diff oracle23.out rattle23.out
echo "DIFF_ZERO $(wc -l < oracle23.out) lines"
md5sum oracle23.out rattle23.out
