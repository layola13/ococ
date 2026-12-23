#!/usr/bin/env bash
# Differential run: OCaml original (lib/pty_info.ml over lib/json.ml
# P2 face226 volume convergence round2: local slim
# PiValue/PiField replace JsonE/JsonEPair, json
# @import deleted (no external SLA consumers,
# pty_info_decode parameter type changes JsonE ->
# &PiValue, scheme A xiaomao DM 82966, baseline
# relay 82975, probe relay 82980); pi_as_int over
# exact float_of_string mirror copied from face213
# tool_media block renamed pi_ (rounding preserved);
# widened src PiValue threading to & and harness
# decode_line &PiValue temp holders; dump-sa 149420
# -> 37283 lines (5290344 -> 1277349 B, -75.0%),
# probe 40445 (-72.9%), AGGCPY lines 17287 -> 3960,
# over5000 0 -> 0 peak jval_clone 3427 (import) ->
# pi_clone_value 2865 no raise, oracle 30 sha
# 8db04811 double-run identical, JS jitless 30/30
# 0 diff byte-identical to before, runner gained
# oracle double-run + JS leg; GAPS P2-pty_info-2;
# native pending xiaomao bear SA rerun after
# face225, WIP not PASS.
# + Pty.info type face) vs SLA port.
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

cp lib/json.ml lib/pty_info.ml "$WORK/"
cp sla/crates/pty_info/tests/pty_face.ml "$WORK/pty.ml"
cp sla/crates/pty_info/tests/pty_info_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/pty.ml" "$WORK/pty_info.ml" "$WORK/pty_info_oracle.ml"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/pty_info_ocaml.txt"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/pty_info_ocaml2.txt"
cmp "$EVIDENCE/pty_info_ocaml.txt" "$EVIDENCE/pty_info_ocaml2.txt" \
  || { echo "ORACLE DOUBLE-RUN MISMATCH"; exit 1; }

# Two harness files (cases_a / cases_b) keep each SLA compile
# small; canonical outputs concatenate in case order.
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
# dump-sa (full harness) + JS leg: build-js + node jitless vs oracle.
SA_STD_PATH="${SA_STD_PATH_DUMP:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}" \
  timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/pty_info/tests/pty_info_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP-SA FAILED"; tail -5 "$EVIDENCE/dump.err"; exit 1; }
echo "dump-sa lines: $(wc -l < "$WORK/unit.sa")"
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/pty_info_harness.mjs") 2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/pty_info_harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/js.err"; exit 1; }
if diff -u "$EVIDENCE/pty_info_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
  echo "pty_info JS differential: $(wc -l < "$EVIDENCE/js.txt") lines, 0 diff"
else
  echo "pty_info JS differential: FAIL"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
native_run sla/crates/pty_info/tests/pty_info_harness_a.sla "$EVIDENCE/pty_info_sla_raw_a.txt" "$EVIDENCE/pty_info_sla_stderr.txt"
native_run sla/crates/pty_info/tests/pty_info_harness_b.sla "$EVIDENCE/pty_info_sla_raw_b.txt" "$EVIDENCE/pty_info_sla_stderr.txt"
cat "$EVIDENCE/pty_info_sla_raw_a.txt" "$EVIDENCE/pty_info_sla_raw_b.txt" > "$EVIDENCE/pty_info_sla_raw.txt"
python3 - "$EVIDENCE/pty_info_sla_raw_a.txt" "$EVIDENCE/pty_info_sla_raw_b.txt" "$EVIDENCE/pty_info_sla.txt" <<'PY'
import sys
def extract(path):
    raw = open(path, "rb").read().decode("utf-8", "surrogateescape")
    marker = "stdout: "
    pos = raw.find(marker)
    if pos < 0:
        sys.exit("no stdout marker in runner output")
    body = raw[pos + len(marker):]
    if body.endswith("\n"):
        body = body[:-1]
    return body
def decode(body):
    out = []
    i = 0
    while i < len(body):
        c = body[i]
        if c == "\\" and i + 1 < len(body):
            n = body[i + 1]
            if n == "n":
                out.append("\n")
            elif n == "t":
                out.append("\t")
            elif n == "r":
                out.append("\r")
            elif n == "\\":
                out.append("\\")
            else:
                out.append(n)
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)
open(sys.argv[3], "w", encoding="utf-8", newline="").write(decode(extract(sys.argv[1])) + decode(extract(sys.argv[2])))
sys.exit(0)
body = extract(sys.argv[1])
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
open(sys.argv[3], "w", encoding="utf-8", newline="").write("".join(out))
PY

if diff -u "$EVIDENCE/pty_info_ocaml.txt" "$EVIDENCE/pty_info_sla.txt" > "$EVIDENCE/pty_info_diff.txt"; then
  echo "pty_info differential: PASS ($(wc -l < "$EVIDENCE/pty_info_ocaml.txt") canonical lines, 0 diff)"
else
  echo "pty_info differential: FAIL"
  cat "$EVIDENCE/pty_info_diff.txt"
  exit 1
fi
