#!/usr/bin/env bash
# Differential run: OCaml stdlib Filename/String vs SLA fs_util.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/goals/goal/hidden_files/ocaml-sci-sla-59527-s4b3clean/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-c}"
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

cp sla/crates/fs_util/tests/fsstat_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cma "$WORK/fsstat_oracle.ml"
mkdir -p "$WORK/fix/dir1"
touch "$WORK/fix/file1" "$WORK/fix/exec1"
chmod 644 "$WORK/fix/file1"
chmod 755 "$WORK/fix/exec1" "$WORK/fix/dir1"
ln -s dir1 "$WORK/fix/linkdir"
ln -s exec1 "$WORK/fix/linkexec"
ln -s nowhere "$WORK/fix/dangling"
ln -s loop "$WORK/fix/loop"
FIXDIR="$WORK/fix" "$WORK/oracle" > "$EVIDENCE/fs_util_ocaml.txt"

native_run sla/crates/fs_util/tests/fsstat_harness.sla "$EVIDENCE/fs_util_sla_raw.txt" "$EVIDENCE/fs_util_sla_stderr.txt" FIXDIR="$WORK/fix"
cat "$EVIDENCE/fs_util_sla_raw.txt" > "$EVIDENCE/fs_util_sla.txt"

if diff -u "$EVIDENCE/fs_util_ocaml.txt" "$EVIDENCE/fs_util_sla.txt" > "$EVIDENCE/fs_util_diff.txt"; then
  echo "fs_util differential: PASS ($(wc -l < "$EVIDENCE/fs_util_ocaml.txt") canonical lines, 0 diff)"
else
  echo "fs_util differential: FAIL"
  cat "$EVIDENCE/fs_util_diff.txt"
  exit 1
fi
