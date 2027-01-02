#!/bin/bash
# S2 FTS copy batches 1-2 synthetic test: builds
# rattle/src/fts.rt standalone against the precompiled
# std (.rti roots only, never std source roots -- see
# rattle/build.sh) and runs its self-tests, then diffs
# printed lines against sqlite FTS5 (bm25/phrase/
# prefix/boolean/NEAR/weights on a synthetic ASCII
# corpus) and, when the OCaml duck binary is present,
# against a real OCaml DUCKFTS6 sidecar seeded with
# the same synthetic rows (blob fields, doc keys,
# token directory and entry bytes must match; the
# trust stat differs by construction -- the Rattle
# print has none, the daemon persist has the db
# file's). Synthetic data only.
set -eu
cd "$(dirname "$0")/.."
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
"$RATTLE" build --crate-name fts_s2 --output "$TMP/fts_s2" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  fts_s2=src/fts.rt,core,std
OUT="$("$TMP/fts_s2")"
echo "$OUT"
echo "$OUT" | grep -qx "alpha hits 1 -0.361092156 0 -0.305253163"
echo "$OUT" | grep -qx "fts selftest fails 0"
echo "$OUT" | grep -qx "fts selftest ok"
if echo "$OUT" | grep -q "^FAIL "; then
  echo "test_s2_fts: FAIL" >&2; exit 1
fi
echo "$OUT" | grep -E "^fts batch2 checks [0-9]+ fails 0$"
DUCK_ORACLE="${DUCK_ORACLE:-$PWD/../_build/default/bin/duck_main.exe}"
printf '%s\n' "$OUT" > "$TMP/out.txt"
python3 - "$TMP" "$DUCK_ORACLE" <<'PYEOF'
import os, socket, sqlite3, struct, subprocess, sys, time

tmp, duck = sys.argv[1], sys.argv[2]
lines = open(os.path.join(tmp, "out.txt")).read().splitlines()
diff = {}
sidecar_hex = fingerprint = None
for line in lines:
    if line.startswith("diff "):
        parts = line.split()
        diff[parts[1]] = [
            (int(p.split(":")[0]), float(p.split(":")[1]))
            for p in parts[2:]
        ]
    elif line.startswith("oracle-sidecar-hex "):
        sidecar_hex = line.split()[1]
    elif line.startswith("oracle-fingerprint "):
        fingerprint = line.split()[1]

# ---- sqlite FTS5 differential (synthetic ASCII) ----
docs = ["alpha beta beta", "alpha gamma",
        "beta gamma gamma gamma", "delta", "epsilon zeta"]
queries = {
    "alpha": "alpha", "beta": "beta", "gamma": "gamma",
    "phrase": '"beta gamma"', "prefix": "gam*",
    "implicit_and": "alpha beta", "and": "alpha AND beta",
    "or": "alpha OR delta", "not": "alpha NOT beta",
    "near0": "NEAR(alpha beta, 0)", "initial": "^beta",
    "parens": "(alpha OR delta) AND gamma",
}
con = sqlite3.connect(":memory:")
con.execute("CREATE VIRTUAL TABLE ft USING fts5(body)")
con.executemany("INSERT INTO ft(rowid, body) VALUES(?, ?)",
                [(i + 1, d) for i, d in enumerate(docs)])
n_checked = 0
for label, q in queries.items():
    rows = con.execute(
        "SELECT rowid - 1, bm25(ft) FROM ft WHERE ft MATCH ?"
        " ORDER BY bm25(ft)", (q,)).fetchall()
    want = diff[label]
    assert len(rows) == len(want), (label, rows, want)
    for (ord_, score), (word, wscore) in zip(rows, want):
        assert ord_ == word, (label, rows, want)
        assert abs(score - wscore) < 2e-9, (label, rows, want)
    n_checked += 1
con.execute("CREATE VIRTUAL TABLE ft2 USING fts5(title, body)")
con.executemany(
    "INSERT INTO ft2(rowid, title, body) VALUES(?, ?, ?)",
    [(1, "alpha", "filler words here"),
     (2, "filler", "alpha alpha"),
     (3, "other", "nothing"),
     (4, "plain", "filler text"),
     (5, "simple", "more filler")])
rows = con.execute(
    "SELECT rowid - 1, bm25(ft2, 10.0, 0.1) FROM ft2"
    " WHERE ft2 MATCH 'alpha' ORDER BY bm25(ft2, 10.0, 0.1)"
).fetchall()
want = diff["weights"]
assert len(rows) == len(want), (rows, want)
for (ord_, score), (word, wscore) in zip(rows, want):
    assert ord_ == word and abs(score - wscore) < 2e-9, (rows, want)
n_checked += 1
print(f"sqlite differential ok queries {n_checked}")

# ---- OCaml sidecar differential ----
if not os.path.isfile(duck):
    print("ocaml oracle differential skipped (no duck binary)")
    sys.exit(0)

def lane64(data):
    prime = 0x100000001b3
    h = [0xcbf29ce484222325, 0x9e3779b97f4a7c15,
         0xc2b2ae3d27d4eb4f, 0x165667b19e3779f9]
    i, n = 0, len(data)
    mask = (1 << 64) - 1
    while i + 32 <= n:
        for lane in range(4):
            w = struct.unpack_from("<Q", data, i + 8 * lane)[0]
            h[lane] = ((h[lane] ^ w) * prime) & mask
        i += 32
    while i + 8 <= n:
        w = struct.unpack_from("<Q", data, i)[0]
        h[0] = ((h[0] ^ w) * prime) & mask
        i += 8
    while i < n:
        h[0] = ((h[0] ^ data[i]) * prime) & mask
        i += 1
    x = ((h[0] ^ h[1]) * prime) & mask
    x = ((x ^ h[2]) * prime) & mask
    x = ((x ^ h[3]) * prime) & mask
    return x ^ n

def parse_sidecar(raw):
    assert raw[:9] == b"DUCKFTS6\n", raw[:9]
    field = raw[9:41].decode()
    assert raw[41:42] == b"\n"
    payload = raw[42:]
    lane = lane64(payload)
    assert field == "%016x%016x" % (lane, lane ^ 0x9e3779b97f4a7c15), field
    pos = 0
    def varint():
        nonlocal pos
        acc = shift = 0
        while True:
            b = payload[pos]; pos += 1
            acc |= (b & 127) << shift
            if not b & 128:
                return acc
            shift += 7
    def string():
        nonlocal pos
        n = varint()
        s = payload[pos:pos + n].decode(); pos += n
        return s
    assert varint() == 1
    name = string()
    blob_len = varint()
    blob = payload[pos:pos + blob_len]; pos += blob_len
    assert pos == len(payload)
    return name, blob

def parse_blob(blob):
    pos = 0
    def varint():
        nonlocal pos
        acc = shift = 0
        while True:
            b = blob[pos]; pos += 1
            acc |= (b & 127) << shift
            if not b & 128:
                return acc
            shift += 7
    def string():
        nonlocal pos
        n = varint()
        s = blob[pos:pos + n].decode(); pos += n
        return s
    table = string()
    columns = [string() for _ in range(varint())]
    tokenizer = string()
    fp = string()
    trust_flag = blob[pos]; pos += 1
    trust = None
    if trust_flag == 1:
        ino, size = varint(), varint()
        mtime, ctime = struct.unpack_from("<dd", blob, pos)
        pos += 16
        trust = (ino, size, mtime, ctime)
    else:
        assert trust_flag == 0
    suffix_at = pos
    docs = []
    for _ in range(varint()):
        present = blob[pos]; pos += 1
        if not present:
            docs.append(None)
            continue
        flag = blob[pos]; pos += 1
        if flag == 1:
            key = blob[pos:pos + 16].hex(); pos += 16
            key = f"{key}#{varint()}"
        else:
            assert flag == 0
            key = string()
        docs.append((key, varint(), varint()))
    tokens = []
    for _ in range(varint()):
        token = string()
        elen = varint()
        tokens.append((token, blob[pos:pos + elen]))
        pos += elen
    assert pos == len(blob)
    return table, columns, tokenizer, fp, trust, docs, tokens, blob[suffix_at:]

rattle_raw = bytes.fromhex(sidecar_hex)
r_name, r_blob = parse_sidecar(rattle_raw)
r = parse_blob(r_blob)
assert r_name == "docs_fts" and r[3] == fingerprint, (r_name, r[3])

db = os.path.join(tmp, "oracle.duck")
sock = os.path.join(tmp, "oracle.sock")
proc = subprocess.Popen([duck, "serve", db, sock],
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL)
try:
    for _ in range(500):
        if os.path.exists(sock):
            break
        time.sleep(0.01)
    s = socket.socket(socket.AF_UNIX)
    s.connect(sock)
    def call(*fields):
        payload = b"".join(
            struct.pack(">I", len(f.encode())) + f.encode()
            for f in ("1",) + fields)
        s.sendall(struct.pack(">I", len(payload)) + payload)
        hdr = b""
        while len(hdr) < 4:
            hdr += s.recv(4 - len(hdr))
        n = struct.unpack(">I", hdr)[0]
        buf = b""
        while len(buf) < n:
            buf += s.recv(n - len(buf))
        out, i = [], 0
        while i < n:
            m = struct.unpack(">I", buf[i:i + 4])[0]
            i += 4
            out.append(buf[i:i + m].decode())
            i += m
        assert out[1] == "ok", (fields, out)
        return out
    call("hello", "1")
    call("create_table", "docs", "id", "body")
    for i, body in enumerate(docs):
        call("row_put", "docs", f"Tk{i}", f"T{body}")
    call("fts_create", "docs_fts", "docs", "body")
    call("fts_bm25", "docs_fts", "alpha")
    s.close()
finally:
    proc.terminate()
    proc.wait(timeout=10)

o_name, o_blob = parse_sidecar(open(db + ".ftsidx", "rb").read())
o = parse_blob(o_blob)
assert o_name == r_name
# table, columns, tokenizer, fingerprint, docs, tokens
# (entry bytes included) must match exactly; trust is
# the daemon's db stat vs none in the Rattle print.
assert o[:4] == r[:4], (o[:4], r[:4])
assert o[4] is not None and r[4] is None, (o[4], r[4])
assert o[5] == r[5], (o[5], r[5])
assert o[6] == r[6], (o[6], r[6])
assert o[7] == r[7]  # whole suffix from doc slots on
print(f"ocaml oracle differential ok docs {len(o[5])} "
      f"tokens {len(o[6])} blob {len(o_blob)}B "
      f"(trust stat daemon-only)")
PYEOF
echo "test_s2_fts: ok"
