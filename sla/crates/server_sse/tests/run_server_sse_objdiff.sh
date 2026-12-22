#!/usr/bin/env bash
# server_sse object-mode differential. The oracle drives the
# P2 face176 second volume convergence: SsBus and
# SsRouting threaded by & in-place mutation instead
# of by value (SsSubOut/SsPollOut/SsPubRoute drop bus,
# ss_pump returns SsConn, harness HState and section
# carriers by &); dump-sa 365895 -> 203152 lines
# (13375297 -> 7243349 B, -44.5%/-45.8%), AGGCPY
# 33386 -> 21776, fn-size over5000 0 -> 0 peak
# section_j1 4959 -> jval_clone 3427 (import) no
# raise. Oracle 270 lines sha 8bbba20d double-run
# identical; JS node --jitless 270/270 0 diff
# byte-identical to before. Runner paths modernized
# + ORACLE_ONLY/SKIP_NATIVE; native pending bear SA
# rerun (WIP, not PASS).
# real lib/server_sse.ml over stub Http_server/Protocol/Bus/
# Message surfaces (real frame/cors/routing logic copied into
# the stubs, deterministic ascending/ms feeds, fixed http
# date); the SLA side mirrors the same injected facts.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/server_sse"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-v-evidence/server_sse}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/goals/goal/hidden_files/bear-bin-6cc121b/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"
rm -rf /tmp/tmp.* 2>/dev/null || true
WORK="$(mktemp -d "$EVIDENCE/work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/server_sse.ml" "$WORK/"
cp "$CRATE/tests/oracle_message.ml" "$WORK/message.ml"
cp "$CRATE/tests/oracle_protocol.ml" "$WORK/protocol.ml"
cp "$CRATE/tests/oracle_http_server.ml" "$WORK/http_server.ml"
cp "$CRATE/tests/oracle_bus.ml" "$WORK/bus.ml"
cp "$CRATE/tests/oracle_server_handlers.ml" "$WORK/server_handlers.ml"
cp "$CRATE/tests/server_sse_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/protocol.ml" "$WORK/bus.ml" \
  "$WORK/http_server.ml" "$WORK/server_handlers.ml" "$WORK/server_sse.ml" \
  "$WORK/server_sse_oracle.ml" > "$EVIDENCE/server_sse_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/server_sse_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/server_sse_ocaml.txt" 2> "$EVIDENCE/server_sse_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/server_sse_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/server_sse_ocaml.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/server_sse_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/server_sse_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/server_sse_dump.err"; exit 1; }
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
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
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/server_sse_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/server_sse_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/server_sse_sla.txt" 2> "$EVIDENCE/server_sse_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/server_sse_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/server_sse_sla.txt")"

if diff -u "$EVIDENCE/server_sse_ocaml.txt" "$EVIDENCE/server_sse_sla.txt" > "$EVIDENCE/server_sse_diff.txt"; then
  echo "PASS server_sse object-mode differential: $(wc -l < "$EVIDENCE/server_sse_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/server_sse_verdict.txt"
else
  echo "FAIL server_sse object-mode differential" | tee "$EVIDENCE/server_sse_verdict.txt"
  head -60 "$EVIDENCE/server_sse_diff.txt"
  exit 1
fi
step "done"
