#!/usr/bin/env bash
# P2 face243 third convergence (scheme A widened
# three crates ai_loop/tool_updates/api_with,
# recon relay 83757, xiaomao DM 83767, probe
# relay 83790): local slim AlValue/AlField +
# JSONC parser/render/clone/canon (face225/
# face232 blocks renamed alv_*) in the
# tool_updates layer replacing json crate
# JsonG/JsonGField + JsonT/JsonTField/
# jsonm_parse/jsonm_to_string/json_t_clone/
# jsong_canon/jsong_esc; json @imports deleted
# at all three sites, packed-Str public surface
# unchanged, no external SLA @import consumers.
# Widening: api_with aw_jsong_to_t/aw_t_to_jsong
# identity conversions delegate to
# alv_clone_value, four arr/obj helpers dropped
# (api_with unit 175997 -> 166969).
# ai_loop dump-sa 288087 -> 183780 lines
# (10329067 -> 6528601 B, -36.2%), probe =
# final, AGGCPY 30633 -> 18305, over5000 0
# peak h_content_value 4923 unchanged no raise,
# oracle 136 sha ffeabc46 double-run identical,
# JS jitless 136/136 0 diff byte-identical to
# before. GAPS P2-ai_loop-3; native pending
# xiaomao bear SA rerun after face242, WIP not
# PASS.
# api_with object-mode differential: OCaml oracle vs SLA port
# P2 face177 second volume convergence: merge
# family packed entry tables (probe -2.3%, below
# the 10% line, widened per xiaomao ruling) +
# AwApi/AwPatch/AwRequest/AwMessage/AwPlanState
# & in-place mutation + merge/by_model packed Str
# in/out; dump-sa 426540 -> 351582 lines
# (15499784 -> 12702559 B, -17.6%/-18.0%), fn-size
# over5000 0 -> 0 peak aw_merge_compatibility
# 4650 -> tool_fold_kept_step 4216 (import).
# Oracle 87 lines sha 9d7adda4 double-run identical;
# JS node --jitless 87/87 0 diff byte-identical.
# Runner paths modernized + ORACLE_ONLY/SKIP_NATIVE;
# native leg pending bear SA rerun (WIP, not PASS).
# compiled natively (dump-sa -> bear build-asm --object +
# runtime -> ld -> run). Seconds-level route: every step
# capped at 120s. Exit 0 iff canonical outputs are identical.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/api_with"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face243-ai_loop}"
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
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/tool_updates.ml" "$REPO_ROOT/lib/ai_loop.ml" "$REPO_ROOT/lib/embedding.ml" "$REPO_ROOT/lib/api_with.ml" "$WORK/"
cp "$CRATE/tests/ai_http_runtime_stub.ml" "$WORK/ai_http_runtime.ml"
cp "$CRATE/tests/ai_request_transport_stub.ml" "$WORK/ai_request_transport.ml"
cp "$CRATE/tests/api_with_oracle.ml" "$WORK/main.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/tool_updates.ml" "$WORK/ai_http_runtime.ml" "$WORK/ai_request_transport.ml" "$WORK/ai_loop.ml" "$WORK/embedding.ml" "$WORK/api_with.ml" "$WORK/main.ml" > "$EVIDENCE/api_with_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/api_with_oracle_build.log"; exit 1; }
for i in 1 2; do
  timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/api_with_oracle$i.txt" 2> "$EVIDENCE/api_with_oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/api_with_oracle_err$i.log"; exit 1; }
done
diff -q "$EVIDENCE/api_with_oracle1.txt" "$EVIDENCE/api_with_oracle2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
cp "$EVIDENCE/api_with_oracle1.txt" "$EVIDENCE/api_with_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/api_with_ocaml.txt") (byte-identical x2)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/api_with_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/api_with_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/api_with_dump.err"; exit 1; }
cp "$WORK/unit.sa" "$EVIDENCE/api_with_unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/api_with_unit.sa")"
step "JS leg (build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$EVIDENCE/api_with_unit.sa" -o "$EVIDENCE/api_with_harness.mjs") \
  2> "$EVIDENCE/api_with_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/api_with_buildjs.err"; exit 1; }
timeout 600 node --jitless --stack-size=8000 \
  --max-old-space-size=2048 "$EVIDENCE/api_with_harness.mjs" \
  > "$EVIDENCE/api_with_js.txt" 2> "$EVIDENCE/api_with_js.err"
js_rc=$?
js_lines=$(wc -l < "$EVIDENCE/api_with_js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/api_with_ocaml.txt")
if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ] && diff -u "$EVIDENCE/api_with_ocaml.txt" "$EVIDENCE/api_with_js.txt" > "$EVIDENCE/api_with_js_diff.txt"; then
  step "JS differential: $js_lines lines, 0 diff"
else
  echo "FAIL JS differential rc=$js_rc lines=$js_lines/$oracle_lines"; head -60 "$EVIDENCE/api_with_js_diff.txt"; exit 1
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
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/api_with_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/api_with_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/api_with_sla.txt" 2> "$EVIDENCE/api_with_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/api_with_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/api_with_sla.txt")"

if diff -u "$EVIDENCE/api_with_ocaml.txt" "$EVIDENCE/api_with_sla.txt" > "$EVIDENCE/api_with_diff.txt"; then
  echo "PASS api_with object-mode differential: $(wc -l < "$EVIDENCE/api_with_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/api_with_verdict.txt"
else
  echo "FAIL api_with object-mode differential" | tee "$EVIDENCE/api_with_verdict.txt"
  head -40 "$EVIDENCE/api_with_diff.txt"
  exit 1
fi
step "done"
