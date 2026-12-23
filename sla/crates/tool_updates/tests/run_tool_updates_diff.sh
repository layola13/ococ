#!/usr/bin/env bash
# Differential run: OCaml original (lib/tool_updates.ml over
# P2 face196 round2 volume convergence: internal
# fold/flatten chain &Vec/&ToolEntry/out in place
# (probe 206152 -> 184951, -10.3%), then
# ToolEntry/ToolDefinition.schema JsonG -> lossless
# packed text (external ai_loop/api_with pack/unpack
# sync; stale value-form tool_push_entry sites in
# ai_loop src+harness fixed to &Vec form);
# dump-sa 206152 -> 151289 lines (-26.6%),
# AGGCPY lines 24450 -> 16834, over5000 0 -> 0,
# peak tool_fold_kept_step 4216 -> tool_up_value
# 3638, no raise. Oracle 36 sha 4b577914 double-run
# identical; JS node --jitless 36/36 0 diff
# byte-identical to before; external ai_loop JS
# 136/136 and api_with JS 87/87 0 diff. Runner
# gained oracle double-run + RUN_JS JS leg +
# SKIP_NATIVE; native pending bear SA rerun
# (WIP, not PASS).
# P2 face61 volume convergence: Vec-by-value
# tool_json_push/tool_push_entry/def/str -> &Vec in
# place at 52 call sites + tool_one/two singleton
# helpers; dump-sa 248591 -> 217953 lines (8859778
# -> 7752689 B, -12.3%/-12.5%), fn-size over5000
# 0 -> 0 peak tool_fold_kept_step 4216. Oracle 36
# lines sha 4b577914 double-run identical
# (ORACLE_ONLY); JS node --jitless 36/36 0 diff
# byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
# lib/json.ml) vs SLA port. Exit 0 iff outputs are identical.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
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
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle1.txt"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle2.txt"
diff -q "$EVIDENCE/oracle1.txt" "$EVIDENCE/oracle2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
cp "$EVIDENCE/oracle1.txt" "$EVIDENCE/tool_updates_ocaml.txt"
echo "oracle lines: $(wc -l < "$EVIDENCE/tool_updates_ocaml.txt") (byte-identical x2)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/tool_updates/tests/tool_updates_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/tool_updates_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tool_updates_dump.err"; exit 1; }
echo "dump-sa lines: $(wc -l < "$WORK/unit.sa")"
if [ "${RUN_JS:-0}" = "1" ]; then
  (ulimit -s unlimited; timeout 600 "$SA" --fn-size-warn 1 \
     --fn-size-error "${FN_SIZE:-5000}" \
     build-js "$WORK/unit.sa" -o "$EVIDENCE/harness.mjs") \
    2> "$EVIDENCE/buildjs.err" \
    || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
  timeout 600 node --jitless --stack-size=8000 --max-old-space-size=2048 \
    "$EVIDENCE/harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err"
  js_rc=$?
  diff "$EVIDENCE/tool_updates_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt" || true
  diff_lines=$(grep -c "^[<>]" "$EVIDENCE/js_diff.txt" || true)
  echo "JS lines: $(wc -l < "$EVIDENCE/js.txt") (oracle $(wc -l < "$EVIDENCE/tool_updates_ocaml.txt"), diff lines $diff_lines, node rc $js_rc)"
  if [ "$js_rc" != "0" ] || [ "$diff_lines" != "0" ]; then
    echo "FAIL JS leg"; head -20 "$EVIDENCE/js_diff.txt"; exit 1
  fi
  echo "PASS JS leg: $(wc -l < "$EVIDENCE/js.txt")/$(wc -l < "$EVIDENCE/tool_updates_ocaml.txt") 0 diff"
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"; exit 0; fi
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
