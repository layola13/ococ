#!/usr/bin/env bash
# P2 face183 second volume convergence: FpView
# value threading -> &FpView in-place, FpStep drops
# embedded view (harness fp_clone_view holders keep
# value semantics), fp_push_row &Vec, FpField copies
# -> &view.fields[ci]; dump-sa 329267 -> 277853
# lines (11914022 -> 9963092 B, -15.6%/-16.4%),
# fn-size over5000 0 -> 0 peak fe_requested_schema
# 4975 (import). Oracle 445 lines sha 589029ed
# double-run byte-identical; JS jitless 445/445
# 0 diff byte-identical to before. Native pending
# bear SA rerun (WIP, not PASS).
# form_present object-mode differential: oracle (lib/json.ml
# P2 face30 volume convergence: shared fpr_push_*/
# h_push_* helpers at 498 push sites; dump-sa 480387
# -> 369380 lines (17643642 -> 13412416 B,
# -23.1%/-24.0%), fn-size over5000 0 -> 0 peak
# fe_requested_schema 4975. Oracle 445 lines sha
# 589029ed double-run identical; JS node --jitless
# 445/445 0 diff byte-identical to before. Runner
# paths/OCAMLLIB modernized + ORACLE_ONLY/
# SKIP_NATIVE; native pending bear SA rerun (WIP).
# + lib/form_present.ml) vs SLA port compiled natively.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/form_present"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-s-evidence/form_present}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="$HOME_TC/bin/ocamlc.opt"; OCAMLRUN="$HOME_TC/bin/ocamlrun"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/goals/goal/hidden_files/bear-bin-6cc121b/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"; WORK="$(mktemp -d "$HOME/.fpwork.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s); step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
cd "$REPO_ROOT"

step "oracle"
cp lib/json.ml lib/tui_util.ml lib/form_present.ml "$WORK/"
cp "$CRATE/tests/form_present_oracle.ml" "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/tui_util.ml" "$WORK/form_present.ml" "$WORK/oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -5 "$EVIDENCE/oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle.txt" 2> "$EVIDENCE/oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/oracle.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/form_present_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/dump.err"; exit 1; }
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
  echo "PASS form_present object-mode differential: $(wc -l < "$EVIDENCE/oracle.txt") lines, 0 diff" | tee "$EVIDENCE/verdict.txt"
else
  echo "FAIL form_present object-mode differential" | tee "$EVIDENCE/verdict.txt"; head -40 "$EVIDENCE/diff.txt"; exit 1
fi
step "done"
