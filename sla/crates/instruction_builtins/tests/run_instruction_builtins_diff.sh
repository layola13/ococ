#!/usr/bin/env bash
# Differential run: OCaml original (lib/instruction_builtins.ml) vs
# P2 face94 volume convergence:
# instr_push_str/entry -> &Vec in place at 15 call
# sites; dump-sa 142429 -> 141413 lines (5043815
# -> 5006974 B, -0.7%/-0.7%), fn-size over5000
# 0 -> 0 peak jsonm_object_fields 3445. Oracle 25
# lines sha 2e8be2ed double-run identical
# (ORACLE_ONLY); JS node --jitless 25/25 0 diff
# byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
# SLA port. Oracle runs with cwd /tmp/gcwd.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-g}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/instruction_builtins.ml sla/crates/instruction_builtins/tests/instruction_builtins_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cma "$WORK/instruction_builtins.ml" "$WORK/instruction_builtins_oracle.ml"
TZ=UTC "$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/instruction_builtins_ocaml.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/instruction_builtins/tests/instruction_builtins_harness.sla > "$EVIDENCE/instruction_builtins_sla_raw.txt" 2> "$EVIDENCE/instruction_builtins_sla_stderr.txt"
python3 - "$EVIDENCE/instruction_builtins_sla_raw.txt" "$EVIDENCE/instruction_builtins_sla.txt" <<'PY'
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
PY

if diff -u "$EVIDENCE/instruction_builtins_ocaml.txt" "$EVIDENCE/instruction_builtins_sla.txt" > "$EVIDENCE/instruction_builtins_diff.txt"; then
  echo "instruction_builtins differential: PASS ($(wc -l < "$EVIDENCE/instruction_builtins_ocaml.txt") canonical lines, 0 diff)"
else
  echo "instruction_builtins differential: FAIL"
  cat "$EVIDENCE/instruction_builtins_diff.txt"
  exit 1
fi
