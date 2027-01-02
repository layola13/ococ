#!/bin/bash
# S1 persistence batch synthetic test: builds a /tmp
# crate root that includes copies of src/db_format.rt,
# src/db_engine.rt and src/db_persist.rt as modules,
# against the precompiled std .rti roots only (never
# std source roots). The Rattle program self-checks
# the compact codec, MD5, segment/index payload
# codecs (P/U/V/W), snapshot plan, lazy snapshot +
# overlay reads, FK enforcement, change feed,
# save/load/append/compaction IO and torn vs
# complete-invalid tail judgement on synthetic
# alpha/beta/project/session shapes, and writes
# rattle.duck / rattle_compact.duck for the oracle.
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

pub fn main() {
    let args: Vec<String> = std::env::try_args().unwrap().collect();
    let mode = args[1].clone();
    if mode == "dumpfile" {
        let mut pdb = load(&args[2]).unwrap();
        print_rows(&mut pdb);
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
    c.check(
        decode_index_entries(&bad_dir, &bad_header)
            == Err(String::from("index block checksum mismatch")),
        "index block checksum",
    );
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
    c.check(!table_materialized(&pdb, b"alpha"), "evicted lazy after save");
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

    print_rows(&mut pdb);
    println!("passed={} failed={}", c.passed, c.failed);
    if c.failed > 0 {
        std::process::exit(1);
    }
}
EOF
"$RATTLE" build --crate-name s1_persist_test --output "$TMP/s1_persist_test" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  s1_persist_test="$TMP/main.rt,core,std" 2>/dev/null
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
else
  echo "ocaml oracle differential: skipped (no duck_main.exe)"
fi
echo "test_s1_persist: ok"
