#!/usr/bin/env bash
# Differential run: OCaml original (lib/media_limit_wire.ml) vs SLA port
# P2 face208 volume convergence round2: all
# Vec/enum/struct value threading in src + harness
# to &/out-param in place, MlwBoundResult deleted,
# h_push_* duplicates of mlw_push_* deleted;
# dump-sa 140789 -> 62809 lines (4956528 ->
# 2189906 B, -55.4%), AGGCPY lines 19577 -> 6239,
# fn-size over5000 0 -> 0 peak mlw_append_note_rest
# 4898 -> ms_json_deepcopy 3866 (import). Oracle 65
# lines sha 32971998 double-run identical
# (ORACLE_ONLY, BH-EVIDENCE excluded); JS node
# --jitless --stack-size=8000 65/65 0 diff
# byte-identical to before/oracle. Native pending
# xiaomao/bear serial rerun after face207 (WIP,
# not PASS).
# (sla/crates/media_limit_wire/src/media_limit_wire.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/media_limit_wire.ml lib/media_limit.ml lib/mime.ml sla/crates/media_limit_wire/tests/media_limit_wire_oracle.ml sla/crates/media_limit_wire/tests/message_stub.ml "$WORK/"
cp "$WORK/message_stub.ml" "$WORK/message.ml"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/message.ml" "$WORK/mime.ml" "$WORK/media_limit.ml" "$WORK/media_limit_wire.ml" "$WORK/media_limit_wire_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/media_limit_wire_ocaml.txt" 2> "$EVIDENCE/media_limit_wire_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/media_limit_wire/tests/media_limit_wire_harness.sla > "$EVIDENCE/media_limit_wire_sla_raw.txt" 2> "$EVIDENCE/media_limit_wire_sla_stderr.txt"
python3 - "$EVIDENCE/media_limit_wire_sla_raw.txt" "$EVIDENCE/media_limit_wire_sla.txt" <<'PY'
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

grep -v "^BH-EVIDENCE" "$EVIDENCE/media_limit_wire_ocaml.txt" > "$EVIDENCE/media_limit_wire_ocaml_diffable.txt"
if diff -u "$EVIDENCE/media_limit_wire_ocaml_diffable.txt" "$EVIDENCE/media_limit_wire_sla.txt" > "$EVIDENCE/media_limit_wire_diff.txt"; then
  echo "media_limit_wire differential: PASS ($(wc -l < "$EVIDENCE/media_limit_wire_ocaml_diffable.txt") canonical lines, 0 diff; BH-EVIDENCE line is G36 service evidence)"
else
  echo "media_limit_wire differential: FAIL"
  cat "$EVIDENCE/media_limit_wire_diff.txt"
  exit 1
fi
