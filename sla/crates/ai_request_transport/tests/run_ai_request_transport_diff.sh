#!/usr/bin/env bash
# P2 face111 volume convergence: shared art_push_* helpers
# at 88 push sites; dump-sa 23626 -> 10826 lines
# (812760 -> 365119 B, -54.2%/-55.1%), fn-size over5000
# 0 -> 0 peak 1776 -> 1172. Oracle 45 lines sha e5f2e6a0
# double-run identical (ORACLE_ONLY); JS node --jitless
# 45/45 0 diff byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
# Differential run: OCaml original (lib/ai_request_transport.ml) vs SLA port
# (sla/crates/ai_request_transport/src/ai_request_transport.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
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

# Ai_core endpoint face: verbatim extract lib/ai_core.ml 867-965
# (trim_base_url .. endpoint_render) as module Ai_core_face.
sed -n '867,965p' lib/ai_core.ml > "$WORK/ai_core_face.ml"
sed 's/Ai_core\./Ai_core_face./g' lib/ai_request_transport.ml > "$WORK/ai_request_transport.ml"
cp sla/crates/ai_request_transport/tests/ai_request_transport_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/ai_core_face.ml" "$WORK/ai_request_transport.ml" "$WORK/ai_request_transport_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/ai_request_transport_ocaml.txt" 2> "$EVIDENCE/ai_request_transport_exn_evidence.txt"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

native_run sla/crates/ai_request_transport/tests/ai_request_transport_harness.sla "$EVIDENCE/ai_request_transport_sla_raw.txt" "$EVIDENCE/ai_request_transport_sla_stderr.txt"
cat "$EVIDENCE/ai_request_transport_sla_raw.txt" > "$EVIDENCE/ai_request_transport_sla.txt"

if diff -u "$EVIDENCE/ai_request_transport_ocaml.txt" "$EVIDENCE/ai_request_transport_sla.txt" > "$EVIDENCE/ai_request_transport_diff.txt"; then
  echo "ai_request_transport differential: PASS ($(wc -l < "$EVIDENCE/ai_request_transport_ocaml.txt") canonical lines, 0 diff)"
else
  echo "ai_request_transport differential: FAIL"
  cat "$EVIDENCE/ai_request_transport_diff.txt"
  exit 1
fi
