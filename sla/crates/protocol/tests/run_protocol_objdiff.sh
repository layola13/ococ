#!/usr/bin/env bash
# protocol object-mode differential. The oracle compiles the
# real lib/protocol.ml (stdlib only) and dumps the full route,
# event and error tables plus matching probes. P1 expansion:
# route ctor prefix boundaries, find/toggle per route, all
# groups, census/dup counts, split/template edges, instantiate
# + wrong-method per route, shadow probes, all event
# predicates, error mutations, roundtrip per route, byte cases.
# P2 residual: string_patterns regex matcher validated against
# OCaml Str (JS patterns translated, str.cma linked), standard
# route prefix-toggle + wrong-method (no-sibling and all-method)
# cases.
# ORACLE_ONLY=1 stops after the oracle leg; SKIP_NATIVE=1 stops
# after oracle + dump-sa + JS (node --jitless) legs. JS leg
# builds at --fn-size-error 5000 (no raise). Native leg pending
# xiaomao bear SA rerun (WIP, not PASS).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/protocol"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/protocol}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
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
cp "$CRATE/tests/oracle_src/protocol.ml" "$WORK/"
cp "$CRATE/tests/oracle_protocol.ml" "$WORK/"
timeout 120 "$OCAMLC" -I "$WORK" -o "$WORK/oracle" \
  str.cma "$WORK/protocol.ml" "$WORK/oracle_protocol.ml" > "$EVIDENCE/protocol_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/protocol_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/protocol_ocaml.txt" 2> "$EVIDENCE/protocol_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/protocol_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/protocol_ocaml.txt")"
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/protocol_ocaml2.txt" 2> "$EVIDENCE/protocol_oracle_err2.log" \
  || { echo "ORACLE RUN2 FAILED"; tail -5 "$EVIDENCE/protocol_oracle_err2.log"; exit 1; }
if cmp -s "$EVIDENCE/protocol_ocaml.txt" "$EVIDENCE/protocol_ocaml2.txt"; then
  step "oracle byte-identical x2 sha $(sha256sum "$EVIDENCE/protocol_ocaml.txt" | cut -c1-8)"
else
  echo "ORACLE NONDETERMINISTIC"; exit 1
fi
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/protocol_harness.sla" > "$EVIDENCE/protocol_unit.sa" 2> "$EVIDENCE/protocol_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/protocol_dump.err"; exit 1; }
cp "$EVIDENCE/protocol_unit.sa" "$WORK/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/protocol_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/protocol_unit.sa" \
  -o "$EVIDENCE/protocol_harness.mjs") \
  2> "$EVIDENCE/protocol_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/protocol_buildjs.err"; exit 1; }
timeout 300 node --jitless --max-old-space-size=4096 \
  "$EVIDENCE/protocol_harness.mjs" \
  > "$EVIDENCE/protocol_js.txt" \
  2> "$EVIDENCE/protocol_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/protocol_js.err"; exit 1; }
if diff -u "$EVIDENCE/protocol_ocaml.txt" \
     "$EVIDENCE/protocol_js.txt" \
     > "$EVIDENCE/protocol_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/protocol_js.txt") lines, 0 diff"
else
  echo "FAIL protocol JS differential"
  head -60 "$EVIDENCE/protocol_js_diff.txt"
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
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/protocol_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/protocol_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/protocol_sla.txt" 2> "$EVIDENCE/protocol_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/protocol_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/protocol_sla.txt")"

if diff -u "$EVIDENCE/protocol_ocaml.txt" "$EVIDENCE/protocol_sla.txt" > "$EVIDENCE/protocol_diff.txt"; then
  echo "PASS protocol object-mode differential: $(wc -l < "$EVIDENCE/protocol_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/protocol_verdict.txt"
else
  echo "FAIL protocol object-mode differential" | tee "$EVIDENCE/protocol_verdict.txt"
  head -60 "$EVIDENCE/protocol_diff.txt"
  exit 1
fi
step "done"
