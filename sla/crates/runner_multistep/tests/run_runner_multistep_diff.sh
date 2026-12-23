#!/usr/bin/env bash
# P2 face109 volume convergence: shared rm_push_*/h_push_*
# helpers at 28 push sites; dump-sa 27332 -> 24720 lines
# (931453 -> 838962 B, -9.6%/-9.9%), fn-size over5000
# 0 -> 0 peak 2767 -> 2216. Oracle 48 lines sha d87db384
# double-run identical (ORACLE_ONLY); JS node --jitless
# 48/48 0 diff byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
# Differential run: OCaml original (lib/runner_multistep.ml
# with scripted Session_runner/Compaction stubs and the real
# Permission reply logic + Acp.stop_reason; see tests/oracle/)
# vs SLA port
# (sla/crates/runner_multistep/src/runner_multistep.sla). Exit 0 iff
# canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
# json.ml references Thread.yield, so the oracle links
# unix.cma + threads.cma.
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

cp sla/crates/runner_multistep/tests/oracle/*.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/message.ml" "$WORK/permission.ml" "$WORK/session.ml" "$WORK/session_store.ml" "$WORK/compaction.ml" "$WORK/acp.ml" "$WORK/session_runner.ml" "$WORK/runner_multistep.ml" "$WORK/main.ml"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/runner_multistep_ocaml.txt" 2> "$EVIDENCE/runner_multistep_exn_evidence.txt"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

native_run sla/crates/runner_multistep/tests/runner_multistep_harness.sla "$EVIDENCE/runner_multistep_sla_raw.txt" "$EVIDENCE/runner_multistep_sla_stderr.txt"
cat "$EVIDENCE/runner_multistep_sla_raw.txt" > "$EVIDENCE/runner_multistep_sla.txt"

if diff -u "$EVIDENCE/runner_multistep_ocaml.txt" "$EVIDENCE/runner_multistep_sla.txt" > "$EVIDENCE/runner_multistep_diff.txt"; then
  echo "runner_multistep differential: PASS ($(wc -l < "$EVIDENCE/runner_multistep_ocaml.txt") canonical lines, 0 diff)"
else
  echo "runner_multistep differential: FAIL"
  cat "$EVIDENCE/runner_multistep_diff.txt"
  exit 1
fi
