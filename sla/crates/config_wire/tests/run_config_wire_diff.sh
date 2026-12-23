#!/usr/bin/env bash
# Differential run: OCaml original (lib/config_wire.ml +
# lib/config_observers.ml) vs SLA port
# (sla/crates/config_wire/src/config_wire.sla). Both sides run
# in scratch roots holding proj/.git; outputs are
# root-normalized. Oracle deps: lib/json.ml, lib/config_wire.ml
# and lib/config_observers.ml originals; config.ml,
# config_load.ml, global_paths.ml, system_prompt.ml,
# shell_select.ml, tool_output.ml, snapshot.ml are the
# extracts in this tests dir (see their headers).
# Env: OCAMLC, SLA_TEST_SLA, EVIDENCE (see run_model_ref_diff.sh).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml/stublibs}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/goals/goal/hidden_files/ocaml-sci-sla-59527-s4b3clean/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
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

OROOT="$WORK/cw-ocaml"
SROOT="$WORK/cw-sla"
mkdir -p "$OROOT/proj/sub" "$OROOT/proj/.git" "${OROOT}2/plain"
mkdir -p "$SROOT/proj/sub" "$SROOT/proj/.git" "${SROOT}2/plain"

cp lib/json.ml lib/config_wire.ml lib/config_observers.ml sla/crates/config_wire/tests/config.ml sla/crates/config_wire/tests/config_load.ml sla/crates/config_wire/tests/global_paths.ml sla/crates/config_wire/tests/system_prompt.ml sla/crates/config_wire/tests/shell_select.ml sla/crates/config_wire/tests/tool_output.ml sla/crates/config_wire/tests/snapshot.ml "$WORK/"
sed "s|__ROOT__|$OROOT|g" sla/crates/config_wire/tests/config_wire_oracle.ml > "$WORK/config_wire_oracle.ml"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/config.ml" "$WORK/config_load.ml" "$WORK/global_paths.ml" "$WORK/system_prompt.ml" "$WORK/shell_select.ml" "$WORK/tool_output.ml" "$WORK/snapshot.ml" "$WORK/config_observers.ml" "$WORK/config_wire.ml" "$WORK/config_wire_oracle.ml"
"$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/config_wire_ocaml_raw.txt" 2> "$EVIDENCE/config_wire_exn_evidence.txt"

sed -e "s|__ROOT__|$SROOT|g" -e "s|@import \"../src/config_wire.sla\"|@import \"$PWD/sla/crates/config_wire/src/config_wire.sla\"|" sla/crates/config_wire/tests/config_wire_harness.sla > "$WORK/config_wire_harness.sla"
native_run "$WORK/config_wire_harness.sla" "$EVIDENCE/config_wire_sla_raw.txt" "$EVIDENCE/config_wire_sla_stderr.txt"
cat "$EVIDENCE/config_wire_sla_raw.txt" > "$EVIDENCE/config_wire_sla_decoded.txt"

sed "s|$OROOT|<ROOT>|g" "$EVIDENCE/config_wire_ocaml_raw.txt" > "$EVIDENCE/config_wire_ocaml.txt"
sed "s|$SROOT|<ROOT>|g" "$EVIDENCE/config_wire_sla_decoded.txt" > "$EVIDENCE/config_wire_sla.txt"

if diff -u "$EVIDENCE/config_wire_ocaml.txt" "$EVIDENCE/config_wire_sla.txt" > "$EVIDENCE/config_wire_diff.txt"; then
  echo "config_wire differential: PASS ($(wc -l < "$EVIDENCE/config_wire_ocaml.txt") canonical lines, 0 diff)"
else
  echo "config_wire differential: FAIL"
  cat "$EVIDENCE/config_wire_diff.txt"
  exit 1
fi
