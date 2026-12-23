#!/usr/bin/env bash
# session_runner differential: OCaml oracle (pure entry
# points replicated from lib/session_runner.ml; dependency
# closure is host-side) vs SLA port, native only
# (dump-sa -> build-asm whole -> as+ld -> run; xiaomao 85891).
# Exit 0 iff native canonical output matches the oracle.
# Env: OCAMLC, TEST_SLA, SA, REPO_ROOT, EVIDENCE.
set -u
MODULE=session_runner
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CRATE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="${REPO_ROOT:-}"
if [ -z "$REPO_ROOT" ]; then
  if [ -f "$SCRIPT_DIR/../../../../lib/$MODULE.ml" ]; then
    REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
  else
    REPO_ROOT="$HOME/workspace/bear-ocaml/wt-sla-ac"
  fi
fi
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
TEST_SLA="${TEST_SLA:-$(dirname "$REPO_ROOT")/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$(dirname "$REPO_ROOT")/bear-sa/_build/default/bin/main.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence/$MODULE}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Stage the crate in the landed layout so ../../ imports
# resolve identically from the draft tree and sla/crates/.
mkdir -p "$WORK/sla/crates"
cp -r "$CRATE_DIR" "$WORK/sla/crates/$MODULE"
for dep in str_util json float_bits_util; do
  ln -s "$REPO_ROOT/sla/crates/$dep" "$WORK/sla/crates/$dep"
done
HARNESS="$WORK/sla/crates/$MODULE/tests/${MODULE}_harness.sla"

step() { echo "[$(date +%T)] $1"; }

step "build oracle"
cp "$CRATE_DIR/tests/${MODULE}_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -I "$WORK" -o "$WORK/oracle" \
  "$WORK/${MODULE}_oracle.ml" \
  > "$EVIDENCE/${MODULE}_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/${MODULE}_oracle_build.log"; exit 1; }
timeout 120 "$WORK/oracle" > "$EVIDENCE/${MODULE}_ocaml.txt" \
  2> "$EVIDENCE/${MODULE}_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/${MODULE}_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/${MODULE}_ocaml.txt")"

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$HARNESS" > "$WORK/unit.sa" \
  2> "$EVIDENCE/${MODULE}_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/${MODULE}_dump.err"; exit 1; }
step "build-asm whole"
timeout 120 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit.s" \
  2> "$EVIDENCE/${MODULE}_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/${MODULE}_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
timeout 120 "$WORK/unit.bin" > "$EVIDENCE/${MODULE}_native.txt" \
  2> "$EVIDENCE/${MODULE}_native_run.err" \
  || { echo "NATIVE RUN FAILED"; tail -5 "$EVIDENCE/${MODULE}_native_run.err"; exit 1; }

fail=0
for route in native; do
  if diff -u "$EVIDENCE/${MODULE}_ocaml.txt" "$EVIDENCE/${MODULE}_${route}.txt" \
      > "$EVIDENCE/${MODULE}_${route}_diff.txt"; then
    echo "PASS $MODULE $route differential: $(wc -l < "$EVIDENCE/${MODULE}_ocaml.txt") canonical lines, 0 diff"
  else
    echo "FAIL $MODULE $route differential"
    head -40 "$EVIDENCE/${MODULE}_${route}_diff.txt"
    fail=1
  fi
done
exit $fail
