#!/bin/bash
# S8 helper delegation test (fix/improve): the
# fts_helper_call executor in cli.rt against a
# real helper process. Synthetic data only.
#
# Spawn bound under test: pure Rattle cannot start
# the helper (std::os::linux has no
# fork/execve/clone/wait/kill; #[system_call] is
# restricted to the library crates; extern "C"
# needs a foreign --image). So this harness starts
# the helper process itself (the shape a
# coordinator/supervisor spawn takes) and proves
# everything around the spawn executes for real:
# connect-before-spawn, prewarm, build_begin/
# build_wait overlap, search/list/stats/refresh
# round trips byte-equal to the in-process twin,
# error frames, dirty/disabled/overlap gates,
# unreachable + stale-socket fallback, idle exit
# (socket unlinked, next op falls back, respawn
# via hook re-delegates), SIGHUP clean exit, and
# the spawn hook contract (argv shape, scrubbed
# env with seal factors removed and recursion
# pinned off, pid recorded).
set -u
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
HELPER_PID=""
cleanup() {
  if [ -n "$HELPER_PID" ]; then kill -9 "$HELPER_PID" 2>/dev/null || true; fi
  rm -rf "$TMP"
}
trap cleanup EXIT
CHECKS=0
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - $*"; }

mkdir -p "$TMP/src"
cp "$ROOT/src/cli.rt" "$ROOT/src/client.rt" "$TMP/src/"
cat > "$TMP/src/main.rt" <<'EOF'
mod cli;
mod client;

use client::{ClassifiedError, ErrorKind};
use std::time::Duration;

// Synthetic FTS apply: the helper-side op table
// shape (cli::fts_apply_plan) over a fixed corpus.
// The same code is the in-process twin, so a
// delegated payload must equal the twin payload
// field for field.
#[derive(Drop)]
struct Synth {
    built: Vec<(String, String, String)>,
}

fn corpus() -> Vec<(i64, &'static str)> {
    vec![
        (1, "the quick brown fox"),
        (2, "quick quick hare"),
        (3, "lazy dog sleeps"),
        (4, "fox and hare"),
    ]
}

fn synth_apply(
    synth: &mut Synth,
    op: &str,
    args: &[String],
) -> Result<Vec<String>, ClassifiedError> {
    match cli::fts_apply_plan(op, args) {
        cli::FtsApplyPlan::Ping => Ok(cli::fts_ping_payload()),
        cli::FtsApplyPlan::List => {
            Ok(cli::fts_list_payload(&synth.built))
        }
        cli::FtsApplyPlan::Search { limit, .. } => {
            let name = &args[0];
            if !synth.built.iter().any(|(n, _, _)| n == name) {
                return Err(client::classified(
                    ErrorKind::OtherError,
                    format!("no such fts index: {}", name),
                ));
            }
            let query = args[1].as_str();
            let mut hits: Vec<(i64, i64)> = Vec::new();
            for (id, text) in corpus().iter() {
                let tf = text
                    .split(' ')
                    .filter(|w| *w == query)
                    .count() as i64;
                if tf > 0 {
                    hits.push((*id, tf));
                }
            }
            // tf desc, id asc (insertion sort, tiny).
            let mut i = 1usize;
            while i < hits.len() {
                let mut j = i;
                while j > 0
                    && (hits[j].1 > hits[j - 1].1
                        || (hits[j].1 == hits[j - 1].1
                            && hits[j].0 < hits[j - 1].0))
                {
                    hits.swap(j, j - 1);
                    j -= 1;
                }
                i += 1;
            }
            let take = if limit < 0 {
                0usize
            } else {
                (limit as usize).min(hits.len())
            };
            let mut out = vec![take.to_string()];
            for (id, _) in hits[..take].iter() {
                out.push(id.to_string());
            }
            Ok(out)
        }
        cli::FtsApplyPlan::Stats => {
            let mut terms: Vec<&str> = Vec::new();
            for (_, text) in corpus().iter() {
                for w in text.split(' ') {
                    if !terms.contains(&w) {
                        terms.push(w);
                    }
                }
            }
            Ok(vec![
                corpus().len().to_string(),
                terms.len().to_string(),
            ])
        }
        cli::FtsApplyPlan::Build => {
            let def = (
                args[0].clone(),
                args[1].clone(),
                args[2].clone(),
            );
            if !synth.built.contains(&def) {
                synth.built.push(def);
            }
            Ok(Vec::new())
        }
        cli::FtsApplyPlan::Refresh
        | cli::FtsApplyPlan::RefreshDeferred => {
            if !synth.built.iter().any(|(n, _, _)| n == &args[0]) {
                // Refresh of an unbuilt name builds it
                // (the registry row exists in the real
                // shape); keep the def minimal.
                synth.built.push((
                    args[0].clone(),
                    "docs".to_string(),
                    "body".to_string(),
                ));
            }
            Ok(Vec::new())
        }
        cli::FtsApplyPlan::Snippet
        | cli::FtsApplyPlan::Highlight => {
            Ok(vec!["0".to_string()])
        }
        cli::FtsApplyPlan::Error(message) => Err(
            client::classified(ErrorKind::OtherError, message),
        ),
    }
}

fn canon(
    result: &Option<Result<Vec<String>, ClassifiedError>>,
) -> String {
    match result {
        None => "fallback".to_string(),
        Some(Ok(payload)) => format!("ok:{}", payload.join(",")),
        Some(Err(e)) => format!(
            "err:{}:{}",
            client::error_kind_to_string(&e.kind),
            e.message
        ),
    }
}

fn canon_twin(
    result: &Result<Vec<String>, ClassifiedError>,
) -> String {
    canon(&Some(match result {
        Ok(payload) => Ok(payload.clone()),
        Err(e) => Err(client::classified(
            match e.kind {
                ErrorKind::CorruptFile => ErrorKind::CorruptFile,
                ErrorKind::IncompleteTail => {
                    ErrorKind::IncompleteTail
                }
                ErrorKind::LockTimeout => ErrorKind::LockTimeout,
                ErrorKind::IoError => ErrorKind::IoError,
                ErrorKind::UnsupportedFile => {
                    ErrorKind::UnsupportedFile
                }
                ErrorKind::OtherError => ErrorKind::OtherError,
                ErrorKind::OutOfMemoryError => {
                    ErrorKind::OutOfMemoryError
                }
            },
            e.message.clone(),
        )),
    }))
}

fn strs(v: Vec<&str>) -> Vec<String> {
    v.iter().map(|s| s.to_string()).collect()
}

fn expect(label: &str, got: String, want: &str) {
    if got != want {
        println!("FAIL {}: got {} want {}", label, got, want);
        std::process::exit(1);
    }
    println!("ok {}", label);
}

// One delegated step checked against the twin.
fn step(
    state: &mut cli::FtsHelperState,
    twin: &mut Synth,
    db: &str,
    label: &str,
    op: &str,
    args: Vec<String>,
    twin_op: &str,
) {
    let delegated =
        cli::fts_helper_call_exec(state, db, false, op, &args);
    let local = synth_apply(twin, twin_op, &args);
    expect(label, canon(&delegated), &canon_twin(&local));
}

fn run_delegated(db: &str) {
    let mut state = cli::new_fts_helper_state();
    let mut twin = Synth { built: Vec::new() };
    // Prewarm: connect only, no frame, still Ok [].
    let pre = cli::fts_helper_call_exec(
        &mut state,
        db,
        false,
        "fts_prewarm",
        &[],
    );
    expect("prewarm", canon(&pre), "ok:");
    // Overlapped build: begin writes fts_build and
    // keeps the lock obligation; wait drains both.
    let begin = cli::fts_helper_call_exec(
        &mut state,
        db,
        true,
        "fts_build_begin",
        &strs(vec!["idx", "docs", "body", "unicode61"]),
    );
    expect("build_begin dirty ok", canon(&begin), "ok:");
    if !state.lock_held || state.build_pending.is_none() {
        println!("FAIL build_begin lock/pending");
        std::process::exit(1);
    }
    println!("ok build_begin lock held + pending");
    let _ = synth_apply(
        &mut twin,
        "fts_build",
        &strs(vec!["idx", "docs", "body", "unicode61"]),
    );
    let wait = cli::fts_helper_call_exec(
        &mut state,
        db,
        true,
        "fts_build_wait",
        &strs(vec!["idx"]),
    );
    expect("build_wait", canon(&wait), "ok:");
    if state.lock_held || state.build_pending.is_some() {
        println!("FAIL build_wait lock/pending cleared");
        std::process::exit(1);
    }
    println!("ok build_wait lock released");
    let _ = synth_apply(
        &mut twin,
        "fts_refresh_deferred",
        &strs(vec!["idx"]),
    );
    step(&mut state, &mut twin, db, "search quick", "fts_search",
        strs(vec!["idx", "quick"]), "fts_search");
    step(&mut state, &mut twin, db, "search limit 1", "fts_search",
        strs(vec!["idx", "quick", "1"]), "fts_search");
    step(&mut state, &mut twin, db, "bm25 fox", "fts_bm25",
        strs(vec!["idx", "fox"]), "fts_bm25");
    step(&mut state, &mut twin, db, "list", "fts_list",
        strs(vec![]), "fts_list");
    step(&mut state, &mut twin, db, "stats", "fts_stats",
        strs(vec!["idx"]), "fts_stats");
    step(&mut state, &mut twin, db, "refresh", "fts_refresh",
        strs(vec!["idx"]), "fts_refresh");
    step(&mut state, &mut twin, db, "search after refresh",
        "fts_search", strs(vec!["idx", "hare"]), "fts_search");
    step(&mut state, &mut twin, db, "search unknown index",
        "fts_search", strs(vec!["nope", "quick"]), "fts_search");
    step(&mut state, &mut twin, db, "unknown op", "bogus_op",
        strs(vec![]), "bogus_op");
    step(&mut state, &mut twin, db, "bad limit", "fts_search",
        strs(vec!["idx", "quick", "xyz"]), "fts_search");
    step(&mut state, &mut twin, db, "ping", "ping",
        strs(vec![]), "ping");
    // Dirty read-class op refuses delegation even
    // with a live helper (unacked state).
    let dirty = cli::fts_helper_call_exec(
        &mut state,
        db,
        true,
        "fts_search",
        &strs(vec!["idx", "quick"]),
    );
    expect("dirty search fallback", canon(&dirty), "fallback");
}

fn run_fallback(db: &str) {
    // No helper reachable, no spawn hook: every op
    // falls back except prewarm (Ok []).
    let mut state = cli::new_fts_helper_state();
    let search = cli::fts_helper_call_exec(
        &mut state,
        db,
        false,
        "fts_search",
        &strs(vec!["idx", "quick"]),
    );
    expect("unreachable search fallback", canon(&search), "fallback");
    let pre = cli::fts_helper_call_exec(
        &mut state,
        db,
        false,
        "fts_prewarm",
        &[],
    );
    expect("unreachable prewarm ok", canon(&pre), "ok:");
    let begin = cli::fts_helper_call_exec(
        &mut state,
        db,
        true,
        "fts_build_begin",
        &strs(vec!["idx", "docs", "body", "unicode61"]),
    );
    expect("unreachable build_begin fallback", canon(&begin),
        "fallback");
    if state.lock_held {
        println!("FAIL fallback build_begin kept lock");
        std::process::exit(1);
    }
    println!("ok fallback build_begin lock released");
}

fn run_gates(db: &str) {
    // OPENCODE_DUCK_FTS_HELPER=off: everything
    // falls back even with a live helper.
    let mut state = cli::new_fts_helper_state();
    let search = cli::fts_helper_call_exec(
        &mut state,
        db,
        false,
        "fts_search",
        &strs(vec!["idx", "quick"]),
    );
    expect("gate search fallback", canon(&search), "fallback");
    let begin = cli::fts_helper_call_exec(
        &mut state,
        db,
        true,
        "fts_build_begin",
        &strs(vec!["idx", "docs", "body", "unicode61"]),
    );
    expect("gate build_begin fallback", canon(&begin), "fallback");
}

fn run_gates_overlap(db: &str) {
    // OPENCODE_DUCK_FTS_BUILD_OVERLAP=off: only the
    // overlapped begin is refused; a following wait
    // has nothing pending and falls back too, while
    // ordinary reads still delegate.
    let mut state = cli::new_fts_helper_state();
    let begin = cli::fts_helper_call_exec(
        &mut state,
        db,
        true,
        "fts_build_begin",
        &strs(vec!["idx", "docs", "body", "unicode61"]),
    );
    expect("gate build_begin fallback", canon(&begin), "fallback");
    if state.lock_held {
        println!("FAIL overlap-refused begin kept lock");
        std::process::exit(1);
    }
    println!("ok overlap-refused begin lock released");
    let wait = cli::fts_helper_call_exec(
        &mut state,
        db,
        true,
        "fts_build_wait",
        &strs(vec!["idx"]),
    );
    expect("gate build_wait no pending fallback", canon(&wait),
        "fallback");
    let mut twin = Synth { built: Vec::new() };
    let _ = synth_apply(
        &mut twin,
        "fts_build",
        &strs(vec!["idx", "docs", "body", "unicode61"]),
    );
    step(&mut state, &mut twin, db,
        "overlap off search still delegates", "fts_search",
        strs(vec!["idx", "quick"]), "fts_search");
}

// Spawn hook double: records argv/env, then runs
// the helper serve loop on a thread (the real
// hook execs a process; pure Rattle cannot, which
// is the bound under test). Idle 1s so the
// respawn-after-idle path is exercised too.
fn hook_spawn(
    exe: &str,
    db: &str,
    sock: &str,
    env: &[String],
) -> Result<i64, String> {
    let mut record = format!(
        "spawn exe={} db={} sock={}\n",
        exe, db, sock
    );
    for kv in env {
        record.push_str(&format!("env {}\n", kv));
    }
    let path = format!("{}.hook", sock);
    let prior = std::fs::read_to_string(&path).unwrap_or_default();
    let _ = std::fs::write(&path, format!("{}{}", prior, record));
    let db_owned = db.to_string();
    let sock_owned = sock.to_string();
    std::thread::spawn(move || {
        let mut synth = Synth { built: Vec::new() };
        let mut apply = |op: &str,
                         args: &[String]|
         -> Result<Vec<String>, ClassifiedError> {
            synth_apply(&mut synth, op, args)
        };
        let _ = cli::fts_serve_exec(
            &db_owned,
            &sock_owned,
            Some(1.0),
            &mut apply,
        );
    });
    Ok(4242)
}

fn run_hook(db: &str) {
    let argv = cli::fts_helper_spawn_argv(
        "/x/duck",
        "a.duck",
        "a.duck.fts.sock",
    );
    expect(
        "spawn argv shape",
        argv.join(" "),
        "/x/duck fts-serve a.duck a.duck.fts.sock",
    );
    let mut state = cli::new_fts_helper_state();
    state.spawn_env_hook = Some(hook_spawn);
    let mut twin = Synth { built: Vec::new() };
    step(&mut state, &mut twin, db, "hook build via refresh",
        "fts_refresh", strs(vec!["idx"]), "fts_refresh");
    if state.spawned_pid != Some(4242) {
        println!("FAIL spawned pid recorded");
        std::process::exit(1);
    }
    println!("ok spawned pid recorded");
    step(&mut state, &mut twin, db, "hook search", "fts_search",
        strs(vec!["idx", "quick"]), "fts_search");
    // Idle exit (1s), then the next op must probe
    // the dead connection, respawn through the
    // hook and delegate again -- not fall back.
    std::thread::sleep(Duration::from_millis(1800));
    let mut twin2 = Synth { built: Vec::new() };
    step(&mut state, &mut twin2, db,
        "respawn after idle: fresh helper err", "fts_search",
        strs(vec!["idx", "quick"]), "fts_search");
    step(&mut state, &mut twin2, db, "respawn refresh",
        "fts_refresh", strs(vec!["idx"]), "fts_refresh");
    step(&mut state, &mut twin2, db, "respawn search",
        "fts_search", strs(vec!["idx", "fox"]), "fts_search");
}

fn run_idle(db: &str) {
    // Real helper process with a 1s idle bound:
    // first search delegates, after the idle exit
    // the next search falls back (no hook), and
    // does not hang or error.
    let mut state = cli::new_fts_helper_state();
    let mut twin = Synth { built: Vec::new() };
    step(&mut state, &mut twin, db, "idle refresh",
        "fts_refresh", strs(vec!["idx"]), "fts_refresh");
    step(&mut state, &mut twin, db, "idle search",
        "fts_search", strs(vec!["idx", "quick"]), "fts_search");
    std::thread::sleep(Duration::from_millis(1800));
    let after = cli::fts_helper_call_exec(
        &mut state,
        db,
        false,
        "fts_search",
        &strs(vec!["idx", "quick"]),
    );
    expect("after idle exit fallback", canon(&after), "fallback");
}

fn run_pure() {
    let env = cli::fts_helper_spawn_env(&strs(vec![
        "PATH=/usr/bin",
        "OPENCODE_DUCK_KEY=synthetic-marker",
        "OPENCODE_DUCK_KEY_FILE=/tmp/x",
        "OPENCODE_DUCK_SEALED_MODE=machine",
        "OPENCODE_DUCK_FTS_HELPER=on",
        "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1000",
    ]));
    expect(
        "spawn env scrub + pin",
        env.join(" "),
        "PATH=/usr/bin OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1000 \
         OPENCODE_DUCK_FTS_HELPER=off",
    );
    let environ = cli::fts_helper_current_environ();
    if !environ
        .iter()
        .any(|kv| kv.starts_with("OPENCODE_DUCK_FTS_HELPER_EXE="))
    {
        println!("FAIL current environ carries exe override");
        std::process::exit(1);
    }
    println!("ok current environ shape");
}

fn run_helper(db: &str, sock: &str) -> i32 {
    // Presence-only env record (never values of
    // seal factors), the shape a spawned helper
    // must see.
    let record = format!(
        "fts_helper={}\nkey_present={}\nsealed_mode_present={}\n",
        std::env::var("OPENCODE_DUCK_FTS_HELPER")
            .unwrap_or_else(|_| "absent".to_string()),
        if std::env::var_os("OPENCODE_DUCK_KEY").is_some() {
            1
        } else {
            0
        },
        if std::env::var_os("OPENCODE_DUCK_SEALED_MODE").is_some() {
            1
        } else {
            0
        },
    );
    let _ = std::fs::write(format!("{}.env", sock), record);
    let mut synth = Synth { built: Vec::new() };
    let mut apply = |op: &str,
                     args: &[String]|
     -> Result<Vec<String>, ClassifiedError> {
        synth_apply(&mut synth, op, args)
    };
    let output = cli::cmd_fts_serve_exec(db, sock, &mut apply);
    cli::main_exit(&output)
}

pub fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() >= 4 && args[1] == "helper" {
        std::process::exit(run_helper(&args[2], &args[3]));
    }
    if args.len() >= 3 && args[1] == "pure" {
        run_pure();
        return;
    }
    if args.len() >= 4 && args[1] == "client" {
        let db = args[3].as_str();
        match args[2].as_str() {
            "delegated" => run_delegated(db),
            "fallback" => run_fallback(db),
            "gates" => run_gates(db),
            "gates-overlap" => run_gates_overlap(db),
            "hook" => run_hook(db),
            "idle" => run_idle(db),
            _ => std::process::exit(2),
        }
        return;
    }
    std::process::exit(2);
}
EOF
"$RATTLE" build --crate-name s8_helper_test --output "$TMP/helper-test" \
  --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  s8_helper_test="$TMP/src/main.rt,core,std" 2>"$TMP/build.err" \
  || { cat "$TMP/build.err" >&2; fail "rattle build of helper test crate"; }
ok "test crate builds (.rti only)"

DB="$TMP/synth.duck"
: > "$DB"
SOCK="$DB.fts.sock"
BIN="$TMP/helper-test"

wait_socket() {
  # The env record is written just before bind, so
  # wait for it (a stale socket file alone would
  # pass a plain -S test), then prove listening
  # with a connect/EOF probe the helper absorbs.
  i=0
  while [ ! -f "$SOCK.env" ]; do
    i=$((i + 1)); [ "$i" -gt 100 ] && fail "helper never started"
    sleep 0.05
  done
  python3 -c '
import socket, sys, time
deadline = time.time() + 5
while True:
    s = socket.socket(socket.AF_UNIX)
    try:
        s.connect(sys.argv[1]); s.close(); break
    except OSError:
        s.close()
        if time.time() >= deadline: sys.exit(1)
        time.sleep(0.05)
' "$SOCK" || fail "helper socket never accepted"
}
start_helper() {
  # $1 = idle ms; spawned-helper env shape:
  # recursion pinned off, no seal factors.
  rm -f "$SOCK.env"
  env -u OPENCODE_DUCK_KEY -u OPENCODE_DUCK_SEALED_MODE \
    OPENCODE_DUCK_FTS_HELPER=off \
    OPENCODE_DUCK_FTS_HELPER_IDLE_MS="$1" \
    "$BIN" helper "$DB" "$SOCK" >"$TMP/helper.out" 2>"$TMP/helper.err" &
  HELPER_PID=$!
  wait_socket
}
stop_helper() {
  kill -TERM "$HELPER_PID" 2>/dev/null || true
  wait "$HELPER_PID" 2>/dev/null || true
  HELPER_PID=""
}

# ---- pure shapes ----
OPENCODE_DUCK_FTS_HELPER_EXE="$BIN" "$BIN" pure x >"$TMP/pure.out" \
  || fail "pure scenario"
grep -qx "ok spawn env scrub + pin" "$TMP/pure.out" || fail "env scrub line"
ok "spawn env scrub: seal factors out, recursion pinned off once"

# ---- unreachable fallback (no helper, no hook) ----
"$BIN" client fallback "$DB" >"$TMP/fallback.out" || fail "fallback scenario"
grep -qx "ok unreachable search fallback" "$TMP/fallback.out" || fail "fallback search"
grep -qx "ok unreachable prewarm ok" "$TMP/fallback.out" || fail "fallback prewarm"
ok "unreachable helper: ops fall back, prewarm Ok []"

# ---- delegated round trips vs in-process twin ----
start_helper 10000
"$BIN" client delegated "$DB" >"$TMP/delegated.out" || fail "delegated scenario"
for line in "prewarm" "build_begin dirty ok" "build_wait" \
    "search quick" "search limit 1" "bm25 fox" "list" "stats" \
    "refresh" "search after refresh" "search unknown index" \
    "unknown op" "bad limit" "ping" "dirty search fallback"; do
  grep -qx "ok $line" "$TMP/delegated.out" || fail "delegated: $line"
done
ok "delegated build/search/list/stats/refresh == in-process twin"
grep -qx "fts_helper=off" "$SOCK.env" || fail "helper env pin"
grep -qx "key_present=0" "$SOCK.env" || fail "helper env key"
grep -qx "sealed_mode_present=0" "$SOCK.env" || fail "helper env sealed mode"
ok "helper process env: recursion off, no seal factors"
[ "$(stat -c %a "$SOCK")" = "600" ] || fail "helper socket mode"
ok "helper socket 0600"

# ---- env gates against the live helper ----
OPENCODE_DUCK_FTS_HELPER=off "$BIN" client gates "$DB" >"$TMP/gates.out" \
  || fail "gates disabled scenario"
grep -qx "ok gate search fallback" "$TMP/gates.out" || fail "disabled gate"
ok "OPENCODE_DUCK_FTS_HELPER=off falls back despite live helper"
OPENCODE_DUCK_FTS_BUILD_OVERLAP=off "$BIN" client gates-overlap "$DB" >"$TMP/gates2.out" \
  || fail "gates overlap scenario"
grep -qx "ok gate build_begin fallback" "$TMP/gates2.out" || fail "overlap gate"
grep -qx "ok overlap off search still delegates" "$TMP/gates2.out" || fail "overlap search"
ok "OPENCODE_DUCK_FTS_BUILD_OVERLAP=off refuses build_begin"
stop_helper
sleep 0.2
[ ! -S "$SOCK" ] || rm -f "$SOCK"

# ---- spawn hook contract + respawn after idle ----
rm -f "$SOCK.hook"
env OPENCODE_DUCK_KEY=synthetic-marker \
  OPENCODE_DUCK_SEALED_MODE=machine \
  OPENCODE_DUCK_FTS_HELPER=on \
  OPENCODE_DUCK_FTS_HELPER_EXE="$BIN" \
  "$BIN" client hook "$DB" >"$TMP/hook.out" || fail "hook scenario"
for line in "spawn argv shape" "hook build via refresh" \
    "spawned pid recorded" "hook search" \
    "respawn after idle: fresh helper err" "respawn refresh" \
    "respawn search"; do
  grep -qx "ok $line" "$TMP/hook.out" || fail "hook: $line"
done
ok "hook spawn delegates; idle exit probed, respawn re-delegates"
[ "$(grep -c '^spawn ' "$SOCK.hook")" = "2" ] || fail "hook spawn count"
grep -q "^spawn exe=$BIN db=$DB sock=$SOCK\$" "$SOCK.hook" || fail "hook argv record"
if grep -q "OPENCODE_DUCK_KEY" "$SOCK.hook"; then fail "hook env leaked key"; fi
if grep -q "OPENCODE_DUCK_SEALED_MODE" "$SOCK.hook"; then fail "hook env leaked sealed mode"; fi
[ "$(grep -c '^env OPENCODE_DUCK_FTS_HELPER=off$' "$SOCK.hook")" = "2" ] \
  || fail "hook env pin count"
if grep -q '^env OPENCODE_DUCK_FTS_HELPER=on$' "$SOCK.hook"; then
  fail "hook env recursion not pinned"
fi
ok "hook env scrubbed on every spawn (no seal factors, =off pin)"
sleep 1.4
rm -f "$SOCK"

# ---- idle exit of the real helper process ----
start_helper 1000
"$BIN" client idle "$DB" >"$TMP/idle.out" || fail "idle scenario"
grep -qx "ok after idle exit fallback" "$TMP/idle.out" || fail "idle fallback"
wait "$HELPER_PID" 2>/dev/null; HRC=$?
HELPER_PID=""
[ "$HRC" = "0" ] || fail "helper idle exit code $HRC"
[ ! -e "$SOCK" ] || fail "helper socket not unlinked on idle exit"
ok "helper idle-exits 0, socket unlinked, next op falls back"

# ---- SIGHUP clean exit (never-idle helper) ----
start_helper 0
kill -HUP "$HELPER_PID"
wait "$HELPER_PID" 2>/dev/null; HRC=$?
HELPER_PID=""
[ "$HRC" = "0" ] || fail "helper SIGHUP exit code $HRC"
[ ! -e "$SOCK" ] || fail "helper socket not unlinked on SIGHUP"
ok "SIGHUP: clean exit 0, socket unlinked"

# ---- stale socket: fallback, then helper rebinds ----
python3 -c '
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
s.close()
' "$SOCK"
[ -S "$SOCK" ] || fail "stale socket fixture"
"$BIN" client fallback "$DB" >"$TMP/stale.out" || fail "stale fallback scenario"
grep -qx "ok unreachable search fallback" "$TMP/stale.out" || fail "stale fallback"
ok "stale socket file: connect refused, op falls back"
start_helper 10000
"$BIN" client delegated "$DB" >"$TMP/delegated2.out" \
  || { cat "$TMP/delegated2.out" "$TMP/helper.err" >&2; fail "rebind delegated"; }
grep -qx "ok search quick" "$TMP/delegated2.out" || fail "rebind search"
ok "helper unlinks stale socket, rebinds, delegation resumes"
stop_helper
sleep 0.2
rm -f "$SOCK"

# ---- non-socket at socket path: refused, intact ----
printf 'synthetic\n' > "$SOCK"
set +e
env OPENCODE_DUCK_FTS_HELPER=off OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1000 \
  timeout 5 "$BIN" helper "$DB" "$SOCK" >"$TMP/refuse.out" 2>"$TMP/refuse.err"
RRC=$?
set -u
[ "$RRC" = "1" ] || fail "non-socket refusal exit $RRC"
grep -q "refusing to unlink" "$TMP/refuse.err" || fail "non-socket refusal message"
grep -qx "synthetic" "$SOCK" || fail "non-socket file modified"
ok "regular file at socket path refused and left intact"
rm -f "$SOCK"

echo "test_s8_helper: ok ($CHECKS checks)"
