#!/usr/bin/env bash
# which_util differential (native only, xiaomao 85891): OCaml oracle vs SLA port
# compiled natively (dump-sa -> bear build-asm --object + runtime
# -> ld -> run). Seconds-level route; every step capped at 120s.
# Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/which_util"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/which_util_vol}"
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
cp "$REPO_ROOT/lib/which_util.ml" "$CRATE/tests/which_util_oracle.ml" "$WORK/"
(cd "$WORK" && timeout 120 "$OCAMLC" -I "$WORK" -o oracle unix.cma which_util.ml which_util_oracle.ml) \
  > "$EVIDENCE/which_util_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/which_util_oracle_build.log"; exit 1; }

mkdir -p "$WORK/fix/binA/dircmd" "$WORK/fix/binB"
touch "$WORK/fix/binA/mycmd" "$WORK/fix/binA/plain" "$WORK/fix/binB/mycmd" "$WORK/fix/binB/onlyb"
chmod 755 "$WORK/fix/binA/mycmd" "$WORK/fix/binB/mycmd" "$WORK/fix/binB/onlyb"
chmod 644 "$WORK/fix/binA/plain"
ln -s mycmd "$WORK/fix/binA/linkcmd"
FIXDIR="$WORK/fix" PATH="$WORK/fix/binB" /usr/bin/timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/which_util_ocaml.txt" 2> "$EVIDENCE/which_util_ocaml_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/which_util_ocaml_stderr.txt"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/which_util_ocaml.txt")"

step "dump-sa harness"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/which_util_harness.sla" > "$WORK/wu.sa" 2> "$EVIDENCE/which_util_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/which_util_dump.err"; exit 1; }
python3 - "$WORK/wu.sa" "$WORK/wu_runtime.sa" <<'PY'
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
PY
rkey=$(sha256sum "$WORK/wu_runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/wu_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/wu.sa" --object -o "$WORK/wu.s" 2> "$EVIDENCE/which_util_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/which_util_build.err"; exit 1; }
as -o "$WORK/wu.o" "$WORK/wu.s" && ld -o "$WORK/wu.bin" "$WORK/wu.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
FIXDIR="$WORK/fix" PATH="$WORK/fix/binB" /usr/bin/timeout 120 "$WORK/wu.bin" > "$EVIDENCE/which_util_sla_raw.txt" 2> "$EVIDENCE/which_util_run.err" \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/which_util_run.err"; exit 1; }
cp "$EVIDENCE/which_util_sla_raw.txt" "$EVIDENCE/which_util_sla.txt"
step "sla lines: $(wc -l < "$EVIDENCE/which_util_sla.txt")"

if diff -u "$EVIDENCE/which_util_ocaml.txt" "$EVIDENCE/which_util_sla.txt" > "$EVIDENCE/which_util_diff.txt"; then
  echo "PASS which_util object-mode differential: $(wc -l < "$EVIDENCE/which_util_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/which_util_verdict.txt"
else
  echo "FAIL which_util object-mode differential" | tee "$EVIDENCE/which_util_verdict.txt"
  head -40 "$EVIDENCE/which_util_diff.txt"
  exit 1
fi
step "done"
