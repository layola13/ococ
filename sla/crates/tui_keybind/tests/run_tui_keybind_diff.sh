#!/bin/bash
# tui_keybind differential runner: SLA harness vs OCaml oracle
# (real lib/json.ml + lib/tui_keybind.ml).
set -u
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
EVIDENCE="${EVIDENCE:-/tmp}"
TEST_SLA="$HOME/workspace/goals/goal/hidden_files/ocaml-sci-sla-59527-s4b3clean/_build/default/test/test_sla.exe"
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export LD_LIBRARY_PATH="$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
OCAMLRUN="$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlrun"
WORK="$(mktemp -d /tmp/tui_keybind_diff.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

# native leg (xiaomao ruling 85891): dump-sa -> build-asm -> as/ld -> run;
# exit code is the native process code. No interp leg anywhere.
NATIVE_SEQ=0
native_run() {
  # usage: native_run <harness> <stdout> <stderr> [VAR=value ...]
  local harness="$1" out="$2" err="$3"; shift 3
  NATIVE_SEQ=$((NATIVE_SEQ+1))
  local base="$WORK/native_$NATIVE_SEQ"
  timeout 300 "${SLA_TEST_SLA:-${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}}" --dump-sa "$harness" > "$base.sa" 2> "$err.dump" || { echo "DUMP FAILED $harness"; tail -5 "$err.dump"; return 1; }
  (ulimit -s unlimited; SA_NO_INLINE=1 SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci_local}" timeout 900 "${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}" --fn-size-error "${FN_SIZE:-5000}" build-asm "$base.sa" -o "$base.s") > "$err.buildasm" 2>&1 || { echo "BUILD-ASM FAILED $harness"; tail -5 "$err.buildasm"; return 1; }
  timeout 300 as "$base.s" -o "$base.o" 2> "$err.as" || { echo "AS FAILED $harness"; tail -5 "$err.as"; return 1; }
  timeout 120 ld "$base.o" -o "$base" -lc -lm -lpthread --dynamic-linker /lib64/ld-linux-x86-64.so.2 2> "$err.ld" || { echo "LD FAILED $harness"; tail -5 "$err.ld"; return 1; }
  env "$@" timeout 300 "$base" > "$out" 2> "$err"
}

# SLA side
native_run "$ROOT/sla/crates/tui_keybind/tests/tui_keybind_harness.sla" "$EVIDENCE/tui_keybind_sla_raw.txt" "$EVIDENCE/tui_keybind_sla_stderr.txt"
cat "$EVIDENCE/tui_keybind_sla_raw.txt" > "$EVIDENCE/tui_keybind_sla.txt"

# OCaml oracle side
cp "$ROOT/lib/json.ml" "$WORK/json.ml"
cp "$ROOT/lib/tui_keybind.ml" "$WORK/tui_keybind.ml"
cp "$ROOT/sla/crates/tui_keybind/tests/tui_keybind_oracle.ml" "$WORK/oracle.ml"
(cd "$WORK" && "$OCAMLC" -thread -o oracle unix.cma threads.cma json.ml tui_keybind.ml oracle.ml) \
  > "$EVIDENCE/tui_keybind_oracle_build.log" 2>&1
if [ ! -x "$WORK/oracle" ]; then
  echo "tui_keybind differential: ORACLE BUILD FAILED"
  tail -20 "$EVIDENCE/tui_keybind_oracle_build.log"
  exit 1
fi
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tui_keybind_ocaml.txt" 2> "$EVIDENCE/tui_keybind_ocaml_stderr.txt"

if diff -u "$EVIDENCE/tui_keybind_ocaml.txt" "$EVIDENCE/tui_keybind_sla.txt" > "$EVIDENCE/tui_keybind_diff.txt"; then
  N=$(wc -l < "$EVIDENCE/tui_keybind_ocaml.txt")
  echo "tui_keybind differential: PASS ($N canonical lines, 0 diff)"
else
  echo "tui_keybind differential: FAIL"
  head -60 "$EVIDENCE/tui_keybind_diff.txt"
  exit 1
fi
