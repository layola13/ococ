# ococrt contract (copy phase)

Baseline: layola13/ococ main 4ebe0aa3b75fc2479788a81143b7f63d87b7d01e (0.1.249), frozen.
Scope: lib + bin + sqrequest. plugins/test/sla excluded this phase.
Process: 8 shards copy first. No compile, no run, no proof in copy phase.
After copy completes and is reported, compile/fix loop starts (--unproved).
Development builds are dev/debug only: no -O3 during development, fast
compile first, binary size is not audited in this phase (user 2026-12-31).

## Layout
- lib/<name>.ml -> rt/src/<name>.rt, module crate::<name>
- bin/main.ml -> rt/src/main.rt (crate root, declares every lib module)
- bin/pty_daemon_main.ml -> rt/src/pty_daemon_main.rt
- sqrequest/<name>.ml -> rt/sqrequest/<name>.rt (separate crate root later)
- Excluded build/test scripts: bin/link_flags.ml, sqrequest/c_flags.ml,
  sqrequest/link_flags.ml, sqrequest/test_emberhang.ml, sqrequest/test_tls3.ml
- Every .rt file < 1000 lines. Source >850 lines: rt/src/<name>.rt is an
  index (pub mod p01; pub use p01::*; ...) and parts live in
  rt/src/<name>/p01.rt, p02.rt, ... split at top-level declaration
  boundaries, each part <1000 lines. Same for sqrequest parts.
- Shard assignment and targets: rt/MAP.tsv. A shard writes only its own
  target files plus rt/shards/shard<N>.md (its coverage report).

## Naming
- Module names keep the OCaml file base name (snake_case already).
- Types: OCaml type t in module Foo -> struct/enum Foo in crate::foo,
  or keep the OCaml type name in PascalCase when it is not t.
- Functions/values keep OCaml snake_case names. OCaml Foo.bar ->
  crate::foo::bar. Nested module Foo.Bar.baz -> crate::foo::bar::baz
  (inline mod bar inside foo.rt or its part).
- Record fields keep names. Variant constructors keep PascalCase.

## Semantic mapping (pin, do not invent per shard)
- int -> i64, float -> f64, bool -> bool, char -> u8, unit -> ()
- string -> String (owned) / &str (borrowed param); bytes -> Vec<u8>
- 'a list -> Vec<T>, 'a array -> Vec<T>, 'a option -> Option<T>,
  ('a,'b) result -> Result<T,E>, tuple -> tuple
- ref / mutable field -> let mut / &mut; default immutable, let mut only
  where OCaml mutates
- exception raise/try -> Result<_, String> propagation with ? where the
  OCaml code propagates; a caught exception becomes match on Err.
  Failwith/Invalid_argument text preserved verbatim in the Err string.
  Process-exit paths keep exit codes.
- Printf format strings -> format!/println!/eprintln! with same text.
- Hashtbl -> std::collections::HashMap, Map/Set -> BTreeMap/BTreeSet
  unless ordering is unobservable and HashMap is noted in shard report.
- Unix/Sys/Thread/Mutex/Condition -> std::fs, std::os::unix, std::thread,
  std::sync::{Mutex,Condvar,Arc,atomic}; anything with no std equivalent
  (pty, termios raw, spawn stubs, signals beyond std::signal, Marshal,
  Obj, Gc) goes through a named stub fn in the same module marked
  // RT-STUB: <ocaml extern> and listed in the shard report. Never fake
  success silently: stub body panics with the stub name (loud) unless
  the OCaml original is itself a no-op fallback.
- JSON values keep the source module's own representation; do not
  introduce a second JSON type.
- Comments: keep behaviour-bearing comments, translated or verbatim.
  Every copied file starts with // Ported from <source path> (ococ 0.1.249).
- Untranslatable construct: keep a // RT-TODO: <what> marker at the site
  plus the closest faithful code, and list it in the shard report.
  Dropping behaviour silently is forbidden.

## Coverage report (rt/shards/shard<N>.md)
Per source file: source lines, target files with line counts, RT-STUB list,
RT-TODO list. Totals at the end. No compile/run claims in copy phase.
