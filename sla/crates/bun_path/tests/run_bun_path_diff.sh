#!/usr/bin/env bash
# bun_path differential (native only, xiaomao 85891): OCaml oracle vs SLA port
# compiled natively (dump-sa -> bear build-asm --object + runtime
# -> ld -> run). Seconds-level route; every step capped at 120s.
# Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/bun_path"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/bun_path_vol}"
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
cp "$REPO_ROOT/lib/bun_path.ml" "$CRATE/tests/bun_path_oracle.ml" "$WORK/"
(cd "$WORK" && timeout 120 "$OCAMLC" -I "$WORK" -o oracle unix.cma bun_path.ml bun_path_oracle.ml) \
  > "$EVIDENCE/bun_path_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/bun_path_oracle_build.log"; exit 1; }

mkdir -p "$WORK/fix/home/.bun/bin" "$WORK/fix/home/.local/bin" "$WORK/fix/home2/.local/bin" "$WORK/fix/home3/.opencode/bin" "$WORK/fix/home4" "$WORK/fix/install/bin" "$WORK/fix/pathbin" "$WORK/fix/pathbin2" "$WORK/fix/pathbin3/bun" "$WORK/fix/emptydir"
touch "$WORK/fix/home/.bun/bin/bun" "$WORK/fix/home/.local/bin/bun" "$WORK/fix/home2/.local/bin/bun" "$WORK/fix/home3/.opencode/bin/bun" "$WORK/fix/install/bin/bun" "$WORK/fix/pathbin/bun" "$WORK/fix/pathbin2/bun"
chmod 755 "$WORK/fix/home/.bun/bin/bun" "$WORK/fix/home/.local/bin/bun" "$WORK/fix/home2/.local/bin/bun" "$WORK/fix/home3/.opencode/bin/bun" "$WORK/fix/install/bin/bun" "$WORK/fix/pathbin2/bun" "$WORK/fix/pathbin3/bun"
chmod 644 "$WORK/fix/pathbin/bun"
FIXDIR="$WORK/fix" HOME="$WORK/fix/home4" PATH="$WORK/fix/pathbin2" /usr/bin/timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/bun_path_ocaml.txt" 2> "$EVIDENCE/bun_path_ocaml_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/bun_path_ocaml_stderr.txt"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/bun_path_ocaml.txt")"

step "dump-sa harness"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/bun_path_harness.sla" > "$WORK/bp.sa" 2> "$EVIDENCE/bun_path_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/bun_path_dump.err"; exit 1; }
python3 - "$WORK/bp.sa" "$WORK/bp_runtime.sa" <<'PY'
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
rkey=$(sha256sum "$WORK/bp_runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/bp_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/bp.sa" --object -o "$WORK/bp.s" 2> "$EVIDENCE/bun_path_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/bun_path_build.err"; exit 1; }
as -o "$WORK/bp.o" "$WORK/bp.s" && ld -o "$WORK/bp.bin" "$WORK/bp.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
FIXDIR="$WORK/fix" HOME="$WORK/fix/home4" PATH="$WORK/fix/pathbin2" /usr/bin/timeout 120 "$WORK/bp.bin" > "$EVIDENCE/bun_path_sla_raw.txt" 2> "$EVIDENCE/bun_path_run.err" \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/bun_path_run.err"; exit 1; }
cp "$EVIDENCE/bun_path_sla_raw.txt" "$EVIDENCE/bun_path_sla.txt"
step "sla lines: $(wc -l < "$EVIDENCE/bun_path_sla.txt")"

if diff -u "$EVIDENCE/bun_path_ocaml.txt" "$EVIDENCE/bun_path_sla.txt" > "$EVIDENCE/bun_path_diff.txt"; then
  echo "PASS bun_path object-mode differential: $(wc -l < "$EVIDENCE/bun_path_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/bun_path_verdict.txt"
else
  echo "FAIL bun_path object-mode differential" | tee "$EVIDENCE/bun_path_verdict.txt"
  head -40 "$EVIDENCE/bun_path_diff.txt"
  exit 1
fi
step "done"
