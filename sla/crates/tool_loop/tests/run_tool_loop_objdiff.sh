#!/usr/bin/env bash
# tool_loop object-mode differential. The oracle compiles the
# real lib/tool_loop.ml plus dependency surfaces (oracle_src:
# verbatim json/message/stream/turn/tool_loop, permission with
# effect_ renamed, narrow scripted faces for the leaf tools,
# task/hooks/namespace/output/cd-classify/media and host
# services) and dumps the registry, json_to_string, invalid
# arguments, signatures, settlement, authorize outcomes, every
# tool's execute dispatch over the scripted filesystem/process/
# network, scrubbing, execute_calls decline semantics,
# settle_turn, run_loop, bound_outcome, tool_result_json,
# malformed/incomplete settlement and json conversions.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tool_loop"
EVIDENCE="${EVIDENCE:-$HOME/workspace/ococ-sla/evidence/tool_loop}"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
OCAMLRUN="${OCAMLRUN:-$HOME/.opam/5.3.0/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ococ-sla/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ococ-sla/bear-sa/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/ococ-sla/sci-std}"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
# The merged unit (this crate plus permission/message/json
# imports) exceeds bear-sa's default 64MiB source cap.
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
mkdir -p "$EVIDENCE" "$TMPDIR"
WORK="$(mktemp -d "$EVIDENCE/work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$CRATE"/tests/oracle_src/*.ml "$WORK/"
cp "$CRATE/tests/oracle_tool_loop.ml" "$WORK/"
timeout 300 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma str.cma threads.cma \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/stream.ml" "$WORK/turn.ml" \
  "$WORK/permission.ml" "$WORK/agent.ml" "$WORK/ai_freeform.ml" \
  "$WORK/formatter.ml" "$WORK/image_resize.ml" "$WORK/instructions.ml" \
  "$WORK/provider_transport.ml" "$WORK/session_execution.ml" \
  "$WORK/shell_select.ml" "$WORK/tool_media.ml" "$WORK/tool_edit.ml" \
  "$WORK/tool_output.ml" "$WORK/tool_task.ml" "$WORK/tool_hooks.ml" \
  "$WORK/tool_bash.ml" "$WORK/tool_cd_classify.ml" "$WORK/tool_glob.ml" \
  "$WORK/tool_namespace.ml" "$WORK/tool_read.ml" "$WORK/tool_web.ml" \
  "$WORK/tool_grep.ml" "$WORK/tool_patch.ml" "$WORK/tool_loop.ml" \
  "$WORK/oracle_tool_loop.ml" > "$EVIDENCE/tool_loop_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tool_loop_oracle_build.log"; exit 1; }
timeout 180 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tool_loop_ocaml.txt" 2> "$EVIDENCE/tool_loop_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/tool_loop_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/tool_loop_ocaml.txt")"

step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/tool_loop_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/tool_loop_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tool_loop_dump.err"; exit 1; }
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
  timeout 180 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 600 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/tool_loop_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tool_loop_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 180 "$WORK/unit.bin" > "$EVIDENCE/tool_loop_sla.txt" 2> "$EVIDENCE/tool_loop_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tool_loop_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tool_loop_sla.txt")"

if diff -u "$EVIDENCE/tool_loop_ocaml.txt" "$EVIDENCE/tool_loop_sla.txt" > "$EVIDENCE/tool_loop_diff.txt"; then
  echo "PASS tool_loop object-mode differential: $(wc -l < "$EVIDENCE/tool_loop_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/tool_loop_verdict.txt"
else
  echo "FAIL tool_loop object-mode differential" | tee "$EVIDENCE/tool_loop_verdict.txt"
  head -80 "$EVIDENCE/tool_loop_diff.txt"
  exit 1
fi
step "done"
