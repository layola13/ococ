#!/bin/bash
# S2 FTS copy batches 1-4 synthetic test: builds
# rattle/src/fts.rt (batch 4: with crate::tokenizer,
# via a two-module wrapper root symlinked in $TMP,
# the same module shape main.rt declares) against
# the precompiled
# std (.rti roots only, never std source roots -- see
# rattle/build.sh) and runs its self-tests, then diffs
# printed lines against sqlite FTS5 (bm25/phrase/
# prefix/boolean/NEAR/weights on a synthetic ASCII
# corpus; batch 3: porter/trigram/fold rd0/rd2/
# categories/tokenchars on a synthetic non-ASCII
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
mkdir -p "$TMP/wrap"
ln -s "$PWD/src/fts.rt" "$TMP/wrap/fts.rt"
ln -s "$PWD/src/tokenizer.rt" "$TMP/wrap/tokenizer.rt"
printf 'pub mod fts;\npub mod tokenizer;\npub fn main() { fts::main(); }\n' \
  > "$TMP/wrap/root.rt"
"$RATTLE" build --crate-name fts_s2 --output "$TMP/fts_s2" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  fts_s2="$TMP/wrap/root.rt",core,std
OUT="$(FTS_S2_TMP="$TMP" "$TMP/fts_s2")"
echo "$OUT"
echo "$OUT" | grep -qx "alpha hits 1 -0.361092156 0 -0.305253163"
echo "$OUT" | grep -qx "fts selftest fails 0"
echo "$OUT" | grep -qx "fts selftest ok"
if echo "$OUT" | grep -q "^FAIL "; then
  echo "test_s2_fts: FAIL" >&2; exit 1
fi
echo "$OUT" | grep -E "^fts batch2 checks [0-9]+ fails 0$"
echo "$OUT" | grep -E "^fts batch3 checks [0-9]+ fails 0$"
echo "$OUT" | grep -E "^fts batch4 checks [0-9]+ fails 0$"
# S2/8 packed residency: heap-copy backing (true
# mmap not expressible in pure Rattle, bound in
# fts.rt header), trimmed blob resident << file
echo "$OUT" | grep -E "^packed-residency file [0-9]+ resident [0-9]+ blob [0-9]+ backing heap-copy rss-kb [0-9]+$"
echo "$OUT" | awk '/^packed-residency / { ok = ($5 * 4 < $3 && $7 <= $5 && $11 > 0) } END { exit !ok }'
DUCK_ORACLE="${DUCK_ORACLE:-$PWD/../_build/default/bin/duck_main.exe}"
printf '%s\n' "$OUT" > "$TMP/out.txt"
python3 - "$TMP" "$DUCK_ORACLE" "$TMP/fts_s2" <<'PYEOF'
import os, socket, sqlite3, struct, subprocess, sys, time

tmp, duck, rattle_bin = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(os.path.join(tmp, "out.txt")).read().splitlines()
diff = {}
diff3 = {}
snip4 = {}
sidecar_hex = sidecar3_hex = fingerprint = None
for line in lines:
    if line.startswith("diff "):
        parts = line.split()
        diff[parts[1]] = [
            (int(p.split(":")[0]), float(p.split(":")[1]))
            for p in parts[2:]
        ]
    elif line.startswith("diff3 "):
        parts = line.split()
        diff3[parts[1]] = [
            (p.rsplit(":", 1)[0], float(p.rsplit(":", 1)[1]))
            for p in parts[2:]
        ]
    elif line.startswith("snip4 "):
        _, label, rest = line.split(" ", 2)
        hid, text = rest.split("|", 1)
        snip4.setdefault(label, []).append((hid, text))
    elif line.startswith("oracle3-sidecar-hex "):
        sidecar3_hex = line.split()[1]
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

# ---- sqlite FTS5 batch-3 differential ----
# porter/trigram/fold/categories/tokenchars on
# the synthetic pdocs corpus (ids p0..p6)
pdocs = ["running runners run", "runs easily walking",
         "Café naïve résumé", "cafe plain angstrom",
         "hello yellow world", "Ångström œuvre ế",
         "foo-bar baz qux"]
specs3 = {
    "porter_running": ("porter", "running"),
    "porter_walking": ("porter", "walking"),
    "trigram_ell": ("trigram", "ell"),
    "trigram_hello": ("trigram", "hello"),
    "rd2_cafe": ("unicode61 remove_diacritics 2", "cafe"),
    "rd2_e": ("unicode61 remove_diacritics 2", "e"),
    "rd0_cafe": ("unicode61 remove_diacritics 0", "cafe"),
    "cat_cafe": ("unicode61 categories 'L* N*'", "cafe"),
    "tok_foobar": ("unicode61 tokenchars '-'", '"foo-bar"'),
    "cs_hello": ("trigram case_sensitive 1", "hello"),
    "cs_Hello": ("trigram case_sensitive 1", "Hello"),
    "ascii_cafe": ("ascii", "café"),
}
n3 = 0
for label, (spec, q) in specs3.items():
    con.execute("DROP TABLE IF EXISTS ft3")
    con.execute(
        "CREATE VIRTUAL TABLE ft3 USING fts5(body, tokenize='%s')"
        % spec.replace("'", "''"))
    con.executemany("INSERT INTO ft3(rowid, body) VALUES(?, ?)",
                    [(i + 1, d) for i, d in enumerate(pdocs)])
    rows = con.execute(
        "SELECT rowid - 1, bm25(ft3) FROM ft3 WHERE ft3 MATCH ?"
        " ORDER BY bm25(ft3), rowid", (q,)).fetchall()
    want = diff3[label]
    assert len(rows) == len(want), (label, rows, want)
    for (ord_, score), (wid, wscore) in zip(rows, want):
        assert "p%d" % ord_ == wid, (label, rows, want)
        assert abs(score - wscore) < 2e-9, (label, rows, want)
    n3 += 1
print(f"sqlite batch3 differential ok queries {n3}")

# ---- sqlite FTS5 batch-4 snippet/highlight ----
# synthetic sdocs corpus (ids s0..s4, title+body);
# snippet() marks/window + highlight() marks must
# match sqlite exactly, hit order included.
sdocs = [("fox report daily",
          "the quick brown fox jumps over the lazy dog alpha"),
         ("beta notes",
          "alpha beta gamma alpha beta delta epsilon zeta eta theta"),
         ("gamma",
          "one two three four five six seven eight nine ten alpha eleven"),
         ("plain", "nothing relevant here at all friend"),
         ("alpha alpha", "beta beta beta gamma")]
con.execute("CREATE VIRTUAL TABLE sft USING fts5(title, body)")
con.executemany(
    "INSERT INTO sft(rowid, title, body) VALUES(?, ?, ?)",
    [(i + 1, t, b) for i, (t, b) in enumerate(sdocs)])
snip_cases = {
    "snip_neg": ("alpha", "snippet(sft,-1,'[',']','...',5)"),
    "snip_col1": ("alpha", "snippet(sft,1,'[',']','...',5)"),
    "snip_phrase": ('"alpha beta"',
                    "snippet(sft,1,'[',']','...',4)"),
    "snip_or": ("alpha OR epsilon",
                "snippet(sft,-1,'[',']','...',8)"),
    "snip_long": ("alpha", "snippet(sft,1,'[',']','...',64)"),
    "snip_near": ("NEAR(alpha beta, 0)",
                  "snippet(sft,-1,'[',']','...',5)"),
    "snip_title": ("alpha", "snippet(sft,0,'[',']','...',3)"),
    "hl_alpha": ("alpha", "highlight(sft,1,'[',']')"),
    "hl_phrase": ('"alpha beta"', "highlight(sft,1,'[',']')"),
    "hl_or": ("alpha OR delta", "highlight(sft,1,'[',']')"),
    "hl_not": ("alpha NOT beta", "highlight(sft,1,'[',']')"),
    "hl_near": ("NEAR(alpha beta, 0)",
                "highlight(sft,1,'[',']')"),
    "hl_prefix": ("alph*", "highlight(sft,0,'[',']')"),
    "hl_filter": ("title: alpha", "highlight(sft,1,'[',']')"),
    "hl_or_branch": ("(alpha AND zeta) OR delta",
                     "highlight(sft,1,'[',']')"),
}
n4 = 0
for label, (q, fn) in snip_cases.items():
    rows = con.execute(
        f"SELECT rowid - 1, {fn} FROM sft WHERE sft MATCH ?"
        " ORDER BY bm25(sft), rowid", (q,)).fetchall()
    want = snip4[label]
    assert len(rows) == len(want), (label, rows, want)
    for (ord_, text), (hid, wtext) in zip(rows, want):
        assert "s%d" % ord_ == hid and text == wtext, \
            (label, rows, want)
    n4 += 1
print(f"sqlite batch4 snippet/highlight differential ok cases {n4}")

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
    out = {}
    for _ in range(varint()):
        name = string()
        blob_len = varint()
        out[name] = payload[pos:pos + blob_len]
        pos += blob_len
    assert pos == len(payload)
    return out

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
r = parse_blob(parse_sidecar(rattle_raw)["docs_fts"])
assert r[3] == fingerprint, r[3]
r3 = {name: parse_blob(blob) for name, blob in
      parse_sidecar(bytes.fromhex(sidecar3_hex)).items()}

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
    call("create_table", "pdocs", "id", "body")
    for i, body in enumerate(pdocs):
        call("row_put", "pdocs", f"Tp{i}", f"T{body}")
    for name, spec in [
            ("p_porter", "porter"),
            ("p_trigram", "trigram"),
            ("p_rd2", "unicode61 remove_diacritics 2"),
            ("p_rd0", "unicode61 remove_diacritics 0"),
            ("p_cat", "unicode61 categories 'L* N*'"),
            ("p_tok", "unicode61 tokenchars '-'"),
            ("p_cs", "trigram case_sensitive 1"),
            ("p_ascii", "ascii")]:
        call("fts_create", name, "pdocs", "body", spec)
    oracle3 = {}
    for label, index, q in [
            ("porter_running", "p_porter", "running"),
            ("porter_walking", "p_porter", "walking"),
            ("trigram_ell", "p_trigram", "ell"),
            ("trigram_hello", "p_trigram", "hello"),
            ("rd2_cafe", "p_rd2", "cafe"),
            ("rd2_e", "p_rd2", "e"),
            ("rd0_cafe", "p_rd0", "cafe"),
            ("cat_cafe", "p_cat", "cafe"),
            ("tok_foobar", "p_tok", "foo-bar"),
            ("cs_hello", "p_cs", "hello"),
            ("cs_Hello", "p_cs", "Hello"),
            ("ascii_cafe", "p_ascii", "café")]:
        out = call("fts_bm25", index, q, "100")
        count, ncols = int(out[2]), int(out[3])
        hits = []
        at = 4
        for _ in range(count):
            score = float(out[at]); at += 1
            cells = out[at:at + ncols]; at += ncols
            assert cells[0].startswith("T"), cells
            hits.append((cells[0][1:], score))
        oracle3[label] = hits
    s.close()
finally:
    proc.terminate()
    proc.wait(timeout=10)

o_blobs = parse_sidecar(open(db + ".ftsidx", "rb").read())
o_blob = o_blobs["docs_fts"]
o = parse_blob(o_blob)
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

# batch 3: per-index sidecar bytes + search order/score
assert set(o_blobs) == set(r3), (sorted(o_blobs), sorted(r3))
for name in sorted(o_blobs):
    oo = parse_blob(o_blobs[name])
    rr = r3[name]
    assert oo[:4] == rr[:4], (name, oo[:4], rr[:4])
    assert oo[4] is not None and rr[4] is None, (name, oo[4], rr[4])
    assert oo[5] == rr[5] and oo[6] == rr[6], name
    assert oo[7] == rr[7], name
for label, hits in oracle3.items():
    want = diff3[label]
    assert len(hits) == len(want), (label, hits, want)
    for (hid, score), (wid, wscore) in zip(hits, want):
        assert hid == wid, (label, hits, want)
        assert abs(score - wscore) < 2e-9, (label, hits, want)
print(f"ocaml batch3 differential ok indexes {len(o_blobs)} "
      f"queries {len(oracle3)} (sidecar suffix byte-identical, "
      f"trust stat daemon-only)")

# Rattle reads the OCaml sidecar in place: trust
# path, demote to packed, packed search
env = dict(os.environ, FTS_S2_TMP=tmp, FTS_S2_ORACLE_DB=db)
out = subprocess.run([rattle_bin], env=env,
                     capture_output=True, text=True)
assert out.returncode == 0, out.stdout[-2000:] + out.stderr
olines = {}
for line in out.stdout.splitlines():
    if line.startswith("oracle3 "):
        parts = line.split()
        olines[parts[1]] = [
            (p.rsplit(":", 1)[0], float(p.rsplit(":", 1)[1]))
            for p in parts[2:]]
    elif line.startswith("oracle3-"):
        olines[line.split()[0]] = line
for label in ["porter_running", "trigram_ell", "rd2_cafe"]:
    assert olines[label] == diff3[label], (label, olines[label])
assert [h[0] for h in olines["docs_alpha"]] == ["k1", "k0"]
assert "source sidecar persisted 1" in olines["oracle3-stats"], olines
assert olines["oracle3-demote"] == \
    "oracle3-demote 1 packed 1 hits k1,k0", olines
print("ocaml sidecar trust/demote/packed read ok")
PYEOF
echo "test_s2_fts: ok"
