#!/usr/bin/env bash
# Differential run: OCaml original (lib/shared_cache.ml) vs SLA
# P2 face107 volume convergence: shared scc_push_*/
# h_push_* helpers at 22 push sites; dump-sa 35080
# -> 33455 lines (1230130 -> 1170914 B,
# -4.6%/-4.8%), fn-size over5000 0 -> 0 peak part_e
# 3573. Oracle 36 lines sha e610388f double-run
# identical (ORACLE_ONLY); JS node --jitless 36/36
# 0 diff byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
# port. The oracle build extracts the SHA-256 section of
# lib/provider_bedrock.ml mechanically into a Provider_bedrock
# stub (shared_cache.fingerprint's only dependency there).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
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

python3 - lib/provider_bedrock.ml "$WORK/provider_bedrock.ml" <<'PY'
import sys
src = open(sys.argv[1]).read()
start = src.index("let sha256_raw")
end = src.index("let sha256_hex")
end = src.index("\n", end) + 1
open(sys.argv[2], "w").write(src[start:end])
PY
cp lib/shared_cache.ml sla/crates/shared_cache/tests/shared_cache_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/provider_bedrock.ml" "$WORK/shared_cache.ml" "$WORK/shared_cache_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/shared_cache_ocaml.txt" 2> "$EVIDENCE/shared_cache_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/shared_cache/tests/shared_cache_harness.sla "$EVIDENCE/shared_cache_sla_raw.txt" "$EVIDENCE/shared_cache_sla_stderr.txt"
cat "$EVIDENCE/shared_cache_sla_raw.txt" > "$EVIDENCE/shared_cache_sla.txt"

if diff -u "$EVIDENCE/shared_cache_ocaml.txt" "$EVIDENCE/shared_cache_sla.txt" > "$EVIDENCE/shared_cache_diff.txt"; then
  echo "shared_cache differential: PASS ($(wc -l < "$EVIDENCE/shared_cache_ocaml.txt") canonical lines, 0 diff)"
else
  echo "shared_cache differential: FAIL"
  cat "$EVIDENCE/shared_cache_diff.txt"
  exit 1
fi
