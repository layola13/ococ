#!/bin/bash
# S1 engine batch synthetic test: builds a /tmp crate root
# that includes copies of src/db_format.rt and
# src/db_engine.rt as modules, against the precompiled std
# .rti roots only (never std source roots). The Rattle
# program self-checks the in-memory engine (table/kv,
# insert/replace/delete/get/scan, key index maintenance,
# keyed writes, journal encode/decode/replay incl. torn
# vs complete-invalid tail, savepoint/transaction
# rollback) on synthetic alpha/beta shapes and prints
# passed/failed counts plus canonical rows. Differential:
# the OCaml duck oracle imports the same synthetic dump,
# its dump rows must match the Rattle rows, and a
# Rattle-encoded journal batch frame appended to the
# oracle file must replay in OCaml to the expected rows;
# a torn append must drop, a complete-but-invalid append
# must refuse. Skipped when the OCaml binary is absent.
# Synthetic data only.
set -eu
cd "$(dirname "$0")/.."
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp src/db_format.rt "$TMP/db_format.rt"
cp src/db_engine.rt "$TMP/db_engine.rt"
cat > "$TMP/main.rt" <<'EOF'
mod db_format;
mod db_engine;
use db_engine::*;
use db_format::Cell;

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

fn err_is<T>(r: &Result<T, String>, want: &str) -> bool {
    match r {
        Err(e) => e == want,
        Ok(_) => false,
    }
}

pub fn main() {
    let args: Vec<String> = std::env::try_args().unwrap().collect();
    let mut c = Checker { passed: 0, failed: 0 };

    // ---- create / insert / select errors and order ----
    let mut db = open_db();
    c.check(create_table(&mut db, b"alpha", cols2()).is_ok(), "create alpha");
    c.check(
        err_is(&create_table(&mut db, b"alpha", cols2()), "table exists: alpha"),
        "create dup",
    );
    c.check(
        err_is(
            &create_table(&mut db, b"gamma", vec![b"x".to_vec(), b"x".to_vec()]),
            "duplicate column name",
        ),
        "dup column",
    );
    let long_name = vec![b'n'; 64];
    c.check(
        err_is(
            &create_table(&mut db, &long_name, cols2()),
            "table name over 63 bytes",
        ),
        "name bound",
    );
    let mut many_cols: Vec<Vec<u8>> = Vec::new();
    let mut ci: usize = 0;
    while ci < 41 {
        many_cols.push(format!("c{}", ci).into_bytes());
        ci += 1;
    }
    c.check(
        err_is(&create_table(&mut db, b"wide", many_cols), "over 40 columns"),
        "column bound",
    );
    c.check(
        err_is(&insert(&mut db, b"nope", row2(1, b"a")), "no such table: nope"),
        "insert no table",
    );
    c.check(
        err_is(
            &insert(&mut db, b"alpha", vec![Cell::Int(1)]),
            "column count mismatch",
        ),
        "insert width",
    );
    insert(&mut db, b"alpha", row2(0, b"n0")).unwrap();
    insert(&mut db, b"alpha", row2(1, b"n1")).unwrap();
    insert(&mut db, b"alpha", row2(2, b"n2")).unwrap();
    create_table(&mut db, b"beta", vec![b"k".to_vec(), b"v".to_vec()]).unwrap();
    insert(&mut db, b"beta", vec![txt(b"k0"), Cell::Int(0)]).unwrap();
    let alpha = select_all(&db, b"alpha").unwrap();
    c.check(
        alpha == vec![row2(0, b"n0"), row2(1, b"n1"), row2(2, b"n2")],
        "select insertion order",
    );
    c.check(table_row_count(&db, b"alpha") == 3, "row count");
    c.check(table_row_count(&db, b"nope") == 0, "row count unknown");
    c.check(
        table_names(&db) == vec![b"alpha".to_vec(), b"beta".to_vec()],
        "table names creation order",
    );
    // canonical rows for the OCaml oracle differential
    let mut ri: usize = 0;
    while ri < alpha.len() {
        if let Cell::Int(id) = alpha[ri][0] {
            if let Cell::Text(name) = &alpha[ri][1] {
                println!(
                    "ROW alpha {} {}",
                    id,
                    String::from_utf8(name.clone()).unwrap()
                );
            }
        }
        ri += 1;
    }
    println!("ROW beta k0 0");

    // table bound: 40 tables max
    let mut db40 = open_db();
    let mut ti: usize = 0;
    while ti < 40 {
        create_table(&mut db40, format!("t{}", ti).as_bytes(), cols2()).unwrap();
        ti += 1;
    }
    c.check(
        err_is(&create_table(&mut db40, b"t40", cols2()), "over 40 tables"),
        "table bound",
    );

    // ---- delete_where / map_rows_journal ----
    let mut d2 = open_db();
    create_table(&mut d2, b"t", cols2()).unwrap();
    insert(&mut d2, b"t", row2(1, b"a")).unwrap();
    insert(&mut d2, b"t", row2(2, b"b")).unwrap();
    insert(&mut d2, b"t", row2(1, b"c")).unwrap();
    let n = delete_where(&mut d2, b"t", |r: &Vec<Cell>| r[0] == Cell::Int(1))
        .unwrap();
    c.check(n == 2, "delete count");
    c.check(select_all(&d2, b"t").unwrap() == vec![row2(2, b"b")], "delete kept");
    // journal deletes newest first: (1,c) before (1,a)
    let j = &d2.journal;
    c.check(
        j[j.len() - 2] == JournalOp::JDelete(b"t".to_vec(), row2(1, b"c"))
            && j[j.len() - 1] == JournalOp::JDelete(b"t".to_vec(), row2(1, b"a")),
        "delete journal newest first",
    );
    let n0 = delete_where(&mut d2, b"t", |r: &Vec<Cell>| r[0] == Cell::Int(9))
        .unwrap();
    c.check(n0 == 0, "delete missing key no-op");
    map_rows_journal(&mut d2, b"t", |r: &Vec<Cell>| {
        if r[0] == Cell::Int(2) {
            row2(2, b"B")
        } else {
            r.clone()
        }
    })
    .unwrap();
    c.check(select_all(&d2, b"t").unwrap() == vec![row2(2, b"B")], "map replace");
    c.check(
        d2.journal[d2.journal.len() - 1]
            == JournalOp::JReplace(b"t".to_vec(), row2(2, b"b"), row2(2, b"B")),
        "map journals JReplace",
    );

    // ---- p15 put/insert/delete, qualified get/replace ----
    let mut d3 = open_db();
    create_table(&mut d3, b"t", cols2()).unwrap();
    insert(&mut d3, b"t", row2(1, b"a")).unwrap();
    insert(&mut d3, b"t", row2(1, b"b")).unwrap();
    insert(&mut d3, b"t", row2(2, b"c")).unwrap();
    // duplicate key rows are all replaced (OCaml map shape)
    p15_put(&mut d3, b"t", row2(1, b"X"), |r: &Vec<Cell>| {
        r[0] == Cell::Int(1)
    })
    .unwrap();
    c.check(
        select_all(&d3, b"t").unwrap()
            == vec![row2(1, b"X"), row2(1, b"X"), row2(2, b"c")],
        "p15_put replaces all dup key rows",
    );
    p15_put(&mut d3, b"t", row2(3, b"d"), |r: &Vec<Cell>| {
        r[0] == Cell::Int(3)
    })
    .unwrap();
    c.check(table_row_count(&d3, b"t") == 4, "p15_put inserts missing key");
    c.check(
        err_is(
            &p15_insert(&mut d3, b"t", row2(2, b"z"), |r: &Vec<Cell>| {
                r[0] == Cell::Int(2)
            }, b"t.id"),
            "UNIQUE constraint failed: t.id",
        ),
        "p15_insert unique",
    );
    let got = get_row_qualified(
        &mut d3,
        b"t",
        &[(b"id".to_vec(), Cell::Int(2))],
    )
    .unwrap();
    c.check(got == Some(row2(2, b"c")), "get_row_qualified hit");
    let miss = get_row_qualified(
        &mut d3,
        b"t",
        &[(b"id".to_vec(), Cell::Int(9))],
    )
    .unwrap();
    c.check(miss.is_none(), "get_row_qualified missing");
    c.check(
        err_is(
            &get_row_qualified(&mut d3, b"t", &[]),
            "row_get_qualified needs nkeys col/cell pairs",
        ),
        "get_row empty pairs",
    );
    c.check(
        err_is(
            &get_row_qualified(&mut d3, b"t", &[(b"zz".to_vec(), Cell::Int(1))]),
            "no such column: zz",
        ),
        "get_row bad column",
    );
    replace_qualified(&mut d3, b"t", &[b"id".to_vec()], row2(2, b"C")).unwrap();
    c.check(
        get_row_qualified(&mut d3, b"t", &[(b"id".to_vec(), Cell::Int(2))])
            .unwrap()
            == Some(row2(2, b"C")),
        "replace_qualified",
    );
    c.check(
        err_is(
            &replace_qualified(&mut d3, b"t", &[], row2(2, b"C")),
            "row_replace_qualified needs at least one key column",
        ),
        "replace empty key cols",
    );
    let dn = delete_keys_qualified(
        &mut d3,
        b"t",
        &[(b"id".to_vec(), Cell::Int(1))],
    )
    .unwrap();
    c.check(dn == 2, "delete_keys_qualified count");

    // import_rows validates all before inserting any
    let bad_import = import_rows(
        &mut d3,
        b"t",
        vec![row2(5, b"e"), vec![Cell::Int(6)]],
    );
    c.check(
        err_is(&bad_import, "import column count mismatch: t"),
        "import width",
    );
    c.check(
        get_row_qualified(&mut d3, b"t", &[(b"id".to_vec(), Cell::Int(5))])
            .unwrap()
            .is_none(),
        "import atomic",
    );

    // ---- kv family ----
    let mut dk = open_db();
    c.check(kv_delete_many(&mut dk, &[]).unwrap() == 0, "kv delete_many empty no table");
    kv_init(&mut dk).unwrap();
    kv_init(&mut dk).unwrap();
    kv_set(&mut dk, 100, b"a", b"1").unwrap();
    kv_set(&mut dk, 200, b"a", b"2").unwrap();
    c.check(kv_get(&dk, b"a") == Some(b"2".to_vec()), "kv get");
    c.check(kv_get(&dk, b"zz").is_none(), "kv get missing");
    c.check(
        kv_rows(&dk) == vec![(b"a".to_vec(), b"2".to_vec(), 100, 200)],
        "kv set preserves time_created",
    );
    kv_set_many(
        &mut dk,
        300,
        &[
            (b"p:1".to_vec(), b"x".to_vec()),
            (b"p:2".to_vec(), b"y".to_vec()),
            (b"p:1".to_vec(), b"z".to_vec()),
        ],
    )
    .unwrap();
    c.check(kv_get(&dk, b"p:1") == Some(b"z".to_vec()), "kv set_many dup last wins");
    c.check(
        kv_scan_prefix(&dk, b"p:")
            == vec![
                (b"p:1".to_vec(), b"z".to_vec()),
                (b"p:2".to_vec(), b"y".to_vec()),
            ],
        "kv scan_prefix sorted",
    );
    let kd = kv_delete_many(
        &mut dk,
        &[b"p:1".to_vec(), b"p:1".to_vec(), b"zz".to_vec()],
    )
    .unwrap();
    c.check(kd == 1, "kv delete_many dup/missing");
    c.check(kv_delete(&mut dk, b"a").unwrap() == 1, "kv delete");
    c.check(kv_delete(&mut dk, b"a").unwrap() == 0, "kv delete missing");

    // ---- key index maintenance + lookup ----
    let mut di = open_db();
    create_table(&mut di, b"t", cols2()).unwrap();
    insert(&mut di, b"t", row2(1, b"a")).unwrap();
    insert(&mut di, b"t", row2(2, b"b")).unwrap();
    insert(&mut di, b"t", row2(1, b"c")).unwrap();
    insert(&mut di, b"t", vec![Cell::Null, txt(b"n")]).unwrap();
    // scan path before any index declared
    c.check(
        lookup_by(&mut di, b"t", b"id", &Cell::Int(1)).unwrap()
            == vec![row2(1, b"a"), row2(1, b"c")],
        "lookup scan dup insertion order",
    );
    c.check(
        err_is(
            &lookup_by(&mut di, b"t", b"zz", &Cell::Int(1)),
            "no such column: t.zz",
        ),
        "lookup bad column",
    );
    c.check(
        err_is(&create_index(&mut di, b"nope", b"id"), "no such table: nope"),
        "create_index no table",
    );
    c.check(
        err_is(&create_index(&mut di, b"t", b"zz"), "no such column: t.zz"),
        "create_index bad column",
    );
    create_index(&mut di, b"t", b"id").unwrap();
    let journal_len = di.journal.len();
    create_index(&mut di, b"t", b"id").unwrap();
    c.check(di.journal.len() == journal_len, "create_index dup no-op no journal");
    c.check(
        declared_indexes(&di) == vec![(b"t".to_vec(), b"id".to_vec())],
        "declared indexes",
    );
    // absent cache stays absent across insert
    insert(&mut di, b"t", row2(1, b"d")).unwrap();
    c.check(di.indexes[0].cache.is_none(), "absent cache stays absent");
    c.check(
        lookup_by(&mut di, b"t", b"id", &Cell::Int(1)).unwrap()
            == vec![row2(1, b"a"), row2(1, b"c"), row2(1, b"d")],
        "lookup index dup insertion order",
    );
    c.check(di.indexes[0].cache.is_some(), "cache built on lookup");
    // present cache maintained by insert
    insert(&mut di, b"t", row2(2, b"B2")).unwrap();
    c.check(
        lookup_by(&mut di, b"t", b"id", &Cell::Int(2)).unwrap()
            == vec![row2(2, b"b"), row2(2, b"B2")],
        "present cache maintained",
    );
    c.check(
        lookup_by(&mut di, b"t", b"id", &Cell::Int(9)).unwrap().is_empty(),
        "lookup missing key",
    );
    c.check(
        lookup_by(&mut di, b"t", b"id", &Cell::Null).unwrap()
            == vec![vec![Cell::Null, txt(b"n")]],
        "lookup null key",
    );
    // delete invalidates; rebuild sees current rows
    delete_where(&mut di, b"t", |r: &Vec<Cell>| r[1] == txt(b"a")).unwrap();
    c.check(di.indexes[0].cache.is_none(), "delete invalidates cache");
    c.check(
        lookup_by(&mut di, b"t", b"id", &Cell::Int(1)).unwrap()
            == vec![row2(1, b"c"), row2(1, b"d")],
        "lookup after invalidate",
    );
    // scan_list_by error shape differs from lookup_by
    c.check(
        err_is(
            &scan_list_by_classified(&di, b"t", b"zz", b"x")
                .map_err(|e| e.message),
            "no such column: zz",
        ),
        "scan_list_by bad column shape",
    );
    c.check(
        scan_list_by(&di, b"t", b"name", b"c") == vec![row2(1, b"c")],
        "scan_list_by hit",
    );
    // sorted entries: Null < Int < Text, dups insertion order
    insert(&mut di, b"t", vec![txt(b"k"), txt(b"s")]).unwrap();
    let entries = build_sorted_entries(&di, b"t", b"id").unwrap();
    let mut keys: Vec<Cell> = Vec::new();
    let mut ei: usize = 0;
    while ei < entries.len() {
        keys.push(entries[ei].0.clone());
        ei += 1;
    }
    c.check(
        keys == vec![
            Cell::Null,
            Cell::Int(1),
            Cell::Int(1),
            Cell::Int(2),
            Cell::Int(2),
            txt(b"k"),
        ],
        "sorted entries order",
    );
    let blocks = sorted_blocks(&entries);
    c.check(
        blocks.len() == 1 && blocks[0].first == Cell::Null && blocks[0].count == 6,
        "sorted blocks",
    );
    c.check(candidate_first(&blocks, &Cell::Int(2)) == 0, "candidate_first hit");
    c.check(candidate_first(&blocks, &txt(b"zz")) == 1, "candidate_first past end");
    c.check(sorted_probe(&entries, &Cell::Int(1)).len() == 2, "sorted probe dups");
    c.check(sorted_probe(&entries, &Cell::Int(9)).is_empty(), "sorted probe missing");

    // ---- keyed writes ----
    let mut dkey = open_db();
    create_table(&mut dkey, b"t", cols2()).unwrap();
    insert(&mut dkey, b"t", row2(1, b"a")).unwrap();
    insert(&mut dkey, b"t", row2(2, b"b")).unwrap();
    insert(&mut dkey, b"t", row2(2, b"b2")).unwrap();
    c.check(
        err_is(
            &update_by_key(&mut dkey, b"t", b"id", Cell::Int(1), row2(1, b"A")),
            "no declared index on t.id (create_index first; keyed update never scans)",
        ),
        "keyed needs declared index",
    );
    create_index(&mut dkey, b"t", b"id").unwrap();
    c.check(
        err_is(
            &update_by_key(&mut dkey, b"t", b"id", Cell::Int(9), row2(9, b"z")),
            "keyed update: no row in t for key",
        ),
        "keyed missing key",
    );
    c.check(
        err_is(
            &update_by_key(&mut dkey, b"t", b"id", Cell::Int(2), row2(2, b"B")),
            "keyed update: key matches 2 rows in t (key column is not unique)",
        ),
        "keyed multi key",
    );
    c.check(
        err_is(
            &update_many_by_key(
                &mut dkey,
                b"t",
                b"id",
                vec![(Cell::Int(1), row2(1, b"A")), (Cell::Int(1), row2(1, b"A2"))],
            ),
            "duplicate key in keyed batch on t",
        ),
        "keyed dup batch key",
    );
    let jl = dkey.journal.len();
    update_by_key(&mut dkey, b"t", b"id", Cell::Int(1), row2(1, b"a")).unwrap();
    c.check(dkey.journal.len() == jl, "keyed unchanged journals nothing");
    update_by_key(&mut dkey, b"t", b"id", Cell::Int(1), row2(1, b"A")).unwrap();
    c.check(
        lookup_by(&mut dkey, b"t", b"id", &Cell::Int(1)).unwrap()
            == vec![row2(1, b"A")],
        "keyed update applied",
    );
    c.check(
        matches!(dkey.journal[dkey.journal.len() - 1], JournalOp::JKeyedBatch(_, _, _)),
        "keyed update journals JKeyedBatch",
    );
    delete_by_key(&mut dkey, b"t", b"id", Cell::Int(1)).unwrap();
    c.check(table_row_count(&dkey, b"t") == 2, "keyed delete applied");
    c.check(
        matches!(
            dkey.journal[dkey.journal.len() - 1],
            JournalOp::JKeyedDeleteBatch(_, _, _)
        ),
        "keyed delete journals JKeyedDeleteBatch",
    );

    // ---- journal encode/decode roundtrip, all tags ----
    let ops = vec![
        JournalOp::JCreate(b"alpha".to_vec(), cols2()),
        JournalOp::JInsert(b"alpha".to_vec(), row2(1, b"n1")),
        JournalOp::JDelete(b"alpha".to_vec(), row2(1, b"n1")),
        JournalOp::JReplace(b"alpha".to_vec(), row2(1, b"n1"), row2(1, b"N1")),
        JournalOp::JCreateIndex(b"alpha".to_vec(), b"id".to_vec()),
        JournalOp::JKeyedBatch(
            b"alpha".to_vec(),
            b"id".to_vec(),
            vec![(Cell::Int(1), row2(1, b"N1"))],
        ),
        JournalOp::JKeyedDeleteBatch(
            b"alpha".to_vec(),
            b"id".to_vec(),
            vec![Cell::Int(1), txt(b"k")],
        ),
    ];
    let mut oi: usize = 0;
    while oi < ops.len() {
        let payload = encode_op_payload(&ops[oi]);
        c.check(payload.len() == op_payload_len(&ops[oi]), "op_payload_len");
        c.check(decode_op_payload(&payload).unwrap() == ops[oi], "op roundtrip");
        oi += 1;
    }
    c.check(
        encode_batch_payload(&ops).len() == batch_payload_len(&ops),
        "batch_payload_len",
    );
    let single = encode_save_frame(&ops[1..2]).unwrap();
    c.check(single[4] == b'I', "single-op save bare frame");
    let multi = encode_save_frame(&ops[1..3]).unwrap();
    c.check(multi[4] == b'A', "multi-op save batch frame");
    c.check(encode_save_frame(&[]).unwrap().is_empty(), "empty save no frame");

    // ---- replay apply semantics ----
    let mut live = open_db();
    create_table(&mut live, b"alpha", cols2()).unwrap();
    create_index(&mut live, b"alpha", b"id").unwrap();
    insert(&mut live, b"alpha", row2(0, b"n0")).unwrap();
    insert(&mut live, b"alpha", row2(1, b"n1")).unwrap();
    insert(&mut live, b"alpha", row2(1, b"dup")).unwrap();
    update_by_key(&mut live, b"alpha", b"id", Cell::Int(0), row2(0, b"N0"))
        .unwrap();
    delete_where(&mut live, b"alpha", |r: &Vec<Cell>| r[1] == txt(b"dup"))
        .unwrap();
    let mut replayed = open_db();
    let mut ji: usize = 0;
    while ji < live.journal.len() {
        let payload = encode_op_payload(&live.journal[ji]);
        apply_op(&mut replayed, &payload).unwrap();
        ji += 1;
    }
    c.check(
        select_all(&replayed, b"alpha").unwrap()
            == select_all(&live, b"alpha").unwrap(),
        "replay equals live rows",
    );
    c.check(
        declared_indexes(&replayed) == declared_indexes(&live),
        "replay equals live indexes",
    );
    // K replay idempotent, C replay refuses
    let k_payload = encode_op_payload(&JournalOp::JCreateIndex(
        b"alpha".to_vec(),
        b"id".to_vec(),
    ));
    c.check(apply_op(&mut replayed, &k_payload).is_ok(), "K replay idempotent");
    let c_payload = encode_op_payload(&JournalOp::JCreate(b"alpha".to_vec(), cols2()));
    c.check(
        apply_op(&mut replayed, &c_payload)
            .map_err(|e| e.message)
            == Err(String::from("log creates existing table: alpha")),
        "C replay existing corrupt",
    );
    let d_payload =
        encode_op_payload(&JournalOp::JDelete(b"alpha".to_vec(), row2(9, b"zz")));
    c.check(
        apply_op(&mut replayed, &d_payload).map_err(|e| e.message)
            == Err(String::from("log deletes missing row")),
        "D replay missing row",
    );
    let u_payload =
        encode_op_payload(&JournalOp::JInsert(b"nope".to_vec(), row2(1, b"a")));
    c.check(
        apply_op(&mut replayed, &u_payload).map_err(|e| e.message)
            == Err(String::from("log op on unknown table: nope")),
        "replay unknown table",
    );
    c.check(
        apply_op(&mut replayed, b"").map_err(|e| e.message)
            == Err(String::from("empty log record")),
        "replay empty",
    );
    c.check(
        apply_op(&mut replayed, b"Zzz").map_err(|e| e.message)
            == Err(String::from("bad log record type")),
        "replay bad tag",
    );
    let mut trailing = encode_op_payload(&ops[1]);
    trailing.push(0);
    c.check(
        apply_op(&mut replayed, &trailing).map_err(|e| e.message)
            == Err(String::from("trailing bytes in log record")),
        "replay trailing bytes",
    );
    // R matches newest duplicate first
    let mut dr = open_db();
    create_table(&mut dr, b"t", cols2()).unwrap();
    insert(&mut dr, b"t", row2(1, b"same")).unwrap();
    insert(&mut dr, b"t", row2(2, b"mid")).unwrap();
    insert(&mut dr, b"t", row2(1, b"same")).unwrap();
    let r_payload = encode_op_payload(&JournalOp::JReplace(
        b"t".to_vec(),
        row2(1, b"same"),
        row2(1, b"new"),
    ));
    apply_op(&mut dr, &r_payload).unwrap();
    c.check(
        select_all(&dr, b"t").unwrap()
            == vec![row2(1, b"same"), row2(2, b"mid"), row2(1, b"new")],
        "R replay newest duplicate",
    );
    // batch frame refusals
    let mut bad_batch: Vec<u8> = vec![b'A'];
    db_format::put_u32(&mut bad_batch, 1);
    c.check(
        apply_op(&mut dr, &bad_batch).map_err(|e| e.message)
            == Err(String::from("batch frame op count out of range")),
        "batch count range",
    );
    let nested = encode_batch_payload(&[
        JournalOp::JInsert(b"t".to_vec(), row2(3, b"x")),
        JournalOp::JInsert(b"t".to_vec(), row2(4, b"y")),
    ]);
    let mut outer: Vec<u8> = vec![b'A'];
    db_format::put_u32(&mut outer, 2);
    db_format::put_u32(&mut outer, nested.len() as u32);
    outer.extend_from_slice(&nested);
    let one = encode_op_payload(&JournalOp::JInsert(b"t".to_vec(), row2(5, b"z")));
    db_format::put_u32(&mut outer, one.len() as u32);
    outer.extend_from_slice(&one);
    c.check(
        apply_op(&mut dr, &outer).map_err(|e| e.message)
            == Err(String::from("nested or empty batch sub-record")),
        "batch nested refusal",
    );

    // ---- journal tail replay: torn vs complete-invalid ----
    let mut dt = open_db();
    create_table(&mut dt, b"alpha", cols2()).unwrap();
    let tail_ops = vec![
        JournalOp::JInsert(b"alpha".to_vec(), row2(0, b"n0")),
        JournalOp::JInsert(b"alpha".to_vec(), row2(1, b"n1")),
    ];
    let frame1 = encode_save_frame(&tail_ops[0..1]).unwrap();
    let frame2 = encode_save_frame(&tail_ops[1..2]).unwrap();
    let mut tail = frame1.clone();
    tail.extend_from_slice(&frame2);
    let out = replay_journal_tail(&mut dt, &tail, 7, 0, tail.len()).unwrap();
    c.check(
        out.applied_ops == 2 && out.real_frames == 2 && out.torn_bytes == 0,
        "tail clean replay",
    );
    c.check(table_row_count(&dt, b"alpha") == 2, "tail rows applied");
    // torn: short header after complete frames drops
    let mut dt2 = open_db();
    create_table(&mut dt2, b"alpha", cols2()).unwrap();
    let mut torn_tail = frame1.clone();
    torn_tail.extend_from_slice(&[0u8, 0u8]);
    let out2 =
        replay_journal_tail(&mut dt2, &torn_tail, 7, 0, torn_tail.len()).unwrap();
    c.check(
        out2.applied_ops == 1 && out2.torn_bytes == 2,
        "tail torn short header drops",
    );
    // torn: plausible length, payload never landed
    let mut dt3 = open_db();
    create_table(&mut dt3, b"alpha", cols2()).unwrap();
    let half = frame1.len() / 2;
    let out3 = replay_journal_tail(&mut dt3, &frame1[0..half], 7, 0, half)
        .unwrap();
    c.check(
        out3.applied_ops == 0 && out3.torn_bytes == half,
        "tail torn payload drops",
    );
    c.check(table_row_count(&dt3, b"alpha") == 0, "torn frame not applied");
    // complete but invalid: length out of range refuses
    let mut bad_len: Vec<u8> = Vec::new();
    db_format::put_u32(&mut bad_len, 0);
    bad_len.extend_from_slice(&[1u8, 2, 3, 4, 5, 6, 7, 8]);
    let mut dt4 = open_db();
    create_table(&mut dt4, b"alpha", cols2()).unwrap();
    let bad = replay_journal_tail(&mut dt4, &bad_len, 7, 0, bad_len.len());
    c.check(
        bad.map_err(|e| e.message)
            == Err(format!(
                "log record length out of range at journal offset 0 (file size {}); tail garbage is not auto-dropped, file left untouched",
                bad_len.len()
            )),
        "tail invalid length refuses",
    );
    // complete but invalid: checksum mismatch refuses
    let mut bad_sum = frame1.clone();
    let last = bad_sum.len() - 1;
    bad_sum[last] ^= 0xff;
    let bad2 = replay_journal_tail(&mut dt4, &bad_sum, 7, 0, bad_sum.len());
    c.check(
        bad2.map_err(|e| e.message)
            == Err(format!(
                "frame checksum mismatch at journal offset 0 (file size {}); tail garbage is not auto-dropped, file left untouched",
                bad_sum.len()
            )),
        "tail checksum mismatch refuses",
    );
    c.check(table_row_count(&dt4, b"alpha") == 0, "invalid tail not applied");

    // ---- journal overflow cap ----
    let mut dov = open_db();
    create_table(&mut dov, b"t", cols2()).unwrap();
    journal(
        &mut dov,
        JournalOp::JInsert(b"t".to_vec(), row2(1, b"a")),
        JOURNAL_CAP_BYTES + 1,
    );
    c.check(
        dov.journal_overflow && dov.journal.is_empty(),
        "journal overflow clears",
    );
    journal(&mut dov, JournalOp::JInsert(b"t".to_vec(), row2(2, b"b")), 10);
    c.check(dov.journal.is_empty(), "overflow journal stays unappended");
    c.check(
        mutation_stamp(&dov, &[b"t".to_vec()]) == vec![3],
        "mutation counter advances past overflow",
    );

    // ---- savepoints / transactions ----
    let mut dx = open_db();
    create_table(&mut dx, b"t", cols2()).unwrap();
    insert(&mut dx, b"t", row2(1, b"a")).unwrap();
    c.check(
        err_is(&commit_transaction(&mut dx), "cannot commit - no transaction is active"),
        "commit no txn",
    );
    c.check(
        err_is(
            &rollback_transaction(&mut dx),
            "cannot rollback - no transaction is active",
        ),
        "rollback no txn",
    );
    begin_transaction(&mut dx, TxnMode::Deferred).unwrap();
    c.check(in_transaction(&dx), "in transaction");
    c.check(savepoint_names(&dx).is_empty(), "internal savepoint hidden");
    c.check(
        err_is(
            &begin_transaction(&mut dx, TxnMode::Immediate),
            "cannot start a transaction within a transaction",
        ),
        "nested begin",
    );
    insert(&mut dx, b"t", row2(2, b"b")).unwrap();
    savepoint(&mut dx, b"s1").unwrap();
    insert(&mut dx, b"t", row2(3, b"c")).unwrap();
    savepoint(&mut dx, b"S2").unwrap();
    insert(&mut dx, b"t", row2(4, b"d")).unwrap();
    c.check(table_row_count(&dx, b"t") == 4, "txn rows before rollback_to");
    rollback_to(&mut dx, b"s2").unwrap();
    c.check(table_row_count(&dx, b"t") == 3, "rollback_to case-insensitive");
    c.check(
        savepoint_names(&dx) == vec![b"s1".to_vec(), b"S2".to_vec()],
        "rollback_to keeps savepoint",
    );
    insert(&mut dx, b"t", row2(5, b"e")).unwrap();
    release(&mut dx, b"s1").unwrap();
    c.check(savepoint_names(&dx).is_empty(), "release drops newer too");
    c.check(in_transaction(&dx), "release keeps transaction");
    rollback_transaction(&mut dx).unwrap();
    c.check(
        select_all(&dx, b"t").unwrap() == vec![row2(1, b"a")],
        "rollback transaction restores rows",
    );
    c.check(!in_transaction(&dx), "rollback ends transaction");
    // journal restored by rollback
    let jl2 = dx.journal.len();
    begin_transaction(&mut dx, TxnMode::Exclusive).unwrap();
    insert(&mut dx, b"t", row2(9, b"z")).unwrap();
    c.check(dx.journal.len() == jl2 + 1, "journal grows in txn");
    rollback_transaction(&mut dx).unwrap();
    c.check(dx.journal.len() == jl2, "journal restored by rollback");
    begin_transaction(&mut dx, TxnMode::Deferred).unwrap();
    insert(&mut dx, b"t", row2(2, b"b")).unwrap();
    commit_transaction(&mut dx).unwrap();
    c.check(table_row_count(&dx, b"t") == 2, "commit keeps rows");
    c.check(
        err_is(&savepoint(&mut dx, b""), "savepoint name must not be empty"),
        "savepoint empty name",
    );
    c.check(
        err_is(&rollback_to(&mut dx, b"zz"), "no such savepoint: zz"),
        "rollback_to missing",
    );
    c.check(
        err_is(&release(&mut dx, b"zz"), "no such savepoint: zz"),
        "release missing",
    );

    // frame for the OCaml oracle append differential:
    // insert alpha 3/n3, delete alpha 0/n0, create index,
    // keyed-update alpha 1 -> N1, as one 'A' batch frame.
    let oracle_ops = vec![
        JournalOp::JInsert(b"alpha".to_vec(), row2(3, b"n3")),
        JournalOp::JDelete(b"alpha".to_vec(), row2(0, b"n0")),
        JournalOp::JCreateIndex(b"alpha".to_vec(), b"id".to_vec()),
        JournalOp::JKeyedBatch(
            b"alpha".to_vec(),
            b"id".to_vec(),
            vec![(Cell::Int(1), row2(1, b"N1"))],
        ),
    ];
    std::fs::write(&args[1], encode_save_frame(&oracle_ops).unwrap()).unwrap();

    println!("passed={} failed={}", c.passed, c.failed);
    if c.failed > 0 {
        std::process::exit(1);
    }
}
EOF
"$RATTLE" build --crate-name s1_engine_test --output "$TMP/s1_engine_test" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  s1_engine_test="$TMP/main.rt,core,std" 2>/dev/null
OUT="$("$TMP/s1_engine_test" "$TMP/frame.bin")"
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
COMMIT;
DUMP
  "$DUCK_OCAML" import "$TMP/synth.dump" "$TMP/synth.duck" >/dev/null
  "$DUCK_OCAML" dump "$TMP/synth.duck" > "$TMP/oracle.dump"
  echo "$OUT" > "$TMP/rattle.out"
  python3 - "$TMP/oracle.dump" "$TMP/rattle.out" <<'PYEOF'
import re, sys
dump = open(sys.argv[1]).read()
rattle = open(sys.argv[2]).read()
rows = []
for m in re.finditer(r'INSERT INTO "(\w+)" VALUES \((.+)\);', dump):
    table, vals = m.group(1), m.group(2)
    parts = [p.strip().strip("'") for p in vals.split(",")]
    rows.append(f"ROW {table} {' '.join(parts)}")
want = [l for l in rattle.splitlines() if l.startswith("ROW ")]
assert rows == want, (rows, want)
print(f"python oracle rows: ok ({len(rows)} rows)")
PYEOF
  # Rattle journal batch frame appended to the oracle file
  # must replay in OCaml to the expected observable state.
  cp "$TMP/synth.duck" "$TMP/synth2.duck"
  cat "$TMP/frame.bin" >> "$TMP/synth2.duck"
  "$DUCK_OCAML" dump "$TMP/synth2.duck" > "$TMP/oracle2.dump"
  grep -qx "INSERT INTO \"alpha\" VALUES (1,'N1');" "$TMP/oracle2.dump"
  grep -qx "INSERT INTO \"alpha\" VALUES (2,'n2');" "$TMP/oracle2.dump"
  grep -qx "INSERT INTO \"alpha\" VALUES (3,'n3');" "$TMP/oracle2.dump"
  grep -qx "INSERT INTO \"beta\" VALUES ('k0',0);" "$TMP/oracle2.dump"
  grep -qx 'CREATE INDEX "idx_alpha_id" ON "alpha"("id");' "$TMP/oracle2.dump"
  if grep -q "'n0'" "$TMP/oracle2.dump"; then
    echo "oracle replay: deleted row still present" >&2
    exit 1
  fi
  echo "ocaml oracle journal replay: ok"
  # Torn append drops; dump still succeeds unchanged.
  cp "$TMP/synth2.duck" "$TMP/synth3.duck"
  printf '\x00\x00' >> "$TMP/synth3.duck"
  "$DUCK_OCAML" dump "$TMP/synth3.duck" > "$TMP/oracle3.dump"
  cmp "$TMP/oracle2.dump" "$TMP/oracle3.dump"
  echo "ocaml oracle torn tail drop: ok"
  # Complete-but-invalid append refuses.
  cp "$TMP/synth2.duck" "$TMP/synth4.duck"
  python3 - "$TMP/frame.bin" >> "$TMP/synth4.duck" <<'PYEOF'
import sys
data = bytearray(open(sys.argv[1], "rb").read())
data[-1] ^= 0xFF
sys.stdout.buffer.write(bytes(data))
PYEOF
  if "$DUCK_OCAML" dump "$TMP/synth4.duck" >/dev/null 2>&1; then
    echo "oracle invalid tail: dump unexpectedly succeeded" >&2
    exit 1
  fi
  echo "ocaml oracle invalid tail refusal: ok"
else
  echo "ocaml oracle differential: skipped (no duck_main.exe)"
fi
echo "test_s1_engine: ok"
