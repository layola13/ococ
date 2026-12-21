#!/usr/bin/env bash
# Browser_rpc differential: OCaml lib/browser_rpc.ml @181
# baseline e5af7620 (verbatim, with real lib/json.ml and
# lib/message.ml from the same baseline) vs the SLA port.
# Oracle runs twice and must be byte-identical; the SLA
# harness runs on both the whole route and the --object +
# runtime route; both must match the oracle with 0 diff.
# fn-size peak must stay < 5000; heap SA_HEAP_BYTES=1900000000.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/browser_rpc"
EVIDENCE="${EVIDENCE:-$HOME/workspace/ae11-evidence-s14-1-browser_rpc}"
BASELINE="e5af7620"
TC="$HOME/workspace/toolchain142/usr"
OCAMLC="${OCAMLC:-$TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$TC/bin/ocamlrun}"
export OCAMLLIB="${OCAMLLIB:-$TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/bear-sa/_build/default/bin/main.exe}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$HOME/workspace/sci-std" ]; then
  export SA_STD_PATH="$HOME/workspace/sci-std"
fi
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAIL browser_rpc differential: $1" | tee "$EVIDENCE/verdict.txt"; exit 1; }
heap_patch() {
  python3 - "$1" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
s = re.sub(r'SA_HEAP_BYTES,\s*\d+', 'SA_HEAP_BYTES, 1900000000', s)
open(sys.argv[1], 'w').write(s)
PY
}

step "extract oracle sources @ $BASELINE"
for f in json message browser_rpc; do
  git -C "$REPO_ROOT" show "$BASELINE:lib/$f.ml" > "$WORK/$f.ml" \
    || fail "git show $f.ml"
done
cp "$CRATE/tests/browser_rpc_oracle.ml" "$WORK/"
step "build oracle"
timeout 300 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/browser_rpc.ml" \
  "$WORK/browser_rpc_oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { tail -20 "$EVIDENCE/oracle_build.log"; fail "oracle build"; }
timeout 300 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle_run1.txt" 2> "$EVIDENCE/oracle_err.log" \
  || { tail -5 "$EVIDENCE/oracle_err.log"; fail "oracle run1"; }
timeout 300 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle_run2.txt" 2>> "$EVIDENCE/oracle_err.log" \
  || fail "oracle run2"
cmp -s "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle_run2.txt" \
  || fail "oracle double-run not byte-identical"
cp "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/oracle.txt") (double-run byte-identical)"

step "dump-sa"
timeout 600 "$TEST_SLA" --dump-sa "$CRATE/tests/browser_rpc_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { tail -5 "$EVIDENCE/dump.err"; fail "dump-sa"; }
python3 - "$WORK/unit.sa" "$EVIDENCE/fn_size.txt" <<'PY' || fail "fn-size peak >= 5000"
import re, sys
peak, peak_fn, cur, cnt = 0, '', None, 0
for line in open(sys.argv[1]):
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
sys.exit(0 if peak < 5000 else 1)
PY

step "build-asm whole"
timeout 900 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit.s" \
  > "$EVIDENCE/build_whole.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_whole.log"; fail "build-asm whole"; }
heap_patch "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" || fail "as whole"
ld -o "$WORK/unit.bin" "$WORK/unit.o" || fail "ld whole"
step "native run whole"
(ulimit -s unlimited; timeout 300 "$WORK/unit.bin" > "$EVIDENCE/sla_whole.txt" 2> "$EVIDENCE/run_whole.err") \
  || { tail -5 "$EVIDENCE/run_whole.err"; fail "run whole"; }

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
timeout 900 "$SA" build-asm --fn-size-error 20000 "$WORK/runtime.sa" \
  --runtime -o "$WORK/runtime.s" > "$EVIDENCE/build_runtime.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_runtime.log"; fail "build runtime"; }
heap_patch "$WORK/runtime.s"
as -o "$WORK/runtime.o" "$WORK/runtime.s" || fail "as runtime"
timeout 900 "$SA" build-asm --fn-size-error 20000 "$WORK/unit.sa" \
  --object -o "$WORK/unit_object.s" > "$EVIDENCE/build_object.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_object.log"; fail "build-asm object"; }
heap_patch "$WORK/unit_object.s"
as -o "$WORK/unit_object.o" "$WORK/unit_object.s" || fail "as object"
ld -o "$WORK/unit_object.bin" "$WORK/unit_object.o" "$WORK/runtime.o" \
  || fail "ld object"
step "native run object"
(ulimit -s unlimited; timeout 300 "$WORK/unit_object.bin" > "$EVIDENCE/sla_object.txt" 2> "$EVIDENCE/run_object.err") \
  || { tail -5 "$EVIDENCE/run_object.err"; fail "run object"; }

ok=1
diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/sla_whole.txt" > "$EVIDENCE/diff_whole.txt" || ok=0
diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/sla_object.txt" > "$EVIDENCE/diff_object.txt" || ok=0
if [ "$ok" = 1 ]; then
  echo "PASS browser_rpc differential: $(wc -l < "$EVIDENCE/oracle.txt") lines, whole+object 0 diff, $(cat "$EVIDENCE/fn_size.txt")" \
    | tee "$EVIDENCE/verdict.txt"
else
  head -60 "$EVIDENCE/diff_whole.txt"
  fail "diff (see diff_whole.txt / diff_object.txt)"
fi
step "done"
