#!/bin/bash
# S5 store shard batch-1 synthetic test: backend selection
# (--db sqlite refusal semantics), daemon switch, reader-vs-
# daemon route decision table, and the table-init / domain-
# index / schema-index declaration tables. Builds a harness
# crate from src/backend.rt + src/store.rt against the
# precompiled std (.rti roots only, like rattle/build.sh).
# Synthetic data only; no db file is touched.
set -eu
cd "$(dirname "$0")/.."
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp src/backend.rt src/store.rt "$TMP/"
cat > "$TMP/main.rt" <<'EOF'
mod backend;
mod store;

use backend::*;
use store::*;

fn check(cond: bool, label: &str) {
    if !cond {
        eprintln!("FAIL: {}", label);
        std::process::exit(1);
    }
}

fn args(v: &[&str]) -> Vec<String> {
    v.iter().map(|s| s.to_string()).collect()
}

fn route(
    switch: DaemonSwitch,
    file_backed: bool,
    sealed: bool,
    env_off: bool,
    exe: bool,
    warm: bool,
    spawn_ok: bool,
    op: &str,
    a: &[&str],
) -> (Route, Option<&'static str>) {
    let inputs = RouteInputs {
        switch,
        file_backed,
        sealed,
        reader_env_off: env_off,
        reader_exe_found: exe,
        warm_worker_current: warm,
        reader_spawn_ok: spawn_ok,
    };
    route_decision(&inputs, op, a)
}

pub fn main() {
    let mut n = 0u32;
    let mut t = |cond: bool, label: &str| {
        check(cond, label);
        n += 1;
    };

    // ---- extract_db_arg ----
    let (rest, explicit) = extract_db_arg(&args(&["serve", "--port", "1"])).unwrap();
    t(rest == args(&["serve", "--port", "1"]) && !explicit, "no --db passes through");
    let (rest, explicit) = extract_db_arg(&args(&["--db", "duck", "serve"])).unwrap();
    t(rest == args(&["serve"]) && explicit, "--db duck extracted");
    let (rest, explicit) = extract_db_arg(&args(&["serve", "--db=duck"])).unwrap();
    t(rest == args(&["serve"]) && explicit, "--db=duck after subcommand");
    let (rest, explicit) =
        extract_db_arg(&args(&["--db", "duck", "--", "--db", "sqlite"])).unwrap();
    t(rest == args(&["--", "--db", "sqlite"]) && explicit, "stops at --");
    let (rest, explicit) = extract_db_arg(&args(&["--db="])).unwrap();
    t(rest == args(&["--db="]) && !explicit, "--db= length-5 quirk passes through");
    let err = extract_db_arg(&args(&["--db", "sqlite"])).unwrap_err();
    t(
        err == format!(
            "Invalid value for flag --db: \"sqlite\": {}",
            REMOVED_SQLITE_GUIDANCE
        ),
        "--db sqlite refused with guidance",
    );
    let err = extract_db_arg(&args(&["--db=sqlite", "--db", "duck"])).unwrap_err();
    t(err.contains("sqlite backend was removed"), "sqlite error fires at its position");
    let err = extract_db_arg(&args(&["--db", "postgres"])).unwrap_err();
    t(
        err == "Invalid value for flag --db: \"postgres\". Expected: duck",
        "unknown --db value",
    );
    let err = extract_db_arg(&args(&["serve", "--db"])).unwrap_err();
    t(err == "Missing value for flag --db. Expected: duck", "missing --db value");
    let err = extract_db_arg(&args(&["--db", "--"])).unwrap_err();
    t(err.contains("Expected: duck"), "--db -- takes -- as value");

    // ---- env_error ----
    t(env_error_of(false, None).is_none(), "env unset ok");
    t(env_error_of(false, Some("")).is_none(), "env empty ok");
    t(env_error_of(false, Some(" Duck ")).is_none(), "env duck trimmed/lowered ok");
    let err = env_error_of(false, Some("sqlite")).unwrap();
    t(
        err == format!(
            "OPENCODE_KV_BACKEND=sqlite: {}; unset it or set OPENCODE_KV_BACKEND=duck",
            REMOVED_SQLITE_GUIDANCE
        ),
        "env sqlite refused",
    );
    t(env_error_of(true, Some("sqlite")).is_none(), "explicit --db duck beats env sqlite");
    let err = env_error_of(false, Some("bogus")).unwrap();
    let spaces = " ".repeat(17);
    t(
        err == format!(
            "OPENCODE_KV_BACKEND=bogus: unknown backend;{}duck is the only backend, unset it or set{}OPENCODE_KV_BACKEND=duck",
            spaces, spaces
        ),
        "env unknown refused, 17-space runs verbatim",
    );

    // ---- file_of / lock_timeout ----
    t(file_of("/x/opencode.db", None).as_deref() == Some("/x/opencode.db.duck"), "duck file beside db");
    t(file_of(":memory:", None).is_none(), ":memory: no file");
    t(file_of("", None).is_none(), "empty path no file");
    t(file_of(":memory:", Some("/y/d.duck")).as_deref() == Some("/y/d.duck"), "duck path override wins");
    t(file_of("/x.db", Some("")).as_deref() == Some("/x.db.duck"), "empty override ignored");
    t(lock_timeout_ms_of(None).is_none(), "lock timeout unset");
    t(lock_timeout_ms_of(Some("")).is_none(), "lock timeout empty");
    t(lock_timeout_ms_of(Some("250")) == Some(250), "lock timeout 250");
    t(lock_timeout_ms_of(Some(" 1_000 ")) == Some(1000), "lock timeout underscores");
    t(lock_timeout_ms_of(Some("0x10")) == Some(16), "lock timeout hex");
    t(lock_timeout_ms_of(Some("0")).is_none(), "lock timeout zero indefinite");
    t(lock_timeout_ms_of(Some("-5")).is_none(), "lock timeout negative indefinite");
    t(lock_timeout_ms_of(Some("soon")).is_none(), "lock timeout invalid indefinite");
    t(lock_timeout_ms_of(Some("99999999")) == Some(3_600_000), "lock timeout capped");

    // ---- daemon switch ----
    t(daemon_switch_of(None) == DaemonSwitch::Auto, "switch unset = auto default");
    t(daemon_switch_of(Some("")) == DaemonSwitch::Auto, "switch empty = auto");
    t(daemon_switch_of(Some(" AUTO ")) == DaemonSwitch::Auto, "switch auto keyword");
    t(daemon_switch_of(Some("off")) == DaemonSwitch::Embedded, "switch off = embedded");
    t(daemon_switch_of(Some(" Off")) == DaemonSwitch::Embedded, "switch off trimmed/lowered");
    t(
        daemon_switch_of(Some(" /tmp/d.sock "))
            == DaemonSwitch::ExplicitSocket(" /tmp/d.sock ".to_string()),
        "explicit socket verbatim untrimmed",
    );
    let (file, sock) = auto_socket_of(Some("/x/opencode.db.duck")).unwrap();
    t(file == "/x/opencode.db.duck" && sock == "/x/opencode.db.duck.sock", "auto socket derived");
    t(
        auto_socket_of(None).unwrap_err()
            == "OPENCODE_DUCK_DAEMON=auto needs a file-backed store (no embedded fallback)",
        "auto :memory: refused",
    );
    let long = format!("/{}.duck", "a".repeat(96));
    t(auto_socket_of(Some(&long)).unwrap_err().contains("too long"), "auto socket >100 refused");

    // ---- snapshot_op whitelist ----
    t(snapshot_op("row_get", &["kv", "1", "key", "k"]), "row_get one key pair");
    t(!snapshot_op("row_get", &["kv", "2", "a", "1", "b", "2"]), "row_get multi-key daemon");
    t(!snapshot_op("row_get", &["kv"]), "row_get short args daemon");
    t(snapshot_op("row_list", &["kv"]), "row_list snapshot");
    t(!snapshot_op("row_list", &["kv", "extra"]), "row_list extra arg daemon");
    t(snapshot_op("stats", &[]), "stats snapshot");
    t(!snapshot_op("stats", &["x"]), "stats with arg daemon");
    for op in [
        "row_put", "row_delete_keys", "identify", "fts_search", "fts_create",
        "fts_snippet", "fts_highlight", "fts_drop", "fts_list", "fts_stats",
        "row_list_qualified", "row_get_qualified", "create_table",
    ] {
        t(!snapshot_op(op, &["kv"]), "non-whitelist op stays daemon");
    }

    // ---- route decision table ----
    let read = ("row_list", &["kv"][..]);
    let (r, _) = route(DaemonSwitch::Embedded, true, false, false, true, false, true, read.0, read.1);
    t(r == Route::Embedded, "off -> embedded even for snapshot read");
    let (r, why) = route(
        DaemonSwitch::ExplicitSocket("/s.sock".to_string()),
        true, false, false, true, false, true, read.0, read.1,
    );
    t(r == Route::Daemon && why == Some("daemon (explicit socket never routes to reader)"),
        "explicit socket never reader");
    let (r, _) = route(DaemonSwitch::Auto, true, false, false, true, false, true, "row_put", &["kv"]);
    t(r == Route::Daemon, "write -> daemon");
    let (r, _) = route(DaemonSwitch::Auto, true, true, false, true, false, true, "fts_search", &["i", "q", "5"]);
    t(r == Route::Daemon, "FTS -> daemon");
    let (r, _) = route(DaemonSwitch::Auto, false, false, false, true, false, true, read.0, read.1);
    t(r == Route::Daemon, ":memory: snapshot -> daemon");
    let (r, _) = route(DaemonSwitch::Auto, true, false, false, true, false, true, read.0, read.1);
    t(r == Route::Reader, "auto snapshot read -> reader");
    let (r, why) = route(DaemonSwitch::Auto, true, true, false, true, false, true, read.0, read.1);
    t(r == Route::Daemon && why == Some("daemon (sealed file never routes to reader)"),
        "sealed -> daemon");
    let (r, why) = route(DaemonSwitch::Auto, true, false, true, true, false, true, read.0, read.1);
    t(r == Route::Daemon && why == Some("daemon (OPENCODE_DUCK_READER=off)"), "reader off -> daemon");
    let (r, why) = route(DaemonSwitch::Auto, true, false, false, false, false, true, read.0, read.1);
    t(r == Route::Daemon && why == Some("daemon (duck-reader not found; fallback)"),
        "reader missing -> daemon fallback");
    let (r, _) = route(DaemonSwitch::Auto, true, false, false, true, false, false, read.0, read.1);
    t(r == Route::Daemon, "spawn failure -> daemon fallback");
    let (r, _) = route(DaemonSwitch::Auto, true, true, true, false, true, false, read.0, read.1);
    t(r == Route::Reader, "warm worker at generation serves, env/sealed not rechecked");

    // ---- reader outcome ----
    let (o, _) = reader_outcome(1, false, None);
    t(o == ReaderOutcome::Answered, "reader ok answered");
    let (o, _) = reader_outcome(1, false, Some("corrupt: bad segment"));
    t(o == ReaderOutcome::Answered, "classified reader error is the answer");
    let (o, why) = reader_outcome(1, false, Some("no such table: kv"));
    t(o == ReaderOutcome::FallbackDaemon && why.unwrap().contains("schema init is daemon-side"),
        "missing table falls back for daemon schema init");
    let (o, _) = reader_outcome(1, true, None);
    t(o == ReaderOutcome::RestartOnce, "crash restarts once");
    let (o, why) = reader_outcome(2, true, None);
    t(o == ReaderOutcome::FallbackDaemon
        && why == Some("daemon (reader worker crashed twice; fallback)"),
        "second crash falls back");

    // ---- declaration tables ----
    t(FULL_TABLES.len() == 33, "full_tables 33");
    t(TABLE_INITS.len() == 33, "table inits 33");
    t(DOMAIN_INDEXES.len() == 42, "domain indexes 42");
    t(SCHEMA_INDEXES.len() == 38, "schema indexes 38");
    // init set == full set, each exactly once
    for name in FULL_TABLES {
        t(TABLE_INITS.iter().filter(|i| i.table == *name).count() == 1, "init covers table once");
        t(FULL_TABLES.iter().filter(|x| *x == name).count() == 1, "full table unique");
    }
    t(TABLE_INITS[0].table == "kv" && TABLE_INITS[0].owner == "Duck_db", "init starts kv/Duck_db");
    t(TABLE_INITS[32].table == "env_secret", "init ends env_secret, domain indexes after");
    t(TABLE_INITS.iter().filter(|i| i.owner == "Duck_db").count() == 2, "two Duck_db inits");
    for idx in DOMAIN_INDEXES {
        t(FULL_TABLES.contains(&idx.table), "domain index table is a schema table");
    }
    for idx in SCHEMA_INDEXES {
        t(FULL_TABLES.contains(&idx.table), "schema index table is a schema table");
        t(SCHEMA_INDEXES.iter().filter(|x| x.name == idx.name).count() == 1, "schema index name unique");
    }
    t(SCHEMA_INDEXES.iter().filter(|i| i.unique).count() == 6, "six unique schema indexes");
    t(SCHEMA_INDEXES.iter().filter(|i| i.partial_where.is_some()).count() == 5, "five partial indexes");

    // ---- plan_domain_indexes fold ----
    // Synthetic catalog: every domain-index column present.
    let mut catalog: Vec<(&str, Vec<&str>)> = Vec::new();
    for idx in DOMAIN_INDEXES {
        match catalog.iter_mut().find(|(name, _)| *name == idx.table) {
            Some((_, cols)) => {
                if !cols.contains(&idx.column) {
                    cols.push(idx.column);
                }
            }
            None => catalog.push((idx.table, vec![idx.column])),
        }
    }
    let catalog_refs: Vec<(&str, &[&str])> =
        catalog.iter().map(|(name, cols)| (*name, cols.as_slice())).collect();
    let fresh = plan_domain_indexes(&catalog_refs, &[]).unwrap();
    t(fresh.len() == 42, "all 42 declared fresh");
    t(fresh[0] == ("kv", "key") && fresh[41] == ("env_secret", "scope_key"), "declaration order kept");
    let already: Vec<(&str, &str)> = fresh.clone();
    let fresh2 = plan_domain_indexes(&catalog_refs, &already).unwrap();
    t(fresh2.is_empty(), "duplicate declaration is a no-op");
    let err = plan_domain_indexes(&[], &[]).unwrap_err();
    t(err == "no such table: kv", "missing table errors at first declaration");
    let partial: Vec<(&str, &[&str])> = vec![("kv", &["other"][..])];
    let err = plan_domain_indexes(&partial, &[]).unwrap_err();
    t(err == "no such column: kv.key", "missing column errors verbatim");

    // ---- error surface ----
    t(error_to_string(&StoreError::NotFound("s1".to_string())) == "not found: s1", "not found shape");
    t(
        error_to_string(&backend_removed_error()).starts_with(
            "sqlite backend removed: raw SQL exec/query is no longer available",
        ),
        "raw SQL removed-backend error",
    );

    // ---- batch 2: backend state plans ----
    t(error_kind_name(ErrorKind::LockTimeout) == "lock-timeout", "kind name lock-timeout");
    t(is_storage_failure(ErrorKind::Corrupt) && !is_storage_failure(ErrorKind::Other),
        "storage failure = kind != other");
    t(init_classified_error("x".to_string()).kind == ErrorKind::Other, "init error is other");
    t(lock_timeout_error("/d.lock", 250).message
        == format!("lock /d.lock timed out after 250 ms{}(OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS)", " ".repeat(21)),
        "lock timeout 21-space verbatim");
    let mut cell = ExplicitDuck::new();
    cell.note(true);
    t(cell.env_error(Some("sqlite")).is_none(), "explicit cell beats env sqlite");
    cell.note(false);
    t(cell.env_error(Some("sqlite")).is_some(), "note overwrites, not OR");
    let err = resolve_startup(&args(&["--db", "sqlite"]), Some("bogus")).unwrap_err();
    t(err.contains("sqlite backend was removed"), "extract error before env error");
    let (rest, explicit) = resolve_startup(&args(&["--db", "duck", "serve"]), Some("sqlite")).unwrap();
    t(rest == args(&["serve"]) && explicit, "startup explicit duck ok");

    // init plan: fresh, existing, failing, duplicate index
    let plan = plan_init(&[], &[], None);
    t(plan.error.is_none() && plan.actions.len() == 33 + 42, "init plan 33 tables + 42 indexes");
    t(matches!(&plan.actions[0], InitAction::InitTable { table: "kv", already_existed: false, .. }),
        "init starts kv fresh");
    t(matches!(&plan.actions[33], InitAction::DeclareDomainIndex { table: "kv", column: "key" }),
        "domain indexes after tables");
    let existing: Vec<(&str, &[&str])> = vec![("kv", &["key", "value"][..])];
    let plan = plan_init(&existing, &[("kv", "key")], None);
    t(matches!(&plan.actions[0], InitAction::InitTable { already_existed: true, .. }),
        "existing table init in place");
    t(matches!(&plan.actions[33], InitAction::SkipDuplicateDomainIndex { table: "kv", .. }),
        "duplicate domain index skipped");
    let plan = plan_init(&[], &[], Some(("session_v2_init", "boom")));
    t(plan.error.as_ref().unwrap().message == "boom" && plan.actions.len() == 6,
        "init failure short-circuits at session_v2 (7th entry)");
    let bad_existing: Vec<(&str, &[&str])> = vec![("kv", &["value"][..])];
    let plan = plan_init(&bad_existing, &[], None);
    t(plan.error.as_ref().unwrap().message == "no such column: kv.key",
        "existing table missing index column errors");

    // make_state / persist / reload / with_duck / transaction
    let stat = StatKey { inode: 7, size: 100, mtime_ms: 5 };
    let (mut st, line) = plan_make_state("kv", Some("/x.duck"), InitialLock::Acquired,
        LoadOutcome::Loaded { stat: Some(stat) });
    t(line.is_none() && !st.is_broken() && st.known_stat == Some(stat), "make_state loaded under lock");
    let (st2, _) = plan_make_state("kv", Some("/x.duck"),
        InitialLock::Failed(lock_timeout_error("/x.duck.lock", 10)),
        LoadOutcome::Loaded { stat: Some(stat) });
    t(st2.known_stat.is_none() && st2.last_error.is_some() && !st2.is_broken(),
        "initial lock failure: unlocked load, known_stat none, last kept");
    let (st3, line) = plan_make_state("kv", Some("/x.duck"), InitialLock::Acquired,
        LoadOutcome::Failed(classified(ErrorKind::Corrupt, "bad segment".to_string())));
    t(st3.is_broken() && st3.broken_kind == Some(ErrorKind::Corrupt)
        && line.unwrap().contains("reads will miss and writes are dropped (file left untouched)"),
        "corrupt load broken, file untouched");
    t(plan_state_lookup(Some("/x.duck"), &["/x.duck"], 1, &[]) == StateLookup::ReuseFileState,
        "one state per file");
    t(plan_state_lookup(None, &[], 2, &[1]) == StateLookup::CreateMemoryState,
        "memory state per token");
    t(plan_persist("kv", &mut st, Ok(Some(stat))) == PersistAction::Saved, "persist saved");
    st.txn_depth = 1;
    t(plan_persist("kv", &mut st, Ok(None)) == PersistAction::DeferredDirty && st.txn_dirty,
        "persist deferred in txn");
    st.txn_depth = 0;
    match plan_persist("kv", &mut st, Err(classified(ErrorKind::Io, "enospc".to_string()))) {
        PersistAction::Failed { stderr } => t(stderr == "kv duck backend: persist failed: enospc",
            "persist failure stderr, broken unchanged"),
        _ => t(false, "persist failure shape"),
    }
    t(!st.is_broken() && st.last_error.is_some(), "persist failure does not break state");
    let stat2 = StatKey { inode: 7, size: 120, mtime_ms: 6 };
    t(!reload_needed(&st, st.known_stat) && reload_needed(&st, Some(stat2)), "reload on stat change only");
    t(plan_reload("kv", &mut st, Some(stat2), LoadOutcome::Loaded { stat: Some(stat2) })
        == ReloadAction::Reloaded && st.last_error.is_none(), "reload clears last error");
    let plan = plan_with_duck("kv", &mut st, 42, Ok(()));
    t(plan.mode == WithDuckMode::FileLocked && st.lock_depth == 1, "with_duck file locked");
    let plan2 = plan_with_duck("kv", &mut st, 42, Err(lock_io_error("/x.lock", "busy")));
    t(plan2.mode == WithDuckMode::Reentrant { depth: 2 }, "with_duck reentrant, lock not retaken");
    plan_with_duck_finish(&mut st, &plan2);
    plan_with_duck_finish(&mut st, &plan);
    t(st.lock_owner.is_none() && st.lock_depth == 0, "with_duck finish releases");
    let plan = plan_with_duck("kv", &mut st, 43,
        Err(classified(ErrorKind::LockTimeout, "timed out".to_string())));
    t(st.is_broken(), "lock refused: temporarily broken during f");
    plan_with_duck_finish(&mut st, &plan);
    t(!st.is_broken() && st.last_error.is_some(), "lock refused: broken restored, last kept");
    t(plan_transaction(&mut st, Ok(()), TxnBody::Returned { dirty: true }, Ok(()))
        == TxnAction::Committed { persist_once: true }, "txn commit persists once when dirty");
    t(plan_transaction(&mut st, Ok(()), TxnBody::Raised, Ok(())) == TxnAction::RolledBackReraise
        && st.txn_depth == 0, "txn exception rolls back and reraises");
    st.txn_depth = 1;
    t(plan_transaction(&mut st, Ok(()), TxnBody::Returned { dirty: false }, Ok(()))
        == TxnAction::JoinedNested, "nested txn joins");
    st.txn_depth = 0;
    t(matches!(plan_transaction(&mut st, Err(classified(ErrorKind::Other, "sp".to_string())),
        TxnBody::Returned { dirty: false }, Ok(())), TxnAction::SavepointFailed(_)),
        "savepoint failure surfaces");
    t(plan_lock_attempt("/d.lock", None, true, None, 0) == LockAttempt::Acquired,
        "no timeout blocks, never busy-errors");
    t(plan_lock_attempt("/d.lock", Some(100), true, Some("busy"), 50)
        == LockAttempt::Retry { sleep_ms: 5 }, "lock retry sleeps min(5,remaining)");
    t(matches!(plan_lock_attempt("/d.lock", Some(100), true, Some("busy"), 0),
        LockAttempt::Refused(e) if e.kind == ErrorKind::LockTimeout), "lock deadline timeout kind");
    t(plan_lock_file("/d.lock", true, "", false, 100)
        == LockFileAction::RetryReplaced { retries_left: 99 }, "replaced lock inode retries");
    t(matches!(plan_lock_file("/d.lock", false, "not regular", true, 100),
        LockFileAction::Refused(_)), "non-regular lock name refused");

    // ---- batch 2: open / import / schema plans ----
    t(dirname_of("/a/b/opencode.db") == "/a/b" && dirname_of("opencode.db") == "."
        && dirname_of("/opencode.db") == "/", "dirname shapes");
    let steps = plan_mkdir_p("/a/b/c", &["/a"]);
    t(steps.len() == 2 && steps[0].path == "/a/b" && steps[1].path == "/a/b/c"
        && steps[0].mode == 0o755, "mkdir_p parent-first 0755");
    t(plan_mkdir_p(".", &[]).is_empty() && plan_mkdir_p("/a", &["/a"]).is_empty(),
        "mkdir_p stops at dot/existing");
    t(import_affinity("INTEGER") == ImportAffinity::Integer
        && import_affinity("varchar(9)") == ImportAffinity::Text
        && import_affinity("") == ImportAffinity::Blob
        && import_affinity("double precision") == ImportAffinity::Real
        && import_affinity("numeric") == ImportAffinity::Numeric
        && import_affinity("bigint text") == ImportAffinity::Integer, "affinity order INT first");
    t(import_cell(ImportAffinity::Integer, &ImportValue::Text("42".to_string())) == DuckCell::Int(42),
        "integer affinity parses text");
    t(import_cell(ImportAffinity::Integer, &ImportValue::Text("x".to_string()))
        == DuckCell::Text("x".to_string()), "integer affinity unparsable stays text");
    t(import_cell(ImportAffinity::Text, &ImportValue::Int(7)) == DuckCell::Text("7".to_string()),
        "text affinity int becomes text");
    t(import_cell(ImportAffinity::Real, &ImportValue::Float(1.5)) == DuckCell::Text("1.5".to_string()),
        "float %.17g short");
    t(format_g17(0.1) == "0.10000000000000001", "float %.17g exact");
    t(format_g17(1e20) == "1e+20" && format_g17(0.00001) == "1.0000000000000001e-05",
        "float %.17g scientific");
    t(import_cell(ImportAffinity::Blob, &ImportValue::Null) == DuckCell::Null, "null stays null");

    let kv_input = ImportTableInput {
        table: "kv", present: true, virtual_module: None,
        sqlite_columns: vec![("key".to_string(), "text".to_string()),
                             ("value".to_string(), "text".to_string())],
        duck_columns: Some(vec!["key".to_string(), "value".to_string(), "extra".to_string()]),
        scan_error: None, row_count: 3, import_error: None,
    };
    let plan = plan_import_legacy(None, None, &[kv_input], false, "/x/opencode.db", None);
    t(plan.error.is_none() && plan.total_rows == 3 && plan.save_attempted && plan.tables.len() == 33,
        "import folds all 33 in full_tables order, missing skipped");
    match &plan.tables.iter().find(|p| p.table == "kv").unwrap().action {
        Some(ImportTableAction::Import { column_plan, .. }) =>
            t(column_plan.len() == 3 && column_plan[2].is_none(), "missing sqlite column imports NULL"),
        _ => t(false, "kv import action"),
    }
    let virt = ImportTableInput {
        table: "event", present: true, virtual_module: Some("fts5".to_string()),
        sqlite_columns: vec![], duck_columns: Some(vec!["id".to_string()]),
        scan_error: None, row_count: 0, import_error: None,
    };
    let plan = plan_import_legacy(None, None, &[virt], false, "/x.db", None);
    t(plan.error.unwrap() == "duck import event: virtual table (module fts5) not read"
        && !plan.save_attempted, "virtual table refused, no save");
    let plan = plan_import_legacy(Some("no such table: kv"), None, &[], false, "/x.db", None);
    t(plan.error.unwrap() == "duck import init: no such table: kv", "import init prefix");
    let plan = plan_import_legacy(None, None, &[], true, "/x.db", None);
    t(plan.error.unwrap().contains("changed during read") && !plan.save_attempted,
        "digest change aborts before save");
    let plan = plan_import_legacy(None, None, &[], false, "/x.db", Some("enospc"));
    t(plan.error.unwrap() == "duck import save: enospc" && plan.save_attempted, "import save prefix");
    t(import_decision(&DaemonSwitch::Auto, "/x.db", None, false, true, 10)
        == ImportDecision::SkipDaemonOwnsFile, "auto daemon owns file, client skips import");
    t(matches!(import_decision(&DaemonSwitch::Embedded, "/x.db", None, false, true, 10),
        ImportDecision::Run { .. }), "embedded first start imports");
    t(import_decision(&DaemonSwitch::Embedded, ":memory:", Some("/y.duck"), false, true, 10)
        == ImportDecision::SkipMemoryOrEmpty, "memory skips import even with duck path override");
    t(import_decision(&DaemonSwitch::Embedded, "/x.db", None, true, true, 10)
        == ImportDecision::SkipDuckFileExists, "existing duck file skips import");
    let (err, remove) = import_outcome(Err("bad".to_string()), "/x.db", "/x.db.duck").unwrap_err();
    t(remove && error_to_string(&err) == "bad", "import failure removes partial duck file");

    let open = plan_open_store(&OpenInputs {
        path: "/a/b/opencode.db".to_string(), explicit_duck: false,
        env_backend: None, daemon_raw: None, duck_path_raw: None,
        duck_exists: false, legacy_exists: true, legacy_size: 10,
    }).unwrap();
    t(open.steps.contains(&OpenStep::SkipImportDaemonOwnsFile)
        && open.steps.contains(&OpenStep::MkdirParent { dir: "/a/b".to_string() })
        && open.cache_capacity == 16 && !open.media_blob, "open auto: skip import, mkdir, defaults");
    let open = plan_open_store(&OpenInputs {
        path: ":memory:".to_string(), explicit_duck: false,
        env_backend: None, daemon_raw: Some("off".to_string()), duck_path_raw: None,
        duck_exists: false, legacy_exists: false, legacy_size: 0,
    }).unwrap();
    t(open.steps.contains(&OpenStep::MaybeImport)
        && !open.steps.iter().any(|s| matches!(s, OpenStep::MkdirParent { .. })),
        "open memory embedded: import gate, no mkdir");
    let err = plan_open_store(&OpenInputs {
        path: "/x.db".to_string(), explicit_duck: false,
        env_backend: Some("sqlite".to_string()), daemon_raw: None, duck_path_raw: None,
        duck_exists: false, legacy_exists: false, legacy_size: 0,
    }).unwrap_err();
    t(error_to_string(&err).contains("sqlite backend was removed"), "open refuses env sqlite");
    let startup = plan_startup(&args(&["serve"]), None, None, Some("off"),
        "/x/opencode.db", None, Some("250")).unwrap();
    t(startup.auto_socket.as_deref() == Some("/x/opencode.db.duck.sock")
        && startup.reader_env_off && startup.lock_timeout_ms == Some(250)
        && !startup.import_allowed, "startup full form auto");
    t(plan_startup(&args(&["serve"]), None, None, None, ":memory:", None, None)
        .unwrap_err().contains("no embedded fallback"), "startup auto memory refused, no fallback");
    let schema = plan_schema_create(&["kv"]);
    t(schema.len() == 33 + 42 + 38, "schema plan 33 init + 42 domain + 38 reference");
    t(matches!(&schema[0], SchemaStep::InitTable { table: "kv", already_existed: true, .. }),
        "schema init order is init_tables order");
    t(matches!(&schema[75], SchemaStep::SchemaIndexReferenceOnly { .. }),
        "schema indexes reference-only after domain indexes");

    // ---- batch 2: dispatch table + error mapping ----
    t(STORE_OPS.len() >= 70, "dispatch table covers store ops");
    for entry in STORE_OPS {
        t(STORE_OPS.iter().filter(|o| o.name == entry.name).count() == 1, "op name unique");
    }
    t(matches!(dispatch_decision("save_session", &DaemonSwitch::Auto),
        Dispatch::Daemon { client_shape: "daemon_txn", .. }), "save_session daemon txn");
    t(matches!(dispatch_decision("save_session", &DaemonSwitch::Embedded),
        Dispatch::Embedded { body: "save_session_embedded" }), "save_session embedded when off");
    t(matches!(dispatch_decision("credential_get",
        &DaemonSwitch::ExplicitSocket("/s.sock".to_string())), Dispatch::Daemon { .. }),
        "explicit socket daemon, no embedded fallback");
    t(dispatch_decision("exec", &DaemonSwitch::Auto) == Dispatch::RemovedBackend,
        "raw SQL removed on every switch");
    t(dispatch_decision("close", &DaemonSwitch::Auto) == Dispatch::Noop, "close noop");
    t(matches!(dispatch_decision("set_media_blob", &DaemonSwitch::Auto), Dispatch::LocalOnly { .. }),
        "media blob local only");
    t(dispatch_decision("nope", &DaemonSwitch::Auto) == Dispatch::UnknownOp, "unknown op");
    t(matches!(exists_dispatch("session_v2", &DaemonSwitch::Auto), Dispatch::Daemon { .. })
        && exists_dispatch("kv", &DaemonSwitch::Auto) == Dispatch::RemovedBackend,
        "exists only project/workspace/session_v2 dispatch");
    let (err, log) = map_classified_error("session_v2", ErrorFace::Read, false,
        ErrorKind::Corrupt, "bad segment", "list");
    t(error_to_string(&err) == "bad segment"
        && log.unwrap() == "session_v2 duck backend: list failed: bad segment",
        "read error SqliteError + stderr");
    let (err, log) = map_classified_error("session_v2", ErrorFace::Write, false,
        ErrorKind::Other, "fk violation", "put");
    t(matches!(err, StoreError::Invalid(_)) && log.is_none(),
        "write caller-shape Invalid, silent");
    let (_, log) = map_classified_error("session_message", ErrorFace::Write, true,
        ErrorKind::Io, "enospc", "append");
    t(log.unwrap() == "session_message duck daemon: append failed: enospc",
        "write storage failure logs daemon wording");
    let (_, log) = map_classified_error("credential", ErrorFace::Write, false,
        ErrorKind::Other, "duplicate", "create");
    t(log.is_some(), "credential write logs even caller-shape");
    t(plain_shape_stderr("instruction", false, PlainShape::UnitWriteDropped, "entries", "x")
        == "instruction duck backend: entries dropped: x", "unit write dropped wording");
    t(plain_shape_stderr("instruction", false, PlainShape::PreflightRefused, "values save", "x")
        == "instruction duck backend: values save refused: x", "preflight refused wording");
    t(broken_decision("credential", ErrorFace::Read, PlainShape::ReadDefault)
        == BrokenDecision::Error(StoreError::SqliteError("credential duck backend broken".to_string())),
        "credential broken SqliteError");
    t(broken_decision("instruction", ErrorFace::Read, PlainShape::ReadDefault)
        == BrokenDecision::DefaultSilently, "instruction broken read defaults silently");
    t(broken_decision("session_v2", ErrorFace::Write, PlainShape::ReadDefault)
        == BrokenDecision::Error(StoreError::Invalid("session_v2 duck backend broken".to_string())),
        "session_v2 broken write Invalid");
    t(broken_decision("instruction", ErrorFace::Write, PlainShape::PreflightRefused)
        == BrokenDecision::PreflightPasses, "broken preflight passes to unit noop");
    let (err, log) = transaction_error(true, "unreachable");
    t(error_to_string(&err) == "unreachable"
        && log.unwrap() == "transaction duck daemon: refused: unreachable",
        "daemon transaction identify refusal");
    t(error_to_string(&unknown_session_v2_column_error()) == "unknown session_v2 column",
        "unknown column refusal");

    println!("s5-store checks: {} ok", n);
    println!(
        "declarations: full_tables={} table_inits={} domain_indexes={} schema_indexes={}",
        FULL_TABLES.len(),
        TABLE_INITS.len(),
        DOMAIN_INDEXES.len(),
        SCHEMA_INDEXES.len()
    );
}
EOF
"$RATTLE" build --crate-name s5_store_test --output "$TMP/s5-store-test" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  s5_store_test="$TMP/main.rt,core,std"
"$TMP/s5-store-test"
# Differential declaration counts against the OCaml reference,
# when the reference tree is present (synthetic counts only).
if [ -f ../lib/sqlite_store.ml ]; then
  [ "$(grep -c 'CREATE TABLE IF NOT EXISTS' ../lib/sqlite_store.ml)" = 33 ]
  [ "$(grep -cE 'CREATE (UNIQUE )?INDEX IF NOT EXISTS' ../lib/sqlite_store.ml)" = 38 ]
  echo "ocaml reference counts: tables=33 schema_indexes=38 (match)"
  # Batch-2 differential anchors: daemon dispatch sites and
  # backend init chain length in the OCaml reference.
  dispatch_sites="$(grep -c 'Duck_client.socket ()' ../lib/sqlite_store.ml)"
  [ "$dispatch_sites" = 59 ]
  [ "$(grep -c 'let\* () = Duck_' ../lib/duck_backend.ml)" = 34 ]
  echo "ocaml reference counts: dispatch_sites=$dispatch_sites init_chain=34 (33 tables + domain indexes)"
fi
echo "test_s5_store: ok"
