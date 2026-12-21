#!/usr/bin/env bash
# message_json object-mode differential. The oracle compiles
# the real lib/message.ml + lib/message_json.ml (copies in
# oracle_src; message.ml needs unix.cma for Identifier/now)
# and dumps raw-JSON, message, sub-converter, constructed
# and generated cases; the SLA harness mirrors it.
# AD7: JS leg + oracle twice byte-identical + ORACLE_ONLY /
# SKIP_NATIVE (structure follows catalog_fetch objdiff).
# Floats print via %.17g / %.1f in both oracle and SLA
# (Yojson-aligned in the crate float formatter).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/message_json"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad7/message_json}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$CRATE/tests/oracle_src/message.ml" "$WORK/"
cp "$CRATE/tests/oracle_src/message_json.ml" "$WORK/"
cp "$CRATE/tests/oracle_message_json.ml" "$WORK/"
timeout 120 "$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cma \
  "$WORK/message.ml" "$WORK/message_json.ml" "$WORK/oracle_message_json.ml" > "$EVIDENCE/message_json_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/message_json_oracle_build.log"; exit 1; }
for i in 1 2; do
  timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/message_json_ocaml$i.txt" 2> "$EVIDENCE/message_json_oracle_err$i.log" \
    || { echo "ORACLE RUN $i FAILED"; tail -5 "$EVIDENCE/message_json_oracle_err$i.log"; exit 1; }
done
cp "$EVIDENCE/message_json_ocaml1.txt" "$EVIDENCE/message_json_ocaml.txt"
if ! diff -q "$EVIDENCE/message_json_ocaml1.txt" "$EVIDENCE/message_json_ocaml2.txt" > /dev/null; then
  echo "FAIL oracle not byte-identical across two runs"
  diff -u "$EVIDENCE/message_json_ocaml1.txt" "$EVIDENCE/message_json_ocaml2.txt" | head -60
  exit 1
fi
step "oracle lines: $(wc -l < "$EVIDENCE/message_json_ocaml.txt") (byte-identical x2)"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/message_json_harness.sla" > "$EVIDENCE/message_json_unit.sa" 2> "$EVIDENCE/message_json_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/message_json_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/message_json_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error ${FN_SIZE:-5000} \
  build-js "$EVIDENCE/message_json_unit.sa" \
  -o "$EVIDENCE/message_json_harness.mjs") \
  2> "$EVIDENCE/message_json_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/message_json_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/message_json_harness.mjs" \
  > "$EVIDENCE/message_json_js.txt" \
  2> "$EVIDENCE/message_json_js.err"
js_rc=$?
if [ "$js_rc" -ne 0 ]; then
  echo "WARNING node rc=$js_rc after printing $(wc -l < "$EVIDENCE/message_json_js.txt") lines"
fi
if diff -u "$EVIDENCE/message_json_ocaml.txt" \
     "$EVIDENCE/message_json_js.txt" \
     > "$EVIDENCE/message_json_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/message_json_js.txt") lines, 0 diff"
else
  echo "FAIL message_json JS differential"
  head -60 "$EVIDENCE/message_json_js_diff.txt"
  exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
cp "$EVIDENCE/message_json_unit.sa" "$WORK/unit.sa"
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
  timeout 120 "$SA" --fn-size-error ${FN_SIZE:-5000} build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout "${BUILD_TIMEOUT:-120}" "$SA" --fn-size-error ${FN_SIZE:-5000} build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/message_json_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/message_json_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout "${RUN_TIMEOUT:-120}" "$WORK/unit.bin" > "$EVIDENCE/message_json_sla.txt" 2> "$EVIDENCE/message_json_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/message_json_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/message_json_sla.txt")"

if diff -u "$EVIDENCE/message_json_ocaml.txt" "$EVIDENCE/message_json_sla.txt" > "$EVIDENCE/message_json_diff.txt"; then
  echo "PASS message_json object-mode differential: $(wc -l < "$EVIDENCE/message_json_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/message_json_verdict.txt"
else
  echo "FAIL message_json object-mode differential" | tee "$EVIDENCE/message_json_verdict.txt"
  head -60 "$EVIDENCE/message_json_diff.txt"
  exit 1
fi
step "done"
