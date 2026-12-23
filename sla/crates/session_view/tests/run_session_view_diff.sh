#!/usr/bin/env bash
# session_view differential (native only, xiaomao 85891): OCaml oracle vs SLA port
# compiled natively (dump-sa -> bear build-asm --object + runtime
# -> ld -> run). Seconds-level route; every step capped at 120s.
# Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/session_view"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/session_view_vol}"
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
cat > "$WORK/session.ml" <<'ML'
type t = {
  mutable outcome : string option;
  mutable time_updated : int64;
  mutable time_idle : int64 option;
  mutable time_viewed : int64 option;
}
ML
cp "$REPO_ROOT/lib/session_view.ml" "$CRATE/tests/session_view_oracle.ml" "$WORK/"
python3 - "$WORK/session_view_oracle.ml" <<'PYEOF'
import re, sys
p = sys.argv[1]
src = open(p).read()
src = re.sub(r"module Session = struct.*?end\n", "", src, flags=re.S)
open(p, "w").write(src)
PYEOF
(cd "$WORK" && timeout 120 "$OCAMLC" -I "$WORK" -o oracle session.ml session_view.ml session_view_oracle.ml) \
  > "$EVIDENCE/session_view_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/session_view_oracle_build.log"; exit 1; }

/usr/bin/timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/session_view_ocaml.txt" 2> "$EVIDENCE/session_view_ocaml_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/session_view_ocaml_stderr.txt"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/session_view_ocaml.txt")"

step "dump-sa harness"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/session_view_harness.sla" > "$WORK/sv.sa" 2> "$EVIDENCE/session_view_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/session_view_dump.err"; exit 1; }
python3 - "$WORK/sv.sa" "$WORK/sv_runtime.sa" <<'PY'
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
rkey=$(sha256sum "$WORK/sv_runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/sv_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/sv.sa" --object -o "$WORK/sv.s" 2> "$EVIDENCE/session_view_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/session_view_build.err"; exit 1; }
as -o "$WORK/sv.o" "$WORK/sv.s" && ld -o "$WORK/sv.bin" "$WORK/sv.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
/usr/bin/timeout 120 "$WORK/sv.bin" > "$EVIDENCE/session_view_sla_raw.txt" 2> "$EVIDENCE/session_view_run.err" \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/session_view_run.err"; exit 1; }
cp "$EVIDENCE/session_view_sla_raw.txt" "$EVIDENCE/session_view_sla.txt"
step "sla lines: $(wc -l < "$EVIDENCE/session_view_sla.txt")"

if diff -u "$EVIDENCE/session_view_ocaml.txt" "$EVIDENCE/session_view_sla.txt" > "$EVIDENCE/session_view_diff.txt"; then
  echo "PASS session_view object-mode differential: $(wc -l < "$EVIDENCE/session_view_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/session_view_verdict.txt"
else
  echo "FAIL session_view object-mode differential" | tee "$EVIDENCE/session_view_verdict.txt"
  head -40 "$EVIDENCE/session_view_diff.txt"
  exit 1
fi
step "done"
