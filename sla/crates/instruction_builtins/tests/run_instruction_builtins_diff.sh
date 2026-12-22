#!/usr/bin/env bash
# Differential run: OCaml original
# (lib/instruction_builtins.ml) vs SLA port.
# P2 face218 volume convergence round2:
# harness local esc copy (byte-identical to
# json jsong_esc), json @import deleted (src
# already str_util only, no external SLA
# consumers, public surface unchanged except
# InstrLocal/InstrCwd/Vec params -> &,
# xiaomao DM 82674, baseline relay 82678,
# probe relay 82681, widen DM 82683);
# widened src box/join_blank/render_initial/
# render_update/entry_changed Vec threading
# and environment/load InstrLocal/InstrCwd
# params to &, harness canon/update to &
# (single holders); dump-sa 129612 -> 4178
# lines (4580910 -> 137802 B, -96.8%), probe
# 5083 (-96.1%), AGGCPY lines 14810 -> 125,
# over5000 0 -> 0 peak jval_clone 3427
# (import) -> esc 756 no raise, oracle 25
# sha 2e8be2ed double-run identical, JS
# jitless 25/25 0 diff byte-identical to
# before, runner gained oracle double-run +
# JS leg; GAPS P2-instruction_builtins-2;
# native pending xiaomao bear SA rerun after
# face217, WIP not PASS.
# Oracle runs with cwd /tmp/gcwd, TZ=UTC.
# Env: OCAMLC (default: home toolchain
# ocamlc.opt), SLA_TEST_SLA (default:
# ocaml-sci-merge test_sla.exe), EVIDENCE dir.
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
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
TZ=UTC "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/instruction_builtins_ocaml.txt"
TZ=UTC "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/instruction_builtins_ocaml2.txt"
cmp "$EVIDENCE/instruction_builtins_ocaml.txt" "$EVIDENCE/instruction_builtins_ocaml2.txt"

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

# JS leg: dump-sa + build-js + node jitless vs oracle.
SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}" \
  timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/instruction_builtins/tests/instruction_builtins_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/instruction_builtins_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/instruction_builtins_dump.err"; exit 1; }
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/instruction_builtins_harness.mjs") 2> "$EVIDENCE/instruction_builtins_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/instruction_builtins_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/instruction_builtins_harness.mjs" > "$EVIDENCE/instruction_builtins_js.txt" 2> "$EVIDENCE/instruction_builtins_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/instruction_builtins_js.err"; exit 1; }
if diff -u "$EVIDENCE/instruction_builtins_ocaml.txt" "$EVIDENCE/instruction_builtins_js.txt" > "$EVIDENCE/instruction_builtins_js_diff.txt"; then
  echo "instruction_builtins JS differential: $(wc -l < "$EVIDENCE/instruction_builtins_js.txt") lines, 0 diff"
else
  echo "instruction_builtins JS differential: FAIL"; head -60 "$EVIDENCE/instruction_builtins_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + interp + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
