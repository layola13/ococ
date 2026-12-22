#!/usr/bin/env bash
# image_resize object-mode differential. The oracle compiles the
# real lib/image_resize.ml (stubbed Which_util/Global_paths, fake
# ffmpeg implementing the shared candidate rules, so run_ffmpeg's
# pipe/select path runs for real); the SLA port is compiled
# natively (dump-sa -> bear build-asm --object + runtime -> ld).
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/image_resize"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/image_resize_vol}"
pick() {
  if [ -n "$1" ]; then echo "$1"; return; fi
  shift
  for c in "$@"; do if [ -e "$c" ]; then echo "$c"; return; fi; done
}
TEST_SLA="$(pick "${TEST_SLA:-}" "$SIBLING/sla-frontend/_build/default/test/test_sla.exe" "test_sla")"
SA="$(pick "${SA:-}" "$SIBLING/bear-sa/_build/default/bin/main.exe" "sa")"
OCAMLC="$(pick "${OCAMLC:-}" "$HOME/.opam/5.3.0/bin/ocamlc" "ocamlc")"
OCAMLRUN="$(pick "${OCAMLRUN:-}" "$HOME/.opam/5.3.0/bin/ocamlrun" "ocamlrun")"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then SA_STD_PATH="$SIBLING/sci-std"; fi
export SA_STD_PATH="${SA_STD_PATH:-}"
export SA_MAX_SOURCE_BYTES=400000000
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "fake ffmpeg"
cp "$CRATE/tests/fake_ffmpeg.py" "$EVIDENCE/fake-ffmpeg"
chmod +x "$EVIDENCE/fake-ffmpeg"

step "build oracle"
cp "$REPO_ROOT/lib/message.ml" "$REPO_ROOT/lib/image_resize.ml" "$WORK/"
cp "$CRATE/tests/stubs/which_util.ml" "$CRATE/tests/stubs/global_paths.ml" "$WORK/"
sed "s|^let ev = .*|let ev = \"$EVIDENCE\"|" "$CRATE/tests/image_resize_oracle.ml" > "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/message.ml" "$WORK/which_util.ml" "$WORK/global_paths.ml" \
  "$WORK/image_resize.ml" "$WORK/oracle.ml" > "$EVIDENCE/image_resize_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/image_resize_oracle_build.log"; exit 1; }
timeout 300 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/image_resize_ocaml.txt" 2> "$EVIDENCE/image_resize_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/image_resize_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/image_resize_ocaml.txt")"

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/image_resize_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/image_resize_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/image_resize_dump.err"; exit 1; }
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
out = ["// generated: runtime externs + main real signature",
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
step "build-asm --object"
timeout 300 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/image_resize_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/image_resize_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 300 "$WORK/unit.bin" > "$EVIDENCE/image_resize_sla.txt" 2> "$EVIDENCE/image_resize_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/image_resize_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/image_resize_sla.txt")"

if diff -u "$EVIDENCE/image_resize_ocaml.txt" "$EVIDENCE/image_resize_sla.txt" > "$EVIDENCE/image_resize_diff.txt"; then
  echo "PASS image_resize object-mode differential: $(wc -l < "$EVIDENCE/image_resize_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/image_resize_verdict.txt"
else
  echo "FAIL image_resize object-mode differential" | tee "$EVIDENCE/image_resize_verdict.txt"
  head -60 "$EVIDENCE/image_resize_diff.txt"
  exit 1
fi
step "done"
