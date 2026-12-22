#!/usr/bin/env bash
# ai_async_tools object-mode differential: OCaml oracle vs SLA port compiled
# P2 face159 second volume convergence: JsonT
# fields packed text (aa_pack_json) + by-reference
# threading; dump-sa 426724 -> 201877 lines
# (15456775 -> 7162740 B, -52.7%/-53.7%), fn-size
# over5000 0 -> 0 peak add_call_native 4981 ->
# jval_clone 3427 (import). Oracle 50 lines sha
# 60518d9b double-run identical; JS node --jitless
# 50/50 0 diff byte-identical to before.
# Runner paths modernized + ORACLE_ONLY/SKIP_NATIVE;
# native leg pending bear SA rerun (WIP, not PASS).
# natively (dump-sa -> bear build-asm --object + runtime -> ld -> run).
# Seconds-level route per user rule 2026-12-20: every step capped
# at 120s. Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/ai_async_tools"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face159-ai_async_tools}"
if [ -z "${HOME_TC:-}" ]; then
  for cand in "$HOME/workspace/toolchain-ocaml-4.14.1/root/usr" \
              "$HOME/workspace/toolchain/root/usr"; do
    if [ -x "$cand/bin/ocamlc.opt" ]; then HOME_TC="$cand"; break; fi
  done
  HOME_TC="${HOME_TC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr}"
fi
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
probe_tool() { # $1 = path under _build/default, $2 = fallback
  for root in "$HOME/workspace/ocaml-sci-merge" \
              "$HOME/workspace/ocaml-sci-js" \
              "$REPO_ROOT/../ocaml-sci-merge" \
              "$HOME/workspace/ocaml-sci" \
              "$REPO_ROOT/../ocaml-sci"; do
    if [ -x "$root/_build/default/$1" ]; then
      echo "$root/_build/default/$1"; return
    fi
  done
  echo "$2"
}
TEST_SLA="${TEST_SLA:-$(probe_tool test/test_sla.exe \
  "$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe")}"
SA="${SA:-$(probe_tool bin/main.exe \
  "$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe")}"
if [ -z "${OCAMLLIB:-}" ]; then
  ocaml_lib="$(dirname "$(dirname "$OCAMLC")")/lib/ocaml"
  if [ -d "$ocaml_lib" ]; then OCAMLLIB="$ocaml_lib";
  else OCAMLLIB="$HOME_TC/lib/ocaml"; fi
fi
export OCAMLLIB
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
missing=0
for tool in "OCAMLC:$OCAMLC" "OCAMLRUN:$OCAMLRUN" "TEST_SLA:$TEST_SLA"; do
  if [ ! -x "${tool#*:}" ]; then
    echo "MISSING TOOL ${tool%%:*}: ${tool#*:} (set ${tool%%:*} or HOME_TC)"
    missing=1
  fi
done
[ "$missing" -eq 0 ] || exit 1
if [ ! -x "$SA" ]; then
  echo "WARNING SA not found: $SA (set SA; native leg will fail)"
fi
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$WORK/"
cp "$REPO_ROOT/lib/ai_async_tools.ml" "$WORK/"
cp "$CRATE/tests/ai_async_tools_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/ai_async_tools.ml" "$WORK/ai_async_tools_oracle.ml" > "$EVIDENCE/ai_async_tools_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/ai_async_tools_oracle_build.log"; exit 1; }
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/ai_async_tools_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/ai_async_tools_ocaml.txt")"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

obj_run() {
  local harness="$1" out="$2" tag="$3"
  step "dump-sa $tag"
  timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/$harness" > "$WORK/$tag.sa" 2> "$EVIDENCE/ai_async_tools_obj_${tag}_dump.err" \
    || { echo "DUMP FAILED $tag"; tail -5 "$EVIDENCE/ai_async_tools_obj_${tag}_dump.err"; return 1; }
  if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
  python3 - "$WORK/$tag.sa" "$WORK/${tag}_runtime.sa" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
out = ["// generated: runtime externs + main real signature (73097)",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
  local rkey
  rkey=$(sha256sum "$WORK/${tag}_runtime.sa" | cut -c1-16)
  if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
    step "build runtime $rkey"
    timeout 120 "$SA" build-asm "$WORK/${tag}_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
      && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
      || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; return 1; }
  fi
  step "build-asm --object $tag"
  timeout 120 "$SA" build-asm "$WORK/$tag.sa" --object -o "$WORK/$tag.s" 2> "$EVIDENCE/ai_async_tools_obj_${tag}_build.err" \
    || { echo "BUILD FAILED $tag"; tail -8 "$EVIDENCE/ai_async_tools_obj_${tag}_build.err"; return 1; }
  as -o "$WORK/$tag.o" "$WORK/$tag.s" && ld -o "$WORK/$tag.bin" "$WORK/$tag.o" "$EVIDENCE/runtime_${rkey}.o" \
    || { echo "LINK FAILED $tag"; return 1; }
  step "native run $tag"
  timeout 120 "$WORK/$tag.bin" > "$out" 2> "$EVIDENCE/ai_async_tools_obj_${tag}_run.err" \
    || { echo "RUN FAILED $tag"; tail -5 "$EVIDENCE/ai_async_tools_obj_${tag}_run.err"; return 1; }
}

obj_run ai_async_tools_harness.sla "$EVIDENCE/ai_async_tools_sla.txt" ai_async_tools || exit 1
step "sla lines: $(wc -l < "$EVIDENCE/ai_async_tools_sla.txt")"

if diff -u "$EVIDENCE/ai_async_tools_ocaml.txt" "$EVIDENCE/ai_async_tools_sla.txt" > "$EVIDENCE/ai_async_tools_diff.txt"; then
  echo "PASS ai_async_tools object-mode differential: $(wc -l < "$EVIDENCE/ai_async_tools_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/ai_async_tools_verdict.txt"
else
  echo "FAIL ai_async_tools object-mode differential" | tee "$EVIDENCE/ai_async_tools_verdict.txt"
  head -40 "$EVIDENCE/ai_async_tools_diff.txt"
  exit 1
fi
step "done"
