#!/usr/bin/env bash
# tui_sidebar object-mode differential. The oracle compiles the
# real lib/tui_sidebar.ml (oracle_src copies of lib/json.ml,
# lib/tui_theme.ml, lib/global_paths.ml and narrow faces of
# lib/tui_util.ml and lib/tui.ml) and dumps canonical lines; the
# SLA harness mirrors them.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tui_sidebar"
EVIDENCE="${EVIDENCE:-$CRATE/tests/evidence}"
# Toolchain resolution: explicit env wins (TEST_SLA/SA/OCAMLC/
# OCAMLRUN/SA_STD_PATH), then sibling toolchain trees next to
# this repo, then PATH. No machine-specific absolute defaults.
SIBLING="$(dirname "$REPO_ROOT")"
pick() { # pick ENVVAL CANDIDATE... FALLBACK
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
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d "$EVIDENCE/work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$CRATE/tests/oracle_src/json.ml" "$WORK/"
cp "$CRATE/tests/oracle_src/tui_util.ml" "$WORK/"
cp "$CRATE/tests/oracle_src/tui_theme.ml" "$WORK/"
cp "$CRATE/tests/oracle_src/tui.ml" "$WORK/"
cp "$CRATE/tests/oracle_src/global_paths.ml" "$WORK/"
cp "$CRATE/tests/oracle_src/tui_sidebar.ml" "$WORK/"
cp "$CRATE/tests/oracle_tui_sidebar.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/tui_util.ml" "$WORK/tui_theme.ml" \
  "$WORK/tui.ml" "$WORK/global_paths.ml" \
  "$WORK/tui_sidebar.ml" "$WORK/oracle_tui_sidebar.ml" > "$EVIDENCE/tui_sidebar_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tui_sidebar_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tui_sidebar_ocaml.txt" 2> "$EVIDENCE/tui_sidebar_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/tui_sidebar_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/tui_sidebar_ocaml.txt")"

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tui_sidebar_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/tui_sidebar_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tui_sidebar_dump.err"; exit 1; }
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
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/tui_sidebar_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tui_sidebar_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/tui_sidebar_sla.txt" 2> "$EVIDENCE/tui_sidebar_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tui_sidebar_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tui_sidebar_sla.txt")"

if diff -u "$EVIDENCE/tui_sidebar_ocaml.txt" "$EVIDENCE/tui_sidebar_sla.txt" > "$EVIDENCE/tui_sidebar_diff.txt"; then
  echo "PASS tui_sidebar object-mode differential: $(wc -l < "$EVIDENCE/tui_sidebar_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/tui_sidebar_verdict.txt"
else
  echo "FAIL tui_sidebar object-mode differential" | tee "$EVIDENCE/tui_sidebar_verdict.txt"
  head -60 "$EVIDENCE/tui_sidebar_diff.txt"
  exit 1
fi
step "done"
