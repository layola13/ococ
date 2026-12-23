#!/usr/bin/env bash
# tui object-mode differential. The oracle drives the real
# lib/tui.ml with real lib/tui_theme.ml and lib/tui_util.ml;
# unported dependencies are face stubs (message_stub.ml,
# session_stub.ml, notty_unix_stub.ml). Host injection:
# HOME=/tmp/tui_home, a git tree under /tmp/tui_oracle_root
# built by the oracle and mirrored as TuFsEntry values in the
# harness, TUI_WINSIZE/COLUMNS/LINES env modes for
# terminal_size, an env -i nohome run, stdin lines for the
# run non-tty path, and a pty (80x24, scripted keys) for the
# run tty loop; the Random placeholder text in the tty
# transcript is normalized both sides. WIP: native build-asm
# rerun pending bear SA (execution risk not yet released);
# oracle + dump-sa are the local evidence.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tui"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad/tui}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci_local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/tui.ml" "$REPO_ROOT/lib/tui_theme.ml" \
   "$REPO_ROOT/lib/tui_util.ml" "$WORK/"
cp "$CRATE/tests/message_stub.ml" "$WORK/message.ml"
cp "$CRATE/tests/session_stub.ml" "$WORK/session.ml"
cp "$CRATE/tests/notty_unix_stub.ml" "$WORK/notty_unix.ml"
cp "$CRATE/tests/tui_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cma \
  "$WORK/message.ml" "$WORK/session.ml" "$WORK/tui_theme.ml" \
  "$WORK/tui_util.ml" "$WORK/notty_unix.ml" "$WORK/tui.ml" \
  "$WORK/tui_oracle.ml" \
  > "$EVIDENCE/tui_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tui_oracle_build.log"; exit 1; }
HOME=/tmp/tui_home timeout 120 "$OCAMLRUN" "$WORK/oracle" \
  > "$EVIDENCE/tui_ocaml.txt" 2> "$EVIDENCE/tui_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/tui_oracle_err.log"; exit 1; }
# terminal_size env modes, harness h_terminal_section order
HOME=/tmp/tui_home TUI_WINSIZE=100,40 timeout 120 "$OCAMLRUN" "$WORK/oracle" terminal \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" || exit 1
HOME=/tmp/tui_home TUI_WINSIZE=0,0 COLUMNS=90 LINES=30 timeout 120 "$OCAMLRUN" "$WORK/oracle" terminal \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" || exit 1
HOME=/tmp/tui_home TUI_WINSIZE=5000,2000 timeout 120 "$OCAMLRUN" "$WORK/oracle" terminal \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" || exit 1
HOME=/tmp/tui_home TUI_WINSIZE=-5,10 COLUMNS=abc LINES=0x10 timeout 120 "$OCAMLRUN" "$WORK/oracle" terminal \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" || exit 1
HOME=/tmp/tui_home COLUMNS=+42 LINES=' 12' timeout 120 "$OCAMLRUN" "$WORK/oracle" terminal \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" || exit 1
HOME=/tmp/tui_home COLUMNS=5000 LINES=-3 timeout 120 "$OCAMLRUN" "$WORK/oracle" terminal \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" || exit 1
HOME=/tmp/tui_home COLUMNS=1_0 LINES=2_4 timeout 120 "$OCAMLRUN" "$WORK/oracle" terminal \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" || exit 1
env -i OCAMLLIB="$OCAMLLIB" CAML_LD_LIBRARY_PATH="$CAML_LD_LIBRARY_PATH" \
  timeout 120 "$OCAMLRUN" "$WORK/oracle" terminal \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" || exit 1
env -i OCAMLLIB="$OCAMLLIB" CAML_LD_LIBRARY_PATH="$CAML_LD_LIBRARY_PATH" \
  timeout 120 "$OCAMLRUN" "$WORK/oracle" nohome \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" || exit 1
printf 'hello\r\n\n  spaced  \t\nlast-no-newline' \
  | HOME=/tmp/tui_home timeout 120 "$OCAMLRUN" "$WORK/oracle" runlines \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" || exit 1
timeout 120 python3 - "$OCAMLRUN" "$WORK/oracle" \
  >> "$EVIDENCE/tui_ocaml.txt" 2>> "$EVIDENCE/tui_oracle_err.log" <<'PYEOF' || exit 1
import os, pty, re, select, struct, fcntl, termios, sys, time
ocamlrun, oracle = sys.argv[1], sys.argv[2]
pid, fd = pty.fork()
if pid == 0:
    os.environ["HOME"] = "/tmp/tui_home"
    os.environ["COLUMNS"] = "80"
    os.environ["LINES"] = "24"
    os.execv(ocamlrun, [ocamlrun, oracle, "runtty"])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
out = b""
keys = b"hi\r!ls\x1b\x03"
sent = False
deadline = time.time() + 30
status = None
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.5)
    if fd in r:
        try:
            chunk = os.read(fd, 65536)
        except OSError:
            chunk = b""
        if chunk:
            out += chunk
            if not sent and b"[?1049h" in out:
                os.write(fd, keys)
                sent = True
    wpid, st = os.waitpid(pid, os.WNOHANG)
    if wpid == pid:
        status = st
        while True:
            r, _, _ = select.select([fd], [], [], 0.2)
            if fd not in r:
                break
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                chunk = b""
            if not chunk:
                break
            out += chunk
        break
if status is None:
    os.kill(pid, 9)
    print("runtty|TIMEOUT")
    sys.exit(1)
out = re.sub(rb'Ask anything\xe2\x80\xa6 "[^"]*"',
             b'Ask anything\xe2\x80\xa6 "X"', out)
def esc(b):
    return "".join(chr(c) if 32 <= c < 127 and c not in (92, 124)
                   else "\\x%02x" % c for c in b)
print("runtty|" + esc(out))
PYEOF
step "oracle lines: $(wc -l < "$EVIDENCE/tui_ocaml.txt")"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tui_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/tui_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tui_dump.err"; exit 1; }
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
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" \
    2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
# The dumped unit is ~147k SA lines; a single build-asm is
# superlinear in unit size, so split functions into ~20k-line
# chunks (cross-chunk calls become @extern) and build in
# parallel. WIP: this native leg has not been rerun yet
# (bear SA execution risk not released); expect the 120s
# build-asm cap to need the chunked path.
step "split unit.sa into chunks"
python3 - "$WORK/unit.sa" "$WORK/chunks" 20000 <<'PYEOF'
import re, sys, os
src = open(sys.argv[1]).read().split("\n")
starts = [i for i, l in enumerate(src)
          if re.match(r"^@[a-z_][a-z0-9_]*\(", l) and not l.startswith("@extern")]
head = "\n".join(src[:starts[0]])
fns = []
for idx, st in enumerate(starts):
    e = starts[idx + 1] if idx + 1 < len(starts) else len(src)
    name = re.match(r"^@([a-z0-9_]+)\(", src[st]).group(1)
    sig = src[st].rstrip()
    assert sig.endswith(":"), sig
    fns.append((name, sig[:-1], "\n".join(src[st:e])))
groups, cur, cur_lines = [], [], 0
for fn in fns:
    n = fn[2].count("\n") + 1
    if cur and cur_lines + n > int(sys.argv[3]):
        groups.append(cur); cur, cur_lines = [], 0
    cur.append(fn); cur_lines += n
if cur: groups.append(cur)
os.makedirs(sys.argv[2], exist_ok=True)
for gi, g in enumerate(groups):
    mine = {f[0] for f in g}
    externs = [f"@extern {f[1][1:]}" for f in fns
               if f[0] not in mine and f[0] != "main"]
    body = "\n".join([head] + externs + [f[2] for f in g])
    open(f"{sys.argv[2]}/part{gi}.sa", "w").write(body)
print(f"{len(groups)} chunks")
PYEOF
step "build-asm --object chunks"
timeout 120 "$SA" build-asm "$WORK"/chunks/part*.sa --object --jobs 4 \
  --out-dir "$WORK/chunkout" 2> "$EVIDENCE/tui_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tui_build.err"; exit 1; }
OBJS=""
for s in "$WORK"/chunkout/*.s; do
  o="${s%.s}.o"
  as -o "$o" "$s" || { echo "AS FAILED $s"; exit 1; }
  OBJS="$OBJS $o"
done
ld -o "$WORK/unit.bin" $OBJS "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/tui_sla.txt" 2> "$EVIDENCE/tui_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tui_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tui_sla.txt")"

if diff -u "$EVIDENCE/tui_ocaml.txt" "$EVIDENCE/tui_sla.txt" > "$EVIDENCE/tui_diff.txt"; then
  echo "PASS tui object-mode differential: $(wc -l < "$EVIDENCE/tui_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/tui_verdict.txt"
else
  echo "FAIL tui object-mode differential" | tee "$EVIDENCE/tui_verdict.txt"
  head -60 "$EVIDENCE/tui_diff.txt"
  exit 1
fi
step "done"
