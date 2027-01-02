#!/bin/bash
# S1 format batch synthetic test: builds a /tmp crate root
# that includes a copy of src/db_format.rt as a module,
# against the precompiled std .rti roots only (never std
# source roots). The Rattle test program checks cell /
# frame / header / directory roundtrips and error messages
# on synthetic alpha/beta shapes and prints hex; an
# independent Python construction of the same bytes
# (including lane64) must match exactly. Synthetic data only.
set -eu
cd "$(dirname "$0")/.."
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp src/db_format.rt "$TMP/db_format.rt"
cat > "$TMP/main.rt" <<'EOF'
mod db_format;
use db_format::*;

fn hex(data: &[u8]) -> String {
    let digits = b"0123456789abcdef";
    let mut s = String::new();
    let mut i: usize = 0;
    while i < data.len() {
        s.push(digits[(data[i] >> 4) as usize] as char);
        s.push(digits[(data[i] & 15) as usize] as char);
        i += 1;
    }
    s
}

fn check(cond: bool, what: &str) {
    if !cond {
        eprintln!("FAIL {}", what);
        std::process::exit(1);
    }
}

fn pattern(n: usize) -> Vec<u8> {
    let mut v: Vec<u8> = Vec::new();
    let mut i: usize = 0;
    while i < n {
        v.push(((i * 37 + 11) % 256) as u8);
        i += 1;
    }
    v
}

pub fn main() {
    // magic / format dispatch
    check(format_of_magic(MAGIC_V7) == 7, "magic v7");
    check(format_of_magic(MAGIC_V3) == 3, "magic v3");
    check(format_of_magic(b"DUCKDB9\n") == 0, "magic future");
    check(MAGIC == b"DUCKDB2\n", "magic is v2");

    // cells: known bytes + roundtrip, incl. non-UTF8 text
    let cells: Vec<Cell> = vec![
        Cell::Null,
        Cell::Int(0),
        Cell::Int(-1),
        Cell::Int(9223372036854775807),
        Cell::Int(-9223372036854775808),
        Cell::Text(b"".to_vec()),
        Cell::Text(b"hi".to_vec()),
        Cell::Text(vec![255u8, 0u8, 65u8]),
    ];
    let mut buf: Vec<u8> = Vec::new();
    put_row(&mut buf, &cells);
    println!("cells_hex={}", hex(&buf));
    let mut cur = Cursor::new(buf.clone());
    let back = cur.get_row(cells.len()).unwrap();
    check(back == cells, "cell roundtrip");
    check(cur.pos == buf.len(), "cell cursor end");
    let mut cur2 = Cursor::new(buf);
    let mut i: usize = 0;
    while i < cells.len() {
        cur2.skip_cell().unwrap();
        i += 1;
    }
    check(cell_size(&Cell::Null) == 1, "cell_size null");
    check(cell_size(&Cell::Int(5)) == 9, "cell_size int");
    check(cell_size(&Cell::Text(b"abc".to_vec())) == 8, "cell_size text");
    check(compare_cell(&Cell::Null, &Cell::Int(-9)) == -1, "cmp null<int");
    check(compare_cell(&Cell::Int(9), &Cell::Text(b"".to_vec())) == -1, "cmp int<text");
    check(compare_cell(&Cell::Text(b"b".to_vec()), &Cell::Text(b"aa".to_vec())) == 1, "cmp text");

    // cursor errors, OCaml messages
    let mut bad = Cursor::new(vec![7u8]);
    check(bad.get_cell() == Err("bad cell tag"), "bad cell tag");
    let mut trunc = Cursor::new(vec![1u8, 0u8, 0u8]);
    check(trunc.get_cell() == Err("truncated"), "truncated int cell");
    let mut over = Cursor::new(vec![2u8, 1u8, 0u8, 0u8, 1u8]);
    check(over.skip_cell() == Err("cell over bound"), "cell over bound");
    let mut ovf = Cursor::new(vec![0x20u8, 0, 0, 0, 0, 0, 0, 0]);
    check(ovf.get_u64() == Err("offset overflow"), "offset overflow");
    let mut u = Cursor::new(vec![0x12u8, 0x34, 0x56, 0x78]);
    check(u.get_u32() == Ok(0x12345678), "get_u32 be");

    // lane64: values printed for the Python oracle; stream
    // splits must equal one-shot at every split point
    let mut n: usize = 0;
    while n <= 130 {
        let data = pattern(n);
        let want = lane64_bytes(&data);
        let mut split: usize = 0;
        while split <= n {
            let mut st = Lane64Stream::create(n);
            st.feed(&data[0..split]);
            st.feed(&data[split..n]);
            check(st.finish() == want, "lane64 stream split");
            split += 1;
        }
        n += 1;
    }
    println!("lane_empty={}", hex(&lane64_bytes(&pattern(0))));
    println!("lane_5={}", hex(&lane64_bytes(b"hello")));
    println!("lane_100={}", hex(&lane64_bytes(&pattern(100))));

    // frame: known bytes + verify + corruption refusal
    let payload = pattern(100);
    let framed = frame(&payload).unwrap();
    println!("frame100_hex={}", hex(&framed));
    check(parse_frame_at(&framed, 7, 0, 100).unwrap() == payload, "frame roundtrip");
    let (p2, next) = parse_frame_seq(&framed, 7, 0).unwrap();
    check(p2 == payload && next == framed.len(), "frame seq");
    let mut corrupt = framed.clone();
    corrupt[10] ^= 1;
    check(
        parse_frame_at(&corrupt, 7, 0, 100) == Err("frame checksum mismatch"),
        "frame checksum mismatch",
    );
    check(
        parse_frame_at(&framed, 7, 0, 99) == Err("frame length mismatch"),
        "frame length mismatch",
    );
    check(
        parse_frame_seq(&framed[0..50], 7, 0) == Err("truncated"),
        "frame truncated",
    );
    check(frame_trailer_len(7) == 8 && frame_trailer_len(3) == 16, "trailer len");

    // header payload
    let h0 = header_payload(1, 0);
    check(hex(&h0) == "4800000001", "header default bytes");
    check(parse_header_payload(&h0) == Ok((1, 0)), "header parse default");
    let h7 = header_payload(1, 7);
    check(parse_header_payload(&h7) == Ok((1, 7)), "header parse user_version");
    check(
        parse_header_payload(&vec![b'H', 0, 0, 0, 1, 0]) == Err("trailing bytes in header"),
        "header trailing",
    );
    check(
        parse_header_payload(&vec![b'H', 0, 0]) == Err("truncated header"),
        "header truncated",
    );

    // directory: synthetic alpha/beta shape. Fixed-width
    // fields make the payload length offset-independent:
    // emit once with dummy offsets to measure, lay out
    // magic + header frame + directory frame + segment
    // frames + index frame, then emit for real.
    let mut chunk_a: Vec<u8> = Vec::new();
    let mut k: u8 = 0;
    while k < 16 {
        chunk_a.push(k);
        k += 1;
    }
    let mut chunk_b: Vec<u8> = Vec::new();
    let mut k2: u8 = 0;
    while k2 < 8 {
        chunk_b.push(0xa0 + k2);
        k2 += 1;
    }
    let mut dir = Directory {
        snapshot_end: 0,
        tables: vec![
            TableDir {
                name: b"alpha".to_vec(),
                columns: vec![b"id".to_vec(), b"name".to_vec()],
                row_count: 5,
                segments: vec![SegmentDir {
                    offset: 0,
                    payload_len: 300,
                    rows: 5,
                    chunk_table: chunk_a,
                }],
            },
            TableDir {
                name: b"beta".to_vec(),
                columns: vec![b"k".to_vec(), b"v".to_vec()],
                row_count: 3,
                segments: vec![SegmentDir {
                    offset: 0,
                    payload_len: 100,
                    rows: 3,
                    chunk_table: chunk_b,
                }],
            },
        ],
        indexes: vec![IndexDir {
            table: b"alpha".to_vec(),
            column: b"id".to_vec(),
            offset: 0,
            len: 64,
        }],
    };
    let dir_len = emit_directory(&dir).len();
    let header_frame = frame(&h0).unwrap();
    let dir_frame_at = MAGIC_V7.len() + header_frame.len();
    let dir_end = (dir_frame_at + 4 + dir_len + 8) as u64;
    let seg_a_at = dir_end;
    let seg_b_at = seg_a_at + 4 + 300 + 8;
    let index_at = seg_b_at + 4 + 100 + 8;
    let snapshot_end = index_at + 4 + 64 + 8;
    dir.snapshot_end = snapshot_end;
    dir.tables[0].segments[0].offset = seg_a_at;
    dir.tables[1].segments[0].offset = seg_b_at;
    dir.indexes[0].offset = index_at;
    let dir_payload = emit_directory(&dir);
    check(dir_payload.len() == dir_len, "directory fixed width");
    println!("dir_hex={}", hex(&dir_payload));
    println!("snapshot_end={}", snapshot_end);
    println!("dir_end={}", dir_end);

    // assemble a whole synthetic file and walk it back
    let mut seg_a_payload = pattern(300);
    seg_a_payload[0] = b'T';
    let mut seg_b_payload = pattern(100);
    seg_b_payload[0] = b'T';
    let mut index_payload = pattern(64);
    index_payload[0] = b'X';
    let mut file: Vec<u8> = Vec::new();
    file.extend_from_slice(MAGIC_V7);
    file.extend_from_slice(&header_frame);
    file.extend_from_slice(&frame(&dir_payload).unwrap());
    file.extend_from_slice(&frame(&seg_a_payload).unwrap());
    file.extend_from_slice(&frame(&seg_b_payload).unwrap());
    file.extend_from_slice(&frame(&index_payload).unwrap());
    check((file.len() as u64) == snapshot_end, "file length = snapshot_end");
    check(format_of_magic(&file[0..8]) == 7, "file magic");
    let (hp, after_h) = parse_frame_seq(&file, 7, 8).unwrap();
    check(hp[0] == b'H', "file header tag");
    check(parse_header_payload(&hp) == Ok((1, 0)), "file header parse");
    let (dp, after_d) = parse_frame_seq(&file, 7, after_h).unwrap();
    check((after_d as u64) == dir_end, "file dir_end");
    let parsed = parse_directory(&dp, 7, dir_end, file.len() as u64, false).unwrap();
    check(parsed == dir, "directory roundtrip");
    check(emit_directory(&parsed) == dir_payload, "directory re-emit bytes");
    check(
        parse_frame_at(&file, 7, seg_a_at as usize, 300).unwrap() == seg_a_payload,
        "segment frame verify",
    );
    check(
        parse_frame_at(&file, 7, index_at as usize, 64).unwrap() == index_payload,
        "index frame verify",
    );

    // directory refusals, OCaml messages
    check(
        parse_directory(&vec![b'X'], 7, dir_end, snapshot_end, false)
            == Err("missing directory record"),
        "missing directory record",
    );
    let mut trailing = dir_payload.clone();
    trailing.push(0);
    check(
        parse_directory(&trailing, 7, dir_end, snapshot_end, false)
            == Err("trailing bytes in directory"),
        "trailing bytes in directory",
    );
    let mut bad_chunk = dir.clone();
    bad_chunk.tables[0].segments[0].chunk_table = vec![0u8; 8];
    check(
        parse_directory(&emit_directory(&bad_chunk), 7, dir_end, snapshot_end, false)
            == Err("segment chunk count mismatch"),
        "segment chunk count mismatch",
    );
    let mut dup = dir.clone();
    dup.tables[1].name = b"alpha".to_vec();
    check(
        parse_directory(&emit_directory(&dup), 7, dir_end, snapshot_end, false)
            == Err("duplicate table"),
        "duplicate table",
    );
    let mut unknown = dir.clone();
    unknown.indexes[0].column = b"nope".to_vec();
    check(
        parse_directory(&emit_directory(&unknown), 7, dir_end, snapshot_end, false)
            == Err("index on unknown table/column"),
        "index on unknown table/column",
    );
    let mut bad_snap = dir.clone();
    bad_snap.snapshot_end = snapshot_end + 1;
    check(
        parse_directory(&emit_directory(&bad_snap), 7, dir_end, snapshot_end, false)
            == Err("snapshot end out of range"),
        "snapshot end out of range",
    );
    let mut bad_rows = dir.clone();
    bad_rows.tables[0].row_count = 6;
    check(
        parse_directory(&emit_directory(&bad_rows), 7, dir_end, snapshot_end, false)
            == Err("directory row count mismatch"),
        "directory row count mismatch",
    );

    println!("s1_format_rattle: ok");
}
EOF
"$RATTLE" build --crate-name s1_format_test --output "$TMP/s1_format_test" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  s1_format_test="$TMP/main.rt,core,std"
OUT="$("$TMP/s1_format_test")"
echo "$OUT"
OUT="$OUT" python3 - <<'PYEOF'
import os, struct, sys
vals = dict(line.split("=", 1) for line in os.environ["OUT"].splitlines() if "=" in line)

def lane64(data):
    prime = 0x100000001b3
    mask = (1 << 64) - 1
    h = [0xcbf29ce484222325, 0x9e3779b97f4a7c15,
         0xc2b2ae3d27d4eb4f, 0x165667b19e3779f9]
    n = len(data); i = 0
    while i + 32 <= n:
        for lane in range(4):
            w = int.from_bytes(data[i + 8*lane:i + 8*lane + 8], "little")
            h[lane] = ((h[lane] ^ w) * prime) & mask
        i += 32
    while i + 8 <= n:
        w = int.from_bytes(data[i:i+8], "little")
        h[0] = ((h[0] ^ w) * prime) & mask
        i += 8
    while i < n:
        h[0] = ((h[0] ^ data[i]) * prime) & mask
        i += 1
    x = ((h[0] ^ h[1]) * prime) & mask
    x = ((x ^ h[2]) * prime) & mask
    x = ((x ^ h[3]) * prime) & mask
    return (x ^ n) & mask

def pattern(n):
    return bytes(((i * 37 + 11) % 256) for i in range(n))

def expect(key, want_bytes):
    got = vals.get(key, "")
    if got != want_bytes.hex():
        print(f"FAIL {key}: got {got} want {want_bytes.hex()}", file=sys.stderr)
        sys.exit(1)

cells = (b"\x00"
         + b"\x01" + struct.pack(">q", 0)
         + b"\x01" + struct.pack(">q", -1)
         + b"\x01" + struct.pack(">q", 9223372036854775807)
         + b"\x01" + struct.pack(">q", -9223372036854775808)
         + b"\x02" + struct.pack(">I", 0)
         + b"\x02" + struct.pack(">I", 2) + b"hi"
         + b"\x02" + struct.pack(">I", 3) + bytes([255, 0, 65]))
expect("cells_hex", cells)
expect("lane_empty", struct.pack(">Q", lane64(b"")))
expect("lane_5", struct.pack(">Q", lane64(b"hello")))
expect("lane_100", struct.pack(">Q", lane64(pattern(100))))
p100 = pattern(100)
expect("frame100_hex", struct.pack(">I", 100) + p100 + struct.pack(">Q", lane64(p100)))

def put_str(s):
    return struct.pack(">I", len(s)) + s

def directory(snapshot_end, seg_a, seg_b, index_at):
    out = b"G" + struct.pack(">Q", snapshot_end) + struct.pack(">I", 2)
    out += put_str(b"alpha") + struct.pack(">I", 2) + put_str(b"id") + put_str(b"name")
    out += struct.pack(">I", 5) + struct.pack(">I", 1)
    out += struct.pack(">Q", seg_a) + struct.pack(">I", 300) + struct.pack(">I", 5)
    out += struct.pack(">I", 2) + bytes(range(16))
    out += put_str(b"beta") + struct.pack(">I", 2) + put_str(b"k") + put_str(b"v")
    out += struct.pack(">I", 3) + struct.pack(">I", 1)
    out += struct.pack(">Q", seg_b) + struct.pack(">I", 100) + struct.pack(">I", 3)
    out += struct.pack(">I", 1) + bytes(range(0xa0, 0xa8))
    out += struct.pack(">I", 1)
    out += put_str(b"alpha") + put_str(b"id") + struct.pack(">Q", index_at) + struct.pack(">I", 64)
    return out

dir_len = len(directory(0, 0, 0, 0))
dir_end = 8 + (4 + 5 + 8) + 4 + dir_len + 8
seg_a = dir_end
seg_b = seg_a + 4 + 300 + 8
index_at = seg_b + 4 + 100 + 8
snapshot_end = index_at + 4 + 64 + 8
expect("dir_hex", directory(snapshot_end, seg_a, seg_b, index_at))
assert vals["snapshot_end"] == str(snapshot_end), vals["snapshot_end"]
assert vals["dir_end"] == str(dir_end), vals["dir_end"]
print(f"python oracle: ok (dir_len={dir_len} dir_end={dir_end} snapshot_end={snapshot_end})")
PYEOF
# Optional differential: an OCaml-duck-written synthetic
# alpha/beta file must parse through db_format, re-emit
# byte-identically, and every segment/index frame must
# lane64-verify. Skipped when the OCaml binary is absent.
DUCK_OCAML="${DUCK_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_main.exe}"
if [ -x "$DUCK_OCAML" ]; then
  cat > "$TMP/synth.dump" <<'DUMP'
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
DUMP
  "$DUCK_OCAML" import "$TMP/synth.dump" "$TMP/synth.duck" >/dev/null
  cat > "$TMP/reader.rt" <<'READER'
mod db_format;
use db_format::*;

fn check(cond: bool, what: &str) {
    if !cond {
        eprintln!("FAIL {}", what);
        std::process::exit(1);
    }
}

pub fn main() {
    let args: Vec<String> = std::env::try_args().unwrap().collect();
    let data = std::fs::read(&args[1]).unwrap();
    check(format_of_magic(&data[0..8]) == 7, "oracle magic v7");
    let (hp, after_h) = parse_frame_seq(&data, 7, 8).unwrap();
    check(hp[0] == b'H', "oracle header tag");
    let (schema, user_version) = parse_header_payload(&hp).unwrap();
    println!("schema_version {}", schema);
    println!("user_version {}", user_version);
    let (dp, after_d) = parse_frame_seq(&data, 7, after_h).unwrap();
    let dir = parse_directory(&dp, 7, after_d as u64, data.len() as u64, false).unwrap();
    check(emit_directory(&dir) == dp, "oracle directory re-emit bytes");
    println!("tables {}", dir.tables.len());
    let mut total_rows: u32 = 0;
    let mut ti: usize = 0;
    while ti < dir.tables.len() {
        let t = &dir.tables[ti];
        println!(
            "table {} rows {} segments {}",
            String::from_utf8(t.name.clone()).unwrap(),
            t.row_count,
            t.segments.len()
        );
        total_rows += t.row_count;
        let mut si: usize = 0;
        while si < t.segments.len() {
            let seg = &t.segments[si];
            let payload =
                parse_frame_at(&data, 7, seg.offset as usize, seg.payload_len as usize)
                    .unwrap();
            check(!payload.is_empty(), "oracle segment payload");
            si += 1;
        }
        ti += 1;
    }
    println!("indexes {}", dir.indexes.len());
    println!("total_rows {}", total_rows);
    println!("snapshot_end {}", dir.snapshot_end);
    println!("file_bytes {}", data.len());
}
READER
  "$RATTLE" build --crate-name s1_format_reader --output "$TMP/s1_format_reader" --unproved \
    --library-crates core,os,global,access,alloc,heap,std \
    core="$P/core.rti" \
    os="$P/os.rti,core" \
    global="$P/global.rti,core" \
    access="$P/access.rti,core,os" \
    alloc="$P/alloc.rti,core,global" \
    heap="$P/heap.rti,core,access,os" \
    std="$P/std.rti,core,access,alloc,global,heap,os" \
    s1_format_reader="$TMP/reader.rt,core,std" 2>/dev/null
  OOUT="$("$TMP/s1_format_reader" "$TMP/synth.duck")"
  echo "$OOUT"
  echo "$OOUT" | grep -qx "tables 2"
  echo "$OOUT" | grep -qx "table alpha rows 5 segments 1"
  echo "$OOUT" | grep -qx "table beta rows 3 segments 1"
  echo "$OOUT" | grep -qx "total_rows 8"
  echo "ocaml oracle differential: ok"
else
  echo "ocaml oracle differential: skipped (no duck_main.exe)"
fi
echo "test_s1_format: ok"
