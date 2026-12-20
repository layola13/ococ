#!/usr/bin/env bash
# mini object-mode differential. The oracle compiles the real
# lib/mini.ml (oracle_src/ verbatim copies of mini/message/
# session/json/model_ref/tui_theme plus narrow faces for
# tui_util/tui/tui_input/prompt_attach) and dumps canonical
# lines for config parsing, entries/replay/history, rendering,
# width/graphemes, the step state machine, paste attachment
# shaping, and the key decoder. The oracle runs in a fixture
# directory (argv 1) with NO_COLOR unset for the color-on
# group; the driver sets it mid-run for the color-off group.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/mini"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/mini}"
# Toolchain resolution: explicit env wins (TEST_SLA/SA/OCAMLC/
# OCAMLRUN/SA_STD_PATH), then sibling toolchain trees next to
# this repo, then PATH. No machine-specific absolute defaults.
pick() { # pick ENVVAL CANDIDATE... FALLBACK
  if [ -n "$1" ]; then echo "$1"; return; fi
  shift
  for c in "$@"; do if [ -e "$c" ]; then echo "$c"; return; fi; done
}
TEST_SLA="$(pick "${TEST_SLA:-}" "$SIBLING/sla-frontend/_build/default/test/test_sla.exe" "test_sla")"
SA="$(pick "${SA:-}" "$SIBLING/bear-sa/_build/default/bin/main.exe" "sa")"
OCAMLC="${OCAMLC:-ocamlc}"
OCAMLRUN="${OCAMLRUN:-ocamlrun}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then SA_STD_PATH="$SIBLING/sci-std"; fi
export SA_STD_PATH="${SA_STD_PATH:-}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d "$EVIDENCE/work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
for f in json message session model_ref tui_theme tui_util tui tui_input prompt_attach mini; do
  cp "$CRATE/tests/oracle_src/$f.ml" "$WORK/"
done
cp "$CRATE/tests/oracle_mini.ml" "$WORK/"
timeout 180 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/session.ml" \
  "$WORK/model_ref.ml" "$WORK/tui_theme.ml" "$WORK/tui_util.ml" \
  "$WORK/tui.ml" "$WORK/tui_input.ml" "$WORK/prompt_attach.ml" \
  "$WORK/mini.ml" "$WORK/oracle_mini.ml" > "$EVIDENCE/mini_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/mini_oracle_build.log"; exit 1; }
mkdir -p "$WORK/fixture"
timeout 180 env -u NO_COLOR "$OCAMLRUN" "$WORK/oracle" "$WORK/fixture" > "$EVIDENCE/mini_ocaml.txt" 2> "$EVIDENCE/mini_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/mini_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/mini_ocaml.txt")"

step "dump-sa"
timeout 180 "$TEST_SLA" --dump-sa "$CRATE/tests/mini_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/mini_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/mini_dump.err"; exit 1; }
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
  timeout 180 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 180 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/mini_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/mini_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 180 "$WORK/unit.bin" > "$EVIDENCE/mini_sla.txt" 2> "$EVIDENCE/mini_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/mini_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/mini_sla.txt")"

if diff -u "$EVIDENCE/mini_ocaml.txt" "$EVIDENCE/mini_sla.txt" > "$EVIDENCE/mini_diff.txt"; then
  echo "PASS mini object-mode differential: $(wc -l < "$EVIDENCE/mini_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/mini_verdict.txt"
else
  echo "FAIL mini object-mode differential" | tee "$EVIDENCE/mini_verdict.txt"
  head -60 "$EVIDENCE/mini_diff.txt"
  exit 1
fi
step "done"
