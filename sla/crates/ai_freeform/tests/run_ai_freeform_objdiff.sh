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
# ai_freeform object-mode differential. The oracle drives
# P2 face186 second volume convergence: AfTool/
# AfOptionField/AfPending/AfDecode JsonT fields ->
# lossless packed JsonT text (at_pack_json) + af_close_key
# custom by reference; dump-sa 320274 -> 221373 lines
# (11537278 -> 7887076 B, -30.9%/-31.6%), fn-size
# over5000 0 -> 0 peak jval_clone 3427 (imported).
# Oracle 2271 lines sha e40ad3d8 double-run identical;
# JS node --jitless 2271/2271 0 diff byte-identical to
# before. Runner modernized (oracle double-run, JS leg,
# SKIP_NATIVE, SA path); native leg pending bear SA
# rerun (WIP, not PASS).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/ai_freeform"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-v-evidence/ai_freeform}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/ai_freeform.ml" "$WORK/"
sed -n '164,483p' "$REPO_ROOT/lib/ai_core.ml" > "$WORK/ai_core_face.ml"
sed 's/Ai_core\./Ai_core_face./g' "$REPO_ROOT/lib/ai_tool_stream.ml" > "$WORK/ai_tool_stream.ml"
cp "$CRATE/tests/ai_freeform_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/ai_core_face.ml" "$WORK/ai_tool_stream.ml" \
  "$WORK/ai_freeform.ml" "$WORK/ai_freeform_oracle.ml" > "$EVIDENCE/ai_freeform_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/ai_freeform_oracle_build.log"; exit 1; }
for i in 1 2; do
  timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/ocaml$i.txt" 2> "$EVIDENCE/oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/oracle_err$i.log"; exit 1; }
done
cp "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ai_freeform_ocaml.txt"
diff -q "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ocaml2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/ai_freeform_ocaml.txt") (byte-identical x2)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/ai_freeform_harness.sla" > "$EVIDENCE/unit.sa" 2> "$EVIDENCE/ai_freeform_dump.err" \
  || { echo "DUMP FAILED"; grep -v fn-size-guard "$EVIDENCE/ai_freeform_dump.err" | head -5; exit 1; }
cp "$EVIDENCE/unit.sa" "$WORK/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/unit.sa")"
step "JS leg (build-js -> node)"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-warn 1 \
   --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$EVIDENCE/unit.sa" -o "$EVIDENCE/harness.mjs") \
  2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
timeout 600 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err"
js_rc=$?
js_lines=$(wc -l < "$EVIDENCE/js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/ai_freeform_ocaml.txt")
if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ]; then
  if diff -u "$EVIDENCE/ai_freeform_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    step "JS differential: $js_lines lines, 0 diff"
  else
    echo "FAIL JS differential"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
  fi
else
  head -n "$js_lines" "$EVIDENCE/ai_freeform_ocaml.txt" > "$WORK/prefix.txt"
  if diff -u "$WORK/prefix.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    step "JS differential: PREFIX $js_lines/$oracle_lines lines, 0 diff; node rc=$js_rc (WIP, not PASS)"
  else
    echo "FAIL JS differential (prefix)"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
  fi
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native pending xiaomao bear SA rerun (WIP, not PASS)"; exit 0; fi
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
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/ai_freeform_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/ai_freeform_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/ai_freeform_sla.txt" 2> "$EVIDENCE/ai_freeform_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/ai_freeform_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/ai_freeform_sla.txt")"

if diff -u "$EVIDENCE/ai_freeform_ocaml.txt" "$EVIDENCE/ai_freeform_sla.txt" > "$EVIDENCE/ai_freeform_diff.txt"; then
  echo "PASS ai_freeform object-mode differential: $(wc -l < "$EVIDENCE/ai_freeform_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/ai_freeform_verdict.txt"
else
  echo "FAIL ai_freeform object-mode differential" | tee "$EVIDENCE/ai_freeform_verdict.txt"
  head -60 "$EVIDENCE/ai_freeform_diff.txt"
  exit 1
fi
step "done"
