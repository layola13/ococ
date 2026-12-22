#!/usr/bin/env bash
# tui_themes whole-route native differential (DRAFT prepared 2026-12-22 22:19 CST, not yet run):
# OCaml oracle (oracle_src copies) vs SLA harness compiled whole through
# dump-sa -> bear build-asm (no --object) -> as/ld -> run.
# Install as sla/crates/tui_themes/tests/run_tui_themes_diff.sh when baseline runs.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tui_themes"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/tui_themes_vol}"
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

step "build oracle"
cp "$CRATE/tests/oracle_src/"*.ml "$WORK/"
cp "$CRATE/tests/oracle_tui_themes.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/fuzzy_accents.ml" "$WORK/tui_util.ml" \
  "$WORK/fuzzy.ml" "$WORK/tui_theme.ml" "$WORK/tui_themes.ml" \
  "$WORK/oracle_tui_themes.ml" > "$EVIDENCE/tui_themes_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tui_themes_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tui_themes_ocaml.txt" 2> "$EVIDENCE/tui_themes_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/tui_themes_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/tui_themes_ocaml.txt")"

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tui_themes_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/tui_themes_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tui_themes_dump.err"; exit 1; }
cp "$WORK/unit.sa" "$EVIDENCE/dump_before.sa"
step "build-asm whole"
timeout 300 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit.s" 2> "$EVIDENCE/tui_themes_whole_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tui_themes_whole_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/tui_themes_sla_whole.txt" 2> "$EVIDENCE/tui_themes_whole_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tui_themes_whole_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tui_themes_sla_whole.txt")"

if diff -u "$EVIDENCE/tui_themes_ocaml.txt" "$EVIDENCE/tui_themes_sla_whole.txt" > "$EVIDENCE/tui_themes_whole_diff.txt"; then
  echo "PASS tui_themes whole-route differential: $(wc -l < "$EVIDENCE/tui_themes_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/tui_themes_whole_verdict.txt"
else
  echo "FAIL tui_themes whole-route differential" | tee "$EVIDENCE/tui_themes_whole_verdict.txt"
  head -40 "$EVIDENCE/tui_themes_whole_diff.txt"
  exit 1
fi
step "done"
