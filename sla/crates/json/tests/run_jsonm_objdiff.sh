#!/usr/bin/env bash
# json crate object-mode differential, all six oracle/harness
# suites (json, json_value, jsonb, jsone, jsonm, jval):
# OCaml oracle (lib/json.ml, run twice, byte-identical) vs the
# SLA port via dump-sa -> build-js -> node (JS leg) and, unless
# SKIP_NATIVE=1, dump-sa -> build-asm --object + runtime -> ld
# -> run (native leg). Exit 0 iff every leg run is 0-diff.
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, SA_STD_PATH, EVIDENCE,
# FN_SIZE (default 5000, never raise), ORACLE_ONLY=1 stops
# after the oracle leg, SKIP_NATIVE=1 skips the native leg
# (WIP, not PASS: native is xiaomao's bear-SA rerun).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/json"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad7/json}"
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
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
SUITES="json json_value jsonb jsone jsonm jval"

step "build oracles"
cp "$REPO_ROOT/lib/json.ml" "$WORK/"
for suite in $SUITES; do
  cp "$CRATE/tests/${suite}_oracle.ml" "$WORK/"
  (cd "$WORK" && timeout 120 "$OCAMLC" -thread -I "$WORK" \
     -o "oracle_$suite" unix.cma threads.cma json.ml \
     "${suite}_oracle.ml") \
    > "$EVIDENCE/${suite}_oracle_build.log" 2>&1 \
    || { echo "ORACLE BUILD FAILED $suite"; tail -20 "$EVIDENCE/${suite}_oracle_build.log"; exit 1; }
  for i in 1 2; do
    timeout 120 "$OCAMLRUN" "$WORK/oracle_$suite" \
      > "$EVIDENCE/${suite}_ocaml$i.txt" \
      2> "$EVIDENCE/${suite}_oracle_err$i.log" \
      || { echo "ORACLE RUN FAILED $suite/$i"; tail -5 "$EVIDENCE/${suite}_oracle_err$i.log"; exit 1; }
  done
  cp "$EVIDENCE/${suite}_ocaml1.txt" "$EVIDENCE/${suite}_ocaml.txt"
  if ! diff -q "$EVIDENCE/${suite}_ocaml1.txt" "$EVIDENCE/${suite}_ocaml2.txt" > /dev/null; then
    echo "FAIL oracle $suite not byte-identical across two runs"
    diff -u "$EVIDENCE/${suite}_ocaml1.txt" "$EVIDENCE/${suite}_ocaml2.txt" | head -60
    exit 1
  fi
  step "oracle $suite lines: $(wc -l < "$EVIDENCE/${suite}_ocaml.txt") (byte-identical x2)"
  if [ ! -s "$EVIDENCE/${suite}_ocaml.txt" ]; then echo "ORACLE EMPTY $suite"; exit 1; fi
done
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

for suite in $SUITES; do
  step "dump-sa $suite"
  timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/${suite}_harness.sla" \
    > "$EVIDENCE/${suite}_unit.sa" 2> "$EVIDENCE/${suite}_dump.err" \
    || { echo "DUMP FAILED $suite"; grep -v fn-size-guard "$EVIDENCE/${suite}_dump.err" | head -5; exit 1; }
  step "unit $suite lines: $(wc -l < "$EVIDENCE/${suite}_unit.sa")"
  step "JS leg $suite (build-js -> node)"
  (ulimit -s unlimited; timeout 300 "$SA" --fn-size-error "${FN_SIZE:-5000}" \
     build-js "$EVIDENCE/${suite}_unit.sa" \
     -o "$EVIDENCE/${suite}_harness.mjs") \
    2> "$EVIDENCE/${suite}_buildjs.err" \
    || { echo "BUILD-JS FAILED $suite"; tail -5 "$EVIDENCE/${suite}_buildjs.err"; exit 1; }
  timeout 300 node --jitless --stack-size=8000 --max-old-space-size=2048 \
    "$EVIDENCE/${suite}_harness.mjs" \
    > "$EVIDENCE/${suite}_js.txt" 2> "$EVIDENCE/${suite}_js.err"
  js_rc=$?
  js_lines=$(wc -l < "$EVIDENCE/${suite}_js.txt")
  oracle_lines=$(wc -l < "$EVIDENCE/${suite}_ocaml.txt")
  if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ]; then
    if diff -u "$EVIDENCE/${suite}_ocaml.txt" "$EVIDENCE/${suite}_js.txt" \
         > "$EVIDENCE/${suite}_js_diff.txt"; then
      step "JS differential $suite: $js_lines lines, 0 diff"
    else
      echo "FAIL $suite JS differential"
      head -60 "$EVIDENCE/${suite}_js_diff.txt"
      exit 1
    fi
  else
    # Segmented JS leg: the printed prefix must match the
    # oracle prefix exactly; the remainder is native-only
    # (jsonm deep-nesting segment stack-overflows node at
    # --stack-size=8000). Reported, never counted as PASS.
    head -n "$js_lines" "$EVIDENCE/${suite}_ocaml.txt" > "$WORK/${suite}_prefix.txt"
    if diff -u "$WORK/${suite}_prefix.txt" "$EVIDENCE/${suite}_js.txt" \
         > "$EVIDENCE/${suite}_js_diff.txt"; then
      step "JS differential $suite: PREFIX $js_lines/$oracle_lines lines, 0 diff; node rc=$js_rc, remaining $((oracle_lines - js_lines)) lines native-only (WIP, not PASS)"
    else
      echo "FAIL $suite JS differential (prefix)"
      head -60 "$EVIDENCE/${suite}_js_diff.txt"
      exit 1
    fi
  fi
done
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi

for suite in $SUITES; do
  cp "$EVIDENCE/${suite}_unit.sa" "$WORK/unit.sa"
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
  step "build-asm --object $suite"
  timeout "${BUILD_TIMEOUT:-120}" "$SA" --fn-size-error "${FN_SIZE:-5000}" \
    build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" \
    2> "$EVIDENCE/${suite}_build.err" \
    || { echo "BUILD FAILED $suite"; tail -8 "$EVIDENCE/${suite}_build.err"; exit 1; }
  as -o "$WORK/unit.o" "$WORK/unit.s" \
    && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
    || { echo "LINK FAILED $suite"; exit 1; }
  step "native run $suite"
  (ulimit -s unlimited; timeout "${RUN_TIMEOUT:-120}" "$WORK/unit.bin" \
     > "$EVIDENCE/${suite}_sla.txt" 2> "$EVIDENCE/${suite}_run.err") \
    || { echo "RUN FAILED $suite"; tail -5 "$EVIDENCE/${suite}_run.err"; exit 1; }
  step "sla $suite lines: $(wc -l < "$EVIDENCE/${suite}_sla.txt")"
  if diff -u "$EVIDENCE/${suite}_ocaml.txt" "$EVIDENCE/${suite}_sla.txt" \
       > "$EVIDENCE/${suite}_diff.txt"; then
    echo "PASS $suite object-mode differential: $(wc -l < "$EVIDENCE/${suite}_ocaml.txt") lines, 0 diff" \
      | tee "$EVIDENCE/${suite}_verdict.txt"
  else
    echo "FAIL $suite object-mode differential" | tee "$EVIDENCE/${suite}_verdict.txt"
    head -60 "$EVIDENCE/${suite}_diff.txt"
    exit 1
  fi
done
step "done"
