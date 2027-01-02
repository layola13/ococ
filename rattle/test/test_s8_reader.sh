#!/bin/bash
# S8 reader differential test (batch 3): synthetic fixtures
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

# Build the reader as an assembled crate (db_format +
# db_engine + domain + reader modules, batch-3 replay /
# migration wiring) against the precompiled std (.rti
# roots only, same shape as rattle/build.sh; never pass
# std source roots).
mkdir "$TMP/crate"
cp src/db_format.rt src/db_engine.rt src/domain.rt src/reader.rt "$TMP/crate/"
cat > "$TMP/crate/main.rt" <<'EOF'
mod db_format;
mod db_engine;
mod domain;
mod reader;
pub fn main() { reader::main(); }
EOF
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
  duck_reader="$TMP/crate/main.rt,core,std" 2>/dev/null \
  || fail "rattle build of assembled reader crate"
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

# Like both, but each side gets its own copy of the file:
# migration fixtures are rewritten by the oracle load, so
# sharing one path would let the rattle side read the
# already-migrated file. Output must not embed the path.
both_copy() {
  desc="$1"; file="$2"; cmd="$3"; shift 3
  cp "$file" "$TMP/o.duck"; cp "$file" "$TMP/r.duck"
  timeout 5 "$READER_OCAML" "$cmd" "$TMP/o.duck" "$@" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
  timeout 5 "$R" "$cmd" "$TMP/r.duck" "$@" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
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
CREATE INDEX "idx_alpha_name" ON "alpha"("name");
CREATE INDEX "idx_beta_k" ON "beta"("k");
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
ALPHA_COLS = 2
# Batch-3 crafted fixtures appended to the byte-crafted
# section: journal ops (I/D/R/C/K/B/E/A + bogus/unknown/
# missing-delete), DUCKDB1/2/3 legacy files, schema-0
# migration shapes, corrupt index/segment for the probe.
# Payloads mirror duck_db.ml journal/snapshot encodings;
# lane64 + MD5 (hashlib) checksum exactly as the oracle.
import hashlib
def _s(x):
    x = x.encode(); return struct.pack('>I', len(x)) + x
def _cell(c):
    if c is None: return b'\x00'
    if isinstance(c, int): return b'\x01' + struct.pack('>q', c)
    return b'\x02' + _s(c)
def _row(r): return b''.join(_cell(c) for c in r)
def _opI(t, r): return b'I' + _s(t) + struct.pack('>I', len(r)) + _row(r)
def _opD(t, r): return b'D' + _s(t) + struct.pack('>I', len(r)) + _row(r)
def _opR(t, o, n):
    return (b'R' + _s(t) + struct.pack('>I', len(o)) + _row(o)
            + struct.pack('>I', len(n)) + _row(n))
def _opC(t, cols):
    return b'C' + _s(t) + struct.pack('>I', len(cols)) + b''.join(_s(c) for c in cols)
def _opK(t, c): return b'K' + _s(t) + _s(c)
def _opB(t, kc, entries):
    out = b'B' + _s(t) + _s(kc) + struct.pack('>I', len(entries))
    for k, r in entries:
        out += _cell(k) + struct.pack('>I', len(r)) + _row(r)
    return out
def _opE(t, kc, keys):
    out = b'E' + _s(t) + _s(kc) + struct.pack('>I', len(keys))
    for k in keys: out += _cell(k)
    return out
def _mframe(p):
    return struct.pack('>I', len(p)) + p + hashlib.md5(p).digest()
# Journal fixtures derive from synth.duck (alpha id/name/
# note + beta k/v in the harness, alpha id/name + beta k/v
# in test_s8; ops below only touch beta + new gamma, plus
# alpha inserts shaped by ALPHA_COLS env-like constant set
# by each script before this block runs).
_alpha_new = [9, 'n9', 'x'][:ALPHA_COLS]
_alpha_old = [1, 'n1', 'x'][:ALPHA_COLS]
_alpha_rep = [1, 'n1', 'y'][:ALPHA_COLS]
w("jinsert.duck", d + frame(_opI('alpha', _alpha_new)))
w("jreplace.duck", d + frame(_opR('alpha', _alpha_old, _alpha_rep))
  + frame(_opD('beta', ['k0', 0])))
w("jcreate.duck", d + frame(_opC('gamma', ['g']))
  + frame(_opI('gamma', ['g0'])) + frame(_opI('gamma', ['g1'])))
_batch = b'A' + struct.pack('>I', 2)
for _op in (_opI('beta', ['k9', 90]), _opI('beta', ['k8', 80])):
    _batch += struct.pack('>I', len(_op)) + _op
w("jbatch.duck", d + frame(_batch))
w("jkeyed.duck", d + frame(_opK('beta', 'k'))
  + frame(_opB('beta', 'k', [('k1', ['k1', 11])]))
  + frame(_opE('beta', 'k', ['k2'])))
w("junknown.duck", d + frame(_opI('nope', [1])))
w("jdelmiss.duck", d + frame(_opD('alpha', [99, 'zz', 'q'][:ALPHA_COLS])))
w("jtorn.duck", d + frame(_opI('alpha', _alpha_new)) + b'\x00\x00')
# Legacy DUCKDB1 (rows newest-first in file) / DUCKDB2.
def _tables(tables, v1=False):
    out = struct.pack('>I', len(tables))
    for name, cols, rows in tables:
        out += _s(name) + struct.pack('>I', len(cols))
        out += b''.join(_s(c) for c in cols)
        out += struct.pack('>I', len(rows))
        for r in (reversed(rows) if v1 else rows):
            out += _row(r)
    return out
_alpha2 = ('alpha', ['id', 'name'], [[0, 'n0'], [1, 'n1']])
_body = b'DUCKDB1\n' + _tables([_alpha2], v1=True)
w("v1.duck", _body + hashlib.md5(_body).digest())
w("v1bad.duck", _body + b'\x00' * 16)
_snap = b'S' + _tables([_alpha2])
w("v2.duck", b'DUCKDB2\n' + _mframe(b'H' + struct.pack('>I', 1))
  + _mframe(_snap) + _mframe(_opI('alpha', [2, 'n2'])))
w("v2s0.duck", b'DUCKDB2\n' + _mframe(_snap)
  + _mframe(_opI('alpha', [2, 'n2'])))
w("v2torn.duck", b'DUCKDB2\n' + _mframe(b'H' + struct.pack('>I', 1))
  + _mframe(_snap) + b'\x00\x00\x00')
w("v2badfirst.duck", b'DUCKDB2\n' + _mframe(_opI('alpha', [2, 'n2'])))
_kv = ('kv', ['value', 'key'], [['v0', 'k0']])
w("v2kv.duck", b'DUCKDB2\n' + _mframe(b'S' + _tables([_kv, _alpha2])))
_kvbad = ('kv', ['key', 'bogus'], [['k0', 'x']])
w("v2kvbad.duck", b'DUCKDB2\n' + _mframe(b'S' + _tables([_kvbad])))
# DUCKDB3 segmented snapshot, MD5 frame trailers.
_seg = b'T' + struct.pack('>I', 2)
for _r in ([0, 'n0'], [1, 'n1']):
    _rb = _row(_r); _seg += struct.pack('>I', len(_rb)) + _rb
def _directory(snapshot_end, seg_off):
    out = b'G' + struct.pack('>Q', snapshot_end) + struct.pack('>I', 1)
    out += _s('alpha') + struct.pack('>I', 2) + _s('id') + _s('name')
    out += struct.pack('>I', 2) + struct.pack('>I', 1)
    out += struct.pack('>Q', seg_off) + struct.pack('>I', len(_seg))
    out += struct.pack('>I', 2) + struct.pack('>I', 0)
    return out
for _schema, _name, _journal in (
        (1, "v3.duck", True), (1, "v3clean.duck", False),
        (0, "v3s0.duck", False)):
    _hdr = _mframe(b'H' + struct.pack('>I', _schema))
    _dir_len = len(_directory(0, 0))
    _seg_off = 8 + len(_hdr) + 4 + _dir_len + 16
    _send = _seg_off + 4 + len(_seg) + 16
    _data = (b'DUCKDB3\n' + _hdr
             + _mframe(_directory(_send, _seg_off)) + _mframe(_seg))
    if _journal:
        _data += _mframe(_opI('alpha', [2, 'n2']))
    w(_name, _data)
# Corrupt index/segment variants for the probe: flip the
# last payload byte of the alpha.name index segment and
# of the beta segment (directory walk mirrors the format).
_hlen = struct.unpack('>I', d[8:12])[0]
_dp = 8 + 4 + _hlen + 8
_dlen = struct.unpack('>I', d[_dp:_dp+4])[0]
_p = d[_dp+4:_dp+4+_dlen]
_i = 1 + 8
_nt = struct.unpack('>I', _p[_i:_i+4])[0]; _i += 4
def _gs(i):
    n = struct.unpack('>I', _p[i:i+4])[0]
    return _p[i+4:i+4+n].decode(), i + 4 + n
_segs = {}; _idx = {}
for _ in range(_nt):
    _name, _i = _gs(_i)
    _nc = struct.unpack('>I', _p[_i:_i+4])[0]; _i += 4
    for _ in range(_nc):
        _, _i = _gs(_i)
    _i += 4
    _ns = struct.unpack('>I', _p[_i:_i+4])[0]; _i += 4
    for _ in range(_ns):
        _off, _ln, _rows = struct.unpack('>QII', _p[_i:_i+16]); _i += 16
        _cc = struct.unpack('>I', _p[_i:_i+4])[0]; _i += 4 + _cc * 8
        _segs[_name] = (_off, _ln)
_ni = struct.unpack('>I', _p[_i:_i+4])[0]; _i += 4
for _ in range(_ni):
    _t, _i = _gs(_i); _c, _i = _gs(_i)
    _off, _ln = struct.unpack('>QI', _p[_i:_i+12]); _i += 12
    _idx[(_t, _c)] = (_off, _ln)
if ('alpha', 'name') in _idx:
    _off, _ln = _idx[('alpha', 'name')]
    _b = bytearray(d); _b[_off + 4 + _ln - 1] ^= 0xff
    w("badidx.duck", bytes(_b))
if 'beta' in _segs:
    _off, _ln = _segs['beta']
    _b = bytearray(d); _b[_off + 4 + _ln - 1] ^= 0xff
    w("badseg2.duck", bytes(_b))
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

# ---- batch 3: journal replay parity ----
both "open pending bogus journal corrupt" open "$TMP/pending.duck"
both "list pending bogus journal corrupt" list "$TMP/pending.duck" alpha
both "open journal insert" open "$TMP/jinsert.duck"
both "list journal insert" list "$TMP/jinsert.duck" alpha
both "get journal insert n9" get "$TMP/jinsert.duck" alpha name n9
both "open journal replace+delete" open "$TMP/jreplace.duck"
both "list journal replace" list "$TMP/jreplace.duck" alpha
both "list journal delete beta" list "$TMP/jreplace.duck" beta
both "open journal create table" open "$TMP/jcreate.duck"
both "list journal created gamma" list "$TMP/jcreate.duck" gamma
both "list journal batch beta" list "$TMP/jbatch.duck" beta
both "list journal keyed beta" list "$TMP/jkeyed.duck" beta
both "open journal unknown table" open "$TMP/junknown.duck"
both "open journal delete missing" open "$TMP/jdelmiss.duck"
both "list journal torn after insert" list "$TMP/jtorn.duck" alpha

# ---- batch 3: index probe parity ----
both "get indexed beta k1" get "$TMP/synth.duck" beta k k1
both "get indexed miss" get "$TMP/synth.duck" alpha name nope
both "get corrupt index block" get "$TMP/badidx.duck" alpha name n1
both "open corrupt index lazy" open "$TMP/badidx.duck"
both "list beside corrupt index" list "$TMP/badidx.duck" alpha
both "get indexed beside corrupt beta segment" get "$TMP/badseg2.duck" alpha name n1
both "get indexed corrupt beta segment" get "$TMP/badseg2.duck" beta k k1

# ---- batch 3: DUCKDB1-3 legacy + migration judgement ----
both_copy "open v1 migrated counts" "$TMP/v1.duck" open
both_copy "list v1 alpha insertion order" "$TMP/v1.duck" list alpha
both_copy "list v1 kv known table" "$TMP/v1.duck" list kv
both "open v1 bad checksum" open "$TMP/v1bad.duck"
both_copy "open v2 header+snapshot+journal" "$TMP/v2.duck" open
both_copy "list v2 alpha replayed" "$TMP/v2.duck" list alpha
both_copy "open v2 schema0 migrated" "$TMP/v2s0.duck" open
both_copy "list v2 schema0 alpha" "$TMP/v2s0.duck" list alpha
both "open v2 torn tail" open "$TMP/v2torn.duck"
both "open v2 bad first record" open "$TMP/v2badfirst.duck"
both_copy "open v2 kv reconcile" "$TMP/v2kv.duck" open
both_copy "list v2 kv reconciled row" "$TMP/v2kv.duck" list kv
both_copy "open v2 kv unknown column migration error" "$TMP/v2kvbad.duck" open
both "open v3 journal replay" open "$TMP/v3.duck"
both "list v3 alpha replayed" list "$TMP/v3.duck" alpha
both "list v3 clean alpha" list "$TMP/v3clean.duck" alpha
both_copy "open v3 schema0 migrated" "$TMP/v3s0.duck" open

# ---- batch 3: signals (HUP/QUIT clean exit both) ----
for sig in HUP QUIT; do
  for exe in "$READER_OCAML" "$R"; do
    OPENCODE_DUCK_READER_IDLE_MS=0 timeout 10 "$exe" \
      serve "$TMP/synth.duck" "$TMP/sig.sock" >/dev/null 2>&1 &
    pid=$!
    for i in $(seq 1 200); do [ -e "$TMP/sig.sock" ] && break; sleep 0.01; done
    kill -"$sig" "$pid"
    wait "$pid"; [ $? = 0 ] || fail "signal $sig rc ($exe)"
    [ ! -e "$TMP/sig.sock" ] || fail "signal $sig socket left ($exe)"
  done
  CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - SIG$sig clean exit rc0 socket unlinked (both)"
done

# ---- documented batch-3 gaps (side effects, not reads) ----
# Migration persist: oracle rewrites schema-0 file + writes
# .bak-v0; rattle reconciles in memory only, file untouched.
cp "$TMP/v2s0.duck" "$TMP/o.duck"; cp "$TMP/v2s0.duck" "$TMP/r.duck"
timeout 5 "$READER_OCAML" open "$TMP/o.duck" >/dev/null 2>&1 || fail "oracle migrate open"
timeout 5 "$R" open "$TMP/r.duck" >/dev/null 2>&1 || fail "rattle migrate open"
[ -e "$TMP/o.duck.bak-v0" ] || fail "oracle bak-v0 missing"
cmp -s "$TMP/v2s0.duck" "$TMP/r.duck" || fail "rattle migration copy modified"
[ ! -e "$TMP/r.duck.bak-v0" ] || fail "rattle bak-v0 appeared"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - gap: migration persist (oracle rewrites+bak, rattle in-memory only)"
# SIGXCPU: std Signal has no XCPU; oracle exits clean,
# rattle dies by the signal and leaves the socket.
OPENCODE_DUCK_READER_IDLE_MS=0 timeout 10 "$R" \
  serve "$TMP/synth.duck" "$TMP/sig.sock" >/dev/null 2>&1 &
pid=$!
for i in $(seq 1 200); do [ -e "$TMP/sig.sock" ] && break; sleep 0.01; done
kill -XCPU "$pid"; wait "$pid"; xrc=$?
[ "$xrc" != 0 ] || fail "SIGXCPU gap: rattle exited clean"
[ -e "$TMP/sig.sock" ] || fail "SIGXCPU gap: socket unlinked"
rm -f "$TMP/sig.sock"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - gap: SIGXCPU clean exit (std Signal lacks XCPU, rc=$xrc socket left)"

echo "test_s8_reader: ok ($CHECKS checks)"
