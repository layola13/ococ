#!/usr/bin/env bash
# sqlite_store object-mode differential. The oracle drives
# the real lib/sqlite_store.ml + real lib/json.ml over stub
# dependency faces (message/session/session_store/fuzzy/
# message_json/credential/session_blob/session_asset/
# instructions/global_paths/sha256) and fake_sqlite3.py,
# a fake sqlite3 CLI logging every script byte-exact with
# scripted encoded-row/EOF responses; the SLA harness
# mirrors queue/clock/id scripts/virtual FS/stub scripts
# P2 face232 third convergence (scheme A, recon relay
# 83195, baseline relay 83208, probe relay 83216): local
# slim SqsValue/SqsField + local find/as_string/clone/
# render/write/escape + exact float bits chain (json
# crate faces renamed sqs_) replace JsonT/json_find_*/
# json_as_string/json_t_clone/jsonm_*/jsone_parse_
# number_bits, json @import deleted (no external SLA
# consumers; existing local parser sq_json_parse now
# produces SqsValue; SQL json_extract strings untouched);
# widened sq_json_to_string/find/field_str/as_string/
# as_int/msg_json_*/cred_* value threading to & in place
# (owned wrapper for temporaries); dump-sa 597639 ->
# 485567 lines (21779429 -> 17621178 B, -18.8%), probe
# 487945 (-18.4%), AGGCPY lines 76697 -> 62922,
# over5000 0 -> 0 peak jval_clone 3427 (import) ->
# sqs_clone_value 3427 no raise, oracle 821 sha
# 5d898ebb double-run identical, JS jitless 821/821
# 0 diff byte-identical to before; GAPS
# P2-sqlite_store-3; native pending xiaomao bear SA
# rerun after face231, WIP not PASS.
# into SqHost. P2 face18 volume convergence: shared
# sq_push_*/h_push_* helpers at 801 push sites (449 src
# + 352 harness, incl. Vec<Option<Str>> optstr);
# dump-sa 810033 -> 714595 lines (29831654 -> 26196883
# B, -11.8%/-12.2%), fn-size over5000 0 -> 0 peak
# sq_push_session 4189, no raise. Oracle 821 lines
# byte-identical x2 sha 5d898ebb. JS node --jitless at
# --fn-size-error 5000: 821/821 0 diff, byte-identical
# to the pre-change JS output. SqHost/SqStore were
# already by-reference (AD10); the remaining volume is
# SqSession value copies (~3400 SA lines per copy in
# SqSessionRes/SqSessionOptRes returns) - out-param
# conversion is the next lever if xiaomao wants deeper.
# P2 face153 second convergence: SqPackedMsg.json and
# SqSession.messages_rev store lossless packed text
# (sq_pk_value / sq_pk_packed codecs) instead of the
# recursive SqMsgJson enum / Vec<SqPackedMsg> by value;
# dump-sa 700810 -> 603413 lines (25674785 -> 21994508
# B, -13.9%/-14.3%), own sq+h 556898 -> 459501, peak
# sq_push_session 4189 -> jval_clone 3427 imported,
# over5000 0 -> 0. Oracle 821 sha 5d898ebb x2, JS
# jitless 821/821 0 diff byte-identical. GAPS
# P2-sqlite_store-2.
# ORACLE_ONLY=1 stops after the oracle leg;
# SKIP_NATIVE=1 stops after oracle + dump-sa + JS. Native
# leg written, pending bear SA rerun by xiaomao (WIP).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/sqlite_store"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face232-sqlite_store}"
# Tool locations are machine-specific: env override wins, the
# defaults probe the known layouts (tui_input lesson: do not
# hard-code one machine's toolchain/ocaml-sci paths).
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
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/sqlite_store.ml" "$WORK/"
for m in credential fuzzy global_paths instructions message_json \
         message session_asset session_blob session_store session \
         sha256; do
  cp "$CRATE/tests/${m}_stub.ml" "$WORK/${m}.ml"
done
cp "$CRATE/tests/sqlite_store_oracle.ml" "$WORK/"
cp "$CRATE/tests/fake_sqlite3.py" "$CRATE/tests/sha256_stub.ml" "$WORK/"
chmod +x "$WORK/fake_sqlite3.py"
timeout 180 "$OCAMLC" -thread -custom -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/fuzzy.ml" "$WORK/global_paths.ml" \
  "$WORK/message.ml" "$WORK/session_blob.ml" \
  "$WORK/session_asset.ml" "$WORK/session_store.ml" \
  "$WORK/session.ml" "$WORK/message_json.ml" \
  "$WORK/credential.ml" "$WORK/sha256_stub.ml" \
  "$WORK/instructions.ml" "$WORK/sqlite_store.ml" \
  "$WORK/sqlite_store_oracle.ml" \
  > "$EVIDENCE/sqlite_store_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/sqlite_store_oracle_build.log"; exit 1; }
# Fake sqlite3 CLI + queue/log in WORK; oracle root under
# /tmp/sq_oracle_root is reset by the oracle itself.
# Oracle cwd pinned to /tmp/sq_oracle_cwd, matching the
# harness SqHost.cwd injection (Sys.getcwd() fallback).
mkdir -p /tmp/sq_oracle_cwd
run_oracle() { # $1 = output, $2 = err log
  (cd /tmp/sq_oracle_cwd && SQ_FAKE_BIN="$WORK/fake_sqlite3.py" \
    SQ_FAKE_LOG="$WORK/sq_fake.log" \
    SQ_FAKE_QUEUE="$WORK/sq_fake.queue" \
    timeout 180 "$WORK/oracle") > "$1" 2> "$2"
}
run_oracle "$EVIDENCE/sqlite_store_ocaml.txt" \
  "$EVIDENCE/sqlite_store_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/sqlite_store_oracle_err.log"; exit 1; }
cp "$EVIDENCE/sqlite_store_ocaml.txt" "$EVIDENCE/sqlite_store_ocaml1.txt"
run_oracle "$EVIDENCE/sqlite_store_ocaml2.txt" \
  "$EVIDENCE/sqlite_store_oracle_err2.log" \
  || { echo "ORACLE RUN 2 FAILED"; tail -5 "$EVIDENCE/sqlite_store_oracle_err2.log"; exit 1; }
diff -q "$EVIDENCE/sqlite_store_ocaml1.txt" \
  "$EVIDENCE/sqlite_store_ocaml2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/sqlite_store_ocaml.txt") (byte-identical x2)"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
# Keep the dumped unit in
# EVIDENCE, not the mktemp dir (/tmp tmpfs is small).
timeout 180 "$TEST_SLA" --dump-sa "$CRATE/tests/sqlite_store_harness.sla" \
  > "$EVIDENCE/sqlite_store_unit.sa" 2> "$EVIDENCE/sqlite_store_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/sqlite_store_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/sqlite_store_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
# build-js at the fn-size 5000 guard (AD8 split round;
# no raise) and an unlimited stack on this unit size.
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error ${FN_SIZE:-5000} \
  build-js "$EVIDENCE/sqlite_store_unit.sa" \
  -o "$EVIDENCE/sqlite_store_harness.mjs") \
  2> "$EVIDENCE/sqlite_store_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/sqlite_store_buildjs.err"; exit 1; }
timeout 600 node --jitless --stack-size=8000 --max-old-space-size=3072 \
  "$EVIDENCE/sqlite_store_harness.mjs" \
  > "$EVIDENCE/sqlite_store_js.txt" \
  2> "$EVIDENCE/sqlite_store_js.err"
js_rc=$?
if [ "$js_rc" -ne 0 ]; then
  echo "WARNING node rc=$js_rc after printing $(wc -l < "$EVIDENCE/sqlite_store_js.txt") lines (exit OOM on this VM)"
fi
if diff -u "$EVIDENCE/sqlite_store_ocaml.txt" \
     "$EVIDENCE/sqlite_store_js.txt" \
     > "$EVIDENCE/sqlite_store_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/sqlite_store_js.txt") lines, 0 diff"
else
  echo "FAIL sqlite_store JS differential"
  head -60 "$EVIDENCE/sqlite_store_js_diff.txt"
  exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi

# ---- native leg: written, pending bear SA rerun (WIP) ----
# fn-size 5000 guard, no raise (AD8); SA must point at bear
# SA for the native leg.
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
python3 - "$EVIDENCE/sqlite_store_unit.sa" "$WORK/runtime.sa" <<'PYEOF'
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
  timeout 180 "$SA" --fn-size-error ${FN_SIZE:-5000} build-asm \
    "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" \
    2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object (8 chunks, jobs 4)"
# Split the dumped unit into 8 function chunks (consts
# renamed per chunk, cross-chunk calls as @extern) and
# batch-build them; semantics unchanged (pty precedent).
mkdir -p "$WORK/chunks" "$WORK/chunkout"
python3 - "$EVIDENCE/sqlite_store_unit.sa" "$WORK/chunks" 8 <<'PYEOF'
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
SA_NO_INLINE=1 timeout 3600 "$SA" --fn-size-error ${FN_SIZE:-5000} build-asm \
  "$WORK/chunks/chunk0.sa" "$WORK/chunks/chunk1.sa" \
  "$WORK/chunks/chunk2.sa" "$WORK/chunks/chunk3.sa" \
  "$WORK/chunks/chunk4.sa" "$WORK/chunks/chunk5.sa" \
  "$WORK/chunks/chunk6.sa" "$WORK/chunks/chunk7.sa" \
  --object --jobs 4 --out-dir "$WORK/chunkout" \
  2> "$EVIDENCE/sqlite_store_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/sqlite_store_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 180 "$WORK/unit.bin" \
  > "$EVIDENCE/sqlite_store_sla.txt" 2> "$EVIDENCE/sqlite_store_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/sqlite_store_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/sqlite_store_sla.txt")"

if diff -u "$EVIDENCE/sqlite_store_ocaml.txt" "$EVIDENCE/sqlite_store_sla.txt" \
     > "$EVIDENCE/sqlite_store_diff.txt"; then
  echo "PASS sqlite_store object-mode differential: $(wc -l < "$EVIDENCE/sqlite_store_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/sqlite_store_verdict.txt"
else
  echo "FAIL sqlite_store object-mode differential" \
    | tee "$EVIDENCE/sqlite_store_verdict.txt"
  head -60 "$EVIDENCE/sqlite_store_diff.txt"
  exit 1
fi
step "done"
