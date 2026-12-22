#!/usr/bin/env bash
# Differential run: OCaml original (lib/kv.ml + lib/json.ml
# P2 face97 volume convergence: shared kv_push_*/
# h_push_* helpers at 115 push sites; dump-sa
# 100006 -> 86518 lines (3537568 -> 3051288 B,
# -13.5%/-13.7%), fn-size over5000 0 -> 0 peak
# kv_scan_all_loop 4402. Oracle 43 lines sha
# 5c5f3488 double-run identical (ORACLE_ONLY); JS
# node --jitless 43/43 0 diff byte-identical to
# before. Runner paths modernized + ORACLE_ONLY;
# native pending bear SA rerun (WIP, not PASS).
# against the in-memory Sqlite_store stub) vs SLA port.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/json.ml lib/kv.ml "$WORK/"
cp sla/crates/kv/tests/sqlite_store_stub.ml "$WORK/sqlite_store.ml"
cp sla/crates/kv/tests/kv_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/sqlite_store.ml" "$WORK/kv.ml" "$WORK/kv_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/kv_ocaml.txt" 2> "$EVIDENCE/kv_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/kv/tests/kv_harness.sla > "$EVIDENCE/kv_sla_raw.txt" 2> "$EVIDENCE/kv_sla_stderr.txt"
python3 - "$EVIDENCE/kv_sla_raw.txt" "$EVIDENCE/kv_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/kv_ocaml.txt" "$EVIDENCE/kv_sla.txt" > "$EVIDENCE/kv_diff.txt"; then
  echo "kv differential: PASS ($(wc -l < "$EVIDENCE/kv_ocaml.txt") canonical lines, 0 diff)"
else
  echo "kv differential: FAIL"
  cat "$EVIDENCE/kv_diff.txt"
  exit 1
fi
