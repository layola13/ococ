#!/bin/bash
# S8 differential harness (batch 4): synthetic fixtures only.
# Shape: (1) the OCaml duck generates every fixture (import
# from a synthetic dump; byte-crafted variants are derived
# from that synthetic file in python, lane64 included),
# (2) the same command / serve transcript runs on the OCaml
# oracle and the Rattle reader, exit code + stdout + stderr
# compared byte for byte, (3) the integrated duck-rattle
# `info` counts are cross-checked against reader/oracle
# open counts, (4) batch 3 covers journal replay,
# DUCKDB1-3 legacy + migration judgement, index probe and
# HUP/QUIT signals as equal; documented gaps (migration
# persist, SIGXCPU std surface) are asserted as side-effect
# differences, never compared as equal. Summary counts:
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
# Reader crate assembly (batch 4): reader.rt reuses the
# S1 engine replay + S1 snapshot writer (migration
# persist) + S4 known_schema, so the test crate root
# wires db_format/db_engine/db_persist/domain/reader.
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
build_crate duck_reader "$TMP/crate/main.rt" "$TMP/duck-reader-rattle"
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

# Documented gap checks are written inline at their sites
# (side-effect differences); gap() only counts + reports.
gap() {
  GAP=$((GAP + 1)); echo "ok gap $GAP - $1"
}

# Like both, but each side gets its own copy of the file
# (oracle migration rewrites its copy on load).
both_copy() {
  desc="$1"; file="$2"; cmd="$3"; shift 3
  cp "$file" "$TMP/o.duck"; cp "$file" "$TMP/r.duck"
  timeout 10 "$READER_OCAML" "$cmd" "$TMP/o.duck" "$@" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
  timeout 10 "$R" "$cmd" "$TMP/r.duck" "$@" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
  [ "$orc" = "$rrc" ] || fail "$desc: rc oracle=$orc rattle=$rrc"
  cmp -s "$TMP/o.out" "$TMP/r.out" || fail "$desc: stdout differs"
  cmp -s "$TMP/o.err" "$TMP/r.err" || fail "$desc: stderr differs"
  EQUAL=$((EQUAL + 1)); echo "ok equal $EQUAL - $desc (rc=$orc)"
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
lines.append('CREATE INDEX "idx_alpha_name" ON "alpha"("name");')
lines.append('CREATE INDEX "idx_beta_k" ON "beta"("k");')
lines.append('CREATE INDEX "idx_big_name" ON "big"("name");')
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
ALPHA_COLS = 3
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
both "open pending bogus journal corrupt" open "$TMP/pending.duck"
both "list pending bogus journal corrupt" list "$TMP/pending.duck" alpha
# Schema 0: reads match the migrated db on both sides
# (each on its own copy); persist is batch 4 below.
both_copy "open schema 0 migration judgement" "$TMP/schema0.duck" open
both_copy "list schema 0 alpha" "$TMP/schema0.duck" list alpha

# ---- batch 3: journal replay / legacy / index probe ----
both "open journal insert" open "$TMP/jinsert.duck"
both "list journal insert alpha" list "$TMP/jinsert.duck" alpha
both "get journal insert n9" get "$TMP/jinsert.duck" alpha name n9
both "open journal replace+delete" open "$TMP/jreplace.duck"
both "list journal replace alpha" list "$TMP/jreplace.duck" alpha
both "list journal delete beta" list "$TMP/jreplace.duck" beta
both "open journal create table" open "$TMP/jcreate.duck"
both "list journal created gamma" list "$TMP/jcreate.duck" gamma
both "list journal batch beta" list "$TMP/jbatch.duck" beta
both "list journal keyed beta" list "$TMP/jkeyed.duck" beta
both "open journal unknown table" open "$TMP/junknown.duck"
both "open journal delete missing row" open "$TMP/jdelmiss.duck"
both "list journal torn after insert" list "$TMP/jtorn.duck" alpha
both "get indexed beta k1 (probe)" get "$TMP/synth.duck" beta k k1
both "get indexed big row299 (probe)" get "$TMP/synth.duck" big name row299
both "get corrupt index block" get "$TMP/badidx.duck" alpha name n1
both "open corrupt index lazy" open "$TMP/badidx.duck"
both "list beside corrupt index" list "$TMP/badidx.duck" alpha
both "get indexed beside corrupt beta segment" get "$TMP/badseg2.duck" alpha name n1
both "get indexed corrupt beta segment" get "$TMP/badseg2.duck" beta k k1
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
  timeout 10 "$READER_OCAML" open "$TMP/o.duck" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
  timeout 10 "$R" open "$TMP/r.duck" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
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
  timeout 10 "$READER_OCAML" open "$TMP/o.duck" >"$TMP/o2.out" 2>&1 || fail "$desc: oracle second open"
  timeout 10 "$R" open "$TMP/r.duck" >"$TMP/r2.out" 2>&1 || fail "$desc: rattle second open"
  cmp -s "$TMP/o.out" "$TMP/o2.out" || fail "$desc: oracle second open counts"
  cmp -s "$TMP/r.out" "$TMP/r2.out" || fail "$desc: rattle second open counts"
  cmp -s "$TMP/o.before" "$TMP/o.duck" || fail "$desc: oracle second open rewrote"
  cmp -s "$TMP/r.before" "$TMP/r.duck" || fail "$desc: rattle second open rewrote"
  cmp -s "$fixture" "$TMP/r.duck.bak-v0" || fail "$desc: rattle bak-v0 rewritten"
  EQUAL=$((EQUAL + 1)); COUNT=$EQUAL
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
  timeout 10 "$READER_OCAML" open "$TMP/seq.duck" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
  obak=0; [ -e "$TMP/seq.duck.bak-v0" ] && obak=1
  cmp -s "$fixture" "$TMP/seq.duck" && ounchanged=1 || ounchanged=0
  chmod u+w "$TMP/seq.duck" 2>/dev/null; rm -f "$TMP/seq.duck.bak-v0"
  cp "$fixture" "$TMP/seq.duck"
  eval "$setup"
  timeout 10 "$R" open "$TMP/seq.duck" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
  rbak=0; [ -e "$TMP/seq.duck.bak-v0" ] && rbak=1
  cmp -s "$fixture" "$TMP/seq.duck" && runchanged=1 || runchanged=0
  chmod u+w "$TMP/seq.duck" 2>/dev/null
  [ "$orc" = "$rrc" ] || fail "$desc: rc oracle=$orc rattle=$rrc"
  cmp -s "$TMP/o.out" "$TMP/r.out" || fail "$desc: stdout differs"
  cmp -s "$TMP/o.err" "$TMP/r.err" || { diff "$TMP/o.err" "$TMP/r.err" >&2; fail "$desc: stderr differs"; }
  [ "$obak" = "$rbak" ] || fail "$desc: bak presence oracle=$obak rattle=$rbak"
  [ "$ounchanged" = "$runchanged" ] || fail "$desc: original changed oracle=$ounchanged rattle=$runchanged"
  EQUAL=$((EQUAL + 1)); COUNT=$EQUAL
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
timeout 10 "$READER_OCAML" open "$TMP/rodir/db.duck" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
chmod 755 "$TMP/rodir"
cmp -s "$TMP/s0.duck" "$TMP/rodir/db.duck" || fail "rodir oracle modified original"
[ ! -e "$TMP/rodir/db.duck.bak-v0" ] || fail "rodir oracle bak appeared"
chmod 555 "$TMP/rodir"
timeout 10 "$R" open "$TMP/rodir/db.duck" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
chmod 755 "$TMP/rodir"
[ "$orc" = "$rrc" ] || fail "rodir rc oracle=$orc rattle=$rrc"
cmp -s "$TMP/o.out" "$TMP/r.out" || fail "rodir stdout differs"
cmp -s "$TMP/o.err" "$TMP/r.err" || { diff "$TMP/o.err" "$TMP/r.err" >&2; fail "rodir stderr differs"; }
cmp -s "$TMP/s0.duck" "$TMP/rodir/db.duck" || fail "rodir rattle modified original"
[ ! -e "$TMP/rodir/db.duck.bak-v0" ] || fail "rodir rattle bak appeared"
EQUAL=$((EQUAL + 1)); COUNT=$EQUAL
echo "ok $COUNT - migration read-only directory refused, no bak (both)"

# Symlinked db path: link survives, target migrates,
# .bak-v0 lands beside the link name (both sides).
for side in o r; do
  mkdir "$TMP/link-$side"
  cp "$TMP/s0.duck" "$TMP/link-$side/target.duck"
  ln -s target.duck "$TMP/link-$side/db.duck"
done
timeout 10 "$READER_OCAML" open "$TMP/link-o/db.duck" >"$TMP/o.out" 2>&1 || fail "symlink oracle open"
timeout 10 "$R" open "$TMP/link-r/db.duck" >"$TMP/r.out" 2>&1 || fail "symlink rattle open"
cmp -s "$TMP/o.out" "$TMP/r.out" || fail "symlink stdout differs"
for side in o r; do
  [ -L "$TMP/link-$side/db.duck" ] || fail "symlink $side link replaced"
  [ "$(head -c 8 "$TMP/link-$side/target.duck")" = "DUCKDB7" ] || fail "symlink $side target not migrated"
  cmp -s "$TMP/s0.duck" "$TMP/link-$side/db.duck.bak-v0" || fail "symlink $side bak beside link"
  [ ! -e "$TMP/link-$side/target.duck.bak-v0" ] || fail "symlink $side bak beside target"
done
EQUAL=$((EQUAL + 1)); COUNT=$EQUAL
echo "ok $COUNT - migration symlinked db path (link kept, bak beside link, both)"

# Planted symlink .bak-v0: replaced, victim untouched.
for side in o r; do
  mkdir "$TMP/baklink-$side"
  cp "$TMP/s0.duck" "$TMP/baklink-$side/db.duck"
  printf victim > "$TMP/baklink-$side/victim"
  ln -s victim "$TMP/baklink-$side/db.duck.bak-v0"
done
timeout 10 "$READER_OCAML" open "$TMP/baklink-o/db.duck" >/dev/null 2>&1 || fail "baklink oracle open"
timeout 10 "$R" open "$TMP/baklink-r/db.duck" >/dev/null 2>&1 || fail "baklink rattle open"
for side in o r; do
  [ "$(cat "$TMP/baklink-$side/victim")" = victim ] || fail "baklink $side victim clobbered"
  [ ! -L "$TMP/baklink-$side/db.duck.bak-v0" ] || fail "baklink $side bak still symlink"
  cmp -s "$TMP/s0.duck" "$TMP/baklink-$side/db.duck.bak-v0" || fail "baklink $side bak bytes"
done
EQUAL=$((EQUAL + 1)); COUNT=$EQUAL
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
timeout 10 "$TMP/duck-twin" "$TMP/synth.duck" "$TMP/twin-s0.duck" \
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
EQUAL=$((EQUAL + 1)); COUNT=$EQUAL
echo "ok $COUNT - embedded reader twin snapshot_* surface + s0 persist"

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
serve_both "serve transcript journal replay" "$TMP/jinsert.duck"
serve_both "serve transcript schema0 migration persist" "$TMP/s0.duck"
cmp -s "$TMP/s0.duck" "$TMP/serve.duck.bak-v0" || fail "serve s0 bak-v0"
[ "$(head -c 8 "$TMP/serve.duck")" = "DUCKDB7" ] || fail "serve s0 migrated magic"
EQUAL=$((EQUAL + 1)); echo "ok equal $EQUAL - serve schema0 bak-v0 + migrated file"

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
  EQUAL=$((EQUAL + 1)); echo "ok equal $EQUAL - SIG$sig clean exit rc0 socket unlinked (both)"
done
OPENCODE_DUCK_READER_IDLE_MS=0 timeout 10 "$R" \
  serve "$TMP/synth.duck" "$TMP/sig.sock" >/dev/null 2>&1 &
pid=$!
for i in $(seq 1 200); do [ -e "$TMP/sig.sock" ] && break; sleep 0.01; done
kill -XCPU "$pid"; wait "$pid"; xrc=$?
[ "$xrc" != 0 ] || fail "SIGXCPU gap: rattle exited clean"
[ -e "$TMP/sig.sock" ] || fail "SIGXCPU gap: socket unlinked"
rm -f "$TMP/sig.sock"
gap "SIGXCPU clean exit (std Signal lacks XCPU/SIGPIPE, rc=$xrc socket left)"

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
