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


    // ---- batch 2: client session/retry state ----
    let mut sess = client::new_session();
    check("session undecided", sess.reader_route == "undecided" && sess.write_generation == 0);
    client::cache_store(&mut sess, "/tmp/a.sock", Some("/tmp/a.duck"));
    check("cache hit exact", client::cache_hit(&sess, "/tmp/a.sock", Some("/tmp/a.duck"))
        && !client::cache_hit(&sess, "/tmp/a.sock", Some("/tmp/b.duck"))
        && !client::cache_hit(&sess, "/tmp/b.sock", Some("/tmp/a.duck")));
    check("attempt connect step", matches!(client::attempt_connect_step(&sess, "/tmp/a.sock", Some("/tmp/a.duck")), client::AttemptStep::UseCached)
        && matches!(client::attempt_connect_step(&sess, "/tmp/x.sock", None), client::AttemptStep::ConnectFresh));
    let idle_err: Result<Vec<String>, client::ClassifiedError> = Err(client::classified(ErrorKind::IoError, client::IDLE_CLOSE_MESSAGE.to_string()));
    check("attempt idle retry then drop", matches!(client::attempt_result_step(&idle_err, false), client::AttemptStep::DropAndRetry)
        && matches!(client::attempt_result_step(&idle_err, true), client::AttemptStep::DropAndSurface));
    let ok_res: Result<Vec<String>, client::ClassifiedError> = Ok(vec![]);
    check("attempt ok done", matches!(client::attempt_result_step(&ok_res, false), client::AttemptStep::Done));
    check("fault mapping", client::fault_error(&client::ClientFault::OutOfMemory, "s").message == "out of memory in client call"
        && client::fault_error(&client::ClientFault::StackOverflow, "s").message == "stack overflow in client call"
        && client::fault_error(&client::ClientFault::UnixError("boom".to_string()), "/tmp/a.sock").message == "daemon at /tmp/a.sock connection lost: boom (no embedded fallback)");
    check("call route snapshot vs write", matches!(client::call_route("row_list", &strs(vec!["t"])), client::CallRoute::ReaderFirst)
        && matches!(client::call_route("row_put", &strs(vec!["t"])), client::CallRoute::DaemonNoteWriteOnOk)
        && client::call_outcome_notes_write(&client::CallRoute::DaemonNoteWriteOnOk, true)
        && !client::call_outcome_notes_write(&client::CallRoute::DaemonNoteWriteOnOk, false)
        && !client::call_outcome_notes_write(&client::CallRoute::ReaderFirst, true));
    client::note_write(&mut sess);
    check("note write bumps", sess.write_generation == 1 && client::batch_notes_write(true) && !client::batch_notes_write(false));
    let missing: Result<Vec<String>, client::ClassifiedError> = Err(client::other_error("no such table: alpha"));
    check("table creation once", matches!(client::table_creation_step(&missing, "alpha", false), client::TableCreationStep::CreateThenRetry)
        && matches!(client::table_creation_step(&missing, "alpha", true), client::TableCreationStep::Surface)
        && matches!(client::table_creation_step(&missing, "beta", false), client::TableCreationStep::Surface));
    check("txn plan", matches!(client::txn_begin_step(false), client::TxnStep::SurfaceBeginError)
        && matches!(client::txn_body_step("ok"), client::TxnStep::Commit)
        && matches!(client::txn_body_step("error"), client::TxnStep::RollbackSurface)
        && matches!(client::txn_body_step("raise"), client::TxnStep::RollbackRaise)
        && matches!(client::txn_commit_step(true), client::TxnStep::DoneNoteWrite)
        && matches!(client::txn_commit_step(false), client::TxnStep::SurfaceCommitError));
    check("fk plan", matches!(client::fk_plan(&strs(vec![])), client::FkStep::FkError)
        && client::fk_error("child", "pid", "parent").message == "FOREIGN KEY constraint failed: child.pid -> parent");
    check("apply empty short circuit", client::apply_ops_short_circuits(&vec![]));

    // ---- batch 2: ensure_auto / spawn plans ----
    check("wait ready steps", matches!(client::wait_ready_step("connected", false, 0.0, 1.0), client::WaitReadyStep::Ready)
        && matches!(client::wait_ready_step("wrong_db", false, 0.0, 1.0), client::WaitReadyStep::RefuseWrongDb)
        && matches!(client::wait_ready_step("failed", true, 0.0, 1.0), client::WaitReadyStep::ChildExited)
        && matches!(client::wait_ready_step("failed", false, 2.0, 1.0), client::WaitReadyStep::TimedOut)
        && matches!(client::wait_ready_step("failed", false, 0.0, 1.0), client::WaitReadyStep::PollAgain));
    check("wait ready messages", client::wait_ready_child_exited_error("/tmp/a.sock", Some("/tmp/a.duck")).message == "auto daemon for /tmp/a.sock exited during startup (see /tmp/a.duck.daemon.log; no embedded fallback)"
        && client::wait_ready_timeout_error("/tmp/a.sock", 5000, "refused").message == "auto daemon at /tmp/a.sock not ready within 5000 ms: refused (no embedded fallback)");
    check("ensure auto steps", matches!(client::ensure_auto_probe_step("failed"), client::EnsureAutoStep::TakeSpawnLock)
        && matches!(client::ensure_auto_lock_step(false, false, 0.0, 1.0), client::EnsureAutoStep::LockOpenFailed)
        && matches!(client::ensure_auto_lock_step(true, false, 2.0, 1.0), client::EnsureAutoStep::LastConnectDecides)
        && client::spawn_lock_path("/tmp/a.sock") == "/tmp/a.sock.spawn.lock");
    check("reap steps", matches!(client::reap_step(true, 0.0, 2.0, false), client::ReapStep::Done)
        && matches!(client::reap_step(false, 3.0, 2.0, false), client::ReapStep::EscalateKill)
        && matches!(client::reap_step(false, 3.0, 2.0, true), client::ReapStep::GiveUp)
        && client::child_exited_step("echld") && !client::child_exited_step("running"));
    let env = client::spawn_env(&strs(vec!["OPENCODE_DUCK_DAEMON=auto", "OPENCODE_DUCK_DAEMON_DEFAULT=1", "PATH=/bin", "OPENCODE_DUCK_SEALED_MODE=machine"]));
    check("spawn env pins", env[0] == "OPENCODE_DUCK_DAEMON=off" && env[1] == "OPENCODE_DUCK_DAEMON_DEFAULT="
        && env.contains(&"OPENCODE_DUCK_DAEMON_IDLE_MS=60000".to_string())
        && env.contains(&"PATH=/bin".to_string())
        && !env.contains(&"OPENCODE_DUCK_DAEMON=auto".to_string()));
    let env2 = client::spawn_env(&strs(vec!["OPENCODE_DUCK_DAEMON_IDLE_MS=0"]));
    check("spawn env idle kept", env2.contains(&"OPENCODE_DUCK_DAEMON_IDLE_MS=0".to_string())
        && !env2.contains(&"OPENCODE_DUCK_DAEMON_IDLE_MS=60000".to_string()));
    let (exe, argv, src) = client::resolve_daemon_exe_for("/opt/pkg/opencode", None, true, false);
    check("daemon exe sibling", exe == "/opt/pkg/duck" && argv == strs(vec!["/opt/pkg/duck", "serve"])
        && client::daemon_exe_source_to_string(&src) == "standalone-sibling");
    let (exe, argv, src) = client::resolve_daemon_exe_for("/opt/pkg/opencode", Some(""), false, false);
    check("daemon exe self fallback", exe == "/opt/pkg/opencode" && argv == strs(vec!["/opt/pkg/opencode", "duck", "serve"])
        && client::daemon_exe_source_to_string(&src) == "self-fallback"
        && client::spawn_log_note(&src, &exe, "/opt/pkg/opencode", false).contains("not found beside"));
    let (exe, argv, src) = client::resolve_daemon_exe_for("/opt/pkg/opencode", Some("/x/duck"), false, false);
    check("daemon exe env wins", exe == "/x/duck" && argv.len() == 3
        && client::daemon_exe_source_to_string(&src) == "env-exe"
        && client::spawn_argv(&argv, "a.duck", "a.sock") == strs(vec!["/x/duck", "duck", "serve", "a.duck", "a.sock"]));
    check("reader exe resolution", client::resolve_reader_exe_for("/opt/pkg/opencode", None, true, false).as_deref() == Some("/opt/pkg/duck-reader")
        && client::resolve_reader_exe_for("/opt/pkg/opencode", None, false, false).is_none()
        && client::reader_spawn_argv("/x/duck-reader", "a.duck", "a.sock") == strs(vec!["/x/duck-reader", "serve", "a.duck", "a.sock"]));
    client::spawned_register(&mut sess, "/tmp/a.sock", 4242);
    client::spawned_register(&mut sess, "/tmp/b.sock", 4243);
    client::spawned_remove_pid(&mut sess, 4242);
    check("spawned bookkeeping", sess.spawned.len() == 1 && sess.spawned[0].1 == 4243);
    check("auto timeout zero is default", client::auto_timeout_ms(Some("0")) == 5000 && client::auto_timeout_ms(Some("-5")) == 5000 && client::auto_timeout_ms(Some("250")) == 250);

    // ---- batch 2: reader routing ----
    check("generation format", client::format_generation(7, 100, 1.5, "ab12") == "7:100:1.500000:ab12"
        && client::is_sealed_magic(b"DUCKDB8\n") && !client::is_sealed_magic(b"DUCKDB7\n")
        && client::env_value_is_off(Some(" Off ")) && !client::env_value_is_off(Some("auto")));
    check("reader socket beside/temp", client::reader_socket_path("/tmp/a.duck", 99, "/tmp", "hash") == "/tmp/a.duck.reader.99.sock"
        && client::reader_socket_path(&"x".repeat(120), 99, "/tmp", "hash") == "/tmp/duck-reader-99-hash.sock");
    let mut rs = client::new_session();
    check("reader ensure spawn", matches!(client::reader_ensure_step(&rs, "/tmp/a.duck", "g1", false, false, false, Some("/x/duck-reader"), 20), client::ReaderEnsureStep::SpawnWorker)
        && matches!(client::reader_ensure_step(&rs, "/tmp/a.duck", "g1", false, true, false, Some("/x/duck-reader"), 20), client::ReaderEnsureStep::FallbackEnvOff)
        && matches!(client::reader_ensure_step(&rs, "/tmp/a.duck", "g1", false, false, true, Some("/x/duck-reader"), 20), client::ReaderEnsureStep::FallbackSealed)
        && matches!(client::reader_ensure_step(&rs, "/tmp/a.duck", "g1", false, false, false, None, 20), client::ReaderEnsureStep::FallbackReaderMissing));
    rs.reader_file = Some("/tmp/a.duck".to_string());
    rs.reader_pid = Some(777);
    rs.reader_generation = Some("g1".to_string());
    check("reader ensure reuse/reload", matches!(client::reader_ensure_step(&rs, "/tmp/a.duck", "g1", false, false, false, None, 20), client::ReaderEnsureStep::ReuseWorker)
        && matches!(client::reader_ensure_step(&rs, "/tmp/a.duck", "g2", false, false, false, None, 20), client::ReaderEnsureStep::ReloadWorker)
        && matches!(client::reader_ensure_step(&rs, "/tmp/a.duck", "g1", true, false, false, None, 20), client::ReaderEnsureStep::FallbackReaderMissing));
    rs.reader_disabled = Some(("/tmp/a.duck".to_string(), "/x/duck-reader".to_string(), "g3".to_string()));
    rs.reader_pid = None;
    check("reader disabled triple", matches!(client::reader_ensure_step(&rs, "/tmp/a.duck", "g3", false, false, false, Some("/x/duck-reader"), 20), client::ReaderEnsureStep::FallbackPreviouslyFailed)
        && matches!(client::reader_ensure_step(&rs, "/tmp/a.duck", "g4", false, false, false, Some("/x/duck-reader"), 20), client::ReaderEnsureStep::SpawnWorker));
    check("reader attempt steps", matches!(client::reader_attempt_step("answered", "no such table: t", false), client::ReaderCallStep::FallbackMissingTable)
        && matches!(client::reader_attempt_step("answered", "corrupt: x", false), client::ReaderCallStep::Answered)
        && matches!(client::reader_attempt_step("crashed", "", false), client::ReaderCallStep::RestartOnce)
        && matches!(client::reader_attempt_step("crashed", "", true), client::ReaderCallStep::FallbackCrashedTwice)
        && client::reader_call_routable("auto", Some("/tmp/a.duck"))
        && !client::reader_call_routable("/tmp/a.sock", Some("/tmp/a.duck")));
    check("route record change only", client::record_reader_route(&mut rs, "daemon (x)") && !client::record_reader_route(&mut rs, "daemon (x)")
        && client::reader_route_record_line("daemon (x)") == "duck reader route: daemon (x)\n");
    check("fold negotiation", matches!(client::fold_result_step(&missing, "alpha", "row_list_stream", false), client::FoldStep::CreateTableThenRestream)
        && matches!(client::fold_result_step(&Err(client::other_error("unknown op: row_list_stream")), "alpha", "row_list_stream", false), client::FoldStep::FallbackListFold)
        && client::reader_fold_crash_restarts(true, 0) && !client::reader_fold_crash_restarts(true, 3));
    client::disconnect(&mut rs);
    check("disconnect resets", rs.reader_route == "undecided" && rs.reader_disabled.is_none() && rs.conn_sock.is_none());
    check("stop daemon no file", client::stop_daemon_no_file_error().message == "no file-backed store, no auto daemon to stop");
    check("io gap registry", client::io_gap_registry().len() == 15);

    // ---- batch 2: client fts/attach codecs ----
    check("fts requests", client::fts_search_request("idx", "q", 10).args == strs(vec!["idx", "q", "10"])
        && client::fts_create_columns_request("idx", "t", &strs(vec!["a", "b"])).args == strs(vec!["idx", "t", "a,b"])
        && client::fts_create_tokenizer_request("idx", "t", "a", "porter").args.len() == 4);
    check("fts weights g17", client::fts_weights_arg(&vec![1.0, 0.5, 0.1]) == "1,0.5,0.10000000000000001"
        && client::render_g17(100000.0) == "100000" && client::render_g17(1e17) == "1e+17");
    let hits = client::fts_hits_of_payload(&strs(vec!["2", "1", "1.5", "I1", "-2.5", "Ta"])).unwrap();
    check("fts hits decode", hits.len() == 2 && hits[0].0 == 1.5 && hits[1].0 == -2.5
        && client::fts_hits_of_payload(&strs(vec!["1", "1", "zz", "I1"])).is_err());
    let thits = client::fts_text_hits_of_payload(&strs(vec!["1", "1", "-1.25", "I7", "snip"])).unwrap();
    check("fts text hits decode", thits[0].2 == "snip" && client::fts_snippet_request("i", "q", 5, -1, "[", "]", "...", 10).args.len() == 8);
    check("fts drop/list decode", client::fts_drop_of_payload(&strs(vec!["3"])).unwrap() == 3
        && client::fts_list_of_payload(&strs(vec!["1", "idx", "t", "c"])).unwrap()[0].0 == "idx"
        && client::fts_list_of_payload(&strs(vec!["1", "idx"])).is_err());
    let stats = client::fts_stats_of_payload(&strs(vec!["10", "4", "1", "2", "src", "1"])).unwrap();
    check("fts stats legacy tokenizer", stats.docs == 10 && stats.persisted && stats.tokenizer_spec.is_none()
        && client::fts_stats_of_payload(&strs(vec!["10", "4", "1", "2", "src", "0", "porter"])).unwrap().tokenizer_spec.as_deref() == Some("porter"));
    check("attach request absolutizes", client::attach_request("/work", "aux", "b.duck", true).args == strs(vec!["aux", "/work/b.duck", "ro"])
        && client::attach_request("/work", "aux", "/abs/b.duck", false).args[1] == "/abs/b.duck");
    check("attached decode", client::attached_of_payload(&strs(vec!["1", "aux", "/work/b.duck", "1"])).unwrap()[0].2
        && client::empty_of_payload(&strs(vec![])).is_ok() && client::empty_of_payload(&strs(vec!["x"])).is_err());
    check("qualified ops", client::put_qualified_op("aux.t", &vec![Cell::Int(1)]).op == "row_put_qualified"
        && client::delete_qualified_op("aux.t", "id", &Cell::Int(2)).args == strs(vec!["aux.t", "id", "I2"])
        && client::count_reply_of_payload(&strs(vec!["2"])).unwrap() == 2
        && client::get_row_qualified_of_payload(&strs(vec!["0"])).unwrap().is_none()
        && client::get_row_qualified_of_payload(&strs(vec!["9"])).unwrap_err().message == "malformed attach reply");

    // ---- batch 2: cli dispatch plan + lines ----
    let plan = cli::dispatch_plan(&cli::classify(&strs(vec!["vacuum", "a.duck"])));
    check("dispatch plan vacuum", plan.command == "vacuum" && plan.success_exit == 0 && matches!(plan.backend, cli::Backend::DbFile));
    let plan = cli::dispatch_plan(&cli::classify(&strs(vec!["bogus"])));
    check("dispatch plan unknown", plan.command == "unknown" && plan.success_exit == 1);
    check("plan steps analyze", cli::plan_steps(&cli::classify(&strs(vec!["analyze", "a.duck"]))) == vec!["load", "analyze", "save", "print-stats"]
        && cli::plan_steps(&cli::classify(&strs(vec!["dump", "a.duck", "o.sql"]))) == vec!["dump", "write-atomic"]);
    check("cli success lines", cli::recover_line(5, "b.duck") == "recovered 5 rows into b.duck"
        && cli::vacuum_line(2, 9, 100, 60, 40) == "vacuum 2 tables 9 rows 100 -> 60 bytes (reclaimed 40)"
        && cli::checkpoint_line(0, 3, 3) == "0|3|3"
        && cli::import_line(2, 9, "b.duck") == "imported 2 tables 9 rows into b.duck"
        && cli::backup_line(2, 9, 100, "b.duck") == "backup 2 tables 9 rows 100 bytes into b.duck"
        && cli::truncate_invalid_tail_line(7, "a.duck") == "truncated 7 complete-invalid tail bytes from a.duck"
        && cli::reindex_line(2, 9) == "reindexed 2 indexes 9 rows"
        && cli::stop_line("a.duck") == "stopped daemon for a.duck");
    check("seal lines", cli::seal_dst("a.duck", None) == "a.duck" && cli::seal_line("a.duck", "machine") == "sealed a.duck mode=machine"
        && cli::unseal_line("a.duck") == "unsealed a.duck"
        && cli::sealed_info_plaintext_line(42) == "plaintext bytes=42");
    let info = cli::SealedInfo { mode: "machine".to_string(), iters: 0, frames: 2, compressed: 10, bytes: 20, journal_frames: 1, journal_bytes: 3, torn_bytes: 0 };
    check("sealed info line", cli::sealed_info_line(&info) == "sealed mode=machine iters=0 frames=2 compressed=10 bytes=20 journal_frames=1 journal_bytes=3 torn_bytes=0");
    check("integrity exit", cli::integrity_exit_code(true) == 0 && cli::integrity_exit_code(false) == 1);
    let spec = cli::parse_pragma_spec("journal_mode", &strs(vec!["WAL", "x"]));
    check("pragma plan extra usage", matches!(cli::pragma_plan(&spec), cli::PragmaPlan::Usage));
    check("convert hook plan", matches!(cli::convert_hook_plan(false, None), cli::ConvertHookPlan::RefuseStandalone)
        && matches!(cli::convert_hook_plan(true, None), cli::ConvertHookPlan::Usage)
        && matches!(cli::convert_hook_plan(true, Some(0)), cli::ConvertHookPlan::Exit(0)));

    // ---- batch 2: cli fts helper shapes ----
    check("fts helper socket/enabled", cli::fts_helper_socket("a.duck") == "a.duck.fts.sock"
        && cli::fts_helper_enabled(None) && !cli::fts_helper_enabled(Some(" OFF ")));
    check("fts helper idle", cli::fts_helper_idle_s(None) == Some(10.0)
        && cli::fts_helper_idle_s(Some("0")).is_none()
        && cli::fts_helper_idle_s(Some("2500")) == Some(2.5)
        && cli::fts_helper_idle_s(Some("junk")) == Some(10.0)
        && cli::fts_helper_idle_s(Some("999999999")) == Some(86400.0));
    let cands = cli::fts_helper_exe_candidates("/opt/pkg/bin/opencode", Some("/x/duck"));
    check("fts helper exe candidates", cands[0] == "/x/duck" && cands[1] == "/opt/pkg/bin/duck"
        && cli::fts_helper_exe_pick(&cands, &vec![false, true, false, false, false]).as_deref() == Some("/opt/pkg/bin/duck"));
    check("fts helper gate", matches!(cli::fts_helper_gate("fts_search", true, true, false, false), cli::FtsHelperGate::FallbackInProcess)
        && matches!(cli::fts_helper_gate("fts_prewarm", true, true, false, false), cli::FtsHelperGate::Delegate)
        && matches!(cli::fts_helper_gate("fts_build_begin", true, true, false, true), cli::FtsHelperGate::FallbackInProcess)
        && matches!(cli::fts_helper_gate("fts_build_wait", false, false, true, false), cli::FtsHelperGate::FallbackReleaseWait)
        && matches!(cli::fts_helper_gate("fts_build_wait", true, false, false, false), cli::FtsHelperGate::FallbackInProcess));
    check("fts helper wire op", cli::fts_helper_wire_op("fts_build_begin") == "fts_build"
        && cli::fts_helper_wire_op("fts_build_wait") == "fts_refresh_deferred"
        && cli::fts_helper_no_fd_result("fts_prewarm").is_some()
        && cli::fts_helper_no_fd_result("fts_search").is_none());
    check("helper reply frame", matches!(cli::helper_reply(Some(&strs(vec!["3", "ok", "pong"])), "3"), cli::HelperReply::OkPayload(_))
        && matches!(cli::helper_reply(Some(&strs(vec!["3", "err", "io", "lost"])), "3"), cli::HelperReply::ErrKind(_, _))
        && matches!(cli::helper_reply(Some(&strs(vec!["4", "ok"])), "3"), cli::HelperReply::Fallback)
        && matches!(cli::helper_reply(None, "3"), cli::HelperReply::Fallback));
    check("fts apply plan", matches!(cli::fts_apply_plan("ping", &strs(vec![])), cli::FtsApplyPlan::Ping)
        && matches!(cli::fts_apply_plan("fts_search", &strs(vec!["i", "q"])), cli::FtsApplyPlan::Search { limit: 1000, bm25: false, weights: None })
        && matches!(cli::fts_apply_plan("fts_bm25", &strs(vec!["i", "q", "5", "1,2"])), cli::FtsApplyPlan::Search { limit: 5, bm25: true, weights: Some(_) }));
    check("fts apply errors", match cli::fts_apply_plan("fts_search", &strs(vec!["i", "q", "zz"])) { cli::FtsApplyPlan::Error(m) => m == "bad fts limit: zz", _ => false }
        && match cli::fts_apply_plan("nope", &strs(vec![])) { cli::FtsApplyPlan::Error(m) => m == "unknown op: nope", _ => false }
        && match cli::fts_apply_plan("fts_snippet", &strs(vec!["i", "q", "x", "0", "[", "]", "...", "5"])) { cli::FtsApplyPlan::Error(m) => m == "bad fts snippet arguments", _ => false });
    check("fts ping/list payload", cli::fts_ping_payload() == strs(vec!["pong"])
        && cli::fts_list_payload(&vec![("i".to_string(), "t".to_string(), "c".to_string())]) == strs(vec!["1", "i", "t", "c"]));

    // ---- batch 2: geopoly overlap/within (phase216) ----
    let ov = |a: &str, b: &str| geopoly::geopoly_overlap(&Value::Text(a.to_string()), &Value::Text(b.to_string()));
    let wi = |a: &str, b: &str| geopoly::geopoly_within(&Value::Text(a.to_string()), &Value::Text(b.to_string()));
    let sqj = "[[0,0],[2,0],[2,2],[0,2],[0,0]]";
    let inner = "[[0.5,0.5],[1,0.5],[1,1],[0.5,1],[0.5,0.5]]";
    let partial = "[[1,1],[3,1],[3,3],[1,3],[1,1]]";
    check("geo overlap disjoint/touch", ov(sqj, "[[5,5],[6,5],[6,6],[5,6],[5,5]]") == Some(0)
        && ov(sqj, "[[2,0],[4,0],[4,2],[2,2],[2,0]]") == Some(0)
        && ov(sqj, "[[2,2],[4,2],[4,4],[2,4],[2,2]]") == Some(0)
        && ov(sqj, "[[2,0.5],[4,0.5],[4,1.5],[2,1.5],[2,0.5]]") == Some(0));
    check("geo overlap partial", ov(sqj, partial) == Some(1) && ov(partial, sqj) == Some(1));
    check("geo overlap containment", ov(inner, sqj) == Some(2) && ov(sqj, inner) == Some(3)
        && ov("[[0,0.5],[1,0.5],[1,1],[0,1],[0,0.5]]", sqj) == Some(2));
    check("geo overlap identical", ov(sqj, sqj) == Some(4)
        && ov(sqj, "[[2,2],[0,2],[0,0],[2,0],[2,2]]") == Some(4));
    check("geo overlap winding", ov("[[0,0],[0,2],[2,2],[2,0],[0,0]]", inner) == Some(3)
        && wi(inner, "[[0,0],[0,2],[2,2],[2,0],[0,0]]") == Some(1));
    check("geo within codes", wi(inner, sqj) == Some(1) && wi(sqj, sqj) == Some(2)
        && wi(sqj, inner) == Some(0) && wi(sqj, partial) == Some(0));
    check("geo overlap invalid null", ov(sqj, "junk").is_none() && wi("junk", sqj).is_none()
        && geopoly::function_names().len() == 13);

    // ---- batch 2: lookup plan/report ----
    check("lookup validation order", matches!(lookup::validate_find_many("t", None, &strs(vec![]), &tuples), lookup::LookupValidation::EmptyKeyCols)
        && matches!(lookup::validate_find_many("t", None, &strs(vec!["id"]), &vec![vec![Cell::Int(1), Cell::Int(2)]]), lookup::LookupValidation::ArityMismatch)
        && matches!(lookup::validate_find_many("t", None, &strs(vec!["id"]), &tuples), lookup::LookupValidation::NoSuchTable)
        && matches!(lookup::validate_find_many("t", Some(&cols), &strs(vec!["zz"]), &tuples), lookup::LookupValidation::NoSuchColumn(_)));
    let lplan = lookup::plan_find_many("t", Some(&cols), &strs(vec!["id"]), &tuples, false).unwrap();
    check("lookup plan scan", matches!(lplan.strategy, lookup::LookupStrategy::ScanWanted)
        && lplan.wanted_distinct == 3 && lplan.tuples == 4 && lplan.key_indexes == vec![0]);
    let lplan = lookup::plan_find_many("t", Some(&cols), &strs(vec!["id"]), &tuples, true).unwrap();
    check("lookup plan probe", matches!(lplan.strategy, lookup::LookupStrategy::IndexProbe));
    check("probe first match", lookup::probe_first_match(&rows, &vec![0], &vec![Cell::Int(1)]).map(|r| r.len()) == Some(2)
        && lookup::probe_first_match(&rows, &vec![0], &vec![Cell::Int(9)]).is_none());
    check("page validation", matches!(lookup::validate_list_key_hashes("t", Some(&cols), &strs(vec!["id"]), -1, 0), lookup::PageValidation::NegativeOffset)
        && matches!(lookup::validate_list_key_hashes("t", Some(&cols), &strs(vec!["id"]), 0, 0), lookup::PageValidation::LimitOutOfRange)
        && lookup::page_validation_error("t", &lookup::PageValidation::LimitOutOfRange).unwrap().message == "list_key_hashes limit must be within 1..100000");
    let page = lookup::plan_page(1, 1, 3);
    check("page plan", page.returned == 1 && page.next_offset == Some(2)
        && lookup::plan_page(3, 10, 3).returned == 0
        && lookup::plan_page(0, 10, 3).next_offset.is_none()
        && lookup::page_terminates(2, 1, 3) && !lookup::page_terminates(0, 1, 3));
    check("lookup summary", lookup::summary_line(&lookup::summarize_exists(&vec![true, false, true])) == "lookup tuples=3 found=2 absent=1"
        && lookup::page_summary_line(&page) == "list_key_hashes total=3 returned=1 offset=1 limit=1");

    // ---- batch 2: convert plan/report ----
    check("convert import plan", matches!(convert::convert_plan("import-sqlite", &strs(vec!["a.db", "b.duck"]), false), convert::ConvertPlan::Import(_))
        && convert::import_plan(true).len() == 1 && convert::import_plan(false).len() == 3);
    check("convert export plan", convert::export_plan(false, Some("s.db")).len() == 4
        && convert::export_plan(false, None).len() == 4
        && convert::export_plan(true, None).len() == 1
        && matches!(convert::convert_plan("export-sqlite", &strs(vec!["only"]), false), convert::ConvertPlan::NoMatch));
    check("convert step outcome", matches!(convert::convert_step_outcome(false, false), convert::ConvertStepOutcome::ClassifiedExit)
        && matches!(convert::convert_step_outcome(true, true), convert::ConvertStepOutcome::DoneExit0)
        && convert::convert_error_line("boom") == "Error: boom" && convert::convert_error_exit() == 1);
    check("convert hook registration", matches!(convert::hook_registration(true), convert::HookRegistration::Registered)
        && matches!(convert::hook_registration(false), convert::HookRegistration::StandaloneAbsent)
        && convert::import_total_rows(&report) == 8 && convert::import_table_count(&report) == 2
        && convert::import_table_lines(&report)[0] == "alpha rows=5");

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
COUNT="$(echo "$OUT" | grep -c '^ok ')"
echo "s7 checks: $COUNT"
[ "$COUNT" = "151" ]
echo "test_s7_client: ok"
