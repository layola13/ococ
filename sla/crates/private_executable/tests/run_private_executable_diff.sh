#!/usr/bin/env bash
# private_executable differential (native only, xiaomao 85891): OCaml oracle vs
# SLA port compiled natively (dump-sa -> bear build-asm
# --object + runtime -> ld -> run). Same filesystem scenarios
# as the whole runner, each side in its own scratch root;
# outputs root-normalized with a tree/mode/sha256 listing
# appended. Seconds-level route; every step capped at 120s.
# Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/private_executable"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/private_executable_vol}"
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

OROOT="$WORK/pe-ocaml"
SROOT="$WORK/pe-sla"
mkdir -p "$OROOT" "$SROOT"

step "build oracle"
cp "$REPO_ROOT/lib/private_executable.ml" "$REPO_ROOT/sla/crates/server_auth/tests/provider_bedrock.ml" "$WORK/"
sed "s|__ROOT__|$OROOT|g" "$CRATE/tests/private_executable_oracle.ml" > "$WORK/private_executable_oracle.ml"
(cd "$WORK" && timeout 120 "$OCAMLC" -thread -I "$WORK" -o oracle unix.cma threads.cma provider_bedrock.ml private_executable.ml private_executable_oracle.ml) \
  > "$EVIDENCE/private_executable_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/private_executable_oracle_build.log"; exit 1; }

timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/private_executable_ocaml_raw.txt" 2> "$EVIDENCE/private_executable_ocaml_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/private_executable_ocaml_stderr.txt"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/private_executable_ocaml_raw.txt")"

step "dump-sa harness"
sed -e "s|__ROOT__|$SROOT|g" -e "s|@import \"../src/private_executable.sla\"|@import \"$REPO_ROOT/sla/crates/private_executable/src/private_executable.sla\"|" "$CRATE/tests/private_executable_harness.sla" > "$WORK/private_executable_harness.sla"
timeout 120 "$TEST_SLA" --dump-sa "$WORK/private_executable_harness.sla" > "$WORK/private_executable.sa" 2> "$EVIDENCE/private_executable_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/private_executable_dump.err"; exit 1; }
python3 - "$WORK/private_executable.sa" "$WORK/private_executable_runtime.sa" <<'PY'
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
rkey=$(sha256sum "$WORK/private_executable_runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/private_executable_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/private_executable.sa" --object -o "$WORK/private_executable.s" 2> "$EVIDENCE/private_executable_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/private_executable_build.err"; exit 1; }
as -o "$WORK/private_executable.o" "$WORK/private_executable.s" && ld -o "$WORK/private_executable.bin" "$WORK/private_executable.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(cd "$WORK" && timeout 120 "$WORK/private_executable.bin") > "$EVIDENCE/private_executable_sla_raw.txt" 2> "$EVIDENCE/private_executable_run.err" \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/private_executable_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/private_executable_sla_raw.txt")"

listing() {
  local base="$1"
  (cd "$WORK" && find "$(basename "$base")"* -printf '%y %m %p\n' 2>/dev/null | sort -k3 \
    | sed "s|$(basename "$base")|<ROOT>|g")
  (cd "$WORK" && find "$(basename "$base")"* -type f -exec sha256sum {} + 2>/dev/null \
    | sed "s|$(basename "$base")|<ROOT>|g" | sort -k2)
}
sed "s|$OROOT|<ROOT>|g" "$EVIDENCE/private_executable_ocaml_raw.txt" > "$EVIDENCE/private_executable_ocaml.txt"
sed "s|$SROOT|<ROOT>|g" "$EVIDENCE/private_executable_sla_raw.txt" > "$EVIDENCE/private_executable_sla.txt"
listing "$OROOT" >> "$EVIDENCE/private_executable_ocaml.txt"
listing "$SROOT" >> "$EVIDENCE/private_executable_sla.txt"

if diff -u "$EVIDENCE/private_executable_ocaml.txt" "$EVIDENCE/private_executable_sla.txt" > "$EVIDENCE/private_executable_diff.txt"; then
  echo "PASS private_executable object-mode differential: $(wc -l < "$EVIDENCE/private_executable_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/private_executable_verdict.txt"
else
  echo "FAIL private_executable object-mode differential" | tee "$EVIDENCE/private_executable_verdict.txt"
  head -40 "$EVIDENCE/private_executable_diff.txt"
  exit 1
fi
step "done"
