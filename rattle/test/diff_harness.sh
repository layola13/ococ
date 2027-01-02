#!/bin/bash
# S8 differential harness (batch 2): synthetic fixtures only.
# Shape: (1) the OCaml duck generates every fixture (import
# from a synthetic dump; byte-crafted variants are derived
# from that synthetic file in python, lane64 included),
# (2) the same command / serve transcript runs on the OCaml
# oracle and the Rattle reader, exit code + stdout + stderr
# compared byte for byte, (3) the integrated duck-rattle
# `info` counts are cross-checked against reader/oracle
# open counts, (4) documented gaps (journal replay, schema
# migration) are asserted as classified refusals, never
# compared as equal. Summary counts print at the end:
# equal / gap / info / total. Build passes .rti roots only.
set -u
cd "$(dirname "$0")/.."
DUCK_OCAML="${DUCK_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_main.exe}"
READER_OCAML="${READER_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_reader_main.exe}"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
EQUAL=0; GAP=0; INFO=0
fail() { echo "FAIL: $*" >&2; exit 1; }

build_crate() { # name root output
  "$RATTLE" build --crate-name "$1" --output "$3" --unproved \
    --library-crates core,os,global,access,alloc,heap,std \
    core="$P/core.rti" \
    os="$P/os.rti,core" \
    global="$P/global.rti,core" \
    access="$P/access.rti,core,os" \
    alloc="$P/alloc.rti,core,global" \
    heap="$P/heap.rti,core,access,os" \
    std="$P/std.rti,core,access,alloc,global,heap,os" \
    "$1=$2,core,std" 2>/dev/null || fail "rattle build of $2"
}
build_crate duck_reader src/reader.rt "$TMP/duck-reader-rattle"
R="$TMP/duck-reader-rattle"
build_crate duck_rattle src/main.rt "$TMP/duck-rattle"
INFO_BIN="$TMP/duck-rattle"
echo "built: reader + integrated info (precompiled std .rti only)"

both() {
  desc="$1"; shift
  timeout 10 "$READER_OCAML" "$@" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
  timeout 10 "$R" "$@" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
  [ "$orc" = "$rrc" ] || fail "$desc: rc oracle=$orc rattle=$rrc"
  cmp -s "$TMP/o.out" "$TMP/r.out" || fail "$desc: stdout differs"
  cmp -s "$TMP/o.err" "$TMP/r.err" || fail "$desc: stderr differs"
  EQUAL=$((EQUAL + 1)); echo "ok equal $EQUAL - $desc (rc=$orc)"
}

# Documented gap: rattle refuses classified unsupported
# batch 2; the oracle result is reported, not compared.
gap() {
  desc="$1"; shift
  timeout 10 "$R" "$@" >"$TMP/g.out" 2>"$TMP/g.err"; grc=$?
  [ "$grc" = 1 ] || fail "$desc: gap rc=$grc"
  grep -q "duck-reader: unsupported: read-only reader: .* not yet ported in S8 batch 2" \
    "$TMP/g.err" || fail "$desc: gap message: $(cat "$TMP/g.err")"
  GAP=$((GAP + 1)); echo "ok gap $GAP - $desc"
}

# ---- synthetic fixtures: OCaml import generates ----
python3 - "$TMP" <<'PYEOF'
import sys
tmp = sys.argv[1]
long300 = "x" * 300
long1000 = "y" * 1000
lines = ["BEGIN TRANSACTION;",
  'CREATE TABLE "alpha" ("id","name","note");',
  "INSERT INTO \"alpha\" VALUES (0,'n0',NULL);",
  "INSERT INTO \"alpha\" VALUES (1,'n1','x');",
  "INSERT INTO \"alpha\" VALUES (-5,'neg','');",
  "INSERT INTO \"alpha\" VALUES (9223372036854775807,'max','m');",
  "INSERT INTO \"alpha\" VALUES (-9223372036854775808,'min','m');",
  "INSERT INTO \"alpha\" VALUES (7,'dup','first');",
  "INSERT INTO \"alpha\" VALUES (8,'dup','second');",
  'CREATE TABLE "beta" ("k","v");',
  "INSERT INTO \"beta\" VALUES ('k0',0);",
  "INSERT INTO \"beta\" VALUES ('k1',10);",
  "INSERT INTO \"beta\" VALUES ('k2',20);",
  'CREATE TABLE "empty_t" ("a","b");',
  'CREATE TABLE "long_t" ("k","body");',
  f"INSERT INTO \"long_t\" VALUES ('a','{long300}');",
  f"INSERT INTO \"long_t\" VALUES ('b','{long1000}');",
  'CREATE TABLE "big" ("id","name");']
for i in range(300):
    lines.append(f"INSERT INTO \"big\" VALUES ({i},'row{i}');")
lines.append("COMMIT;")
open(tmp + "/synth.dump", "w").write("\n".join(lines) + "\n")
open(tmp + "/v2.dump", "w").write(
  "BEGIN TRANSACTION;\n"
  'CREATE TABLE "alpha" ("id","name","note");\n'
  "INSERT INTO \"alpha\" VALUES (42,'v2','reloaded');\n"
  'CREATE TABLE "gamma" ("g");\n'
  "INSERT INTO \"gamma\" VALUES ('g0');\n"
  "COMMIT;\n")
PYEOF
"$DUCK_OCAML" import "$TMP/synth.dump" "$TMP/synth.duck" >/dev/null \
  || fail "oracle import synth"
"$DUCK_OCAML" import "$TMP/v2.dump" "$TMP/v2.duck" >/dev/null \
  || fail "oracle import v2"
"$DUCK_OCAML" integrity-check "$TMP/synth.duck" | grep -qx ok \
  || fail "oracle integrity-check synth"
DUMP="$("$DUCK_OCAML" dump "$TMP/synth.duck")"
for spec in 'alpha 7' 'beta 3' 'long_t 2' 'big 300'; do
  set -- $spec
  n="$(echo "$DUMP" | grep -c "INSERT INTO \"$1\"")"
  [ "$n" = "$2" ] || fail "dump $1 count $n != $2"
done
EQUAL=$((EQUAL + 1))
echo "ok equal $EQUAL - synthetic fixture dump counts (alpha 7, beta 3, long_t 2, big 300, empty_t 0)"

# Byte-crafted variants of the synthetic file (torn tail,
# complete-invalid tail, pending journal frame, corrupt
# segment/directory, schema versions). lane64 mirrors
# duck_db.ml so crafted frames checksum exactly.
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
assert d[:8] == b'DUCKDB7\n'
w = lambda name, data: open(tmp + "/" + name, 'wb').write(data)
w("torn.duck", d + b'\x00\x00\x00')                       # short header
w("torn2.duck", d + struct.pack('>I', 100) + b'abc')     # partial payload
w("invlen.duck", d + struct.pack('>I', 0) + b'12345678') # len out of range
w("invsum.duck", d + struct.pack('>I', 3) + b'abc' + b'\x00' * 8)
w("pending.duck", d + frame(b'Zbogus'))                  # valid frame, bogus op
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
bad = bytearray(d); bad[dirpos + 10] ^= 0xff
w("corruptdir.duck", bytes(bad))
for ver, name in ((99, "schema99.duck"), (0, "schema0.duck")):
    bad = bytearray(d); bad[8 + 4 + 4] = ver
    payload = bytes(bad[12:12+hlen])
    bad[12+hlen:12+hlen+8] = struct.pack('>Q', lane64(payload))
    w(name, bytes(bad))
PYEOF

# ---- one-shot parity on the synthetic snapshot ----
both "open synth counts" open "$TMP/synth.duck"
both "list alpha (null/int extremes/dup)" list "$TMP/synth.duck" alpha
both "list beta" list "$TMP/synth.duck" beta
both "list empty_t" list "$TMP/synth.duck" empty_t
both "list long_t (300/1000-byte text)" list "$TMP/synth.duck" long_t
both "list big 300 rows" list "$TMP/synth.duck" big
both "get alpha name=n1" get "$TMP/synth.duck" alpha name n1
both "get alpha name=dup (both rows)" get "$TMP/synth.duck" alpha name dup
both "get alpha note=m" get "$TMP/synth.duck" alpha note m
both "get alpha name=missing (silent rc1)" get "$TMP/synth.duck" alpha name nope
both "get alpha id=1 text-vs-int miss" get "$TMP/synth.duck" alpha id 1
both "get big name=row299" get "$TMP/synth.duck" big name row299
both "get no such table" get "$TMP/synth.duck" bogus x y
both "get no such column" get "$TMP/synth.duck" alpha bogus x
both "list no such table" list "$TMP/synth.duck" bogus
both "open missing is empty" open "$TMP/missing.duck"
both "get missing no such table" get "$TMP/missing.duck" alpha id 1
both "list missing no such table" list "$TMP/missing.duck" alpha
[ ! -e "$TMP/missing.duck" ] || fail "missing file was created"
EQUAL=$((EQUAL + 1)); echo "ok equal $EQUAL - missing file not created"

# ---- journal tail / corruption / schema judgement ----
both "open torn tail dropped" open "$TMP/torn.duck"
both "list torn tail dropped" list "$TMP/torn.duck" alpha
both "open torn partial payload dropped" open "$TMP/torn2.duck"
both "list torn partial payload dropped" list "$TMP/torn2.duck" beta
both "open invalid tail len" open "$TMP/invlen.duck"
both "open invalid tail checksum" open "$TMP/invsum.duck"
both "list invalid tail checksum" list "$TMP/invsum.duck" alpha
both "open corrupt segment (lazy: counts ok)" open "$TMP/corruptseg.duck"
both "list corrupt segment checksum" list "$TMP/corruptseg.duck" alpha
both "get corrupt segment checksum" get "$TMP/corruptseg.duck" alpha name n1
both "list intact table beside corrupt segment" list "$TMP/corruptseg.duck" beta
both "open corrupt directory" open "$TMP/corruptdir.duck"
both "open schema 99 unsupported" open "$TMP/schema99.duck"
gap "open pending journal (replay is S1)" open "$TMP/pending.duck"
gap "list pending journal" list "$TMP/pending.duck" alpha
# Schema 0: the oracle migrates its copy in place (writes);
# the rattle reader refuses and must not touch its copy.
cp "$TMP/schema0.duck" "$TMP/schema0-oracle.duck"
cp "$TMP/schema0.duck" "$TMP/schema0-rattle.duck"
timeout 10 "$READER_OCAML" open "$TMP/schema0-oracle.duck" >/dev/null 2>&1 \
  || fail "oracle schema0 migrate open"
gap "open schema 0 migration" open "$TMP/schema0-rattle.duck"
cmp -s "$TMP/schema0.duck" "$TMP/schema0-rattle.duck" \
  || fail "rattle schema0 copy was modified"
GAP=$((GAP + 1)); echo "ok gap $GAP - schema0 rattle copy untouched (oracle migrated its own)"

# ---- format classification (batch 1 surface, kept) ----
printf 'DUCKDB8\nxyz' > "$TMP/sealed.duck"
printf 'DUCKDB9\nxyz' > "$TMP/future.duck"
printf 'NOPE....' > "$TMP/bad.duck"
: > "$TMP/empty.duck"
mkdir "$TMP/dir.duck"; mkfifo "$TMP/fifo.duck"
both "open sealed DUCKDB8" open "$TMP/sealed.duck"
both "get sealed" get "$TMP/sealed.duck" alpha id 1
both "open future DUCKDB9" open "$TMP/future.duck"
both "open bad magic" open "$TMP/bad.duck"
both "open zero-byte" open "$TMP/empty.duck"
both "open directory" open "$TMP/dir.duck"
both "open fifo (no block)" open "$TMP/fifo.duck"
both "help --help" --help
both "no args" 
both "unknown command" bogus
both "get extra arg" get "$TMP/synth.duck" alpha id 1 extra
LONG_SOCK="$(printf 'x%.0s' $(seq 1 101))"
both "serve socket path too long" serve "$TMP/synth.duck" "$LONG_SOCK"
both "serve sealed refused before bind" serve "$TMP/sealed.duck" "$TMP/s.sock"
[ ! -e "$TMP/s.sock" ] || fail "socket created for sealed serve"
EQUAL=$((EQUAL + 1)); echo "ok equal $EQUAL - no socket left by refused serve"

# ---- serve transcript parity (frame protocol) ----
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
reqs = [['1','ping'],['2','hello','2'],['3','hello','1'],['4','ping'],
        ['5','identify'],['6','stats'],
        ['7','row_get','alpha','1','name','Tn1'],
        ['8','row_get','alpha','1','id','I1'],
        ['9','row_get','alpha','1','note','N'],
        ['10','row_get','alpha','2','name','Tn1'],
        ['11','row_get','alpha','1','name','Qbad'],
        ['12','row_get','bogus','1','x','Ty'],
        ['13','row_list','alpha'],['14','row_list','empty_t'],
        ['15','row_list_stream','big'],['16','row_list_stream','bogus'],
        ['17','bogus'],['18','hello','1'],['19','ping','extra']]
for req in reqs:
    send(req)
    while True:
        frame = recv()
        # Chunk frames: print shape + first/last cell only,
        # the row payload is already list-compared above.
        if len(frame) > 1 and frame[1] == 'chunk':
            print(req[0], req[1], '-> chunk rows', frame[2],
                  'ncols', frame[3], 'cells', len(frame) - 4,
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
    send(['23','row_list','gamma']); print('23 gamma ->', recv())
send(['24','close']); print('24 close ->', recv())
s.close()
s = connect()
send(['25','ping']); print('25 ping2 ->', recv())
send(['26','hello','1']); print('26 hello2 ->', recv())
send(['27','shutdown']); print('27 shutdown ->', recv())
s.close()
rc = p.wait(timeout=10)
print('proc rc', rc, 'sock exists', os.path.exists(sock))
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
  EQUAL=$((EQUAL + 1))
  echo "ok equal $EQUAL - $desc ($(wc -l < "$TMP/r.transcript") transcript lines)"
}
serve_both "serve transcript synth (stream big 300 = 128+128+44)" "$TMP/synth.duck"
serve_both "serve transcript reload to v2" "$TMP/synth.duck" "$TMP/v2.duck"
serve_both "serve transcript torn tail" "$TMP/torn.duck"

# serve startup shapes: stale non-socket, bind failure, idle.
touch "$TMP/plain.sock"
both "serve stale plain file refused" serve "$TMP/synth.duck" "$TMP/plain.sock"
[ -e "$TMP/plain.sock" ] || fail "plain socket path was unlinked"
EQUAL=$((EQUAL + 1)); echo "ok equal $EQUAL - stale plain file left in place"
both "serve bind in missing dir (fatal rc2)" serve "$TMP/synth.duck" "$TMP/nodir/s.sock"
for exe in "$READER_OCAML" "$R"; do
  OPENCODE_DUCK_READER_IDLE_MS=300 timeout 10 "$exe" \
    serve "$TMP/synth.duck" "$TMP/idle.sock" >/dev/null 2>&1
  [ $? = 0 ] || fail "idle serve rc ($exe)"
  [ ! -e "$TMP/idle.sock" ] || fail "idle socket left behind ($exe)"
done
EQUAL=$((EQUAL + 1)); echo "ok equal $EQUAL - idle expiry exits 0, socket unlinked (both)"

# ---- integrated info cross-check ----
"$INFO_BIN" info "$TMP/synth.duck" > "$TMP/info.out" 2>&1 \
  || fail "duck-rattle info synth"
grep -qx "format DUCKDB7" "$TMP/info.out" || fail "info format line"
grep -qx "tables 5" "$TMP/info.out" || fail "info tables line"
grep -qx "total_rows 312" "$TMP/info.out" || fail "info total_rows line"
INFO=$((INFO + 1)); echo "ok info $INFO - info header (format/tables/total_rows 312)"
# info table rows vs reader open vs oracle open, per table.
timeout 10 "$R" open "$TMP/synth.duck" > "$TMP/r.open" || fail "reader open synth"
timeout 10 "$READER_OCAML" open "$TMP/synth.duck" > "$TMP/o.open" || fail "oracle open synth"
cmp -s "$TMP/r.open" "$TMP/o.open" || fail "open counts reader vs oracle"
while IFS="$(printf '\t')" read -r name rows; do
  grep -q "^table $name columns .* rows $rows segments " "$TMP/info.out" \
    || fail "info row for $name=$rows"
  INFO=$((INFO + 1)); echo "ok info $INFO - info/reader/oracle agree $name=$rows"
done < "$TMP/r.open"
"$INFO_BIN" info "$TMP/torn.duck" > "$TMP/info-torn.out" 2>&1 \
  || fail "duck-rattle info torn"
grep -qx "total_rows 312" "$TMP/info-torn.out" || fail "info torn total_rows"
INFO=$((INFO + 1)); echo "ok info $INFO - info on torn-tail file counts snapshot rows"

TOTAL=$((EQUAL + GAP + INFO))
echo "diff_harness: ok (equal=$EQUAL gap=$GAP info=$INFO total=$TOTAL checks)"
