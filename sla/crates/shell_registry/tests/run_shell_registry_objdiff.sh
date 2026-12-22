#!/usr/bin/env bash
# shell_registry object-mode differential: OCaml oracle vs SLA port compiled
# P2 face174 second convergence: SrRegistry by
# &SrRegistry in-place, Sr*Result carriers drop reg,
# harness &Hs single holder, field builders &Vec
# in place, dead sr_clone_json deleted; dump-sa
# 383325 -> 163690 lines (14035356 -> 5793638 B,
# -57.3%/-58.7%), AGGCPY 29810 -> 17892, fn-size
# over5000 0 -> 0 peak jval_clone 3427 (import),
# no raise. Oracle 245 sha 0a1c0603 double-run;
# JS jitless 245/245 0 diff byte-identical.
# P2 face36 volume convergence: shared sr_push_*/
# h_push_* helpers at 78 push sites; dump-sa 416389
# -> 395126 lines (15272893 -> 14477304 B,
# -5.1%/-5.2%), fn-size over5000 0 -> 0 peak
# jsonm_object_fields 3445. Oracle 245 lines sha
# 0a1c0603 double-run identical; JS node --jitless
# 245/245 0 diff byte-identical to before. Runner
# paths modernized + ORACLE_ONLY/SKIP_NATIVE;
# native pending bear SA rerun (WIP, not PASS).
# natively (dump-sa -> bear build-asm --object + runtime -> ld -> run).
# Seconds-level route; every step capped at 120s. Native run uses an
# unlimited stack (recursive-descent frames are aggregate-heavy).
# Exit 0 iff the two canonical outputs are identical.
# Env: OCAMLC, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/shell_registry"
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
# OCaml oracle side
cp "$REPO_ROOT/lib/json.ml" "$WORK/json.ml"
cp "$REPO_ROOT/lib/message.ml" "$WORK/message.ml"
cp "$REPO_ROOT/lib/which_util.ml" "$WORK/which_util.ml"
cp "$REPO_ROOT/lib/shell_select.ml" "$WORK/shell_select.ml"
{ sed -n '35p' "$REPO_ROOT/lib/pty.ml"; sed -n '59,85p' "$REPO_ROOT/lib/pty.ml"; } > "$WORK/pty.ml"
{ sed -n '300,301p' "$REPO_ROOT/lib/tool_bash.ml"; sed -n '699,738p' "$REPO_ROOT/lib/tool_bash.ml"; } > "$WORK/tool_bash.ml"
cp "$REPO_ROOT/lib/shell_registry.ml" "$WORK/shell_registry.ml"
cp "$REPO_ROOT/sla/crates/shell_registry/tests/shell_registry_oracle.ml" "$WORK/oracle.ml"
# shell_select's uname_field external (lib/pty_stubs.c:240) needs a
# C primitive at bytecode link time; provide the same uname(2) face.
cat > "$WORK/uname_stub.c" << 'CEOF'
#include <caml/mlvalues.h>
#include <caml/memory.h>
#include <caml/alloc.h>
#include <sys/utsname.h>
CAMLprim value ocaml_uname_field(value which) {
  CAMLparam1(which);
  struct utsname uts;
  const char *field = "";
  if (uname(&uts) == 0) {
    switch (Int_val(which)) {
    case 0: field = uts.sysname; break;
    case 1: field = uts.machine; break;
    case 2: field = uts.release; break;
    default: break;
    }
  }
  CAMLreturn(caml_copy_string(field));
}
CEOF
(cd "$WORK" && "$OCAMLC" -custom -thread -o oracle unix.cma threads.cma json.ml message.ml which_util.ml shell_select.ml pty.ml tool_bash.ml shell_registry.ml oracle.ml uname_stub.c) \
  > "$EVIDENCE/shell_registry_oracle_build.log" 2>&1
if [ ! -x "$WORK/oracle" ]; then
  echo "shell_registry differential: ORACLE BUILD FAILED"
  tail -20 "$EVIDENCE/shell_registry_oracle_build.log"
  exit 1
fi
"$WORK/oracle" > "$EVIDENCE/shell_registry_ocaml.txt" 2> "$EVIDENCE/shell_registry_ocaml_stderr.txt" \
  || { echo "ORACLE RUN FAILED"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/shell_registry_ocaml.txt")"
if [ ! -s "$EVIDENCE/shell_registry_ocaml.txt" ]; then echo "ORACLE EMPTY"; exit 1; fi

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa harness"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/shell_registry_harness.sla" > "$WORK/shell_registry.sa" 2> "$EVIDENCE/shell_registry_dump.err" \
  || { echo "DUMP FAILED"; grep -v fn-size-guard "$EVIDENCE/shell_registry_dump.err" | head -5; exit 1; }

if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
python3 - "$WORK/shell_registry.sa" "$WORK/shell_registry_runtime.sa" <<'PYEOF'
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
rkey=$(sha256sum "$WORK/shell_registry_runtime.sa" | cut -c1-16)h2g
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/shell_registry_runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi

step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/shell_registry.sa" --object -o "$WORK/shell_registry.s" 2> "$EVIDENCE/shell_registry_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/shell_registry_build.err"; exit 1; }
as -o "$WORK/shell_registry.o" "$WORK/shell_registry.s" && ld -o "$WORK/shell_registry.bin" "$WORK/shell_registry.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }

step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/shell_registry.bin" > "$EVIDENCE/shell_registry_sla.txt" 2> "$EVIDENCE/shell_registry_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/shell_registry_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/shell_registry_sla.txt")"
if [ ! -s "$EVIDENCE/shell_registry_sla.txt" ]; then echo "SLA OUTPUT EMPTY"; exit 1; fi

if diff -u "$EVIDENCE/shell_registry_ocaml.txt" "$EVIDENCE/shell_registry_sla.txt" > "$EVIDENCE/shell_registry_diff.txt"; then
  echo "PASS shell_registry object-mode differential: $(wc -l < "$EVIDENCE/shell_registry_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/shell_registry_verdict.txt"
else
  echo "FAIL shell_registry object-mode differential" | tee "$EVIDENCE/shell_registry_verdict.txt"
  head -40 "$EVIDENCE/shell_registry_diff.txt"
  exit 1
fi
step "done"
