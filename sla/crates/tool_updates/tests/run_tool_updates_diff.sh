#!/usr/bin/env bash
# Differential run: OCaml original (lib/tool_updates.ml over
# lib/json.ml) vs SLA port. Exit 0 iff outputs are identical.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml/stublibs}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/goals/goal/hidden_files/ocaml-sci-sla-59527-s4b3clean/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-g}"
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

cp lib/json.ml lib/tool_updates.ml sla/crates/tool_updates/tests/tool_updates_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/tool_updates.ml" "$WORK/tool_updates_oracle.ml"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlrun}"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tool_updates_ocaml.txt"

# Harness split in three programs: referee cost is
# superlinear in program size for this crate (G9); outputs
# concatenate in oracle order.
native_run sla/crates/tool_updates/tests/tool_updates_harness_1.sla "$EVIDENCE/tool_updates_sla_1_raw.txt" "$EVIDENCE/tool_updates_sla_stderr.txt"
# Harness 2 split again (2a/2b): interpreter runtime for the
# fold cases is minutes under shared-CPU contention.
native_run sla/crates/tool_updates/tests/tool_updates_harness_2a.sla "$EVIDENCE/tool_updates_sla_2a_raw.txt" "$EVIDENCE/tool_updates_sla_stderr.txt"
native_run sla/crates/tool_updates/tests/tool_updates_harness_2b.sla "$EVIDENCE/tool_updates_sla_2b_raw.txt" "$EVIDENCE/tool_updates_sla_stderr.txt"
native_run sla/crates/tool_updates/tests/tool_updates_harness_3.sla "$EVIDENCE/tool_updates_sla_3_raw.txt" "$EVIDENCE/tool_updates_sla_stderr.txt"
cat "$EVIDENCE/tool_updates_sla_1_raw.txt" "$EVIDENCE/tool_updates_sla_2a_raw.txt" "$EVIDENCE/tool_updates_sla_2b_raw.txt" "$EVIDENCE/tool_updates_sla_3_raw.txt" > "$EVIDENCE/tool_updates_sla.txt"

if diff -u "$EVIDENCE/tool_updates_ocaml.txt" "$EVIDENCE/tool_updates_sla.txt" > "$EVIDENCE/tool_updates_diff.txt"; then
  echo "tool_updates differential: PASS ($(wc -l < "$EVIDENCE/tool_updates_ocaml.txt") canonical lines, 0 diff)"
else
  echo "tool_updates differential: FAIL"
  cat "$EVIDENCE/tool_updates_diff.txt"
  exit 1
fi
