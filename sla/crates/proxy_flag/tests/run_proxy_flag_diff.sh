#!/usr/bin/env bash
# proxy_flag whole+object differential.
#
# Oracle: lib/proxy_flag.ml + lib/json.ml +
# lib/global_paths.ml extracted verbatim from git
# e5af7620 (181 baseline), compiled with
# tests/proxy_flag_oracle.ml (ocamlopt, OCaml 4.14.1)
# against a Pty stub that is the real external (C stub
# calling libc unsetenv; its isatty override is driven
# by PXF_FAKE_TTY for the interactive arms, stdin is a
# piped line queue so tcgetattr fails as on the SLA
# side), run TWICE on fresh identical fixture trees,
# byte-identical required. The fixture puts fake
# sing-box scripts (listen/exit/sleep) on the fixture
# PATH; env mutation, files, listening sockets and
# prompts run for real, stderr merged into stdout.
# SLA: tests/proxy_flag_harness.sla mirrors the oracle
# rows with the same scripts injected into PxfHost;
# dump-sa -> bear build-asm whole route and --object +
# runtime route, each on its own fresh fixture tree.
# fn-size peak < 5000 and SA_HEAP_BYTES=1900000000 on
# every route. All credential-shaped values are fake.
#
# Env overrides: TEST_SLA, SA, OCAMLOPT, EVIDENCE, SA_STD_PATH.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/proxy_flag"
SIBLING="$(dirname "$REPO_ROOT")"
TEST_SLA="${TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$SIBLING/bear-sa/_build/default/bin/main.exe}"
OCAMLOPT="${OCAMLOPT:-$(command -v ocamlopt || true)}"
if [ -z "$OCAMLOPT" ] && [ -x "$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt" ]; then
  OCAMLOPT="$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt"
  export OCAMLLIB="${OCAMLLIB:-$SIBLING/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
  export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
fi
EVIDENCE="${EVIDENCE:-$SIBLING/ae11-evidence-s14-3-proxy_flag}"
REV="${REV:-e5af76204ac321e545ba905b472d30f57ea6de2b}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then
  export SA_STD_PATH="$SIBLING/sci-std"
fi
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAIL proxy_flag differential: $1" | tee "$EVIDENCE/verdict.txt"; exit 1; }

# ---- fixture builder (fake sing-box scripts) ----
cat > "$WORK/fixture.py" <<'PYEOF'
import os, stat, sys

LISTEN = """#!/usr/bin/env python3
import json, os, socket, sys, time
config = sys.argv[sys.argv.index("-c") + 1]
with open(config + ".argv", "w") as f:
    f.write(" ".join(sys.argv) + "\\n")
with open(config + ".pid", "w") as f:
    f.write(str(os.getpid()))
with open(config) as f:
    cfg = json.load(f)
port = cfg["inbounds"][0]["listen_port"]
sock = socket.socket()
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind(("127.0.0.1", port))
sock.listen(5)
while True:
    time.sleep(60)
"""

EXIT = """#!/usr/bin/env python3
import os, sys
config = sys.argv[sys.argv.index("-c") + 1]
with open(config + ".argv", "w") as f:
    f.write(" ".join(sys.argv) + "\\n")
with open(config + ".pid", "w") as f:
    f.write(str(os.getpid()))
sys.exit(3)
"""

SLEEP = """#!/usr/bin/env python3
import os, sys, time
config = sys.argv[sys.argv.index("-c") + 1]
with open(config + ".argv", "w") as f:
    f.write(" ".join(sys.argv) + "\\n")
with open(config + ".pid", "w") as f:
    f.write(str(os.getpid()))
time.sleep(30)
"""

def build(root):
    os.makedirs(f"{root}/bin", exist_ok=True)
    os.makedirs(f"{root}/altbin", exist_ok=True)
    os.makedirs(f"{root}/home", exist_ok=True)
    for name, script, mode in (
        ("sing-box", LISTEN, 0o755),
        ("sing-box-exit", EXIT, 0o755),
        ("sing-box-sleep", SLEEP, 0o755),
        ("sing-box-noexec", LISTEN, 0o644),
    ):
        path = f"{root}/bin/{name}"
        with open(path, "w") as f:
            f.write(script)
        os.chmod(path, mode)

build(sys.argv[1])
PYEOF

# stdin line queue shared by oracle and harness
cat > "$WORK/stdin.txt" <<'EOF'
2

9
 1 
  vless://fake  

vless://11111111-2222-3333-4444-555555555555@node.example.com:443?security=tls&sni=sni.example.com#fake
hello



trojan://fake-trojan-pass@tr.example.com:443?sni=tr.example.com
1
2
trojan://fake-trojan-pass@tr.example.com:443?sni=tr.example.com

2


EOF

# free ports + machine flags shared by oracle and harness
read -r PXF_PORT PXF_PORT2 PXF_PASSWD_HOME PXF_USR_LOCAL_SINGBOX PXF_USR_SINGBOX PXF_ETC_SINGBOX <<EOF2
$(python3 - <<'PYEOF'
import os, pwd, socket
ports = []
socks = []
for _ in range(2):
    sock = socket.socket()
    sock.bind(("127.0.0.1", 0))
    ports.append(sock.getsockname()[1])
    socks.append(sock)
for sock in socks:
    sock.close()
print(ports[0], ports[1], pwd.getpwuid(os.getuid()).pw_dir,
      1 if os.access("/usr/local/bin/sing-box", os.X_OK) else 0,
      1 if os.access("/usr/bin/sing-box", os.X_OK) else 0,
      1 if os.path.exists("/etc/sing-box/config.json") else 0)
PYEOF
)
EOF2
export PXF_PORT PXF_PORT2 PXF_PASSWD_HOME PXF_USR_LOCAL_SINGBOX PXF_USR_SINGBOX PXF_ETC_SINGBOX

run_case() { # $1=fixture root  $2=output file  rest=command
  local root="$1" out="$2"; shift 2
  python3 "$WORK/fixture.py" "$root" || fail "fixture build $root"
  (cd "$root" && env -i PATH="$root/bin:/usr/bin:/bin" TZ=Asia/Shanghai \
     HOME="$root/home" FIXDIR="$root" \
     PXF_PORT="$PXF_PORT" PXF_PORT2="$PXF_PORT2" \
     PXF_PASSWD_HOME="$PXF_PASSWD_HOME" \
     PXF_USR_LOCAL_SINGBOX="$PXF_USR_LOCAL_SINGBOX" \
     PXF_USR_SINGBOX="$PXF_USR_SINGBOX" \
     PXF_ETC_SINGBOX="$PXF_ETC_SINGBOX" \
     timeout 120 "$@" < "$WORK/stdin.txt") > "$out" 2>&1 \
    || { tail -5 "$out"; fail "run $out"; }
  # raw stderr carries the fixture path; normalize it
  # the way the drivers normalize their labeled lines
  sed -i "s|$root|FIX|g" "$out"
}

# ---- oracle: verbatim extract, compile, double run ----
step "extract oracle @${REV:0:8}"
git -C "$REPO_ROOT" show "$REV:lib/json.ml" > "$WORK/json.ml" \
  || fail "git extract json"
git -C "$REPO_ROOT" show "$REV:lib/global_paths.ml" > "$WORK/global_paths.ml" \
  || fail "git extract global_paths"
git -C "$REPO_ROOT" show "$REV:lib/proxy_flag.ml" > "$WORK/proxy_flag.ml" \
  || fail "git extract proxy_flag"
cp "$CRATE/tests/proxy_flag_oracle.ml" "$WORK/"
cat > "$WORK/pty.ml" <<'MLEOF'
(* Oracle stub: Pty.unsetenv is the real external from
   lib/pty.ml (C stub calling libc unsetenv). *)
external unsetenv : string -> unit = "ocaml_unsetenv"
MLEOF
cat > "$WORK/pty_stubs.c" <<'CEOF'
#include <stdlib.h>
#include <caml/mlvalues.h>
#include <caml/memory.h>

CAMLprim value ocaml_unsetenv(value name) {
  CAMLparam1(name);
  unsetenv(String_val(name));
  CAMLreturn(Val_unit);
}

/* Interactive-arm script: PXF_FAKE_TTY=1 makes
   Unix.isatty true while stdin stays a piped line
   queue (tcgetattr still fails, as modeled). */
int isatty(int fd) {
  const char *v = getenv("PXF_FAKE_TTY");
  (void)fd;
  return (v != NULL && v[0] == '1') ? 1 : 0;
}
CEOF
step "build oracle"
timeout 300 "$OCAMLOPT" -thread -I "$WORK" -o "$WORK/oracle" unix.cmxa threads.cmxa \
  "$WORK/json.ml" "$WORK/global_paths.ml" "$WORK/pty.ml" \
  "$WORK/proxy_flag.ml" "$WORK/proxy_flag_oracle.ml" \
  "$WORK/pty_stubs.c" \
  > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { tail -20 "$EVIDENCE/oracle_build.log"; fail "oracle build"; }
run_case "$WORK/fix-oracle1" "$EVIDENCE/oracle_run1.txt" "$WORK/oracle"
run_case "$WORK/fix-oracle2" "$EVIDENCE/oracle_run2.txt" "$WORK/oracle"
cmp -s "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle_run2.txt" \
  || fail "oracle double-run not byte-identical"
step "oracle lines: $(wc -l < "$EVIDENCE/oracle_run1.txt") (double-run identical)"

# ---- SLA harness: dump-sa + fn-size peak ----
step "dump-sa"
(cd "$REPO_ROOT" && timeout 300 "$TEST_SLA" --dump-sa \
  "$CRATE/tests/proxy_flag_harness.sla") > "$WORK/unit.sa" \
  2> "$EVIDENCE/dump.err" \
  || { tail -5 "$EVIDENCE/dump.err"; fail "dump-sa"; }
python3 - "$WORK/unit.sa" "$EVIDENCE/fn_size.txt" <<'PYEOF' \
  || fail "fn-size peak >= 5000"
import re, sys
peak, peak_fn, cur, cnt = 0, "", None, 0
for line in open(sys.argv[1]).read().splitlines():
    mm = re.match(r"@([A-Za-z_][\w]*)\(", line)
    if mm and line.rstrip().endswith(":"):
        if cur is not None and cnt > peak:
            peak, peak_fn = cnt, cur
        cur, cnt = mm.group(1), 0
    elif cur is not None and line.strip():
        cnt += 1
if cur is not None and cnt > peak:
    peak, peak_fn = cnt, cur
open(sys.argv[2], "w").write(f"fn-size peak {peak} ({peak_fn})\n")
print(f"fn-size peak {peak} ({peak_fn})")
sys.exit(0 if peak < 5000 else 1)
PYEOF

heap_patch() {
  python3 - "$1" <<'PYEOF'
import re, sys
s = open(sys.argv[1]).read()
s = re.sub(r"SA_HEAP_BYTES,\s*\d+", "SA_HEAP_BYTES, 1900000000", s)
open(sys.argv[1], "w").write(s)
PYEOF
}

run_sla() { # $1=bin $2=out $3=fixture root
  run_case "$3" "$2" "$1"
}

# ---- whole route ----
step "build-asm whole"
timeout 300 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit.s" \
  > "$EVIDENCE/build_whole.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_whole.log"; fail "build whole"; }
heap_patch "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" \
  || fail "link whole"
run_sla "$WORK/unit.bin" "$EVIDENCE/sla_whole.txt" "$WORK/fix-sla-whole"

# ---- object route ----
step "build-asm object"
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
sig = "i64"
for line in lines:
    mm = re.match(r"@(?:fn )?main\(\) -> (\S+?):?$", line)
    if mm:
        sig = mm.group(1)
externs, seen = [], set()
for line in lines:
    if line.startswith("@extern "):
        name = line.split("(")[0]
        if name not in seen:
            seen.add(name)
            externs.append(line)
open(sys.argv[2], "w").write(
    "// generated: runtime externs + main real signature\n"
    f"@extern main() -> {sig}\n" + "\n".join(externs) + "\n")
PYEOF
timeout 300 "$SA" build-asm --fn-size-error 20000 "$WORK/runtime.sa" \
  --runtime -o "$WORK/runtime.s" > "$EVIDENCE/build_runtime.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_runtime.log"; fail "build runtime"; }
heap_patch "$WORK/runtime.s"
as -o "$WORK/runtime.o" "$WORK/runtime.s" || fail "as runtime"
timeout 300 "$SA" build-asm --fn-size-error 20000 "$WORK/unit.sa" \
  --object -o "$WORK/unit_object.s" > "$EVIDENCE/build_object.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_object.log"; fail "build object"; }
heap_patch "$WORK/unit_object.s"
as -o "$WORK/unit_object.o" "$WORK/unit_object.s" \
  && ld -o "$WORK/unit_object.bin" "$WORK/unit_object.o" "$WORK/runtime.o" \
  || fail "link object"
run_sla "$WORK/unit_object.bin" "$EVIDENCE/sla_object.txt" "$WORK/fix-sla-object"

# ---- verdict ----
ok=1
for side in sla_whole sla_object; do
  if ! diff -u "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/$side.txt" \
       > "$EVIDENCE/diff_$side.txt"; then
    ok=0
    echo "MISMATCH $side:"; head -60 "$EVIDENCE/diff_$side.txt"
  fi
done
lines=$(wc -l < "$EVIDENCE/oracle_run1.txt")
if [ "$ok" = 1 ]; then
  echo "PASS proxy_flag whole+object differential: $lines lines, 0 diff, $(cat "$EVIDENCE/fn_size.txt" | tr -d '\n'), heap SA_HEAP_BYTES=1900000000" \
    | tee "$EVIDENCE/verdict.txt"
else
  fail "output mismatch (see diff_*.txt)"
fi
step "done"
