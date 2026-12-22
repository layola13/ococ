#!/usr/bin/env bash
# Differential run: OCaml original (lib/codemode_inventory.ml) vs SLA port
# P2 face74 volume convergence: shared ci_push_*/
# h_push_* helpers at 14 push sites; dump-sa 179633
# -> 176936 lines (6376681 -> 6278969 B,
# -1.5%/-1.5%), fn-size over5000 0 -> 0 peak
# case_at_a 3791. Oracle 13 lines sha fd5273a1
# double-run identical (ORACLE_ONLY); JS node
# --jitless 13/13 0 diff byte-identical to before.
# Runner paths modernized + ORACLE_ONLY; native
# pending bear SA rerun (WIP, not PASS).
# (sla/crates/codemode_inventory/src/codemode_inventory.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/json.ml lib/codemode_inventory.ml sla/crates/codemode_inventory/tests/codemode_inventory_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/codemode_inventory.ml" "$WORK/codemode_inventory_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/codemode_inventory_ocaml.txt" 2> "$EVIDENCE/codemode_inventory_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/codemode_inventory/tests/codemode_inventory_harness.sla > "$EVIDENCE/codemode_inventory_sla_raw.txt" 2> "$EVIDENCE/codemode_inventory_sla_stderr.txt"
python3 - "$EVIDENCE/codemode_inventory_sla_raw.txt" "$EVIDENCE/codemode_inventory_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/codemode_inventory_ocaml.txt" "$EVIDENCE/codemode_inventory_sla.txt" > "$EVIDENCE/codemode_inventory_diff.txt"; then
  echo "codemode_inventory differential: PASS ($(wc -l < "$EVIDENCE/codemode_inventory_ocaml.txt") canonical lines, 0 diff)"
else
  echo "codemode_inventory differential: FAIL"
  cat "$EVIDENCE/codemode_inventory_diff.txt"
  exit 1
fi
