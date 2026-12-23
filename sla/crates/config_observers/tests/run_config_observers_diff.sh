#!/usr/bin/env bash
# Differential run: OCaml lib/config_observers.ml vs SLA port.
# Config/Shell_select/Tool_output/Snapshot are stub faces with
# verbatim create/transform/reload semantics (see stub_*.ml).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/goals/goal/hidden_files/ocaml-sci-sla-59527-s4b3clean/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-o}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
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

cp lib/json.ml "$WORK/json.ml"
cp sla/crates/config_observers/tests/stub_config.ml "$WORK/config.ml"
cp sla/crates/config_observers/tests/stub_shell_select.ml "$WORK/shell_select.ml"
cp sla/crates/config_observers/tests/stub_tool_output.ml "$WORK/tool_output.ml"
cp sla/crates/config_observers/tests/stub_snapshot.ml "$WORK/snapshot.ml"
cp lib/config_observers.ml "$WORK/config_observers.ml"
cp sla/crates/config_observers/tests/config_observers_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/config.ml" "$WORK/shell_select.ml" "$WORK/tool_output.ml" "$WORK/snapshot.ml" "$WORK/config_observers.ml" "$WORK/config_observers_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/config_observers_ocaml.txt"

native_run sla/crates/config_observers/tests/config_observers_harness.sla "$EVIDENCE/config_observers_sla_raw.txt" "$EVIDENCE/config_observers_sla_stderr.txt"
cat "$EVIDENCE/config_observers_sla_raw.txt" > "$EVIDENCE/config_observers_sla.txt"

if diff -u "$EVIDENCE/config_observers_ocaml.txt" "$EVIDENCE/config_observers_sla.txt" > "$EVIDENCE/config_observers_diff.txt"; then
  echo "config_observers differential: PASS ($(wc -l < "$EVIDENCE/config_observers_ocaml.txt") canonical lines, 0 diff)"
else
  echo "config_observers differential: FAIL"
  cat "$EVIDENCE/config_observers_diff.txt"
  exit 1
fi
