#!/usr/bin/env bash
# flag_service object-mode differential: OCaml oracle vs SLA port
# P2 face211 volume convergence round2: local slim enum
# FsExp{FBool,FObj,FOther}/FsExpField replaces JVal/JField
# (resolve only reads bool fields; first-match lookup,
# non-bool/non-object -> None preserved; no external SLA
# consumers; public-surface change approved xiaomao DM
# 82425), json @import deleted; widened service/registry/
# flags value threading -> & (fs_make/fs_refresh/fs_enabled/
# fs_on_changes/session-search/gated/snapshot/registry by
# ref, fs_clone_entries/fs_clone_gated single clone points).
# dump-sa 156949 -> 16027 lines (5559988 -> 544136 B,
# -89.8%), probe 16893 (-89.2%), AGGCPY lines 17576 -> 540,
# fn-size over5000 0 -> 0 peak jval_clone 3427 (import) ->
# fs_refresh_registry 971 no raise. Oracle 39 lines sha
# 445a3425 double-run identical; JS node --jitless
# --stack-size=8000 @fn-size-error 5000 39/39 0 diff
# byte-identical to oracle and before; part harnesses
# p1-p5 dump-sa rc0. Runner gained oracle double-run + JS
# leg; native pending bear SA rerun (WIP, not PASS).
# compiled natively (dump-sa -> bear build-asm --object + runtime
# -> ld -> run). Seconds-level route; every step capped at 120s.
# Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/flag_service"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-i-evidence-obj}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/goals/goal/hidden_files/bear-bin-6cc121b/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$CRATE/tests/flag_service_oracle.ml" "$WORK/"
(cd "$WORK" && OCAMLLIB="$HOME_TC/lib/ocaml" CAML_LD_LIBRARY_PATH="$HOME_TC/lib/ocaml/stublibs:$HOME_TC/lib/ocaml" \
  timeout 120 "$OCAMLC" -thread -I "$WORK" -o oracle unix.cma threads.cma json.ml flag_service_oracle.ml) \
  > "$EVIDENCE/flag_service_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/flag_service_oracle_build.log"; exit 1; }
CAML_LD_LIBRARY_PATH="$HOME_TC/lib/ocaml/stublibs:$HOME_TC/lib/ocaml" timeout 120 "$OCAMLRUN" "$WORK/oracle" \
  > "$EVIDENCE/flag_service_ocaml.txt" 2> "$EVIDENCE/flag_service_ocaml_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/flag_service_ocaml_stderr.txt"; exit 1; }
CAML_LD_LIBRARY_PATH="$HOME_TC/lib/ocaml/stublibs:$HOME_TC/lib/ocaml" timeout 120 "$OCAMLRUN" "$WORK/oracle" \
  > "$EVIDENCE/flag_service_ocaml2.txt" 2>> "$EVIDENCE/flag_service_ocaml_stderr.txt" \
  || { echo "ORACLE RUN2 FAILED"; exit 1; }
cmp "$EVIDENCE/flag_service_ocaml.txt" "$EVIDENCE/flag_service_ocaml2.txt" \
  || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/flag_service_ocaml.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_STD_PATH_JS="${SA_STD_PATH_JS:-$HOME/workspace/sci}"
step "main harness dump-sa + JS leg"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/flag_service_harness.sla" > "$WORK/fs_main.sa" 2> "$EVIDENCE/flag_service_dump_main.err" \
  || { echo "DUMP FAILED main"; tail -5 "$EVIDENCE/flag_service_dump_main.err"; exit 1; }
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$SA_STD_PATH_JS" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/fs_main.sa" -o "$EVIDENCE/flag_service_harness.mjs") 2> "$EVIDENCE/flag_service_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/flag_service_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/flag_service_harness.mjs" > "$EVIDENCE/flag_service_js.txt" 2> "$EVIDENCE/flag_service_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/flag_service_js.err"; exit 1; }
if diff -u "$EVIDENCE/flag_service_ocaml.txt" "$EVIDENCE/flag_service_js.txt" > "$EVIDENCE/flag_service_js_diff.txt"; then
  echo "JS differential: $(wc -l < "$EVIDENCE/flag_service_js.txt") lines, 0 diff"
else
  echo "FAIL flag_service JS differential"; head -60 "$EVIDENCE/flag_service_js_diff.txt"; exit 1
fi
: > "$EVIDENCE/flag_service_sla.txt"
for part in p1 p2 p3 p4 p5; do
  step "part $part dump-sa"
  timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/flag_service_harness_${part}.sla" > "$WORK/fs_${part}.sa" 2> "$EVIDENCE/flag_service_dump_${part}.err" \
    || { echo "DUMP FAILED $part"; tail -5 "$EVIDENCE/flag_service_dump_${part}.err"; exit 1; }
  if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE part $part: dump-sa only"; continue; fi
  python3 - "$WORK/fs_${part}.sa" "$WORK/fs_${part}_runtime.sa" <<'PY' 
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
out = ["// generated: runtime externs + main real signature",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PY
  rkey=$(sha256sum "$WORK/fs_${part}_runtime.sa" | cut -c1-16)
  if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
    step "part $part build runtime $rkey"
    timeout 120 "$SA" build-asm "$WORK/fs_${part}_runtime.sa" --runtime -o "$WORK/runtime_${part}.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
      && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime_${part}.s" \
      || { echo "RUNTIME BUILD FAILED $part"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
  fi
  step "part $part build-asm --object"
  timeout 120 "$SA" build-asm "$WORK/fs_${part}.sa" --object -o "$WORK/fs_${part}.s" 2> "$EVIDENCE/flag_service_build_${part}.err" \
    || { echo "BUILD FAILED $part"; tail -8 "$EVIDENCE/flag_service_build_${part}.err"; exit 1; }
  as -o "$WORK/fs_${part}.o" "$WORK/fs_${part}.s" && ld -o "$WORK/fs_${part}.bin" "$WORK/fs_${part}.o" "$EVIDENCE/runtime_${rkey}.o" \
    || { echo "LINK FAILED $part"; exit 1; }
  step "part $part native run"
  timeout 120 "$WORK/fs_${part}.bin" >> "$EVIDENCE/flag_service_sla.txt" 2> "$EVIDENCE/flag_service_run_${part}.err" \
    || { echo "RUN FAILED $part"; tail -5 "$EVIDENCE/flag_service_run_${part}.err"; exit 1; }
done
step "sla lines: $(wc -l < "$EVIDENCE/flag_service_sla.txt")"
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + JS + part dump-sa only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi

if diff -u "$EVIDENCE/flag_service_ocaml.txt" "$EVIDENCE/flag_service_sla.txt" > "$EVIDENCE/flag_service_diff.txt"; then
  echo "PASS flag_service object-mode differential: $(wc -l < "$EVIDENCE/flag_service_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/flag_service_verdict.txt"
else
  echo "FAIL flag_service object-mode differential" | tee "$EVIDENCE/flag_service_verdict.txt"
  head -40 "$EVIDENCE/flag_service_diff.txt"
  exit 1
fi
step "done"
