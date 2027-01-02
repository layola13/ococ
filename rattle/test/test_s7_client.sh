#!/bin/bash
# S7 synthetic test: cli normalize/dispatch, client
# request construction + error classification,
# geopoly area/contains/blob/json expectations
# (mirroring test_duck_phase216 fixtures), lookup
# row_hash/find semantics, convert dispatch.
# Synthetic data only. Builds against the precompiled
# std .rti roots, same shape as rattle/build.sh.
set -eu
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/src"
for f in cli client geopoly lookup convert; do
  cp "$ROOT/src/$f.rt" "$TMP/src/$f.rt"
done
cat > "$TMP/src/main.rt" <<'EOF'
mod cli;
mod client;
mod geopoly;
mod lookup;
mod convert;

use cli::Action;
use client::{Cell, ErrorKind};
use geopoly::Value;

fn check(name: &str, ok: bool) {
    if ok {
        println!("ok {}", name);
    } else {
        println!("FAIL {}", name);
        std::process::exit(1);
    }
}

fn strs(v: Vec<&str>) -> Vec<String> {
    v.iter().map(|s| s.to_string()).collect()
}

pub fn main() {
    // ---- cli: normalize_command ----
    check("normalize dot", cli::normalize_command(".dump") == "dump");
    check("normalize case", cli::normalize_command("DUMP") == "dump");
    check(
        "normalize underscore",
        cli::normalize_command("integrity_check") == "integrity-check",
    );
    check(
        "normalize trim+dot+case",
        cli::normalize_command("  .Sealed_Info ") == "sealed-info",
    );
    check("normalize empty", cli::normalize_command("") == "");
    check("normalize lone dot", cli::normalize_command(".") == "");

    // ---- cli: dispatch table ----
    check(
        "classify help",
        matches!(cli::classify(&strs(vec!["--help"])), Action::Help),
    );
    check(
        "classify dot-help unknown",
        matches!(cli::classify(&strs(vec![".help"])), Action::UnknownCommand),
    );
    check(
        "classify empty usage",
        matches!(cli::classify(&strs(vec![])), Action::Usage),
    );
    check(
        "classify dump alias arity",
        matches!(
            cli::classify(&strs(vec![".export", "a.duck", "out.sql"])),
            Action::Dump(_, Some(_))
        ),
    );
    check(
        "classify dump too many",
        matches!(
            cli::classify(&strs(vec!["dump", "a", "b", "c"])),
            Action::UnknownCommand
        ),
    );
    check(
        "classify integrity alias",
        matches!(
            cli::classify(&strs(vec!["quick_check", "a.duck"])),
            Action::IntegrityCheck(_)
        ),
    );
    check(
        "classify serve busy",
        matches!(
            cli::classify(&strs(vec![
                "serve", "a.duck", "a.sock", "--busy-timeout-ms", "250"
            ])),
            Action::Serve(_, _, 250)
        ),
    );
    check(
        "classify serve busy negative usage",
        matches!(
            cli::classify(&strs(vec![
                "serve", "a.duck", "a.sock", "--busy-timeout-ms", "-1"
            ])),
            Action::Usage
        ),
    );
    check(
        "classify convert hook",
        matches!(
            cli::classify(&strs(vec!["import_sqlite", "a.db", "b.duck"])),
            Action::ConvertHook(_, _)
        ),
    );
    check("command table size", cli::command_table().len() == 19);
    check(
        "help mentions commands",
        cli::help_text().contains("integrity-check <db>"),
    );
    check(
        "unknown line",
        cli::unknown_command_line(&strs(vec!["bogus", "x"]))
            == "Error: unknown duck command or wrong arguments: bogus x",
    );

    // ---- cli: pragma spec ----
    let spec = cli::parse_pragma_spec("user_version=3", &strs(vec![]));
    check(
        "pragma eq",
        spec.name == "user_version" && spec.arg.as_deref() == Some("3"),
    );
    let spec = cli::parse_pragma_spec("table_info('t')", &strs(vec![]));
    check(
        "pragma paren quoted",
        spec.name == "table_info" && spec.arg.as_deref() == Some("t"),
    );
    let spec = cli::parse_pragma_spec("integrity_check", &strs(vec![]));
    check("pragma bare", spec.arg.is_none() && spec.extra.is_empty());
    let spec = cli::parse_pragma_spec("journal_mode", &strs(vec!["WAL", "x"]));
    check(
        "pragma separate arg + extra",
        spec.arg.as_deref() == Some("WAL") && spec.extra.len() == 1,
    );
    check(
        "pragma integrity exit",
        cli::pragma_exit_code("integrity_check", &strs(vec!["ok"])) == 0
            && cli::pragma_exit_code("quick_check", &strs(vec!["bad"])) == 1
            && cli::pragma_exit_code("user_version", &strs(vec!["3"])) == 0,
    );

    // ---- client: socket resolution ----
    check(
        "socket off",
        client::resolve_socket(Some("off")).is_none()
            && client::resolve_socket(Some(" OFF ")).is_none(),
    );
    check(
        "socket auto default",
        client::resolve_socket(None).as_deref() == Some("auto")
            && client::resolve_socket(Some("")).as_deref() == Some("auto")
            && client::resolve_socket(Some("Auto")).as_deref() == Some("auto"),
    );
    check(
        "socket explicit kept raw",
        client::resolve_socket(Some("/tmp/x.sock")).as_deref()
            == Some("/tmp/x.sock"),
    );
    let (file, sock) = client::auto_socket(Some("/tmp/a.duck")).unwrap();
    check("auto socket derive", file == "/tmp/a.duck" && sock == "/tmp/a.duck.sock");
    check("auto socket memory refused", client::auto_socket(None).is_err());
    check("auto timeout", client::auto_timeout_ms(None) == 5000
        && client::auto_timeout_ms(Some("99999999")) == 600_000);

    // ---- client: cell codec + requests ----
    check(
        "cell fields",
        client::cell_to_field(&Cell::Null) == "N"
            && client::cell_to_field(&Cell::Int(-7)) == "I-7"
            && client::cell_to_field(&Cell::Text("hi".to_string())) == "Thi",
    );
    check(
        "cell roundtrip",
        matches!(client::cell_of_field("I42"), Ok(Cell::Int(42)))
            && matches!(client::cell_of_field("T"), Ok(Cell::Text(_)))
            && client::cell_of_field("X1").is_err()
            && client::cell_of_field("Izz").is_err(),
    );
    let req = client::row_get_request(
        "alpha",
        &vec![
            ("id".to_string(), Cell::Int(3)),
            ("name".to_string(), Cell::Text("n3".to_string())),
        ],
    );
    check(
        "row_get request",
        req.op == "row_get"
            && req.args == strs(vec!["alpha", "2", "id", "I3", "name", "Tn3"]),
    );
    check(
        "snapshot whitelist",
        client::snapshot_op("row_get", &strs(vec!["t", "1", "id", "I3"]))
            && !client::snapshot_op("row_get", &strs(vec!["t", "2"]))
            && client::snapshot_op("row_list", &strs(vec!["t"]))
            && client::snapshot_op("stats", &strs(vec![]))
            && !client::snapshot_op("identify", &strs(vec![])),
    );
    let ops = vec![
        client::put_op("t", &vec![Cell::Int(1)]),
        client::delete_keys_op("t", &vec![("id".to_string(), Cell::Int(2))]),
    ];
    check(
        "batch fields",
        client::batch_fields(&ops)
            == strs(vec![
                "2", "row_put", "2", "t", "I1", "row_delete_keys", "4", "t",
                "1", "id", "I2",
            ]),
    );

    // ---- client: reply decoders + error classes ----
    let rows = client::rows_of_payload(&strs(vec![
        "2", "2", "I1", "Ta", "I2", "Tb",
    ]))
    .unwrap();
    check("rows decode", rows.len() == 2 && rows[1].len() == 2);
    check(
        "rows malformed",
        client::rows_of_payload(&strs(vec!["2", "2", "I1"])).is_err(),
    );
    check(
        "row_get absent/present",
        client::row_get_of_payload(&strs(vec!["0"])).unwrap().is_none()
            && client::row_get_of_payload(&strs(vec!["1", "1", "I9"]))
                .unwrap()
                .is_some(),
    );
    let idle = client::classified(
        ErrorKind::IoError,
        client::IDLE_CLOSE_MESSAGE.to_string(),
    );
    check(
        "idle-close retry once",
        matches!(
            client::classify_call_error(&idle, false),
            client::ErrorAction::RetryOnce
        ) && matches!(
            client::classify_call_error(&idle, true),
            client::ErrorAction::DropAndSurface
        ),
    );
    let corrupt = client::classified(
        ErrorKind::CorruptFile,
        "corrupt: bad magic".to_string(),
    );
    check(
        "corrupt surfaces keep conn",
        matches!(
            client::classify_call_error(&corrupt, false),
            client::ErrorAction::Surface
        ) && client::error_kind_to_string(&corrupt.kind) == "corrupt",
    );
    check(
        "no such table trigger",
        client::is_no_such_table(
            &client::other_error("no such table: alpha"),
            "alpha"
        ),
    );

    // ---- geopoly: area / contains (phase216 fixtures) ----
    let sq = Value::Text("[[0,0],[2,0],[2,2],[0,2],[0,0]]".to_string());
    let tri = Value::Text("[[0,0],[4,0],[0,3],[0,0]]".to_string());
    check("geo area square", geopoly::geopoly_area(&sq) == Some(4.0));
    check("geo area triangle", geopoly::geopoly_area(&tri) == Some(6.0));
    check(
        "geo area clockwise negative",
        geopoly::geopoly_area(&Value::Text(
            "[[0,0],[0,2],[2,2],[2,0],[0,0]]".to_string(),
        )) == Some(-4.0),
    );
    check(
        "geo area concave L",
        geopoly::geopoly_area(&Value::Text(
            "[[0,0],[3,0],[3,1],[1,1],[1,3],[0,3],[0,0]]".to_string(),
        )) == Some(5.0),
    );
    check(
        "geo area bowtie zero",
        geopoly::geopoly_area(&Value::Text(
            "[[0,0],[2,2],[2,0],[0,2],[0,0]]".to_string(),
        )) == Some(0.0),
    );
    check(
        "geo unclosed rejected",
        geopoly::geopoly_area(&Value::Text(
            "[[0,0],[2,0],[2,2],[0,2]]".to_string(),
        ))
        .is_none(),
    );
    check(
        "geo leading zero rejected",
        geopoly::geopoly_area(&Value::Text(
            "[[0,0],[02,0],[2,2],[0,2],[0,0]]".to_string(),
        ))
        .is_none(),
    );
    check(
        "geo trailing comma ok",
        geopoly::geopoly_area(&Value::Text(
            "  [ [0,0] , [2,0] , [2,2] , [0,2] , [0,0] , ] ".to_string(),
        )) == Some(4.0),
    );
    check(
        "geo f32 rounding",
        geopoly::geopoly_area(&Value::Text(
            "[[0,0],[16777217,0],[0,1],[0,0]]".to_string(),
        )) == Some(8388608.0),
    );
    let cp = |p: &Value, x: f64, y: f64| {
        geopoly::geopoly_contains_point(p, &Value::Float(x), &Value::Float(y))
    };
    check(
        "geo contains inside/boundary/outside",
        cp(&sq, 1.0, 1.0) == Some(2)
            && cp(&sq, 0.0, 1.0) == Some(1)
            && cp(&sq, 2.0, 2.0) == Some(1)
            && cp(&sq, 3.0, 1.0) == Some(0),
    );
    check(
        "geo contains hypotenuse",
        cp(&tri, 1.0, 1.0) == Some(2)
            && cp(&tri, 2.0, 1.5) == Some(1)
            && cp(&tri, 3.0, 2.0) == Some(0),
    );
    check(
        "geo contains coercion",
        geopoly::geopoly_contains_point(
            &sq,
            &Value::Text("1".to_string()),
            &Value::Text("1".to_string()),
        ) == Some(2)
            && geopoly::geopoly_contains_point(&sq, &Value::Null, &Value::Null)
                == Some(1),
    );
    // blob round-trip + header shape
    let blob = geopoly::geopoly_blob(&sq).unwrap();
    check(
        "geo blob header",
        blob.len() == 36 && blob[0] == 1 && blob[1] == 0 && blob[3] == 4,
    );
    check(
        "geo blob roundtrip",
        geopoly::geopoly_blob(&Value::Blob(blob.clone())) == Some(blob.clone())
            && geopoly::geopoly_area(&Value::Blob(blob)) == Some(4.0),
    );
    check(
        "geo json render",
        geopoly::geopoly_json(&sq).as_deref()
            == Some("[[0.0,0.0],[2.0,0.0],[2.0,2.0],[0.0,2.0],[0.0,0.0]]"),
    );
    check(
        "geo bbox json",
        geopoly::geopoly_bbox(&tri)
            .map(|b| geopoly::geopoly_json(&Value::Blob(b)))
            == Some(Some(
                "[[0.0,0.0],[4.0,0.0],[4.0,3.0],[0.0,3.0],[0.0,0.0]]"
                    .to_string(),
            )),
    );
    check(
        "geo ccw reverses cw",
        geopoly::geopoly_ccw(&Value::Text(
            "[[0,0],[0,2],[2,2],[2,0],[0,0]]".to_string(),
        )) == geopoly::geopoly_blob(&sq),
    );
    check(
        "geo regular square area",
        match geopoly::geopoly_regular(
            &Value::Float(0.0),
            &Value::Float(0.0),
            &Value::Float(1.0),
            &Value::Int(4),
        ) {
            Some(b) => {
                b.len() == 36
                    && match geopoly::geopoly_area(&Value::Blob(b)) {
                        Some(a) => (a - 2.0).abs() < 1e-3,
                        None => false,
                    }
            }
            None => false,
        },
    );
    check(
        "geo render_g",
        geopoly::render_g(0.0) == "0"
            && geopoly::render_g(2.5) == "2.5"
            && geopoly::render_g(100000.0) == "100000"
            && geopoly::render_g(1000000.0) == "1e+06"
            && geopoly::render_g_alt(-0.0) == "0.0",
    );
    check(
        "geo value coercion double",
        geopoly::value_double(&Value::Text("  -2.5x".to_string())) == -2.5,
    );
    check(
        "geo value coercion int64",
        geopoly::value_int64(&Value::Text("42junk".to_string())) == 42,
    );
    check(
        "geo value coercion int32 trunc",
        geopoly::value_int(&Value::Int(4294967297i64)) == 1,
    );

    // ---- lookup ----
    check(
        "md5 vectors",
        lookup::md5_hex(b"") == "d41d8cd98f00b204e9800998ecf8427e"
            && lookup::md5_hex(b"abc") == "900150983cd24fb0d6963f7d28e17f72",
    );
    let row1 = vec![Cell::Int(1), Cell::Text("a".to_string()), Cell::Null];
    check(
        "row_hash canonical",
        lookup::row_hash(&row1) == "c8f6cdb6560d4ec1a0f2bc689a33891a",
    );
    let cols = strs(vec!["id", "name"]);
    let rows = vec![
        vec![Cell::Int(1), Cell::Text("a".to_string())],
        vec![Cell::Int(2), Cell::Text("b".to_string())],
        vec![Cell::Int(1), Cell::Text("dup".to_string())],
    ];
    let tuples = vec![
        vec![Cell::Int(2)],
        vec![Cell::Int(9)],
        vec![Cell::Int(1)],
        vec![Cell::Int(1)],
    ];
    let exists = lookup::exists_many(
        "t",
        Some(&cols),
        &rows,
        &strs(vec!["id"]),
        &tuples,
    )
    .unwrap();
    check("exists_many order/dup", exists == vec![true, false, true, true]);
    let hashes = lookup::lookup_many(
        "t",
        Some(&cols),
        &rows,
        &strs(vec!["id"]),
        &tuples,
    )
    .unwrap();
    check(
        "lookup_many first wins",
        hashes[0].as_deref() == Some("d186096cf7e15ec550d3e0bc6a995850")
            && hashes[1].is_none()
            && hashes[2] == hashes[3],
    );
    let (total, page) =
        lookup::list_key_hashes("t", Some(&cols), &rows, &strs(vec!["id"]), 1, 1)
            .unwrap();
    check("list_key_hashes page", total == 3 && page.len() == 1);
    check(
        "lookup errors verbatim",
        lookup::exists_many("nope", None, &rows, &strs(vec!["id"]), &tuples)
            .unwrap_err()
            .message
            == "no such table: nope"
            && lookup::list_key_hashes(
                "t",
                Some(&cols),
                &rows,
                &strs(vec!["id"]),
                -1,
                10,
            )
            .unwrap_err()
            .message
                == "list_key_hashes offset must be >= 0",
    );

    // ---- convert ----
    check(
        "convert dispatch",
        matches!(
            convert::convert_dispatch(
                "export-sqlite",
                &strs(vec!["a.duck", "b.db", "--schema-from", "s.db"]),
            ),
            convert::ConvertAction::ExportSqlite(_, _, Some(_))
        ) && matches!(
            convert::convert_dispatch("import-sqlite", &strs(vec!["only"])),
            convert::ConvertAction::NoMatch
        ),
    );
    let report = convert::ImportReport {
        imported: vec![("alpha".to_string(), 5), ("beta".to_string(), 3)],
        float_cells: 2,
        shadow_tables: vec!["s".to_string()],
        skipped: vec![("v".to_string(), "view".to_string())],
    };
    let lines = convert::import_report_lines(&report);
    check(
        "convert import report",
        lines[0]
            == "import-sqlite tables=2 rows=8 float_cells=2 shadow_tables=1 skipped=1"
            && lines[1] == "skipped v: view",
    );
    check(
        "convert refusal message",
        convert::import_target_exists_message("x.duck")
            == "import-sqlite target exists, refusing to clobber: x.duck",
    );

    println!("s7 harness: all ok");
}
EOF
"$RATTLE" build --crate-name s7_test --output "$TMP/s7-test" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  s7_test="$TMP/src/main.rt,core,std"
OUT="$("$TMP/s7-test")"
echo "$OUT"
echo "$OUT" | grep -qx "s7 harness: all ok"
echo "$OUT" | grep -c '^ok ' | grep -qx '71'
echo "test_s7_client: ok"
