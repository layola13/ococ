#!/usr/bin/env bash
# P2 face237 third convergence (scheme A expanded scope,
# xiaomao DM 83571, baseline relay 83558, probe relay
# 83578): local slim PoValue/PoField + JSONC parser/
# render/find/clone/exact float bits chain in the
# ai_tool_stream layer shared by ai_tool_stream,
# ai_freeform and provider_openai (harnesses synced),
# replacing JsonT/JsonTField/jsonm_parse/
# jsonm_to_string/json_find/json_t_clone*/
# jsone_parse_number_bits; json @import deleted in all
# three crates (json family entered via the af/at chain
# too). ai_freeform's only SLA consumer is
# provider_openai, ai_tool_stream's only ai_freeform;
# provider_openai public surface unchanged. Widening
# pov_find_string direct-scan measured worse (+220
# lines) and was reverted; probe is final.
# dump-sa 387993 -> 292588 lines (14108234 -> 10560906
# B, -24.6%), AGGCPY lines 33898 -> 22239, over5000
# 0 -> 0 peak h_section4 4734 unchanged no raise,
# oracle 1224 sha 10eabb4c double-run identical, JS
# jitless 1224/1224 0 diff byte-identical to before;
# ai_tool_stream unit 61858 lines JS 59/59, ai_freeform
# unit 125965 lines JS 2271/2271, both 0 diff.
# GAPS P2-provider_openai-3; native pending xiaomao
# bear SA rerun after face236, WIP not PASS.
# provider_openai object-mode differential. The oracle drives the
# real lib/provider_openai.ml + real lib/json.ml, lib/mime.ml,
# lib/stream.ml, lib/ai_tool_stream.ml, lib/ai_freeform.ml over
# verbatim-extraction stubs (message_stub.ml: Message.json type;
# turn_stub.ml: finish/usage/event + with_raw; ai_core_stub.ml:
# Allow/parse_partial/Media/Content_part/Cache_policy) and the
# scripted provider_error face (provider_error_stub.ml), mirrored
# by the SLA harness PoPeScript (GAPS.md ADnext-provider_openai-1..4).
# AD12 coverage expansion: oracle 548 -> 1224 lines (json/media/
# lower/detect/cache/body/classify/usage/reasoning/stream/sse
# edges), JS leg verified 1224/1224 0 diff locally (node
# --jitless). P2 face8 volume convergence: shared po_push_*/
# h_push_* helpers (~519 sites), lossless packed-Str slimming
# of Json aggregate fields (PoTool input_schema/native,
# PoToolCall input/native, PoPart/PoReasoningPart native,
# PoEvent input/native, PoRequest metadata, PoJsonResult
# value, PoJsonListResult values, PoMarkers), mechanical
# splitting; dump-sa 1459637 -> 742102 lines (-49.2%),
# fn-size over5000 41 -> 0 peak 4851, no raise (110000 ->
# 5000).
# P2 face162 second volume convergence: packed direct
# readers/builders replace typed Json on parse/step/lower/
# body paths, cache Vec/request by-reference in place,
# dead typed unpack helpers deleted; dump-sa 686468 ->
# 556814 lines (-18.9%), fn-size over5000 0 -> 0 peak
# 4851 (import), oracle 1224 double-run, JS 1224/1224.
# WIP: native build-asm not yet run locally (bear SA rerun by
# xiaomao); this script must not be read as native PASS.
# ORACLE_ONLY=1 stops after the oracle leg; SKIP_NATIVE=1 stops
# after oracle + dump-sa + JS.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/provider_openai"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face237-provider_openai}"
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
if [ ! -x "$SA" ]; then
  echo "WARNING SA not found: $SA (set SA; JS/native legs will fail)"
fi
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$CRATE/tests/message_stub.ml" "$WORK/message.ml"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/mime.ml" "$REPO_ROOT/lib/stream.ml" "$WORK/"
cp "$CRATE/tests/ai_core_stub.ml" "$WORK/ai_core.ml"
cp "$REPO_ROOT/lib/ai_tool_stream.ml" "$REPO_ROOT/lib/ai_freeform.ml" "$WORK/"
cp "$CRATE/tests/turn_stub.ml" "$WORK/turn.ml"
cp "$CRATE/tests/provider_error_stub.ml" "$WORK/provider_error.ml"
cp "$REPO_ROOT/lib/provider_openai.ml" "$WORK/"
cp "$CRATE/tests/provider_openai_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/message.ml" "$WORK/json.ml" "$WORK/mime.ml" "$WORK/stream.ml" \
  "$WORK/ai_core.ml" "$WORK/ai_tool_stream.ml" "$WORK/ai_freeform.ml" \
  "$WORK/turn.ml" "$WORK/provider_error.ml" \
  "$WORK/provider_openai.ml" \
  "$WORK/provider_openai_oracle.ml" \
  > "$EVIDENCE/provider_openai_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/provider_openai_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/provider_openai_ocaml.txt" 2> "$EVIDENCE/provider_openai_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/provider_openai_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/provider_openai_ocaml.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 180 "$TEST_SLA" --dump-sa "$CRATE/tests/provider_openai_harness.sla" > "$EVIDENCE/provider_openai_unit.sa" 2> "$EVIDENCE/provider_openai_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/provider_openai_dump.err"; exit 1; }
cp "$EVIDENCE/provider_openai_unit.sa" "$WORK/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/provider_openai_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/provider_openai_unit.sa" \
  -o "$EVIDENCE/provider_openai_harness.mjs") \
  2> "$EVIDENCE/provider_openai_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/provider_openai_buildjs.err"; exit 1; }
timeout 180 node --jitless --max-old-space-size=4096 \
  "$EVIDENCE/provider_openai_harness.mjs" \
  > "$EVIDENCE/provider_openai_js.txt" \
  2> "$EVIDENCE/provider_openai_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/provider_openai_js.err"; exit 1; }
if diff -u "$EVIDENCE/provider_openai_ocaml.txt" \
     "$EVIDENCE/provider_openai_js.txt" \
     > "$EVIDENCE/provider_openai_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/provider_openai_js.txt") lines, 0 diff"
else
  echo "FAIL provider_openai JS differential"
  head -60 "$EVIDENCE/provider_openai_js_diff.txt"
  exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
out = ["// generated: runtime externs + main real signature (73097)",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 180 "$SA" --fn-size-error 5000 build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 300 "$SA" --fn-size-error 5000 build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/provider_openai_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/provider_openai_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/provider_openai_sla.txt" 2> "$EVIDENCE/provider_openai_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/provider_openai_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/provider_openai_sla.txt")"

if diff -u "$EVIDENCE/provider_openai_ocaml.txt" "$EVIDENCE/provider_openai_sla.txt" > "$EVIDENCE/provider_openai_diff.txt"; then
  echo "PASS provider_openai object-mode differential: $(wc -l < "$EVIDENCE/provider_openai_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/provider_openai_verdict.txt"
else
  echo "FAIL provider_openai object-mode differential" | tee "$EVIDENCE/provider_openai_verdict.txt"
  head -60 "$EVIDENCE/provider_openai_diff.txt"
  exit 1
fi
step "done"
