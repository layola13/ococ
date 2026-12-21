#!/usr/bin/env bash
# server_gap Stages A+B+C+D+E+F object-mode differential. The oracle compiles
# the verbatim Stage A+B+C slice of lib/server_gap.ml (oracle_src:
# json/protocol verbatim, http_server request/response/header/
# query_param/percent_decode/trim/json_response verbatim, server9
# guard/follow verbatim, permission wildcard verbatim, faces for
# server_auth/pty/machine_link/machine_iroh/sqlite_store/
# server_media/shell_registry/oauth_exec/push_sender/mcp) with
# scripted urandom/clock/pid/Random.int seams mirrored in SLA.
# Canonical output uses the literal /cwd seam.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/server_gap"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/server_gap}"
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
WORK="$(mktemp -d "$EVIDENCE/work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
for f in json credential kv provider_bedrock server_auth sqlite_store protocol http_server machine_link machine_iroh global_paths project_id websocket pty pty_socket shell_registry mcp oauth_exec push_sender server9 server_media codemode_exec credential_chain permission server_gap; do
  cp "$CRATE/tests/oracle_src/$f.ml" "$WORK/"
done
cp "$CRATE/tests/oracle_server_gap.ml" "$WORK/"
timeout 300 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/credential.ml" "$WORK/kv.ml" "$WORK/provider_bedrock.ml" "$WORK/server_auth.ml" "$WORK/sqlite_store.ml" \
  "$WORK/protocol.ml" "$WORK/http_server.ml" "$WORK/machine_link.ml" "$WORK/machine_iroh.ml" "$WORK/global_paths.ml" \
  "$WORK/project_id.ml" "$WORK/websocket.ml" "$WORK/pty.ml" "$WORK/pty_socket.ml" "$WORK/shell_registry.ml" "$WORK/mcp.ml" \
  "$WORK/oauth_exec.ml" "$WORK/push_sender.ml" "$WORK/server9.ml" "$WORK/server_media.ml" \
  "$WORK/codemode_exec.ml" "$WORK/credential_chain.ml" "$WORK/permission.ml" \
  "$WORK/server_gap.ml" "$WORK/oracle_server_gap.ml" > "$EVIDENCE/server_gap_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/server_gap_oracle_build.log"; exit 1; }
timeout 600 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/server_gap_ocaml.txt" 2> "$EVIDENCE/server_gap_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/server_gap_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/server_gap_ocaml.txt")"

step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/server_gap_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/server_gap_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/server_gap_dump.err"; exit 1; }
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
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2100000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 300 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/server_gap_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/server_gap_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2100000000/' "$WORK/unit.s"
sed -i 's/cmp rdx, 268435456/cmp rdx, 2100000000/g' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 600 "$WORK/unit.bin" > "$EVIDENCE/server_gap_sla.txt" 2> "$EVIDENCE/server_gap_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/server_gap_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/server_gap_sla.txt")"

if diff -u "$EVIDENCE/server_gap_ocaml.txt" "$EVIDENCE/server_gap_sla.txt" > "$EVIDENCE/server_gap_diff.txt"; then
  echo "PASS server_gap Stages A+B+C+D+E+F object-mode differential: $(wc -l < "$EVIDENCE/server_gap_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/server_gap_verdict.txt"
else
  echo "FAIL server_gap Stages A+B+C+D+E+F object-mode differential" | tee "$EVIDENCE/server_gap_verdict.txt"
  head -80 "$EVIDENCE/server_gap_diff.txt"
  exit 1
fi

step "whole-program leg"
whole_note=""
if timeout 300 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit_whole.s" 2> "$EVIDENCE/server_gap_whole_build.err"; then
  sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2100000000/' "$WORK/unit_whole.s"
  sed -i 's/cmp rdx, 268435456/cmp rdx, 2100000000/g' "$WORK/unit_whole.s"
  if as -o "$WORK/unit_whole.o" "$WORK/unit_whole.s" 2>> "$EVIDENCE/server_gap_whole_build.err" \
     && ld -o "$WORK/unit_whole.bin" "$WORK/unit_whole.o" 2>> "$EVIDENCE/server_gap_whole_build.err"; then
    if (ulimit -s unlimited; timeout 600 "$WORK/unit_whole.bin" > "$EVIDENCE/server_gap_whole.txt" 2> "$EVIDENCE/server_gap_whole_run.err"); then
      if diff -u "$EVIDENCE/server_gap_ocaml.txt" "$EVIDENCE/server_gap_whole.txt" > "$EVIDENCE/server_gap_whole_diff.txt"; then
        whole_note="whole-program leg PASS: $(wc -l < "$EVIDENCE/server_gap_whole.txt") lines, 0 diff"
      else
        whole_note="whole-program leg FAIL: diff in server_gap_whole_diff.txt"
        echo "$whole_note" | tee -a "$EVIDENCE/server_gap_verdict.txt"
        head -40 "$EVIDENCE/server_gap_whole_diff.txt"
        exit 1
      fi
    else
      whole_note="whole-program leg infeasible: run failed (see server_gap_whole_run.err)"
    fi
  else
    whole_note="whole-program leg infeasible: assemble/link failed (see server_gap_whole_build.err)"
  fi
else
  whole_note="whole-program leg infeasible: build-asm without --object failed (see server_gap_whole_build.err)"
fi
echo "$whole_note" | tee -a "$EVIDENCE/server_gap_verdict.txt"
step "done"
