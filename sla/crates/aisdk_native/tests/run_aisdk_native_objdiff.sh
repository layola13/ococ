#!/usr/bin/env bash
# aisdk_native object-mode differential. The oracle drives the
# P2 face163 second volume convergence: AisdkTarget/
# Variant/Variants/Overlay settings/body store lossless
# packed-JsonT text (blank = absent), merge_overlay and
# bedrock body/request speak packed (blank = None);
# dump-sa 367042 -> 316113 lines (13342234 ->
# 11448783 B, -13.9%/-14.2%), fn-size over5000 0 -> 0
# peak aisdk_decode_entry_a2 4520. Oracle 823 lines sha
# 5be5596e; JS leg via this runner 823/823 0 diff
# byte-identical to before. Native pending bear
# SA rerun (WIP, not PASS). P2 face234 third
# convergence (scheme A, baseline relay 83316, probe
# relay 83326): local slim AnValue/AnField + local
# JSONC parser/clone/find replace JsonT/JsonTField/
# json_t_clone*/json_find/jsonm_parse, json @import
# deleted (render already local aisdk_jw; external
# consumer models_catalog only aisdk_native(None,
# context, npm), AisdkContext unchanged); widened
# push_opt_field in place, bedrock_body/overlay_of/
# bedrock_apply_base+auth/merge_entry_right value
# threading to &; dump-sa 316113 -> 202829 lines
# (11448783 -> 7289507 B, -35.8%), probe 211439
# (-33.1%), AGGCPY lines 35038 -> 21970, over5000
# 0 -> 0 peak aisdk_decode_entry_a2 4520 unchanged,
# oracle 823 sha 5be5596e double-run identical, JS
# jitless 823/823 0 diff byte-identical to before;
# GAPS P2-aisdk_native-3; native pending xiaomao
# bear SA rerun after face233, WIP not PASS.
# real lib/aisdk_native.ml with the real lib/json.ml (its only
# dependency; no stubs needed). SLA side: dump-sa -> build-asm
# --object + runtime.sa -> ld -> run. Steps capped at 120s
# except build-asm/as: the merge SA emit is quadratic in
# function size (measured: protocol 18.7k insts/8.6s emit
# with SA_NO_INLINE=1; this unit ~400k insts in ~380
# functions, sum of squares 37x protocol), so build-asm
# needs ~350s CPU and far longer wall under CPU contention.
# SA_NO_INLINE=1 (semantics-preserving) cuts emit ~4.6x.
# See GAPS.md AD4.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/aisdk_native"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face234-aisdk_native}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/aisdk_native.ml" "$WORK/"
cp "$CRATE/tests/aisdk_native_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/aisdk_native.ml" \
  "$WORK/aisdk_native_oracle.ml" > "$EVIDENCE/aisdk_native_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/aisdk_native_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/aisdk_native_ocaml.txt" 2> "$EVIDENCE/aisdk_native_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/aisdk_native_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/aisdk_native_ocaml.txt")"

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/aisdk_native_harness.sla" > "$EVIDENCE/aisdk_native_unit.sa" 2> "$EVIDENCE/aisdk_native_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/aisdk_native_dump.err"; exit 1; }
cp "$EVIDENCE/aisdk_native_unit.sa" "$WORK/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/aisdk_native_unit.sa")"

step "JS leg (dump-sa -> build-js -> node)"
# build-js at the default fn-size guard 5000 (no crate raise);
# AD6 expansion peak aisdk_beta_entry 4941.
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error ${FN_SIZE:-5000} \
  build-js "$EVIDENCE/aisdk_native_unit.sa" \
  -o "$EVIDENCE/aisdk_native_harness.mjs") \
  2> "$EVIDENCE/aisdk_native_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/aisdk_native_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/aisdk_native_harness.mjs" \
  > "$EVIDENCE/aisdk_native_js.txt" \
  2> "$EVIDENCE/aisdk_native_js.err"
js_rc=$?
if [ "$js_rc" -ne 0 ]; then
  echo "WARNING node rc=$js_rc after printing $(wc -l < "$EVIDENCE/aisdk_native_js.txt") lines"
fi
if diff -u "$EVIDENCE/aisdk_native_ocaml.txt" \
     "$EVIDENCE/aisdk_native_js.txt" \
     > "$EVIDENCE/aisdk_native_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/aisdk_native_js.txt") lines, 0 diff"
else
  echo "FAIL aisdk_native JS differential"
  head -60 "$EVIDENCE/aisdk_native_js_diff.txt"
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
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
SA_NO_INLINE=1 timeout 1800 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/aisdk_native_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/aisdk_native_build.err"; exit 1; }
timeout 600 as -o "$WORK/unit.o" "$WORK/unit.s" && timeout 120 ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/aisdk_native_sla.txt" 2> "$EVIDENCE/aisdk_native_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/aisdk_native_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/aisdk_native_sla.txt")"

if diff -u "$EVIDENCE/aisdk_native_ocaml.txt" "$EVIDENCE/aisdk_native_sla.txt" > "$EVIDENCE/aisdk_native_diff.txt"; then
  echo "PASS aisdk_native object-mode differential: $(wc -l < "$EVIDENCE/aisdk_native_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/aisdk_native_verdict.txt"
else
  echo "FAIL aisdk_native object-mode differential" | tee "$EVIDENCE/aisdk_native_verdict.txt"
  head -60 "$EVIDENCE/aisdk_native_diff.txt"
  exit 1
fi
step "done"
