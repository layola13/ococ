#!/usr/bin/env bash
# tool_wire differential (native only, xiaomao 85891): OCaml oracle vs SLA port
# compiled natively (dump-sa -> bear build-asm --object + runtime
# -> ld -> run). The oracle compiles the original
# lib/tool_wire.ml against the `json` type extracted verbatim
# from lib/message.ml (lines 64-71) plus unix for the current
# year. The harness prints one section per probed year
# (2025/2026/2027); exit 0 iff the section for the oracle's
# current year is identical to the oracle output and the other
# sections differ only in the year digits (same check as the
# whole-mode runner).
# Seconds-level route; every step capped at 120s.
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tool_wire"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/tool_wire_vol}"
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
{
  echo "(* json type extracted verbatim from lib/message.ml lines 64-71 *)"
  sed -n '64,71p' "$REPO_ROOT/lib/message.ml"
} > "$WORK/message.ml"
grep -q "type json =" "$WORK/message.ml"
grep -q "Object of (string \* json) list" "$WORK/message.ml"
cp "$REPO_ROOT/lib/tool_wire.ml" "$CRATE/tests/tool_wire_oracle.ml" "$WORK/"
(cd "$WORK" && timeout 120 "$OCAMLC" -I "$WORK" -o oracle unix.cma message.ml tool_wire.ml tool_wire_oracle.ml) \
  > "$EVIDENCE/tool_wire_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tool_wire_oracle_build.log"; exit 1; }

timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tool_wire_ocaml.txt" 2> "$EVIDENCE/tool_wire_oracle_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/tool_wire_oracle_stderr.txt"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/tool_wire_ocaml.txt")"

step "dump-sa harness"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tool_wire_harness.sla" > "$WORK/tool_wire.sa" 2> "$EVIDENCE/tool_wire_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tool_wire_dump.err"; exit 1; }
python3 - "$WORK/tool_wire.sa" "$WORK/tool_wire_runtime.sa" <<'PYEOF2'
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
rkey=$(sha256sum "$WORK/tool_wire_runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/tool_wire_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/tool_wire.sa" --object -o "$WORK/tool_wire.s" 2> "$EVIDENCE/tool_wire_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tool_wire_build.err"; exit 1; }
as -o "$WORK/tool_wire.o" "$WORK/tool_wire.s" && ld -o "$WORK/tool_wire.bin" "$WORK/tool_wire.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
timeout 120 "$WORK/tool_wire.bin" > "$EVIDENCE/tool_wire_sla.txt" 2> "$EVIDENCE/tool_wire_run.err" \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tool_wire_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tool_wire_sla.txt")"

python3 - "$EVIDENCE/tool_wire_ocaml.txt" "$EVIDENCE/tool_wire_sla.txt" "$EVIDENCE/tool_wire_diff.txt" <<'PYEOF2'
import sys
oracle = open(sys.argv[1], encoding="utf-8").read().splitlines()
sla = open(sys.argv[2], encoding="utf-8").read().splitlines()
year = int(oracle[0].split()[1])
sections = {}
cur = None
for line in sla:
    if line.startswith("YEAR "):
        cur = int(line.split()[1])
        sections[cur] = [line]
    elif cur is not None:
        sections[cur].append(line)
fail = []
if year not in sections:
    fail.append(f"no SLA section for oracle year {year}")
else:
    sec = sections[year]
    if sec != oracle:
        for i, (a, b) in enumerate(zip(oracle, sec)):
            if a != b:
                fail.append(f"line {i}: oracle={a[:200]} sla={b[:200]}")
        if len(sec) != len(oracle):
            fail.append(f"line count oracle={len(oracle)} sla={len(sec)}")
    def norm(lines, y):
        return [l.replace(f"is {y}.", "is YEAR.") for l in lines[1:]]
    base = norm(sec, year)
    for y, s in sections.items():
        if norm(s, y) != base:
            fail.append(f"year section {y} differs beyond year digits")
open(sys.argv[3], "w", encoding="utf-8").write("\n".join(fail) + ("\n" if fail else ""))
if fail:
    print("FAIL tool_wire object-mode differential")
    print("\n".join(fail))
    sys.exit(1)
print(f"PASS tool_wire object-mode differential: {len(oracle)} lines incl YEAR, {len(oracle) - 1} tools, oracle year {year}, 0 diff")
PYEOF2
rc=$?
if [ $rc -eq 0 ]; then
  echo "PASS tool_wire object-mode differential" > "$EVIDENCE/tool_wire_verdict.txt"
else
  echo "FAIL tool_wire object-mode differential" > "$EVIDENCE/tool_wire_verdict.txt"
  exit 1
fi
step "done"
