#!/usr/bin/env bash
# Differential runner for claude_agent (AE11-S14-1).
#
# Oracle: original lib/claude_agent.ml + lib/claude_agent_proc.ml
# verbatim from the 181 baseline e5af7620, real Json/Global_paths/
# Message, PRE stubs for Media_lowering/Models_catalog/
# Provider_bedrock/Provider_plugins/Turn, driven by
# claude_agent_oracle.ml against a fake `claude` executable.
# SLA: claude_agent_harness.sla over the port, host surfaces
# injected through CaWorld. Whole and object routes must both
# match the oracle byte-for-byte; the oracle itself is run
# twice and must be byte-identical.
set -euo pipefail

CRATE="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$CRATE/../../.." && pwd)"
EVIDENCE="${EVIDENCE:-$HOME/workspace/ae11-evidence-s14-1-claude_agent}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/bear-sa/_build/default/bin/main.exe}"
REV="e5af76204ac321e545ba905b472d30f57ea6de2b"
STUBS="$REPO/sla/assembly/ae11_s14pre_oracle/stubs"
WORK="$EVIDENCE/work"
export SA_MAX_SOURCE_BYTES=268435456

step() { printf '== %s\n' "$*"; }
mkdir -p "$EVIDENCE" "$WORK/oracle" "$WORK/sla" "$WORK/whole" "$WORK/object"

# ---------- oracle ----------
step "extract oracle sources @ $REV"
for mod in json global_paths message claude_agent_proc claude_agent; do
  git -C "$REPO" show "$REV:lib/$mod.ml" > "$WORK/oracle/$mod.ml"
done
for stub in media_lowering models_catalog provider_bedrock provider_plugins turn; do
  cp "$STUBS/$stub.ml" "$WORK/oracle/$stub.ml"
done
cp "$CRATE/tests/claude_agent_oracle.ml" "$WORK/oracle/oracle.ml"

step "build oracle"
(
  cd "$WORK/oracle"
  for mod in json global_paths message media_lowering models_catalog \
             provider_bedrock provider_plugins turn \
             claude_agent_proc claude_agent oracle; do
    ocamlopt -thread -c "$mod.ml"
  done
  ocamlopt -thread -o oracle unix.cmxa threads.cmxa \
    json.cmx global_paths.cmx message.cmx media_lowering.cmx \
    models_catalog.cmx provider_bedrock.cmx provider_plugins.cmx \
    turn.cmx claude_agent_proc.cmx claude_agent.cmx oracle.cmx
)

run_oracle() {
  local out="$1" run_dir="$2"
  rm -rf "$run_dir"
  mkdir -p "$run_dir"
  (
    cd "$run_dir"
    CA_WORK="$run_dir" HOME=/home/oracle TZ=UTC timeout 120 \
      "$WORK/oracle/oracle" > "$out"
  )
}

step "run oracle twice"
run_oracle "$EVIDENCE/oracle.txt" "$WORK/oracle-run1"
run_oracle "$EVIDENCE/oracle2.txt" "$WORK/oracle-run2"
diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/oracle2.txt" > "$EVIDENCE/oracle_rerun.diff" || {
  echo "FAIL: oracle rerun differs"; cat "$EVIDENCE/oracle_rerun.diff"; exit 1; }

# ---------- SLA dump + fn-size ----------
step "dump-sa harness"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/claude_agent_harness.sla" \
  > "$WORK/sla/unit.sa" 2> "$EVIDENCE/dump.err"

step "fn-size peak"
python3 - "$WORK/sla/unit.sa" "$EVIDENCE/fn_size.txt" <<'PY'
import re, sys
peak, peak_fn, cur, cnt = 0, "", None, 0
for line in open(sys.argv[1]).read().splitlines():
    m = re.match(r"@([A-Za-z_][\w]*)\(", line)
    if m and line.rstrip().endswith(":"):
        if cur is not None and cnt > peak:
            peak, peak_fn = cnt, cur
        cur, cnt = m.group(1), 0
    elif cur is not None and line.strip():
        cnt += 1
if cur is not None and cnt > peak:
    peak, peak_fn = cnt, cur
with open(sys.argv[2], "w") as f:
    f.write(f"fn-size peak {peak} ({peak_fn})\n")
print(f"fn-size peak {peak} ({peak_fn})")
if peak >= 5000:
    sys.exit("FAIL: fn-size peak >= 5000")
PY

patch_heap() {
  sed -i 's/SA_HEAP_BYTES, [0-9]*/SA_HEAP_BYTES, 1900000000/' "$1"
}

# ---------- whole route ----------
step "whole route build+run"
(
  cd "$WORK/whole"
  timeout 600 "$SA" build-asm "$WORK/sla/unit.sa" -o main.s 2> "$EVIDENCE/whole_build.err"
  patch_heap main.s
  as main.s -o main.o
  ld main.o -o main.bin
  timeout 120 ./main.bin > "$EVIDENCE/sla_whole.txt"
)

# ---------- object route ----------
step "object route build+run"
python3 - "$WORK/sla/unit.sa" "$WORK/object/runtime.sa" <<'PY'
import re, sys
src = open(sys.argv[1]).read().splitlines()
externs, seen = [], set()
sig = None
for line in src:
    if line.startswith("@extern "):
        key = line.split("(")[0]
        if key not in seen:
            seen.add(key)
            externs.append(line)
    m = re.match(r"@main\(\) -> (\S+):", line)
    if m:
        sig = m.group(1)
if sig is None:
    sys.exit("no main signature in unit.sa")
with open(sys.argv[2], "w") as f:
    f.write("// generated: runtime externs + main real signature\n")
    f.write(f"@extern main() -> {sig}\n")
    f.write("\n".join(externs) + "\n")
PY
(
  cd "$WORK/object"
  timeout 600 "$SA" build-asm --fn-size-error 20000 --runtime \
    "$WORK/object/runtime.sa" -o runtime.s 2> "$EVIDENCE/object_runtime_build.err"
  timeout 600 "$SA" build-asm --fn-size-error 20000 --object \
    "$WORK/sla/unit.sa" -o unit.s 2> "$EVIDENCE/object_build.err"
  patch_heap runtime.s
  patch_heap unit.s
  as runtime.s -o runtime.o
  as unit.s -o unit.o
  ld runtime.o unit.o -o main.bin
  timeout 120 ./main.bin > "$EVIDENCE/sla_object.txt"
)

# ---------- verdict ----------
step "diff oracle vs whole/object"
fail=0
diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/sla_whole.txt" \
  > "$EVIDENCE/oracle_vs_whole.diff" || fail=1
diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/sla_object.txt" \
  > "$EVIDENCE/oracle_vs_object.diff" || fail=1
rows=$(grep -c '^claude_agent\.' "$EVIDENCE/oracle.txt" || true)
{
  echo "rows=$rows"
  cat "$EVIDENCE/fn_size.txt"
  if [ "$fail" -eq 0 ]; then echo "verdict=PASS"; else echo "verdict=FAIL"; fi
} > "$EVIDENCE/verdict.txt"
cat "$EVIDENCE/verdict.txt"
if [ "$fail" -ne 0 ]; then
  echo "--- oracle vs whole ---"; cat "$EVIDENCE/oracle_vs_whole.diff"
  echo "--- oracle vs object ---"; cat "$EVIDENCE/oracle_vs_object.diff"
  exit 1
fi
echo "PASS claude_agent diff ($rows rows, whole+object 0-diff)"
