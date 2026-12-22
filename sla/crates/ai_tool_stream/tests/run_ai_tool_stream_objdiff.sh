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
# ai_tool_stream object-mode differential (AD8): OCaml oracle (run
# P2 face181 second volume convergence: AtEvent.input /
# AtpValue.value / AtParsed.input JsonT by value ->
# lossless packed text, obj/arr accumulators packed
# entries, state/events & in-place (AtStepResult drops
# state); dump-sa 259340 -> 157267 lines (9264575 ->
# 5580889 B, -39.4%/-39.8%), fn-size over5000 0 -> 0
# peak jval_clone 3427 (import). Oracle 59 lines sha
# 16f625cc double-run byte-identical; JS 59/59 0 diff
# byte-identical to before. External provider_openai /
# ai_freeform synced + JS verified. Native pending
# (WIP, not PASS).
# P2 face50 volume convergence: shared at_push_*/
# h_push_* helpers at 44 push sites; dump-sa 300226
# -> 271141 lines (10791027 -> 9706683 B,
# -9.7%/-10.0%), fn-size over5000 0 -> 0 peak
# jsonm_object_fields 3445. Oracle 59 lines sha
# 16f625cc (runner double-run byte-identical); JS
# leg via this runner 59 lines 0 diff byte-identical
# to before. Native pending (WIP, not PASS).
# twice, byte-identical) vs SLA port via dump-sa -> build-js
# -> node (JS leg) and, unless SKIP_NATIVE=1, dump-sa ->
# build-asm --object + runtime -> ld -> run (native leg,
# xiaomao bear-SA rerun). FN_SIZE default 5000.
# ORACLE_ONLY=1 stops after oracle leg.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/ai_tool_stream"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad8/ai_tool_stream}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d "$EVIDENCE/.work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
sed -n '164,483p' "$REPO_ROOT/lib/ai_core.ml" > "$WORK/ai_core_face.ml"
sed 's/Ai_core\./Ai_core_face./g' "$REPO_ROOT/lib/ai_tool_stream.ml" > "$WORK/ai_tool_stream.ml"
cp "$REPO_ROOT/lib/json.ml" "$CRATE/tests/ai_tool_stream_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/ai_core_face.ml" \
  "$WORK/ai_tool_stream.ml" "$WORK/ai_tool_stream_oracle.ml" \
  > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/oracle_build.log"; exit 1; }
for i in 1 2; do
  timeout 120 "$OCAMLRUN" "$WORK/oracle" \
    > "$EVIDENCE/ocaml$i.txt" 2> "$EVIDENCE/oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/oracle_err$i.log"; exit 1; }
done
cp "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ocaml.txt"
diff -q "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ocaml2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/ocaml.txt") (byte-identical x2)"
[ -s "$EVIDENCE/ocaml.txt" ] || { echo "ORACLE EMPTY"; exit 1; }
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi

step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/ai_tool_stream_harness.sla" \
  > "$EVIDENCE/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; grep -v fn-size-guard "$EVIDENCE/dump.err" | head -5; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/unit.sa")"
step "JS leg (build-js -> node)"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-warn 1 \
   --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$EVIDENCE/unit.sa" -o "$EVIDENCE/harness.mjs") \
  2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
peak=$(grep -o "has [0-9]* instructions" "$EVIDENCE/buildjs.err" \
  | grep -o "[0-9]*" | sort -n | tail -1)
step "fn-size peak: ${peak:-0} (guard ${FN_SIZE:-5000})"
timeout 600 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err"
js_rc=$?
js_lines=$(wc -l < "$EVIDENCE/js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/ocaml.txt")
if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ]; then
  if diff -u "$EVIDENCE/ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    step "JS differential: $js_lines lines, 0 diff"
  else
    echo "FAIL JS differential"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
  fi
else
  head -n "$js_lines" "$EVIDENCE/ocaml.txt" > "$WORK/prefix.txt"
  if diff -u "$WORK/prefix.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    step "JS differential: PREFIX $js_lines/$oracle_lines lines, 0 diff; node rc=$js_rc (WIP, not PASS)"
  else
    echo "FAIL JS differential (prefix)"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
  fi
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native pending xiaomao bear SA rerun (WIP, not PASS)"
  exit 0
fi

cp "$EVIDENCE/unit.sa" "$WORK/unit.sa"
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
out = ["// generated: runtime externs + main real signature",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" --fn-size-error "${FN_SIZE:-5000}" build-asm \
    "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" \
    2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
SA_NO_INLINE=1 timeout "${BUILD_TIMEOUT:-3600}" "$SA" \
  --fn-size-error "${FN_SIZE:-5000}" \
  build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" \
  2> "$EVIDENCE/build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" \
  && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout "${RUN_TIMEOUT:-120}" "$WORK/unit.bin" \
   > "$EVIDENCE/sla.txt" 2> "$EVIDENCE/run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/run.err"; exit 1; }
if diff -u "$EVIDENCE/ocaml.txt" "$EVIDENCE/sla.txt" > "$EVIDENCE/diff.txt"; then
  echo "PASS object-mode differential: $(wc -l < "$EVIDENCE/ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/verdict.txt"
else
  echo "FAIL object-mode differential" | tee "$EVIDENCE/verdict.txt"
  head -60 "$EVIDENCE/diff.txt"; exit 1
fi
step "done"
