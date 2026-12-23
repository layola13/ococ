#!/usr/bin/env bash
# app differential (native only, xiaomao 85891): OCaml oracle vs SLA port
# compiled natively (dump-sa -> bear build-asm --object + runtime
# -> ld -> run). No filesystem fixtures.
# Seconds-level route; every step capped at 120s.
# Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/app"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/app_vol}"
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
cp "$REPO_ROOT/lib/app.ml" "$CRATE/tests/app_oracle.ml" "$WORK/"
(cd "$WORK" && timeout 120 "$OCAMLC" -I "$WORK" -o oracle app.ml app_oracle.ml) \
  > "$EVIDENCE/app_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/app_oracle_build.log"; exit 1; }

/usr/bin/timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/app_ocaml_raw.txt" 2> "$EVIDENCE/app_ocaml_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/app_ocaml_stderr.txt"; exit 1; }
cp "$EVIDENCE/app_ocaml_raw.txt" "$EVIDENCE/app_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/app_ocaml.txt")"

step "dump-sa harness"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/app_harness.sla" > "$WORK/app.sa" 2> "$EVIDENCE/app_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/app_dump.err"; exit 1; }
python3 - "$WORK/app.sa" "$WORK/app_runtime.sa" <<'PYEOF2'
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
PYEOF2
rkey=$(sha256sum "$WORK/app_runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/app_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/app.sa" --object -o "$WORK/app.s" 2> "$EVIDENCE/app_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/app_build.err"; exit 1; }
as -o "$WORK/app.o" "$WORK/app.s" && ld -o "$WORK/app.bin" "$WORK/app.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
/usr/bin/timeout 120 "$WORK/app.bin" > "$EVIDENCE/app_sla_raw.txt" 2> "$EVIDENCE/app_run.err" \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/app_run.err"; exit 1; }
cp "$EVIDENCE/app_sla_raw.txt" "$EVIDENCE/app_sla.txt"
step "sla lines: $(wc -l < "$EVIDENCE/app_sla.txt")"

if diff -u "$EVIDENCE/app_ocaml.txt" "$EVIDENCE/app_sla.txt" > "$EVIDENCE/app_diff.txt"; then
  echo "PASS app object-mode differential: $(wc -l < "$EVIDENCE/app_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/app_verdict.txt"
else
  echo "FAIL app object-mode differential" | tee "$EVIDENCE/app_verdict.txt"
  head -40 "$EVIDENCE/app_diff.txt"
  exit 1
fi
step "done"
