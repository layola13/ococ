#!/bin/bash
# shell_registry differential runner: SLA harness vs OCaml oracle
# (real lib/json.ml + lib/message.ml + lib/which_util.ml +
# lib/shell_select.ml + Pty face lib/pty.ml:35,59-92 + Tool_bash
# face lib/tool_bash.ml:300-301,699-739 + lib/shell_registry.ml).
set -u
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
EVIDENCE="${EVIDENCE:-/tmp}"
TEST_SLA="$HOME/workspace/goals/goal/hidden_files/ocaml-sci-sla-59527-s4b3clean/_build/default/test/test_sla.exe"
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export LD_LIBRARY_PATH="$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
OCAMLRUN="$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlrun"
WORK="$(mktemp -d /tmp/shell_registry_diff.XXXXXX)"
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

# SLA side
native_run "$ROOT/sla/crates/shell_registry/tests/shell_registry_harness.sla" "$EVIDENCE/shell_registry_sla_raw.txt" "$EVIDENCE/shell_registry_sla_stderr.txt"
cat "$EVIDENCE/shell_registry_sla_raw.txt" > "$EVIDENCE/shell_registry_sla.txt"

# OCaml oracle side
cp "$ROOT/lib/json.ml" "$WORK/json.ml"
cp "$ROOT/lib/message.ml" "$WORK/message.ml"
cp "$ROOT/lib/which_util.ml" "$WORK/which_util.ml"
cp "$ROOT/lib/shell_select.ml" "$WORK/shell_select.ml"
{ sed -n '35p' "$ROOT/lib/pty.ml"; sed -n '59,85p' "$ROOT/lib/pty.ml"; } > "$WORK/pty.ml"
{ sed -n '300,301p' "$ROOT/lib/tool_bash.ml"; sed -n '699,738p' "$ROOT/lib/tool_bash.ml"; } > "$WORK/tool_bash.ml"
cp "$ROOT/lib/shell_registry.ml" "$WORK/shell_registry.ml"
cp "$ROOT/sla/crates/shell_registry/tests/shell_registry_oracle.ml" "$WORK/oracle.ml"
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
"$WORK/oracle" > "$EVIDENCE/shell_registry_ocaml.txt" 2> "$EVIDENCE/shell_registry_ocaml_stderr.txt"

if [ ! -s "$EVIDENCE/shell_registry_sla.txt" ] || [ ! -s "$EVIDENCE/shell_registry_ocaml.txt" ]; then
  echo "shell_registry differential: FAIL (empty side output)"
  grep -v 'fn-size-guard' "$EVIDENCE/shell_registry_sla_stderr.txt" | head -10
  cat "$EVIDENCE/shell_registry_ocaml_stderr.txt" | head -10
  exit 1
fi
if diff -u "$EVIDENCE/shell_registry_ocaml.txt" "$EVIDENCE/shell_registry_sla.txt" > "$EVIDENCE/shell_registry_diff.txt"; then
  N=$(wc -l < "$EVIDENCE/shell_registry_ocaml.txt")
  echo "shell_registry differential: PASS ($N canonical lines, 0 diff)"
else
  echo "shell_registry differential: FAIL"
  head -80 "$EVIDENCE/shell_registry_diff.txt"
  exit 1
fi
