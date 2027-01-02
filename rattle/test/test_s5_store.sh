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
fi
echo "test_s5_store: ok"
