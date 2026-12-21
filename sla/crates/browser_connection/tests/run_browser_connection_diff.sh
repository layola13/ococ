#!/usr/bin/env bash
# browser_connection whole+object native differential.
# Oracle: original lib/browser_connection.ml + real
# lib/json.ml extracted verbatim from git e5af7620 (181
# baseline), compiled with system ocamlopt (OCaml 4.14.1),
# run twice and required byte-identical. SLA harness runs
# on BOTH the whole route (build-asm) and the --object +
# runtime route; both must match the oracle exactly.
# fn-size peak must stay < 5000; heap SA_HEAP_BYTES is
# patched to 1900000000 on every route.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/browser_connection"
EVIDENCE="${EVIDENCE:-$HOME/workspace/ae11-evidence-s14-1-browser_connection}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/bear-sa/_build/default/bin/main.exe}"
REV="${BC_REV:-e5af7620}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$HOME/workspace/sci-corpus" ]; then
  export SA_STD_PATH="$HOME/workspace/sci-corpus"
fi
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAILED: $1"; tail -8 "$2" 2>/dev/null; exit 1; }

step "extract oracle sources at $REV"
git -C "$REPO_ROOT" show "$REV:lib/json.ml" > "$WORK/json.ml" \
  || fail "extract json.ml" "$EVIDENCE/oracle_build.log"
git -C "$REPO_ROOT" show "$REV:lib/browser_connection.ml" \
  > "$WORK/browser_connection.ml" \
  || fail "extract browser_connection.ml" "$EVIDENCE/oracle_build.log"
cp "$CRATE/tests/browser_connection_oracle.ml" "$WORK/"
step "build oracle"
timeout 180 ocamlopt -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cmxa threads.cmxa \
  "$WORK/json.ml" "$WORK/browser_connection.ml" \
  "$WORK/browser_connection_oracle.ml" \
  > "$EVIDENCE/oracle_build.log" 2>&1 \
  || fail "oracle build" "$EVIDENCE/oracle_build.log"
timeout 120 "$WORK/oracle" > "$EVIDENCE/oracle_run1.txt" \
  2> "$EVIDENCE/oracle_run.err" \
  || fail "oracle run1" "$EVIDENCE/oracle_run.err"
timeout 120 "$WORK/oracle" > "$EVIDENCE/oracle_run2.txt" \
  2>> "$EVIDENCE/oracle_run.err" \
  || fail "oracle run2" "$EVIDENCE/oracle_run.err"
cmp -s "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle_run2.txt" \
  || { echo "FAILED: oracle double-run differs"; exit 1; }
cp "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/browser_connection_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/browser_connection_ocaml.txt") (double-run byte-identical)"

step "dump-sa"
timeout 180 "$TEST_SLA" --dump-sa \
  "$CRATE/tests/browser_connection_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || fail "dump-sa" "$EVIDENCE/dump.err"

python3 - "$WORK/unit.sa" "$EVIDENCE/fn_size.txt" <<'PYEOF'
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
PYEOF
[ $? -eq 0 ] || { echo "FAILED: fn-size peak >= 5000"; exit 1; }

heap_patch() {
  sed -i -E 's/SA_HEAP_BYTES,[[:space:]]*[0-9]+/SA_HEAP_BYTES, 1900000000/' "$1"
}

step "build-asm whole"
timeout 300 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit.s" \
  > "$EVIDENCE/build_whole.log" 2>&1 \
  || fail "build-asm whole" "$EVIDENCE/build_whole.log"
heap_patch "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" \
  && ld -o "$WORK/unit.bin" "$WORK/unit.o" \
  || fail "as/ld whole" "$EVIDENCE/build_whole.log"
step "native run whole"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/browser_connection_sla_whole.txt" \
  2> "$EVIDENCE/run_whole.err") \
  || fail "run whole" "$EVIDENCE/run_whole.err"

step "build-asm object"
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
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
PYEOF
timeout 300 "$SA" build-asm --fn-size-error 20000 "$WORK/runtime.sa" \
  --runtime -o "$WORK/runtime.s" \
  > "$EVIDENCE/build_runtime.log" 2>&1 \
  || fail "build runtime" "$EVIDENCE/build_runtime.log"
heap_patch "$WORK/runtime.s"
as -o "$WORK/runtime.o" "$WORK/runtime.s" \
  || fail "as runtime" "$EVIDENCE/build_runtime.log"
timeout 300 "$SA" build-asm --fn-size-error 20000 "$WORK/unit.sa" \
  --object -o "$WORK/unit_object.s" \
  > "$EVIDENCE/build_object.log" 2>&1 \
  || fail "build-asm object" "$EVIDENCE/build_object.log"
heap_patch "$WORK/unit_object.s"
as -o "$WORK/unit_object.o" "$WORK/unit_object.s" \
  && ld -o "$WORK/unit_object.bin" "$WORK/unit_object.o" "$WORK/runtime.o" \
  || fail "as/ld object" "$EVIDENCE/build_object.log"
step "native run object"
(ulimit -s unlimited; timeout 120 "$WORK/unit_object.bin" \
  > "$EVIDENCE/browser_connection_sla_object.txt" \
  2> "$EVIDENCE/run_object.err") \
  || fail "run object" "$EVIDENCE/run_object.err"

ok=1
for route in whole object; do
  if diff -u "$EVIDENCE/browser_connection_ocaml.txt" \
      "$EVIDENCE/browser_connection_sla_${route}.txt" \
      > "$EVIDENCE/browser_connection_diff_${route}.txt"; then
    echo "$route: 0 diff"
  else
    echo "$route: DIFF"
    head -40 "$EVIDENCE/browser_connection_diff_${route}.txt"
    ok=0
  fi
done
lines=$(wc -l < "$EVIDENCE/browser_connection_ocaml.txt")
peak=$(cat "$EVIDENCE/fn_size.txt")
if [ "$ok" -eq 1 ]; then
  echo "PASS browser_connection whole+object differential: $lines lines, 0 diff, $peak, heap SA_HEAP_BYTES=1900000000" \
    | tee "$EVIDENCE/browser_connection_verdict.txt"
else
  echo "FAIL browser_connection differential" \
    | tee "$EVIDENCE/browser_connection_verdict.txt"
  exit 1
fi
step "done"
