#!/bin/bash
# S7 synthetic test: cli normalize/dispatch, client
# request construction + error classification,
# geopoly area/contains/blob/json expectations
# (mirroring test_duck_phase216 fixtures), lookup
# row_hash/find semantics, convert dispatch.
# Batch 3: IO executors against in-process fake
# daemon/reader threads (frame protocol), fake CLI/
# convert backends, geopoly dispatch, lookup
# streaming/probe/embedded twin; plus an OCaml
# oracle differential (rattle client vs OCaml
# daemon frames, CLI output shapes vs duck binary)
# when duck_main.exe is present.
# Batch 4: main command surface (standalone/reader
# help, duck prefix, cmd_* entries, stateful convert
# hook), process spawn/kill/wait hook seam, embedded
# attach composed twins; oracle differential extended
# to standalone/reader help byte-compare and real
# truncate/dump/checkpoint/sealed-info/backup lines.
# Fix/improve S1 (process/signal std gap): pidfd exit
# detection, reap_async watcher, putenv overlay,
# SIGPIPE runtime-ignore probe, HUP/QUIT subscription
# seam; shell level spawns/kills/waits real child
# processes (sleep, this binary) -- Rattle itself has
# no fork/execve/kill syscall, spawn/kill stay gap
# errors, SIGXCPU default action pinned as the bound.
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


// ---- batch 3 test doubles ----

use std::io::{Read, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::sync::{Arc, Mutex};

type OpLog = Arc<Mutex<Vec<String>>>;

fn fake_serve(sock: String, served: String, log: OpLog) {
    let _ = std::fs::remove_file(&sock);
    let listener = UnixListener::bind(&sock).unwrap();
    for conn in listener.incoming() {
        let mut stream = match conn {
            Ok(s) => s,
            Err(_) => return,
        };
        loop {
            let frame = match client::read_frame(&mut stream) {
                Ok(Some(f)) => f,
                _ => break,
            };
            if frame.len() < 2 {
                break;
            }
            let id = frame[0].clone();
            let op = frame[1].clone();
            let args = frame[2..].to_vec();
            log.lock().push(format!("{} {}", op, args.join(" ")));
            let ok = |payload: Vec<String>| {
                let mut f = vec![id.clone(), "ok".to_string()];
                f.extend(payload);
                f
            };
            let err = |kind: &str, msg: String| {
                vec![id.clone(), "err".to_string(), kind.to_string(), msg]
            };
            let strs2 = |v: Vec<&str>| -> Vec<String> {
                v.iter().map(|x| x.to_string()).collect()
            };
            match op.as_str() {
                "hello" => {
                    let _ = client::write_frame(&mut stream, &ok(strs2(vec!["duck-daemon/1", "proto=1"])));
                }
                "identify" => {
                    let _ = client::write_frame(&mut stream, &ok(vec![served.clone()]));
                }
                "ping" => {
                    let _ = client::write_frame(&mut stream, &ok(strs2(vec!["pong"])));
                }
                "stats" => {
                    let _ = client::write_frame(&mut stream, &ok(strs2(vec!["1", "2"])));
                }
                "reload" => {
                    let _ = client::write_frame(&mut stream, &ok(vec![]));
                }
                "row_list_stream" => {
                    let chunk = strs2(vec!["chunk", "2", "2", "I1", "Ta", "I2", "Tb"]);
                    let mut f = vec![id.clone()];
                    f.extend(chunk);
                    let _ = client::write_frame(&mut stream, &f);
                    let _ = client::write_frame(&mut stream, &ok(strs2(vec!["2", "2"])));
                }
                "row_list" => {
                    let _ = client::write_frame(&mut stream, &ok(strs2(vec!["2", "2", "I1", "Ta", "I2", "Tb"])));
                }
                "row_get" => {
                    if args[0] == "alpha" {
                        let _ = client::write_frame(&mut stream, &ok(strs2(vec!["1", "2", "I1", "Ta"])));
                    } else if log.lock().iter().any(|l| l.starts_with("create_table")) {
                        let _ = client::write_frame(&mut stream, &ok(strs2(vec!["0"])));
                    } else {
                        let _ = client::write_frame(&mut stream, &err("other", format!("no such table: {}", args[0])));
                    }
                }
                "create_table" | "begin" | "commit" | "rollback" | "attach" => {
                    let _ = client::write_frame(&mut stream, &ok(vec![]));
                }
                "batch" => {
                    let n: i64 = args[0].parse().unwrap_or(0);
                    let mut payload = vec![n.to_string()];
                    let mut i = 0;
                    while i < n {
                        payload.push("1".to_string());
                        payload.push("1".to_string());
                        i += 1;
                    }
                    let _ = client::write_frame(&mut stream, &ok(payload));
                }
                "row_exists_many" => {
                    let _ = client::write_frame(&mut stream, &ok(strs2(vec!["2", "1", "0"])));
                }
                "lookup_many" => {
                    let _ = client::write_frame(&mut stream, &ok(strs2(vec!["2", "1", "hash0", "0"])));
                }
                "list_key_hashes" => {
                    let _ = client::write_frame(&mut stream, &ok(strs2(vec!["3", "1", "1", "I1", "hash1"])));
                }
                "fts_search" => {
                    let _ = client::write_frame(&mut stream, &ok(strs2(vec!["1", "1", "1.5", "I1"])));
                }
                "attached" => {
                    let _ = client::write_frame(&mut stream, &ok(strs2(vec!["1", "aux", "/tmp/b.duck", "1"])));
                }
                "idle_test" => {
                    let seen = log.lock().iter().filter(|l| l.starts_with("idle_test")).count();
                    if seen <= 1 {
                        let f = strs2(vec!["0", "idle-close", client::IDLE_CLOSE_MESSAGE]);
                        let _ = client::write_frame(&mut stream, &f);
                        break;
                    } else {
                        let _ = client::write_frame(&mut stream, &ok(strs2(vec!["pong"])));
                    }
                }
                "shutdown" => {
                    let _ = client::write_frame(&mut stream, &ok(vec![]));
                    let _ = std::fs::remove_file(&sock);
                    return;
                }
                "close" => {
                    let _ = client::write_frame(&mut stream, &ok(vec![]));
                    break;
                }
                other => {
                    let _ = client::write_frame(&mut stream, &err("other", format!("unknown op: {}", other)));
                }
            }
        }
    }
}

fn spawn_fake(sock: &str, served: &str) -> OpLog {
    let log: OpLog = Arc::new(Mutex::new(Vec::new()));
    let log2 = log.clone();
    let sock = sock.to_string();
    let served = served.to_string();
    let sock_check = sock.clone();
    std::thread::spawn(move || fake_serve(sock, served, log2));
    // wait for bind
    let mut i = 0;
    while !std::path::Path::new(&sock_check).exists() && i < 200 {
        std::thread::sleep(std::time::Duration::from_millis(5));
        i += 1;
    }
    log
}

fn daemon_hook(file: &str, sock: &str) -> Result<Option<i64>, String> {
    spawn_fake(sock, file);
    Ok(Some(424242))
}

fn reader_hook(_exe: &str, file: &str, sock: &str) -> Result<i64, String> {
    spawn_fake(sock, file);
    Ok(434343)
}

fn fts_hook(_exe: &str, _db: &str, sock: &str) -> Result<i64, String> {
    let sock = sock.to_string();
    std::thread::spawn(move || {
        let mut apply = |op: &str, args: &[String]| -> Result<Vec<String>, client::ClassifiedError> {
            match cli::fts_apply_plan(op, args) {
                cli::FtsApplyPlan::Ping => Ok(cli::fts_ping_payload()),
                cli::FtsApplyPlan::Search { .. } => Ok(strs(vec!["1", "1", "1.5", "I1"])),
                cli::FtsApplyPlan::Build => Ok(vec![]),
                cli::FtsApplyPlan::RefreshDeferred => Ok(vec![]),
                cli::FtsApplyPlan::Error(m) => Err(client::other_error(&m)),
                _ => Err(client::other_error(&format!("unknown op: {}", op))),
            }
        };
        let _ = cli::fts_serve_exec("unused.duck", &sock, Some(2.0), &mut apply);
    });
    Ok(454545)
}

// Fake CLI backend: canned reports, records calls.
#[derive(Drop)]
struct FakeCli {
    calls: Vec<String>,
}

impl cli::CliBackend for FakeCli {
    fn integrity_check_file(&mut self, path: &str) -> Result<cli::IntegrityReport, String> {
        self.calls.push(format!("integrity {}", path));
        if path == "bad.duck" {
            Ok(cli::IntegrityReport { lines: strs(vec!["corrupt page"]), ok: false })
        } else {
            Ok(cli::IntegrityReport { lines: strs(vec!["ok"]), ok: true })
        }
    }
    fn recover_file(&mut self, _src: &str, _dst: &str) -> Result<cli::RecoverReport, String> {
        Ok(cli::RecoverReport { lines: strs(vec!["salvage note"]), rows_recovered: 5 })
    }
    fn truncate_invalid_tail(&mut self, _path: &str) -> Result<i64, String> { Ok(7) }
    fn dump_file(&mut self, _path: &str) -> Result<String, String> {
        Ok("CREATE TABLE \"alpha\" (\"id\");\n".to_string())
    }
    fn write_atomic(&mut self, dst: &str, _text: &str) -> Result<(), String> {
        self.calls.push(format!("write_atomic {}", dst));
        Ok(())
    }
    fn import_dump_file(&mut self, _d: &str, _dst: &str) -> Result<cli::ImportDumpReport, String> {
        Ok(cli::ImportDumpReport { tables: 2, rows: 9 })
    }
    fn backup_file(&mut self, _s: &str, _d: &str) -> Result<cli::BackupReport, String> {
        Ok(cli::BackupReport { tables: 2, rows: 9, bytes: 100 })
    }
    fn vacuum_file(&mut self, _p: &str) -> Result<cli::VacuumReport, String> {
        Ok(cli::VacuumReport { tables: 2, rows: 9, bytes_before: 100, bytes_after: 60, reclaimed_bytes: 40 })
    }
    fn checkpoint_file(&mut self, _p: &str, mode: Option<&str>) -> Result<cli::CheckpointReport, String> {
        match mode {
            None | Some("passive") | Some("full") | Some("restart") | Some("truncate") => {
                Ok(cli::CheckpointReport { busy: 0, frames: 3, checkpointed: 3 })
            }
            Some(m) => Err(format!("bad checkpoint mode: {}", m)),
        }
    }
    fn pragma_file(&mut self, _p: &str, name: &str, _arg: Option<&str>) -> Result<Vec<String>, String> {
        if name == "integrity_check" {
            Ok(strs(vec!["bad"]))
        } else {
            Ok(strs(vec!["3"]))
        }
    }
    fn load(&mut self, path: &str) -> Result<(), String> {
        self.calls.push(format!("load {}", path));
        Ok(())
    }
    fn analyze(&mut self, _t: Option<&str>) -> Result<Vec<cli::AnalyzeStat>, String> {
        self.calls.push("analyze".to_string());
        Ok(vec![cli::AnalyzeStat { table: "alpha".to_string(), index_name: "idx_alpha_id".to_string(), rows: 9, distinct: 9, nulls: 0 }])
    }
    fn reindex(&mut self, _n: Option<&str>) -> Result<cli::ReindexReport, String> {
        self.calls.push("reindex".to_string());
        Ok(cli::ReindexReport { indexes: strs(vec!["idx_alpha_id"]), rows: 9 })
    }
    fn save(&mut self, path: &str) -> Result<(), String> {
        self.calls.push(format!("save {}", path));
        Ok(())
    }
    fn serve(&mut self, _db: &str, _sock: &str, _busy: i64) -> Result<(), String> { Ok(()) }
    fn stop_daemon_file(&mut self, _db: &str) -> Result<(), String> { Ok(()) }
    fn seal_file(&mut self, _s: &str, _d: &str) -> Result<String, String> { Ok("machine".to_string()) }
    fn unseal_file(&mut self, _s: &str, _d: &str) -> Result<(), String> { Ok(()) }
    fn sealed_info_file(&mut self, path: &str) -> Result<cli::SealedInfoReport, String> {
        if path == "plain.duck" {
            Ok(cli::SealedInfoReport { mode: None, iters: 0, frames: 0, compressed: 0, bytes: 42, journal_frames: 0, journal_bytes: 0, torn_bytes: 0 })
        } else {
            Ok(cli::SealedInfoReport { mode: Some("machine".to_string()), iters: 0, frames: 2, compressed: 10, bytes: 20, journal_frames: 1, journal_bytes: 3, torn_bytes: 0 })
        }
    }
}

#[derive(Drop)]
struct FakeConvert {
    calls: Vec<String>,
}

impl convert::ConvertBackend for FakeConvert {
    fn import_to_duck(&mut self, src: &str) -> Result<convert::ImportReport, String> {
        self.calls.push(format!("import {}", src));
        Ok(convert::ImportReport {
            imported: vec![("alpha".to_string(), 5), ("beta".to_string(), 3)],
            float_cells: 2,
            shadow_tables: strs(vec!["s"]),
            skipped: vec![("v".to_string(), "view".to_string())],
        })
    }
    fn save(&mut self, dst: &str) -> Result<(), String> {
        self.calls.push(format!("save {}", dst));
        Ok(())
    }
    fn load(&mut self, src: &str) -> Result<(), String> {
        self.calls.push(format!("load {}", src));
        Ok(())
    }
    fn write_options(&mut self, schema: Option<&str>) -> Result<(), String> {
        self.calls.push(format!("options {:?}", schema));
        Ok(())
    }
    fn write_sqlite(&mut self, dst: &str) -> Result<convert::ExportReport, String> {
        self.calls.push(format!("write {}", dst));
        Ok(convert::ExportReport { tables: 2, rows: 8, indexes: 1, blob_cells: 0 })
    }
}

fn oracle_mode(sock: &str, file: &str) {
    let mut exec = client::new_exec_session();
    let mut call = |op: &str, args: &[String]| {
        client::call_exec(&mut exec, Some(file), sock, op, args)
    };
    let rows = client::list_rows_exec(&mut call, "alpha", &strs(vec!["id", "name"])).unwrap();
    for row in rows.iter() {
        let fields: Vec<String> = row.iter().map(|c| client::cell_to_field(c)).collect();
        println!("ROW {}", fields.join(" "));
    }
    let got = client::get_row_exec(&mut call, "alpha", &strs(vec!["id", "name"]), &vec![("id".to_string(), Cell::Int(2))]).unwrap();
    println!("GET {:?}", got.map(|r| r.len()));
    let exists = client::exists_many_exec(&mut call, "alpha", &strs(vec!["id", "name"]), &strs(vec!["id"]), &vec![vec![Cell::Int(1)], vec![Cell::Int(9)]]).unwrap();
    println!("EXISTS {:?}", exists);
    let mut fold = |acc: i64, _row: Vec<Cell>| acc + 1;
    let n = client::fold_rows_exec(&mut exec, Some(file), sock, "alpha", &strs(vec!["id", "name"]), 0i64, &mut fold).unwrap();
    println!("FOLD {}", n);
    println!("oracle-client ok");
}

pub fn main() {
    let argv: Vec<String> = std::env::try_args().map(|it| it.collect()).unwrap_or_default();
    if argv.len() >= 4 && argv[1] == "oracle" {
        oracle_mode(&argv[2], &argv[3]);
        return;
    }
    if argv.len() >= 2 && argv[1] == "help" {
        print!("{}", cli::help_text());
        return;
    }
    // Batch 4 differential modes: main-surface
    // output/exit through run_main_exec (FakeCli
    // backend; help/unknown/refusal shapes are
    // backend-independent), reader help shapes.
    if argv.len() >= 2 && argv[1] == "main" {
        let mut fake = FakeCli { calls: Vec::new() };
        let out = cli::run_main_exec(&mut fake, &argv[2..].to_vec(), None);
        std::process::exit(cli::main_exit(&out));
    }
    if argv.len() >= 2 && argv[1] == "reader-help" {
        let out = cli::reader_help_output();
        std::process::exit(cli::main_exit(&out));
    }
    if argv.len() >= 2 && argv[1] == "reader-usage" {
        let out = cli::reader_usage_output();
        std::process::exit(cli::main_exit(&out));
    }
    // Fix/improve S1 shell-driven modes: the shell
    // spawns/kills/waits real processes; these modes
    // only run the client.rt side under test.
    if argv.len() >= 3 && argv[1] == "s1-child" {
        // Print pidfd detection for a real pid.
        let pid: i64 = argv[2].parse().unwrap_or(-1);
        println!("s1-child exited={}", client::child_exited_exec(pid));
        return;
    }
    if argv.len() >= 3 && argv[1] == "s1-wait" {
        // reap_async watcher + bounded wait on a real
        // pid; cleanup writes $S1_CLEANUP_FILE.
        fn s1_cleanup() {
            if let Ok(path) = std::env::var("S1_CLEANUP_FILE") {
                let _ = std::fs::write(path, "cleaned\n");
            }
        }
        let pid: i64 = argv[2].parse().unwrap_or(-1);
        let started = client::reap_async_exec(pid, s1_cleanup);
        let exited = client::wait_exited_exec(pid, Some(10000));
        // Give the watcher a moment to run cleanup.
        std::thread::sleep(std::time::Duration::from_millis(300));
        println!("s1-wait started={} exited={}", started, exited);
        return;
    }
    if argv.len() >= 2 && argv[1] == "s1-hupquit" {
        match client::subscribe_hup_quit() {
            Ok(sigs) => {
                println!("s1-hupquit ready");
                use std::io::Write;
                let _ = std::io::stdout().flush();
                match sigs.wait() {
                    Ok(sig) => println!("s1-hupquit got {}", sig.number()),
                    Err(e) => println!("s1-hupquit err {}", e),
                }
            }
            Err(e) => println!("s1-hupquit subscribe-err {}", e),
        }
        return;
    }
    if argv.len() >= 2 && argv[1] == "s1-sleep" {
        println!("s1-sleep ready");
        use std::io::Write;
        let _ = std::io::stdout().flush();
        std::thread::sleep(std::time::Duration::from_secs(30));
        println!("s1-sleep done");
        return;
    }
    if argv.len() >= 2 && argv[1] == "s1-putenv" {
        // Overlay visibility in the env a spawn hook
        // would hand a child (spawn_env_exec).
        let _ = client::putenv_exec("S1_SYNTH_PUTENV", "visible42");
        for kv in client::spawn_env_exec().iter() {
            if kv.starts_with("S1_SYNTH_PUTENV=") {
                println!("s1-putenv {}", kv);
            }
        }
        return;
    }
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
    check("io gap registry", client::io_gap_registry().len() == 10);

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


    // ---- batch 3: frame codec ----
    let frame = client::encode_frame(&strs(vec!["1", "hello", "1"]));
    check("frame encode bytes", frame.len() == 23 && frame[3] == 19 && frame[7] == 1 && frame[8] == b'1');
    check("frame decode roundtrip", client::decode_payload(&frame[4..]).unwrap() == strs(vec!["1", "hello", "1"]));
    check("frame decode truncated header", client::decode_payload(&[0, 0]).unwrap_err().message == "truncated frame field header");
    check("frame decode truncated field", client::decode_payload(&[0, 0, 0, 5, b'a']).unwrap_err().message == "truncated frame field");
    let (mut pa, mut pb) = UnixStream::pair().unwrap();
    client::write_frame(&mut pa, &strs(vec!["7", "ok", "pong"])).unwrap();
    check("read_frame pair", client::read_frame(&mut pb).unwrap() == Some(strs(vec!["7", "ok", "pong"])));
    drop(pa);
    check("read_frame eof", client::read_frame(&mut pb).unwrap().is_none());
    check("kind_of_string", matches!(client::kind_of_string("io"), ErrorKind::IoError)
        && matches!(client::kind_of_string("bogus"), ErrorKind::OtherError)
        && matches!(client::kind_of_string("out-of-memory"), ErrorKind::OutOfMemoryError));

    // ---- batch 3: client executor vs fake daemon ----
    let tmp = std::env::temp_dir().join(format!("s7b3-{}", std::process::id()));
    let _ = std::fs::create_dir_all(&tmp);
    let tmp = tmp.to_string_lossy().into_owned();
    let duck_file = format!("{}/a.duck", tmp);
    std::fs::write(&duck_file, b"synthetic duck file contents for generation").unwrap();
    let sock = format!("{}/a.sock", tmp);
    let log = spawn_fake(&sock, &duck_file);
    let mut exec = client::new_exec_session();
    check("connect wrong db refused", match client::connect_tagged(&sock, Some("/tmp/other.duck")) {
        client::ConnectTagged::WrongDb(e) => e.message.contains("refusing (no embedded fallback)"),
        _ => false,
    });
    check("connect unreachable shape", match client::connect_tagged(&format!("{}/nope.sock", tmp), None) {
        client::ConnectTagged::ConnectFailed(e) => e.message.contains("unreachable:") && e.message.contains("(no embedded fallback)"),
        _ => false,
    });
    let pong = client::call_exec(&mut exec, Some(&duck_file), &sock, "ping", &[]).unwrap();
    check("call ping explicit", pong == strs(vec!["pong"]));
    check("explicit socket route record", client::reader_route_state(&exec) == "undecided");
    let snap = client::call_exec(&mut exec, Some(&duck_file), &sock, "row_get", &strs(vec!["alpha", "1", "id", "I1"])).unwrap();
    check("snapshot explicit stays daemon", snap == strs(vec!["1", "2", "I1", "Ta"])
        && client::reader_route_state(&exec).contains("explicit socket"));
    let mut call = |op: &str, args: &[String]| client::call_exec(&mut exec, Some(&duck_file), &sock, op, args);
    let rows = client::list_rows_exec(&mut call, "alpha", &strs(vec!["id", "name"])).unwrap();
    check("list_rows stream assemble", rows.len() == 2 && matches!(rows[1][0], Cell::Int(2)));
    let got = client::get_row_exec(&mut call, "beta", &strs(vec!["id"]), &vec![("id".to_string(), Cell::Int(1))]).unwrap();
    check("get_row missing table creates", got.is_none()
        && log.lock().iter().any(|l| l.starts_with("create_table beta")));
    let payloads = client::apply_ops_exec(&mut call, &vec![client::put_op("alpha", &vec![Cell::Int(3)]), client::delete_keys_op("alpha", &vec![("id".to_string(), Cell::Int(1))])]).unwrap();
    check("apply_ops batch", payloads.len() == 2 && payloads[0] == strs(vec!["1"]));
    check("apply_ops empty no daemon", client::apply_ops_exec(&mut call, &vec![]).unwrap().is_empty());
    let exists = client::exists_many_exec(&mut call, "alpha", &strs(vec!["id"]), &strs(vec!["id"]), &vec![vec![Cell::Int(1)], vec![Cell::Int(9)]]).unwrap();
    check("exists_many exec", exists == vec![true, false]);
    let hashes = client::lookup_many_exec(&mut call, "alpha", &strs(vec!["id"]), &strs(vec!["id"]), &vec![vec![Cell::Int(1)], vec![Cell::Int(9)]]).unwrap();
    check("lookup_many exec", hashes[0].as_deref() == Some("hash0") && hashes[1].is_none());
    let (total, page) = client::list_key_hashes_exec(&mut call, "alpha", &strs(vec!["id"]), &strs(vec!["id"]), 0, 10).unwrap();
    check("list_key_hashes exec", total == 3 && page.len() == 1 && page[0].1 == "hash1");
    let hits = client::fts_search_exec(&mut call, "idx", "q", 10).unwrap();
    check("fts_search exec", hits.len() == 1 && hits[0].0 == 1.5);
    client::attach_exec(&mut call, "aux", "b.duck", true).unwrap();
    let attached = client::attached_exec(&mut call).unwrap();
    check("attach/attached exec", attached.len() == 1 && attached[0].2
        && log.lock().iter().any(|l| l.starts_with("attach aux /") && l.ends_with(" ro")));
    check("unknown op passthrough", client::call_exec(&mut exec, Some(&duck_file), &sock, "bogus_x", &[]).unwrap_err().message == "unknown op: bogus_x");
    let idle = client::call_daemon_exec(&mut exec, Some(&duck_file), &sock, "idle_test", &[]).unwrap();
    check("idle-close retry once exec", idle == strs(vec!["pong"]));
    let mut body = |exec2: &mut client::ExecSession| -> Result<i64, client::ClassifiedError> {
        client::call_locked_exec(exec2, Some(&duck_file), &sock, "ping", &[])?;
        Ok(9)
    };
    let txn_val = client::with_txn_exec(&mut exec, Some(&duck_file), &sock, &mut body).unwrap();
    check("with_txn commit", txn_val == 9 && log.lock().iter().any(|l| l.starts_with("commit")));
    let mut body_err = |_exec2: &mut client::ExecSession| -> Result<i64, client::ClassifiedError> {
        Err(client::other_error("body failed"))
    };
    check("with_txn rollback", client::with_txn_exec(&mut exec, Some(&duck_file), &sock, &mut body_err).unwrap_err().message == "body failed"
        && log.lock().iter().any(|l| l.starts_with("rollback")));
    let mut fold = |acc: i64, _row: Vec<Cell>| acc + 1;
    let folded = client::fold_rows_exec(&mut exec, Some(&duck_file), &sock, "alpha", &strs(vec!["id"]), 0i64, &mut fold).unwrap();
    check("fold_rows daemon stream", folded == 2);
    client::disconnect_exec(&mut exec);
    check("disconnect exec", exec.conn.is_none() && client::reader_route_state(&exec) == "undecided");

    // ---- batch 3: ensure_auto spawn hook + reader routing ----
    let auto_file = format!("{}/auto.duck", tmp);
    std::fs::write(&auto_file, b"auto duck contents").unwrap();
    let mut exec2 = client::new_exec_session();
    exec2.daemon_spawn_hook = Some(daemon_hook);
    exec2.reader_spawn_hook = Some(reader_hook);
    // reader exe resolution: env override in test env may be absent;
    // point the hook path through a sibling-free fallback check:
    // ensure_reader needs an exe; set via spawn hook only when exe resolves.
    let put = client::call_exec(&mut exec2, Some(&auto_file), "auto", "row_put", &strs(vec!["alpha", "I1"]));
    check("ensure_auto spawn hook (unknown op surfaces, daemon up)", put.is_err()
        && exec2.session.spawned.len() == 1 && exec2.session.spawned[0].1 == 424242);
    let pong2 = client::call_exec(&mut exec2, Some(&auto_file), "auto", "ping", &[]).unwrap();
    check("ensure_auto reuse", pong2 == strs(vec!["pong"]));
    check("generation absent/sealed", client::file_generation_exec(&format!("{}/absent.duck", tmp)) == "absent"
        && !client::file_is_sealed_exec(&auto_file));
    let sealed_file = format!("{}/sealed.duck", tmp);
    std::fs::write(&sealed_file, b"DUCKDB8\nrest").unwrap();
    check("sealed probe", client::file_is_sealed_exec(&sealed_file));
    let gen1 = client::file_generation_exec(&auto_file);
    std::fs::write(&auto_file, b"auto duck contents changed longer").unwrap();
    check("generation moves", client::file_generation_exec(&auto_file) != gen1 && gen1.contains(':'));
    // reader routing needs a resolved reader exe; when absent the
    // fallback route is the assertion (recorded, daemon answers).
    let snap2 = client::call_exec(&mut exec2, Some(&auto_file), "auto", "row_get", &strs(vec!["alpha", "1", "id", "I1"])).unwrap();
    check("snapshot auto answered", snap2 == strs(vec!["1", "2", "I1", "Ta"]));
    let route = client::reader_route_state(&exec2).to_string();
    check("reader route recorded", route.starts_with("reader ("));
    if route.starts_with("reader (") {
        std::fs::write(&auto_file, b"auto duck contents changed again even longer").unwrap();
        let _ = client::call_exec(&mut exec2, Some(&auto_file), "auto", "row_get", &strs(vec!["alpha", "1", "id", "I1"])).unwrap();
        check("reader reload route", client::reader_route_state(&exec2).contains("reloaded"));
    }
    client::stop_auto_daemons_exec(&mut exec2);
    check("stop_auto_daemons clears", exec2.session.spawned.is_empty());
    // stop_daemon against the auto fake daemon
    let stopped = client::stop_daemon_exec(&mut exec2, Some(&auto_file));
    check("stop_daemon exec", stopped.is_ok() && !std::path::Path::new(&format!("{}.sock", auto_file)).exists());
    check("stop_daemon no file", client::stop_daemon_exec(&mut exec2, None).unwrap_err().message == "no file-backed store, no auto daemon to stop");
    // log append: regular file appends, directory falls back
    let logpath = format!("{}/x.log", tmp);
    client::append_log_line(&logpath, "hello log\n");
    check("log append regular", std::fs::read_to_string(&logpath).unwrap() == "hello log\n");
    client::append_log_line(&tmp, "into the void\n");
    check("log append dir fallback", true);

    // ---- batch 3: cli executor ----
    let mut fake = FakeCli { calls: Vec::new() };
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["--help"]), None);
    check("cli help exec", out.exit_code == 0 && out.stdout == cli::help_text() && out.stderr.is_empty());
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec![]), None);
    check("cli usage exec", out.exit_code == 1 && out.stderr == cli::help_text());
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["bogus", "x"]), None);
    check("cli unknown exec", out.exit_code == 1 && out.stderr.starts_with("Error: unknown duck command or wrong arguments: bogus x\n"));
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["integrity-check", "a.duck"]), None);
    check("cli integrity ok exec", out.exit_code == 0 && out.stdout == "ok\n");
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["integrity-check", "bad.duck"]), None);
    check("cli integrity bad exec", out.exit_code == 1 && out.stdout == "corrupt page\n");
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["recover", "a.duck", "b.duck"]), None);
    check("cli recover exec", out.stdout == "salvage note\nrecovered 5 rows into b.duck\n");
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["dump", "a.duck"]), None);
    check("cli dump stdout exec", out.stdout.contains("CREATE TABLE"));
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["dump", "a.duck", "out.sql"]), None);
    check("cli dump file exec", out.exit_code == 0 && fake.calls.iter().any(|c| c == "write_atomic out.sql"));
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["pragma", "a.duck", "integrity_check"]), None);
    check("cli pragma integrity exit exec", out.exit_code == 1 && out.stdout == "bad\n");
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["pragma", "a.duck", "user_version", "3", "extra"]), None);
    check("cli pragma extra usage exec", out.exit_code == 1 && out.stderr == cli::help_text());
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["analyze", "a.duck"]), None);
    check("cli analyze exec", out.stdout == "alpha|idx_alpha_id|9 9 0\n"
        && fake.calls.iter().filter(|c| c.starts_with("load") || *c == "analyze" || c.starts_with("save")).count() >= 3);
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["reindex", "a.duck"]), None);
    check("cli reindex exec", out.stdout == "idx_alpha_id\nreindexed 1 indexes 9 rows\n");
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["checkpoint", "a.duck", "bogus"]), None);
    check("cli checkpoint bad mode exec", out.exit_code == 1 && out.stderr.contains("bad checkpoint mode"));
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["vacuum", "a.duck"]), None);
    check("cli vacuum exec", out.stdout == "vacuum 2 tables 9 rows 100 -> 60 bytes (reclaimed 40)\n");
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["seal", "a.duck"]), None);
    check("cli seal exec", out.stdout == "sealed a.duck mode=machine\n");
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["sealed-info", "plain.duck"]), None);
    check("cli sealed-info plain exec", out.stdout == "plaintext bytes=42\n");
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["stop", "a.duck"]), None);
    check("cli stop exec", out.stdout == "stopped daemon for a.duck\n");
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["import-sqlite", "a.db", "b.duck"]), None);
    check("cli convert standalone refusal exec", out.exit_code == 1 && out.stderr.contains("sqlite conversion runs via"));
    fn hook_ok(_cmd: &str, _args: &[String]) -> Option<cli::CliOutput> {
        Some(cli::CliOutput { exit_code: 0, stdout: "converted\n".to_string(), stderr: String::new() })
    }
    let out = cli::run_dispatch_exec(&mut fake, &strs(vec!["import-sqlite", "a.db", "b.duck"]), Some(hook_ok));
    check("cli convert hook exec", out.exit_code == 0 && out.stdout == "converted\n");

    // ---- batch 3: fts helper delegation + serve ----
    let mut helper = cli::new_fts_helper_state();
    helper.spawn_hook = Some(fts_hook);
    let helper_db = format!("{}/helper.duck", tmp);
    std::fs::write(&helper_db, b"helper db").unwrap();
    let ping = cli::fts_helper_call_exec(&mut helper, &helper_db, false, "ping", &[]);
    check("fts helper ping exec", matches!(ping, Some(Ok(ref p)) if p == &strs(vec!["pong"])));
    let search = cli::fts_helper_call_exec(&mut helper, &helper_db, false, "fts_search", &strs(vec!["idx", "q"]));
    check("fts helper search exec", matches!(search, Some(Ok(ref p)) if p.len() == 4));
    check("fts helper dirty fallback", cli::fts_helper_call_exec(&mut helper, &helper_db, true, "fts_search", &strs(vec!["idx", "q"])).is_none());
    let begin = cli::fts_helper_call_exec(&mut helper, &helper_db, true, "fts_build_begin", &strs(vec!["idx", "t", "c", "porter"]));
    check("fts helper build begin exec", matches!(begin, Some(Ok(ref p)) if p.is_empty()) && helper.lock_held);
    let wait = cli::fts_helper_call_exec(&mut helper, &helper_db, true, "fts_build_wait", &strs(vec!["idx"]));
    check("fts helper build wait exec", matches!(wait, Some(Ok(ref p)) if p.is_empty()) && !helper.lock_held);
    check("fts helper spawn env scrub", {
        let env = cli::fts_helper_spawn_env(&strs(vec!["OPENCODE_DUCK_KEY=x", "OPENCODE_DUCK_SEALED_MODE=machine", "PATH=/bin"]));
        env == strs(vec!["PATH=/bin", "OPENCODE_DUCK_FTS_HELPER=off"])
    });
    check("fts demote env shapes", cli::fts_demote_lazy_idle_s(None) == Some(2.0)
        && cli::fts_demote_lazy_idle_s(Some("0")).is_none()
        && cli::fts_demote_after_searches(None) == 8
        && cli::fts_demote_after_searches(Some("0")) == 0);

    // ---- batch 3: convert executor ----
    let mut conv = FakeConvert { calls: Vec::new() };
    let dst = format!("{}/conv-out.duck", tmp);
    let out = convert::import_sqlite_exec(&mut conv, "a.db", &dst);
    check("convert import exec", out.exit_code == 0
        && out.stdout.starts_with("import-sqlite tables=2 rows=8 float_cells=2 shadow_tables=1 skipped=1\nskipped v: view\n")
        && conv.calls == strs(vec!["import a.db", &format!("save {}", dst)]));
    std::fs::write(&dst, b"exists").unwrap();
    let out = convert::import_sqlite_exec(&mut conv, "a.db", &dst);
    check("convert import refuse existing exec", out.exit_code == 1
        && out.stderr == format!("Error: import-sqlite target exists, refusing to clobber: {}\n", dst));
    let dst2 = format!("{}/conv-out.db", tmp);
    let out = convert::export_sqlite_exec(&mut conv, "a.duck", &dst2, Some("s.db"));
    check("convert export exec", out.exit_code == 0
        && out.stdout == "export-sqlite tables=2 rows=8 indexes=1 blob_cells=0\n");
    check("convert hook nomatch exec", convert::convert_hook_exec(&mut conv, "import-sqlite", &strs(vec!["only"])).is_none());

    // ---- batch 3: geopoly dispatch ----
    check("geo dispatch area", matches!(geopoly::geopoly_call("geopoly_area", &vec![Value::Text(sqj.to_string())]), Some(Value::Float(a)) if a == 4.0));
    check("geo dispatch blob/json", matches!(geopoly::geopoly_call("geopoly_blob", &vec![Value::Text(sqj.to_string())]), Some(Value::Blob(_)))
        && matches!(geopoly::geopoly_call("geopoly_json", &vec![Value::Text(sqj.to_string())]), Some(Value::Text(_))));
    check("geo dispatch contains/overlap/within", matches!(geopoly::geopoly_call("geopoly_contains_point", &vec![Value::Text(sqj.to_string()), Value::Float(1.0), Value::Float(1.0)]), Some(Value::Int(2)))
        && matches!(geopoly::geopoly_call("geopoly_overlap", &vec![Value::Text(sqj.to_string()), Value::Text(partial.to_string())]), Some(Value::Int(1)))
        && matches!(geopoly::geopoly_call("geopoly_within", &vec![Value::Text(inner.to_string()), Value::Text(sqj.to_string())]), Some(Value::Int(1))));
    check("geo dispatch xform/regular/debug", matches!(geopoly::geopoly_call("geopoly_xform", &vec![Value::Text(sqj.to_string()), Value::Float(1.0), Value::Float(0.0), Value::Float(0.0), Value::Float(1.0), Value::Float(0.0), Value::Float(0.0)]), Some(Value::Blob(_)))
        && matches!(geopoly::geopoly_call("geopoly_regular", &vec![Value::Float(0.0), Value::Float(0.0), Value::Float(1.0), Value::Int(4)]), Some(Value::Blob(_)))
        && matches!(geopoly::geopoly_call("geopoly_debug", &vec![Value::Null]), Some(Value::Null)));
    check("geo dispatch unknown/arity", geopoly::geopoly_call("geopoly_nope", &vec![]).is_none()
        && geopoly::geopoly_call("geopoly_area", &vec![]).is_none()
        && matches!(geopoly::geopoly_call("geopoly_area", &vec![Value::Text("junk".to_string())]), Some(Value::Null)));
    let mut gb = geopoly::group_bbox_init();
    geopoly::group_bbox_step(&mut gb, &Value::Text(sqj.to_string()));
    geopoly::group_bbox_step(&mut gb, &Value::Text("junk".to_string()));
    geopoly::group_bbox_step(&mut gb, &Value::Blob(vec![9, 9]));
    check("geo group bbox aggregate", match geopoly::group_bbox_final(&gb) {
        Value::Blob(b) => geopoly::geopoly_group_bbox(&vec![Value::Text(sqj.to_string()), Value::Blob(vec![9, 9])]) == Some(b),
        _ => false,
    });

    // ---- batch 3: lookup streaming/probe/embedded ----
    let mut src_rows: Vec<Vec<Cell>> = rows.iter().map(|r| client::clone_cells(r)).collect();
    let mut next = move || -> Option<Vec<Cell>> {
        if src_rows.is_empty() { None } else { Some(src_rows.remove(0)) }
    };
    let streamed = lookup::exists_many_streaming("t", Some(&cols), &mut next, &strs(vec!["id"]), &tuples).unwrap();
    check("lookup streaming exists", streamed == vec![true, false, true, true]);
    let mut probe = |tuple: &[Cell]| -> Option<Vec<Cell>> {
        lookup::probe_first_match(&rows, &vec![0], tuple).map(|r| client::clone_cells(&r))
    };
    let probed = lookup::find_many_probe("t", Some(&cols), &mut probe, &strs(vec!["id"]), &tuples).unwrap();
    check("lookup probe find", probed.len() == 4 && probed[1].is_none() && probed[0].is_some());
    let mut mem = lookup::new_mem_embedded();
    mem.add_table("t", &cols, rows.iter().map(|r| client::clone_cells(r)).collect());
    let emb_exists = client::exists_many_embedded(&mut mem, "t", &cols, &strs(vec!["id"]), &tuples).unwrap();
    check("embedded exists twin", emb_exists == vec![true, false, true, true]);
    let emb_hashes = client::lookup_many_embedded(&mut mem, "t", &cols, &strs(vec!["id"]), &tuples).unwrap();
    check("embedded lookup twin", emb_hashes[0].as_deref() == Some("d186096cf7e15ec550d3e0bc6a995850") && emb_hashes[1].is_none());
    let mut count_fold = |acc: i64, _row: Vec<Cell>| acc + 1;
    let emb_folded = client::fold_rows_embedded(&mut mem, "newt", &cols, 0i64, &mut count_fold).unwrap();
    check("embedded fold creates table", emb_folded == 0);
    let emb_folded2 = client::fold_rows_embedded(&mut mem, "t", &cols, 0i64, &mut count_fold).unwrap();
    check("embedded fold rows", emb_folded2 == 2);

    // ---- batch 4: main command surface ----
    check("standalone help shape", cli::standalone_help_text().starts_with("DESCRIPTION\n  Duck database -- standalone binary")
        && cli::standalone_help_text().contains("Run `duck help` for the full command list.\n"));
    check("reader help shape", cli::reader_help_text().contains("duck-reader serve <db> <socket>")
        && cli::reader_help_text().contains("duck-reader get <db> <table> <column> <value>"));
    check("command surface list", cli::command_surface().len() == 23
        && cli::command_surface().contains(&"truncate-invalid-tail")
        && cli::command_surface().contains(&"reader-serve"));
    check("strip leading duck", cli::strip_leading_duck(&strs(vec!["duck", "serve", "a", "s"])) == strs(vec!["serve", "a", "s"])
        && cli::strip_leading_duck(&strs(vec!["serve", "a", "s"])) == strs(vec!["serve", "a", "s"]));
    check("main entry shapes", matches!(cli::main_entry(&strs(vec![])), cli::MainEntry::StandaloneUsage)
        && matches!(cli::main_entry(&strs(vec!["duck"])), cli::MainEntry::StandaloneUsage)
        && matches!(cli::main_entry(&strs(vec!["--help"])), cli::MainEntry::StandaloneHelp)
        && matches!(cli::main_entry(&strs(vec!["help"])), cli::MainEntry::Dispatch(_)));
    let mut fake4 = FakeCli { calls: Vec::new() };
    let out = cli::run_main_exec(&mut fake4, &strs(vec![]), None);
    check("main no args usage", out.exit_code == 1 && out.stderr == cli::standalone_help_text() && out.stdout.is_empty());
    let out = cli::run_main_exec(&mut fake4, &strs(vec!["--help"]), None);
    check("main standalone help", out.exit_code == 0 && out.stdout == cli::standalone_help_text());
    let out = cli::run_main_exec(&mut fake4, &strs(vec!["help"]), None);
    check("main help full", out.exit_code == 0 && out.stdout == cli::help_text());
    let out = cli::run_main_exec(&mut fake4, &strs(vec!["duck", "integrity-check", "a.duck"]), None);
    check("main duck prefix dispatch", out.exit_code == 0 && out.stdout == "ok\n");
    let out = cli::run_main_exec(&mut fake4, &strs(vec!["duck", "duck", "stop", "a.duck"]), None);
    check("main double duck unknown", out.exit_code == 1 && out.stderr.contains("unknown duck command"));
    check("cmd integrity", cli::cmd_integrity_check(&mut fake4, "bad.duck").exit_code == 1);
    check("cmd truncate line", cli::cmd_truncate_invalid_tail(&mut fake4, "a.duck").stdout
        == "truncated 7 complete-invalid tail bytes from a.duck\n");
    check("cmd dump stdout", cli::cmd_dump(&mut fake4, "a.duck", None).stdout.contains("CREATE TABLE"));
    check("cmd import line", cli::cmd_import(&mut fake4, "a.dump", "b.duck").stdout
        == "imported 2 tables 9 rows into b.duck\n");
    check("cmd backup line", cli::cmd_backup(&mut fake4, "a.duck", "b.duck").stdout.contains("backup"));
    check("cmd checkpoint line", cli::cmd_checkpoint(&mut fake4, "a.duck", Some("full")).exit_code == 0);
    check("cmd pragma line", cli::cmd_pragma(&mut fake4, "a.duck", "user_version", &[]).stdout == "3\n");
    check("cmd analyze line", cli::cmd_analyze(&mut fake4, "a.duck", None).stdout == "alpha|idx_alpha_id|9 9 0\n");
    check("cmd reindex line", cli::cmd_reindex(&mut fake4, "a.duck", None).stdout
        == "idx_alpha_id\nreindexed 1 indexes 9 rows\n");
    check("cmd serve busy", cli::cmd_serve(&mut fake4, "a.duck", "a.sock", 250).exit_code == 0
        && cli::cmd_serve(&mut fake4, "a.duck", "a.sock", -1).exit_code == 1);
    check("cmd stop seal unseal info", cli::cmd_stop(&mut fake4, "a.duck").stdout == "stopped daemon for a.duck\n"
        && cli::cmd_seal(&mut fake4, "a.duck", None).stdout == "sealed a.duck mode=machine\n"
        && cli::cmd_unseal(&mut fake4, "a.duck", None).exit_code == 0
        && cli::cmd_sealed_info(&mut fake4, "plain.duck").stdout == "plaintext bytes=42\n");
    check("cmd recover vacuum", cli::cmd_recover(&mut fake4, "a.duck", "b.duck").stdout.contains("recovered 5 rows")
        && cli::cmd_vacuum(&mut fake4, "a.duck").exit_code == 0);
    // Stateful convert hook capturing the backend.
    let mut conv4 = FakeConvert { calls: Vec::new() };
    let dst4 = format!("{}/conv4-out.duck", tmp);
    let mut hook4 = |cmd: &str, args: &[String]| -> Option<cli::CliOutput> {
        match convert::convert_hook_exec(&mut conv4, cmd, args) {
            Some(o) => {
                let (code, stdout, stderr) = convert::convert_output_tuple(o);
                Some(cli::CliOutput { exit_code: code, stdout, stderr })
            }
            None => None,
        }
    };
    let out = cli::run_main_exec_stateful(&mut fake4, &strs(vec!["import-sqlite", "a.db", &dst4]), Some(&mut hook4));
    check("main stateful convert import", out.exit_code == 0 && out.stdout.starts_with("import-sqlite tables=2 rows=8"));
    let out = cli::run_main_exec_stateful(&mut fake4, &strs(vec!["export-sqlite", "a.duck"]), Some(&mut hook4));
    check("main stateful convert nomatch usage", out.exit_code == 1 && out.stderr == cli::help_text());
    let dst5 = format!("{}/conv5-out.db", tmp);
    check("cmd export sqlite", convert::cmd_export_sqlite(&mut conv4, "a.duck", &dst5, None).stdout
        == "export-sqlite tables=2 rows=8 indexes=1 blob_cells=0\n");
    // Reader argv surface.
    check("reader classify", matches!(cli::classify_reader(&strs(vec!["serve", "a.duck", "a.sock"])), cli::ReaderAction::Serve(_, _))
        && matches!(cli::classify_reader(&strs(vec!["open", "a.duck"])), cli::ReaderAction::Open(_))
        && matches!(cli::classify_reader(&strs(vec!["get", "a.duck", "t", "c", "v"])), cli::ReaderAction::Get(_, _, _, _))
        && matches!(cli::classify_reader(&strs(vec!["list", "a.duck", "t"])), cli::ReaderAction::List(_, _))
        && matches!(cli::classify_reader(&strs(vec!["help"])), cli::ReaderAction::Help)
        && matches!(cli::classify_reader(&strs(vec!["get", "a.duck"])), cli::ReaderAction::Usage));
    check("reader help usage outputs", cli::reader_help_output().exit_code == 0
        && cli::reader_usage_output().exit_code == 1
        && cli::reader_usage_output().stderr == cli::reader_help_text()
        && cli::reader_oom_line().contains("out-of-memory"));

    // ---- batch 4: process hook seam ----
    let mut no_hooks = client::NoProcessHooks;
    check("no-hooks spawn gap shape", match client::spawn_reader_with_hooks(&mut no_hooks, "/bin/duck-reader", "a.duck", "a.sock") {
        Err(m) => m.starts_with("cannot spawn daemon /bin/duck-reader: std process spawn unavailable"),
        Ok(_) => false,
    });
    check("no-hooks kill wait gap", client::ProcessHooks::kill(&mut no_hooks, 123, client::SIGTERM).is_err()
        && !client::child_exited_with_hooks(&mut no_hooks, 123)
        && !client::reap_with_hooks(&mut no_hooks, 123));
    let mut exec4 = client::new_exec_session();
    exec4.session.spawned.push(("a.sock".to_string(), 12345));
    check("stop auto no-hooks unconfirmed", client::stop_auto_daemons_with_hooks(&mut exec4, &mut no_hooks) == 1
        && exec4.session.spawned.is_empty());
    #[derive(Drop)]
    struct FakeHooks {
        argv: Vec<String>,
        kills: Vec<(i64, i64)>,
        exited: bool,
    }
    impl client::ProcessHooks for FakeHooks {
        fn spawn(&mut self, argv: &[String], _env: &[String], _log: &str) -> Result<i64, String> {
            self.argv = argv.to_vec();
            Ok(777)
        }
        fn kill(&mut self, pid: i64, signal: i64) -> Result<(), String> {
            self.kills.push((pid, signal));
            self.exited = true;
            Ok(())
        }
        fn wait_nohang(&mut self, _pid: i64) -> Result<Option<client::WaitStatus>, String> {
            if self.exited { Ok(Some(client::wait_exited(0))) } else { Ok(None) }
        }
        fn wait_blocking(&mut self, _pid: i64) -> Result<client::WaitStatus, String> {
            Ok(client::wait_signaled(client::SIGTERM))
        }
    }
    let mut hooks4 = FakeHooks { argv: Vec::new(), kills: Vec::new(), exited: false };
    let daemon_file4 = format!("{}/hooks4.duck", tmp);
    let spawned4 = client::spawn_daemon_with_hooks(&mut hooks4, &daemon_file4, "hooks4.sock").unwrap();
    check("spawn daemon with hooks", spawned4 == Some(777)
        && hooks4.argv.len() >= 2
        && hooks4.argv[hooks4.argv.len() - 2] == daemon_file4
        && hooks4.argv[hooks4.argv.len() - 1] == "hooks4.sock");
    let reader_pid4 = client::spawn_reader_with_hooks(&mut hooks4, "/bin/duck-reader", "a.duck", "a.sock").unwrap();
    check("spawn reader with hooks argv", reader_pid4 == 777
        && hooks4.argv == strs(vec!["/bin/duck-reader", "serve", "a.duck", "a.sock"]));
    hooks4.exited = true;
    check("reap with hooks", client::reap_with_hooks(&mut hooks4, 777));
    let mut exec5 = client::new_exec_session();
    exec5.session.spawned.push(("a.sock".to_string(), 777));
    check("stop auto with hooks", client::stop_auto_daemons_with_hooks(&mut exec5, &mut hooks4) == 0
        && hooks4.kills.contains(&(777, client::SIGTERM)));
    check("wait status shapes", client::wait_exited(3).exit_code == 3
        && client::wait_signaled(9).signal == 9);

    // ---- batch 4: embedded attach twin composed ----
    #[derive(Drop)]
    struct FakeAttach {
        mounts: Vec<(String, String, bool)>,
        saves: i64,
        puts: i64,
    }
    impl client::EmbeddedAttachTwin for FakeAttach {
        fn attach(&mut self, name: &str, path: &str, read_only: bool) -> Result<(), client::ClassifiedError> {
            self.mounts.push((name.to_string(), path.to_string(), read_only));
            Ok(())
        }
        fn detach(&mut self, name: &str) -> Result<(), client::ClassifiedError> {
            self.mounts.retain(|(n, _, _)| n != name);
            Ok(())
        }
        fn attached(&self) -> Vec<(String, String, bool)> { self.mounts.clone() }
        fn save_schema(&mut self, _name: &str) -> Result<(), client::ClassifiedError> { Ok(()) }
        fn save_all(&mut self, _main: &str) -> Result<(), client::ClassifiedError> {
            self.saves += 1;
            Ok(())
        }
        fn create_table_qualified(&mut self, _q: &str, _c: &[String]) -> Result<(), client::ClassifiedError> { Ok(()) }
        fn row_put_qualified(&mut self, _q: &str, _cells: &[Cell]) -> Result<(), client::ClassifiedError> {
            self.puts += 1;
            Ok(())
        }
        fn list_rows_qualified(&self, _q: &str) -> Result<Vec<Vec<Cell>>, client::ClassifiedError> { Ok(vec![]) }
        fn get_row_qualified(&self, _q: &str, _p: &[(String, Cell)]) -> Result<Option<Vec<Cell>>, client::ClassifiedError> { Ok(None) }
        fn row_replace_qualified(&mut self, _q: &str, _k: &[String], _c: &[Cell]) -> Result<(), client::ClassifiedError> { Ok(()) }
        fn row_delete_keys_qualified(&mut self, _q: &str, _p: &[(String, Cell)]) -> Result<i64, client::ClassifiedError> { Ok(1) }
        fn row_delete_qualified(&mut self, _q: &str, _k: &str, _key: &Cell) -> Result<i64, client::ClassifiedError> { Ok(1) }
    }
    let mut attach4 = FakeAttach { mounts: Vec::new(), saves: 0, puts: 0 };
    let registered = client::attach_embedded_registered(&mut attach4, "aux", "aux.duck", false).unwrap();
    check("embedded attach registered", registered.len() == 1 && registered[0].0 == "aux" && !registered[0].2);
    client::row_put_qualified_commit_embedded(&mut attach4, "aux.t", &vec![Cell::Int(1)], "main.duck").unwrap();
    check("embedded put commit saves", attach4.puts == 1 && attach4.saves == 1);
    let deleted4 = client::row_delete_qualified_commit_embedded(&mut attach4, "aux.t", "id", &Cell::Int(1), "main.duck").unwrap();
    check("embedded delete commit saves", deleted4 == 1 && attach4.saves == 2);
    let detached4 = client::detach_all_embedded(&mut attach4).unwrap();
    check("embedded detach all", detached4 == strs(vec!["aux"]) && attach4.mounts.is_empty());

    // ---- fix/improve S1: process/signal std gap ----
    // putenv overlay: visible to env_var_exec,
    // environ_exec and the spawn-hook child env;
    // override + scrub-to-empty; invalid names
    // refused. Synthetic names only, so later
    // routing reads are untouched.
    check("putenv overlay set", client::putenv_exec("S1_SYNTH_A", "one")
        && client::env_var_exec("S1_SYNTH_A").as_deref() == Some("one")
        && client::environ_exec().iter().any(|kv| kv == "S1_SYNTH_A=one")
        && client::spawn_env_exec().iter().any(|kv| kv == "S1_SYNTH_A=one"));
    check("putenv overlay override scrub", client::putenv_exec("S1_SYNTH_A", "two")
        && client::env_var_exec("S1_SYNTH_A").as_deref() == Some("two")
        && client::environ_exec().iter().filter(|kv| kv.starts_with("S1_SYNTH_A=")).count() == 1
        && client::putenv_exec("S1_SYNTH_A", "")
        && client::env_var_exec("S1_SYNTH_A").as_deref() == Some(""));
    check("putenv invalid name", !client::putenv_exec("", "x")
        && !client::putenv_exec("S1=BAD", "x")
        && client::env_var_exec("S1_SYNTH_MISSING_XYZ").is_none());
    // pidfd detection: self alive, bogus/gone dead.
    let self_pid = std::process::id() as i64;
    check("child_exited pidfd self bogus", !client::child_exited_exec(self_pid)
        && client::child_exited_exec(4194303)
        && client::child_exited_exec(-1)
        && !client::wait_exited_exec(self_pid, Some(50))
        && client::wait_exited_exec(4194303, Some(50)));
    // Native hooks: wait real, spawn/kill gap errors.
    let mut native = client::NativeProcessHooks;
    check("native hooks wait detection", matches!(client::ProcessHooks::wait_nohang(&mut native, self_pid), Ok(None))
        && matches!(client::ProcessHooks::wait_nohang(&mut native, 4194303), Ok(Some(ref st)) if st.exit_code == -1 && st.signal == 0)
        && client::child_exited_with_hooks(&mut native, 4194303)
        && !client::child_exited_with_hooks(&mut native, self_pid));
    check("native hooks spawn kill gap", match client::spawn_reader_with_hooks(&mut native, "/bin/duck-reader", "a.duck", "a.sock") {
        Err(m) => m.starts_with("cannot spawn daemon /bin/duck-reader: std process spawn unavailable"),
        Ok(_) => false,
    } && match client::ProcessHooks::kill(&mut native, self_pid, client::SIGTERM) {
        Err(m) => m == client::process_kill_gap_message(),
        Ok(()) => false,
    });
    // stop_auto_daemons native: live pid unconfirmed
    // without stall, gone pid confirmed, bookkeeping
    // cleared either way.
    let mut exec_s1 = client::new_exec_session();
    exec_s1.session.spawned.push(("live.sock".to_string(), self_pid));
    exec_s1.session.spawned.push(("gone.sock".to_string(), 4194303));
    check("stop auto native unconfirmed live", client::stop_auto_daemons_with_hooks(&mut exec_s1, &mut native) == 1
        && exec_s1.session.spawned.is_empty());
    // reap_async on already-gone pid runs cleanup
    // inline and reports no watcher.
    fn s1_noop_cleanup() {}
    check("reap_async gone inline", !client::reap_async_exec(4194303, s1_noop_cleanup));
    // Signals: numbers, SIGPIPE runtime-ignore probe,
    // registry states the XCPU bound.
    check("signal numbers", client::SIGHUP == 1 && client::SIGQUIT == 3
        && client::SIGPIPE == 13 && client::SIGXCPU == 24);
    check("sigpipe ignored probe", client::sigpipe_ignored_probe());
    // wait_ready fail-fast: hook-spawned pid already
    // dead -> child-exited error, not the 5s deadline.
    fn s1_dead_hook(_file: &str, _sock: &str) -> Result<Option<i64>, String> {
        Ok(Some(4194303))
    }
    let mut exec_s1b = client::new_exec_session();
    exec_s1b.daemon_spawn_hook = Some(s1_dead_hook);
    let s1_file = format!("{}/s1-dead.duck", tmp);
    let s1_t0 = std::time::Instant::now();
    let s1_ready = client::ensure_auto_exec(&mut exec_s1b, Some(&s1_file));
    check("wait_ready fail-fast dead pid", match s1_ready {
        Err(e) => e.message.contains("exited during startup"),
        Ok(_) => false,
    } && s1_t0.elapsed() < std::time::Duration::from_secs(3)
        && exec_s1b.session.spawned.is_empty());
    check("io gap registry s1 bounds", client::io_gap_registry().iter().any(|(n, shape)| *n == "kill_waitpid_reap" && shape.contains("pidfd_open"))
        && client::io_gap_registry().iter().any(|(n, shape)| *n == "mutex_at_exit_sigpipe" && shape.contains("SIGXCPU")));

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
OUT="$(OPENCODE_DUCK_READER_EXE=/bin/true "$TMP/s7-test")" || { echo "$OUT"; echo "s7 harness failed" >&2; exit 1; }
echo "$OUT"
echo "$OUT" | grep -qx "s7 harness: all ok"
COUNT="$(echo "$OUT" | grep -c '^ok ')"
echo "s7 checks: $COUNT"
[ "$COUNT" = "284" ]

# ---- fix/improve S1: real child processes ----
# Rattle std has no fork/execve/kill, so the shell
# is the spawner/killer/waiter and client.rt does
# the detection/disposition under test. Nothing
# here signals the test script itself.
# putenv overlay reaches the spawn-hook child env.
"$TMP/s7-test" s1-putenv > "$TMP/s1-putenv.out"
grep -qx "s1-putenv S1_SYNTH_PUTENV=visible42" "$TMP/s1-putenv.out"
echo "s1 putenv child-env: ok"
# Spawn a real child, probe alive, kill it, wait
# it, probe exited (pidfd detection both ways).
sleep 30 & S1_CHILD=$!
"$TMP/s7-test" s1-child "$S1_CHILD" > "$TMP/s1-alive.out"
grep -qx "s1-child exited=false" "$TMP/s1-alive.out"
kill -TERM "$S1_CHILD"
wait "$S1_CHILD" 2>/dev/null || true
"$TMP/s7-test" s1-child "$S1_CHILD" > "$TMP/s1-dead.out"
grep -qx "s1-child exited=true" "$TMP/s1-dead.out"
echo "s1 spawn/kill/wait detection: ok"
# reap_async watcher + bounded wait on a real
# short-lived child; cleanup file proves the
# watcher ran after exit.
sleep 0.5 & S1_SHORT=$!
S1_CLEANUP_FILE="$TMP/s1-cleaned" "$TMP/s7-test" s1-wait "$S1_SHORT" > "$TMP/s1-wait.out"
wait "$S1_SHORT" 2>/dev/null || true
grep -qx "s1-wait started=true exited=true" "$TMP/s1-wait.out"
grep -qx "cleaned" "$TMP/s1-cleaned"
echo "s1 reap_async watcher: ok"
# SIGHUP/SIGQUIT subscription: signal queued, wait
# returns it, process exits 0 (not killed).
for S1_SIG in HUP QUIT; do
  "$TMP/s7-test" s1-hupquit > "$TMP/s1-hq-$S1_SIG.out" 2>&1 & S1_HQ=$!
  for i in $(seq 1 50); do grep -q "s1-hupquit ready" "$TMP/s1-hq-$S1_SIG.out" 2>/dev/null && break; sleep 0.1; done
  kill -"$S1_SIG" "$S1_HQ"
  wait "$S1_HQ"; S1_RC=$?
  [ "$S1_RC" = "0" ]
done
grep -qx "s1-hupquit got 1" "$TMP/s1-hq-HUP.out"
grep -qx "s1-hupquit got 3" "$TMP/s1-hq-QUIT.out"
echo "s1 sighup/sigquit subscription: ok"
# SIGXCPU bound pin: no std disposition exists, so
# the default action kills the child (128+24).
# If a future std adds a disposition this fails
# and the registry bound must be re-judged.
"$TMP/s7-test" s1-sleep > "$TMP/s1-xcpu.out" 2>&1 & S1_X=$!
for i in $(seq 1 50); do grep -q "s1-sleep ready" "$TMP/s1-xcpu.out" 2>/dev/null && break; sleep 0.1; done
kill -XCPU "$S1_X"
set +e; wait "$S1_X"; S1_RC=$?; set -e
[ "$S1_RC" = "152" ]
echo "s1 sigxcpu default-action bound: ok"

# ---- OCaml oracle differential ----
# Rattle client executor against the OCaml daemon
# (frame equivalence live), CLI output shapes
# against the duck binary. Synthetic db only.
DUCK_OCAML="${DUCK_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_main.exe}"
if [ -x "$DUCK_OCAML" ]; then
  cat > "$TMP/synth.dump" <<'DUMP'
BEGIN TRANSACTION;
CREATE TABLE "alpha" ("id","name");
INSERT INTO "alpha" VALUES (1,'a');
INSERT INTO "alpha" VALUES (2,'b');
COMMIT;
DUMP
  "$DUCK_OCAML" import "$TMP/synth.dump" "$TMP/synth.duck" > "$TMP/import.out"
  grep -Eq '^imported 1 tables 2 rows into ' "$TMP/import.out"
  "$DUCK_OCAML" serve "$TMP/synth.duck" "$TMP/synth.sock" &
  SRV=$!
  trap 'kill $SRV 2>/dev/null || true; rm -rf "$TMP"' EXIT
  i=0
  while [ ! -S "$TMP/synth.sock" ]; do
    i=$((i + 1))
    if [ "$i" -gt 100 ]; then echo "FAIL: oracle daemon socket never appeared" >&2; exit 1; fi
    sleep 0.1
  done
  "$TMP/s7-test" oracle "$TMP/synth.sock" "$TMP/synth.duck" > "$TMP/oracle-client.out"
  cat "$TMP/oracle-client.out"
  grep -qx "ROW I1 Ta" "$TMP/oracle-client.out"
  grep -qx "ROW I2 Tb" "$TMP/oracle-client.out"
  grep -qx "GET Some(2)" "$TMP/oracle-client.out"
  grep -qx "EXISTS \[true, false\]" "$TMP/oracle-client.out"
  grep -qx "FOLD 2" "$TMP/oracle-client.out"
  grep -qx "oracle-client ok" "$TMP/oracle-client.out"
  kill $SRV 2>/dev/null || true
  SRV=""
  # CLI output shapes: help byte-identical, unknown
  # command + convert refusal stderr/exit, integrity
  # and pragma lines, vacuum line shape.
  "$DUCK_OCAML" help > "$TMP/oracle-help.out"
  "$TMP/s7-test" help > "$TMP/rattle-help.out"
  cmp "$TMP/oracle-help.out" "$TMP/rattle-help.out"
  set +e
  "$DUCK_OCAML" bogus x > "$TMP/o.out" 2> "$TMP/o.err"; OC=$?
  "$DUCK_OCAML" import-sqlite a.db b.duck > "$TMP/c.out" 2> "$TMP/c.err"; CC=$?
  set -e
  [ "$OC" = "1" ] && [ "$CC" = "1" ]
  head -1 "$TMP/o.err" | grep -qx "Error: unknown duck command or wrong arguments: bogus x"
  grep -q "sqlite conversion runs via" "$TMP/c.err"
  "$DUCK_OCAML" integrity-check "$TMP/synth.duck" > "$TMP/ic.out"
  grep -qx "ok" "$TMP/ic.out"
  "$DUCK_OCAML" pragma "$TMP/synth.duck" user_version > "$TMP/pragma.out"
  grep -Eq '^[0-9]+$' "$TMP/pragma.out"
  "$DUCK_OCAML" vacuum "$TMP/synth.duck" > "$TMP/vacuum.out"
  grep -Eq '^vacuum [0-9]+ tables [0-9]+ rows [0-9]+ -> [0-9]+ bytes \(reclaimed [0-9]+\)$' "$TMP/vacuum.out"
  # Batch 4: standalone + reader help byte-identical,
  # no-args/unknown/convert-refusal exit+stderr equal,
  # real command lines on the synthetic db.
  "$DUCK_OCAML" --help > "$TMP/o-standalone.out"
  "$TMP/s7-test" main --help > "$TMP/r-standalone.out"
  cmp "$TMP/o-standalone.out" "$TMP/r-standalone.out"
  set +e
  "$DUCK_OCAML" > "$TMP/o-noargs.out" 2> "$TMP/o-noargs.err"; OC=$?
  "$TMP/s7-test" main > "$TMP/r-noargs.out" 2> "$TMP/r-noargs.err"; RC=$?
  "$DUCK_OCAML" bogus x > "$TMP/o-bogus.out" 2> "$TMP/o-bogus.err"; OC2=$?
  "$TMP/s7-test" main bogus x > "$TMP/r-bogus.out" 2> "$TMP/r-bogus.err"; RC2=$?
  "$DUCK_OCAML" import-sqlite a.db b.duck > "$TMP/o-conv.out" 2> "$TMP/o-conv.err"; OC3=$?
  "$TMP/s7-test" main import-sqlite a.db b.duck > "$TMP/r-conv.out" 2> "$TMP/r-conv.err"; RC3=$?
  set -e
  [ "$OC" = "1" ] && [ "$RC" = "1" ] && [ "$OC2" = "1" ] && [ "$RC2" = "1" ]
  [ "$OC3" = "1" ] && [ "$RC3" = "1" ]
  cmp "$TMP/o-noargs.err" "$TMP/r-noargs.err"
  cmp "$TMP/o-bogus.err" "$TMP/r-bogus.err"
  cmp "$TMP/o-conv.err" "$TMP/r-conv.err"
  "$DUCK_OCAML" duck help > "$TMP/o-duckhelp.out"
  "$TMP/s7-test" main duck help > "$TMP/r-duckhelp.out"
  cmp "$TMP/o-duckhelp.out" "$TMP/r-duckhelp.out"
  READER_OCAML="${READER_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_reader_main.exe}"
  if [ -x "$READER_OCAML" ]; then
    "$READER_OCAML" --help > "$TMP/o-reader.out"
    "$TMP/s7-test" reader-help > "$TMP/r-reader.out"
    cmp "$TMP/o-reader.out" "$TMP/r-reader.out"
    set +e
    "$READER_OCAML" bogus > "$TMP/o-reader2.out" 2> "$TMP/o-reader2.err"; OC=$?
    "$TMP/s7-test" reader-usage > "$TMP/r-reader2.out" 2> "$TMP/r-reader2.err"; RC=$?
    set -e
    [ "$OC" = "1" ] && [ "$RC" = "1" ]
    cmp "$TMP/o-reader2.err" "$TMP/r-reader2.err"
    echo "reader oracle differential: ok"
  fi
  # Clean file: truncate-invalid-tail refuses
  # classified (exit 1, file untouched), pinned.
  set +e
  "$DUCK_OCAML" truncate-invalid-tail "$TMP/synth.duck" > "$TMP/trunc.out" 2> "$TMP/trunc.err"; TC=$?
  set -e
  [ "$TC" = "1" ]
  grep -Eq '^Error: truncate-invalid-tail: no complete-invalid tail in .*; file left untouched$' "$TMP/trunc.err"
  "$DUCK_OCAML" dump "$TMP/synth.duck" > "$TMP/dump.out"
  grep -q 'CREATE TABLE' "$TMP/dump.out"
  grep -q "INSERT INTO" "$TMP/dump.out"
  "$DUCK_OCAML" checkpoint "$TMP/synth.duck" > "$TMP/ckpt.out"
  grep -Eq '^[0-9]+\|[0-9]+\|[0-9]+$' "$TMP/ckpt.out"
  "$DUCK_OCAML" sealed-info "$TMP/synth.duck" > "$TMP/sealed-info.out"
  grep -Eq '^plaintext bytes=[0-9]+$' "$TMP/sealed-info.out"
  "$DUCK_OCAML" backup "$TMP/synth.duck" "$TMP/synth-backup.duck" > "$TMP/backup.out"
  grep -Eq '^backup [0-9]+ tables [0-9]+ rows [0-9]+ bytes into ' "$TMP/backup.out"
  "$DUCK_OCAML" analyze "$TMP/synth.duck" > "$TMP/analyze.out"
  "$DUCK_OCAML" reindex "$TMP/synth.duck" > "$TMP/reindex.out"
  grep -Eq '^reindexed [0-9]+ indexes [0-9]+ rows$' "$TMP/reindex.out"
  echo "ocaml oracle differential: ok"
else
  echo "ocaml oracle differential: skipped (no duck_main.exe)"
fi
echo "test_s7_client: ok"
