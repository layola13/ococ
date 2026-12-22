#!/usr/bin/env bash
# bus object-mode differential: oracle (lib/json.ml +
# lib/bus.ml) vs SLA port.
# P2 face51 volume convergence: shared bu_push_*/
# h_push_* helpers at 101 push sites; dump-sa 300077
# -> 289030 lines (-3.7%), fn-size over5000 0 peak
# jsonm_object_fields 3445. Oracle 142 sha d32997a0
# double-run; JS jitless 142/142 0 diff.
# P2 face169 second convergence: JsonE event data ->
# lossless packed text (bu_pack_json, N|T|F|R<raw>;|
# S<len>:|A/O count; duplicate keys/raw number text
# preserved, packed direct readers bu_packed_text /
# bu_packed_string_field / bu_packed_field_span,
# harness packed builders, clone_json family deleted)
# + BuBus/BuRouting & in-place (listen/unlisten/seed/
# subscribe/route/publish/publish_all/replay, outcome
# carriers drop bus/routing fields, subscribe -> i64,
# route -> scopes); dump-sa 277229 -> 198753 lines
# (9984693 -> 7089189 B, -28.3%/-29.0%), own
# src+harness 150418 -> 72755, fn-size over5000 0
# peak jval_clone 3427 (import), AGGCPY 27538 ->
# 19743. Oracle 142 sha d32997a0 double-run; JS
# jitless 142/142 0 diff byte-identical to before.
# Runner: JS leg + toolchain probes modernized.
# P2 face229 third convergence (scheme A, recon
# relay 83054, baseline relay 83064, probe relay
# 83068): local slim BuValue/BuField replace
# JsonE/JsonEPair, json @import deleted (no
# external SLA consumers; bu_pack_json parameter
# type changes &JsonE -> &BuValue, packed format
# unchanged); widened deliver/scopes/owners/seq
# value threading to & in place with harness
# holders; dump-sa 198753 -> 71846 lines
# (7089189 -> 2548151 B, -63.9%), probe 73970
# (-62.8%), AGGCPY lines 19743 -> 4926,
# over5000 0 -> 0 peak jval_clone 3427 (import)
# -> bu_scopes_of 2132 no raise, oracle 142 sha
# d32997a0 double-run identical, JS jitless
# 142/142 0 diff byte-identical to before,
# runner gained oracle double-run; GAPS
# P2-bus-3; native pending xiaomao bear SA rerun
# after face228, WIP not PASS.
# ORACLE_ONLY=1 stops after oracle; SKIP_NATIVE=1
# stops after oracle + dump-sa + JS.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/bus"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face229-bus}"
if [ -z "${HOME_TC:-}" ]; then
  for cand in "$HOME/workspace/toolchain-ocaml-4.14.1/root/usr" \
              "$HOME/workspace/toolchain/root/usr"; do
    if [ -x "$cand/bin/ocamlopt.opt" ]; then HOME_TC="$cand"; break; fi
  done
  HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
fi
OCAMLOPT="${OCAMLOPT:-$HOME_TC/bin/ocamlopt.opt}"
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
  ocaml_lib="$(dirname "$(dirname "$OCAMLOPT")")/lib/ocaml"
  if [ -d "$ocaml_lib" ]; then OCAMLLIB="$ocaml_lib";
  else OCAMLLIB="$HOME_TC/lib/ocaml"; fi
fi
export OCAMLLIB
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
missing=0
for tool in "OCAMLOPT:$OCAMLOPT" "TEST_SLA:$TEST_SLA" "SA:$SA"; do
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
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/bus.ml" "$WORK/"
cp "$CRATE/tests/bus_oracle.ml" "$WORK/oracle.ml"
(cd "$WORK" && timeout 120 "$OCAMLOPT" -thread -I "$WORK" \
  unix.cmxa threads.cmxa json.ml bus.ml oracle.ml -o oracle) \
  > "$EVIDENCE/bus_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/bus_oracle_build.log"; exit 1; }
timeout 120 "$WORK/oracle" > "$EVIDENCE/bus_ocaml.txt" \
  2> "$EVIDENCE/bus_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/bus_oracle_err.log"; exit 1; }
timeout 120 "$WORK/oracle" > "$EVIDENCE/bus_ocaml2.txt" \
  2> "$EVIDENCE/bus_oracle_err2.log" \
  || { echo "ORACLE RUN2 FAILED"; tail -5 "$EVIDENCE/bus_oracle_err2.log"; exit 1; }
cmp "$EVIDENCE/bus_ocaml.txt" "$EVIDENCE/bus_ocaml2.txt" \
  || { echo "ORACLE DOUBLE-RUN MISMATCH"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/bus_ocaml.txt")"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/bus_harness.sla" \
  > "$EVIDENCE/bus_unit.sa" 2> "$EVIDENCE/bus_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/bus_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/bus_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/bus_unit.sa" \
  -o "$EVIDENCE/bus_harness.mjs") \
  2> "$EVIDENCE/bus_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/bus_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/bus_harness.mjs" \
  > "$EVIDENCE/bus_js.txt" 2> "$EVIDENCE/bus_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/bus_js.err"; exit 1; }
if diff -u "$EVIDENCE/bus_ocaml.txt" "$EVIDENCE/bus_js.txt" \
     > "$EVIDENCE/bus_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/bus_js.txt") lines, 0 diff"
else
  echo "FAIL bus JS differential"
  head -60 "$EVIDENCE/bus_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
echo "native leg: bear SA rerun by xiaomao (not run locally, WIP not PASS)"
