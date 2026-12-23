#!/usr/bin/env bash
# P2 face150 volume convergence: shared km_lit/km_cat_lit/
# km_print_* + km_owner_none/km_owner_is + km_dec_users,
# harness cancel_case/acquire_release, outcome constants
# inlined; dump-sa 2821 -> 2725 lines (88976 -> 85993 B,
# -3.4%/-3.4%), fn-size over5000 0 -> 0 peak km_push_entry
# 311. Oracle 15 lines sha 1ba4163d double-run identical,
# interp diff PASS, JS node --jitless 15/15 0 diff
# byte-identical. Parallel-array / queue-split / step-helper
# trials reverted (see GAPS P2-keyed_mutex-1). Native
# pending bear SA rerun (WIP, not PASS).
# (face120: &KeyedMutex in-place + km_push_* helpers,
# dump-sa 12816 -> 2821.)
# Differential run: OCaml original (lib/keyed_mutex.ml) vs SLA port
# (sla/crates/keyed_mutex/src/keyed_mutex.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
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

cp lib/keyed_mutex.ml sla/crates/keyed_mutex/tests/keyed_mutex_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/keyed_mutex.ml" "$WORK/keyed_mutex_oracle.ml"
"${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}" "$WORK/oracle" > "$EVIDENCE/keyed_mutex_ocaml.txt" 2> "$EVIDENCE/keyed_mutex_exn_evidence.txt"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

native_run sla/crates/keyed_mutex/tests/keyed_mutex_harness.sla "$EVIDENCE/keyed_mutex_sla_raw.txt" "$EVIDENCE/keyed_mutex_sla_stderr.txt"
cat "$EVIDENCE/keyed_mutex_sla_raw.txt" > "$EVIDENCE/keyed_mutex_sla.txt"

if diff -u "$EVIDENCE/keyed_mutex_ocaml.txt" "$EVIDENCE/keyed_mutex_sla.txt" > "$EVIDENCE/keyed_mutex_diff.txt"; then
  echo "keyed_mutex differential: PASS ($(wc -l < "$EVIDENCE/keyed_mutex_ocaml.txt") canonical lines, 0 diff)"
else
  echo "keyed_mutex differential: FAIL"
  cat "$EVIDENCE/keyed_mutex_diff.txt"
  exit 1
fi
