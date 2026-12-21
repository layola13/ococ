#!/usr/bin/env bash
# tui_notty object-mode differential. The oracle drives the
# P2 face59 volume convergence: shared tn_push_*/
# h_push_* helpers at 524 push sites + tn_step_app
# by-reference in place + tn_event_of_csi tail
# split; dump-sa 253725 -> 138073 lines (9322396 ->
# 4989865 B, -45.6%/-46.5%), fn-size over5000 7 -> 1
# (tu_step 11756 imported tui; own peak
# tn_kitty_key_event 4907, was tn_step_app 12989).
# Oracle 893 lines sha 43994bd6 double-run
# identical; JS node --jitless PREFIX 193/893
# byte-identical both before/after (pre-existing
# crash). SKIP_NATIVE added; native pending bear
# SA rerun (WIP, not PASS).
# real lib/tui_notty.ml with real lib/tui.ml,
# lib/tui_theme.ml, lib/tui_util.ml and real Notty
# (toolchain); unported dependencies are stub faces
# (message_stub.ml / session_stub.ml from the tui crate,
# tui_themes_stub.ml verbatim ansi_to_rgba,
# tui_dialog_stub.ml scripted face, notty_unix_stub.ml
# scripted Term, term_restore_stubs.c scripted C
# externals). Host injection: env set per scenario with
# Unix.putenv, stdout captured to a file for write paths,
# HOME=/tmp/tn_home, stdin pipe for reader/runlines modes,
# a pty for the run tty loop + termios restore, and the
# TN_RESTORE_LOG file for the C externals. The SLA harness
# mirrors the same state into TnHost. Native build-asm is
# pending bear SA release: this script is written and
# oracle/dump-sa verified, but the native leg has not been
# run (WIP, not PASS). ORACLE_ONLY=1 runs just the oracle
# leg (893 lines) and stops before dump-sa/native. The
# OCaml toolchain + notty/uutf native archives are probed
# across the known runner layouts (see discovery below);
# OCAMLOPT/OCAMLLIB/NOTTY_DIR/UUTF_DIR override.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tui_notty"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad3/tui_notty}"
# Toolchain discovery (portable across runners). This is the
# only AD3 crate whose oracle links the real Notty native
# archives, so it cannot assume one machine's layout:
#  - explicit OCAMLOPT / OCAMLLIB / NOTTY_DIR / UUTF_DIR win;
#  - OCAMLOPT is derived from OCAMLC when the runner only
#    exports the bytecode compiler (the other crates' knob);
#  - otherwise probe the known prefixes in order, accepting
#    ocamlopt.opt or ocamlopt and both library layouts
#    (<prefix>/lib/ocaml/notty, toolchain tarball style, and
#    <prefix>/lib/notty, opam switch style). A candidate is
#    usable only if notty.cmxa and uutf.cmxa are present.
# uucp is NOT required: notty.cmxa vendors Notty_uucp and
# nothing here links uucp.cmxa, so its -I is added only
# when the directory exists.
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
find_pkg_dir() { # $1=pkg $2=archive; echoes dir or nothing
  local pkg="$1" arc="$2" base
  for base in ${OCAMLLIB:+"$OCAMLLIB" "$(dirname "$OCAMLLIB")"} \
      "$HOME/workspace/toolchain/root/usr/lib/ocaml" \
      "$HOME/workspace/toolchain/root/usr/lib" \
      "$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml" \
      "$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib" \
      "$HOME/workspace/lion-relay/opam-root/lion-4.14.1/lib/ocaml" \
      "$HOME/workspace/lion-relay/opam-root/lion-4.14.1/lib"; do
    if [ -f "$base/$pkg/$arc" ]; then echo "$base/$pkg"; return 0; fi
  done
  return 1
}
if [ -z "${OCAMLOPT:-}" ] && [ -n "${OCAMLC:-}" ]; then
  ocamlc_dir="$(dirname "$OCAMLC")"
  for cand in "$ocamlc_dir/ocamlopt.opt" "$ocamlc_dir/ocamlopt"; do
    if [ -x "$cand" ]; then OCAMLOPT="$cand"; break; fi
  done
fi
if [ -z "${OCAMLOPT:-}" ]; then
  for prefix in "$HOME/workspace/toolchain/root/usr" \
      "$HOME/workspace/toolchain-ocaml-4.14.1/root/usr" \
      "$HOME/workspace/lion-relay/opam-root/lion-4.14.1"; do
    for cand in "$prefix/bin/ocamlopt.opt" "$prefix/bin/ocamlopt"; do
      if [ -x "$cand" ]; then OCAMLOPT="$cand"; break 2; fi
    done
  done
fi
if [ -z "${OCAMLOPT:-}" ]; then
  OCAMLOPT="$(command -v ocamlopt.opt || command -v ocamlopt || true)"
fi
if [ -z "${OCAMLLIB:-}" ] && [ -n "${OCAMLOPT:-}" ]; then
  # stdlib sits at <prefix>/lib/ocaml for every layout above
  cand_lib="$(dirname "$(dirname "$OCAMLOPT")")/lib/ocaml"
  if [ -f "$cand_lib/unix.cmxa" ]; then OCAMLLIB="$cand_lib"; fi
fi
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
NOTTY_DIR="${NOTTY_DIR:-$(find_pkg_dir notty notty.cmxa || true)}"
UUTF_DIR="${UUTF_DIR:-$(find_pkg_dir uutf uutf.cmxa || true)}"
UUCP_DIR="${UUCP_DIR:-$(find_pkg_dir uucp uucp.cmxa || true)}"
if [ -z "${OCAMLOPT:-}" ] || [ ! -x "$OCAMLOPT" ] \
   || [ -z "$NOTTY_DIR" ] || [ -z "$UUTF_DIR" ]; then
  echo "ORACLE TOOLCHAIN NOT FOUND" >&2
  echo "  OCAMLOPT=${OCAMLOPT:-<unset>} OCAMLLIB=$OCAMLLIB" >&2
  echo "  NOTTY_DIR=${NOTTY_DIR:-<not found>} UUTF_DIR=${UUTF_DIR:-<not found>}" >&2
  echo "  probed: ~/workspace/toolchain, ~/workspace/toolchain-ocaml-4.14.1," >&2
  echo "          ~/workspace/lion-relay/opam-root/lion-4.14.1, PATH" >&2
  echo "  set OCAMLOPT/OCAMLLIB (and NOTTY_DIR/UUTF_DIR if the" >&2
  echo "  notty/uutf native archives live elsewhere) and rerun" >&2
  exit 1
fi
UUCP_I=()
if [ -n "$UUCP_DIR" ]; then UUCP_I=(-I "$UUCP_DIR"); fi
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci_local}"
export TN_RESTORE_LOG="$EVIDENCE/tui_notty_restore_log.txt"
mkdir -p "$EVIDENCE" /tmp/tn_home/proj
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/tui.ml" "$REPO_ROOT/lib/tui_theme.ml" \
   "$REPO_ROOT/lib/tui_util.ml" "$REPO_ROOT/lib/tui_notty.ml" "$WORK/"
cp "$CRATE/tests/message_stub.ml" "$WORK/message.ml"
cp "$CRATE/tests/session_stub.ml" "$WORK/session.ml"
cp "$CRATE/tests/tui_themes_stub.ml" "$WORK/tui_themes.ml"
cp "$CRATE/tests/tui_dialog_stub.ml" "$WORK/tui_dialog.ml"
cp "$CRATE/tests/notty_unix_stub.ml" "$WORK/notty_unix.ml"
cp "$CRATE/tests/term_restore_stubs.c" "$WORK/"
cp "$CRATE/tests/tui_notty_oracle.ml" "$WORK/"
step "oracle toolchain: $OCAMLOPT OCAMLLIB=$OCAMLLIB notty=$NOTTY_DIR uutf=$UUTF_DIR"
timeout 120 "$OCAMLOPT" -I "$WORK" -I "$NOTTY_DIR" \
  -I "$UUTF_DIR" "${UUCP_I[@]}" -o "$WORK/oracle" \
  unix.cmxa uutf.cmxa notty.cmxa \
  "$WORK/message.ml" "$WORK/session.ml" "$WORK/tui_theme.ml" \
  "$WORK/tui_util.ml" "$WORK/notty_unix.ml" "$WORK/tui.ml" \
  "$WORK/tui_themes.ml" "$WORK/tui_dialog.ml" \
  "$WORK/term_restore_stubs.c" "$WORK/tui_notty.ml" \
  "$WORK/tui_notty_oracle.ml" \
  > "$EVIDENCE/tui_notty_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tui_notty_oracle_build.log"; exit 1; }
timeout 120 "$WORK/oracle" > "$EVIDENCE/tui_notty_ocaml.txt" \
  2> "$EVIDENCE/tui_notty_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/tui_notty_oracle_err.log"; exit 1; }
step "oracle main lines: $(wc -l < "$EVIDENCE/tui_notty_ocaml.txt")"
( sleep 1; printf 'a\033[98;5u' ) \
  | timeout 120 "$WORK/oracle" reader \
  >> "$EVIDENCE/tui_notty_ocaml.txt" \
  2>> "$EVIDENCE/tui_notty_oracle_err.log" || exit 1
printf 'hello\r\n\n  spaced  \t\nlast-no-newline' \
  | timeout 120 "$WORK/oracle" runlines \
  >> "$EVIDENCE/tui_notty_ocaml.txt" \
  2>> "$EVIDENCE/tui_notty_oracle_err.log" || exit 1
printf '' | timeout 120 "$WORK/oracle" runlines \
  >> "$EVIDENCE/tui_notty_ocaml.txt" \
  2>> "$EVIDENCE/tui_notty_oracle_err.log" || exit 1
timeout 120 python3 - "$WORK/oracle" \
  >> "$EVIDENCE/tui_notty_ocaml.txt" \
  2>> "$EVIDENCE/tui_notty_oracle_err.log" <<'PYEOF' || exit 1
import os, pty, select, struct, fcntl, termios, sys, time
oracle = sys.argv[1]
pid, fd = pty.fork()
if pid == 0:
    os.execv(oracle, [oracle, "pty"])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 12, 40, 0, 0))
out = b""
deadline = time.time() + 30
status = None
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.5)
    if fd in r:
        try:
            chunk = os.read(fd, 65536)
        except OSError:
            chunk = b""
        out += chunk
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
    print("pty|TIMEOUT")
    sys.exit(1)
sys.stdout.buffer.write(out.replace(b"\r\n", b"\n"))
PYEOF
timeout 120 "$WORK/oracle" atexit > "$WORK/atexit_stdout.txt" \
  2>> "$EVIDENCE/tui_notty_oracle_err.log" || exit 1
python3 - "$WORK/atexit_stdout.txt" \
  >> "$EVIDENCE/tui_notty_ocaml.txt" <<'PYEOF'
import sys
data = open(sys.argv[1], "rb").read()
def esc(bs):
    out = []
    for c in bs:
        if c == 34: out.append('\\"')
        elif c == 92: out.append('\\\\')
        elif c == 10: out.append('\\n')
        elif c == 13: out.append('\\r')
        elif c == 9: out.append('\\t')
        elif 32 <= c <= 126: out.append(chr(c))
        else: out.append('\\x%02x' % c)
    return ''.join(out)
print("atexit_stdout [%s]" % esc(data))
PYEOF
TN_RESTORE_FAIL=both timeout 120 "$WORK/oracle" restorefail \
  >> "$EVIDENCE/tui_notty_ocaml.txt" \
  2>> "$EVIDENCE/tui_notty_oracle_err.log" || exit 1
step "oracle lines: $(wc -l < "$EVIDENCE/tui_notty_ocaml.txt")"
if [ "${ORACLE_ONLY:-}" = "1" ]; then
  echo "ORACLE_ONLY: oracle leg done, native leg skipped (pending bear SA)"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tui_notty_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/tui_notty_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tui_notty_dump.err"; exit 1; }
step "unit.sa lines: $(wc -l < "$WORK/unit.sa")"
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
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
step "build-asm --object (8 chunks, jobs 4)"
mkdir -p "$WORK/chunks" "$WORK/chunkout"
python3 - "$WORK/unit.sa" "$WORK/chunks" 8 <<'PYEOF'
import re, sys, os
src_path, outdir, nchunks = sys.argv[1], sys.argv[2], int(sys.argv[3])
lines = open(src_path).read().splitlines()
consts, externs, funcs = [], [], []
cur = None
for line in lines:
    if line.startswith('@const '):
        consts.append(line); cur = None
    elif line.startswith('@extern '):
        externs.append(line); cur = None
    elif line.startswith('@') and '(' in line:
        name = line[1:line.index('(')]
        cur = [name, line, [line]]
        funcs.append(cur)
    elif cur is not None:
        cur[2].append(line)
chunks = [[] for _ in range(nchunks)]
sizes = [0]*nchunks
for f in sorted(funcs, key=lambda f: -len(f[2])):
    i = min(range(nchunks), key=lambda k: sizes[k])
    chunks[i].append(f); sizes[i] += len(f[2])
all_names = {f[0]: f[1] for f in funcs}
os.makedirs(outdir, exist_ok=True)
for ci, chunk in enumerate(chunks):
    local = {f[0] for f in chunk}
    out = ['// generated by ocaml-sci sla frontend unit 7 (sla -> sa)']
    for c in consts:
        out.append(re.sub(r'SLA_STR_(\d+)', r'SLA_STR_C%d_\1' % ci, c))
    out.append('')
    out.extend(externs)
    for name, sig in all_names.items():
        if name not in local:
            ext = '@extern ' + sig[1:]
            if ext.endswith(':'): ext = ext[:-1]
            out.append(ext)
    for name, sig, body in chunk:
        for line in body:
            out.append(re.sub(r'SLA_STR_(\d+)', r'SLA_STR_C%d_\1' % ci, line))
    open(os.path.join(outdir, 'chunk%d.sa' % ci), 'w').write('\n'.join(out)+'\n')
PYEOF
SA_NO_INLINE=1 timeout 3600 "$SA" build-asm \
  "$WORK/chunks/chunk0.sa" "$WORK/chunks/chunk1.sa" \
  "$WORK/chunks/chunk2.sa" "$WORK/chunks/chunk3.sa" \
  "$WORK/chunks/chunk4.sa" "$WORK/chunks/chunk5.sa" \
  "$WORK/chunks/chunk6.sa" "$WORK/chunks/chunk7.sa" \
  --object --jobs 4 --out-dir "$WORK/chunkout" \
  2> "$EVIDENCE/tui_notty_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tui_notty_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/tui_notty_sla.txt" 2> "$EVIDENCE/tui_notty_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tui_notty_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tui_notty_sla.txt")"

if diff -u "$EVIDENCE/tui_notty_ocaml.txt" "$EVIDENCE/tui_notty_sla.txt" \
     > "$EVIDENCE/tui_notty_diff.txt"; then
  echo "PASS tui_notty object-mode differential: $(wc -l < "$EVIDENCE/tui_notty_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/tui_notty_verdict.txt"
else
  echo "FAIL tui_notty object-mode differential" \
    | tee "$EVIDENCE/tui_notty_verdict.txt"
  head -60 "$EVIDENCE/tui_notty_diff.txt"
  exit 1
fi
step "done"
