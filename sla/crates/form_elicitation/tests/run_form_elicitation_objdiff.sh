#!/usr/bin/env bash
# P2 face194 form_elicitation round2: FeStore &
# in-place + properties chain &Vec out-param +
# answer chain &Vec + Option<JsonT> carriers &/idx
# direct-read (dump-sa 222211 -> 194917 lines
# -12.3%, AGGCPY 24287 -> 21415, peak 4975 ->
# 4974, oracle364 double, JS364/364 0diff, WIP).
# form_elicitation object-mode differential: oracle (lib/json.ml
# P2 face55 volume convergence: shared fe_push_*/
# h_push_* helpers at 61 push sites + fe_push_field
# -> &Vec in place; dump-sa 268933 -> 235452 lines
# (9626348 -> 8387392 B, -12.4%/-12.9%), fn-size
# over5000 0 -> 0 peak fe_requested_schema 4975.
# Oracle 364 lines sha 1faaae2a double-run identical;
# JS node --jitless 364/364 0 diff byte-identical
# to before. Runner paths modernized +
# ORACLE_ONLY/SKIP_NATIVE; native pending bear SA
# rerun (WIP, not PASS).
# + lib/form_elicitation.ml) vs SLA port compiled natively.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/form_elicitation"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-s-evidence/form_elicitation}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
OCAMLC="$HOME_TC/bin/ocamlc.opt"; OCAMLRUN="$HOME_TC/bin/ocamlrun"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"; WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s); step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
cd "$REPO_ROOT"

step "oracle"
cp lib/json.ml lib/form_elicitation.ml "$WORK/"
cp "$CRATE/tests/form_elicitation_oracle.ml" "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/form_elicitation.ml" "$WORK/oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -5 "$EVIDENCE/oracle_build.log"; exit 1; }
for i in 1 2; do
  timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle$i.txt" 2> "$EVIDENCE/oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/oracle_err$i.log"; exit 1; }
done
cp "$EVIDENCE/oracle1.txt" "$EVIDENCE/oracle.txt"
diff -q "$EVIDENCE/oracle1.txt" "$EVIDENCE/oracle2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/oracle.txt") (byte-identical x2)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/form_elicitation_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/dump.err"; exit 1; }
if [ "${RUN_JS:-0}" = "1" ]; then
  step "JS leg (build-js -> node)"
  (ulimit -s unlimited; timeout 600 "$SA" --fn-size-warn 1 \
     --fn-size-error "${FN_SIZE:-5000}" \
     build-js "$WORK/unit.sa" -o "$EVIDENCE/harness.mjs") \
    2> "$EVIDENCE/buildjs.err" \
    || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
  timeout 600 node --jitless --stack-size=8000 --max-old-space-size=2048 \
    "$EVIDENCE/harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err"
  js_rc=$?
  js_lines=$(wc -l < "$EVIDENCE/js.txt")
  oracle_lines=$(wc -l < "$EVIDENCE/oracle.txt")
  diff "$EVIDENCE/oracle.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt" || true
  diff_lines=$(grep -c "^[<>]" "$EVIDENCE/js_diff.txt" || true)
  step "JS lines: $js_lines (oracle $oracle_lines, diff lines $diff_lines, node rc $js_rc)"
  if [ "$js_rc" != "0" ] || [ "$diff_lines" != "0" ]; then
    echo "FAIL JS leg"; head -20 "$EVIDENCE/js_diff.txt"; exit 1
  fi
  echo "PASS JS leg: $js_lines/$oracle_lines 0 diff"
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
open(sys.argv[2], "w").write("\n".join(["@extern main() -> " + sig] + externs) + "\n")
PY
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" || { echo "RUNTIME FAILED"; tail -5 "$EVIDENCE/runtime.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/sla.txt" 2> "$EVIDENCE/run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/sla.txt")"
if diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/sla.txt" > "$EVIDENCE/diff.txt"; then
  echo "PASS form_elicitation object-mode differential: $(wc -l < "$EVIDENCE/oracle.txt") lines, 0 diff" | tee "$EVIDENCE/verdict.txt"
else
  echo "FAIL form_elicitation object-mode differential" | tee "$EVIDENCE/verdict.txt"; head -40 "$EVIDENCE/diff.txt"; exit 1
fi
step "done"
