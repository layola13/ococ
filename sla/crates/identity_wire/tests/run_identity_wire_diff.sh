#!/usr/bin/env bash
# Differential run: OCaml original (lib/identity_wire.ml with
# stub dependency modules carrying the real surfaces and a
# scripted Identity.create_service, plus real lib/json.ml;
# see tests/oracle/) vs SLA port
# (sla/crates/identity_wire/src/identity_wire.sla). Exit 0 iff
# canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
# json.ml references Thread.yield, so the oracle links
# unix.cma + threads.cma.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/goals/goal/hidden_files/ocaml-sci-sla-59527-s4b3clean/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# native leg (xiaomao ruling 85891): dump-sa -> build-asm -> as/ld -> run;
# exit code is the native process code. No interp leg anywhere.
NATIVE_SEQ=0
native_run() {
  # usage: native_run <harness> <stdout> <stderr> [VAR=value ...]
  local harness="$1" out="$2" err="$3"; shift 3
  NATIVE_SEQ=$((NATIVE_SEQ+1))
  local base="$WORK/native_$NATIVE_SEQ"
  timeout 300 "${SLA_TEST_SLA:-${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}}" --dump-sa "$harness" > "$base.sa" 2> "$err.dump" || { echo "DUMP FAILED $harness"; tail -5 "$err.dump"; return 1; }
  (ulimit -s unlimited; SA_NO_INLINE=1 SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci_local}" timeout 900 "${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}" --fn-size-error "${FN_SIZE:-5000}" build-asm "$base.sa" -o "$base.s") > "$err.buildasm" 2>&1 || { echo "BUILD-ASM FAILED $harness"; tail -5 "$err.buildasm"; return 1; }
  timeout 300 as "$base.s" -o "$base.o" 2> "$err.as" || { echo "AS FAILED $harness"; tail -5 "$err.as"; return 1; }
  timeout 120 ld "$base.o" -o "$base" -lc -lm -lpthread --dynamic-linker /lib64/ld-linux-x86-64.so.2 2> "$err.ld" || { echo "LD FAILED $harness"; tail -5 "$err.ld"; return 1; }
  env "$@" timeout 300 "$base" > "$out" 2> "$err"
}

cp sla/crates/identity_wire/tests/oracle/*.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/oauth_exec.ml" "$WORK/credential.ml" "$WORK/identity.ml" "$WORK/config.ml" "$WORK/auth_models.ml" "$WORK/auth_login.ml" "$WORK/connect.ml" "$WORK/mcp.ml" "$WORK/mcp_wiring.ml" "$WORK/identity_wire.ml" "$WORK/main.ml"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlrun}"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/identity_wire_ocaml.txt" 2> "$EVIDENCE/identity_wire_exn_evidence.txt"

# Segmented harness runs with per-segment caching, so a VM
# restart loses at most one segment; decoded segment outputs
# concatenate in oracle order.
: > "$EVIDENCE/identity_wire_sla.txt"
for s in 0 1 2 3 4; do
  raw="$EVIDENCE/identity_wire_sla_raw_s${s}.txt"
  if [ -s "$raw" ] && grep -q "main exit 0" "$raw"; then
    echo "segment $s cached" >> "$EVIDENCE/identity_wire_sections.log"
  else
native_run "sla/crates/identity_wire/tests/identity_wire_harness_s${s}.sla" "$raw" "$EVIDENCE/identity_wire_sla_stderr.txt"
    echo "segment $s done" >> "$EVIDENCE/identity_wire_sections.log"
  fi
  python3 - "$raw" "$EVIDENCE/identity_wire_sla_s${s}.txt" <<'PYEOF'
import sys
raw = open(sys.argv[1], "rb").read().decode("utf-8", "surrogateescape")
marker = "stdout: "
pos = raw.find(marker)
if pos < 0:
    sys.exit("no stdout marker in runner output")
body = raw[pos + len(marker):]
if body.endswith("\n"):
    body = body[:-1]
out = []
i = 0
while i < len(body):
    c = body[i]
    if c == "\\" and i + 1 < len(body):
        n = body[i + 1]
        if n == "n":
            out.append("\n"); i += 2; continue
        if n == "t":
            out.append("\t"); i += 2; continue
        if n == "\\":
            out.append("\\"); i += 2; continue
        if n == '"':
            out.append('"'); i += 2; continue
        if n == "r":
            out.append("\r"); i += 2; continue
    out.append(c); i += 1
open(sys.argv[2], "w", encoding="utf-8", newline="").write("".join(out))
PYEOF
  cat "$EVIDENCE/identity_wire_sla_s${s}.txt" >> "$EVIDENCE/identity_wire_sla.txt"
done

if diff -u "$EVIDENCE/identity_wire_ocaml.txt" "$EVIDENCE/identity_wire_sla.txt" > "$EVIDENCE/identity_wire_diff.txt"; then
  echo "identity_wire differential: PASS ($(wc -l < "$EVIDENCE/identity_wire_ocaml.txt") canonical lines, 0 diff)"
else
  echo "identity_wire differential: FAIL"
  cat "$EVIDENCE/identity_wire_diff.txt"
  exit 1
fi
