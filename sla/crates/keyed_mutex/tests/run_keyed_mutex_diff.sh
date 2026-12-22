#!/usr/bin/env bash
# P2 face150 volume convergence: shared km_lit/km_cat_lit/
# km_print_* + km_owner_none/km_owner_is + km_dec_users,
# harness cancel_case/acquire_release, outcome constants
# inlined; dump-sa 2821 -> 2725 lines (88976 -> 85993 B,
# -3.4%/-3.4%), fn-size over5000 0 -> 0 peak km_push_entry
# 311. Oracle 15 lines sha 1ba4163d double-run identical,
# interp diff PASS, JS node --jitless 15/15 0 diff
# byte-identical. Parallel-array / queue-split / step-helper
# trials reverted (see GAPS P2-keyed_mutex-1). Native
# pending bear SA rerun (WIP, not PASS).
# (face120: &KeyedMutex in-place + km_push_* helpers,
# dump-sa 12816 -> 2821.)
# Differential run: OCaml original (lib/keyed_mutex.ml) vs SLA port
# (sla/crates/keyed_mutex/src/keyed_mutex.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/keyed_mutex.ml sla/crates/keyed_mutex/tests/keyed_mutex_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/keyed_mutex.ml" "$WORK/keyed_mutex_oracle.ml"
"${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}" "$WORK/oracle" > "$EVIDENCE/keyed_mutex_ocaml.txt" 2> "$EVIDENCE/keyed_mutex_exn_evidence.txt"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

"$SLA_TEST_SLA" --run-file sla/crates/keyed_mutex/tests/keyed_mutex_harness.sla > "$EVIDENCE/keyed_mutex_sla_raw.txt" 2> "$EVIDENCE/keyed_mutex_sla_stderr.txt"
python3 - "$EVIDENCE/keyed_mutex_sla_raw.txt" "$EVIDENCE/keyed_mutex_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/keyed_mutex_ocaml.txt" "$EVIDENCE/keyed_mutex_sla.txt" > "$EVIDENCE/keyed_mutex_diff.txt"; then
  echo "keyed_mutex differential: PASS ($(wc -l < "$EVIDENCE/keyed_mutex_ocaml.txt") canonical lines, 0 diff)"
else
  echo "keyed_mutex differential: FAIL"
  cat "$EVIDENCE/keyed_mutex_diff.txt"
  exit 1
fi
