#!/usr/bin/env bash
# Differential: OCaml oracle (real lib/background_jobs.ml +
# lib/json.ml) vs SLA harness. JS leg runs the whole
# harness; the interp leg keeps the two halves (s01-s18,
# s19-s36) with registry state dumped by part A and
# reconstructed by generated code in part B.
# P2 face204 volume convergence round2: BjRegistry
# value threading -> & in place, outcome carriers drop
# the registry field (Register/List/Find/Watch/
# Background carriers deleted), harness s01-s36 single
# holder & chain (probe 126700 -> 12945, -89.8%);
# widened peek index direct reads in job_s head/tail
# (bj_peek/bj_peek_extra deleted), split harness A/B
# synced to the & API. Final dump-sa 126700 -> 12783
# lines (4616564 -> 432556 B, -89.9%), AGGCPY lines
# 4900 -> 365, over5000 0 -> 0 peak bj_create 963
# no raise. Oracle 75 sha 9d666597 double-run
# identical; JS node --jitless --stack-size=8000
# @fn-size-error 5000 75/75 0 diff byte-identical to
# oracle and before. Runner gained oracle double-run
# + JS leg + SKIP_NATIVE; native pending bear SA
# rerun (WIP, not PASS).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-n}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/json.ml lib/background_jobs.ml "$WORK/"
cp sla/crates/background_jobs/tests/background_jobs_oracle.ml "$WORK/oracle.ml"
(cd "$WORK" && "$OCAMLC" -thread -I "$OCAMLLIB" unix.cma threads.cma json.ml background_jobs.ml oracle.ml -o oracle)
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/background_jobs_ocaml.txt"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/background_jobs_ocaml2.txt"
cmp "$EVIDENCE/background_jobs_ocaml.txt" "$EVIDENCE/background_jobs_ocaml2.txt" || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
echo "oracle double-run byte-identical: $(wc -l < "$EVIDENCE/background_jobs_ocaml.txt") lines"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
timeout 120 "$SLA_TEST_SLA" --dump-sa sla/crates/background_jobs/tests/background_jobs_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/background_jobs_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/background_jobs_dump.err"; exit 1; }
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/background_jobs_harness.mjs") 2> "$EVIDENCE/background_jobs_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/background_jobs_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/background_jobs_harness.mjs" > "$EVIDENCE/background_jobs_js.txt" 2> "$EVIDENCE/background_jobs_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/background_jobs_js.err"; exit 1; }
if diff -u "$EVIDENCE/background_jobs_ocaml.txt" "$EVIDENCE/background_jobs_js.txt" > "$EVIDENCE/background_jobs_js_diff.txt"; then
  echo "JS differential: $(wc -l < "$EVIDENCE/background_jobs_js.txt") lines, 0 diff"
else
  echo "FAIL background_jobs JS differential"; head -60 "$EVIDENCE/background_jobs_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi

decode() {
python3 - "$1" "$2" <<'PY'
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
}

"$SLA_TEST_SLA" --run-file sla/crates/background_jobs/tests/background_jobs_harness_a.sla > "$EVIDENCE/background_jobs_sla_raw_a.txt" 2> "$EVIDENCE/background_jobs_sla_stderr.txt"
decode "$EVIDENCE/background_jobs_sla_raw_a.txt" "$EVIDENCE/background_jobs_sla_a_full.txt"
python3 sla/crates/background_jobs/tests/bj_codegen.py \
  "$EVIDENCE/background_jobs_sla_a_full.txt" \
  "$EVIDENCE/background_jobs_sla_a.txt" \
  sla/crates/background_jobs/tests/background_jobs_harness_b.sla \
  "$WORK/background_jobs_harness_b_gen.sla"
cp "$WORK/background_jobs_harness_b_gen.sla" sla/crates/background_jobs/tests/background_jobs_harness_b_gen.sla
"$SLA_TEST_SLA" --run-file sla/crates/background_jobs/tests/background_jobs_harness_b_gen.sla > "$EVIDENCE/background_jobs_sla_raw_b.txt" 2>> "$EVIDENCE/background_jobs_sla_stderr.txt"
decode "$EVIDENCE/background_jobs_sla_raw_b.txt" "$EVIDENCE/background_jobs_sla_b.txt"
cat "$EVIDENCE/background_jobs_sla_a.txt" "$EVIDENCE/background_jobs_sla_b.txt" > "$EVIDENCE/background_jobs_sla.txt"
if diff -u "$EVIDENCE/background_jobs_ocaml.txt" "$EVIDENCE/background_jobs_sla.txt" > "$EVIDENCE/background_jobs_diff.txt"; then
  echo "PASS background_jobs ($(wc -l < "$EVIDENCE/background_jobs_ocaml.txt") canonical lines)"
else
  echo "FAIL background_jobs"; head -80 "$EVIDENCE/background_jobs_diff.txt"; exit 1
fi
