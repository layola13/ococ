#!/bin/bash
# Differential slice 20: frozen OCaml oracle vs Rattle port,
# byte for byte. Modules: tui_slot / tui_graphics /
# mcp_resilience (full) + mcp_types subset / config_wire
# (full) + snapshot state subset. Oracle substitutes in
# this directory are verbatim subset extracts (headers note
# source lines); other .ml are copied verbatim from
# cat-sla/lib below. The wire fragment uses a real FS
# fixture at /tmp/xhj_rattle20_fix, reset here; the Rattle
# side mirrors it with a fake FS.
set -eu
cd "$(dirname "$0")"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
LIB="$HOME/workspace/ococ-sla/cat-sla/lib"
cp "$LIB/json.ml" "$LIB/config_observers.ml" "$LIB/shell_select.ml" \
   "$LIB/tool_output.ml" "$LIB/which_util.ml" "$LIB/tui_util.ml" \
   "$LIB/config_wire.ml" "$LIB/tui_slot.ml" "$LIB/tui_graphics.ml" \
   "$LIB/mcp_resilience.ml" .
python3 gen_drivers.py
FIX=/tmp/xhj_rattle20_fix
rm -rf "$FIX"
mkdir -p "$FIX/home" "$FIX/data/tool-output" "$FIX/proj/sub" \
  "$FIX/proj/.git" "$FIX/plain" "$FIX/cfgdir"
for f in tool_0123456789ab_old tool_0123456789ab_new other.txt tool_short; do
  echo x > "$FIX/data/tool-output/$f"
done
touch -d '8 days ago' "$FIX/data/tool-output/tool_0123456789ab_old" \
  "$FIX/data/tool-output/other.txt" "$FIX/data/tool-output/tool_short"
touch -d '1 day ago' "$FIX/data/tool-output/tool_0123456789ab_new"
"$OCAMLC" -w -a -custom -thread -I +unix -o oracle20 \
  unix.cma threads.cma json.ml config.ml config_load.ml \
  global_paths.ml system_prompt.ml snapshot.ml tui_util.ml \
  which_util.ml shell_select.ml tool_output.ml config_observers.ml \
  config_wire.ml tui_slot.ml tui_graphics.ml mcp.ml \
  provider_bedrock.ml kv.ml sqlite_store.ml mcp_resilience.ml \
  oracle_main20.ml uname_stub.c
./oracle20 > oracle20.out 2>&1
../build.sh ococ_rattle20 src/main20.rt ococ_rattle20
../ococ_rattle20 > rattle20.out 2>&1
diff oracle20.out rattle20.out
echo "DIFF_ZERO $(wc -l < oracle20.out) lines"
md5sum oracle20.out rattle20.out
