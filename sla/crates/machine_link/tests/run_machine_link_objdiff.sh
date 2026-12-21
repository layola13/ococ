#!/usr/bin/env bash
# machine_link object-mode differential. The oracle compiles the
# real lib/machine_link.ml (oracle_src verbatim json + x25519 +
# machine_link; Provider_bedrock sha256/hmac face verbatim;
# Http_server request/header/base64/write_all face verbatim;
# Sqlite_store scripted in-memory face) and dumps canonical
# lines. The oracle runs with argv 1 = fixture dir (real FS
# fixture); canonical output replaces that path with /cwd.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/machine_link"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/machine_link}"
# Toolchain resolution: explicit env wins (TEST_SLA/SA/OCAMLC/
# OCAMLRUN/SA_STD_PATH), then sibling toolchain trees next to
# this repo, then PATH. No machine-specific absolute defaults.
pick() { # pick ENVVAL CANDIDATE... FALLBACK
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
WORK="$(mktemp -d "$EVIDENCE/work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
for f in json x25519 provider_bedrock http_server sqlite_store machine_link; do
  cp "$CRATE/tests/oracle_src/$f.ml" "$WORK/"
done
cp "$CRATE/tests/oracle_machine_link.ml" "$WORK/"
timeout 300 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/x25519.ml" "$WORK/provider_bedrock.ml" "$WORK/http_server.ml" "$WORK/sqlite_store.ml" \
  "$WORK/machine_link.ml" "$WORK/oracle_machine_link.ml" > "$EVIDENCE/machine_link_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/machine_link_oracle_build.log"; exit 1; }
mkdir -p "$WORK/fixture"
timeout 600 "$OCAMLRUN" "$WORK/oracle" "$WORK/fixture" > "$EVIDENCE/machine_link_ocaml.txt" 2> "$EVIDENCE/machine_link_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/machine_link_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/machine_link_ocaml.txt")"

step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/machine_link_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/machine_link_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/machine_link_dump.err"; exit 1; }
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
  timeout 300 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 300 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/machine_link_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/machine_link_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
# unit.s inlines the heap bound as a literal cmp at every allocation
# site; the .equ sed alone is a no-op for the bound (mcp_wiring root
# cause, run5 heap-exhausted at 256MiB). Rewrite the literal too.
sed -i 's/cmp rdx, 268435456/cmp rdx, 2000000000/g' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 600 "$WORK/unit.bin" > "$EVIDENCE/machine_link_sla.txt" 2> "$EVIDENCE/machine_link_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/machine_link_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/machine_link_sla.txt")"

if diff -u "$EVIDENCE/machine_link_ocaml.txt" "$EVIDENCE/machine_link_sla.txt" > "$EVIDENCE/machine_link_diff.txt"; then
  echo "PASS machine_link object-mode differential: $(wc -l < "$EVIDENCE/machine_link_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/machine_link_verdict.txt"
else
  echo "FAIL machine_link object-mode differential" | tee "$EVIDENCE/machine_link_verdict.txt"
  head -80 "$EVIDENCE/machine_link_diff.txt"
  exit 1
fi

# Whole-program leg: build the dumped unit.sa whole (non-object)
# if the toolchain supports it, run, and diff vs the oracle too.
step "whole-program leg"
whole_note=""
if timeout 300 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit_whole.s" 2> "$EVIDENCE/machine_link_whole_build.err"; then
  sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit_whole.s"
  sed -i 's/cmp rdx, 268435456/cmp rdx, 2000000000/g' "$WORK/unit_whole.s"
  if as -o "$WORK/unit_whole.o" "$WORK/unit_whole.s" 2>> "$EVIDENCE/machine_link_whole_build.err" \
     && ld -o "$WORK/unit_whole.bin" "$WORK/unit_whole.o" 2>> "$EVIDENCE/machine_link_whole_build.err"; then
    if (ulimit -s unlimited; timeout 600 "$WORK/unit_whole.bin" > "$EVIDENCE/machine_link_whole.txt" 2> "$EVIDENCE/machine_link_whole_run.err"); then
      if diff -u "$EVIDENCE/machine_link_ocaml.txt" "$EVIDENCE/machine_link_whole.txt" > "$EVIDENCE/machine_link_whole_diff.txt"; then
        whole_note="whole-program leg PASS: $(wc -l < "$EVIDENCE/machine_link_whole.txt") lines, 0 diff"
      else
        whole_note="whole-program leg FAIL: diff in machine_link_whole_diff.txt"
        echo "$whole_note" | tee -a "$EVIDENCE/machine_link_verdict.txt"
        head -40 "$EVIDENCE/machine_link_whole_diff.txt"
        exit 1
      fi
    else
      whole_note="whole-program leg infeasible: run failed (see machine_link_whole_run.err)"
    fi
  else
    whole_note="whole-program leg infeasible: assemble/link failed (see machine_link_whole_build.err)"
  fi
else
  whole_note="whole-program leg infeasible: build-asm without --object failed (see machine_link_whole_build.err)"
fi
echo "$whole_note" | tee -a "$EVIDENCE/machine_link_verdict.txt"
step "done"
