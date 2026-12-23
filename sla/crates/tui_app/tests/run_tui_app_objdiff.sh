#!/usr/bin/env bash
# AJ2 tui_app differential: real lib oracle (ocamlc file chain) vs
# SLA whole-native. WORK lives in the evidence dir (never /tmp).
set -u
REPO="${REPO:-$HOME/workspace/goals/goal/hidden_files/ococ-port-f}"
CRATE="$REPO/sla/crates/tui_app"
EV="${EV:-$HOME/workspace/goals/goal/hidden_files/ococ-port-aj2-evidence}"
WORK="$EV/work"
HOME_TC="$HOME/workspace/toolchain-ocaml-4.14.1/root/usr"
OCAMLC="$HOME_TC/bin/ocamlc.opt"; OCAMLRUN="$HOME_TC/bin/ocamlrun"
TEST_SLA="${TEST_SLA:-$HOME/workspace/goals/goal/hidden_files/sla-frontend-03c8688/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/goals/goal/hidden_files/bear-bin-bce7ff5/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
export SA_MAX_SOURCE_BYTES=400000000
export TMPDIR="$EV"
mkdir -p "$EV" "$WORK"
t0=$(date +%s); step() { echo "[$(date +%T)] tui_app $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
cd "$REPO"
source "$HOME/workspace/toolchain-ocaml-4.14.1/env.sh"

# ---- oracle build (prebuilt closure in oracle-build/work) ----
step "oracle build"
OWORK="$EV/oracle-build/work"
cp "$CRATE/tests/oracle_tui_app.ml" "$OWORK/oracle_tui_app.ml"
( cd "$OWORK" && timeout 120 "$OCAMLC" -thread -I . -c oracle_tui_app.ml ) > "$EV/oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -12 "$EV/oracle_build.log"; exit 1; }
CMOS=""
for f in $(cat "$OWORK/order.txt"); do
  case "$f" in *.ml) CMOS="$CMOS $OWORK/${f%.ml}.cmo";; esac
done
timeout 120 "$OCAMLC" -custom -thread -I "$OWORK" -o "$WORK/oracle" \
  unix.cma threads.cma $CMOS "$OWORK/oracle_tui_app.cmo" \
  "$OWORK/pty_stubs.o" "$OWORK/term_stubs.o" >> "$EV/oracle_build.log" 2>&1 \
  || { echo "ORACLE LINK FAILED"; tail -12 "$EV/oracle_build.log"; exit 1; }
step "oracle run"
TZ=UTC0 timeout 120 "$WORK/oracle" > "$EV/oracle.txt" 2> "$EV/oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -8 "$EV/oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EV/oracle.txt")"

# ---- sla native (whole, two segments: SA arena is cumulative, so
# S1-S6 and S7 run as separate binaries and outputs concatenate) ----
build_segment() {
  seg="$1"; harness="$2"; out="$3"
  step "dump-sa $seg"
  timeout 120 "$TEST_SLA" --dump-sa "$harness" > "$WORK/unit_$seg.sa" 2> "$EV/dump_$seg.err" \
    || { echo "DUMP FAILED $seg"; tail -8 "$EV/dump_$seg.err"; exit 1; }
  step "build-asm $seg"
  timeout 120 "$SA" build-asm "$WORK/unit_$seg.sa" -o "$WORK/unit_$seg.s" 2> "$EV/build_$seg.err" \
    || { echo "BUILD FAILED $seg"; tail -8 "$EV/build_$seg.err"; exit 1; }
  sed -i 's/\.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 1610612736/' "$WORK/unit_$seg.s"
  sed -i 's/cmp rdx, 268435456/cmp rdx, 1610612736/g' "$WORK/unit_$seg.s"
  step "split asm $seg"
  rm -rf "$WORK/chunks_$seg"; mkdir -p "$WORK/chunks_$seg"
  python3 "$CRATE/tests/split_asm.py" "$WORK/unit_$seg.s" "$WORK/chunks_$seg" 16 > "$EV/split_$seg.log" 2>&1 \
    || { echo "SPLIT FAILED $seg"; tail -8 "$EV/split_$seg.log"; exit 1; }
  OBJS=""
  for cs in "$WORK"/chunks_$seg/chunk*.s; do
    co="${cs%.s}.o"
    timeout 120 as --reduce-memory-overheads -o "$co" "$cs" 2> "$EV/as_$seg.err" \
      || { echo "AS FAILED $cs"; tail -8 "$EV/as_$seg.err"; exit 1; }
    OBJS="$OBJS $co"
  done
  ld -o "$WORK/unit_$seg.bin" $OBJS || { echo "LINK FAILED $seg"; exit 1; }
  step "native run $seg"
  (ulimit -s unlimited; timeout 120 "$WORK/unit_$seg.bin" > "$out" 2> "$EV/run_$seg.err") \
    || { echo "RUN FAILED $seg"; tail -8 "$EV/run_$seg.err"; exit 1; }
}
python3 "$CRATE/tests/segment_harness.py" "$CRATE/tests/tui_app_harness.sla" "$CRATE/tests" \
  || { echo "SEGMENT GEN FAILED"; exit 1; }
build_segment a "$CRATE/tests/harness_a.sla" "$EV/sla_a.txt"
build_segment b1 "$CRATE/tests/harness_b1.sla" "$EV/sla_b1.txt"
build_segment b2 "$CRATE/tests/harness_b2.sla" "$EV/sla_b2.txt"
build_segment b3 "$CRATE/tests/harness_b3.sla" "$EV/sla_b3.txt"
build_segment b4 "$CRATE/tests/harness_b4.sla" "$EV/sla_b4.txt"
build_segment b5 "$CRATE/tests/harness_b5.sla" "$EV/sla_b5.txt"
build_segment b6 "$CRATE/tests/harness_b6.sla" "$EV/sla_b6.txt"
build_segment b7 "$CRATE/tests/harness_b7.sla" "$EV/sla_b7.txt"
build_segment b8 "$CRATE/tests/harness_b8.sla" "$EV/sla_b8.txt"
build_segment b9 "$CRATE/tests/harness_b9.sla" "$EV/sla_b9.txt"
build_segment b10 "$CRATE/tests/harness_b10.sla" "$EV/sla_b10.txt"
build_segment b11 "$CRATE/tests/harness_b11.sla" "$EV/sla_b11.txt"
build_segment b12 "$CRATE/tests/harness_b12.sla" "$CRATE/tests/harness_b13.sla" "$CRATE/tests/harness_b14.sla" "$EV/sla_b12.txt"
build_segment b13 "$CRATE/tests/harness_b13.sla" "$EV/sla_b13.txt"
build_segment b14 "$CRATE/tests/harness_b14.sla" "$EV/sla_b14.txt"
cat "$EV/sla_a.txt" "$EV/sla_b1.txt" "$EV/sla_b2.txt" "$EV/sla_b3.txt" "$EV/sla_b4.txt" "$EV/sla_b5.txt" "$EV/sla_b6.txt" "$EV/sla_b7.txt" "$EV/sla_b8.txt" "$EV/sla_b9.txt" "$EV/sla_b10.txt" "$EV/sla_b11.txt" "$EV/sla_b12.txt" "$EV/sla_b13.txt" "$EV/sla_b14.txt" > "$EV/sla.txt"
rm -f "$CRATE/tests/harness_a.sla" "$CRATE/tests/harness_b1.sla" "$CRATE/tests/harness_b2.sla" "$CRATE/tests/harness_b3.sla" "$CRATE/tests/harness_b4.sla" "$CRATE/tests/harness_b5.sla" "$CRATE/tests/harness_b6.sla" "$CRATE/tests/harness_b7.sla" "$CRATE/tests/harness_b8.sla" "$CRATE/tests/harness_b9.sla" "$CRATE/tests/harness_b10.sla" "$CRATE/tests/harness_b11.sla" "$CRATE/tests/harness_b12.sla" "$CRATE/tests/harness_b13.sla" "$CRATE/tests/harness_b14.sla"
step "sla lines: $(wc -l < "$EV/sla.txt")"
if diff -u "$EV/oracle.txt" "$EV/sla.txt" > "$EV/diff.txt"; then
  echo "PASS tui_app whole-mode differential: $(wc -l < "$EV/oracle.txt") lines, 0 diff" | tee "$EV/verdict.txt"
else
  echo "FAIL tui_app whole-mode differential" | tee "$EV/verdict.txt"; head -60 "$EV/diff.txt"; exit 1
fi
step "done"
