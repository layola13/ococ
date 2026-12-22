#!/usr/bin/env bash
# P2 face238 third convergence (scheme A, baseline
# relay 83612, probe relay 83613): local slim
# WwValue/WwField + JSONC parser/render/find/clone/
# exact float bits chain replacing the json crate
# JsonT/JsonTField/jsonm_parse/jsonm_to_string/
# json_find; json @import deleted (harness synced).
# No external SLA @import consumers of
# worktree_wire. Widening direct-scan scalar
# accessors measured worse (+587 lines) and was
# reverted; probe is final.
# dump-sa 224543 -> 129135 lines (8032661 ->
# 4606803 B, -42.5%), AGGCPY lines 18402 -> 6743,
# over5000 0 -> 0 peak ww_dialog_key 3541
# unchanged no raise, oracle 209 sha 0a2badca
# double-run identical, JS jitless 209/209 0 diff
# byte-identical to before.
# GAPS P2-worktree_wire-3; native pending xiaomao
# bear SA rerun after face237, WIP not PASS.
# worktree_wire object-mode differential. The oracle
# drives the real lib/worktree_wire.ml + lib/fuzzy.ml +
# lib/json.ml with stubs. P2 face17 volume
# convergence: shared ww_push_*/h_push_* helpers at
# 1402 push sites, then WwEnv/WwService/WwWiring/
# WwStore/WwSettings threaded by reference in place
# (Out carriers drop env/service/wiring/store fields;
# harness HStep/HNameStep chains in place). dump-sa
# 868826 -> 269261 lines (32734629 -> 9730969 B,
# -69.0%/-70.3%; push step 751636), fn-size over5000
# 0 -> 0 peak ww_dialog_key 3541, no raise. Oracle 209
# lines byte-identical x2 sha 0a2badca. JS node
# --jitless at --fn-size-error 5000: 209/209 0 diff,
# byte-identical to the pre-change JS output.
# P2 face166 second convergence: WwPluginScript stored
# as lossless packed text in WwStrategy/WwStrategyDef
# (decoded on demand at plugin dispatch), harness
# HStep construction shared via h_step helpers.
# dump-sa 257460 -> 224543 lines (9289003 -> 8032661 B,
# -12.8%/-13.5%), fn-size over5000 0 -> 0 peak
# ww_dialog_key 3541, no raise. Oracle 209 sha
# 0a2badca double-run; JS jitless 209/209 0 diff,
# byte-identical to before-change JS.
# WIP: native build-asm not run locally (bear SA rerun
# by xiaomao); not native PASS. ORACLE_ONLY=1 stops
# after oracle; SKIP_NATIVE=1 stops after oracle +
# dump-sa + JS.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/worktree_wire"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face238-worktree_wire}"
if [ -z "${HOME_TC:-}" ]; then
  for cand in "$HOME/workspace/toolchain-ocaml-4.14.1/root/usr" \
              "$HOME/workspace/toolchain/root/usr"; do
    if [ -x "$cand/bin/ocamlc.opt" ]; then HOME_TC="$cand"; break; fi
  done
  HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
fi
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
probe_tool() {
  for root in "$HOME/workspace/ocaml-sci-merge" \
              "$HOME/workspace/ocaml-sci-js" \
              "$REPO_ROOT/../ocaml-sci-merge" \
              "$HOME/workspace/ocaml-sci" \
              "$REPO_ROOT/../ocaml-sci"; do
    if [ -x "$root/_build/default/$1" ]; then
      echo "$root/_build/default/$1"; return
    fi
  done
  echo "$2"
}
TEST_SLA="${TEST_SLA:-$(probe_tool test/test_sla.exe \
  "$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe")}"
SA="${SA:-$(probe_tool bin/main.exe \
  "$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe")}"
if [ -z "${OCAMLLIB:-}" ]; then
  ocaml_lib="$(dirname "$(dirname "$OCAMLC")")/lib/ocaml"
  if [ -d "$ocaml_lib" ]; then OCAMLLIB="$ocaml_lib";
  else OCAMLLIB="$HOME_TC/lib/ocaml"; fi
fi
export OCAMLLIB
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
missing=0
for tool in "OCAMLC:$OCAMLC" "OCAMLRUN:$OCAMLRUN" "TEST_SLA:$TEST_SLA"; do
  if [ ! -x "${tool#*:}" ]; then
    echo "MISSING TOOL ${tool%%:*}: ${tool#*:} (set ${tool%%:*} or HOME_TC)"
    missing=1
  fi
done
[ "$missing" -eq 0 ] || exit 1
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s); step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/fuzzy.ml" \
   "$REPO_ROOT/lib/fuzzy_accents.ml" "$REPO_ROOT/lib/worktree_wire.ml" "$WORK/"
cp "$CRATE/tests/sqlite_store_stub.ml" "$WORK/sqlite_store.ml"
cp "$CRATE/tests/worktree_stub.ml" "$WORK/worktree.ml"
cp "$CRATE/tests/http_server_stub.ml" "$WORK/http_server.ml"
cp "$CRATE/tests/protocol_stub.ml" "$WORK/protocol.ml"
cp "$CRATE/tests/config_stub.ml" "$WORK/config.ml"
cp "$CRATE/tests/project_id_stub.ml" "$WORK/project_id.ml"
cp "$CRATE/tests/tui_util_stub.ml" "$WORK/tui_util.ml"
cp "$CRATE/tests/oracle_worktree_wire.ml" "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/sqlite_store.ml" "$WORK/worktree.ml" \
  "$WORK/http_server.ml" "$WORK/protocol.ml" "$WORK/config.ml" \
  "$WORK/project_id.ml" "$WORK/tui_util.ml" "$WORK/fuzzy_accents.ml" \
  "$WORK/fuzzy.ml" "$WORK/worktree_wire.ml" "$WORK/oracle.ml" > "$EVIDENCE/worktree_wire_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/worktree_wire_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/worktree_wire_ocaml.txt" \
  2> "$EVIDENCE/worktree_wire_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/worktree_wire_oracle_err.log"; exit 1; }
sed -i "s|\"directory\":\"$REPO_ROOT\"|\"directory\":\"/host/cwd\"|g" \
  "$EVIDENCE/worktree_wire_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/worktree_wire_ocaml.txt")"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/worktree_wire_harness.sla" \
  > "$EVIDENCE/worktree_wire_unit.sa" 2> "$EVIDENCE/worktree_wire_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/worktree_wire_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/worktree_wire_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/worktree_wire_unit.sa" \
  -o "$EVIDENCE/worktree_wire_harness.mjs") \
  2> "$EVIDENCE/worktree_wire_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/worktree_wire_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/worktree_wire_harness.mjs" \
  > "$EVIDENCE/worktree_wire_js.txt" 2> "$EVIDENCE/worktree_wire_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/worktree_wire_js.err"; exit 1; }
if diff -u "$EVIDENCE/worktree_wire_ocaml.txt" "$EVIDENCE/worktree_wire_js.txt" \
     > "$EVIDENCE/worktree_wire_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/worktree_wire_js.txt") lines, 0 diff"
else
  echo "FAIL worktree_wire JS differential"
  head -60 "$EVIDENCE/worktree_wire_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
echo "native leg: bear SA rerun by xiaomao (not run locally, WIP not PASS)"
