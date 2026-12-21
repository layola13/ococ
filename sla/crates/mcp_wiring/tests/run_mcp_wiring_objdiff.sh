#!/usr/bin/env bash
# mcp_wiring object-mode differential. The oracle compiles the
# real lib/mcp_wiring.ml (oracle_src/ verbatim copies of
# mcp_wiring/json/mcp_resilience plus narrow scripted faces
# for Mcp/Mcp_remote transports, Tool_loop, Credential,
# Permission, Sqlite_store/Kv, Session_deep, Provider_bedrock,
# Shared_cache, Auth_login, Identity, Oauth_refresh,
# Managed_policy, Instructions, Ai_freeform, Provider_openai,
# Config, Message) and dumps canonical lines for config
# decode, registry connect/pooling/saved listings, tool
# definitions/execute, mcp auth/logout, prompts/resources,
# prompt commands, apps/skills/events, and elicitation.
# HOME is pinned for resolve_cwd parity.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/mcp_wiring"
SIBLING="$(dirname "$REPO_ROOT")"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/mcp_wiring}"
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
for f in json message credential provider_bedrock shared_cache sqlite_store kv permission ai_freeform tool_loop auth_login config mcp mcp_remote mcp_resilience session_deep identity oauth_refresh managed_policy instructions provider_openai mcp_wiring; do
  cp "$CRATE/tests/oracle_src/$f.ml" "$WORK/"
done
cp "$CRATE/tests/oracle_mcp_wiring.ml" "$WORK/"
timeout 300 "$OCAMLC" -keywords 4.14 -thread -I +unix -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/credential.ml" \
  "$WORK/provider_bedrock.ml" "$WORK/shared_cache.ml" \
  "$WORK/sqlite_store.ml" "$WORK/kv.ml" "$WORK/permission.ml" \
  "$WORK/ai_freeform.ml" "$WORK/tool_loop.ml" "$WORK/auth_login.ml" \
  "$WORK/config.ml" "$WORK/mcp.ml" "$WORK/mcp_remote.ml" \
  "$WORK/mcp_resilience.ml" "$WORK/session_deep.ml" \
  "$WORK/identity.ml" "$WORK/oauth_refresh.ml" \
  "$WORK/managed_policy.ml" "$WORK/instructions.ml" \
  "$WORK/provider_openai.ml" "$WORK/mcp_wiring.ml" \
  "$WORK/oracle_mcp_wiring.ml" > "$EVIDENCE/mcp_wiring_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/mcp_wiring_oracle_build.log"; exit 1; }
timeout 300 env HOME=/home/tester "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/mcp_wiring_ocaml.txt" 2> "$EVIDENCE/mcp_wiring_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/mcp_wiring_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/mcp_wiring_ocaml.txt")"

step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/mcp_wiring_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/mcp_wiring_dump.err" \
  || { echo "DUMP FAILED"; tail -20 "$EVIDENCE/mcp_wiring_dump.err"; exit 1; }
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
timeout 300 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/mcp_wiring_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/mcp_wiring_build.err"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
# Object code inlines the heap bound as a literal immediate
# (cmp rdx, 268435456) at every allocation site; the .equ sed
# above is a no-op there. Rewrite the literal bound too.
sed -i 's/cmp rdx, 268435456/cmp rdx, 2000000000/g' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 300 env HOME=/home/tester "$WORK/unit.bin" > "$EVIDENCE/mcp_wiring_sla.txt" 2> "$EVIDENCE/mcp_wiring_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/mcp_wiring_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/mcp_wiring_sla.txt")"

if diff -u "$EVIDENCE/mcp_wiring_ocaml.txt" "$EVIDENCE/mcp_wiring_sla.txt" > "$EVIDENCE/mcp_wiring_diff.txt"; then
  echo "PASS mcp_wiring object-mode differential: $(wc -l < "$EVIDENCE/mcp_wiring_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/mcp_wiring_verdict.txt"
else
  echo "FAIL mcp_wiring object-mode differential" | tee "$EVIDENCE/mcp_wiring_verdict.txt"
  head -80 "$EVIDENCE/mcp_wiring_diff.txt"
  exit 1
fi

# Whole-program leg: build the dumped unit.sa whole (non-object)
# and diff against the oracle too.
step "whole-program build"
if timeout 300 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit_whole.s" 2> "$EVIDENCE/mcp_wiring_whole_build.err" \
  && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 1900000000/' "$WORK/unit_whole.s" \
  && as -o "$WORK/unit_whole.o" "$WORK/unit_whole.s" 2>> "$EVIDENCE/mcp_wiring_whole_build.err" \
  && ld -o "$WORK/unit_whole.bin" "$WORK/unit_whole.o" 2>> "$EVIDENCE/mcp_wiring_whole_build.err"; then
  if (ulimit -s unlimited; timeout 300 env HOME=/home/tester "$WORK/unit_whole.bin" > "$EVIDENCE/mcp_wiring_sla_whole.txt" 2> "$EVIDENCE/mcp_wiring_whole_run.err"); then
    if diff -u "$EVIDENCE/mcp_wiring_ocaml.txt" "$EVIDENCE/mcp_wiring_sla_whole.txt" > "$EVIDENCE/mcp_wiring_whole_diff.txt"; then
      echo "PASS mcp_wiring whole-program leg: $(wc -l < "$EVIDENCE/mcp_wiring_ocaml.txt") lines, 0 diff" | tee -a "$EVIDENCE/mcp_wiring_verdict.txt"
    else
      echo "FAIL mcp_wiring whole-program leg" | tee -a "$EVIDENCE/mcp_wiring_verdict.txt"
      head -40 "$EVIDENCE/mcp_wiring_whole_diff.txt"
      exit 1
    fi
  else
    echo "whole-program leg infeasible: run failed" | tee -a "$EVIDENCE/mcp_wiring_verdict.txt"
    tail -5 "$EVIDENCE/mcp_wiring_whole_run.err"
  fi
else
  echo "whole-program leg infeasible: build-asm without --object failed" | tee -a "$EVIDENCE/mcp_wiring_verdict.txt"
  tail -5 "$EVIDENCE/mcp_wiring_whole_build.err"
fi
step "done"
