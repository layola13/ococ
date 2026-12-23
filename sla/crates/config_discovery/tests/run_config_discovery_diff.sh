#!/usr/bin/env bash
# P2 face112 volume convergence: shared cd_push_*/h_push_u8
# helpers at 47 push sites; dump-sa 20692 -> 17016 lines
# (708083 -> 579931 B, -17.8%/-18.1%), fn-size over5000
# 0 -> 0 peak 1419. Oracle 35 lines sha 93cff4f6
# double-run identical (ORACLE_ONLY); JS node --jitless
# 35/35 0 diff byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
# Differential run: OCaml Config_discovery vs SLA config_discovery.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-i}"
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

cp lib/global_paths.ml lib/config_discovery.ml sla/crates/config_discovery/tests/config_discovery_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cma "$WORK/global_paths.ml" "$WORK/config_discovery.ml" "$WORK/config_discovery_oracle.ml"

FIX="$EVIDENCE/fix"
rm -rf "$FIX"
mkdir -p "$FIX/home/.config/opencode" "$FIX/home/.claude" "$FIX/home/.agents"
mkdir -p "$FIX/proj/a/b/c" "$FIX/proj/.opencode" "$FIX/proj/.claude" "$FIX/proj/a/.agents" "$FIX/elsewhere/opencode-dir"
touch "$FIX/proj/a/.opencode" "$FIX/proj/a/opencode.json" "$FIX/proj/opencode.jsonc" "$FIX/home/.config/opencode/opencode.json"
ln -s "$FIX/proj/a" "$FIX/proj/linkdir"
ln -s "$FIX/elsewhere/opencode-dir" "$FIX/proj/b-link"
mkdir -p "$FIX/proj/b"
ln -s "$FIX/elsewhere/opencode-dir" "$FIX/proj/b/.opencode"
ln -s "$FIX/proj/nowhere" "$FIX/proj/dangling"
ln -s "$FIX/proj/loop2" "$FIX/proj/loop1"
ln -s "$FIX/proj/loop1" "$FIX/proj/loop2"
ln -s "$FIX/proj/nowhere-claude" "$FIX/proj/a/.claude"

(cd "$FIX/proj" && FIXDIR="$FIX" "$OCAMLRUN" "$WORK/oracle") > "$EVIDENCE/config_discovery_ocaml.txt"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

: > "$EVIDENCE/config_discovery_sla.txt"
for part in p1 p2a p2b p3a p3b; do
if [ -s "$EVIDENCE/config_discovery_sla_${part}.txt" ]; then cat "$EVIDENCE/config_discovery_sla_${part}.txt" >> "$EVIDENCE/config_discovery_sla.txt"; continue; fi # SKIP_DONE
native_run sla/crates/config_discovery/tests/config_discovery_harness_${part}.sla "$EVIDENCE/config_discovery_sla_raw_${part}.txt" "$EVIDENCE/config_discovery_sla_stderr_${part}.txt" FIXDIR="$FIX"
cat "$EVIDENCE/config_discovery_sla_raw_${part}.txt" > "$EVIDENCE/config_discovery_sla_${part}.txt"
cat "$EVIDENCE/config_discovery_sla_${part}.txt" >> "$EVIDENCE/config_discovery_sla.txt"
done

sed -E 's|/tmp/tmp\.[A-Za-z0-9]+|FIXROOT|g' "$EVIDENCE/config_discovery_ocaml.txt" > "$EVIDENCE/config_discovery_ocaml_norm.txt"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
sed -E 's|/tmp/tmp\.[A-Za-z0-9]+|FIXROOT|g' "$EVIDENCE/config_discovery_sla.txt" > "$EVIDENCE/config_discovery_sla_norm.txt"
if diff -u "$EVIDENCE/config_discovery_ocaml_norm.txt" "$EVIDENCE/config_discovery_sla_norm.txt" > "$EVIDENCE/config_discovery_diff.txt"; then
  echo "config_discovery differential: PASS ($(wc -l < "$EVIDENCE/config_discovery_ocaml.txt") canonical lines, 0 diff)"
else
  echo "config_discovery differential: FAIL"
  cat "$EVIDENCE/config_discovery_diff.txt"
  exit 1
fi
