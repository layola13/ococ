#!/bin/bash
# S8 reader differential test (batch 2): synthetic fixtures
# only. (1) The OCaml duck generates the fixtures (import;
# byte-crafted torn/invalid/corrupt variants derive from
# that synthetic file), (2) the same command / serve
# transcript runs on the OCaml oracle and the Rattle
# reader, exit code + stdout + stderr compared byte for
# byte, (3) checks counted and printed. Documented gaps
# (journal replay) are asserted as classified refusals,
# never compared as equal. The wider harness with info
# cross-checks is test/diff_harness.sh.
set -u
cd "$(dirname "$0")/.."
DUCK_OCAML="${DUCK_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_main.exe}"
READER_OCAML="${READER_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_reader_main.exe}"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CHECKS=0
fail() { echo "FAIL: $*" >&2; exit 1; }

# Build reader.rt as its own crate against the precompiled
# std (.rti roots only, same shape as rattle/build.sh; never
# pass std source roots).
"$RATTLE" build --crate-name duck_reader --output "$TMP/duck-reader-rattle" \
  --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  duck_reader=src/reader.rt,core,std 2>/dev/null \
  || fail "rattle build of src/reader.rt"
R="$TMP/duck-reader-rattle"

# Run one case on oracle and rattle; rc/stdout/stderr must
# match byte for byte. timeout guards the FIFO case.
both() {
  desc="$1"; shift
  timeout 5 "$READER_OCAML" "$@" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
  timeout 5 "$R" "$@" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
  [ "$orc" = "$rrc" ] || fail "$desc: rc oracle=$orc rattle=$rrc"
  cmp -s "$TMP/o.out" "$TMP/r.out" || fail "$desc: stdout differs"
  cmp -s "$TMP/o.err" "$TMP/r.err" || fail "$desc: stderr differs"
  CHECKS=$((CHECKS + 1))
  echo "ok $CHECKS - $desc"
}

# ---- synthetic fixture: OCaml creates, both readers count ----
cat > "$TMP/synth.dump" <<'EOF'
BEGIN TRANSACTION;
CREATE TABLE "alpha" ("id","name");
INSERT INTO "alpha" VALUES (0,'n0');
INSERT INTO "alpha" VALUES (1,'n1');
INSERT INTO "alpha" VALUES (2,'n2');
INSERT INTO "alpha" VALUES (3,'n3');
INSERT INTO "alpha" VALUES (4,'n4');
CREATE TABLE "beta" ("k","v");
INSERT INTO "beta" VALUES ('k0',0);
INSERT INTO "beta" VALUES ('k1',10);
INSERT INTO "beta" VALUES ('k2',20);
COMMIT;
EOF
"$DUCK_OCAML" import "$TMP/synth.dump" "$TMP/synth.duck" >/dev/null \
  || fail "oracle import"
"$DUCK_OCAML" integrity-check "$TMP/synth.duck" | grep -qx ok \
  || fail "oracle integrity-check"
DUMP="$("$DUCK_OCAML" dump "$TMP/synth.duck")"
[ "$(echo "$DUMP" | grep -c 'INSERT INTO "alpha"')" = 5 ] || fail "dump alpha count"
[ "$(echo "$DUMP" | grep -c 'INSERT INTO "beta"')" = 3 ] || fail "dump beta count"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - synthetic fixture + dump counts (alpha 5, beta 3)"
both "open synth counts" open "$TMP/synth.duck"
grep -qx "$(printf 'alpha\t5')" "$TMP/r.out" || fail "open alpha row count"
grep -qx "$(printf 'beta\t3')" "$TMP/r.out" || fail "open beta row count"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - open counts alpha=5 beta=3"

# ---- argument parsing (exact arity shapes) ----
both "help --help" --help
both "help -h" -h
both "help help" help
both "no args" 
both "unknown command" bogus
both "open extra arg" open "$TMP/synth.duck" extra
both "open missing arg" open
both "get short" get "$TMP/synth.duck" alpha id
both "get extra arg" get "$TMP/synth.duck" alpha id 1 extra
both "list extra arg" list "$TMP/synth.duck" alpha extra
both "serve short" serve "$TMP/synth.duck"
both "help extra arg" --help extra
LONG_SOCK="$(printf 'x%.0s' $(seq 1 101))"
both "serve socket path too long" serve "$TMP/synth.duck" "$LONG_SOCK"

# ---- read-only open judgement (format classification) ----
printf 'DUCKDB8\nxyz' > "$TMP/sealed.duck"
printf 'DUCKDB9\nxyz' > "$TMP/future.duck"
printf 'DUCKDB7' > "$TMP/nonl.duck"
printf 'DUCKDB' > "$TMP/short.duck"
printf 'NOPE....' > "$TMP/bad.duck"
: > "$TMP/empty.duck"
mkdir "$TMP/dir.duck"
mkfifo "$TMP/fifo.duck"
both "open sealed DUCKDB8 refused unsupported" open "$TMP/sealed.duck"
both "open future DUCKDB9 refused unsupported" open "$TMP/future.duck"
both "open DUCKDB7 without newline unsupported" open "$TMP/nonl.duck"
both "open short DUCKDB unsupported" open "$TMP/short.duck"
both "open bad magic corrupt" open "$TMP/bad.duck"
both "open zero-byte corrupt" open "$TMP/empty.duck"
both "open directory io refusal" open "$TMP/dir.duck"
both "open fifo io refusal (no block)" open "$TMP/fifo.duck"
both "open missing is empty" open "$TMP/missing.duck"
[ ! -e "$TMP/missing.duck" ] || fail "missing file was created"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - missing file not created"
both "get missing no such table" get "$TMP/missing.duck" alpha id 1
both "list missing no such table" list "$TMP/missing.duck" alpha
both "get sealed refused" get "$TMP/sealed.duck" alpha id 1
both "list sealed refused" list "$TMP/sealed.duck" alpha
both "serve sealed refused before bind" serve "$TMP/sealed.duck" "$TMP/s.sock"
[ ! -e "$TMP/s.sock" ] || fail "socket created for sealed serve"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - no socket left by refused serve"

# ---- batch 2: snapshot row decode parity (get/list) ----
both "list alpha rows" list "$TMP/synth.duck" alpha
both "list beta rows" list "$TMP/synth.duck" beta
both "get alpha id text-vs-int miss" get "$TMP/synth.duck" alpha id 1
both "get alpha name hit" get "$TMP/synth.duck" alpha name n2
both "get alpha name miss silent" get "$TMP/synth.duck" alpha name nope
both "get beta k hit" get "$TMP/synth.duck" beta k k1
both "get no such table" get "$TMP/synth.duck" bogus x y
both "get no such column" get "$TMP/synth.duck" alpha bogus x
both "list no such table" list "$TMP/synth.duck" bogus

# Bigger synthetic fixture: nulls, int extremes, duplicate
# keys, empty table, long text (compact tag 9), 300 rows
# (serve stream chunks 128+128+44).
python3 - "$TMP" <<'PYEOF'
import sys
tmp = sys.argv[1]
lines = ["BEGIN TRANSACTION;",
  'CREATE TABLE "alpha" ("id","name","note");',
  "INSERT INTO \"alpha\" VALUES (0,'n0',NULL);",
  "INSERT INTO \"alpha\" VALUES (9223372036854775807,'max','m');",
  "INSERT INTO \"alpha\" VALUES (-9223372036854775808,'min','m');",
  "INSERT INTO \"alpha\" VALUES (7,'dup','first');",
  "INSERT INTO \"alpha\" VALUES (8,'dup','second');",
  'CREATE TABLE "empty_t" ("a","b");',
  'CREATE TABLE "long_t" ("k","body");',
  "INSERT INTO \"long_t\" VALUES ('a','" + "x" * 300 + "');",
  "INSERT INTO \"long_t\" VALUES ('b','" + "y" * 1000 + "');",
  'CREATE TABLE "big" ("id","name");']
for i in range(300):
    lines.append(f"INSERT INTO \"big\" VALUES ({i},'row{i}');")
lines.append("COMMIT;")
open(tmp + "/big.dump", "w").write("\n".join(lines) + "\n")
open(tmp + "/v2.dump", "w").write(
  "BEGIN TRANSACTION;\n"
  'CREATE TABLE "alpha" ("id","name","note");\n'
  "INSERT INTO \"alpha\" VALUES (42,'v2','reloaded');\n"
  "COMMIT;\n")
PYEOF
"$DUCK_OCAML" import "$TMP/big.dump" "$TMP/big.duck" >/dev/null \
  || fail "oracle import big"
"$DUCK_OCAML" import "$TMP/v2.dump" "$TMP/v2.duck" >/dev/null \
  || fail "oracle import v2"
both "open big counts" open "$TMP/big.duck"
both "list big alpha extremes/dup/null" list "$TMP/big.duck" alpha
both "list empty_t" list "$TMP/big.duck" empty_t
both "list long_t" list "$TMP/big.duck" long_t
both "list big 300 rows" list "$TMP/big.duck" big
both "get dup both rows" get "$TMP/big.duck" alpha name dup
both "get big row299" get "$TMP/big.duck" big name row299

# Byte-crafted variants: torn tail drops, complete-invalid
# tail refuses with journal offset, corrupt segment is lazy
# (open counts ok, list refuses), pending journal is a gap.
python3 - "$TMP" <<'PYEOF'
import struct, sys
tmp = sys.argv[1]
def lane64(data):
    P = 0x100000001b3; M = (1 << 64) - 1
    h = [0xcbf29ce484222325, 0x9e3779b97f4a7c15,
         0xc2b2ae3d27d4eb4f, 0x165667b19e3779f9]
    i, n = 0, len(data)
    while i + 32 <= n:
        for lane in range(4):
            w = int.from_bytes(data[i+8*lane:i+8*lane+8], 'little')
            h[lane] = ((h[lane] ^ w) * P) & M
        i += 32
    while i + 8 <= n:
        w = int.from_bytes(data[i:i+8], 'little')
        h[0] = ((h[0] ^ w) * P) & M; i += 8
    while i < n:
        h[0] = ((h[0] ^ data[i]) * P) & M; i += 1
    x = ((h[0] ^ h[1]) * P) & M; x = ((x ^ h[2]) * P) & M
    x = ((x ^ h[3]) * P) & M
    return x ^ n
def frame(payload):
    return (struct.pack('>I', len(payload)) + payload
            + struct.pack('>Q', lane64(payload)))
d = open(tmp + "/synth.duck", 'rb').read()
w = lambda name, data: open(tmp + "/" + name, 'wb').write(data)
w("torn.duck", d + b'\x00\x00\x00')
w("torn2.duck", d + struct.pack('>I', 100) + b'abc')
w("invlen.duck", d + struct.pack('>I', 0) + b'12345678')
w("invsum.duck", d + struct.pack('>I', 3) + b'abc' + b'\x00' * 8)
w("pending.duck", d + frame(b'Zbogus'))
hlen = struct.unpack('>I', d[8:12])[0]
dirpos = 8 + 4 + hlen + 8
dlen = struct.unpack('>I', d[dirpos:dirpos+4])[0]
dp = d[dirpos+4:dirpos+4+dlen]
i = 1 + 8 + 4
def getstr(i):
    n = struct.unpack('>I', dp[i:i+4])[0]; return i + 4 + n
i = getstr(i)
nc = struct.unpack('>I', dp[i:i+4])[0]; i += 4
for _ in range(nc):
    i = getstr(i)
i += 8
segoff = struct.unpack('>Q', dp[i:i+8])[0]
bad = bytearray(d); bad[segoff + 10] ^= 0xff
w("corruptseg.duck", bytes(bad))
PYEOF
both "open torn tail dropped" open "$TMP/torn.duck"
both "list torn tail dropped" list "$TMP/torn.duck" alpha
both "open torn partial payload" open "$TMP/torn2.duck"
both "open invalid tail len" open "$TMP/invlen.duck"
both "open invalid tail checksum" open "$TMP/invsum.duck"
both "open corrupt segment lazy counts" open "$TMP/corruptseg.duck"
both "list corrupt segment" list "$TMP/corruptseg.duck" alpha
both "list intact beta beside corrupt alpha" list "$TMP/corruptseg.duck" beta

# ---- batch 2: serve transcript parity ----
cat > "$TMP/serve_probe.py" <<'PYEOF'
import socket, struct, subprocess, sys, time, os, shutil
exe, db, sock = sys.argv[1], sys.argv[2], sys.argv[3]
replace = sys.argv[4] if len(sys.argv) > 4 else None
env = dict(os.environ, OPENCODE_DUCK_READER_IDLE_MS='0')
p = subprocess.Popen([exe, 'serve', db, sock], env=env,
                     stdout=subprocess.PIPE, stderr=subprocess.PIPE)
def connect():
    for _ in range(200):
        if os.path.exists(sock):
            break
        if p.poll() is not None:
            break
        time.sleep(0.01)
    s = socket.socket(socket.AF_UNIX); s.settimeout(10); s.connect(sock)
    return s
s = connect()
def send(fields):
    payload = b''.join(struct.pack('>I', len(f.encode())) + f.encode()
                       for f in fields)
    s.sendall(struct.pack('>I', len(payload)) + payload)
def recv():
    hdr = b''
    while len(hdr) < 4:
        chunk = s.recv(4 - len(hdr))
        if not chunk:
            raise EOFError
        hdr += chunk
    n = struct.unpack('>I', hdr)[0]; data = b''
    while len(data) < n:
        chunk = s.recv(n - len(data))
        if not chunk:
            raise EOFError
        data += chunk
    out = []; i = 0
    while i < n:
        ln = struct.unpack('>I', data[i:i+4])[0]
        out.append(data[i+4:i+4+ln].decode()); i += 4 + ln
    return out
reqs = [['1','ping'],['2','hello','1'],['3','ping'],['4','identify'],
        ['5','stats'],['6','row_get','alpha','1','name','Tdup'],
        ['7','row_get','alpha','1','id','I7'],
        ['8','row_get','alpha','1','note','N'],
        ['9','row_get','alpha','2','name','Tdup'],
        ['10','row_list','alpha'],['11','row_list','empty_t'],
        ['12','row_list_stream','big'],['13','bogus'],
        ['14','hello','1']]
for req in reqs:
    send(req)
    while True:
        frame = recv()
        if len(frame) > 1 and frame[1] == 'chunk':
            print(req[0], req[1], '-> chunk rows', frame[2],
                  'cells', len(frame) - 4,
                  'first', frame[4], 'last', frame[-1])
            continue
        print(req[0], req[1], '->', frame)
        break
send(['99']); print('99 malformed ->', recv())
if replace:
    shutil.copyfile(replace, db)
    send(['20','reload']); print('20 reload ->', recv())
    send(['21','stats']); print('21 stats ->', recv())
    send(['22','row_list','alpha']); print('22 row_list ->', recv())
send(['23','close']); print('23 close ->', recv())
s.close()
s = connect()
send(['24','hello','1']); print('24 hello2 ->', recv())
send(['25','shutdown']); print('25 shutdown ->', recv())
s.close()
print('proc rc', p.wait(timeout=10), 'sock exists', os.path.exists(sock))
PYEOF
serve_both() {
  desc="$1"; fixture="$2"; replace="${3:-}"
  cp "$fixture" "$TMP/serve.duck"
  timeout 30 python3 "$TMP/serve_probe.py" "$READER_OCAML" \
    "$TMP/serve.duck" "$TMP/serve.sock" $replace \
    > "$TMP/o.transcript" 2>&1 || fail "$desc: oracle probe"
  cp "$fixture" "$TMP/serve.duck"
  timeout 30 python3 "$TMP/serve_probe.py" "$R" \
    "$TMP/serve.duck" "$TMP/serve.sock" $replace \
    > "$TMP/r.transcript" 2>&1 || fail "$desc: rattle probe"
  cmp -s "$TMP/o.transcript" "$TMP/r.transcript" \
    || { diff "$TMP/o.transcript" "$TMP/r.transcript" >&2; fail "$desc: transcript differs"; }
  CHECKS=$((CHECKS + 1))
  echo "ok $CHECKS - $desc ($(wc -l < "$TMP/r.transcript") transcript lines)"
}
serve_both "serve transcript big (stream 128+128+44)" "$TMP/big.duck"
serve_both "serve transcript reload to v2" "$TMP/big.duck" "$TMP/v2.duck"
touch "$TMP/plain.sock"
both "serve stale plain file refused" serve "$TMP/synth.duck" "$TMP/plain.sock"
both "serve bind missing dir fatal rc2" serve "$TMP/synth.duck" "$TMP/nodir/s.sock"
for exe in "$READER_OCAML" "$R"; do
  OPENCODE_DUCK_READER_IDLE_MS=300 timeout 10 "$exe" \
    serve "$TMP/synth.duck" "$TMP/idle.sock" >/dev/null 2>&1
  [ $? = 0 ] || fail "idle serve rc ($exe)"
  [ ! -e "$TMP/idle.sock" ] || fail "idle socket left ($exe)"
done
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - idle expiry rc0 socket unlinked (both)"

# ---- documented batch-2 gaps (honest refusal) ----
# Journal replay is S1: a checksummed pending frame loads
# its directory but observable reads refuse unsupported.
gap() {
  desc="$1"; shift
  timeout 10 "$R" "$@" >"$TMP/g.out" 2>"$TMP/g.err"; grc=$?
  [ "$grc" = 1 ] || fail "$desc: gap rc=$grc"
  grep -q "duck-reader: unsupported: read-only reader: .* not yet ported in S8 batch 2" \
    "$TMP/g.err" || fail "$desc: gap message"
  CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - gap: $desc"
}
gap "open pending journal" open "$TMP/pending.duck"
gap "list pending journal" list "$TMP/pending.duck" alpha
gap "get pending journal" get "$TMP/pending.duck" alpha name n1

echo "test_s8_reader: ok ($CHECKS checks)"
