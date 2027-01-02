#!/bin/bash
# S8 reader differential test (batch 4): synthetic fixtures
# only. (1) The OCaml duck generates the fixtures (import;
# byte-crafted torn/invalid/corrupt variants derive from
# that synthetic file), (2) the same command / serve
# transcript runs on the OCaml oracle and the Rattle
# reader, exit code + stdout + stderr compared byte for
# byte, (3) checks counted and printed. Batch 4 covers
# migration persist + .bak-v0, the replay overlay
# boundary and the embedded reader twin; the one
# documented gap (SIGXCPU std surface) is asserted as a
# side-effect difference, never compared as equal. The wider harness with info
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
# db_engine + db_persist + domain + reader modules,
# batch-4 replay / migration persist wiring) against
# the precompiled std (.rti
# roots only, same shape as rattle/build.sh; never pass
# std source roots).
mkdir "$TMP/crate"
cp src/db_format.rt src/db_engine.rt src/db_persist.rt src/domain.rt src/reader.rt "$TMP/crate/"
cat > "$TMP/crate/main.rt" <<'EOF'
mod db_format;
mod db_engine;
mod db_persist;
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
# Batch-4 crafted fixtures: corrupt alpha segment under
# journal I/K/D/B (overlay materialization boundary) and
# schema-0 shapes (plain / journal insert / corrupt
# unknown segment) for migration persist + .bak-v0.
_cs = open(tmp + "/corruptseg.duck", 'rb').read()
w("covinsert.duck", _cs + frame(_opI('alpha', _alpha_new)))
w("covk.duck", _cs + frame(_opK('alpha', 'id')))
w("covdel.duck", _cs + frame(_opD('alpha', _alpha_old)))
w("covkeyed.duck", _cs + frame(_opK('alpha', 'id'))
  + frame(_opB('alpha', 'id', [(1, _alpha_old)])))
def _schema0(data):
    _b = bytearray(data)
    _hl = struct.unpack('>I', _b[8:12])[0]
    _b[8 + 4 + 4] = 0
    _b[12+_hl:12+_hl+8] = struct.pack(
        '>Q', lane64(bytes(_b[12:12+_hl])))
    return bytes(_b)
w("s0.duck", _schema0(d))
w("s0journal.duck", _schema0(d) + frame(_opI('alpha', _alpha_new)))
w("s0corrupt.duck", _schema0(_cs))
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


# ---- batch 4: replay overlay boundary ----
# I/K on a corrupt-segment table: counts answer, overlay
# get hits through index+overlay, base get/list surface
# the corrupt chunk/frame; D/B materialize at load.
both "open corrupt segment + journal insert (overlay counts)" open "$TMP/covinsert.duck"
both "get overlay insert beside corrupt segment" get "$TMP/covinsert.duck" alpha name n9
both "get base row corrupt chunk" get "$TMP/covinsert.duck" alpha name n1
both "list corrupt segment + overlay insert" list "$TMP/covinsert.duck" alpha
both "open corrupt segment + journal index" open "$TMP/covk.duck"
both "get indexed beside corrupt segment + journal index" get "$TMP/covk.duck" alpha name n1
both "open corrupt segment + journal delete (materializes)" open "$TMP/covdel.duck"
both "open corrupt segment + keyed batch (materializes)" open "$TMP/covkeyed.duck"

# ---- batch 4: migration persist + .bak-v0 ----
# Each side migrates its own copy: stdout equal, rollback
# copy byte-identical to the original, migrated file
# DUCKDB7 + oracle integrity/dump identical, perm 640
# preserved on the file and 600 on the new .bak-v0,
# second open is a plain schema-1 load (file and .bak
# unchanged).
mig_check() {
  desc="$1"; fixture="$2"
  cp "$fixture" "$TMP/o.duck"; cp "$fixture" "$TMP/r.duck"
  rm -f "$TMP/o.duck.bak-v0" "$TMP/r.duck.bak-v0"
  chmod 640 "$TMP/o.duck" "$TMP/r.duck"
  timeout 5 "$READER_OCAML" open "$TMP/o.duck" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
  timeout 5 "$R" open "$TMP/r.duck" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
  [ "$orc" = 0 ] && [ "$rrc" = 0 ] || fail "$desc: migrate rc oracle=$orc rattle=$rrc"
  cmp -s "$TMP/o.out" "$TMP/r.out" || fail "$desc: stdout differs"
  cmp -s "$TMP/o.err" "$TMP/r.err" || fail "$desc: stderr differs"
  cmp -s "$fixture" "$TMP/o.duck.bak-v0" || fail "$desc: oracle bak-v0 != original"
  cmp -s "$fixture" "$TMP/r.duck.bak-v0" || fail "$desc: rattle bak-v0 != original"
  [ "$(head -c 8 "$TMP/o.duck")" = "DUCKDB7" ] || fail "$desc: oracle migrated magic"
  [ "$(head -c 8 "$TMP/r.duck")" = "DUCKDB7" ] || fail "$desc: rattle migrated magic"
  [ "$(stat -c %a "$TMP/o.duck")" = 640 ] || fail "$desc: oracle perm not preserved"
  [ "$(stat -c %a "$TMP/r.duck")" = 640 ] || fail "$desc: rattle perm not preserved"
  [ "$(stat -c %a "$TMP/o.duck.bak-v0")" = 600 ] || fail "$desc: oracle bak perm"
  [ "$(stat -c %a "$TMP/r.duck.bak-v0")" = 600 ] || fail "$desc: rattle bak perm"
  "$DUCK_OCAML" integrity-check "$TMP/o.duck" | grep -qx ok || fail "$desc: oracle integrity migrated"
  "$DUCK_OCAML" integrity-check "$TMP/r.duck" | grep -qx ok || fail "$desc: oracle integrity rattle-migrated"
  "$DUCK_OCAML" dump "$TMP/o.duck" > "$TMP/o.dump" || fail "$desc: oracle dump migrated"
  "$DUCK_OCAML" dump "$TMP/r.duck" > "$TMP/r.dump" || fail "$desc: oracle dump rattle-migrated"
  cmp -s "$TMP/o.dump" "$TMP/r.dump" || fail "$desc: migrated dump differs"
  cp "$TMP/o.duck" "$TMP/o.before"; cp "$TMP/r.duck" "$TMP/r.before"
  timeout 5 "$READER_OCAML" open "$TMP/o.duck" >"$TMP/o2.out" 2>&1 || fail "$desc: oracle second open"
  timeout 5 "$R" open "$TMP/r.duck" >"$TMP/r2.out" 2>&1 || fail "$desc: rattle second open"
  cmp -s "$TMP/o.out" "$TMP/o2.out" || fail "$desc: oracle second open counts"
  cmp -s "$TMP/r.out" "$TMP/r2.out" || fail "$desc: rattle second open counts"
  cmp -s "$TMP/o.before" "$TMP/o.duck" || fail "$desc: oracle second open rewrote"
  cmp -s "$TMP/r.before" "$TMP/r.duck" || fail "$desc: rattle second open rewrote"
  cmp -s "$fixture" "$TMP/r.duck.bak-v0" || fail "$desc: rattle bak-v0 rewritten"
  CHECKS=$((CHECKS + 1)); COUNT=$CHECKS
  echo "ok $COUNT - $desc (bak-v0 byte-identical, DUCKDB7, dump equal, perm kept)"
}
mig_check "migration persist s0" "$TMP/s0.duck"
mig_check "migration persist s0 + journal insert folded" "$TMP/s0journal.duck"
mig_check "migration persist v1" "$TMP/v1.duck"
mig_check "migration persist v2 schema0" "$TMP/v2s0.duck"
mig_check "migration persist v3 schema0" "$TMP/v3s0.duck"
mig_check "migration persist v2 kv reconcile" "$TMP/v2kv.duck"

# Same-path sequential parity for shapes whose error
# embeds the path (read-only, corrupt-at-save): oracle
# first on a fresh copy, then rattle on a fresh copy at
# the same path; rc/stdout/stderr and .bak presence and
# original-file-unchanged must match.
seq_both() {
  desc="$1"; fixture="$2"; setup="$3"
  cp "$fixture" "$TMP/seq.duck"; rm -f "$TMP/seq.duck.bak-v0"
  eval "$setup"
  timeout 5 "$READER_OCAML" open "$TMP/seq.duck" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
  obak=0; [ -e "$TMP/seq.duck.bak-v0" ] && obak=1
  cmp -s "$fixture" "$TMP/seq.duck" && ounchanged=1 || ounchanged=0
  chmod u+w "$TMP/seq.duck" 2>/dev/null; rm -f "$TMP/seq.duck.bak-v0"
  cp "$fixture" "$TMP/seq.duck"
  eval "$setup"
  timeout 5 "$R" open "$TMP/seq.duck" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
  rbak=0; [ -e "$TMP/seq.duck.bak-v0" ] && rbak=1
  cmp -s "$fixture" "$TMP/seq.duck" && runchanged=1 || runchanged=0
  chmod u+w "$TMP/seq.duck" 2>/dev/null
  [ "$orc" = "$rrc" ] || fail "$desc: rc oracle=$orc rattle=$rrc"
  cmp -s "$TMP/o.out" "$TMP/r.out" || fail "$desc: stdout differs"
  cmp -s "$TMP/o.err" "$TMP/r.err" || { diff "$TMP/o.err" "$TMP/r.err" >&2; fail "$desc: stderr differs"; }
  [ "$obak" = "$rbak" ] || fail "$desc: bak presence oracle=$obak rattle=$rbak"
  [ "$ounchanged" = "$runchanged" ] || fail "$desc: original changed oracle=$ounchanged rattle=$runchanged"
  CHECKS=$((CHECKS + 1)); COUNT=$CHECKS
  echo "ok $COUNT - $desc (rc=$orc bak=$rbak unchanged=$runchanged)"
}
seq_both "migration corrupt unknown segment fails at save" "$TMP/s0corrupt.duck" "true"
seq_both "migration read-only file refused after bak" "$TMP/s0.duck" "chmod 444 \"$TMP/seq.duck\""
seq_both "migration read-only bak refused, original untouched" "$TMP/s0.duck" "printf junk > \"$TMP/seq.duck.bak-v0\"; chmod 444 \"$TMP/seq.duck.bak-v0\""
chmod u+w "$TMP/seq.duck.bak-v0" 2>/dev/null; rm -f "$TMP/seq.duck.bak-v0"

# Read-only directory: bak write refused before any
# temp, original untouched, no bak (both, same path).
mkdir "$TMP/rodir"
cp "$TMP/s0.duck" "$TMP/rodir/db.duck"; chmod 555 "$TMP/rodir"
timeout 5 "$READER_OCAML" open "$TMP/rodir/db.duck" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
chmod 755 "$TMP/rodir"
cmp -s "$TMP/s0.duck" "$TMP/rodir/db.duck" || fail "rodir oracle modified original"
[ ! -e "$TMP/rodir/db.duck.bak-v0" ] || fail "rodir oracle bak appeared"
chmod 555 "$TMP/rodir"
timeout 5 "$R" open "$TMP/rodir/db.duck" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
chmod 755 "$TMP/rodir"
[ "$orc" = "$rrc" ] || fail "rodir rc oracle=$orc rattle=$rrc"
cmp -s "$TMP/o.out" "$TMP/r.out" || fail "rodir stdout differs"
cmp -s "$TMP/o.err" "$TMP/r.err" || { diff "$TMP/o.err" "$TMP/r.err" >&2; fail "rodir stderr differs"; }
cmp -s "$TMP/s0.duck" "$TMP/rodir/db.duck" || fail "rodir rattle modified original"
[ ! -e "$TMP/rodir/db.duck.bak-v0" ] || fail "rodir rattle bak appeared"
CHECKS=$((CHECKS + 1)); COUNT=$CHECKS
echo "ok $COUNT - migration read-only directory refused, no bak (both)"

# Symlinked db path: link survives, target migrates,
# .bak-v0 lands beside the link name (both sides).
for side in o r; do
  mkdir "$TMP/link-$side"
  cp "$TMP/s0.duck" "$TMP/link-$side/target.duck"
  ln -s target.duck "$TMP/link-$side/db.duck"
done
timeout 5 "$READER_OCAML" open "$TMP/link-o/db.duck" >"$TMP/o.out" 2>&1 || fail "symlink oracle open"
timeout 5 "$R" open "$TMP/link-r/db.duck" >"$TMP/r.out" 2>&1 || fail "symlink rattle open"
cmp -s "$TMP/o.out" "$TMP/r.out" || fail "symlink stdout differs"
for side in o r; do
  [ -L "$TMP/link-$side/db.duck" ] || fail "symlink $side link replaced"
  [ "$(head -c 8 "$TMP/link-$side/target.duck")" = "DUCKDB7" ] || fail "symlink $side target not migrated"
  cmp -s "$TMP/s0.duck" "$TMP/link-$side/db.duck.bak-v0" || fail "symlink $side bak beside link"
  [ ! -e "$TMP/link-$side/target.duck.bak-v0" ] || fail "symlink $side bak beside target"
done
CHECKS=$((CHECKS + 1)); COUNT=$CHECKS
echo "ok $COUNT - migration symlinked db path (link kept, bak beside link, both)"

# Planted symlink .bak-v0: replaced, victim untouched.
for side in o r; do
  mkdir "$TMP/baklink-$side"
  cp "$TMP/s0.duck" "$TMP/baklink-$side/db.duck"
  printf victim > "$TMP/baklink-$side/victim"
  ln -s victim "$TMP/baklink-$side/db.duck.bak-v0"
done
timeout 5 "$READER_OCAML" open "$TMP/baklink-o/db.duck" >/dev/null 2>&1 || fail "baklink oracle open"
timeout 5 "$R" open "$TMP/baklink-r/db.duck" >/dev/null 2>&1 || fail "baklink rattle open"
for side in o r; do
  [ "$(cat "$TMP/baklink-$side/victim")" = victim ] || fail "baklink $side victim clobbered"
  [ ! -L "$TMP/baklink-$side/db.duck.bak-v0" ] || fail "baklink $side bak still symlink"
  cmp -s "$TMP/s0.duck" "$TMP/baklink-$side/db.duck.bak-v0" || fail "baklink $side bak bytes"
done
CHECKS=$((CHECKS + 1)); COUNT=$CHECKS
echo "ok $COUNT - migration planted symlink bak replaced, victim untouched (both)"

# ---- batch 4: embedded reader twin ----
# Assemble a twin crate over the same modules: snapshot_*
# open/counts/tables/scan/lookup/format/versions, schema-0
# persist through the twin, missing = empty, reload keeps
# the old snapshot on failure.
mkdir "$TMP/twin"
cp "$TMP/crate/db_format.rt" "$TMP/crate/db_engine.rt" \
   "$TMP/crate/db_persist.rt" "$TMP/crate/domain.rt" \
   "$TMP/crate/reader.rt" "$TMP/twin/"
cat > "$TMP/twin/main.rt" <<'TWEOF'
mod db_format;
mod db_engine;
mod db_persist;
mod domain;
mod reader;
use reader::SnapshotCell;
fn cells(rows: &Vec<Vec<SnapshotCell>>) -> String {
    let mut out = String::new();
    let mut i: usize = 0;
    while i < rows.len() {
        if i > 0 { out.push(';'); }
        let mut j: usize = 0;
        while j < rows[i].len() {
            if j > 0 { out.push(','); }
            out.push_str(&reader::snapshot_cell_to_field(&rows[i][j]));
            j += 1;
        }
        i += 1;
    }
    out
}
pub fn main() {
    let argv: Vec<String> = std::env::try_args()
        .expect("utf8 argv").collect();
    let synth = &argv[1];
    let s0 = &argv[2];
    let missing = &argv[3];
    let bad = &argv[4];
    let mut read = reader::snapshot_open(synth).expect("twin open synth");
    print!("format {} schema {} user {} journal {} torn {}\n",
        reader::snapshot_format(&read),
        reader::snapshot_schema_version(&read),
        reader::snapshot_user_version(&read),
        reader::snapshot_journal_frames(&read),
        reader::snapshot_torn_bytes(&read));
    let counts = reader::snapshot_counts(&read);
    let mut i: usize = 0;
    while i < counts.len() {
        print!("count {} {}\n", counts[i].0, counts[i].1);
        i += 1;
    }
    let tables = reader::snapshot_tables(&read);
    print!("tables {} first {} cols {}\n", tables.len(),
        tables[0].0, tables[0].1.join(","));
    let rows = reader::snapshot_scan(&read, "beta").expect("twin scan beta");
    print!("scan beta {}\n", cells(&rows));
    let hit = reader::snapshot_lookup(&read, "alpha", "name",
        &SnapshotCell::Text("n1".to_string())).expect("twin lookup");
    print!("lookup n1 {}\n", cells(&hit));
    let miss = reader::snapshot_lookup(&read, "alpha", "name",
        &SnapshotCell::Text("nope".to_string())).expect("twin lookup miss");
    print!("lookup miss {}\n", miss.len());
    match reader::snapshot_scan(&read, "bogus") {
        Ok(_) => print!("scan bogus ok\n"),
        Err(e) => print!("scan bogus {} {}\n", e.kind, e.message),
    }
    match reader::snapshot_reload(&mut read, bad) {
        Ok(()) => print!("reload bad ok\n"),
        Err(e) => print!("reload bad {} {}\n", e.kind, e.message),
    }
    let counts = reader::snapshot_counts(&read);
    print!("after bad reload tables {}\n", counts.len());
    let empty = reader::snapshot_open(missing).expect("twin open missing");
    print!("missing format {} tables {}\n",
        reader::snapshot_format(&empty),
        reader::snapshot_counts(&empty).len());
    let migrated = reader::snapshot_open(s0).expect("twin open s0");
    print!("s0 format {} schema {} tables {}\n",
        reader::snapshot_format(&migrated),
        reader::snapshot_schema_version(&migrated),
        reader::snapshot_counts(&migrated).len());
    let key = reader::snapshot_cell_of_field("Tn1").expect("twin cell field");
    print!("cell field {}\n", reader::snapshot_cell_to_field(&key));
    match reader::snapshot_cell_of_field("Qbad") {
        Ok(_) => print!("cell bad ok\n"),
        Err(e) => print!("cell bad {} {}\n", e.kind, e.message),
    }
}
TWEOF
build_twin() {
  "$RATTLE" build --crate-name duck_twin --output "$TMP/duck-twin" --unproved \
    --library-crates core,os,global,access,alloc,heap,std \
    core="$P/core.rti" \
    os="$P/os.rti,core" \
    global="$P/global.rti,core" \
    access="$P/access.rti,core,os" \
    alloc="$P/alloc.rti,core,global" \
    heap="$P/heap.rti,core,access,os" \
    std="$P/std.rti,core,access,alloc,global,heap,os" \
    duck_twin="$TMP/twin/main.rt,core,std" 2>/dev/null
}
build_twin || fail "rattle build of twin crate"
cp "$TMP/s0.duck" "$TMP/twin-s0.duck"; rm -f "$TMP/twin-s0.duck.bak-v0"
printf 'DUCKDB8\nxyz' > "$TMP/twin-bad.duck"
timeout 5 "$TMP/duck-twin" "$TMP/synth.duck" "$TMP/twin-s0.duck" \
  "$TMP/twin-missing.duck" "$TMP/twin-bad.duck" > "$TMP/twin.out" 2>&1 \
  || { cat "$TMP/twin.out" >&2; fail "twin run"; }
grep -qx "format 7 schema 1 user 0 journal 0 torn 0" "$TMP/twin.out" || fail "twin format line"
grep -qx "scan beta T.*k0,I0;T.*k1,I10;T.*k2,I20" "$TMP/twin.out" || fail "twin scan beta"
grep -qx "lookup miss 0" "$TMP/twin.out" || fail "twin lookup miss"
grep -qx "scan bogus other no such table: bogus" "$TMP/twin.out" || fail "twin scan bogus"
grep -q "^reload bad unsupported unsupported duck file format" "$TMP/twin.out" || fail "twin reload bad"
grep -qx "missing format 0 tables 0" "$TMP/twin.out" || fail "twin missing"
grep -qE "^s0 format 7 schema 1 tables (35|38)$" "$TMP/twin.out" || fail "twin s0 migrated"
grep -qx "cell field Tn1" "$TMP/twin.out" || fail "twin cell field"
grep -qx "cell bad other bad cell field: Qbad" "$TMP/twin.out" || fail "twin cell bad"
[ ! -e "$TMP/twin-missing.duck" ] || fail "twin missing created"
cmp -s "$TMP/s0.duck" "$TMP/twin-s0.duck.bak-v0" || fail "twin s0 bak-v0"
[ "$(head -c 8 "$TMP/twin-s0.duck")" = "DUCKDB7" ] || fail "twin s0 migrated magic"
CHECKS=$((CHECKS + 1)); COUNT=$CHECKS
echo "ok $COUNT - embedded reader twin snapshot_* surface + s0 persist"

# ---- fix/improve S7/8: reader-serve full op surface ----
# Synthetic frame differential vs the OCaml reader oracle:
# hello state machine, the ten reader ops with arg-shape
# fallthrough, every other daemon op (19 read-ish + 31
# write/txn/session + 4 helper-internal) refused
# [unsupported] in two arg shapes, unknown ops, row_get
# cell/nkeys grammar (incl. underscore placement), frame
# bounds (256 MiB / truncated / oversize drop only the
# connection), malformed/pipelined/split frames, journal
# overlay stream chunking, reload/close/shutdown/missing
# shapes, one-connection queueing, mid-stream disconnect,
# idle bound on the first header byte only. Write ops
# must leave the db file byte-identical (sha in transcript).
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
    return ((x ^ h[3]) * P & M) ^ n
def jframe(p):
    return struct.pack('>I', len(p)) + p + struct.pack('>Q', lane64(p))
def _s(x):
    x = x.encode(); return struct.pack('>I', len(x)) + x
def _cell(c):
    if c is None: return b'\x00'
    if isinstance(c, int): return b'\x01' + struct.pack('>q', c)
    return b'\x02' + _s(c)
def _opI(t, r):
    return b'I' + _s(t) + struct.pack('>I', len(r)) + b''.join(_cell(c) for c in r)
def _opC(t, cols):
    return b'C' + _s(t) + struct.pack('>I', len(cols)) + b''.join(_s(c) for c in cols)
d = open(tmp + "/big.duck", 'rb').read()
ov = d
for i in range(300, 430):
    ov += jframe(_opI('big', [i, 'ov%d' % i]))
ov += jframe(_opI('alpha', [100, 'ovA', 'x']))
ov += jframe(_opI('alpha', [101, 'dup', 'third']))
ov += jframe(_opC('gamma', ['g'])) + jframe(_opI('gamma', ['g0']))
ov += jframe(_opI('empty_t', ['e0', 1]))
open(tmp + "/overlay.duck", 'wb').write(ov)
PYEOF
cat > "$TMP/ops_probe.py" <<'PYEOF'
import socket, struct, subprocess, sys, time, os, shutil, hashlib
exe, fixture, scenario, tmp = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
db, sock = tmp + '/ops.duck', tmp + '/ops.sock'
if fixture != '-': shutil.copyfile(fixture, db)
elif os.path.exists(db): os.remove(db)
if os.path.exists(sock): os.remove(sock)
idle = '800' if scenario == 'idle-partial' else '0'
env = dict(os.environ, OPENCODE_DUCK_READER_IDLE_MS=idle)
p = subprocess.Popen([exe, 'serve', db, sock], env=env,
                     stdout=subprocess.PIPE, stderr=subprocess.PIPE)
log = []
def sha():
    return hashlib.sha256(open(db, 'rb').read()).hexdigest()[:16] \
        if os.path.exists(db) else 'missing'
def enc(fields):
    payload = b''.join(struct.pack('>I', len(f.encode())) + f.encode()
                       for f in fields)
    return struct.pack('>I', len(payload)) + payload
class Conn:
    def __init__(self):
        for _ in range(300):
            if os.path.exists(sock) or p.poll() is not None: break
            time.sleep(0.01)
        self.s = socket.socket(socket.AF_UNIX)
        self.s.settimeout(10); self.s.connect(sock)
    def send_raw(self, b): self.s.sendall(b)
    def send(self, fields): self.send_raw(enc(fields))
    def recv(self):
        hdr = b''
        while len(hdr) < 4:
            c = self.s.recv(4 - len(hdr))
            if not c: raise EOFError
            hdr += c
        n = struct.unpack('>I', hdr)[0]; data = b''
        while len(data) < n:
            c = self.s.recv(n - len(data))
            if not c: raise EOFError
            data += c
        out, i = [], 0
        while i < n:
            ln = struct.unpack('>I', data[i:i+4])[0]
            out.append(data[i+4:i+4+ln].decode()); i += 4 + ln
        return out
    def req(self, fields):
        self.send(fields)
        while True:
            f = self.recv()
            if len(f) > 1 and f[1] == 'chunk':
                log.append("%s chunk rows=%s ncols=%s cells=%d first=%s last=%s"
                           % (fields[1], f[2], f[3], len(f) - 4,
                              f[4] if len(f) > 4 else '-',
                              f[-1] if len(f) > 4 else '-'))
                continue
            log.append("%r -> %r" % (fields, f)); return f
    def expect_eof(self, label):
        try:
            log.append("%s -> UNEXPECTED %r" % (label, self.recv()))
        except (EOFError, ConnectionResetError):
            log.append("%s -> EOF" % label)
    def close(self):
        try: self.s.close()
        except Exception: pass
READ_OPS = ['commit_stats','kv_get','kv_scan','row_get_many',
  'row_exists_many','lookup_many','list_key_hashes','lease_get',
  'claim_get','fts_list','fts_search','fts_bm25','fts_snippet',
  'fts_highlight','fts_stats','row_list_qualified',
  'row_list_qualified_stream','attached','row_get_qualified']
WRITE_OPS = ['kv_set','kv_delete','create_table','row_put',
  'row_replace','row_delete_keys','row_delete','lease_acquire',
  'lease_renew','lease_release','claim','claim_release',
  'claim_append','fts_create','fts_drop','create_table_qualified',
  'row_put_qualified','save_schema','row_replace_qualified',
  'row_delete_keys_qualified','row_delete_qualified','attach',
  'detach','begin','commit','rollback','savepoint','rollback_to',
  'release','batch','idem','fts_build_begin','fts_build_wait',
  'fts_prewarm','fts_refresh']
try:
    if scenario == 'main':
        log.append('db sha before ' + sha())
        c = Conn()
        for f in [['1','ping'],['2','row_put','alpha','I1'],['3','hello'],
                  ['4','hello','2'],['5','hello','1','extra'],
                  ['6','hello','01'],['7','hello',''],['8','hello',' 1'],
                  ['9','stats'],['10','close'],['11','shutdown'],
                  ['12','bogus'],['13'],[],['14','hello','1'],
                  ['15','hello','1'],['16','hello'],['17','hello','2','x']]:
            c.req(f)
        for f in [['20','ping','x'],['21','identify','x'],['22','stats','x'],
                  ['23','reload','x'],['24','close','x'],
                  ['25','shutdown','x'],['26','ping'],['27','row_list'],
                  ['28','row_list','alpha','x'],['29','row_list','nope'],
                  ['30','row_list','empty_t'],['31','row_list','main.alpha'],
                  ['32','row_list','alpha.x'],['33','row_list',''],
                  ['34','row_list_stream'],
                  ['35','row_list_stream','alpha','x'],
                  ['36','row_list_stream','nope'],
                  ['37','row_list_stream','empty_t'],
                  ['38','row_list_stream','main.alpha'],
                  ['39','row_list','alpha']]:
            c.req(f)
        for f in [['40','row_get'],['41','row_get','alpha'],
                  ['42','row_get','alpha','1'],
                  ['43','row_get','alpha','1','name'],
                  ['44','row_get','alpha','1','name','Tdup','x'],
                  ['45','row_get','alpha','0','name','Tdup'],
                  ['46','row_get','alpha','2','name','Tdup','note','Tfirst'],
                  ['47','row_get','alpha','-1'],['48','row_get','alpha','x'],
                  ['49','row_get','alpha',''],
                  ['50','row_get','alpha','01','name','Tdup'],
                  ['51','row_get','alpha','+1','name','Tdup'],
                  ['52','row_get','alpha','0x1','name','Tdup'],
                  ['53','row_get','alpha','1_0'],
                  ['54','row_get','alpha','_1','name','Tdup'],
                  ['55','row_get','alpha','1_','name','Tdup'],
                  ['56','row_get','alpha','0x_1','name','Tdup'],
                  ['57','row_get','nope','1','name','Tdup'],
                  ['58','row_get','alpha','1','nope','Tdup'],
                  ['59','row_get','empty_t','1','a','Tx'],
                  ['60','row_get','alpha','1','name','T'],
                  ['61','row_get','alpha','1','note','N'],
                  ['62','row_get','alpha','1','id','I9223372036854775807'],
                  ['63','row_get','alpha','1','id','I-9223372036854775808'],
                  ['64','row_get','alpha','1','id','I9223372036854775808'],
                  ['65','row_get','alpha','1','id','I+7'],
                  ['66','row_get','alpha','1','id','I0x7'],
                  ['67','row_get','alpha','1','id','I007'],
                  ['68','row_get','alpha','1','id','I_7'],
                  ['69','row_get','alpha','1','id','I7_'],
                  ['70','row_get','alpha','1','id','I0x_7'],
                  ['71','row_get','alpha','1','id','I+_7'],
                  ['72','row_get','alpha','1','id','I'],
                  ['73','row_get','alpha','1','id',''],
                  ['74','row_get','alpha','1','id','X7'],
                  ['75','row_get','alpha','1','id','NN'],
                  ['76','row_get','alpha','1','id','T7'],
                  ['77','row_get','main.alpha','1','name','Tdup']]:
            c.req(f)
        i = 100
        for op in READ_OPS + WRITE_OPS:
            c.req([str(i), op, 'alpha', '1', 'name', 'Tdup']); i += 1
            c.req([str(i), op]); i += 1
        for op in ['', 'PING', ' ping', 'ping ', 'row-get', 'hello1']:
            c.req(['u', op])
        c.req(['', 'ping']); c.req(['id with spaces', 'ping'])
        c.req(['m1']); c.req([]); c.req(['m2', 'ping'])
        c.send_raw(enc(['p1', 'ping']) + enc(['p2', 'stats']))
        log.append("pipelined -> %r %r" % (c.recv(), c.recv()))
        raw = enc(['s1', 'ping'])
        for b in raw:
            c.send_raw(bytes([b])); time.sleep(0.001)
        log.append("split -> %r" % (c.recv(),))
        c.req(['c1', 'close']); c.expect_eof('after close same conn')
        c.close()
        c = Conn(); c.req(['n1', 'ping']); c.req(['n2', 'hello', '1'])
        c.req(['n3', 'stats']); c.close()
        log.append('db sha after ' + sha())
    elif scenario == 'overlay':
        c = Conn(); c.req(['1', 'hello', '1'])
        for f in [['2','stats'],['3','row_list','alpha'],
                  ['4','row_list_stream','alpha'],
                  ['5','row_list_stream','big'],
                  ['7','row_list_stream','empty_t'],
                  ['8','row_list','empty_t'],
                  ['9','row_list_stream','gamma'],
                  ['10','row_get','alpha','1','name','TovA'],
                  ['11','row_get','alpha','1','name','Tdup'],
                  ['12','row_get','big','1','id','I429']]:
            c.req(f)
        c.send(['6', 'row_list', 'big']); r = c.recv()
        log.append("row_list big n=%s ncols=%s cells=%d last=%s"
                   % (r[2], r[3], len(r) - 4, r[-1]))
        c.close()
    elif scenario == 'reload':
        c = Conn(); c.req(['1', 'hello', '1']); c.req(['2', 'stats'])
        shutil.copyfile(tmp + '/v2.duck', db)
        c.req(['3', 'reload']); c.req(['4', 'stats'])
        c.req(['5', 'row_list', 'alpha'])
        open(db, 'wb').write(b'DUCKDB8\nxyz')
        c.req(['6', 'reload']); c.req(['7', 'stats'])
        open(db, 'wb').write(b'NOPE....')
        c.req(['8', 'reload']); c.req(['9', 'stats'])
        os.remove(db)
        c.req(['10', 'reload']); c.req(['11', 'stats'])
        c.req(['12', 'row_list', 'alpha'])
        c.req(['13', 'row_list_stream', 'alpha'])
        c.req(['14', 'row_get', 'alpha', '1', 'name', 'Tv2'])
        c.req(['15', 'identify'])
        shutil.copyfile(tmp + '/big.duck', db)
        c.req(['16', 'reload']); c.req(['17', 'stats'])
        os.remove(db); os.mkdir(db)
        c.req(['18', 'reload']); c.req(['19', 'stats'])
        os.rmdir(db); shutil.copyfile(tmp + '/big.duck', db)
        c.req(['20', 'reload']); c.close()
    elif scenario == 'missing':
        c = Conn(); c.req(['1', 'hello', '1'])
        for f in [['2','stats'],['3','row_list','alpha'],
                  ['4','row_list_stream','alpha'],
                  ['5','row_get','alpha','1','name','Tx'],
                  ['6','identify'],['7','reload'],['8','stats']]:
            c.req(f)
        shutil.copyfile(tmp + '/v2.duck', db)
        c.req(['9', 'reload']); c.req(['10', 'stats']); c.close()
    elif scenario == 'frames':
        payload = struct.pack('>I', 1) + b'1' + b'ab'
        cases = [
          ('oversize 256MiB+1', struct.pack('>I', 256*1024*1024+1)),
          ('oversize max u32', struct.pack('>I', 0xffffffff)),
          ('exact bound header then close',
           struct.pack('>I', 256*1024*1024)),
          ('truncated payload', struct.pack('>I', 100) + b'abc'),
          ('truncated field hdr', struct.pack('>I', 2) + b'ab'),
          ('field len overrun',
           struct.pack('>I', 8) + struct.pack('>I', 100) + b'abcd'),
          ('trailing bytes after field',
           struct.pack('>I', len(payload)) + payload),
          ('zero payload', struct.pack('>I', 0)),
          ('partial header', b'\x00\x00')]
        for label, raw in cases:
            c = Conn(); c.req(['h', 'hello', '1']); c.send_raw(raw)
            if label == 'zero payload':
                log.append("%s -> %r" % (label, c.recv()))
                c.req(['a', 'ping'])
            else:
                c.s.shutdown(socket.SHUT_WR); c.expect_eof(label)
            c.close()
            c = Conn(); c.req(['h', 'hello', '1']); c.req(['a', 'ping'])
            c.close(); log.append('-- alive after ' + label)
        c = Conn(); c.req(['h', 'hello', '1']); c.req(['a', 'ping'])
        c.send_raw(struct.pack('>I', 256*1024*1024+1))
        c.expect_eof('oversize after ping'); c.close()
    elif scenario == 'queue':
        c1 = Conn(); c1.req(['1', 'hello', '1'])
        c2 = Conn(); c2.send_raw(enc(['2', 'hello', '1']))
        c2.s.settimeout(0.5)
        try:
            log.append("c2 early reply %r" % (c2.recv(),))
        except socket.timeout:
            log.append('c2 queued')
        c1.req(['3', 'close']); c1.close(); c2.s.settimeout(10)
        log.append("c2 after c1 close %r" % (c2.recv(),))
        c2.send_raw(enc(['4', 'row_list_stream', 'big'])); c2.close()
        time.sleep(0.3)
        log.append('alive after mid-stream disconnect %s'
                   % (p.poll() is None))
        c3 = Conn(); c3.req(['5', 'hello', '1']); c3.req(['6', 'ping'])
        c3.close()
    elif scenario == 'idle-partial':
        c = Conn(); raw = enc(['1', 'hello', '1'])
        c.send_raw(raw[:2]); time.sleep(1.4)
        log.append('alive after partial header past idle %s sock %s'
                   % (p.poll() is None, os.path.exists(sock)))
        c.send_raw(raw[2:])
        log.append("hello after partial idle %r" % (c.recv(),))
        c.req(['2', 'ping']); c.close()
except Exception as e:
    log.append("EXC %s %s" % (type(e).__name__, e))
finally:
    if p.poll() is None:
        try:
            c = Conn(); c.req(['z', 'hello', '1'])
            c.req(['z', 'shutdown']); c.close()
        except Exception as e:
            log.append("cleanup exc %s" % e)
    try: rc = p.wait(timeout=10)
    except Exception: p.kill(); rc = 'timeout'
    log.append("proc rc=%s sock_exists=%s" % (rc, os.path.exists(sock)))
print("\n".join(log))
PYEOF
ops_both() {
  desc="$1"; fixture="$2"; scenario="$3"
  timeout 60 python3 "$TMP/ops_probe.py" "$READER_OCAML" "$fixture" \
    "$scenario" "$TMP" > "$TMP/o.ops" 2>&1 \
    || fail "$desc: oracle probe"
  timeout 60 python3 "$TMP/ops_probe.py" "$R" "$fixture" \
    "$scenario" "$TMP" > "$TMP/r.ops" 2>&1 \
    || fail "$desc: rattle probe"
  cmp -s "$TMP/o.ops" "$TMP/r.ops" \
    || { diff "$TMP/o.ops" "$TMP/r.ops" >&2; fail "$desc: transcript differs"; }
  CHECKS=$((CHECKS + 1))
  echo "ok $CHECKS - $desc ($(wc -l < "$TMP/r.ops") transcript lines)"
}
ops_both "serve op surface main (10 reader ops, 54 refused daemon ops x2 shapes, hello/row_get grammar)" "$TMP/big.duck" main
grep -q "db sha before" "$TMP/r.ops" || fail "ops main sha line"
[ "$(grep 'db sha before' "$TMP/r.ops" | awk '{print $4}')" = \
  "$(grep 'db sha after' "$TMP/r.ops" | awk '{print $4}')" ] \
  || fail "write ops mutated db file"
[ "$(grep -c 'read-only reader: op not supported' "$TMP/r.ops")" -ge 108 ] \
  || fail "refused op count"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - write/txn ops refused unsupported, db sha unchanged"
ops_both "serve overlay stream (segment+overlay chunking)" "$TMP/overlay.duck" overlay
grep -q "row_list_stream chunk rows=46 ncols=2" "$TMP/r.ops" \
  || fail "overlay stream tail chunk"
grep -q "'5', 'row_list_stream', 'big'\] -> \['5', 'ok', '430', '2'\]" \
  "$TMP/r.ops" || fail "overlay stream total 430"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - overlay stream total/chunks exact"
ops_both "serve reload shapes (v2/sealed/corrupt/missing/dir)" "$TMP/big.duck" reload
ops_both "serve missing db empty snapshot" - missing
ops_both "serve frame bounds (oversize/truncated drop conn only)" "$TMP/big.duck" frames
ops_both "serve one-connection queue + mid-stream disconnect" "$TMP/big.duck" queue
ops_both "serve idle bound first header byte only" "$TMP/big.duck" idle-partial

# ---- documented gap (side effect, not reads) ----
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
