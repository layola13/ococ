#!/usr/bin/env bash
# mcp_skill object-mode differential: OCaml oracle vs SLA port
# P2 face45 volume convergence: shared ms_push_*/
# h_push_* helpers at 117 push sites; dump-sa 330487
# -> 303433 lines (-8.2%), peak ms_skills_loop 4874.
# P2 face200 round2: MsRegistry/MsEnv value threading
# -> & in-place + outcome carriers drop registry/env
# fields (probe 291632 -> 160685, -44.9%), widened
# MsServed/MsSkill/MsGroup params & + ms_clone_skill
# single clone point; dump-sa 291632 -> 160248 lines
# (10633018 -> 5690858 B, -45.0%), AGGCPY lines
# 16718 -> 15243, over5000 0 -> 0 peak jval_clone
# 3427 (import) no raise. Oracle 70 sha 5e27b0f4
# double-run identical; JS jitless 70/70 0 diff
# byte-identical to before. Runner: oracle double-run
# + JS leg + ORACLE_ONLY/SKIP_NATIVE; native pending
# bear SA rerun (WIP, not PASS).
# compiled natively (dump-sa -> bear build-asm --object +
# runtime -> ld -> run). Seconds-level route: every step
# capped at 120s. Exit 0 iff canonical outputs are identical.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/mcp_skill"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-r-evidence}"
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
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/mcp_skill.ml" "$WORK/"
cp "$CRATE/tests/mcp_stub.ml" "$WORK/mcp.ml"
cp "$CRATE/tests/instructions_stub.ml" "$WORK/instructions.ml"
cp "$CRATE/tests/provider_bedrock_stub.ml" "$WORK/provider_bedrock.ml"
cp "$CRATE/tests/oracle_mcp_skill.ml" "$WORK/main.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/mcp.ml" "$WORK/instructions.ml" "$WORK/provider_bedrock.ml" "$WORK/mcp_skill.ml" "$WORK/main.ml" > "$EVIDENCE/mcp_skill_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/mcp_skill_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/mcp_skill_ocaml.txt" 2> "$EVIDENCE/mcp_skill_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/mcp_skill_oracle_err.log"; exit 1; }
cp "$EVIDENCE/mcp_skill_ocaml.txt" "$WORK/oracle1.txt"
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/mcp_skill_ocaml.txt" 2>> "$EVIDENCE/mcp_skill_oracle_err.log" \
  || { echo "ORACLE RUN2 FAILED"; exit 1; }
cmp "$WORK/oracle1.txt" "$EVIDENCE/mcp_skill_ocaml.txt" || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/mcp_skill_ocaml.txt") (byte-identical x2)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/mcp_skill_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/mcp_skill_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/mcp_skill_dump.err"; exit 1; }
step "JS leg (build-js -> node)"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$WORK/unit.sa" -o "$EVIDENCE/harness.mjs") \
  2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/js.err"; exit 1; }
if diff -u "$EVIDENCE/mcp_skill_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/js.txt") lines, 0 diff"
else
  echo "FAIL JS differential"; head -40 "$EVIDENCE/js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa + JS verified (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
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
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/mcp_skill_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/mcp_skill_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/mcp_skill_sla.txt" 2> "$EVIDENCE/mcp_skill_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/mcp_skill_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/mcp_skill_sla.txt")"

if diff -u "$EVIDENCE/mcp_skill_ocaml.txt" "$EVIDENCE/mcp_skill_sla.txt" > "$EVIDENCE/mcp_skill_diff.txt"; then
  echo "PASS mcp_skill object-mode differential: $(wc -l < "$EVIDENCE/mcp_skill_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/mcp_skill_verdict.txt"
else
  echo "FAIL mcp_skill object-mode differential" | tee "$EVIDENCE/mcp_skill_verdict.txt"
  head -40 "$EVIDENCE/mcp_skill_diff.txt"
  exit 1
fi
step "done"
