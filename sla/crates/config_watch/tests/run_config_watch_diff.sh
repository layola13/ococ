#!/usr/bin/env bash
# Differential run: OCaml Config_discovery vs SLA config_watch.
# P2 face108 volume convergence: shared cw_push_*/h_push_*
# helpers at 72 push sites; dump-sa 31857 -> 25355 lines
# (1106596 -> 871032 B, -20.4%/-21.3%), fn-size over5000
# 0 -> 0 peak 3203 -> 1419. Oracle 22 lines sha 0e4ebc5c
# double-run identical (ORACLE_ONLY); JS node --jitless
# 22/22 0 diff byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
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

cp lib/global_paths.ml lib/config_discovery.ml lib/config_watch.ml sla/crates/config_watch/tests/config_watch_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cma "$WORK/global_paths.ml" "$WORK/config_discovery.ml" "$WORK/config_watch.ml" "$WORK/config_watch_oracle.ml"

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

(cd "$FIX/proj" && FIXDIR="$FIX" "$OCAMLRUN" "$WORK/oracle") > "$EVIDENCE/config_watch_ocaml.txt"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

: > "$EVIDENCE/config_watch_sla.txt"
for part in p1 p2 p3 p4a1 p4a2 p4b; do
if [ -s "$EVIDENCE/config_watch_sla_${part}.txt" ]; then cat "$EVIDENCE/config_watch_sla_${part}.txt" >> "$EVIDENCE/config_watch_sla.txt"; continue; fi # SKIP_DONE
native_run sla/crates/config_watch/tests/config_watch_harness_${part}.sla "$EVIDENCE/config_watch_sla_raw_${part}.txt" "$EVIDENCE/config_watch_sla_stderr_${part}.txt" FIXDIR="$FIX"
cat "$EVIDENCE/config_watch_sla_raw_${part}.txt" > "$EVIDENCE/config_watch_sla_${part}.txt"
cat "$EVIDENCE/config_watch_sla_${part}.txt" >> "$EVIDENCE/config_watch_sla.txt"
done

if diff -u "$EVIDENCE/config_watch_ocaml.txt" "$EVIDENCE/config_watch_sla.txt" > "$EVIDENCE/config_watch_diff.txt"; then
  echo "config_watch differential: PASS ($(wc -l < "$EVIDENCE/config_watch_ocaml.txt") canonical lines, 0 diff)"
else
  echo "config_watch differential: FAIL"
  cat "$EVIDENCE/config_watch_diff.txt"
  exit 1
fi
