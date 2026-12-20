#!/usr/bin/env bash
# video_generation object-mode differential. The oracle drives
# the real lib/video_generation.ml and real lib/json.ml over
# stub faces for the unported dependencies (kv_stub.ml: Kv
# observable semantics + Leader_lease; sqlite_store_stub.ml:
# kv table, sql_text verbatim, finish UPDATE ... RETURNING
# exec semantics; blob_store_stub.ml: error/is_hash verbatim,
# scripted write, row table + real blob_dir files). The SLA
# harness injects the same host state (GAPS.md
# ADnext-video_generation entries). WIP: native build-asm
# rerun pending bear SA (execution risk not yet released);
# the script is ready to rerun as-is.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/video_generation"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-adnext/video_generation}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$WORK/"
cp "$CRATE/tests/sqlite_store_stub.ml" "$WORK/sqlite_store.ml"
cp "$CRATE/tests/kv_stub.ml" "$WORK/kv.ml"
cp "$CRATE/tests/blob_store_stub.ml" "$WORK/blob_store.ml"
cp "$REPO_ROOT/lib/video_generation.ml" "$WORK/"
cp "$CRATE/tests/video_generation_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$OCAMLLIB/stublibs" -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/sqlite_store.ml" "$WORK/kv.ml" \
  "$WORK/blob_store.ml" "$WORK/video_generation.ml" \
  "$WORK/video_generation_oracle.ml" \
  > "$EVIDENCE/video_generation_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/video_generation_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/video_generation_ocaml.txt" 2> "$EVIDENCE/video_generation_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/video_generation_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/video_generation_ocaml.txt")"

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/video_generation_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/video_generation_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/video_generation_dump.err"; exit 1; }
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
out = ["// generated: runtime externs + main real signature (73097)",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/video_generation_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/video_generation_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/video_generation_sla.txt" 2> "$EVIDENCE/video_generation_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/video_generation_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/video_generation_sla.txt")"

if diff -u "$EVIDENCE/video_generation_ocaml.txt" "$EVIDENCE/video_generation_sla.txt" > "$EVIDENCE/video_generation_diff.txt"; then
  echo "PASS video_generation object-mode differential: $(wc -l < "$EVIDENCE/video_generation_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/video_generation_verdict.txt"
else
  echo "FAIL video_generation object-mode differential" | tee "$EVIDENCE/video_generation_verdict.txt"
  head -60 "$EVIDENCE/video_generation_diff.txt"
  exit 1
fi
step "done"
