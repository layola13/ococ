#!/usr/bin/env bash
# AE11-S14-1 claude_agent_proc differential: ORIGINAL
# lib/claude_agent_proc.ml @ e5af7620 (git-extracted verbatim
# + real lib/json.ml + AE11-S14-PRE Provider_plugins /
# Provider_bedrock stub faces) vs the SLA port, whole and
# object native routes. Oracle runs twice, byte-identical;
# both SLA routes must match the oracle exactly. fn-size
# peak < 5000, heap SA_HEAP_BYTES=1900000000.
# Env: TEST_SLA, SA, SA_STD_PATH, EVIDENCE, OCAMLOPT.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/claude_agent_proc"
EVIDENCE="${EVIDENCE:-$HOME/workspace/ae11-evidence-s14-1-claude_agent_proc}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/bear-sa/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci-std}"
HOME_TC="$HOME/workspace/toolchain-ocaml-4.14.1/root/usr"
OCAMLOPT="${OCAMLOPT:-$HOME_TC/bin/ocamlopt.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME_TC/lib/ocaml/stublibs:$HOME_TC/lib/ocaml}"
REV="${CAP_REV:-e5af7620}"
WORK="$EVIDENCE/work"
mkdir -p "$WORK/cwd" "$WORK/fix/bin1" "$WORK/fix/bin2" "$WORK/oracle"
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAILED: $1"; tail -20 "$2" 2>/dev/null; exit 1; }

# fixtures for which_claude: bin1/claude non-executable,
# bin2/claude executable, ./claude in cwd executable.
printf '#!/bin/sh\nexit 0\n' > "$WORK/fix/bin1/claude"
printf '#!/bin/sh\nexit 0\n' > "$WORK/fix/bin2/claude"
printf '#!/bin/sh\nexit 0\n' > "$WORK/cwd/claude"
chmod 644 "$WORK/fix/bin1/claude"
chmod 755 "$WORK/fix/bin2/claude" "$WORK/cwd/claude"
cp "$CRATE/tests/fake_claude.py" "$WORK/fake_claude.py"

export CAP_CWD="$WORK/cwd"
export CAP_FIX="$WORK/fix"
export CAP_FAKE="$WORK/fake_claude.py"
export CAP_PYTHON="$(command -v python3)"
export CAP_MARKER="base-value"
export CLAUDE_CODE_SIMPLE="1"
export MCP_TOOL_TIMEOUT="5000"
export CLAUDE_CODE_ENTRYPOINT="sdk-ts"

step "extract originals at $REV"
for name in claude_agent_proc json; do
  git -C "$REPO_ROOT" show "$REV:lib/$name.ml" > "$WORK/oracle/$name.ml" \
    || fail "extract $name" /dev/null
done
cp "$REPO_ROOT/sla/assembly/ae11_s14pre_oracle/stubs/provider_plugins.ml" \
   "$REPO_ROOT/sla/assembly/ae11_s14pre_oracle/stubs/provider_bedrock.ml" \
   "$CRATE/tests/claude_agent_proc_oracle.ml" "$WORK/oracle/"

step "build oracle"
(cd "$WORK/oracle" && timeout 300 "$OCAMLOPT" -thread -o oracle \
  unix.cmxa threads.cmxa json.ml provider_bedrock.ml \
  provider_plugins.ml claude_agent_proc.ml \
  claude_agent_proc_oracle.ml) > "$EVIDENCE/oracle_build.log" 2>&1 \
  || fail "oracle build" "$EVIDENCE/oracle_build.log"

for run in 1 2; do
  rm -f "$CAP_CWD"/received-*.log "$CAP_CWD"/signals-*.log
  step "oracle run $run"
  (cd "$CAP_CWD" && timeout 120 "$WORK/oracle/oracle") \
    > "$EVIDENCE/oracle_run$run.txt" 2> "$EVIDENCE/oracle_run$run.err" \
    || fail "oracle run $run" "$EVIDENCE/oracle_run$run.err"
done
cmp "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle_run2.txt" \
  || fail "oracle double-run differs" "$EVIDENCE/oracle_run2.err"
cp "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/claude_agent_proc_ocaml.txt"
step "oracle double-run byte-identical: $(wc -l < "$EVIDENCE/claude_agent_proc_ocaml.txt") lines"

step "dump-sa harness"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/claude_agent_proc_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || fail "dump-sa" "$EVIDENCE/dump.err"

python3 - "$WORK/unit.sa" "$EVIDENCE/fn_size.txt" <<'PY'
import re, sys
peak, peak_fn, cur, cnt = 0, '', None, 0
for line in open(sys.argv[1]).read().splitlines():
    m = re.match(r'@([A-Za-z_][\w]*)\(', line)
    if m and line.rstrip().endswith(':'):
        if cur is not None and cnt > peak:
            peak, peak_fn = cnt, cur
        cur, cnt = m.group(1), 0
    elif cur is not None and line.strip():
        cnt += 1
if cur is not None and cnt > peak:
    peak, peak_fn = cnt, cur
open(sys.argv[2], 'w').write(f'fn-size peak {peak} ({peak_fn})\n')
print(f'fn-size peak {peak} ({peak_fn})')
sys.exit(1 if peak >= 5000 else 0)
PY
[ $? -eq 0 ] || fail "fn-size peak >= 5000" "$EVIDENCE/fn_size.txt"

heap_patch() {
  python3 - "$1" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
s = re.sub(r'SA_HEAP_BYTES,\s*\d+', 'SA_HEAP_BYTES, 1900000000', s)
open(sys.argv[1], 'w').write(s)
PY
}

step "build-asm whole"
timeout 300 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit.s" \
  > "$EVIDENCE/build_whole.log" 2>&1 || fail "build whole" "$EVIDENCE/build_whole.log"
heap_patch "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" \
  || fail "link whole" "$EVIDENCE/build_whole.log"
step "native run whole"
(cd "$CAP_CWD" && timeout 120 "$WORK/unit.bin") \
  > "$EVIDENCE/claude_agent_proc_sla_whole.txt" 2> "$EVIDENCE/run_whole.err" \
  || fail "run whole" "$EVIDENCE/run_whole.err"

step "build-asm object"
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PY'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
sig = 'i64'
for line in lines:
    m = re.match(r'@fn main\(\) -> (\S+)', line)
    if m:
        sig = m.group(1)
externs, seen = [], set()
for line in lines:
    if line.startswith('@extern '):
        name = line.split('(')[0]
        if name not in seen:
            seen.add(name)
            externs.append(line)
open(sys.argv[2], 'w').write(
    '// generated: runtime externs + main real signature\n'
    f'@extern main() -> {sig}\n' + '\n'.join(externs) + '\n')
PY
timeout 300 "$SA" build-asm --fn-size-error 20000 "$WORK/runtime.sa" \
  --runtime -o "$WORK/runtime.s" > "$EVIDENCE/build_runtime.log" 2>&1 \
  || fail "build runtime" "$EVIDENCE/build_runtime.log"
heap_patch "$WORK/runtime.s"
as -o "$WORK/runtime.o" "$WORK/runtime.s" || fail "as runtime" "$EVIDENCE/build_runtime.log"
timeout 300 "$SA" build-asm --fn-size-error 20000 "$WORK/unit.sa" \
  --object -o "$WORK/unit_object.s" > "$EVIDENCE/build_object.log" 2>&1 \
  || fail "build object" "$EVIDENCE/build_object.log"
heap_patch "$WORK/unit_object.s"
as -o "$WORK/unit_object.o" "$WORK/unit_object.s" \
  && ld -o "$WORK/unit_object.bin" "$WORK/unit_object.o" "$WORK/runtime.o" \
  || fail "link object" "$EVIDENCE/build_object.log"
step "native run object"
(cd "$CAP_CWD" && timeout 120 "$WORK/unit_object.bin") \
  > "$EVIDENCE/claude_agent_proc_sla_object.txt" 2> "$EVIDENCE/run_object.err" \
  || fail "run object" "$EVIDENCE/run_object.err"

ok=1
for route in whole object; do
  if diff -u "$EVIDENCE/claude_agent_proc_ocaml.txt" \
       "$EVIDENCE/claude_agent_proc_sla_$route.txt" \
       > "$EVIDENCE/claude_agent_proc_diff_$route.txt"; then
    echo "$route: 0 diff"
  else
    ok=0
    echo "$route: DIFF"
    head -60 "$EVIDENCE/claude_agent_proc_diff_$route.txt"
  fi
done
lines=$(wc -l < "$EVIDENCE/claude_agent_proc_ocaml.txt")
if [ "$ok" -eq 1 ]; then
  echo "PASS claude_agent_proc differential: $lines lines, oracle double-run byte-identical, whole+object 0 diff" \
    | tee "$EVIDENCE/verdict.txt"
else
  echo "FAIL claude_agent_proc differential" | tee "$EVIDENCE/verdict.txt"
  exit 1
fi
step "done"
