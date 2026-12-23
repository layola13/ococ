#!/usr/bin/env bash
# network_guard differential (native only, xiaomao 85891): OCaml oracle vs SLA port
# compiled natively (dump-sa -> bear build-asm --object + runtime
# -> ld -> run). Pure embedded data; no filesystem fixtures.
# Seconds-level route; every step capped at 120s.
# Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/network_guard"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/network_guard_vol}"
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
cp "$REPO_ROOT/lib/network_guard.ml" "$CRATE/tests/network_guard_oracle.ml" "$WORK/"
(cd "$WORK" && timeout 120 "$OCAMLC" -I "$WORK" -o oracle network_guard.ml network_guard_oracle.ml) \
  > "$EVIDENCE/network_guard_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/network_guard_oracle_build.log"; exit 1; }

/usr/bin/timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/network_guard_ocaml_raw.txt" 2> "$EVIDENCE/network_guard_ocaml_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/network_guard_ocaml_stderr.txt"; exit 1; }
cp "$EVIDENCE/network_guard_ocaml_raw.txt" "$EVIDENCE/network_guard_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/network_guard_ocaml.txt")"

step "dump-sa harness"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/network_guard_harness.sla" > "$WORK/network_guard.sa" 2> "$EVIDENCE/network_guard_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/network_guard_dump.err"; exit 1; }
python3 - "$WORK/network_guard.sa" "$WORK/network_guard_runtime.sa" <<'PYEOF2'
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
rkey=$(sha256sum "$WORK/network_guard_runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/network_guard_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/network_guard.sa" --object -o "$WORK/network_guard.s" 2> "$EVIDENCE/network_guard_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/network_guard_build.err"; exit 1; }
as -o "$WORK/network_guard.o" "$WORK/network_guard.s" && ld -o "$WORK/network_guard.bin" "$WORK/network_guard.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
/usr/bin/timeout 120 "$WORK/network_guard.bin" > "$EVIDENCE/network_guard_sla_raw.txt" 2> "$EVIDENCE/network_guard_run.err" \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/network_guard_run.err"; exit 1; }
cp "$EVIDENCE/network_guard_sla_raw.txt" "$EVIDENCE/network_guard_sla.txt"
step "sla lines: $(wc -l < "$EVIDENCE/network_guard_sla.txt")"

if diff -u "$EVIDENCE/network_guard_ocaml.txt" "$EVIDENCE/network_guard_sla.txt" > "$EVIDENCE/network_guard_diff.txt"; then
  echo "PASS network_guard object-mode differential: $(wc -l < "$EVIDENCE/network_guard_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/network_guard_verdict.txt"
else
  echo "FAIL network_guard object-mode differential" | tee "$EVIDENCE/network_guard_verdict.txt"
  head -40 "$EVIDENCE/network_guard_diff.txt"
  exit 1
fi
step "done"
