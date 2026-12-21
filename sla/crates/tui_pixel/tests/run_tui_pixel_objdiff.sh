#!/usr/bin/env bash
# tui_pixel object-mode differential. The oracle drives the
# P2 face32 volume convergence: shared tp_push_*/
# h_push_* helpers at 1803 push sites; dump-sa
# 454314 -> 221619 lines (16944519 -> 8080402 B,
# -51.2%/-52.3%), fn-size over5000 8 -> 1 (tu_step
# 11756, imported tui crate), peak own
# tp_dialog_visible_options 12353 -> 4021. Oracle
# 3192 lines sha cc338937 double-run identical; JS
# node --jitless @--fn-size-error 15000 crashes
# after 334 lines both before/after, prefix
# byte-identical (4 pre-existing diff lines vs
# oracle prefix). ORACLE_ONLY/SKIP_NATIVE added;
# native pending bear SA rerun (WIP, not PASS).
# real lib/tui_pixel.ml (+ real tui_theme/tui_util/tui/fuzzy/
# qr/tui_graphics) against stub faces for the unported
# dependencies: notty_stub.ml (cell grid with the exact
# geometry/composition semantics the SLA TpImage models),
# tui_screens/tui_dialog/tui_dialogs/connect stub faces
# (verbatim extractions), image_resize_stub.ml (verbatim
# base64_decode/dimensions + scripted decode_rgba via
# $TP_DECODE_SCRIPT), message/session/notty_unix stubs for
# the real lib/tui.ml. The SLA harness mirrors the same
# scenarios with the host surface injected into TpHost
# (files, scripted decodes, protocol = blocks matching
# TERM=xterm). Native build-asm is pending bear SA release:
# this script is written and oracle/dump-sa verified, but the
# native leg has not been run (WIP, not PASS).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tui_pixel"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad3/tui_pixel}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
for f in tui_theme tui_util fuzzy_accents fuzzy tui tui_graphics qr tui_pixel; do
  cp "$REPO_ROOT/lib/$f.ml" "$WORK/"
done
cp "$CRATE/tests/notty_stub.ml" "$WORK/notty.ml"
cp "$CRATE/tests/tui_dialog_stub.ml" "$WORK/tui_dialog.ml"
cp "$CRATE/tests/tui_dialogs_stub.ml" "$WORK/tui_dialogs.ml"
cp "$CRATE/tests/tui_screens_stub.ml" "$WORK/tui_screens.ml"
cp "$CRATE/tests/connect_stub.ml" "$WORK/connect.ml"
cp "$CRATE/tests/image_resize_stub.ml" "$WORK/image_resize.ml"
cp "$CRATE/tests/message_stub.ml" "$WORK/message.ml"
cp "$CRATE/tests/session_stub.ml" "$WORK/session.ml"
cp "$CRATE/tests/notty_unix_stub.ml" "$WORK/notty_unix.ml"
cp "$CRATE/tests/tui_pixel_oracle.ml" "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cma \
  "$WORK/tui_theme.ml" "$WORK/tui_util.ml" "$WORK/notty.ml" \
  "$WORK/fuzzy_accents.ml" "$WORK/fuzzy.ml" "$WORK/message.ml" \
  "$WORK/session.ml" "$WORK/notty_unix.ml" "$WORK/tui.ml" \
  "$WORK/tui_dialog.ml" "$WORK/tui_dialogs.ml" \
  "$WORK/tui_screens.ml" "$WORK/connect.ml" \
  "$WORK/tui_graphics.ml" "$WORK/qr.ml" "$WORK/image_resize.ml" \
  "$WORK/tui_pixel.ml" "$WORK/oracle.ml" \
  > "$EVIDENCE/tui_pixel_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tui_pixel_oracle_build.log"; exit 1; }
rm -f "$WORK/decode_script.txt"
TZ=UTC TERM=xterm TP_DECODE_SCRIPT="$WORK/decode_script.txt" \
  timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tui_pixel_ocaml.txt" \
  2> "$EVIDENCE/tui_pixel_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/tui_pixel_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/tui_pixel_ocaml.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tui_pixel_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/tui_pixel_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tui_pixel_dump.err"; exit 1; }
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
# The merge SA emit is quadratic in function size and this unit
# is ~459k SA lines; a single build-asm exceeded 3600s wall
# under multi-worker CPU contention (batch AD wall, cf.
# aisdk_native). Split the dumped unit into 8 function chunks
# (consts renamed per chunk, cross-chunk calls as @extern) and
# batch-build them; semantics unchanged.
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
  2> "$EVIDENCE/tui_pixel_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tui_pixel_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/tui_pixel_sla.txt" 2> "$EVIDENCE/tui_pixel_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tui_pixel_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tui_pixel_sla.txt")"

if diff -u "$EVIDENCE/tui_pixel_ocaml.txt" "$EVIDENCE/tui_pixel_sla.txt" \
     > "$EVIDENCE/tui_pixel_diff.txt"; then
  echo "PASS tui_pixel object-mode differential: $(wc -l < "$EVIDENCE/tui_pixel_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/tui_pixel_verdict.txt"
else
  echo "FAIL tui_pixel object-mode differential" \
    | tee "$EVIDENCE/tui_pixel_verdict.txt"
  head -60 "$EVIDENCE/tui_pixel_diff.txt"
  exit 1
fi
step "done"
