#!/usr/bin/env bash
# P2 face242 third convergence (scheme A, recon
# relay 83728, xiaomao DM 83722/83734, baseline
# relay 83738, probe relay 83744): local slim
# PwValue/PwField + JSONC parser/render/find/
# as_string/clone (face225/face232 blocks renamed
# pwv_*) + local exact-float bits/format_g chain
# (generation closure renamed pwg_*/pwb_*) replacing
# the json crate JsonT/JsonTField/jsonm_parse/
# jsonm_to_string/json_find/json_as_string and
# generation gn_format_g/gn_float_bits_of_string;
# json+generation @imports deleted, message Json
# public surface unchanged, no external SLA
# @import consumers. Widening: pw_jt_find/
# pw_jt_is_object/pw_jt_as_float_bits &PwValue
# threading + dead pw_msg_fields/pw_tool_clone
# dropped (-2003).
# dump-sa 344933 -> 228102 lines (12458780 ->
# 8125061 B, -33.9%), probe 230105 (-33.3%),
# AGGCPY 37629 -> 24918, over5000 0 -> 0 peak
# ms_json_deepcopy 3866 unchanged no raise,
# oracle 382 sha 4ad9e049 double-run identical,
# JS jitless 382/382 0 diff byte-identical to
# before. GAPS P2-provider3_wire-3; native
# pending xiaomao bear SA rerun after face241,
# WIP not PASS.
# provider3_wire object-mode differential. The oracle compiles the
# P2 face175 second volume convergence: PwTool
# input_schema/native, PwJsonOut/PwHostedOne value,
# PwToolsOut tools as lossless packed Json text;
# gemini/moonshot out: &Vec<JsonTField> in place.
# dump-sa 415341 -> 345168 lines (15095290 ->
# 12467725 B, -16.9%/-17.4%), fn-size over5000
# 0 -> 0 peak ms_json_deepcopy 3866 (import).
# Oracle 382 lines sha 4ad9e049 double-run
# identical; JS node --jitless 382/382 0 diff
# byte-identical to before. Runner paths
# modernized + ORACLE_ONLY/SKIP_NATIVE; native leg
# pending bear SA rerun (WIP, not PASS).
# real lib/provider3_wire.ml + lib/json.ml +
# lib/tool_schema_projection.ml + lib/effort_updates.ml with stub
# Message/Provider_openai/Models_catalog/Ai_freeform modules carrying
# only the surfaces provider3_wire touches (verbatim where the
# original defines them). failwith sites print as RAISED <msg>.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/provider3_wire"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face242-provider3_wire}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d "$EVIDENCE/work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$CRATE/tests/oracle_src/json.ml" "$CRATE/tests/oracle_src/message.ml" "$CRATE/tests/oracle_src/ai_freeform.ml" "$CRATE/tests/oracle_src/provider_openai.ml" "$CRATE/tests/oracle_src/models_catalog.ml" "$CRATE/tests/oracle_src/tool_schema_projection.ml" "$CRATE/tests/oracle_src/effort_updates.ml" "$CRATE/tests/oracle_src/provider3_wire.ml" "$WORK/"
cp "$CRATE/tests/oracle_provider3_wire.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma str.cma threads.cma \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/ai_freeform.ml" "$WORK/provider_openai.ml" \
  "$WORK/models_catalog.ml" "$WORK/tool_schema_projection.ml" "$WORK/effort_updates.ml" \
  "$WORK/provider3_wire.ml" "$WORK/oracle_provider3_wire.ml" > "$EVIDENCE/provider3_wire_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/provider3_wire_oracle_build.log"; exit 1; }
for i in 1 2; do
  timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle$i.txt" \
    2> "$EVIDENCE/oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/oracle_err$i.log"; exit 1; }
done
diff -q "$EVIDENCE/oracle1.txt" "$EVIDENCE/oracle2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
cp "$EVIDENCE/oracle1.txt" "$EVIDENCE/provider3_wire_ocaml.txt"
cp "$EVIDENCE/oracle1.txt" "$EVIDENCE/ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/provider3_wire_ocaml.txt") (byte-identical x2)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/provider3_wire_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/provider3_wire_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/provider3_wire_dump.err"; exit 1; }
cp "$WORK/unit.sa" "$EVIDENCE/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/unit.sa")"
step "JS leg (build-js -> node)"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-warn 1 \
   --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$EVIDENCE/unit.sa" -o "$EVIDENCE/harness.mjs") \
  2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
timeout 600 node --jitless --stack-size=8000 \
  --max-old-space-size=2048 "$EVIDENCE/harness.mjs" \
  > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err"
js_rc=$?
js_lines=$(wc -l < "$EVIDENCE/js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/provider3_wire_ocaml.txt")
if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ] && diff -u "$EVIDENCE/provider3_wire_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
  step "JS differential: $js_lines lines, 0 diff"
else
  echo "FAIL JS differential rc=$js_rc lines=$js_lines/$oracle_lines"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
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
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/provider3_wire_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/provider3_wire_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/provider3_wire_sla.txt" 2> "$EVIDENCE/provider3_wire_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/provider3_wire_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/provider3_wire_sla.txt")"

if diff -u "$EVIDENCE/provider3_wire_ocaml.txt" "$EVIDENCE/provider3_wire_sla.txt" > "$EVIDENCE/provider3_wire_diff.txt"; then
  echo "PASS provider3_wire object-mode differential: $(wc -l < "$EVIDENCE/provider3_wire_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/provider3_wire_verdict.txt"
else
  echo "FAIL provider3_wire object-mode differential" | tee "$EVIDENCE/provider3_wire_verdict.txt"
  head -60 "$EVIDENCE/provider3_wire_diff.txt"
  exit 1
fi
step "done"
