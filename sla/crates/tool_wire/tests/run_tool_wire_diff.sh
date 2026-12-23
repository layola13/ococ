#!/usr/bin/env bash
# Differential run for the tool_wire crate: OCaml
# P2 face103 volume convergence: shared tw_push_*/
# h_push_* helpers at 14 push sites; dump-sa 51379
# -> 50635 lines (1808875 -> 1781491 B,
# -1.4%/-1.5%), fn-size over5000 0 -> 0 peak
# ms_json_deepcopy 3866. Oracle 12 lines sha
# 91831be7 double-run identical (ORACLE_ONLY); JS
# node --jitless 36 lines byte-identical to
# before. Runner paths modernized + ORACLE_ONLY;
# native pending bear SA rerun (WIP, not PASS).
# Tool_wire.overrides (verbatim lib/tool_wire.ml over the
# Message json type stub) vs the SLA port. Exit 0 iff the
# SLA section for the oracle's current year is identical to
# the oracle output, the committed data file matches the
# generator output, and the other probed year sections
# differ only in the year digits.
# Env: OCAMLC, SLA_TEST_SLA, EVIDENCE (see model_ref runner).
# --regen rewrites src/tool_wire_data.sla from the generator
# (tests/gen_tool_wire.py, a mechanical parse of
# lib/tool_wire.ml).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
# Native compiler: bytecode executables need /usr/bin/ocamlrun,
# which a VM replacement can wipe; ocamlopt.opt binaries are
# self-contained.
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlopt.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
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

{
  echo "(* json type extracted verbatim from lib/message.ml lines 64-71 *)"
  sed -n '64,71p' lib/message.ml
} > "$WORK/message.ml"
grep -q "type json =" "$WORK/message.ml"
cp lib/tool_wire.ml "$WORK/"
cp sla/crates/tool_wire/tests/tool_wire_oracle.ml "$WORK/"

cp sla/crates/tool_wire/src/tool_wire_data.sla "$WORK/tool_wire_data_before.sla"
python3 sla/crates/tool_wire/tests/gen_tool_wire.py > "$EVIDENCE/tool_wire_gen.log"
if [ "${1:-}" = "--regen" ]; then
  echo "tool_wire: regenerated src/tool_wire_data.sla"
fi
if ! diff -u "$WORK/tool_wire_data_before.sla" sla/crates/tool_wire/src/tool_wire_data.sla > "$EVIDENCE/tool_wire_gen_diff.txt"; then
  echo "tool_wire differential: FAIL (committed data file != generator output)"
  cat "$EVIDENCE/tool_wire_gen_diff.txt"
  exit 1
fi

"$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cmxa "$WORK/message.ml" "$WORK/tool_wire.ml" "$WORK/tool_wire_oracle.ml"
"$WORK/oracle" > "$EVIDENCE/tool_wire_ocaml.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/tool_wire/tests/tool_wire_harness.sla "$EVIDENCE/tool_wire_sla_raw.txt" "$EVIDENCE/tool_wire_sla_stderr.txt"
cat "$EVIDENCE/tool_wire_sla_raw.txt" > "$EVIDENCE/tool_wire_sla.txt"

python3 - "$EVIDENCE/tool_wire_ocaml.txt" "$EVIDENCE/tool_wire_sla.txt" "$EVIDENCE/tool_wire_diff.txt" <<'PY'
import re, sys
oracle = open(sys.argv[1], encoding="utf-8").read().splitlines()
sla = open(sys.argv[2], encoding="utf-8").read().splitlines()
year = int(oracle[0].split()[1])
sections = {}
cur = None
for line in sla:
    if line.startswith("YEAR "):
        cur = int(line.split()[1])
        sections[cur] = [line]
    elif cur is not None:
        sections[cur].append(line)
fail = []
if year not in sections:
    fail.append(f"no SLA section for oracle year {year}")
else:
    sec = sections[year]
    if sec != oracle:
        for i, (a, b) in enumerate(zip(oracle, sec)):
            if a != b:
                fail.append(f"line {i}: oracle={a[:200]} sla={b[:200]}")
        if len(sec) != len(oracle):
            fail.append(f"line count oracle={len(oracle)} sla={len(sec)}")
    # Other years: identical after normalizing the year digits
    # in the websearch description ("is <year>.").
    def norm(lines, y):
        return [l.replace(f"is {y}.", "is YEAR.") for l in lines[1:]]
    base = norm(sec, year)
    for y, s in sections.items():
        if norm(s, y) != base:
            fail.append(f"year section {y} differs beyond year digits")
open(sys.argv[3], "w", encoding="utf-8").write("\n".join(fail) + ("\n" if fail else ""))
if fail:
    print("tool_wire differential: FAIL")
    print("\n".join(fail))
    sys.exit(1)
print(f"tool_wire differential: PASS ({len(oracle) - 1} tools, oracle year {year}, 0 diff)")
PY
