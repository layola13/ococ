#!/usr/bin/env bash
# qr object-mode differential: OCaml oracle vs SLA port
# compiled natively (dump-sa -> bear build-asm --object +
# runtime -> ld -> run). Native leg pending xiaomao bear SA
# rerun (WIP, not PASS).
# Segments (P2 face 2): 1 internals, 2 small, 3
# renders+custom, 4/5 medium a/b, 6 tail head, 7-10 tail
# vmax ranges + rest. Oracle selects via QR_SEG env; the
# SLA harness has no env read (sa_env_get corrupts later JS
# output lines), so this runner generates per-segment
# harness copies with the QR_SEG_MARKER return replaced.
# Segments 1..10 concatenated equal the whole trace
# byte-for-byte (verified in the oracle leg, whole run x2).
# JS leg runs every segment to completion (node --jitless,
# JS_JOBS parallel, per-segment JS_SEG_TIMEOUT), diffs each
# segment and the concatenation: no unverified tail.
# Native leg runs whole by default; QR_NATIVE_SEGMENTS
# takes a segment list (e.g. "4 5 6 7 8 9 10" for
# medium+tail) and builds/runs/diffs each segment unit
# separately, then the concatenation of the listed
# segments against the matching oracle segments.
# ORACLE_ONLY=1 stops after oracle; SKIP_NATIVE=1 stops
# after oracle + dump-sa + JS. JS builds at
# --fn-size-error 5000 (no raise; peak qr_ecc_per_block/
# qr_blocks 2907 pre-existing, over-5000 count 0).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/qr"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/qr}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
JS_SEG_TIMEOUT="${JS_SEG_TIMEOUT:-900}"
JS_JOBS="${JS_JOBS:-2}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

# gen_seg_harness <seg> <out.sla>: harness copy pinned to seg
gen_seg_harness() {
  sed -e "s|@import \"../src/qr.sla\"|@import \"$CRATE/src/qr.sla\"|" \
      -e "s|return 0; // QR_SEG_MARKER|return $1; // QR_SEG_MARKER|" \
      "$CRATE/tests/qr_harness.sla" > "$2"
  grep -q "return $1; // QR_SEG_MARKER" "$2" || { echo "SEG HARNESS GEN FAILED seg$1"; exit 1; }
}

step "build oracle"
cp "$REPO_ROOT/lib/qr.ml" "$WORK/"
cp "$CRATE/tests/oracle_qr.ml" "$WORK/main.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" "$WORK/qr.ml" "$WORK/main.ml" > "$EVIDENCE/qr_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/qr_oracle_build.log"; exit 1; }
timeout 300 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/qr_ocaml.txt" 2> "$EVIDENCE/qr_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/qr_oracle_err.log"; exit 1; }
timeout 300 "$OCAMLRUN" "$WORK/oracle" > "$WORK/qr_ocaml2.txt" 2>> "$EVIDENCE/qr_oracle_err.log" \
  || { echo "ORACLE RUN2 FAILED"; exit 1; }
cmp -s "$EVIDENCE/qr_ocaml.txt" "$WORK/qr_ocaml2.txt" \
  || { echo "FAIL oracle x2 not byte-identical"; exit 1; }
: > "$WORK/qr_ocaml_segs.txt"
for seg in 1 2 3 4 5 6 7 8 9 10; do
  QR_SEG=$seg timeout 300 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/qr_ocaml_seg$seg.txt" 2>> "$EVIDENCE/qr_oracle_err.log" \
    || { echo "ORACLE SEG $seg FAILED"; exit 1; }
  cat "$EVIDENCE/qr_ocaml_seg$seg.txt" >> "$WORK/qr_ocaml_segs.txt"
  step "oracle seg$seg lines: $(wc -l < "$EVIDENCE/qr_ocaml_seg$seg.txt")"
done
cmp -s "$EVIDENCE/qr_ocaml.txt" "$WORK/qr_ocaml_segs.txt" \
  || { echo "FAIL oracle segments concat != whole"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/qr_ocaml.txt") (x2 byte-identical, segments concat = whole)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/qr_harness.sla" \
  > "$EVIDENCE/qr_unit.sa" 2> "$EVIDENCE/qr_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/qr_dump.err"; exit 1; }
cp "$EVIDENCE/qr_unit.sa" "$WORK/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/qr_unit.sa")"
step "JS leg segmented (per-seg harness -> dump-sa -> build-js -> node --jitless x10)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
export EVIDENCE JS_SEG_TIMEOUT WORK CRATE TEST_SLA SA
printf '%s\n' 1 2 3 4 5 6 7 8 9 10 | xargs -P "$JS_JOBS" -I{} sh -c '
  seg={}
  t0=$(date +%s)
  sed -e "s|@import \"../src/qr.sla\"|@import \"$CRATE/src/qr.sla\"|" \
      -e "s|return 0; // QR_SEG_MARKER|return $seg; // QR_SEG_MARKER|" \
      "$CRATE/tests/qr_harness.sla" > "$WORK/harness_seg$seg.sla"
  grep -q "return $seg; // QR_SEG_MARKER" "$WORK/harness_seg$seg.sla" || { echo "genfail 0" > "$EVIDENCE/qr_js_seg$seg.rc"; exit 0; }
  timeout 120 "$TEST_SLA" --dump-sa "$WORK/harness_seg$seg.sla" \
    > "$EVIDENCE/qr_unit_seg$seg.sa" 2> "$EVIDENCE/qr_dump_seg$seg.err" \
    || { echo "dumpfail $(( $(date +%s) - t0 ))" > "$EVIDENCE/qr_js_seg$seg.rc"; exit 0; }
  (ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 \
    build-js "$EVIDENCE/qr_unit_seg$seg.sa" \
    -o "$EVIDENCE/qr_harness_seg$seg.mjs") \
    2> "$EVIDENCE/qr_buildjs_seg$seg.err" \
    || { echo "buildfail $(( $(date +%s) - t0 ))" > "$EVIDENCE/qr_js_seg$seg.rc"; exit 0; }
  timeout "$JS_SEG_TIMEOUT" node --jitless --max-old-space-size=4096 \
    "$EVIDENCE/qr_harness_seg$seg.mjs" \
    > "$EVIDENCE/qr_js_seg$seg.txt" 2> "$EVIDENCE/qr_js_seg$seg.err"
  echo "$? $(( $(date +%s) - t0 ))" > "$EVIDENCE/qr_js_seg$seg.rc"
'
js_fail=0
: > "$EVIDENCE/qr_js.txt"
for seg in 1 2 3 4 5 6 7 8 9 10; do
  read -r rc secs < "$EVIDENCE/qr_js_seg$seg.rc"
  lines=$(wc -l < "$EVIDENCE/qr_js_seg$seg.txt")
  if [ "$rc" != "0" ]; then
    echo "FAIL JS seg$seg rc=$rc after ${secs}s"; tail -5 "$EVIDENCE/qr_js_seg$seg.err"; js_fail=1
  elif diff -u "$EVIDENCE/qr_ocaml_seg$seg.txt" "$EVIDENCE/qr_js_seg$seg.txt" > "$EVIDENCE/qr_js_seg$seg.diff"; then
    step "JS seg$seg: $lines lines, 0 diff (${secs}s)"
  else
    echo "FAIL JS seg$seg differential"; head -c 2000 "$EVIDENCE/qr_js_seg$seg.diff"; echo; js_fail=1
  fi
  cat "$EVIDENCE/qr_js_seg$seg.txt" >> "$EVIDENCE/qr_js.txt"
done
[ "$js_fail" = "0" ] || exit 1
if diff -u "$EVIDENCE/qr_ocaml.txt" "$EVIDENCE/qr_js.txt" > "$EVIDENCE/qr_js_diff.txt"; then
  step "JS differential segmented: $(wc -l < "$EVIDENCE/qr_js.txt") lines, 0 diff (whole)"
else
  echo "FAIL qr JS differential (concat)"; head -c 2000 "$EVIDENCE/qr_js_diff.txt"; echo; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS segmented verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
out = ["// generated: runtime externs + main real signature (73097)",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
if [ -n "${QR_NATIVE_SEGMENTS:-}" ]; then
  : > "$EVIDENCE/qr_sla.txt"
  : > "$WORK/qr_ocaml_native_segs.txt"
  for seg in $QR_NATIVE_SEGMENTS; do
    step "native seg$seg build"
    gen_seg_harness "$seg" "$WORK/harness_seg$seg.sla"
    timeout 120 "$TEST_SLA" --dump-sa "$WORK/harness_seg$seg.sla" \
      > "$EVIDENCE/qr_unit_seg$seg.sa" 2> "$EVIDENCE/qr_dump_seg$seg.err" \
      || { echo "DUMP SEG $seg FAILED"; tail -5 "$EVIDENCE/qr_dump_seg$seg.err"; exit 1; }
    SA_NO_INLINE=1 timeout 3600 "$SA" build-asm "$EVIDENCE/qr_unit_seg$seg.sa" --object -o "$WORK/unit_seg$seg.s" 2> "$EVIDENCE/qr_build_seg$seg.err" \
      || { echo "BUILD SEG $seg FAILED"; tail -8 "$EVIDENCE/qr_build_seg$seg.err"; exit 1; }
    as -o "$WORK/unit_seg$seg.o" "$WORK/unit_seg$seg.s" \
      && ld -o "$WORK/unit_seg$seg.bin" "$WORK/unit_seg$seg.o" "$EVIDENCE/runtime_${rkey}.o" \
      || { echo "LINK SEG $seg FAILED"; exit 1; }
    step "native seg$seg run"
    (ulimit -s unlimited; timeout 600 "$WORK/unit_seg$seg.bin" > "$EVIDENCE/qr_sla_seg$seg.txt" 2> "$EVIDENCE/qr_run_seg$seg.err") \
      || { echo "RUN SEG $seg FAILED"; tail -5 "$EVIDENCE/qr_run_seg$seg.err"; exit 1; }
    diff -u "$EVIDENCE/qr_ocaml_seg$seg.txt" "$EVIDENCE/qr_sla_seg$seg.txt" > "$EVIDENCE/qr_diff_seg$seg.txt" \
      || { echo "FAIL native seg$seg"; head -c 2000 "$EVIDENCE/qr_diff_seg$seg.txt"; echo; exit 1; }
    step "native seg$seg: $(wc -l < "$EVIDENCE/qr_sla_seg$seg.txt") lines, 0 diff"
    cat "$EVIDENCE/qr_sla_seg$seg.txt" >> "$EVIDENCE/qr_sla.txt"
    cat "$EVIDENCE/qr_ocaml_seg$seg.txt" >> "$WORK/qr_ocaml_native_segs.txt"
  done
  if diff -u "$WORK/qr_ocaml_native_segs.txt" "$EVIDENCE/qr_sla.txt" > "$EVIDENCE/qr_diff.txt"; then
    echo "PASS qr native segmented differential ($QR_NATIVE_SEGMENTS): $(wc -l < "$EVIDENCE/qr_sla.txt") lines, 0 diff" | tee "$EVIDENCE/qr_verdict.txt"
  else
    echo "FAIL qr native segmented differential (concat)" | tee "$EVIDENCE/qr_verdict.txt"
    head -c 2000 "$EVIDENCE/qr_diff.txt"; echo; exit 1
  fi
  step "done"
  exit 0
fi
step "build-asm --object"
SA_NO_INLINE=1 timeout 3600 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/qr_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/qr_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 600 "$WORK/unit.bin" > "$EVIDENCE/qr_sla.txt" 2> "$EVIDENCE/qr_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/qr_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/qr_sla.txt")"

if diff -u "$EVIDENCE/qr_ocaml.txt" "$EVIDENCE/qr_sla.txt" > "$EVIDENCE/qr_diff.txt"; then
  echo "PASS qr object-mode differential: $(wc -l < "$EVIDENCE/qr_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/qr_verdict.txt"
else
  echo "FAIL qr object-mode differential" | tee "$EVIDENCE/qr_verdict.txt"
  head -c 2000 "$EVIDENCE/qr_diff.txt"; echo
  exit 1
fi
step "done"
