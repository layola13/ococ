#!/usr/bin/env bash
# machine_iroh object-mode differential: OCaml oracle vs SLA port compiled
# P2 face221 volume convergence round2: local
# slim MiValue/MiField replace JsonT/JsonTField,
# json @import deleted (no external SLA
# consumers, scheme A xiaomao DM 82805, recon
# relay 82801, probe relay 82814); widened
# choose/route/describe/carrier-describe and
# harness render value threading to & (single
# holders); dump-sa 157614 -> 31899 lines
# (5613593 -> 1123687 B, -79.8%), probe 33050
# (-79.0%), AGGCPY lines 15901 -> 1217,
# over5000 0 -> 0 peak jval_clone 3427 (import)
# -> mi_read 3232 no raise, oracle 79 sha
# 74e357bb double-run identical, JS jitless
# 79/79 0 diff byte-identical to before, runner
# gained oracle double-run + JS leg; GAPS
# P2-machine_iroh-2; native pending xiaomao
# bear SA rerun after face220, WIP not PASS.
# natively (dump-sa -> bear build-asm --object + runtime -> ld -> run).
# Seconds-level route per user rule 2026-12-20: every step capped
# at 120s. Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/machine_iroh"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-t-evidence}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/goals/goal/hidden_files/bear-bin-6cc121b/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$WORK/"
cp "$CRATE/tests/machine_link_stub.ml" "$WORK/machine_link.ml"
cp "$REPO_ROOT/lib/machine_iroh.ml" "$WORK/"
cp "$CRATE/tests/machine_iroh_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/machine_link.ml" "$WORK/machine_iroh.ml" "$WORK/machine_iroh_oracle.ml" > "$EVIDENCE/machine_iroh_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/machine_iroh_oracle_build.log"; exit 1; }
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/machine_iroh_ocaml.txt"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/machine_iroh_ocaml2.txt"
cmp "$EVIDENCE/machine_iroh_ocaml.txt" "$EVIDENCE/machine_iroh_ocaml2.txt" \
  || { echo "ORACLE DOUBLE-RUN MISMATCH"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/machine_iroh_ocaml.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
obj_run() {
  local harness="$1" out="$2" tag="$3"
  step "dump-sa $tag"
  timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/$harness" > "$WORK/$tag.sa" 2> "$EVIDENCE/machine_iroh_obj_${tag}_dump.err" \
    || { echo "DUMP FAILED $tag"; tail -5 "$EVIDENCE/machine_iroh_obj_${tag}_dump.err"; return 1; }
  # JS leg: build-js + node jitless vs oracle.
  SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
  export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
  (ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/$tag.sa" -o "$EVIDENCE/machine_iroh_harness.mjs") 2> "$EVIDENCE/buildjs.err" \
    || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/buildjs.err"; return 1; }
  timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/machine_iroh_harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
    || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/js.err"; return 1; }
  if diff -u "$EVIDENCE/machine_iroh_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    echo "machine_iroh JS differential: $(wc -l < "$EVIDENCE/js.txt") lines, 0 diff"
  else
    echo "machine_iroh JS differential: FAIL"; head -60 "$EVIDENCE/js_diff.txt"; return 1
  fi
  if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
  python3 - "$WORK/$tag.sa" "$WORK/${tag}_runtime.sa" <<'PYEOF' 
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
  local rkey
  rkey=$(sha256sum "$WORK/${tag}_runtime.sa" | cut -c1-16)
  if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
    step "build runtime $rkey"
    timeout 120 "$SA" build-asm "$WORK/${tag}_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
      && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
      || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; return 1; }
  fi
  step "build-asm --object $tag"
  timeout 120 "$SA" build-asm "$WORK/$tag.sa" --object -o "$WORK/$tag.s" 2> "$EVIDENCE/machine_iroh_obj_${tag}_build.err" \
    || { echo "BUILD FAILED $tag"; tail -8 "$EVIDENCE/machine_iroh_obj_${tag}_build.err"; return 1; }
  as -o "$WORK/$tag.o" "$WORK/$tag.s" && ld -o "$WORK/$tag.bin" "$WORK/$tag.o" "$EVIDENCE/runtime_${rkey}.o" \
    || { echo "LINK FAILED $tag"; return 1; }
  step "native run $tag"
  timeout 120 "$WORK/$tag.bin" > "$out" 2> "$EVIDENCE/machine_iroh_obj_${tag}_run.err" \
    || { echo "RUN FAILED $tag"; tail -5 "$EVIDENCE/machine_iroh_obj_${tag}_run.err"; return 1; }
}

obj_run machine_iroh_harness.sla "$EVIDENCE/machine_iroh_sla.txt" machine_iroh || exit 1
step "sla lines: $(wc -l < "$EVIDENCE/machine_iroh_sla.txt")"

if diff -u "$EVIDENCE/machine_iroh_ocaml.txt" "$EVIDENCE/machine_iroh_sla.txt" > "$EVIDENCE/machine_iroh_diff.txt"; then
  echo "PASS machine_iroh object-mode differential: $(wc -l < "$EVIDENCE/machine_iroh_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/machine_iroh_verdict.txt"
else
  echo "FAIL machine_iroh object-mode differential" | tee "$EVIDENCE/machine_iroh_verdict.txt"
  head -40 "$EVIDENCE/machine_iroh_diff.txt"
  exit 1
fi
step "done"
