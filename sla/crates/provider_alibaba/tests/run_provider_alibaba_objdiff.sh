#!/usr/bin/env bash
# provider_alibaba object-mode differential. ORACLE_ONLY=1
# stops after the oracle leg; SKIP_NATIVE=1 stops after
# oracle + dump-sa + JS (native pending bear SA rerun by
# xiaomao, WIP not PASS). The oracle
# drives the real lib/provider_alibaba.ml against mirror
# stubs for the unported dependencies (Provider_openai /
# Provider_anthropic / Provider_responses / Ai_core /
# Stream / Turn / Message, tests/stubs/): type shapes
# verbatim where Alibaba reaches them, small JSON helpers
# verbatim, protocol engines as deterministic encodings of
# every forwarded input. The SLA side ports
# provider_alibaba.ml plus the same mirrors (po_/pan_/pr_/
# pa_stream_/pa_turn_ helpers). Floats compare by exact
# bits. See GAPS.md AD1-AD4 for the caliber limits.
# P2 face20 volume convergence: pa_fpush/fpush_str/
# jpush/spush/header_push/push_byte/frame_push and
# pa_opt_field Vec-by-value helpers to &Vec in place
# at 492 call sites; dump-sa 658337 -> 559217 lines
# (24287462 -> 20544266 B, -15.1%/-15.4%), fn-size
# over5000 0 -> 0 peak h_all_chat_c 4745, no raise.
# Oracle 324 lines byte-identical x2 sha 68734f29.
# JS 324/324 0 diff, byte-identical to pre-change.
# P2 face157 second convergence: wrapper structs +
# request native store lossless packed text instead
# of Json by value; dump-sa 559210 -> 388787 lines
# (20543939 -> 14158673 B, -30.5%/-31.1%), fn-size
# over5000 0 -> 0 peak pa_hosted_definition_typed
# 4671, no raise. Oracle 324 sha 68734f29 x2.
# JS 324/324 0 diff. GAPS P2-provider_alibaba-2.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/provider_alibaba"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad/provider_alibaba}"
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci_local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$CRATE/tests/stubs/message.ml" "$CRATE/tests/stubs/ai_core.ml" \
   "$CRATE/tests/stubs/stream.ml" "$CRATE/tests/stubs/turn.ml" \
   "$CRATE/tests/stubs/provider_openai.ml" \
   "$CRATE/tests/stubs/provider_anthropic.ml" \
   "$CRATE/tests/stubs/provider_responses.ml" \
   "$REPO_ROOT/lib/provider_alibaba.ml" \
   "$CRATE/tests/provider_alibaba_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -I "$WORK" -o "$WORK/oracle" \
  "$WORK/message.ml" "$WORK/ai_core.ml" "$WORK/stream.ml" \
  "$WORK/turn.ml" "$WORK/provider_openai.ml" \
  "$WORK/provider_anthropic.ml" "$WORK/provider_responses.ml" \
  "$WORK/provider_alibaba.ml" "$WORK/provider_alibaba_oracle.ml" \
  > "$EVIDENCE/provider_alibaba_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/provider_alibaba_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/provider_alibaba_ocaml.txt" 2> "$EVIDENCE/provider_alibaba_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/provider_alibaba_oracle_err.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/provider_alibaba_ocaml2.txt" 2> "$EVIDENCE/provider_alibaba_oracle_err2.log" \
  || { echo "ORACLE RUN 2 FAILED"; tail -5 "$EVIDENCE/provider_alibaba_oracle_err2.log"; exit 1; }
if ! diff -q "$EVIDENCE/provider_alibaba_ocaml.txt" \
     "$EVIDENCE/provider_alibaba_ocaml2.txt" > /dev/null; then
  echo "FAIL oracle not byte-identical across two runs"
  diff -u "$EVIDENCE/provider_alibaba_ocaml.txt" \
    "$EVIDENCE/provider_alibaba_ocaml2.txt" | head -60
  exit 1
fi
step "oracle lines: $(wc -l < "$EVIDENCE/provider_alibaba_ocaml.txt") (byte-identical x2)"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 180 "$TEST_SLA" --dump-sa "$CRATE/tests/provider_alibaba_harness.sla" > "$EVIDENCE/provider_alibaba_unit.sa" 2> "$EVIDENCE/provider_alibaba_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/provider_alibaba_dump.err"; exit 1; }
cp "$EVIDENCE/provider_alibaba_unit.sa" "$WORK/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/provider_alibaba_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
# build-js at the default fn-size guard 5000 (no raise).
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error ${FN_SIZE:-5000} \
  build-js "$EVIDENCE/provider_alibaba_unit.sa" \
  -o "$EVIDENCE/provider_alibaba_harness.mjs") \
  2> "$EVIDENCE/provider_alibaba_buildjs.err"
buildjs_rc=$?
# bear SA is ASM-only (build-js deferred): skip JS leg there,
# native whole+object legs remain the verdict. Any other
# build-js failure still fails the runner.
if [ "$buildjs_rc" -ne 0 ] && grep -q "JS backend is deferred" "$EVIDENCE/provider_alibaba_buildjs.err"; then
  step "JS leg skipped: build-js deferred in this SA (ASM-only)"
elif [ "$buildjs_rc" -ne 0 ]; then
  echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/provider_alibaba_buildjs.err"; exit 1
else
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/provider_alibaba_harness.mjs" \
  > "$EVIDENCE/provider_alibaba_js.txt" \
  2> "$EVIDENCE/provider_alibaba_js.err"
js_rc=$?
if [ "$js_rc" -ne 0 ]; then
  echo "WARNING node rc=$js_rc after printing $(wc -l < "$EVIDENCE/provider_alibaba_js.txt") lines"
fi
if diff -u "$EVIDENCE/provider_alibaba_ocaml.txt" \
     "$EVIDENCE/provider_alibaba_js.txt" \
     > "$EVIDENCE/provider_alibaba_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/provider_alibaba_js.txt") lines, 0 diff"
else
  echo "FAIL provider_alibaba JS differential"
  head -60 "$EVIDENCE/provider_alibaba_js_diff.txt"
  exit 1
fi
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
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
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
# unit is ~610k SA lines (protocol mirrors);
# leaf inlining expansion makes build-asm exceed the
# 120s caliber on a shared 1.5-CPU VM, so disable it
# (semantics unchanged) and allow 1800s.
SA_NO_INLINE=1 timeout 1800 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/provider_alibaba_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/provider_alibaba_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/provider_alibaba_sla.txt" 2> "$EVIDENCE/provider_alibaba_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/provider_alibaba_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/provider_alibaba_sla.txt")"

if diff -u "$EVIDENCE/provider_alibaba_ocaml.txt" "$EVIDENCE/provider_alibaba_sla.txt" > "$EVIDENCE/provider_alibaba_diff.txt"; then
  echo "PASS provider_alibaba object-mode differential: $(wc -l < "$EVIDENCE/provider_alibaba_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/provider_alibaba_verdict.txt"
else
  echo "FAIL provider_alibaba object-mode differential" | tee "$EVIDENCE/provider_alibaba_verdict.txt"
  head -60 "$EVIDENCE/provider_alibaba_diff.txt"
  exit 1
fi
step "done"
