#!/bin/bash
# S1 persistence batch synthetic test: builds a /tmp
# crate root that includes copies of src/db_format.rt,
# src/db_engine.rt and src/db_persist.rt as modules,
# against the precompiled std .rti roots only (never
# std source roots). The Rattle program self-checks
# the compact codec, MD5, segment/index payload
# codecs (P/U/V/W plus retired X/Y/Z), snapshot
# plan, preserving/reuse layout, base-digest flip
# and identical-rename rebind, symlink/read-only/
# windows guards, cross-file txn recovery,
# DUCKDB1/2/3 decode + migration, ack seam, lazy
# snapshot +
# overlay reads, FK enforcement, change feed,
# save/load/append/compaction IO and torn vs
# complete-invalid tail judgement on synthetic
# alpha/beta/project/session shapes, and writes
# rattle.duck / rattle_compact.duck for the oracle.
# Fix S4 adds integrity multi-issue lists, segment
# salvage / recover, and load_no_migrate vs the
# migrating load, with synthetic corrupt fixtures
# (multi-segment, chunk table, truncated snapshot,
# journal semantic/bad-length, torn, bad magic,
# future format, legacy v1 / segmented v0) diffed
# line-for-line against the OCaml oracle.
# Differential: the OCaml duck oracle imports the
# same synthetic dump; its file must load in Rattle
# with identical rows, be byte-identical to the
# Rattle snapshot save of the same logical db, and
# stay row-identical after OCaml vacuum (compaction)
# and after a Rattle journal append + OCaml dump.
# Skipped when the OCaml binary is absent; the
# self-check always runs. Synthetic data only.
set -eu
cd "$(dirname "$0")/.."
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp src/db_format.rt "$TMP/db_format.rt"
cp src/db_engine.rt "$TMP/db_engine.rt"
cp src/db_persist.rt "$TMP/db_persist.rt"
cat > "$TMP/main.rt" <<'EOF'
mod db_format;
mod db_engine;
mod db_persist;
use db_engine::*;
use db_format::Cell;
use db_persist::*;

#[derive(Drop)]
struct Checker {
    passed: usize,
    failed: usize,
}

impl Checker {
    fn check(&mut self, cond: bool, what: &str) {
        if cond {
            self.passed += 1;
        } else {
            self.failed += 1;
            eprintln!("FAIL {}", what);
        }
    }
}

fn txt(s: &[u8]) -> Cell {
    Cell::Text(s.to_vec())
}

fn row2(a: i64, b: &[u8]) -> Vec<Cell> {
    vec![Cell::Int(a), txt(b)]
}

fn cols2() -> Vec<Vec<u8>> {
    vec![b"id".to_vec(), b"name".to_vec()]
}

fn cell_str(cell: &Cell) -> String {
    match cell {
        Cell::Null => String::from("NULL"),
        Cell::Int(i) => format!("{}", i),
        Cell::Text(s) => String::from_utf8_lossy(s).into_owned(),
    }
}

fn print_rows(pdb: &mut PersistDb) {
    let names = table_names(&pdb.db);
    let mut i: usize = 0;
    while i < names.len() {
        let rows = p_select_all(pdb, &names[i]).unwrap();
        let mut r: usize = 0;
        while r < rows.len() {
            let mut line = format!(
                "ROW {}",
                String::from_utf8_lossy(&names[i])
            );
            let mut j: usize = 0;
            while j < rows[r].len() {
                line.push(' ');
                line.push_str(&cell_str(&rows[r][j]));
                j += 1;
            }
            println!("{}", line);
            r += 1;
        }
        i += 1;
    }
}

// Directory of a segmented file, for corrupt-fixture
// offsets (header frame at 8, directory frame next).
fn dir_of(data: &[u8]) -> db_format::Directory {
    let (_header, pos) = parse_frame_seq_any(data, 7, 8).unwrap();
    let (payload, dir_end) =
        parse_frame_seq_any(data, 7, pos).unwrap();
    db_format::parse_directory(
        &payload,
        7,
        dir_end as u64,
        data.len() as u64,
        true,
    )
    .unwrap()
}

fn find_subslice(data: &[u8], needle: &[u8]) -> usize {
    let mut i: usize = 0;
    while i + needle.len() <= data.len() {
        if &data[i..i + needle.len()] == needle {
            return i;
        }
        i += 1;
    }
    usize::MAX
}

// Sorted Y/Z payload builders (synthetic fixtures).
fn build_sorted_block(
    entries: &[(i64, u64, Vec<u8>, u32)],
    covering: bool,
) -> Vec<u8> {
    use crate::db_format::{put_cell, put_u64};
    let mut encoded: Vec<Vec<u8>> = Vec::new();
    let mut i: usize = 0;
    while i < entries.len() {
        let mut e: Vec<u8> = Vec::new();
        put_cell(&mut e, &Cell::Int(entries[i].0));
        put_u64(&mut e, entries[i].1);
        db_format::put_u32(&mut e, entries[i].2.len() as u32);
        if covering {
            let sum = fnv1a64(&entries[i].2);
            let mut k: usize = 0;
            while k < 8 {
                e.push((sum >> (56 - 8 * k)) as u8);
                k += 1;
            }
        } else {
            e.extend_from_slice(&md5(&entries[i].2)[0..4]);
        }
        db_format::put_u32(&mut e, entries[i].3);
        if covering {
            put_cell_meta_wide(
                &mut e,
                &Cell::Text(format!("m{}", entries[i].0).into_bytes()),
            );
        }
        encoded.push(e);
        i += 1;
    }
    let mut block: Vec<u8> = Vec::new();
    db_format::put_u32(&mut block, entries.len() as u32);
    let mut rel = 4 + 4 * entries.len();
    let mut i: usize = 0;
    while i < encoded.len() {
        db_format::put_u32(&mut block, rel as u32);
        rel += encoded[i].len();
        i += 1;
    }
    let mut i: usize = 0;
    while i < encoded.len() {
        block.extend_from_slice(&encoded[i]);
        i += 1;
    }
    block
}

fn build_sorted_payload(
    mode: u8,
    block: &[u8],
    meta_cols: u32,
    n: u32,
) -> Vec<u8> {
    use crate::db_format::{put_cell, put_str};
    // Directory entry: first/last wide keys, offset,
    // len, block checksum (16 MD5 for Y, 8 fnv Z).
    let mut dir: Vec<u8> = Vec::new();
    put_cell(&mut dir, &Cell::Int(0));
    put_cell(&mut dir, &Cell::Int(1));
    // Header length depends on meta_cols presence.
    let mut header_probe: Vec<u8> = vec![mode];
    put_str(&mut header_probe, b"alpha");
    put_str(&mut header_probe, b"id");
    db_format::put_u32(&mut header_probe, n);
    db_format::put_u32(&mut header_probe, 512);
    db_format::put_u32(&mut header_probe, 1);
    let dir_len = dir.len()
        + 4
        + 4
        + if mode == b'Y' { 16 } else { 8 };
    db_format::put_u32(&mut header_probe, dir_len as u32);
    if mode != b'Y' {
        db_format::put_u32(&mut header_probe, meta_cols);
    }
    let blk_offset = header_probe.len() + 16 + dir_len;
    db_format::put_u32(&mut dir, blk_offset as u32);
    db_format::put_u32(&mut dir, block.len() as u32);
    if mode == b'Y' {
        dir.extend_from_slice(&md5(block));
    } else {
        let sum = fnv1a64(block);
        let mut k: usize = 0;
        while k < 8 {
            dir.push((sum >> (56 - 8 * k)) as u8);
            k += 1;
        }
    }
    assert!(dir.len() == dir_len);
    let mut payload = header_probe;
    let mut digest_input = payload.clone();
    digest_input.extend_from_slice(&dir);
    payload.extend_from_slice(&md5(&digest_input));
    payload.extend_from_slice(&dir);
    payload.extend_from_slice(block);
    payload
}

fn main() {
    let args: Vec<String> = std::env::try_args().unwrap().collect();
    let mode = args[1].clone();
    if mode == "dumpfile" {
        let mut pdb = load(&args[2]).unwrap();
    print_rows(&mut pdb);
        return;
    }
    // Oracle-CLI-shaped modes for the shell
    // differential: integrity prints report lines
    // (exit 1 when not ok), recover prints dropped
    // lines + the recovered-rows line.
    if mode == "integrity" {
        match integrity_check_file(&args[2]) {
            Ok(report) => {
                let lines = integrity_report_to_lines(&report);
                let mut i: usize = 0;
                while i < lines.len() {
                    println!("{}", lines[i]);
                    i += 1;
                }
                if !report.ok {
                    std::process::exit(1);
                }
            }
            Err(e) => {
                println!("Error: {}", e.message);
                std::process::exit(1);
            }
        }
        return;
    }
    if mode == "recover" {
        match recover_file(&args[2], &args[3]) {
            Ok(report) => {
                let lines = recover_report_to_lines(&report);
                let mut i: usize = 0;
                while i < lines.len() {
                    println!("{}", lines[i]);
                    i += 1;
                }
                println!(
                    "recovered {} rows into {}",
                    report.rows_recovered, args[3]
                );
            }
            Err(e) => {
                println!("Error: {}", e.message);
                std::process::exit(1);
            }
        }
        return;
    }
    // mode == "selftest", args[2] = work dir
    let dir = args[2].clone();
    let mut c = Checker { passed: 0, failed: 0 };

    // ---- compact codec ----
    let cells = vec![
        Cell::Null,
        Cell::Int(0),
        Cell::Int(127),
        Cell::Int(128),
        Cell::Int(-128),
        Cell::Int(-129),
        Cell::Int(32767),
        Cell::Int(-32768),
        Cell::Int(i64::MAX),
        Cell::Int(i64::MIN),
        txt(b""),
        txt(b"hello"),
        Cell::Text(vec![b'x'; 239]),
        Cell::Text(vec![b'y'; 240]),
        Cell::Text(vec![b'z'; 300]),
    ];
    let mut i: usize = 0;
    while i < cells.len() {
        let mut buf: Vec<u8> = Vec::new();
        put_cell_compact(&mut buf, &cells[i]);
        c.check(buf.len() == cell_compact_size(&cells[i]), "compact size");
        let mut cur = db_format::Cursor::new(buf);
        c.check(
            get_cell_compact(&mut cur).unwrap() == cells[i],
            "compact roundtrip",
        );
        i += 1;
    }
    c.check(int_byte_count(127) == 1 && int_byte_count(128) == 2, "int width +");
    c.check(int_byte_count(-128) == 1 && int_byte_count(-129) == 2, "int width -");
    let mut bad = db_format::Cursor::new(vec![10u8]);
    c.check(
        get_cell_compact(&mut bad) == Err("bad compact cell tag"),
        "reserved tag corrupt",
    );
    let mut over = db_format::Cursor::new(vec![0xffu8; 11]);
    c.check(
        get_uvarint(&mut over) == Err("varint overflow"),
        "varint overflow",
    );
    let mut zz: Vec<u8> = Vec::new();
    put_zigzag(&mut zz, -123456789);
    let mut cur = db_format::Cursor::new(zz);
    c.check(get_zigzag(&mut cur).unwrap() == -123456789, "zigzag roundtrip");

    // ---- MD5 vectors ----
    c.check(
        hex_of(&md5(b"")) == "d41d8cd98f00b204e9800998ecf8427e",
        "md5 empty",
    );
    c.check(
        hex_of(&md5(b"abc")) == "900150983cd24fb0d6963f7d28e17f72",
        "md5 abc",
    );
    c.check(
        hex_of(&md5(b"The quick brown fox jumps over the lazy dog"))
            == "9e107d9d372bb6826bd81d3542a419d6",
        "md5 fox",
    );

    // ---- segment payload ----
    let seg_rows = vec![row2(0, b"n0"), row2(1, b"n1"), row2(2, b"n2")];
    let (payload, spans) = emit_segment_payload(&seg_rows, 0, 3);
    c.check(payload[0] == b'S' && payload.len() == 23, "segment payload len");
    let (back, back_spans) =
        parse_segment_payload(&payload, 2, 3).unwrap();
    c.check(back == seg_rows && back_spans == spans, "segment roundtrip");
    c.check(
        parse_segment_payload(&payload, 2, 2)
            == Err(String::from("segment row count mismatch")),
        "segment count mismatch",
    );
    let mut trailing = payload.clone();
    trailing.push(0);
    c.check(
        parse_segment_payload(&trailing, 2, 3)
            == Err(String::from("trailing bytes in segment")),
        "segment trailing",
    );
    c.check(
        segment_chunk_table(&payload).len() == 8,
        "chunk table one chunk",
    );

    // ---- index payload modes ----
    // P: packed allowed, small entries.
    let mut offsets: Vec<usize> = Vec::new();
    let mut lens: Vec<usize> = Vec::new();
    let mut sums: Vec<u8> = Vec::new();
    let mut i: usize = 0;
    while i < 3 {
        offsets.push(200 + i * 6);
        lens.push(5);
        db_format::put_u64(&mut sums, db_format::lane64(b"row"));
        i += 1;
    }
    let p_payload = prepare_index_payload(
        b"alpha", b"id", 0, &seg_rows, &offsets, &lens, &sums, true,
    )
    .unwrap();
    c.check(p_payload[0] == b'P', "index mode P");
    let p_header = parse_index_header(&p_payload, b"alpha", b"id").unwrap();
    let p_entries = decode_index_entries(&p_payload, &p_header).unwrap();
    c.check(
        p_entries.len() == 3
            && p_entries[0].key == Cell::Int(0)
            && p_entries[2].key == Cell::Int(2)
            && p_entries[1].offset == 206
            && p_entries[1].meta
                == vec![CellMeta::MetaTextLen(2)],
        "P entries decode",
    );
    // U: packed not allowed.
    let u_payload = prepare_index_payload(
        b"alpha", b"id", 0, &seg_rows, &offsets, &lens, &sums, false,
    )
    .unwrap();
    c.check(u_payload[0] == b'U', "index mode U");
    let u_header = parse_index_header(&u_payload, b"alpha", b"id").unwrap();
    let u_entries = decode_index_entries(&u_payload, &u_header).unwrap();
    c.check(
        u_entries.len() == 3 && u_entries[0].checksum.len() == 8,
        "U entries decode",
    );
    // Header mismatch + directory checksum refusal.
    c.check(
        parse_index_header(&p_payload, b"alpha", b"zz")
            == Err(String::from("index segment mismatch")),
        "index mismatch",
    );
    let mut bad_dir = p_payload.clone();
    let last = bad_dir.len() - 1;
    bad_dir[last] ^= 0xff;
    let bad_header = parse_index_header(&bad_dir, b"alpha", b"id").unwrap();
    match decode_index_entries(&bad_dir, &bad_header) {
        Err(e) => c.check(
            e.contains("index block checksum mismatch at block offset"),
            "index block checksum",
        ),
        Ok(_) => c.check(false, "index block checksum"),
    }
    // W: 512 rows, 300-byte text keys overflow u16 blocks.
    let mut w_rows: Vec<Vec<Cell>> = Vec::new();
    let mut w_offsets: Vec<usize> = Vec::new();
    let mut w_lens: Vec<usize> = Vec::new();
    let mut w_sums: Vec<u8> = Vec::new();
    let mut i: usize = 0;
    while i < 512 {
        let mut key = vec![b'k'; 300];
        key[0] = (i / 256) as u8;
        key[1] = (i % 256) as u8;
        w_rows.push(vec![Cell::Text(key), Cell::Int(i as i64)]);
        w_offsets.push(1000 + i * 400);
        w_lens.push(310);
        db_format::put_u64(&mut w_sums, i as u64);
        i += 1;
    }
    let w_payload = prepare_index_payload(
        b"wide", b"k", 0, &w_rows, &w_offsets, &w_lens, &w_sums, true,
    )
    .unwrap();
    c.check(w_payload[0] == b'W', "index mode W");
    let w_header = parse_index_header(&w_payload, b"wide", b"k").unwrap();
    let w_entries = decode_index_entries(&w_payload, &w_header).unwrap();
    c.check(w_entries.len() == 512, "W entries decode");
    // V: 489 rows x 40 cols, Null key, 39 text-300
    // metas, alternating span offsets (U block just
    // over u16, V block just under).
    let mut v_rows: Vec<Vec<Cell>> = Vec::new();
    let mut v_offsets: Vec<usize> = Vec::new();
    let mut v_lens: Vec<usize> = Vec::new();
    let mut v_sums: Vec<u8> = Vec::new();
    let mut i: usize = 0;
    while i < 489 {
        let mut row: Vec<Cell> = vec![Cell::Null];
        let mut j: usize = 0;
        while j < 39 {
            row.push(Cell::Text(vec![b'm'; 300]));
            j += 1;
        }
        v_rows.push(row);
        v_offsets.push(if i % 2 == 0 { 0 } else { 4_000_000_000 });
        v_lens.push(11700);
        db_format::put_u64(&mut v_sums, i as u64);
        i += 1;
    }
    let v_payload = prepare_index_payload(
        b"vtab", b"k", 0, &v_rows, &v_offsets, &v_lens, &v_sums, false,
    )
    .unwrap();
    c.check(v_payload[0] == b'V', "index mode V");
    let v_header = parse_index_header(&v_payload, b"vtab", b"k").unwrap();
    let v_entries = decode_index_entries(&v_payload, &v_header).unwrap();
    c.check(
        v_entries.len() == 489 && v_entries[487].offset == 4_000_000_000,
        "V entries decode",
    );

    // ---- snapshot plan ----
    let mut pdb = open_persist_db();
    p_create_table_classified(&mut pdb, b"alpha", cols2()).unwrap();
    p_insert(&mut pdb, b"alpha", row2(0, b"n0")).unwrap();
    p_insert(&mut pdb, b"alpha", row2(1, b"n1")).unwrap();
    p_insert(&mut pdb, b"alpha", row2(2, b"n2")).unwrap();
    p_create_table_classified(
        &mut pdb,
        b"beta",
        vec![b"k".to_vec(), b"v".to_vec()],
    )
    .unwrap();
    p_insert(&mut pdb, b"beta", vec![txt(b"k0"), Cell::Int(0)]).unwrap();
    p_create_index_classified(&mut pdb, b"alpha", b"id").unwrap();
    let plan = snapshot_plan(&pdb);
    c.check(plan.tables[0].packed, "plan alpha packed");
    c.check(!plan.tables[1].packed, "plan beta unpacked");
    c.check(plan.dir_slack == 0, "plan small slack 0");
    c.check(
        plan.tables[0].seg_offsets[0]
            == plan.dir_offset + 4 + plan.dir_len + 8,
        "plan segment offset after directory",
    );
    // Segment grouping cap: 1025 rows -> 2 segments.
    let mut big = open_persist_db();
    p_create_table_classified(&mut big, b"t", cols2()).unwrap();
    let mut i: i64 = 0;
    while i < 1025 {
        p_insert(&mut big, b"t", row2(i, b"x")).unwrap();
        i += 1;
    }
    let big_plan = snapshot_plan(&big);
    c.check(big_plan.tables[0].segments.len() == 2, "plan grouping cap");
    c.check(
        big_plan.tables[0].segments[0].1 == 1024
            && big_plan.tables[0].segments[1].1 == 1,
        "plan grouping counts",
    );

    // ---- FK enforcement ----
    let mut fkdb = open_persist_db();
    p_create_table_classified(&mut fkdb, b"project", vec![b"id".to_vec()])
        .unwrap();
    p_create_table_classified(
        &mut fkdb,
        b"session_v2",
        vec![b"id".to_vec(), b"project_id".to_vec()],
    )
    .unwrap();
    let orphan = p_insert_classified(
        &mut fkdb,
        b"session_v2",
        vec![txt(b"s1"), txt(b"missing")],
    );
    c.check(
        orphan
            == Err(ClassifiedError {
                kind: ErrorKind::OtherError,
                message: String::from(
                    "FOREIGN KEY constraint failed: session_v2.project_id -> project",
                ),
            }),
        "fk orphan refused other",
    );
    p_insert(&mut fkdb, b"project", vec![txt(b"p1")]).unwrap();
    p_insert(&mut fkdb, b"session_v2", vec![txt(b"s1"), txt(b"p1")])
        .unwrap();
    // Null FK cell passes.
    p_insert(&mut fkdb, b"session_v2", vec![txt(b"s2"), Cell::Null])
        .unwrap();
    // Parent key change while referenced refuses.
    let key_change = p_map_rows_journal_classified(
        &mut fkdb,
        b"project",
        |row: &Vec<Cell>| vec![txt(b"p2")],
    );
    c.check(
        key_change.map_err(|e| e.message)
            == Err(String::from(
                "FOREIGN KEY constraint failed: session_v2.project_id -> project",
            )),
        "fk parent key change refused",
    );
    // Delete parent cascades to session_v2 s1, keeps s2.
    let deleted = p_delete_where_classified(
        &mut fkdb,
        b"project",
        |row: &Vec<Cell>| row[0] == txt(b"p1"),
    )
    .unwrap();
    c.check(deleted == 1, "fk delete count");
    c.check(
        p_select_all(&mut fkdb, b"session_v2").unwrap()
            == vec![vec![txt(b"s2"), Cell::Null]],
        "fk cascade removed child",
    );
    // SET NULL: account_state.active_account_id.
    p_create_table_classified(&mut fkdb, b"account", vec![b"id".to_vec()])
        .unwrap();
    p_create_table_classified(
        &mut fkdb,
        b"account_state",
        vec![b"id".to_vec(), b"active_account_id".to_vec()],
    )
    .unwrap();
    p_insert(&mut fkdb, b"account", vec![txt(b"a1")]).unwrap();
    p_insert(
        &mut fkdb,
        b"account_state",
        vec![txt(b"st"), txt(b"a1")],
    )
    .unwrap();
    p_delete_where_classified(&mut fkdb, b"account", |row: &Vec<Cell>| {
        row[0] == txt(b"a1")
    })
    .unwrap();
    c.check(
        p_select_all(&mut fkdb, b"account_state").unwrap()
            == vec![vec![txt(b"st"), Cell::Null]],
        "fk set null",
    );
    // Suspended FK accepts orphans.
    fkdb.fk_suspend_depth += 1;
    c.check(
        p_insert(&mut fkdb, b"session_v2", vec![txt(b"s9"), txt(b"zz")])
            .is_ok(),
        "fk suspended orphan ok",
    );
    fkdb.fk_suspend_depth -= 1;

    // ---- change feed ----
    let mut feed = open_persist_db();
    p_create_table_classified(
        &mut feed,
        b"session_message",
        vec![b"id".to_vec(), b"session_id".to_vec()],
    )
    .unwrap();
    p_create_table_classified(&mut feed, b"alpha", cols2()).unwrap();
    p_create_table_classified(&mut feed, b"project", vec![b"id".to_vec()])
        .unwrap();
    p_create_table_classified(
        &mut feed,
        b"session_v2",
        vec![b"id".to_vec(), b"project_id".to_vec()],
    )
    .unwrap();
    p_insert(&mut feed, b"project", vec![txt(b"p1")]).unwrap();
    p_insert(&mut feed, b"session_v2", vec![txt(b"s1"), txt(b"p1")])
        .unwrap();
    watch_table_changes(&mut feed, b"alpha");
    let seq0 = change_seq(&feed);
    p_insert(&mut feed, b"session_message", vec![txt(b"m1"), txt(b"s1")])
        .unwrap();
    p_insert(&mut feed, b"alpha", row2(1, b"a")).unwrap();
    p_map_rows_journal_classified(&mut feed, b"alpha", |row: &Vec<Cell>| {
        row2(1, b"A")
    })
    .unwrap();
    p_delete_where_classified(&mut feed, b"alpha", |row: &Vec<Cell>| {
        row[0] == Cell::Int(1)
    })
    .unwrap();
    let changes = changes_since(&feed, seq0).unwrap();
    c.check(changes.len() == 4, "feed count");
    c.check(
        changes[0].table == b"session_message"
            && changes[0].old_row.is_none()
            && changes[1].table == b"alpha"
            && changes[2].old_row == Some(row2(1, b"a"))
            && changes[2].new_row == Some(row2(1, b"A"))
            && changes[3].new_row.is_none(),
        "feed order and shapes",
    );
    c.check(
        changes[0].seq < changes[1].seq
            && changes[1].seq < changes[2].seq
            && changes[2].seq < changes[3].seq,
        "feed seq increasing",
    );
    c.check(
        changes_since(&feed, change_seq(&feed)).unwrap().is_empty(),
        "feed at head empty",
    );
    c.check(changes_since(&feed, change_seq(&feed) + 1).is_err(), "feed ahead err");
    // Watched create invalidates outstanding watermarks.
    let seq1 = change_seq(&feed);
    watch_table_changes(&mut feed, b"gamma");
    p_create_table_classified(&mut feed, b"gamma", cols2()).unwrap();
    c.check(changes_since(&feed, seq1).is_err(), "feed invalidate on create");

    // ---- save / load / lazy / overlay ----
    let rattle_path = format!("{}/rattle.duck", dir);
    save_snapshot_classified(&mut pdb, &rattle_path).unwrap();
    c.check(pdb.db.journal.is_empty(), "snapshot clears journal");
    // Plain snapshot save keeps resident rows
    // resident (OCaml save_snapshot); only the
    // explicit checkpoint shapes evict to lazy.
    // Evicting here dropped create+write commit
    // generations to empty shells for carriers
    // swapping a live engine db through the pdb.
    c.check(table_materialized(&pdb, b"alpha"), "resident after save");
    c.check(
        select_all(&pdb.db, b"alpha").unwrap().len() == 3,
        "engine rows survive save",
    );
    // Create+write in one commit generation on a
    // fresh file (snapshot branch): rows readable
    // from the engine immediately after the save,
    // and compact (checkpoint shape) evicts.
    let gen_db_path = format!("{}/rattle_gen.duck", dir);
    let mut gen_db = open_persist_db();
    p_create_table_classified(&mut gen_db, b"gen_db", cols2()).unwrap();
    p_insert(&mut gen_db, b"gen_db", row2(1, b"g1")).unwrap();
    p_insert(&mut gen_db, b"gen_db", row2(2, b"g2")).unwrap();
    save_classified(&mut gen_db, &gen_db_path).unwrap();
    c.check(
        select_all(&gen_db.db, b"gen_db").unwrap()
            == vec![row2(1, b"g1"), row2(2, b"g2")],
        "create+write generation rows resident",
    );
    compact_classified(&mut gen_db, &gen_db_path).unwrap();
    c.check(!table_materialized(&gen_db, b"gen_db"), "compact evicts lazy");
    c.check(
        p_select_all(&mut gen_db, b"gen_db").unwrap()
            == vec![row2(1, b"g1"), row2(2, b"g2")],
        "compact evicted rows fold back",
    );
    let mut loaded = load(&rattle_path).unwrap();
    c.check(!table_materialized(&loaded, b"alpha"), "lazy at load");
    c.check(p_table_row_count(&loaded, b"alpha") == 3, "lazy row count");
    // Index probe without materializing.
    let hit = p_lookup_by_classified(
        &mut loaded,
        b"alpha",
        b"id",
        &Cell::Int(1),
    )
    .unwrap();
    c.check(hit == vec![row2(1, b"n1")], "lazy index probe hit");
    c.check(!table_materialized(&loaded, b"alpha"), "probe stays lazy");
    let miss = p_lookup_by_classified(
        &mut loaded,
        b"alpha",
        b"id",
        &Cell::Int(9),
    )
    .unwrap();
    c.check(miss.is_empty(), "lazy index probe miss");
    // Overlay insert on lazy table, then fold read.
    p_insert(&mut loaded, b"alpha", row2(3, b"n3")).unwrap();
    c.check(p_table_row_count(&loaded, b"alpha") == 4, "overlay count");
    let rows = p_select_all(&mut loaded, b"alpha").unwrap();
    c.check(
        rows == vec![
            row2(0, b"n0"),
            row2(1, b"n1"),
            row2(2, b"n2"),
            row2(3, b"n3")
        ],
        "overlay fold rows",
    );
    c.check(table_materialized(&loaded, b"alpha"), "materialized on read");

    // Overlay replaced fold: delete row0 and replace
    // row1 by absolute row offset (keyed-replay shape).
    let mut ov_db = load(&rattle_path).unwrap();
    let ali = find_lazy(&ov_db, b"alpha").unwrap();
    let seg_off = ov_db.lazy[ali].segments[0].offset;
    // Row spans inside the segment: header 5, then
    // uvarint len + 5 compact bytes per row here.
    ov_db.lazy[ali].ov_replaced.push((seg_off + 4 + 5 + 1, None));
    ov_db.lazy[ali]
        .ov_replaced
        .push((seg_off + 4 + 12, Some(row2(1, b"N1"))));
    ov_db.lazy[ali].row_count -= 1;
    let ov_rows = p_select_all(&mut ov_db, b"alpha").unwrap();
    c.check(
        ov_rows == vec![row2(1, b"N1"), row2(2, b"n2")],
        "overlay replaced fold",
    );

    // ---- append save + ref overlay + compaction ----
    let append_path = format!("{}/rattle_append.duck", dir);
    // A second snapshot of the same logical db as the
    // append base, so rattle.duck stays pure snapshot.
    save_snapshot_classified(&mut pdb, &append_path).unwrap();
    let mut adb = load(&append_path).unwrap();
    p_insert(&mut adb, b"alpha", row2(3, b"n3")).unwrap();
    c.check(
        save_decision(&adb, appendable_base(&adb, &append_path))
            == SaveDecision::Append,
        "decision append",
    );
    save_classified(&mut adb, &append_path).unwrap();
    c.check(adb.db.journal.is_empty(), "append clears journal");
    c.check(adb.journal_base_real_frames == 1, "append frame counted");
    let mut reloaded = load(&append_path).unwrap();
    c.check(
        p_table_row_count(&reloaded, b"alpha") == 4,
        "append reload count",
    );
    // The journal insert is retained as an overlay ref.
    let alpha_lazy = find_lazy(&reloaded, b"alpha").unwrap();
    c.check(
        reloaded.lazy[alpha_lazy]
            .ov_inserted
            .iter()
            .any(|o| matches!(o, OverlayInserted::Ref(_, _, _))),
        "replay insert retained as ref",
    );
    let rows = p_select_all(&mut reloaded, b"alpha").unwrap();
    c.check(rows.len() == 4 && rows[3] == row2(3, b"n3"), "ref fold row");
    // Idle save is a no-op; forced compaction folds.
    c.check(
        save_decision(&reloaded, appendable_base(&reloaded, &append_path))
            == SaveDecision::Noop,
        "decision idle noop",
    );
    let compact_path = format!("{}/rattle_compact.duck", dir);
    std::fs::copy(&append_path, &compact_path).unwrap();
    let mut cdb = load(&compact_path).unwrap();
    set_journal_compaction(&mut cdb, 1, 1).unwrap();
    c.check(compaction_due(&cdb), "compaction due at threshold");
    c.check(
        save_decision(&cdb, appendable_base(&cdb, &compact_path))
            == SaveDecision::Snapshot,
        "decision idle due snapshot",
    );
    save_classified(&mut cdb, &compact_path).unwrap();
    c.check(cdb.journal_base_real_frames == 0, "compaction folds journal");
    let mut compacted = load(&compact_path).unwrap();
    let rows_before = p_select_all(&mut reloaded, b"alpha").unwrap();
    let rows_after = p_select_all(&mut compacted, b"alpha").unwrap();
    c.check(rows_before == rows_after, "compaction rows equivalent");
    c.check(
        std::fs::metadata(&compact_path).unwrap().len()
            < std::fs::metadata(&append_path).unwrap().len() + 4096,
        "compaction size sane",
    );

    // ---- torn vs complete-invalid tail ----
    let torn_path = format!("{}/torn.duck", dir);
    std::fs::copy(&rattle_path, &torn_path).unwrap();
    {
        let mut f = std::fs::OpenOptions::new()
            .append(true)
            .open(&torn_path)
            .unwrap();
        use std::io::Write;
        f.write_all(&[0u8, 0u8]).unwrap();
    }
    let mut torn_db = load(&torn_path).unwrap();
    c.check(torn_db.base_torn && torn_db.base_torn_bytes == 2, "torn tail dropped");
    c.check(
        p_select_all(&mut torn_db, b"alpha").unwrap().len() == 3,
        "torn tail rows intact",
    );
    let invalid_path = format!("{}/invalid.duck", dir);
    std::fs::copy(&rattle_path, &invalid_path).unwrap();
    {
        let mut f = std::fs::OpenOptions::new()
            .append(true)
            .open(&invalid_path)
            .unwrap();
        use std::io::Write;
        // Complete frame shape, bad checksum.
        let mut frame_bytes: Vec<u8> = Vec::new();
        db_format::put_u32(&mut frame_bytes, 1);
        frame_bytes.push(b'I');
        frame_bytes.extend_from_slice(&[0u8; 8]);
        f.write_all(&frame_bytes).unwrap();
    }
    match load_classified(&invalid_path) {
        Err(e) => {
            c.check(e.kind == ErrorKind::CorruptFile, "invalid tail corrupt kind");
            c.check(
                e.message.contains("frame checksum mismatch at journal offset"),
                "invalid tail message",
            );
        }
        Ok(_) => c.check(false, "invalid tail refused"),
    }
    // Bad magic / unsupported / missing.
    let bad_path = format!("{}/bad.duck", dir);
    std::fs::write(&bad_path, b"not a duck file").unwrap();
    match load_classified(&bad_path) {
        Err(e) => c.check(
            e.kind == ErrorKind::CorruptFile
                && e.message == "corrupt db file: bad magic",
            "bad magic corrupt",
        ),
        Ok(_) => c.check(false, "bad magic refused"),
    }
    let future_path = format!("{}/future.duck", dir);
    std::fs::write(&future_path, b"DUCKDB9\nrest").unwrap();
    match load_classified(&future_path) {
        Err(e) => c.check(
            e.kind == ErrorKind::UnsupportedFile
                && e.message.contains("unsupported duck file format"),
            "future format unsupported",
        ),
        Ok(_) => c.check(false, "future format refused"),
    }
    // Stale base: external append refuses save.
    let stale_path = format!("{}/stale.duck", dir);
    std::fs::copy(&rattle_path, &stale_path).unwrap();
    let mut stale_db = load(&stale_path).unwrap();
    {
        let mut f = std::fs::OpenOptions::new()
            .append(true)
            .open(&stale_path)
            .unwrap();
        use std::io::Write;
        f.write_all(&[1u8]).unwrap();
    }
    p_insert(&mut stale_db, b"alpha", row2(7, b"n7")).unwrap();
    match save_classified(&mut stale_db, &stale_path) {
        Err(e) => c.check(
            e.message.contains("base file replaced under us"),
            "stale base refused",
        ),
        Ok(()) => c.check(false, "stale base refused"),
    }
    c.check(!stale_db.db.journal.is_empty(), "stale journal retained");

        // ---- Batch 4: X/Y/Z index decode ----
    // Hand-built payloads (the OCaml oracle cannot
    // generate retired index shapes; byte forms are
    // pinned from lib/duck_db.ml definitions).
    {
        use crate::db_format::{put_cell, put_str, put_u64};
        // X: unsorted insertion order.
        let mut x: Vec<u8> = vec![b'X'];
        put_str(&mut x, b"alpha");
        put_str(&mut x, b"id");
        db_format::put_u32(&mut x, 2);
        let xrows: Vec<(i64, u64, Vec<u8>)> = vec![
            (7, 100, b"row-seven".to_vec()),
            (3, 200, b"row-three".to_vec()),
        ];
        let mut xi: usize = 0;
        while xi < xrows.len() {
            put_cell(&mut x, &Cell::Int(xrows[xi].0));
            put_u64(&mut x, xrows[xi].1);
            db_format::put_u32(&mut x, xrows[xi].2.len() as u32);
            x.extend_from_slice(&md5(&xrows[xi].2)[0..4]);
            xi += 1;
        }
        let xentries =
            decode_any_index_entries(&x, b"alpha", b"id").unwrap();
        c.check(
            xentries.len() == 2
                && xentries[0].key == Cell::Int(7)
                && xentries[1].key == Cell::Int(3)
                && xentries[0].offset == 100
                && xentries[1].seq == 1
                && xentries[0].checksum.len() == 4,
            "X index decode",
        );
        let mut xtrail = x.clone();
        xtrail.push(0);
        c.check(
            decode_any_index_entries(&xtrail, b"alpha", b"id")
                .is_err(),
            "X trailing refused",
        );
        // Y: sorted, MD5 checksums, no metadata.
        let yblock = build_sorted_block(
            &[(0, 500, b"r0".to_vec(), 0), (1, 600, b"r1".to_vec(), 1)],
            false,
        );
        let y = build_sorted_payload(b'Y', &yblock, 0, 2);
        let yentries =
            decode_any_index_entries(&y, b"alpha", b"id").unwrap();
        c.check(
            yentries.len() == 2
                && yentries[0].key == Cell::Int(0)
                && yentries[1].offset == 600
                && yentries[1].seq == 1
                && yentries[0].meta.is_empty(),
            "Y index decode",
        );
        let mut ybad = y.clone();
        let ylast = ybad.len() - 1;
        ybad[ylast] ^= 0xff;
        match decode_any_index_entries(&ybad, b"alpha", b"id") {
            Err(e) => c.check(
                e.contains("index block checksum mismatch at block offset"),
                "Y block checksum located",
            ),
            Ok(_) => c.check(false, "Y block checksum located"),
        }
        // Z: covering wide metadata, fnv1a64 checksums.
        let zblock = build_sorted_block(
            &[(0, 500, b"r0".to_vec(), 0), (1, 600, b"r1".to_vec(), 1)],
            true,
        );
        let z = build_sorted_payload(b'Z', &zblock, 1, 2);
        let zentries =
            decode_any_index_entries(&z, b"alpha", b"id").unwrap();
        c.check(
            zentries.len() == 2
                && zentries[0].meta.len() == 1
                && zentries[0].meta[0]
                    == CellMeta::MetaTextLen(2)
                && zentries[1].checksum.len() == 8,
            "Z index decode",
        );
        let mut zbad = z.clone();
        let zlast = zbad.len() - 1;
        zbad[zlast] ^= 0xff;
        c.check(
            decode_any_index_entries(&zbad, b"alpha", b"id").is_err(),
            "Z block checksum",
        );
    }
    // ---- Batch 4: windows path guard + key ----
    c.check(
        windows_path_error(40, "CON.duck").is_some()
            && windows_path_error(40, "aux").is_some()
            && windows_path_error(40, "com1.duck").is_some(),
        "windows reserved strict",
    );
    c.check(
        validate_write_path(40, "aux.duck").is_ok(),
        "windows reserved posix allowed",
    );
    c.check(
        windows_path_error(40, "db.duck.").is_some()
            && windows_path_error(40, "db.duck ").is_some()
            && windows_path_error(40, "db.duck:stream").is_some()
            && windows_path_error(40, "C:db.duck").is_some()
            && windows_path_error(40, "a<b.duck").is_some(),
        "windows aliasing shapes",
    );
    c.check(
        windows_path_key("\\\\?\\C:\\Foo\\..\\Bar.duck")
            == windows_path_key("c:/bar.duck")
            && windows_path_key("/C:/Foo.duck")
                == windows_path_key("C:\\foo.duck")
            && windows_path_key("\\\\?\\UNC\\Server\\Share\\Foo.duck")
                == windows_path_key("//server/share/foo.duck")
            && windows_path_key("C:\\..\\foo.duck")
                == windows_path_key("c:/foo.duck")
            && windows_path_key("../Foo.duck") == "../foo.duck",
        "windows path key phase362",
    );
    // ---- Batch 4: symlink / read-only guards ----
    {
        use std::os::unix::fs::{MetadataExt, PermissionsExt};
        let target = format!("{}/link-target.duck", dir);
        let link = format!("{}/link.duck", dir);
        let mut lp = open_persist_db();
        p_create_table_classified(&mut lp, b"alpha", vec![b"id".to_vec()]).unwrap();
        p_insert(&mut lp, b"alpha", vec![Cell::Int(1)]).unwrap();
        save_classified(&mut lp, &target).unwrap();
        std::os::unix::fs::symlink(&target, &link).unwrap();
        let mut lp2 = load_classified(&link).unwrap();
        p_insert(&mut lp2, b"alpha", vec![Cell::Int(2)]).unwrap();
        save_classified(&mut lp2, &link).unwrap();
        p_insert(&mut lp2, b"alpha", vec![Cell::Int(3)]).unwrap();
        compact_classified(&mut lp2, &link).unwrap();
        let link_meta = std::fs::symlink_metadata(&link).unwrap();
        let mut lp3 = load_classified(&target).unwrap();
        c.check(
            link_meta.file_type().is_symlink()
                && p_select_all(&mut lp3, b"alpha").unwrap().len()
                    == 3,
            "symlink db path preserved",
        );
        // Explicit destination replaces the link.
        let dst = format!("{}/dst.duck", dir);
        std::fs::write(&dst, b"sentinel").unwrap();
        let dstlink = format!("{}/dst-link.duck", dir);
        std::os::unix::fs::symlink(&dst, &dstlink).unwrap();
        write_atomic(&dstlink, b"new-bytes").unwrap();
        c.check(
            !std::fs::symlink_metadata(&dstlink)
                .unwrap()
                .file_type()
                .is_symlink()
                && std::fs::read(&dst).unwrap() == b"sentinel"
                && std::fs::read(&dstlink).unwrap() == b"new-bytes",
            "write_atomic replaces explicit link",
        );
        // Read-only file: append and snapshot refuse,
        // bytes unchanged, journal retained.
        let ro = format!("{}/readonly.duck", dir);
        let mut rp = open_persist_db();
        p_create_table_classified(&mut rp, b"alpha", vec![b"id".to_vec()]).unwrap();
        p_insert(&mut rp, b"alpha", vec![Cell::Int(1)]).unwrap();
        save_classified(&mut rp, &ro).unwrap();
        let ro_bytes = std::fs::read(&ro).unwrap();
        std::fs::set_permissions(
            &ro,
            std::fs::Permissions::from_mode(0o444),
        )
        .unwrap();
        let mut rp2 = load_classified(&ro).unwrap();
        p_insert(&mut rp2, b"alpha", vec![Cell::Int(2)]).unwrap();
        let ro_err = save_classified(&mut rp2, &ro);
        c.check(
            ro_err.is_err()
                && std::fs::read(&ro).unwrap() == ro_bytes
                && !rp2.db.journal.is_empty(),
            "read-only append refused",
        );
        let ro_err2 = compact_classified(&mut rp2, &ro);
        c.check(
            ro_err2.is_err()
                && std::fs::read(&ro).unwrap() == ro_bytes,
            "read-only snapshot refused",
        );
        std::fs::set_permissions(
            &ro,
            std::fs::Permissions::from_mode(0o600),
        )
        .unwrap();
        // Read-only directory: rename refused, append
        // still works (phase 303 divergence).
        let rodir = format!("{}/rodir", dir);
        std::fs::create_dir(&rodir).unwrap();
        let rodb = format!("{}/db.duck", rodir);
        let mut dp = open_persist_db();
        p_create_table_classified(&mut dp, b"alpha", vec![b"id".to_vec()]).unwrap();
        p_insert(&mut dp, b"alpha", vec![Cell::Int(1)]).unwrap();
        save_classified(&mut dp, &rodb).unwrap();
        std::fs::set_permissions(
            &rodir,
            std::fs::Permissions::from_mode(0o555),
        )
        .unwrap();
        let mut dp2 = load_classified(&rodb).unwrap();
        p_insert(&mut dp2, b"alpha", vec![Cell::Int(2)]).unwrap();
        let append_ok = save_classified(&mut dp2, &rodb).is_ok();
        p_insert(&mut dp2, b"alpha", vec![Cell::Int(3)]).unwrap();
        let compact_err = compact_classified(&mut dp2, &rodb);
        c.check(
            append_ok && compact_err.is_err(),
            "read-only dir rename refused append ok",
        );
        std::fs::set_permissions(
            &rodir,
            std::fs::Permissions::from_mode(0o755),
        )
        .unwrap();
        // Permission bits preserved across rename.
        let permdb = format!("{}/perm.duck", dir);
        let mut pp = open_persist_db();
        p_create_table_classified(&mut pp, b"alpha", vec![b"id".to_vec()]).unwrap();
        p_insert(&mut pp, b"alpha", vec![Cell::Int(1)]).unwrap();
        save_classified(&mut pp, &permdb).unwrap();
        let new_mode = std::fs::metadata(&permdb).unwrap().mode()
            & 0o777;
        std::fs::set_permissions(
            &permdb,
            std::fs::Permissions::from_mode(0o640),
        )
        .unwrap();
        let mut pp2 = load_classified(&permdb).unwrap();
        p_insert(&mut pp2, b"alpha", vec![Cell::Int(2)]).unwrap();
        compact_classified(&mut pp2, &permdb).unwrap();
        c.check(
            new_mode == 0o600
                && std::fs::metadata(&permdb).unwrap().mode() & 0o777
                    == 0o640,
            "perm preserved new 0600",
        );
        // Directory rename target refused untouched.
        let dirtarget = format!("{}/dirtarget", dir);
        std::fs::create_dir(&dirtarget).unwrap();
        let mut gp = open_persist_db();
        p_create_table_classified(&mut gp, b"alpha", vec![b"id".to_vec()]).unwrap();
        c.check(
            save_classified(&mut gp, &dirtarget).is_err()
                && std::fs::metadata(&dirtarget).unwrap().is_dir(),
            "directory target refused",
        );
    }
    // ---- Batch 4: base digest flip + rebind ----
    {
        use std::io::{Seek, SeekFrom, Write};
        let fpath = format!("{}/flip.duck", dir);
        let mut fp = open_persist_db();
        p_create_table_classified(&mut fp, b"alpha", vec![b"id".to_vec()]).unwrap();
        p_insert(&mut fp, b"alpha", vec![Cell::Int(1)]).unwrap();
        save_classified(&mut fp, &fpath).unwrap();
        let mut fp2 = load_classified(&fpath).unwrap();
        c.check(
            fp2.base_digest.is_some()
                && fp2
                    .base_digest
                    .as_ref()
                    .unwrap()
                    .starts_with("S"),
            "base digest recorded",
        );
        // Same-size in-place flip.
        let mut f = std::fs::OpenOptions::new()
            .write(true)
            .open(&fpath)
            .unwrap();
        f.seek(SeekFrom::Start(20)).unwrap();
        let orig = std::fs::read(&fpath).unwrap();
        f.write_all(&[orig[20] ^ 0xff]).unwrap();
        f.sync_all().unwrap();
        drop(f);
        p_insert(&mut fp2, b"alpha", vec![Cell::Int(2)]).unwrap();
        match save_classified(&mut fp2, &fpath) {
            Err(e) => c.check(
                e.message.contains("replaced under us")
                    && !fp2.db.journal.is_empty(),
                "same-size flip refused",
            ),
            Ok(()) => c.check(false, "same-size flip refused"),
        }
        // Identical-rename rebind.
        let rpath = format!("{}/rebind.duck", dir);
        let mut rp = open_persist_db();
        p_create_table_classified(&mut rp, b"alpha", vec![b"id".to_vec()]).unwrap();
        p_insert(&mut rp, b"alpha", vec![Cell::Int(1)]).unwrap();
        save_classified(&mut rp, &rpath).unwrap();
        let mut rp2 = load_classified(&rpath).unwrap();
        let copy = format!("{}/rebind-copy.duck", dir);
        std::fs::copy(&rpath, &copy).unwrap();
        std::fs::rename(&copy, &rpath).unwrap();
        p_insert(&mut rp2, b"alpha", vec![Cell::Int(2)]).unwrap();
        let rebind_ok = save_classified(&mut rp2, &rpath).is_ok();
        let mut rp3 = load_classified(&rpath).unwrap();
        c.check(
            rebind_ok
                && p_select_all(&mut rp3, b"alpha").unwrap().len()
                    == 2,
            "identical rename rebind",
        );
        // Different-content rename refused.
        let mut rp4 = load_classified(&rpath).unwrap();
        let mut bytes = std::fs::read(&rpath).unwrap();
        bytes[20] ^= 0xff;
        let copy2 = format!("{}/rebind-copy2.duck", dir);
        std::fs::write(&copy2, &bytes).unwrap();
        std::fs::rename(&copy2, &rpath).unwrap();
        p_insert(&mut rp4, b"alpha", vec![Cell::Int(3)]).unwrap();
        c.check(
            save_classified(&mut rp4, &rpath).is_err(),
            "different rename refused",
        );
    }
    // ---- Batch 4: preserving/reuse layout ----
    {
        let ppath = format!("{}/preserving.duck", dir);
        let mut pp = open_persist_db();
        p_create_table_classified(
            &mut pp,
            b"alpha",
            vec![b"id".to_vec(), b"name".to_vec()],
        )
        .unwrap();
        p_create_table_classified(&mut pp, b"beta", vec![b"id".to_vec()]).unwrap();
        p_create_index_classified(&mut pp, b"alpha", b"id").unwrap();
        // Alpha is large enough that the canonical
        // snapshot reserves directory slack, so the
        // grown directory still fits before the first
        // reused frame.
        let big = vec![b'a'; 200];
        let mut i: i64 = 0;
        while i < 2000 {
            p_insert(
                &mut pp,
                b"alpha",
                vec![Cell::Int(i), Cell::Text(big.clone())],
            )
            .unwrap();
            if i < 50 {
                p_insert(&mut pp, b"beta", vec![Cell::Int(i)])
                    .unwrap();
            }
            i += 1;
        }
        save_classified(&mut pp, &ppath).unwrap();
        let mut pp2 = load_classified(&ppath).unwrap();
        let alpha_seg_before = pp2.lazy[0].segments[0].offset;
        let beta_seg_before = pp2.lazy[1].segments[0].offset;
        let alpha_idx_before = pp2.index_frames[0].2;
        // Touch beta only: alpha full reuse, beta
        // prefix reuse.
        p_insert(&mut pp2, b"beta", vec![Cell::Int(100)]).unwrap();
        save_classified(&mut pp2, &ppath).unwrap();
        compact_classified(&mut pp2, &ppath).unwrap();
        let stats = pp2.last_compaction.clone().unwrap();
        c.check(
            stats.reused_bytes > 0
                && stats.reused_tables >= 1
                && stats.partial_reused_bytes > 0,
            "preserving stats",
        );
        c.check(
            pp2.lazy[0].segments[0].offset == alpha_seg_before
                && pp2.lazy[1].segments[0].offset == beta_seg_before
                && pp2.index_frames[0].2 == alpha_idx_before,
            "preserving offsets retained",
        );
        let mut pp3 = load_classified(&ppath).unwrap();
        c.check(
            p_select_all(&mut pp3, b"alpha").unwrap().len() == 2000
                && p_select_all(&mut pp3, b"beta").unwrap().len()
                    == 51
                && p_lookup_by_classified(
                    &mut pp3,
                    b"alpha",
                    b"id",
                    &Cell::Int(7),
                )
                .unwrap()
                .len()
                    == 1,
            "preserving rows",
        );
    }
    // ---- Batch 4: cross-file txn ----
    {
        let main = format!("{}/txn-main.duck", dir);
        let mount = format!("{}/txn-mount.duck", dir);
        let mut mp = open_persist_db();
        p_create_table_classified(&mut mp, b"alpha", vec![b"id".to_vec()]).unwrap();
        p_insert(&mut mp, b"alpha", vec![Cell::Int(1)]).unwrap();
        save_classified(&mut mp, &main).unwrap();
        let mut np = open_persist_db();
        p_create_table_classified(&mut np, b"beta", vec![b"id".to_vec()]).unwrap();
        p_insert(&mut np, b"beta", vec![Cell::Int(1)]).unwrap();
        save_classified(&mut np, &mount).unwrap();
        let mut mp2 = load_classified(&main).unwrap();
        let mut np2 = load_classified(&mount).unwrap();
        p_insert(&mut mp2, b"alpha", vec![Cell::Int(2)]).unwrap();
        p_insert(&mut np2, b"beta", vec![Cell::Int(2)]).unwrap();
        let mut parts: Vec<(Vec<u8>, PersistDb, String, bool)> =
            vec![
                (b"main".to_vec(), mp2, main.clone(), true),
                (b"mount".to_vec(), np2, mount.clone(), false),
            ];
        save_all_classified(&main, &mut parts).unwrap();
        let mut mp3 = load_classified(&main).unwrap();
        let mut np3 = load_classified(&mount).unwrap();
        c.check(
            p_select_all(&mut mp3, b"alpha").unwrap().len() == 2
                && p_select_all(&mut np3, b"beta").unwrap().len()
                    == 2
                && !txn_recovery_pending(&main),
            "save_all cross-file commit",
        );
        // Prepared intent rolls back on open.
        let main_old = std::fs::read(&main).unwrap();
        let mount_old = std::fs::read(&mount).unwrap();
        let handle = txn_prepare_classified(
            &main,
            &[
                (b"main".to_vec(), main.clone(), true),
                (b"mount".to_vec(), mount.clone(), false),
            ],
        )
        .unwrap();
        // Direct save refused while pending.
        let mut mp4 = load_classified_inner(&main).unwrap();
        p_insert(&mut mp4, b"alpha", vec![Cell::Int(9)]).unwrap();
        c.check(
            save_classified(&mut mp4, &main).is_err(),
            "txn pending direct save refused",
        );
        // Simulate mid-commit writes.
        let mut grown = main_old.clone();
        grown.extend_from_slice(b"garbage-frame");
        std::fs::write(&main, &grown).unwrap();
        std::fs::write(&mount, b"clobbered").unwrap();
        let recovered = load_classified(&main).unwrap();
        let _ = recovered;
        c.check(
            std::fs::read(&main).unwrap() == main_old
                && std::fs::read(&mount).unwrap() == mount_old
                && !txn_recovery_pending(&main),
            "prepared txn rollback on open",
        );
        drop(handle);
        // Orphan backup refuses.
        let orphan = format!("{}.duck2pc-orphan.bak", main);
        std::fs::write(&orphan, b"x").unwrap();
        c.check(
            load_classified(&main).is_err(),
            "orphan backup refused",
        );
        std::fs::remove_file(&orphan).unwrap();
        // Pointer to missing intent refuses.
        let ptr = txn_ptr_path(&mount);
        std::fs::write(
            &ptr,
            format!("{}/missing.duck-txn\n", dir),
        )
        .unwrap();
        c.check(
            load_classified(&mount).is_err(),
            "dangling pointer refused",
        );
        std::fs::remove_file(&ptr).unwrap();
    }
    // ---- Batch 4: DUCKDB1/2 + migration ----
    {
        use crate::db_format::{put_cell, put_str};
        // V1: rows newest-first, schema v0 -> migrate.
        let mut v1: Vec<u8> = b"DUCKDB1\n".to_vec();
        db_format::put_u32(&mut v1, 1);
        put_str(&mut v1, b"alpha");
        db_format::put_u32(&mut v1, 2);
        put_str(&mut v1, b"id");
        put_str(&mut v1, b"name");
        db_format::put_u32(&mut v1, 3);
        let mut r: i64 = 2;
        while r >= 0 {
            put_cell(&mut v1, &Cell::Int(r));
            put_cell(
                &mut v1,
                &Cell::Text(format!("n{}", r).into_bytes()),
            );
            r -= 1;
        }
        let v1_trailer = md5(&v1);
        v1.extend_from_slice(&v1_trailer);
        let v1path = format!("{}/migrated.duck", dir);
        std::fs::write(&v1path, &v1).unwrap();
        let mut vp = load_classified(&v1path).unwrap();
        let vrows = p_select_all(&mut vp, b"alpha").unwrap();
        let migrated_bytes = std::fs::read(&v1path).unwrap();
        let bak = std::fs::read(format!("{}.bak-v0", v1path))
            .unwrap();
        c.check(
            vrows.len() == 3
                && vrows[0][0] == Cell::Int(0)
                && vrows[2][0] == Cell::Int(2)
                && &migrated_bytes[0..8] == b"DUCKDB7\n"
                && bak == v1
                && p_select_all(&mut vp, b"kv").unwrap().is_empty(),
            "DUCKDB1 decode migrate",
        );
        // V1 checksum corrupt refused untouched.
        let mut v1bad = v1.clone();
        v1bad[20] ^= 0xff;
        let v1badpath = format!("{}/v1bad.duck", dir);
        std::fs::write(&v1badpath, &v1bad).unwrap();
        c.check(
            load_classified(&v1badpath).is_err()
                && std::fs::read(&v1badpath).unwrap() == v1bad,
            "DUCKDB1 checksum refused",
        );
        // V2 header v1 + snapshot + journal insert.
        let mut snap: Vec<u8> = vec![b'S'];
        db_format::put_u32(&mut snap, 1);
        put_str(&mut snap, b"alpha");
        db_format::put_u32(&mut snap, 1);
        put_str(&mut snap, b"id");
        db_format::put_u32(&mut snap, 1);
        put_cell(&mut snap, &Cell::Int(1));
        let mut header: Vec<u8> = vec![b'H'];
        db_format::put_u32(&mut header, 1);
        db_format::put_u32(&mut header, 0);
        let mut ins: Vec<u8> = vec![b'I'];
        put_str(&mut ins, b"alpha");
        db_format::put_u32(&mut ins, 1);
        put_cell(&mut ins, &Cell::Int(2));
        let mut v2: Vec<u8> = b"DUCKDB2\n".to_vec();
        let mut fi: usize = 0;
        let frames: Vec<Vec<u8>> = vec![header, snap, ins];
        while fi < frames.len() {
            db_format::put_u32(&mut v2, frames[fi].len() as u32);
            v2.extend_from_slice(&frames[fi]);
            v2.extend_from_slice(&md5(&frames[fi]));
            fi += 1;
        }
        let v2path = format!("{}/v2.duck", dir);
        std::fs::write(&v2path, &v2).unwrap();
        let mut v2p = load_classified(&v2path).unwrap();
        c.check(
            v2p.base_format == 2
                && p_select_all(&mut v2p, b"alpha").unwrap().len()
                    == 2,
            "DUCKDB2 decode journal",
        );
        // First save upgrades with .bak-fmt2.
        p_insert(&mut v2p, b"alpha", vec![Cell::Int(3)]).unwrap();
        save_classified(&mut v2p, &v2path).unwrap();
        c.check(
            std::fs::read(format!("{}.bak-fmt2", v2path)).unwrap()
                == v2
                && &std::fs::read(&v2path).unwrap()[0..8]
                    == b"DUCKDB7\n",
            "DUCKDB2 format upgrade backup",
        );
        // V2 torn tail dropped, complete-invalid refused.
        let mut v2torn = v2.clone();
        v2torn.extend_from_slice(&[0, 0, 0, 9, b'I']);
        let v2tornpath = format!("{}/v2torn.duck", dir);
        std::fs::write(&v2tornpath, &v2torn).unwrap();
        let mut tp = load_classified(&v2tornpath).unwrap();
        c.check(
            tp.base_torn
                && p_select_all(&mut tp, b"alpha").unwrap().len()
                    == 2,
            "DUCKDB2 torn tail",
        );
        let mut badframe: Vec<u8> = vec![b'I'];
        put_str(&mut badframe, b"alpha");
        db_format::put_u32(&mut badframe, 1);
        put_cell(&mut badframe, &Cell::Int(9));
        let mut v2bad = v2.clone();
        db_format::put_u32(&mut v2bad, badframe.len() as u32);
        v2bad.extend_from_slice(&badframe);
        v2bad.extend_from_slice(&[0u8; 16]);
        let v2badpath = format!("{}/v2bad.duck", dir);
        std::fs::write(&v2badpath, &v2bad).unwrap();
        match load_classified(&v2badpath) {
            Err(e) => c.check(
                e.message.contains("journal offset"),
                "DUCKDB2 complete-invalid located",
            ),
            Ok(_) => c.check(false, "DUCKDB2 complete-invalid located"),
        }
    }
    // ---- Batch 4: DUCKDB3 + X index lookup ----
    {
        use crate::db_format::{put_cell, put_str, put_u64};
        // T segment with two wide rows.
        let mut row0: Vec<u8> = Vec::new();
        put_cell(&mut row0, &Cell::Int(0));
        put_cell(&mut row0, &Cell::Text(b"zero".to_vec()));
        let mut row1: Vec<u8> = Vec::new();
        put_cell(&mut row1, &Cell::Int(1));
        put_cell(&mut row1, &Cell::Text(b"one".to_vec()));
        let mut seg: Vec<u8> = vec![b'T'];
        db_format::put_u32(&mut seg, 2);
        db_format::put_u32(&mut seg, row0.len() as u32);
        seg.extend_from_slice(&row0);
        db_format::put_u32(&mut seg, row1.len() as u32);
        seg.extend_from_slice(&row1);
        // Directory length is fixed-width; compute the
        // segment/index offsets from it.
        let mut dir_probe: Vec<u8> = vec![b'G'];
        put_u64(&mut dir_probe, 0);
        db_format::put_u32(&mut dir_probe, 1);
        put_str(&mut dir_probe, b"alpha");
        db_format::put_u32(&mut dir_probe, 2);
        put_str(&mut dir_probe, b"id");
        put_str(&mut dir_probe, b"name");
        db_format::put_u32(&mut dir_probe, 2);
        db_format::put_u32(&mut dir_probe, 1);
        put_u64(&mut dir_probe, 0);
        db_format::put_u32(&mut dir_probe, seg.len() as u32);
        db_format::put_u32(&mut dir_probe, 2);
        db_format::put_u32(&mut dir_probe, 1);
        put_str(&mut dir_probe, b"alpha");
        put_str(&mut dir_probe, b"id");
        put_u64(&mut dir_probe, 0);
        db_format::put_u32(&mut dir_probe, 0);
        let dir_len = dir_probe.len();
        let header_frame_len = 4 + 5 + 16;
        let seg_offset = 8 + header_frame_len + 4 + dir_len + 16;
        let idx_offset = seg_offset + 4 + seg.len() + 16;
        let row0_off = seg_offset + 4 + 5 + 4;
        let row1_off = row0_off + row0.len() + 4;
        // X index payload.
        let mut x: Vec<u8> = vec![b'X'];
        put_str(&mut x, b"alpha");
        put_str(&mut x, b"id");
        db_format::put_u32(&mut x, 2);
        put_cell(&mut x, &Cell::Int(1));
        put_u64(&mut x, row1_off as u64);
        db_format::put_u32(&mut x, row1.len() as u32);
        x.extend_from_slice(&md5(&row1)[0..4]);
        put_cell(&mut x, &Cell::Int(0));
        put_u64(&mut x, row0_off as u64);
        db_format::put_u32(&mut x, row0.len() as u32);
        x.extend_from_slice(&md5(&row0)[0..4]);
        let snapshot_end = idx_offset + 4 + x.len() + 16;
        // Real directory with offsets.
        let mut dirpayload: Vec<u8> = vec![b'G'];
        put_u64(&mut dirpayload, snapshot_end as u64);
        db_format::put_u32(&mut dirpayload, 1);
        put_str(&mut dirpayload, b"alpha");
        db_format::put_u32(&mut dirpayload, 2);
        put_str(&mut dirpayload, b"id");
        put_str(&mut dirpayload, b"name");
        db_format::put_u32(&mut dirpayload, 2);
        db_format::put_u32(&mut dirpayload, 1);
        put_u64(&mut dirpayload, seg_offset as u64);
        db_format::put_u32(&mut dirpayload, seg.len() as u32);
        db_format::put_u32(&mut dirpayload, 2);
        db_format::put_u32(&mut dirpayload, 1);
        put_str(&mut dirpayload, b"alpha");
        put_str(&mut dirpayload, b"id");
        put_u64(&mut dirpayload, idx_offset as u64);
        db_format::put_u32(&mut dirpayload, x.len() as u32);
        assert!(dirpayload.len() == dir_len);
        let mut header: Vec<u8> = vec![b'H'];
        db_format::put_u32(&mut header, 1);
        let mut file: Vec<u8> = b"DUCKDB3\n".to_vec();
        let frames: Vec<Vec<u8>> = vec![header, dirpayload, seg, x];
        let mut fi: usize = 0;
        while fi < frames.len() {
            db_format::put_u32(&mut file, frames[fi].len() as u32);
            file.extend_from_slice(&frames[fi]);
            file.extend_from_slice(&md5(&frames[fi]));
            fi += 1;
        }
        let v3path = format!("{}/v3x.duck", dir);
        std::fs::write(&v3path, &file).unwrap();
        let mut v3p = load_classified(&v3path).unwrap();
        let hit = p_lookup_by_classified(&mut v3p, b"alpha", b"id", &Cell::Int(1))
            .unwrap();
        c.check(
            v3p.base_format == 3
                && hit.len() == 1
                && hit[0][1] == Cell::Text(b"one".to_vec())
                && p_select_all(&mut v3p, b"alpha").unwrap().len()
                    == 2,
            "DUCKDB3 X lookup",
        );
    }
    // ---- Batch 4: ack seam ----
    {
        let apath = format!("{}/ack.duck", dir);
        let mut ap = open_persist_db();
        p_create_table_classified(&mut ap, b"alpha", vec![b"id".to_vec()]).unwrap();
        p_insert(&mut ap, b"alpha", vec![Cell::Int(1)]).unwrap();
        let first = ack_append_classified(&mut ap, &apath).unwrap();
        p_insert(&mut ap, b"alpha", vec![Cell::Int(2)]).unwrap();
        let second = ack_append_classified(&mut ap, &apath).unwrap();
        let idle = ack_append_classified(&mut ap, &apath).unwrap();
        p_insert(&mut ap, b"alpha", vec![Cell::Int(3)]).unwrap();
        let checkpointed =
            ack_checkpoint_classified(&mut ap, &apath, 0).unwrap();
        p_insert(&mut ap, b"alpha", vec![Cell::Int(4)]).unwrap();
        ack_compact_classified(&mut ap, &apath).unwrap();
        let mut ap2 = load_classified(&apath).unwrap();
        c.check(
            first == AckOutcome::Snapshot
                && second == AckOutcome::Appended
                && idle == AckOutcome::Noop
                && checkpointed
                && p_select_all(&mut ap2, b"alpha").unwrap().len()
                    == 4,
            "ack seam outcomes",
        );
    }
    // ---- Fix S4: integrity multi-issue list ----
    {
        // alpha 2100 rows = 3 segments, beta 1 segment,
        // one persisted index, then a journal append.
        let mpath = format!("{}/multi.duck", dir);
        let mut mp = open_persist_db();
        p_create_table_classified(&mut mp, b"alpha", cols2()).unwrap();
        let mut i: i64 = 0;
        while i < 2100 {
            p_insert(
                &mut mp,
                b"alpha",
                row2(i, format!("n{}", i).as_bytes()),
            )
            .unwrap();
            i += 1;
        }
        p_create_table_classified(&mut mp, b"beta", cols2()).unwrap();
        p_insert(&mut mp, b"beta", row2(7, b"b7")).unwrap();
        p_create_index_classified(&mut mp, b"alpha", b"id").unwrap();
        save_snapshot_classified(&mut mp, &mpath).unwrap();
        p_insert(&mut mp, b"alpha", row2(2100, b"n2100")).unwrap();
        save_classified(&mut mp, &mpath).unwrap();
        let healthy = std::fs::read(&mpath).unwrap();
        let directory = dir_of(&healthy);
        c.check(
            directory.tables[0].segments.len() == 3
                && directory.tables[1].segments.len() == 1
                && directory.indexes.len() == 1,
            "multi fixture shape",
        );
        let ok_report = integrity_check_file(&mpath).unwrap();
        c.check(
            ok_report.ok
                && ok_report.format == 7
                && ok_report.tables == 2
                && ok_report.rows == 2102
                && ok_report.segments_checked == 4
                && ok_report.indexes_checked == 1
                && ok_report.journal_frames == 1
                && ok_report.torn_tail_bytes == 0
                && integrity_report_to_lines(&ok_report)
                    == vec![String::from("ok")],
            "integrity healthy multi",
        );
        // Corrupt segment 0, segment 2, the index frame
        // and the journal frame: one report lists all
        // four, in segment/index/journal order.
        let mut corrupt = healthy.clone();
        let seg0 = directory.tables[0].segments[0].offset as usize;
        let seg2 = directory.tables[0].segments[2].offset as usize;
        let idx = directory.indexes[0].offset as usize;
        let journal_off = directory.snapshot_end as usize;
        corrupt[seg0 + 10] ^= 0xff;
        corrupt[seg2 + 10] ^= 0xff;
        corrupt[idx + 10] ^= 0xff;
        corrupt[journal_off + 6] ^= 0xff;
        let cpath = format!("{}/corrupt_multi.duck", dir);
        std::fs::write(&cpath, &corrupt).unwrap();
        let report = integrity_check_file(&cpath).unwrap();
        let lines = integrity_report_to_lines(&report);
        c.check(
            !report.ok
                && report.issues.len() == 4
                && report.segments_checked == 4
                && report.indexes_checked == 1
                && report.journal_frames == 0
                && report.rows == 2101
                && report.issues[0].offset == seg0
                && report.issues[0].segment == Some(0)
                && report.issues[1].offset == seg2
                && report.issues[1].segment == Some(2)
                && report.issues[2].offset == idx
                && report.issues[2].segment.is_none()
                && report.issues[3].offset == journal_off
                && lines[0].contains("table alpha segment 0")
                && lines[1].contains("table alpha segment 2")
                && lines[2].contains("index alpha.id")
                && lines[3].contains("at journal offset"),
            "integrity lists all damage",
        );
        c.check(
            std::fs::read(&cpath).unwrap() == corrupt,
            "integrity leaves file untouched",
        );
        // Salvage: segment 1 (1024 rows) + beta survive,
        // index rebuilt, journal frame dropped.
        let rpath = format!("{}/corrupt_multi.recovered.duck", dir);
        let recovered = recover_file(&cpath, &rpath).unwrap();
        c.check(
            recovered.rows_recovered == 1025
                && recovered.rows_dropped == 1076
                && recovered.segments_recovered == 2
                && recovered.segments_dropped == 2
                && recovered.indexes_dropped == 1
                && recovered.journal_frames_recovered == 0
                && recovered.journal_frames_dropped == 1
                && recovered.dropped.len() == 4
                && recovered.dropped[0].rows_dropped == 1024
                && recovered.dropped[1].rows_dropped == 52,
            "salvage multi counts",
        );
        let mut rp = load_no_migrate(&rpath).unwrap();
        let alpha_rows = p_select_all(&mut rp, b"alpha").unwrap();
        c.check(
            alpha_rows.len() == 1024
                && alpha_rows[0][0] == Cell::Int(1024)
                && alpha_rows[1023][0] == Cell::Int(2047)
                && p_select_all(&mut rp, b"beta").unwrap().len()
                    == 1
                && integrity_check_file(&rpath).unwrap().ok,
            "salvage multi rows readable",
        );
        c.check(
            std::fs::read(&cpath).unwrap() == corrupt,
            "recover leaves source untouched",
        );
        // Never clobbers: existing dst and src = dst.
        c.check(
            recover_file(&cpath, &rpath).is_err()
                && recover_file(&cpath, &cpath).is_err()
                && std::fs::read(&cpath).unwrap() == corrupt,
            "recover never clobbers",
        );
    }
    // ---- Fix S4: chunk table + index record type ----
    {
        let spath = format!("{}/small.duck", dir);
        let mut sp = open_persist_db();
        p_create_table_classified(&mut sp, b"alpha", cols2()).unwrap();
        p_insert(&mut sp, b"alpha", row2(0, b"n0")).unwrap();
        p_insert(&mut sp, b"alpha", row2(1, b"n1")).unwrap();
        p_create_index_classified(&mut sp, b"alpha", b"id").unwrap();
        save_snapshot_classified(&mut sp, &spath).unwrap();
        let healthy = std::fs::read(&spath).unwrap();
        let directory = dir_of(&healthy);
        let chunk_table =
            directory.tables[0].segments[0].chunk_table.clone();
        c.check(!chunk_table.is_empty(), "packed chunk table present");
        // Flip a chunk-table byte inside the directory
        // payload, then repair the directory frame
        // checksum: segment payload still decodes, the
        // chunk table alone convicts it. Also flip the
        // index record type and repair its checksum.
        let mut corrupt = healthy.clone();
        let chunk_at = find_subslice(&corrupt, &chunk_table);
        corrupt[chunk_at] ^= 0xff;
        let (_h, dir_off) =
            parse_frame_seq_any(&corrupt, 7, 8).unwrap();
        let (dir_payload, dir_end) =
            parse_frame_seq_any(&healthy, 7, dir_off).unwrap();
        let dir_len = dir_payload.len();
        let fixed_payload =
            corrupt[dir_off + 4..dir_off + 4 + dir_len].to_vec();
        let sum = db_format::lane64(&fixed_payload);
        let mut k: usize = 0;
        while k < 8 {
            corrupt[dir_end - 8 + k] =
                (sum >> (56 - 8 * k)) as u8;
            k += 1;
        }
        let idx = directory.indexes[0].offset as usize;
        let idx_len = directory.indexes[0].len as usize;
        corrupt[idx + 4] = b'Q';
        let idx_payload =
            corrupt[idx + 4..idx + 4 + idx_len].to_vec();
        let isum = db_format::lane64(&idx_payload);
        let mut k: usize = 0;
        while k < 8 {
            corrupt[idx + 4 + idx_len + k] =
                (isum >> (56 - 8 * k)) as u8;
            k += 1;
        }
        let cpath = format!("{}/corrupt_chunk.duck", dir);
        std::fs::write(&cpath, &corrupt).unwrap();
        let report = integrity_check_file(&cpath).unwrap();
        c.check(
            report.issues.len() == 2
                && report.issues[0]
                    .message
                    .contains("segment chunk checksum mismatch")
                && report.issues[1]
                    .message
                    .contains("bad index record type"),
            "integrity chunk + index type",
        );
        let rpath = format!("{}/corrupt_chunk.recovered.duck", dir);
        let recovered = recover_file(&cpath, &rpath).unwrap();
        c.check(
            recovered.rows_recovered == 0
                && recovered.rows_dropped == 2
                && recovered.indexes_dropped == 1
                && integrity_check_file(&rpath).unwrap().ok,
            "salvage chunk segment drops",
        );
    }
    // ---- Fix S4: truncated snapshot salvage ----
    {
        // small.duck shape again, truncated at the
        // index frame: directory survives, segments
        // inside the file salvage, index beyond EOF.
        let spath = format!("{}/small.duck", dir);
        let healthy = std::fs::read(&spath).unwrap();
        let directory = dir_of(&healthy);
        let idx = directory.indexes[0].offset as usize;
        let truncated = healthy[0..idx].to_vec();
        let tpath = format!("{}/truncated.duck", dir);
        std::fs::write(&tpath, &truncated).unwrap();
        let report = integrity_check_file(&tpath).unwrap();
        c.check(
            !report.ok
                && report.issues.len() == 1
                && report.issues[0].offset == 8
                && report.issues[0]
                    .message
                    .contains("snapshot end out of range"),
            "integrity truncated snapshot",
        );
        let rpath = format!("{}/truncated.recovered.duck", dir);
        let recovered = recover_file(&tpath, &rpath).unwrap();
        c.check(
            recovered.rows_recovered == 2
                && recovered.segments_recovered == 1
                && recovered.indexes_dropped == 1
                && recovered.dropped.len() == 1
                && recovered.dropped[0]
                    .message
                    .contains("truncated; index rebuilt")
                && integrity_check_file(&rpath).unwrap().ok,
            "salvage truncated snapshot",
        );
    }
    // ---- Fix S4: journal semantic drop + continue,
    // batch atomicity ----
    {
        let spath = format!("{}/small.duck", dir);
        let healthy = std::fs::read(&spath).unwrap();
        // Batch frame: good insert + insert into a
        // ghost table. Then a good insert frame.
        let batch = encode_save_frame(&[
            JournalOp::JInsert(
                b"alpha".to_vec(),
                row2(50, b"n50"),
            ),
            JournalOp::JInsert(
                b"ghost".to_vec(),
                row2(1, b"g1"),
            ),
        ])
        .unwrap();
        let good = encode_save_frame(&[JournalOp::JInsert(
            b"alpha".to_vec(),
            row2(51, b"n51"),
        )])
        .unwrap();
        let mut data = healthy.clone();
        data.extend_from_slice(&batch);
        data.extend_from_slice(&good);
        let jpath = format!("{}/journal_semantic.duck", dir);
        std::fs::write(&jpath, &data).unwrap();
        let report = integrity_check_file(&jpath).unwrap();
        c.check(
            !report.ok
                && report.issues.len() == 1
                && report.journal_frames == 0
                && report.rows == 2,
            "integrity journal stops at bad frame",
        );
        let rpath =
            format!("{}/journal_semantic.recovered.duck", dir);
        let recovered = recover_file(&jpath, &rpath).unwrap();
        let mut rp = load_no_migrate(&rpath).unwrap();
        let rows = p_select_all(&mut rp, b"alpha").unwrap();
        c.check(
            recovered.journal_frames_dropped == 1
                && recovered.journal_frames_recovered == 1
                && recovered.rows_recovered == 3
                && rows.len() == 3
                && rows[2][0] == Cell::Int(51),
            "salvage journal atomic drop then continue",
        );
        // Implausible journal length: tail drops whole.
        let mut data2 = healthy.clone();
        data2.extend_from_slice(&[0xff, 0xff, 0xff, 0xff, 1, 2, 3]);
        let lpath = format!("{}/journal_badlen.duck", dir);
        std::fs::write(&lpath, &data2).unwrap();
        let lreport = integrity_check_file(&lpath).unwrap();
        let lrpath =
            format!("{}/journal_badlen.recovered.duck", dir);
        let lrecovered = recover_file(&lpath, &lrpath).unwrap();
        c.check(
            lreport.issues.len() == 1
                && lreport.issues[0]
                    .message
                    .contains("tail garbage is not auto-dropped")
                && lrecovered.journal_frames_dropped == 1
                && lrecovered.dropped[0]
                    .message
                    .contains("cannot resync")
                && lrecovered.rows_recovered == 2,
            "journal bad length cannot resync",
        );
    }
    // ---- Fix S4: torn tail, bad magic, future,
    // missing, legacy integrity ----
    {
        let spath = format!("{}/small.duck", dir);
        let healthy = std::fs::read(&spath).unwrap();
        let mut torn = healthy.clone();
        torn.extend_from_slice(&[9, 9, 9]);
        let tpath = format!("{}/torn.duck", dir);
        std::fs::write(&tpath, &torn).unwrap();
        let report = integrity_check_file(&tpath).unwrap();
        c.check(
            report.ok && report.torn_tail_bytes == 3,
            "integrity torn tail ok",
        );
        let rpath = format!("{}/torn.recovered.duck", dir);
        let recovered = recover_file(&tpath, &rpath).unwrap();
        c.check(
            recovered.torn_tail_bytes == 3
                && recovered.dropped.is_empty()
                && recover_report_to_lines(&recovered)
                    == vec![String::from(
                        "torn tail: 3 bytes dropped",
                    )]
                && std::fs::read(&rpath).unwrap() == healthy,
            "recover torn tail clean prefix copy",
        );
        // Bad magic + future format: report, no dst.
        let bpath = format!("{}/badmagic.duck", dir);
        std::fs::write(&bpath, b"NOTADUCKFILE").unwrap();
        let breport = integrity_check_file(&bpath).unwrap();
        let brpath = format!("{}/badmagic.recovered.duck", dir);
        c.check(
            !breport.ok
                && breport.format == 0
                && breport.issues[0]
                    .message
                    .contains("bad magic")
                && recover_file(&bpath, &brpath).is_err()
                && std::fs::metadata(&brpath).is_err(),
            "bad magic report + recover refusal",
        );
        let fpath = format!("{}/future.duck", dir);
        std::fs::write(&fpath, b"DUCKDB9\nrest").unwrap();
        let freport = integrity_check_file(&fpath).unwrap();
        c.check(
            !freport.ok
                && freport.format == 0
                && freport.issues[0].kind
                    == db_engine::ErrorKind::UnsupportedFile
                && freport.issues[0]
                    .message
                    .contains("unsupported duck file format DUCKDB9"),
            "future format report",
        );
        // Only an unreadable path is an Err.
        match integrity_check_file(&format!("{}/missing.duck", dir))
        {
            Err(e) => c.check(
                e.kind == db_engine::ErrorKind::IoError
                    && e.message
                        == "load: No such file or directory",
                "integrity missing is io error",
            ),
            Ok(_) => c.check(false, "integrity missing is io error"),
        }
        c.check(
            integrity_check_file(&dir).is_err(),
            "integrity directory refused",
        );
    }
    // ---- Fix S4: load_no_migrate vs migration ----
    {
        use crate::db_format::{put_cell, put_str};
        // DUCKDB1 schema v0 fixture (same shape as the
        // migration block above, fresh copy).
        let mut v1: Vec<u8> = b"DUCKDB1\n".to_vec();
        db_format::put_u32(&mut v1, 1);
        put_str(&mut v1, b"alpha");
        db_format::put_u32(&mut v1, 2);
        put_str(&mut v1, b"id");
        put_str(&mut v1, b"name");
        db_format::put_u32(&mut v1, 3);
        let mut r: i64 = 2;
        while r >= 0 {
            put_cell(&mut v1, &Cell::Int(r));
            put_cell(
                &mut v1,
                &Cell::Text(format!("n{}", r).into_bytes()),
            );
            r -= 1;
        }
        let trailer = md5(&v1);
        v1.extend_from_slice(&trailer);
        let npath = format!("{}/nomig.duck", dir);
        std::fs::write(&npath, &v1).unwrap();
        std::fs::write(format!("{}/nomig_oracle.duck", dir), &v1)
            .unwrap();
        // Integrity + recover never migrate a legacy
        // file: format 1 report, byte-identical copy.
        let report = integrity_check_file(&npath).unwrap();
        let rpath = format!("{}/nomig.recovered.duck", dir);
        let recovered = recover_file(&npath, &rpath).unwrap();
        c.check(
            report.ok
                && report.format == 1
                && report.rows == 3
                && recovered.format == 1
                && std::fs::read(&rpath).unwrap() == v1
                && std::fs::read(&npath).unwrap() == v1,
            "legacy integrity/recover no migrate",
        );
        // load_no_migrate: schema v0 as-is, no kv
        // reconcile, no .bak, bytes untouched.
        let mut np = load_no_migrate(&npath).unwrap();
        c.check(
            np.db.schema_version == 0
                && p_select_all(&mut np, b"alpha").unwrap().len()
                    == 3
                && p_select_all(&mut np, b"kv").is_err()
                && std::fs::read(&npath).unwrap() == v1
                && std::fs::metadata(format!("{}.bak-v0", npath))
                    .is_err(),
            "load_no_migrate v1 untouched",
        );
        // The migrating load on the same file does
        // reconcile + rewrite + rollback copy.
        let mp = load_classified(&npath).unwrap();
        c.check(
            mp.db.schema_version == 1
                && &std::fs::read(&npath).unwrap()[0..8]
                    == b"DUCKDB7\n"
                && std::fs::read(format!("{}.bak-v0", npath))
                    .unwrap()
                    == v1,
            "load migrates where no_migrate did not",
        );
        // Segmented schema-v0 file: same distinction.
        let v0path = format!("{}/nomig_v0.duck", dir);
        let mut v0p = open_persist_db();
        v0p.db.schema_version = 0;
        p_create_table_classified(&mut v0p, b"alpha", cols2())
            .unwrap();
        p_insert(&mut v0p, b"alpha", row2(1, b"n1")).unwrap();
        save_snapshot_classified(&mut v0p, &v0path).unwrap();
        let v0bytes = std::fs::read(&v0path).unwrap();
        let np0 = load_no_migrate(&v0path).unwrap();
        let report0 = integrity_check_file(&v0path).unwrap();
        c.check(
            np0.db.schema_version == 0
                && report0.ok
                && std::fs::read(&v0path).unwrap() == v0bytes
                && std::fs::metadata(format!("{}.bak-v0", v0path))
                    .is_err(),
            "load_no_migrate segmented v0 untouched",
        );
        // Damaged v0 salvage product also stays v0:
        // recover never migrates, load does later.
        let mut v0bad = v0bytes.clone();
        let v0dir = dir_of(&v0bad);
        let v0seg =
            v0dir.tables[0].segments[0].offset as usize;
        v0bad[v0seg + 10] ^= 0xff;
        let v0badpath = format!("{}/nomig_v0_bad.duck", dir);
        std::fs::write(&v0badpath, &v0bad).unwrap();
        let v0recpath =
            format!("{}/nomig_v0_bad.recovered.duck", dir);
        let v0recovered =
            recover_file(&v0badpath, &v0recpath).unwrap();
        let v0rp = load_no_migrate(&v0recpath).unwrap();
        c.check(
            v0recovered.rows_dropped == 1
                && v0rp.db.schema_version == 0
                && std::fs::read(&v0badpath).unwrap() == v0bad,
            "recover damaged v0 stays v0",
        );
        let mp0 = load_classified(&v0path).unwrap();
        c.check(
            mp0.db.schema_version == 1
                && std::fs::metadata(format!("{}.bak-v0", v0path))
                    .is_ok(),
            "load migrates segmented v0",
        );
    }
    print_rows(&mut pdb);
    println!("passed={} failed={}", c.passed, c.failed);
    if c.failed > 0 {
        std::process::exit(1);
    }
}
EOF
bash test/build_foreign.sh s1_persist_test "$TMP/main.rt" "$TMP/s1_persist_test" 2>/dev/null
mkdir -p "$TMP/work"
OUT="$("$TMP/s1_persist_test" selftest "$TMP/work")"
echo "$OUT"
echo "$OUT" | grep -q "failed=0"
# Optional differential against the OCaml duck oracle.
DUCK_OCAML="${DUCK_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_main.exe}"
if [ -x "$DUCK_OCAML" ]; then
  cat > "$TMP/synth.dump" <<'DUMP'
BEGIN TRANSACTION;
CREATE TABLE "alpha" ("id","name");
INSERT INTO "alpha" VALUES (0,'n0');
INSERT INTO "alpha" VALUES (1,'n1');
INSERT INTO "alpha" VALUES (2,'n2');
CREATE TABLE "beta" ("k","v");
INSERT INTO "beta" VALUES ('k0',0);
CREATE INDEX "idx_alpha_id" ON "alpha"("id");
COMMIT;
DUMP
  "$DUCK_OCAML" import "$TMP/synth.dump" "$TMP/synth.duck" >/dev/null
  # OCaml-generated file loads in Rattle, rows identical.
  "$TMP/s1_persist_test" dumpfile "$TMP/synth.duck" > "$TMP/rattle_rows.txt"
  echo "$OUT" | grep "^ROW " > "$TMP/want_rows.txt"
  cmp "$TMP/want_rows.txt" "$TMP/rattle_rows.txt"
  echo "ocaml file rattle load rows: ok"
  # Rattle snapshot save is byte-identical to the
  # OCaml import snapshot of the same logical db.
  if cmp "$TMP/synth.duck" "$TMP/work/rattle.duck"; then
    echo "snapshot bytes identical: ok ($(stat -c%s "$TMP/synth.duck") bytes)"
  else
    echo "snapshot bytes differ: ocaml $(stat -c%s "$TMP/synth.duck") rattle $(stat -c%s "$TMP/work/rattle.duck")" >&2
    exit 1
  fi
  # Rattle-saved file dumps identically in OCaml and
  # passes integrity-check.
  "$DUCK_OCAML" dump "$TMP/work/rattle.duck" > "$TMP/oracle.dump"
  "$DUCK_OCAML" dump "$TMP/synth.duck" > "$TMP/oracle_synth.dump"
  cmp "$TMP/oracle.dump" "$TMP/oracle_synth.dump"
  "$DUCK_OCAML" integrity-check "$TMP/work/rattle.duck" >/dev/null
  echo "rattle file ocaml dump + integrity: ok"
  # Rattle journal append file dumps in OCaml with
  # the appended row.
  "$DUCK_OCAML" dump "$TMP/work/rattle_append.duck" > "$TMP/oracle_append.dump"
  grep -qx "INSERT INTO \"alpha\" VALUES (3,'n3');" "$TMP/oracle_append.dump"
  echo "rattle append ocaml dump: ok"
  # Compaction equivalence: OCaml vacuum of the
  # append file and the Rattle-compacted file dump
  # the same rows.
  cp "$TMP/work/rattle_append.duck" "$TMP/vacuum.duck"
  "$DUCK_OCAML" vacuum "$TMP/vacuum.duck" >/dev/null
  "$DUCK_OCAML" dump "$TMP/vacuum.duck" > "$TMP/oracle_vacuum.dump"
  "$DUCK_OCAML" dump "$TMP/work/rattle_compact.duck" > "$TMP/oracle_compact.dump"
  cmp "$TMP/oracle_vacuum.dump" "$TMP/oracle_compact.dump"
  "$TMP/s1_persist_test" dumpfile "$TMP/vacuum.duck" > "$TMP/vacuum_rows.txt"
  grep -qx "ROW alpha 3 n3" "$TMP/vacuum_rows.txt"
  echo "compaction equivalence: ok"
  # FK refusal string is the OCaml pinned string.
  grep -q "FOREIGN KEY constraint failed: %s.%s -> %s" ../lib/duck_db.ml
  echo "fk error string pinned: ok"
  # Batch 4 oracle: preserving/migrated/txn/v3 files
  # read back by the OCaml binary. It cannot generate
  # retired DUCKDB1/2/3 or X/Y/Z fixtures, so those
  # are crafted byte-by-byte in the selftest and the
  # differential direction is OCaml reading ours.
  "$DUCK_OCAML" integrity-check "$TMP/work/preserving.duck" >/dev/null
  "$DUCK_OCAML" dump "$TMP/work/preserving.duck" > "$TMP/preserving.dump"
  grep -qx "INSERT INTO \"beta\" VALUES (100);" "$TMP/preserving.dump"
  echo "oracle preserving ok"
  "$DUCK_OCAML" integrity-check "$TMP/work/migrated.duck" >/dev/null
  "$DUCK_OCAML" dump "$TMP/work/migrated.duck" > "$TMP/migrated.dump"
  grep -qx "INSERT INTO \"alpha\" VALUES (2,'n2');" "$TMP/migrated.dump"
  echo "oracle migrated v1 ok"
  "$DUCK_OCAML" dump "$TMP/work/txn-main.duck" > "$TMP/txn.dump"
  grep -qx "INSERT INTO \"alpha\" VALUES (2);" "$TMP/txn.dump"
  "$DUCK_OCAML" dump "$TMP/work/v3x.duck" > "$TMP/v3.dump"
  grep -qx "INSERT INTO \"alpha\" VALUES (1,'one');" "$TMP/v3.dump"
  echo "oracle txn+v3 ok"
  # Fix S4 oracle differential: synthetic corrupt
  # fixtures from the selftest. Integrity lines and
  # recover dropped lines must match the OCaml oracle
  # byte for byte (dst path normalized), and the
  # salvaged products must dump identically.
  for fixture in corrupt_multi corrupt_chunk truncated \
      journal_semantic journal_badlen torn badmagic future; do
    src="$TMP/work/$fixture.duck"
    "$TMP/s1_persist_test" integrity "$src" \
      > "$TMP/rattle_integrity.txt" 2>&1 || true
    "$DUCK_OCAML" integrity-check "$src" \
      > "$TMP/oracle_integrity.txt" 2>&1 || true
    cmp "$TMP/rattle_integrity.txt" "$TMP/oracle_integrity.txt"
    rm -f "$TMP/rattle_rec.duck" "$TMP/oracle_rec.duck"
    "$TMP/s1_persist_test" recover "$src" "$TMP/rattle_rec.duck" \
      > "$TMP/rattle_recover.txt" 2>&1 || true
    "$DUCK_OCAML" recover "$src" "$TMP/oracle_rec.duck" \
      > "$TMP/oracle_recover.txt" 2>&1 || true
    sed -i "s|$TMP/rattle_rec.duck|DST|g" "$TMP/rattle_recover.txt"
    sed -i "s|$TMP/oracle_rec.duck|DST|g" "$TMP/oracle_recover.txt"
    cmp "$TMP/rattle_recover.txt" "$TMP/oracle_recover.txt"
    if [ -f "$TMP/rattle_rec.duck" ]; then
      "$DUCK_OCAML" dump "$TMP/rattle_rec.duck" \
        > "$TMP/rattle_rec.dump"
      "$DUCK_OCAML" dump "$TMP/oracle_rec.duck" \
        > "$TMP/oracle_rec.dump"
      cmp "$TMP/rattle_rec.dump" "$TMP/oracle_rec.dump"
      "$DUCK_OCAML" integrity-check "$TMP/rattle_rec.duck" \
        >/dev/null
    else
      test ! -f "$TMP/oracle_rec.duck"
    fi
    echo "oracle integrity+recover $fixture ok"
  done
  # load_no_migrate differential: oracle dump of the
  # untouched DUCKDB1 fixture (dump loads without
  # migrating) carries the v0 rows as-is, and its
  # integrity/recover agree with ours above the line.
  "$DUCK_OCAML" dump "$TMP/work/nomig_oracle.duck" \
    > "$TMP/nomig.dump"
  grep -qx "PRAGMA user_version=0;" "$TMP/nomig.dump"
  grep -qx "INSERT INTO \"alpha\" VALUES (2,'n2');" "$TMP/nomig.dump"
  "$TMP/s1_persist_test" integrity "$TMP/work/nomig_oracle.duck" \
    > "$TMP/rattle_integrity.txt"
  "$DUCK_OCAML" integrity-check "$TMP/work/nomig_oracle.duck" \
    > "$TMP/oracle_integrity.txt"
  cmp "$TMP/rattle_integrity.txt" "$TMP/oracle_integrity.txt"
  echo "oracle load_no_migrate v1 ok"
else
  echo "ocaml oracle differential: skipped (no duck_main.exe)"
fi
echo "test_s1_persist: ok"
