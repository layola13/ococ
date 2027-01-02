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
cp src/backend.rt src/store.rt src/db_format.rt src/db_engine.rt src/db_persist.rt src/domain.rt "$TMP/"
cat > "$TMP/main.rt" <<'EOF'
mod backend;
mod db_engine;
mod db_format;
mod db_persist;
mod domain;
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


    // ---- batch 3: backend execution ----
    let mut db = backend::fresh_db_exec().unwrap();
    t(db.tables.len() == 33, "init_tables_exec creates 33 tables");
    t(db_engine::declared_indexes(&db).len() == 42, "init declares 42 domain indexes");
    backend::init_tables_exec(&mut db).unwrap();
    t(db.tables.len() == 33, "init_tables_exec idempotent in place");
    t(backend::rows_exec(&db, "kv").unwrap().is_empty(), "kv starts empty");
    t(backend::rows_exec(&db, "nope").unwrap_err().message == "no such table: nope",
        "rows_exec missing table verbatim");
    let kv_row = vec![backend::cell_text("k1"), backend::cell_text("v1"),
        backend::cell_int(1), backend::cell_int(1)];
    backend::put_row_exec(&mut db, "kv", &["key"], kv_row.clone()).unwrap();
    t(backend::put_row_exec(&mut db, "kv", &["key"], kv_row.clone()).is_err(),
        "put duplicate key UNIQUE refusal");
    let mut kv_row2 = kv_row.clone();
    kv_row2[1] = backend::cell_text("v2");
    backend::replace_row_exec(&mut db, "kv", &["key"], kv_row2).unwrap();
    let got = backend::get_row_exec(&mut db, "kv",
        &[("key", backend::cell_text("k1"))]).unwrap().unwrap();
    t(backend::row_text(&got, 1).as_deref() == Some("v2"), "replace then get");
    // apply batch atomicity: second op duplicate rolls back first
    let ops = vec![
        backend::put_op("kv", &["key"], vec![backend::cell_text("k2"),
            backend::cell_text("x"), backend::cell_int(1), backend::cell_int(1)]),
        backend::put_op("kv", &["key"], kv_row.clone()),
    ];
    t(backend::apply_ops_exec(&mut db, &ops).is_err(), "apply batch refusal");
    t(backend::get_row_exec(&mut db, "kv",
        &[("key", backend::cell_text("k2"))]).unwrap().is_none(),
        "apply batch rolled back atomically");
    t(backend::delete_keys_exec(&mut db, "kv",
        &[("key", backend::cell_text("k1"))]).unwrap() == 1, "delete_keys count");

    // state / persist / transaction / with_duck execution
    let (mut state, line) = backend::memory_state_exec("kv");
    t(line.is_none() && !state.is_broken(), "memory state exec fresh");
    let mut save_calls = 0u32;
    let mut save = |_db: &mut db_engine::Db, _p: &str|
        -> Result<Option<backend::StatKey>, backend::ClassifiedError> {
        save_calls += 1;
        Ok(None)
    };
    t(backend::persist_exec("kv", &mut state, &mut save) == PersistAction::Noop,
        "persist memory noop");
    state.plan.file = Some("/tmp/s5-exec.duck".to_string());
    let mut body = |st: &mut backend::StateExec| {
        backend::put_row_exec(&mut st.db, "kv", &["key"], vec![
            backend::cell_text("tk"), backend::cell_text("tv"),
            backend::cell_int(1), backend::cell_int(1)]).unwrap();
        st.plan.txn_dirty = true;
        backend::TxnBodyResult::Returned(7)
    };
    let v = backend::transaction_exec("kv", &mut state, &mut save, &mut body).unwrap();
    t(v == 7, "txn commit returns body value");
    let mut body2 = |st: &mut backend::StateExec| {
        backend::put_row_exec(&mut st.db, "kv", &["key"], vec![
            backend::cell_text("rk"), backend::cell_text("rv"),
            backend::cell_int(1), backend::cell_int(1)]).unwrap();
        backend::TxnBodyResult::<i64>::Raised("boom".to_string())
    };
    t(backend::transaction_exec("kv", &mut state, &mut save, &mut body2).is_err(),
        "txn raised errors");
    t(save_calls == 1, "txn commit persisted once, raised did not");
    t(backend::get_row_exec(&mut state.db, "kv",
        &[("key", backend::cell_text("rk"))]).unwrap().is_none(),
        "txn raised rolls rows back");
    let mut inner = |st: &mut backend::StateExec| {
        let depth = st.plan.lock_depth;
        backend::with_duck_exec("kv", st, 9, Ok(()), &mut |st2: &mut backend::StateExec| {
            st2.plan.lock_depth
        }) + depth * 10
    };
    let depths = backend::with_duck_exec("kv", &mut state, 9, Ok(()), &mut inner);
    t(depths == 12 && state.plan.lock_owner.is_none(), "with_duck reentrant depth");
    let refused = backend::with_duck_exec("kv", &mut state, 10,
        Err(backend::lock_timeout_error("/x.lock", 5)),
        &mut |st: &mut backend::StateExec| st.is_broken());
    t(refused && !state.is_broken() && state.last_error().is_some(),
        "lock refused: broken during f, restored after, last kept");

    // registry: one state per file, memory per token
    let mut registry = backend::BackendRegistry::new();
    let mut loads = 0u32;
    let mut loader = |file: Option<&str>| {
        loads += 1;
        match file {
            Some(_) => backend::LoadExec::Loaded {
                db: backend::fresh_db_exec().unwrap(), stat: None, persist: None },
            None => backend::LoadExec::Loaded {
                db: backend::fresh_db_exec().unwrap(), stat: None, persist: None },
        }
    };
    let h1 = registry.state_of_exec("kv", "/x/opencode.db", 1, None, &mut loader);
    let h2 = registry.state_of_exec("kv", "/x/opencode.db", 2, None, &mut loader);
    let h3 = registry.state_of_exec("kv", ":memory:", 1, None, &mut loader);
    let h4 = registry.state_of_exec("kv", ":memory:", 1, None, &mut loader);
    t(h1 == h2 && h3 == h4 && h1 != h3 && loads == 2, "registry reuse file/token");

    // lock loop + real lock-file shell (lockf seam injected)
    let mut attempts = 0u32;
    let mut try_lock = || {
        attempts += 1;
        if attempts < 3 { backend::LockTry::Busy } else { backend::LockTry::Acquired }
    };
    backend::take_lock_exec("/x.lock", Some(1000), &mut try_lock).unwrap();
    t(attempts == 3, "take_lock retries busy then acquires");
    let mut always_busy = || backend::LockTry::Busy;
    let err = backend::take_lock_exec("/x.lock", Some(12), &mut always_busy).unwrap_err();
    t(err.kind == ErrorKind::LockTimeout, "take_lock deadline is lock-timeout kind");
    let tmpdir = std::env::temp_dir().join(format!("s5-store-{}", std::process::id()));

    let _ = std::fs::remove_dir_all(&tmpdir);
    mkdir_p_exec(&tmpdir.join("a/b").to_string_lossy()).unwrap();
    t(tmpdir.join("a/b").exists(), "mkdir_p_exec creates ancestors");
    let duck_path = tmpdir.join("opencode.db.duck").to_string_lossy().into_owned();
    let mut take = |_f: &std::fs::File| backend::LockTry::Acquired;
    let mut inside = || 42;
    let v = backend::with_file_lock_exec(&duck_path, Some(100), &mut take, &mut inside).unwrap();
    t(v == 42 && std::path::Path::new(&format!("{}.lock", duck_path)).exists(),
        "with_file_lock_exec real lock file + body");
    t(backend::stat_key_exec(&duck_path).is_none()
        && backend::stat_key_exec(&format!("{}.lock", duck_path)).is_some(),
        "stat_key_exec present/absent");

    // ---- batch 3: import execution ----
    let kv_data = ImportTableData {
        input: ImportTableInput {
            table: "kv", present: true, virtual_module: None,
            sqlite_columns: vec![("key".to_string(), "text".to_string()),
                                 ("value".to_string(), "text".to_string())],
            duck_columns: Some(vec!["key".to_string(), "value".to_string(),
                                    "time_created".to_string(), "time_updated".to_string()]),
            scan_error: None, row_count: 0, import_error: None,
        },
        rows: vec![
            vec![ImportValue::Text("a".to_string()), ImportValue::Int(7)],
            vec![ImportValue::Text("b".to_string()), ImportValue::Float(1.5)],
        ],
    };
    let digest = (Some("d1".to_string()), None);
    let mut import_save = |_db: &mut db_engine::Db, _p: &str| -> Result<(), String> { Ok(()) };
    let (rows, imported) = import_legacy_exec(None, &[kv_data], &digest, &digest,
        "/x/opencode.db", "/x/opencode.db.duck", &mut import_save).unwrap();
    t(rows == 2 && imported.tables.len() == 33, "import exec rows + 33 tables");
    let kv_rows = backend::rows_exec(&imported, "kv").unwrap();
    t(backend::row_text(&kv_rows[0], 1).as_deref() == Some("7")
        && kv_rows[0][2] == db_format::Cell::Null,
        "import affinity text + missing column NULL");
    let changed = (Some("d2".to_string()), None);
    let kv_data2 = ImportTableData {
        input: ImportTableInput {
            table: "kv", present: true, virtual_module: None,
            sqlite_columns: vec![("key".to_string(), "text".to_string())],
            duck_columns: Some(vec!["key".to_string(), "value".to_string(),
                                    "time_created".to_string(), "time_updated".to_string()]),
            scan_error: None, row_count: 0, import_error: None,
        },
        rows: vec![vec![ImportValue::Text("a".to_string())]],
    };
    t(import_legacy_exec(None, &[kv_data2], &digest, &changed,
        "/x/opencode.db", "/x.duck", &mut import_save).unwrap_err()
        .contains("changed during read"), "import digest change aborts");

    // ---- batch 3: open + family execution ----
    let mut no_import = |_p: &str, _d: &str| -> Result<u64, String> {
        Err("import must not run".to_string())
    };
    let mut store = open_store_exec(&OpenInputs {
        path: ":memory:".to_string(), explicit_duck: false,
        env_backend: None, daemon_raw: Some("off".to_string()),
        duck_path_raw: None, duck_exists: false,
        legacy_exists: false, legacy_size: 0,
    }, 1, &mut no_import).unwrap();
    t(store.switch == DaemonSwitch::Embedded && store.state.db.tables.len() == 33,
        "open embedded memory store with schema");
    t(store.exec("select 1").is_err() && store.query_one().is_err(),
        "raw SQL stubs removed-backend");
    store.set_media_blob(true, Some("/blobs".to_string()));
    t(store.blob_dir_of() == Some("/blobs"), "media blob local state");

    upsert_project_exec(&mut store, "p1", "/work", Some("git"), Some("Proj"), 100).unwrap();
    upsert_project_exec(&mut store, "p1", "/elsewhere", None, Some("Renamed"), 200).unwrap();
    let project = get_project_exec(&store, "p1").unwrap();
    t(project.worktree == "/work" && project.vcs.is_none()
        && project.name.as_deref() == Some("Proj"),
        "project upsert conflict: vcs+updated only");
    t(exists_exec(&mut store, "project", "p1").unwrap()
        && !exists_exec(&mut store, "project", "nope").unwrap()
        && exists_exec(&mut store, "kv", "k").is_err(), "exists probe shapes");

    let session_cells = |id: &str, parent: Option<&str>, title: &str, updated: i64| {
        let mut cells = vec![db_format::Cell::Null; 37];
        cells[0] = backend::cell_text(id);
        cells[1] = backend::cell_text("p1");
        cells[3] = backend::cell_text_opt(parent);
        cells[9] = backend::cell_text(title);
        cells[27] = backend::cell_int(100);
        cells[28] = backend::cell_int(updated);
        cells
    };
    put_session_row_exec(&mut store, session_cells("s1", None, "Hello World", 100)).unwrap();
    put_session_row_exec(&mut store, session_cells("s2", Some("s1"), "child", 300)).unwrap();
    t(put_session_row_exec(&mut store, {
        let mut c = session_cells("sx", None, "x", 1);
        c[1] = backend::cell_text("missing-project");
        c
    }).is_err(), "session put FK project refusal");
    t(touch_session_exec(&mut store, "s1", 500).unwrap()
        && !touch_session_exec(&mut store, "nope", 500).unwrap(), "touch session");
    let listed = list_session_rows_exec(&store, &ListSessionsFilter {
        order_desc: true, parent: ParentFilter::Root, search: Some("hello".to_string()),
        directory: None, project_id: None, archived: Some(false), limit: 50,
    }).unwrap();
    t(listed.len() == 1 && backend::row_text(&listed[0], 0).as_deref() == Some("s1"),
        "list sessions root+search glob+archived filter");
    t(glob_match("a*c", "abc") && glob_match("[ab]?", "b1") && !glob_match("a?c", "ac"),
        "glob matcher shapes");
    t(session_v2_update_columns_exec(&mut store, "s1",
        &[("title", Some("New"))]).unwrap()
        && session_v2_update_columns_exec(&mut store, "s1",
            &[("bogus", Some("x"))]).is_err(), "update columns whitelist");
    t(session_v2_location_rows_exec(&store).len() == 2, "location rows");

    instruction_entry_put_exec(&mut store, "s1", "k", Some("v"), 1000).unwrap();
    instruction_entry_put_exec(&mut store, "s1", "k", Some("v2"), 2000).unwrap();
    let entries = instruction_entry_rows_exec(&store, "s1");
    t(entries.len() == 1 && entries[0].value.as_deref() == Some("v2")
        && entries[0].created == 1000 && entries[0].updated == 2000,
        "instruction entry upsert keeps created");
    t(instruction_entry_put_exec(&mut store, "ghost", "k", Some("v"), 1).is_err(),
        "instruction entry FK session refusal");
    instruction_entries_copy_exec(&mut store, "s1", "s2", 3000);
    t(instruction_entry_rows_exec(&store, "s2").len() == 1, "instruction fork copy");
    instruction_state_save_current_exec(&mut store, "s1", Some("cur"));
    instruction_state_advance_exec(&mut store, "s1", 42);
    let istate = instruction_state_get_exec(&mut store, "s1").unwrap();
    t(istate.epoch_start == 42 && istate.through_seq == 42
        && istate.initial.as_deref() == Some("cur"), "instruction state advance");
    instruction_blob_put_exec(&mut store, "h1", Some("blobval"));
    t(instruction_blob_get_exec(&mut store, "h1").as_deref() == Some("blobval"),
        "instruction blob roundtrip");

    t(append_message_row_exec(&mut store, "s1", "m1", "user", "{}", 100).unwrap() == 0
        && append_message_row_exec(&mut store, "s1", "m2", "assistant", "{}", 101).unwrap() == 1,
        "message append seq assignment");
    t(append_message_row_exec(&mut store, "s1", "m1", "user", "{}", 102).is_err(),
        "message duplicate id refusal");
    t(message_rows_exec(&store, "s1", true, Some(1), None).len() == 1
        && message_seq_exec(&mut store, "s1", "m2") == Some(1), "message list/seq");
    t(update_message_row_exec(&mut store, "m1", "{\"x\":1}", 200).unwrap()
        && delete_message_row_exec(&mut store, "m2").unwrap()
        && get_message_row_exec(&mut store, "m2").is_none(), "message update/delete");
    let saved_rows = message_rows_exec(&store, "s1", false, None, None);
    save_session_rows_exec(&mut store, session_cells("s1", None, "Saved", 900),
        saved_rows).unwrap();
    t(store.saved_messages.len() == 1 && store.saved_stamps.len() == 1,
        "save_session rows records cache+stamp");

    let cred = credential_create_exec(&mut store, "c1", None, None, "integ", "secret1", 100).unwrap();
    t(cred.active && cred.label == "default", "credential create activates default");
    let cred2 = credential_create_exec(&mut store, "c2", Some("two"), Some(false),
        "integ", "secret2", 200).unwrap();
    t(!cred2.active
        && credential_active_exec(&store, "integ").unwrap().unwrap().id == "c1",
        "credential create inactive keeps current");
    t(credential_create_exec(&mut store, "c1", None, None, "integ", "x", 300).is_err(),
        "credential duplicate id refusal");
    t(credential_activate_exec(&mut store, "c2").unwrap()
        && credential_active_exec(&store, "integ").unwrap().unwrap().id == "c2",
        "credential activate switches");
    t(credential_update_exec(&mut store, "c2", Some("renamed"), None, 400).unwrap()
        && credential_get_exec(&store, "c2").unwrap().unwrap().label == "renamed",
        "credential update label");
    t(credential_remove_exec(&mut store, "c2").unwrap()
        && credential_active_exec(&store, "integ").unwrap().unwrap().id == "c1",
        "credential remove active promotes replacement");
    t(credential_all_exec(&store).unwrap().len() == 1
        && credential_list_exec(&store, "integ").unwrap().len() == 1,
        "credential all/list");

    t(worktree_create_exec(&mut store, "p1", "/work/wt", None, false, 100).unwrap()
        && !worktree_create_exec(&mut store, "p1", "/work/wt", None, false, 200).unwrap()
        && worktree_create_exec(&mut store, "p1", "/work/wt", Some("git"), false, 300).unwrap()
        && !worktree_create_exec(&mut store, "p1", "/work/wt", Some("other"), false, 400).unwrap(),
        "worktree claim rule");
    t(worktree_list_exec(&store, "p1").unwrap().len() == 1
        && worktree_find_exec(&mut store, "p1", "/work/wt").unwrap().unwrap()
            .strategy.as_deref() == Some("git"), "worktree list/find");
    t(worktree_create_exec(&mut store, "p1", "relative", None, false, 1).is_err()
        && worktree_remove_exec(&mut store, "p1", "/work/wt").unwrap(), "worktree absolute/remove");

    let ev = event_append_owned_exec(&mut store, Some("owner1"), "agg", "created",
        "{}", "evt_1", 100).unwrap();
    t(ev.seq == 0 && event_latest_seq_exec(&mut store, "agg") == Some(0), "event append seq0");
    t(event_append_owned_exec(&mut store, Some("other"), "agg", "x", "{}",
        "evt_2", 101).is_err()
        && event_latest_seq_exec(&mut store, "agg") == Some(0),
        "event foreign owner refusal, no seq gap");
    let ev2 = event_append_owned_exec(&mut store, None, "agg", "created",
        "{}", "evt_2", 102).unwrap();
    t(ev2.seq == 1 && event_log_read_exec(&store, "agg", 0, 512).len() == 1
        && event_scan_type_exec(&store, "created").len() == 2, "event log/scan");

    // transaction execution: rollback + daemon identify gate
    let mut failing_body = |st: &mut StoreExec| {
        append_message_row_exec(st, "s1", "m-txn", "user", "{}", 300).unwrap();
        backend::TxnBodyResult::<()>::Raised("nope".to_string())
    };
    t(transaction_embedded_exec(&mut store, &mut failing_body).is_err()
        && get_message_row_exec(&mut store, "m-txn").is_none(),
        "store txn rollback on raised");
    let mut identify_err = || Err(backend::classified(ErrorKind::Io, "unreachable".to_string()));
    let mut never = || 1;
    t(transaction_daemon_exec(&mut identify_err, &mut never).is_err(),
        "daemon txn identify refusal, body not run");

    remove_session_exec(&mut store, "s1").unwrap();
    t(get_session_row_exec(&mut store, "s1").unwrap().is_none()
        && get_session_row_exec(&mut store, "s2").unwrap().is_none()
        && instruction_entry_rows_exec(&store, "s1").is_empty()
        && store.released_sessions.len() == 2, "remove session cascade descendants");
    t(matches!(remove_session_exec(&mut store, "s1"),
        Err(StoreError::NotFound(_))), "remove missing session NotFound");

    // ---- batch 3: daemon + reader lifecycle ----
    let mut daemon = DaemonWorker::new(DaemonSwitch::Auto,
        Some("/x/opencode.db.duck".to_string()));
    let mut spawn = |_f: &str, _s: &str| -> Result<i64, String> { Ok(4242) };
    let mut wait_ok = |_s: &str, _pid: i64| -> Result<(), String> { Ok(()) };
    daemon.ensure(ProbeOutcome::Absent, &mut spawn, &mut wait_ok).unwrap();
    t(daemon.state == DaemonState::Ready { pid: Some(4242) }
        && daemon.spawned.len() == 1, "daemon auto spawn+wait+identify ready");
    let mut explicit = DaemonWorker::new(
        DaemonSwitch::ExplicitSocket("/s.sock".to_string()), None);
    let mut spawn_never = |_f: &str, _s: &str| -> Result<i64, String> {
        Err("must not spawn".to_string())
    };
    t(explicit.ensure(ProbeOutcome::Absent, &mut spawn_never, &mut wait_ok)
        .unwrap_err().contains("no embedded fallback"),
        "explicit socket absent: explicit error, no spawn/fallback");
    let mut wrong = DaemonWorker::new(DaemonSwitch::Auto,
        Some("/x/opencode.db.duck".to_string()));
    t(wrong.ensure(ProbeOutcome::WrongDb("wrong db".to_string()),
        &mut spawn_never, &mut wait_ok).unwrap_err().contains("no embedded fallback"),
        "wrong-db daemon refused, never spawned over");
    let mut memory_daemon = DaemonWorker::new(DaemonSwitch::Auto, None);
    t(memory_daemon.ensure(ProbeOutcome::Absent, &mut spawn_never, &mut wait_ok)
        .unwrap_err().contains("no embedded fallback"),
        "auto daemon memory store refused");

    let mut reader = ReaderWorker::new();
    let inputs = RouteInputs {
        switch: DaemonSwitch::Auto, file_backed: true, sealed: false,
        reader_env_off: false, reader_exe_found: true,
        warm_worker_current: false, reader_spawn_ok: true,
    };
    let mut reader_spawn = || -> Result<(i64, String), String> {
        Ok((777, "duck-reader".to_string()))
    };
    t(reader.ensure(&inputs, "row_list", &["kv"], &mut reader_spawn) == Route::Reader
        && reader.warm_current(), "reader cold spawn warm");
    reader.note_write();
    t(!reader.warm_current(), "reader generation moves on write");
    t(reader.ensure(&inputs, "row_put", &["kv"], &mut reader_spawn) == Route::Daemon,
        "reader never serves writes");
    let mut reader_fail = || -> Result<(i64, String), String> {
        Err("exec failed".to_string())
    };
    t(reader.ensure(&inputs, "row_list", &["kv"], &mut reader_fail) == Route::Daemon,
        "reader spawn failure falls back to daemon");
    let mut spawn_counted = 0u32;
    let mut reader_count = || -> Result<(i64, String), String> {
        spawn_counted += 1;
        Ok((778, "duck-reader".to_string()))
    };
    t(reader.ensure(&inputs, "row_list", &["kv"], &mut reader_count) == Route::Daemon,
        "reader spawn failure remembered per generation");
    reader.note_write();
    t(reader.ensure(&inputs, "row_list", &["kv"], &mut reader_count) == Route::Reader,
        "reader respawns at next generation");
    t(spawn_counted == 1, "reader spawn seam ran once");
    t(reader.note_outcome(1, true, None, false) == ReaderOutcome::RestartOnce
        && reader.restarts == 1, "reader crash restart once");
    t(reader.note_outcome(1, false, Some("no such table: kv"), true)
        == ReaderOutcome::FallbackDaemon
        && reader.route_log.last().map(|s| s.as_str()) == Some(FOLD_MISSING_TABLE_REASON),
        "reader fold missing-table fallback reason");

    // routing / error differential continuation
    for entry in STORE_OPS {
        t(!entry.daemon_body.is_empty() && !entry.embedded_body.is_empty(),
            "every op has daemon+embedded body");
        let auto = dispatch_decision(entry.name, &DaemonSwitch::Auto);
        let off = dispatch_decision(entry.name, &DaemonSwitch::Embedded);
        match entry.kind {
            OpKind::Removed => t(auto == Dispatch::RemovedBackend
                && off == Dispatch::RemovedBackend, "removed op both switches"),
            OpKind::Noop => t(auto == Dispatch::Noop && off == Dispatch::Noop,
                "noop both switches"),
            OpKind::LocalOnly => t(matches!(auto, Dispatch::LocalOnly { .. })
                && matches!(off, Dispatch::LocalOnly { .. }), "local-only both switches"),
            _ => t(matches!(auto, Dispatch::Daemon { .. })
                && matches!(off, Dispatch::Embedded { .. }),
                "family op daemon vs embedded, no third body"),
        }
    }
    for kind in [ErrorKind::Corrupt, ErrorKind::LockTimeout,
                 ErrorKind::Io, ErrorKind::Unsupported] {
        let (err, log) = map_classified_error("event", ErrorFace::Write, false,
            kind, "m", "append");
        t(matches!(err, StoreError::Invalid(_)) && log.is_some(),
            "storage write error Invalid + stderr");
    }
    // ---- batch 4: S1 load/save seam, codecs, stats, twin ----
    // Embedded file store: open loads/inits via db_persist,
    // family write persists a real DUCKDB7 file, reopen
    // reads it back, second write appends/reloads.
    let file_db = tmpdir.join("filedb/opencode.db").to_string_lossy().into_owned();
    let file_inputs = |daemon: &str, exists: bool| OpenInputs {
        path: file_db.clone(), explicit_duck: false,
        env_backend: None, daemon_raw: Some(daemon.to_string()),
        duck_path_raw: None, duck_exists: exists,
        legacy_exists: false, legacy_size: 0,
    };
    let mut fstore = open_store_exec(&file_inputs("off", false), 7, &mut no_import).unwrap();
    t(fstore.switch == DaemonSwitch::Embedded && !fstore.state.is_broken()
        && fstore.state.persist.is_some(), "embedded open loads via db_persist carrier");
    upsert_project_exec(&mut fstore, "fp1", "/work", Some("git"), Some("FileProj"), 100).unwrap();
    let duck_file = format!("{}.duck", file_db);
    let magic = std::fs::read(&duck_file).unwrap();
    t(&magic[0..7] == b"DUCKDB7" && fstore.save_calls >= 1,
        "embedded persist writes DUCKDB7 file");
    let size1 = magic.len();
    drop(fstore);
    let mut fstore2 = open_store_exec(&file_inputs("off", true), 8, &mut no_import).unwrap();
    t(get_project_exec(&fstore2, "fp1").map(|p| p.name) == Some(Some("FileProj".to_string())),
        "embedded reopen loads persisted project");
    upsert_project_exec(&mut fstore2, "fp2", "/w2", None, Some("Second"), 200).unwrap();
    t(std::fs::metadata(&duck_file).unwrap().len() as usize >= size1,
        "second embedded persist appends or rewrites");
    // Reload-if-changed: external writer (separate state)
    // commits, reload_store_exec picks the row up.
    let (mut ext, _) = backend::make_state_real_exec("ext", Some(&duck_file), Ok(()));
    backend::replace_row_exec(&mut ext.db, "project", &["id"], {
        let mut cells = vec![db_format::Cell::Null; 14];
        cells[0] = backend::cell_text("fp3");
        cells[1] = backend::cell_text("/w3");
        cells[3] = backend::cell_text("External");
        cells
    }).unwrap();
    t(backend::persist_real_exec("ext", &mut ext) == PersistAction::Saved,
        "external embedded state persists");
    drop(ext);
    t(reload_store_exec("store", &mut fstore2) == backend::ReloadAction::Reloaded
        && get_project_exec(&fstore2, "fp3").is_some(),
        "reload-if-changed sees external commit");
    drop(fstore2);
    // Corrupt duck file: broken state, file untouched.
    std::fs::write(&duck_file, b"not a duck file at all").unwrap();
    let broken_store = open_store_exec(&file_inputs("off", true), 9, &mut no_import).unwrap();
    t(broken_store.state.is_broken()
        && std::fs::read(&duck_file).unwrap() == b"not a duck file at all",
        "corrupt embedded load broken, file untouched");
    drop(broken_store);
    // Daemon switch: open does not load/create, persist is
    // a noop, stats/twin never fall back to embedded.
    let daemon_db = tmpdir.join("daemondb/opencode.db").to_string_lossy().into_owned();
    let mut dstore = open_store_exec(&OpenInputs {
        path: daemon_db.clone(), explicit_duck: false,
        env_backend: None, daemon_raw: None,
        duck_path_raw: None, duck_exists: false,
        legacy_exists: false, legacy_size: 0,
    }, 10, &mut no_import).unwrap();
    t(dstore.switch == DaemonSwitch::Auto
        && !std::path::Path::new(&format!("{}.duck", daemon_db)).exists()
        && persist_store("project", &mut dstore) == PersistAction::Noop
        && !std::path::Path::new(&format!("{}.duck", daemon_db)).exists(),
        "daemon open/persist never touches embedded file");
    t(stats_main_usage_exec(&dstore, None, &["s1".to_string()], 0, 10000).is_none()
        && stats_main_usage_exec(&dstore,
            Some(Err(backend::classified(ErrorKind::Io, "unreachable".to_string()))),
            &["s1".to_string()], 0, 10000).is_none(),
        "daemon unreachable stats None, no embedded fallback");
    let mut emb_body = |_st: &mut StoreExec| -> Result<i64, backend::ClassifiedError> { Ok(1) };
    let mut daemon_body = |_st: &mut StoreExec| -> Result<i64, backend::ClassifiedError> {
        Err(backend::classified(ErrorKind::Io, "unreachable".to_string()))
    };
    t(embedded_twin_exec(&mut dstore, &mut emb_body, &mut daemon_body).is_err(),
        "twin daemon failure is the answer, embedded not run");
    // Import with the real save seam writes a loadable file.
    let import_duck = tmpdir.join("imported.duck").to_string_lossy().into_owned();
    let kv_data3 = ImportTableData {
        input: ImportTableInput {
            table: "kv", present: true, virtual_module: None,
            sqlite_columns: vec![("key".to_string(), "text".to_string()),
                                 ("value".to_string(), "text".to_string())],
            duck_columns: Some(vec!["key".to_string(), "value".to_string(),
                                    "time_created".to_string(), "time_updated".to_string()]),
            scan_error: None, row_count: 0, import_error: None,
        },
        rows: vec![vec![ImportValue::Text("ik".to_string()),
                        ImportValue::Text("iv".to_string())]],
    };
    let (irows, _idb) = import_legacy_real_exec(None, &[kv_data3], &digest, &digest,
        "/x/opencode.db", &import_duck).unwrap();
    let (istate, _) = backend::make_state_real_exec("imp", Some(&import_duck), Ok(()));
    t(irows == 1 && backend::rows_exec(&istate.db, "kv").unwrap().len() == 1,
        "import real save roundtrips through load");
    // Differential fixture for the OCaml oracle (shell side):
    if let Ok(dir) = std::env::var("S5_DIFF_DIR") {
        let diff_duck = format!("{}/rattle-written.duck", dir);
        let (mut dstate, _) = backend::make_state_real_exec("diff", Some(&diff_duck), Ok(()));
        backend::put_row_exec(&mut dstate.db, "kv", &["key"], vec![
            backend::cell_text("diff-key"), backend::cell_text("diff-value"),
            backend::cell_int(1), backend::cell_int(2)]).unwrap();
        let _ = backend::persist_real_exec("diff", &mut dstate);
    }

    // Record codecs wired to the store: all 28 typed
    // all-reads answer on the schema; representative
    // records roundtrip cells -> store -> record.
    let mut cstore = open_store_exec(&OpenInputs {
        path: ":memory:".to_string(), explicit_duck: false,
        env_backend: None, daemon_raw: Some("off".to_string()),
        duck_path_raw: None, duck_exists: false,
        legacy_exists: false, legacy_size: 0,
    }, 11, &mut no_import).unwrap();
    t(permission_record_all_exec(&cstore).unwrap().is_empty()
        && session_message_record_all_exec(&cstore).unwrap().is_empty()
        && project_record_all_exec(&cstore).unwrap().is_empty()
        && workspace_record_all_exec(&cstore).unwrap().is_empty()
        && project_directory_record_all_exec(&cstore).unwrap().is_empty()
        && worktree_record_all_exec(&cstore).unwrap().is_empty()
        && space_record_all_exec(&cstore).unwrap().is_empty()
        && instruction_entry_record_all_exec(&cstore).unwrap().is_empty()
        && instruction_state_record_all_exec(&cstore).unwrap().is_empty()
        && session_inbox_record_all_exec(&cstore).unwrap().is_empty()
        && instruction_blob_record_all_exec(&cstore).unwrap().is_empty()
        && job_record_all_exec(&cstore).unwrap().is_empty()
        && account_record_all_exec(&cstore).unwrap().is_empty()
        && control_account_record_all_exec(&cstore).unwrap().is_empty()
        && event_record_all_exec(&cstore).unwrap().is_empty()
        && session_asset_record_all_exec(&cstore).unwrap().is_empty()
        && artifact_record_all_exec(&cstore).unwrap().is_empty()
        && automation_record_all_exec(&cstore).unwrap().is_empty()
        && blob_record_all_exec(&cstore).unwrap().is_empty()
        && blob_ref_record_all_exec(&cstore).unwrap().is_empty()
        && blob_v2_record_all_exec(&cstore).unwrap().is_empty()
        && blob_ref_v2_record_all_exec(&cstore).unwrap().is_empty()
        && codemode_repl_blob_record_all_exec(&cstore).unwrap().is_empty()
        && codemode_repl_blob_ref_record_all_exec(&cstore).unwrap().is_empty()
        && codemode_repl_session_record_all_exec(&cstore).unwrap().is_empty()
        && session_part_record_all_exec(&cstore).unwrap().is_empty()
        && credential_record_all_exec(&cstore).unwrap().is_empty()
        && env_secret_record_all_exec(&cstore).unwrap().is_empty(),
        "28 record codec all-reads wired to store");

    // Stats seed (synthetic): fork rule, clamp, models,
    // tools union, compaction filter.
    upsert_project_exec(&mut cstore, "p1", "/work", None, None, 100).unwrap();
    let mut scells = session_cells("s1", None, "root", 100);
    put_session_row_exec(&mut cstore, scells.clone()).unwrap();
    scells = session_cells("s2", Some("s1"), "child", 100);
    put_session_row_exec(&mut cstore, scells.clone()).unwrap();
    scells = session_cells("s3", None, "fork", 1000);
    scells[4] = backend::cell_text("s1");
    scells[27] = backend::cell_int(1000);
    put_session_row_exec(&mut cstore, scells).unwrap();
    let msg = |id: &str, sid: &str, ty: &str, created: i64, data: &str| {
        domain::SessionMessageRow {
            sm_id: id.to_string(), sm_session_id: sid.to_string(),
            sm_type: ty.to_string(), sm_seq: created,
            sm_created: created, sm_updated: created,
            sm_data: data.to_string(),
        }
    };
    session_message_record_replace_exec(&mut cstore, &["id"],
        &msg("m1", "s1", "user", 200, "{}")).unwrap();
    session_message_record_replace_exec(&mut cstore, &["id"],
        &msg("m2", "s1", "assistant", 300,
            "{\"model\":{\"providerID\":\"prov\",\"id\":\"mod\",\"variant\":\"v\"},\"tokens\":{\"input\":10,\"output\":-5,\"reasoning\":2,\"cache\":{\"read\":3,\"write\":4}},\"cost\":1.5,\"content\":[{\"type\":\"tool\",\"name\":\"read\",\"state\":{\"status\":\"error\"},\"time\":{\"created\":5,\"completed\":25}}]}")).unwrap();
    session_message_record_replace_exec(&mut cstore, &["id"],
        &msg("m3", "s2", "assistant", 400,
            "{\"model\":{\"providerID\":\"prov\",\"id\":\"mod\"},\"tokens\":{\"input\":1,\"output\":7},\"cost\":2}")).unwrap();
    session_message_record_replace_exec(&mut cstore, &["id"],
        &msg("m4", "s3", "assistant", 500,
            "{\"tokens\":{\"input\":999},\"cost\":999}")).unwrap();
    session_message_record_replace_exec(&mut cstore, &["id"],
        &msg("m5", "s3", "assistant", 1500,
            "{\"model\":{\"providerID\":\"other\",\"id\":\"mod2\"},\"tokens\":{\"input\":100},\"cost\":10}")).unwrap();
    session_message_record_replace_exec(&mut cstore, &["id"],
        &msg("m6", "s1", "assistant", 1600, "not json")).unwrap();
    let ids = vec!["s1".to_string(), "s2".to_string(), "s3".to_string()];
    let main = stats_main_usage_exec(&cstore, None, &ids, 0, 10000).unwrap();
    t(main.main_sessions == 2 && main.main_subagents == 1
        && main.main_prompts == 1 && main.main_steps == 4
        && main.main_input == 111.0 && main.main_output == 7.0
        && main.main_reasoning == 2.0 && main.main_cache_read == 3.0
        && main.main_cache_write == 4.0 && main.main_cost == 13.5,
        "stats main: fork rule + clamp + corrupt-json step");
    t(stats_main_usage_exec(&cstore, None, &["nope".to_string()], 0, 10000).is_none()
        && stats_main_usage_exec(&cstore, None, &[], 0, 10000).is_none(),
        "stats main missing/empty sessions None");
    let activity = stats_activity_exec(&cstore, None, &ids, 0, 10000,
        "date(time_created/1000, 'unixepoch')").unwrap();
    t(activity == vec![("1970-01-01".to_string(), 4)]
        && stats_activity_exec(&cstore, None, &ids, 0, 10000, "localtime").is_none(),
        "stats activity UTC day + day_expr gate");
    t(stats_day_key(0) == "1970-01-01" && stats_day_key(1704067200000) == "2024-01-01"
        && stats_day_key(-86400000) == "1969-12-31", "stats day key civil conversion");
    let models = stats_models_exec(&cstore, None, &ids, 0, 10000).unwrap();
    t(models.len() == 3
        && models.iter().any(|m| m.model_provider == "prov"
            && m.model_variant.as_deref() == Some("v") && m.model_steps == 1
            && m.model_input == 10.0 && m.model_output == 0.0)
        && models.iter().any(|m| m.model_provider == "prov"
            && m.model_variant.is_none() && m.model_output == 7.0)
        && models.iter().any(|m| m.model_provider == "other" && m.model_cost == 10.0),
        "stats models grouping provider/id/variant");
    session_part_record_replace_exec(&mut cstore, &["message_id", "ordinal"],
        &domain::SessionPartRow {
            sp_message_id: "m2".to_string(), sp_session_id: "s1".to_string(),
            sp_ordinal: 0, sp_type: "tool".to_string(), sp_call_id: None,
            sp_created: 300, sp_updated: 300,
            sp_data: "{\"name\":\"bash\",\"state\":{\"status\":\"completed\"},\"time\":{\"ran\":10,\"completed\":60}}".to_string(),
        }).unwrap();
    session_part_record_replace_exec(&mut cstore, &["message_id", "ordinal"],
        &domain::SessionPartRow {
            sp_message_id: "m2".to_string(), sp_session_id: "s1".to_string(),
            sp_ordinal: 1, sp_type: "tool".to_string(), sp_call_id: None,
            sp_created: 300, sp_updated: 300, sp_data: "broken".to_string(),
        }).unwrap();
    let tools = stats_tools_exec(&cstore, None, &ids, 0, 10000).unwrap();
    t(tools.len() == 2
        && tools.iter().any(|x| x.tool_name.as_deref() == Some("bash")
            && x.tool_calls == 1 && x.tool_succeeded == 1
            && x.tool_durations == vec![50.0])
        && tools.iter().any(|x| x.tool_name.as_deref() == Some("read")
            && x.tool_failed == 1 && x.tool_durations == vec![20.0]),
        "stats tools part+inline union, corrupt part dropped");
    let ev = |id: &str, created: i64, data: &str| domain::EventRow {
        ev_id: id.to_string(), ev_aggregate_id: "s1".to_string(),
        ev_seq: created, ev_created: created,
        ev_type: "session.usage.recorded".to_string(),
        ev_data: data.to_string(),
    };
    event_record_replace_exec(&mut cstore, &["id"],
        &ev("e1", 300, "{\"source\":\"compaction\",\"cost\":2,\"tokens\":{\"input\":5,\"output\":6,\"reasoning\":1,\"cache\":{\"read\":2,\"write\":3}}}")).unwrap();
    event_record_replace_exec(&mut cstore, &["id"],
        &ev("e2", 400, "{\"source\":\"step\",\"cost\":9,\"tokens\":{\"input\":9,\"output\":9,\"reasoning\":9,\"cache\":{\"read\":9,\"write\":9}}}")).unwrap();
    event_record_replace_exec(&mut cstore, &["id"],
        &ev("e3", 500, "{\"source\":\"compaction\",\"cost\":9}")).unwrap();
    let comp = stats_compaction_usage_exec(&cstore, None, &ids, 0, 10000).unwrap();
    t(comp.usage_input == 5.0 && comp.usage_output == 6.0
        && comp.usage_reasoning == 1.0 && comp.usage_cache_read == 2.0
        && comp.usage_cache_write == 3.0 && comp.usage_cost == 2.0,
        "stats compaction source+full-token filter");
    // Codec roundtrip through the store cells bridge.
    let m2 = session_message_record_all_exec(&cstore).unwrap()
        .into_iter().find(|r| r.sm_id == "m2").unwrap();
    t(session_message_record_of_cells(&session_message_record_cells(&m2))
        .map(|r| r.sm_data) == Some(m2.sm_data.clone()),
        "record codec store-cells roundtrip");
    t(stats_json_parse("{\"a\":[1,\"x\\u0041\",true,null]}").is_some()
        && stats_json_parse("{bad").is_none()
        && stats_json_string(&stats_json_parse("{\"a\":\"first\",\"a\":\"second\"}").unwrap(),
            &["a"]).as_deref() == Some("first"),
        "stats json parse + first-key find");

    let _ = std::fs::remove_dir_all(&tmpdir);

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
S5_DIFF_DIR="$TMP" "$TMP/s5-store-test"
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
# Batch-4 differential: OCaml duck oracle reads the
# Rattle-written embedded file (integrity + dump row).
if [ -x ../_build/default/bin/duck_main.exe ] && [ -f "$TMP/rattle-written.duck" ]; then
  ../_build/default/bin/duck_main.exe integrity-check "$TMP/rattle-written.duck" >/dev/null
  ../_build/default/bin/duck_main.exe dump "$TMP/rattle-written.duck" | grep -q "diff-key"
  echo "ocaml oracle: integrity-check + dump on rattle-written file ok"
fi
echo "test_s5_store: ok"
