#!/usr/bin/env bash
# tui_keybind object-mode differential: OCaml oracle vs SLA port compiled
# P2 face223 volume convergence round2: local slim
# KbValue/KbField + local JSONC parser replicate
# jsonm_parse semantics (BOM/comments/trailing
# commas/dup-key first-position last-value/depth
# 512/escapes+surrogates/raw number text; error
# text unobservable), json @import deleted (str_util
# added; no external SLA consumers, kb_resolve/
# kb_leader_of/kb_keys_of_value types change JsonT
# -> KbValue, scheme A xiaomao DM 82888, recon relay
# 82886, probe relay 82893); widened kb_defs_* chain
# to &Vec<KbDef> in-place, override/keys_for/find and
# harness defs/bindings index in place; dump-sa
# 145315 -> 37216 lines (5179020 -> 1309684 B,
# -74.4%), probe 40359 (-72.2%), AGGCPY lines
# 18861 -> 3945, over5000 0 -> 0 peak jval_clone
# 3427 (import) -> kbp_clone_value 2865 no raise,
# oracle 869 sha 2666a059 double-run identical, JS
# jitless 869/869 0 diff byte-identical to before,
# runner gained oracle double-run + JS leg; GAPS
# P2-tui_keybind-2; native pending xiaomao bear SA
# rerun after face222, WIP not PASS.
# natively (dump-sa -> bear build-asm --object + runtime -> ld -> run).
# Seconds-level route; every step capped at 120s. Native run uses an
# unlimited stack (recursive-descent frames are aggregate-heavy).
# Exit 0 iff the two canonical outputs are identical.
# Env: OCAMLC, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tui_keybind"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-m-evidence}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/goals/goal/hidden_files/bear-bin-6cc121b/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
export OCAMLLIB="$HOME_TC/lib/ocaml"
export CAML_LD_LIBRARY_PATH="$HOME_TC/lib/ocaml/stublibs:$HOME_TC/lib/ocaml"
export LD_LIBRARY_PATH="$HOME_TC/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/tui_keybind.ml" "$WORK/"
cp "$CRATE/tests/tui_keybind_oracle.ml" "$WORK/oracle.ml"
(cd "$WORK" && timeout 120 "$OCAMLC" -thread -o oracle unix.cma threads.cma json.ml tui_keybind.ml oracle.ml) \
  > "$EVIDENCE/tui_keybind_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tui_keybind_oracle_build.log"; exit 1; }
timeout 120 "$HOME_TC/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/tui_keybind_ocaml.txt" 2> "$EVIDENCE/tui_keybind_ocaml_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; exit 1; }
timeout 120 "$HOME_TC/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/tui_keybind_ocaml2.txt" 2> "$EVIDENCE/tui_keybind_ocaml2_stderr.txt" \
  || { echo "ORACLE RUN2 FAILED"; exit 1; }
cmp "$EVIDENCE/tui_keybind_ocaml.txt" "$EVIDENCE/tui_keybind_ocaml2.txt" \
  || { echo "ORACLE DOUBLE-RUN MISMATCH"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/tui_keybind_ocaml.txt")"
if [ ! -s "$EVIDENCE/tui_keybind_ocaml.txt" ]; then echo "ORACLE EMPTY"; exit 1; fi

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa harness"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tui_keybind_harness.sla" > "$WORK/tui_keybind.sa" 2> "$EVIDENCE/tui_keybind_dump.err" \
  || { echo "DUMP FAILED"; grep -v fn-size-guard "$EVIDENCE/tui_keybind_dump.err" | head -5; exit 1; }

# JS leg: build-js + node jitless vs oracle.
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/tui_keybind.sa" -o "$EVIDENCE/tui_keybind_harness.mjs") 2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/tui_keybind_harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/js.err"; exit 1; }
if diff -u "$EVIDENCE/tui_keybind_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
  echo "tui_keybind JS differential: $(wc -l < "$EVIDENCE/js.txt") lines, 0 diff"
else
  echo "tui_keybind JS differential: FAIL"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
python3 - "$WORK/tui_keybind.sa" "$WORK/tui_keybind_runtime.sa" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
out = ["// generated: runtime externs + main real signature", f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
rkey=$(sha256sum "$WORK/tui_keybind_runtime.sa" | cut -c1-16)h2g
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/tui_keybind_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi

step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/tui_keybind.sa" --object -o "$WORK/tui_keybind.s" 2> "$EVIDENCE/tui_keybind_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tui_keybind_build.err"; exit 1; }
as -o "$WORK/tui_keybind.o" "$WORK/tui_keybind.s" && ld -o "$WORK/tui_keybind.bin" "$WORK/tui_keybind.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }

step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/tui_keybind.bin" > "$EVIDENCE/tui_keybind_sla.txt" 2> "$EVIDENCE/tui_keybind_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tui_keybind_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tui_keybind_sla.txt")"
if [ ! -s "$EVIDENCE/tui_keybind_sla.txt" ]; then echo "SLA OUTPUT EMPTY"; exit 1; fi

if diff -u "$EVIDENCE/tui_keybind_ocaml.txt" "$EVIDENCE/tui_keybind_sla.txt" > "$EVIDENCE/tui_keybind_diff.txt"; then
  echo "PASS tui_keybind object-mode differential: $(wc -l < "$EVIDENCE/tui_keybind_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/tui_keybind_verdict.txt"
else
  echo "FAIL tui_keybind object-mode differential" | tee "$EVIDENCE/tui_keybind_verdict.txt"
  head -40 "$EVIDENCE/tui_keybind_diff.txt"
  exit 1
fi
step "done"
