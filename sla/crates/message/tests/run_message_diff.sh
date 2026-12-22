#!/usr/bin/env bash
# message object-mode differential. The oracle drives the
# full lib/message.ml Message module; the SLA harness mirrors
# the same values into the message crate (P2 face3: rest of
# the module, NaN payload G6).
# P1 expansion: int/float boundaries and sequences, raw
# bit-pattern round trips, all-byte strings/keys, nesting,
# wide and mixed shapes, constructor tags. Native build-asm
# is pending bear SA release: written and oracle/dump-sa/JS
# verified, but the native leg has not been run (WIP, not
# PASS). ORACLE_ONLY=1 stops after the oracle leg;
# SKIP_NATIVE=1 stops after oracle + dump-sa + JS
# (node --jitless) legs. JS leg builds at --fn-size-error
# 5000 (no raise).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/message"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/message}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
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
cp "$REPO_ROOT/lib/message.ml" "$WORK/message.ml"
grep -q "let truncate_title" "$WORK/message.ml" || { echo "EXTRACT FAILED"; exit 1; }
cp "$CRATE/tests/message_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -I "$WORK" -o "$WORK/oracle" \
  unix.cma "$WORK/message.ml" "$WORK/message_oracle.ml" \
  > "$EVIDENCE/message_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/message_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/message_ocaml.txt" \
  2> "$EVIDENCE/message_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/message_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/message_ocaml.txt")"
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/message_ocaml2.txt" \
  2>> "$EVIDENCE/message_oracle_err.log" \
  || { echo "ORACLE RUN2 FAILED"; exit 1; }
cmp "$EVIDENCE/message_ocaml.txt" "$EVIDENCE/message_ocaml2.txt" \
  || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
step "oracle double-run byte-identical"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/message_harness.sla" \
  > "$EVIDENCE/message_unit.sa" 2> "$EVIDENCE/message_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/message_dump.err"; exit 1; }
cp "$EVIDENCE/message_unit.sa" "$WORK/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/message_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/message_unit.sa" \
  -o "$EVIDENCE/message_harness.mjs") \
  2> "$EVIDENCE/message_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/message_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/message_harness.mjs" \
  > "$EVIDENCE/message_js.txt" \
  2> "$EVIDENCE/message_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/message_js.err"; exit 1; }
if diff -u "$EVIDENCE/message_ocaml.txt" \
     "$EVIDENCE/message_js.txt" \
     > "$EVIDENCE/message_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/message_js.txt") lines, 0 diff"
else
  echo "FAIL message JS differential"
  head -60 "$EVIDENCE/message_js_diff.txt"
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
  timeout 120 "$SA" --fn-size-error 5000 build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" \
    2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
SA_NO_INLINE=1 timeout 600 "$SA" --fn-size-error 5000 build-asm \
  "$WORK/unit.sa" --object -o "$WORK/unit.s" \
  2> "$EVIDENCE/message_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/message_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" \
  && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/message_sla.txt" 2> "$EVIDENCE/message_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/message_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/message_sla.txt")"

if diff -u "$EVIDENCE/message_ocaml.txt" "$EVIDENCE/message_sla.txt" \
     > "$EVIDENCE/message_diff.txt"; then
  echo "PASS message object-mode differential: $(wc -l < "$EVIDENCE/message_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/message_verdict.txt"
else
  echo "FAIL message object-mode differential" \
    | tee "$EVIDENCE/message_verdict.txt"
  head -60 "$EVIDENCE/message_diff.txt"
  exit 1
fi
step "done"
