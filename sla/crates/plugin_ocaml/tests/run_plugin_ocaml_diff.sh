#!/usr/bin/env bash
# plugin_ocaml differential (native only, xiaomao 85891): OCaml oracle vs SLA port
# compiled natively (dump-sa -> bear build-asm --object + runtime
# -> ld -> run). The oracle's temp dir is normalized to __DIR__
# on both sides; the native harness probes the same directory.
# Seconds-level route; every step capped at 120s.
# Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/plugin_ocaml"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/plugin_ocaml_vol}"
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
cp "$REPO_ROOT/lib/plugin_ocaml.ml" "$CRATE/tests/plugin_ocaml_oracle.ml" "$WORK/"
(cd "$WORK" && timeout 120 "$OCAMLC" -I "$WORK" -o oracle unix.cma plugin_ocaml.ml plugin_ocaml_oracle.ml) \
  > "$EVIDENCE/plugin_ocaml_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/plugin_ocaml_oracle_build.log"; exit 1; }

/usr/bin/timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/plugin_ocaml_ocaml_raw.txt" 2> "$EVIDENCE/plugin_ocaml_ocaml_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/plugin_ocaml_ocaml_stderr.txt"; exit 1; }
DIRPATH="$(grep '^resolve-server ' "$EVIDENCE/plugin_ocaml_ocaml_raw.txt" | sed 's|^resolve-server ||; s|/server$||')"
sed "s|$DIRPATH|__DIR__|g" "$EVIDENCE/plugin_ocaml_ocaml_raw.txt" > "$EVIDENCE/plugin_ocaml_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/plugin_ocaml_ocaml.txt")"

sed "s|__DIR__|$DIRPATH|" "$CRATE/tests/plugin_ocaml_harness.sla" > "$WORK/harness.sla"
sed -i 's|@import "../src/plugin_ocaml.sla"|@import "'"$REPO_ROOT"'/sla/crates/plugin_ocaml/src/plugin_ocaml.sla"|' "$WORK/harness.sla"
step "dump-sa harness"
timeout 120 "$TEST_SLA" --dump-sa "$WORK/harness.sla" > "$WORK/plugin.sa" 2> "$EVIDENCE/plugin_ocaml_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/plugin_ocaml_dump.err"; exit 1; }
python3 - "$WORK/plugin.sa" "$WORK/plugin_runtime.sa" <<'PYEOF2'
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
rkey=$(sha256sum "$WORK/plugin_runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/plugin_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/plugin.sa" --object -o "$WORK/plugin.s" 2> "$EVIDENCE/plugin_ocaml_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/plugin_ocaml_build.err"; exit 1; }
as -o "$WORK/plugin.o" "$WORK/plugin.s" && ld -o "$WORK/plugin.bin" "$WORK/plugin.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
/usr/bin/timeout 120 "$WORK/plugin.bin" > "$EVIDENCE/plugin_ocaml_sla_raw.txt" 2> "$EVIDENCE/plugin_ocaml_run.err" \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/plugin_ocaml_run.err"; exit 1; }
sed "s|$DIRPATH|__DIR__|g" "$EVIDENCE/plugin_ocaml_sla_raw.txt" > "$EVIDENCE/plugin_ocaml_sla.txt"
step "sla lines: $(wc -l < "$EVIDENCE/plugin_ocaml_sla.txt")"

if diff -u "$EVIDENCE/plugin_ocaml_ocaml.txt" "$EVIDENCE/plugin_ocaml_sla.txt" > "$EVIDENCE/plugin_ocaml_diff.txt"; then
  echo "PASS plugin_ocaml object-mode differential: $(wc -l < "$EVIDENCE/plugin_ocaml_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/plugin_ocaml_verdict.txt"
else
  echo "FAIL plugin_ocaml object-mode differential" | tee "$EVIDENCE/plugin_ocaml_verdict.txt"
  head -40 "$EVIDENCE/plugin_ocaml_diff.txt"
  exit 1
fi
step "done"
