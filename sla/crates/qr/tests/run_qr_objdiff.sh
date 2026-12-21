#!/usr/bin/env bash
# qr object-mode differential: OCaml oracle vs SLA port
# compiled natively (dump-sa -> bear build-asm --object +
# runtime -> ld -> run). Native build-asm is pending bear SA
# release: this script is written and oracle/dump-sa/JS
# verified, but the native leg has not been run (WIP, not
# PASS).
# ORACLE_ONLY=1 stops after the oracle leg; SKIP_NATIVE=1
# stops after oracle + dump-sa + JS (node --jitless) legs.
# JS leg builds at --fn-size-error 5000 (no raise; peak
# qr_ecc_per_block/qr_blocks 2907 pre-existing, over-5000
# count 0). The JS leg is known to time out inside the
# large-version tail (a single version-40 encode exceeds
# the budget under node --jitless; the pre-expansion harness
# already timed out at 504/865 lines): on timeout the JS
# output must be an exact prefix of the oracle trace, and
# the prefix length is reported (GAPS P1-qr-1).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/qr"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p1/qr}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
JS_TIMEOUT="${JS_TIMEOUT:-180}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/qr.ml" "$WORK/"
cp "$CRATE/tests/oracle_qr.ml" "$WORK/main.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" "$WORK/qr.ml" "$WORK/main.ml" > "$EVIDENCE/qr_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/qr_oracle_build.log"; exit 1; }
timeout 300 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/qr_ocaml.txt" 2> "$EVIDENCE/qr_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/qr_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/qr_ocaml.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/qr_harness.sla" \
  > "$EVIDENCE/qr_unit.sa" 2> "$EVIDENCE/qr_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/qr_dump.err"; exit 1; }
cp "$EVIDENCE/qr_unit.sa" "$WORK/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/qr_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/qr_unit.sa" \
  -o "$EVIDENCE/qr_harness.mjs") \
  2> "$EVIDENCE/qr_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/qr_buildjs.err"; exit 1; }
timeout "$JS_TIMEOUT" node --jitless --max-old-space-size=4096 \
  "$EVIDENCE/qr_harness.mjs" \
  > "$EVIDENCE/qr_js.txt" \
  2> "$EVIDENCE/qr_js.err"
js_rc=$?
oracle_lines=$(wc -l < "$EVIDENCE/qr_ocaml.txt")
js_lines=$(wc -l < "$EVIDENCE/qr_js.txt")
if [ "$js_rc" = "124" ]; then
  # Timed out in the large-version tail: the partial output
  # must still be an exact byte prefix of the oracle trace.
  js_bytes=$(wc -c < "$EVIDENCE/qr_js.txt")
  if head -c "$js_bytes" "$EVIDENCE/qr_ocaml.txt" | cmp -s - "$EVIDENCE/qr_js.txt"; then
    step "JS differential: prefix $js_lines/$oracle_lines lines, 0 diff (node --jitless timeout ${JS_TIMEOUT}s in large-version tail, GAPS P1-qr-1)"
  else
    echo "FAIL qr JS differential (prefix mismatch)"
    head -c "$js_bytes" "$EVIDENCE/qr_ocaml.txt" > "$WORK/oracle_prefix.txt"
    diff -u "$WORK/oracle_prefix.txt" "$EVIDENCE/qr_js.txt" > "$EVIDENCE/qr_js_diff.txt" || true
    head -60 "$EVIDENCE/qr_js_diff.txt"
    exit 1
  fi
elif [ "$js_rc" != "0" ]; then
  echo "JS RUN FAILED rc=$js_rc"; tail -5 "$EVIDENCE/qr_js.err"; exit 1
elif diff -u "$EVIDENCE/qr_ocaml.txt" "$EVIDENCE/qr_js.txt" \
     > "$EVIDENCE/qr_js_diff.txt"; then
  step "JS differential: $js_lines lines, 0 diff"
else
  echo "FAIL qr JS differential"
  head -60 "$EVIDENCE/qr_js_diff.txt"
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
SA_NO_INLINE=1 timeout 3600 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/qr_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/qr_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 600 "$WORK/unit.bin" > "$EVIDENCE/qr_sla.txt" 2> "$EVIDENCE/qr_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/qr_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/qr_sla.txt")"

if diff -u "$EVIDENCE/qr_ocaml.txt" "$EVIDENCE/qr_sla.txt" > "$EVIDENCE/qr_diff.txt"; then
  echo "PASS qr object-mode differential: $(wc -l < "$EVIDENCE/qr_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/qr_verdict.txt"
else
  echo "FAIL qr object-mode differential" | tee "$EVIDENCE/qr_verdict.txt"
  head -40 "$EVIDENCE/qr_diff.txt"
  exit 1
fi
step "done"
