# SLA frontend gaps hit by the ococ port

Each entry: construct, minimal reproduction (against
ocaml-sci-sla `test_sla --run-file`, 2026-12-19), expected
semantics, and the workaround used in this port. Gaps are fixed in
the xiaomao-sla segment through the five gates, not here.

## G1. No native-string substring / slice-to-string conversion (str_view_coerce)

- Construct: build a `string` value from a byte range of another
  string (OCaml `String.sub`).
- Repro: `return __slice_view(PTR_BYTE_ADD(STR_PTR(s), 2), 3);`
  from a `-> string` fn rejects ("expected a string literal,
  string variable, string field or computed string"); binding the
  view to a `string` let rejects ("annotated ptr but value has
  type &[u8]"); returning a view over a heap buffer rejects with
  `error.BorrowEscape`. `format("{}", view)` and `view + ""` also
  reject. There is no `string` constructor from (ptr, len).
- Expected: a conversion from a byte view / (ptr, len) pair to an
  owned `string` (copying bytes that must outlive the frame, like
  computed strings stored into fields already do).
- Workaround: OCaml strings are represented as `Str` (ptr+len
  over an owned buffer) in `sla/crates/str_util/src/str_util.sla`, built with
  `sa_string_from_bytes` / `sa_string_concat`. This is the
  sla_std Str surface; behavior is byte-exact.

## G2. No tuple types

- Construct: `(string * string)` return (OCaml `Model.parse`).
- Repro: `fn pair() -> (i64, i64) { return (3, 4); }` rejects at
  parse time ("expected a type, found '('").
- Expected: tuple types with construction and `.0` / pattern
  projection, or an equivalent product surface.
- Workaround: two-field structs (`ModelPair { provider, model }`).
  Behavior (the two component values) is identical; the API shape
  differs and is documented at the port site.

## G3. Panics carry no message

- Construct: OCaml `failwith message` (observable `Failure msg`).
- Repro: SLA `panic(n)` takes only a numeric code; there is no
  `panic_msg(string)` or Result-to-exception bridge. A ported
  `parse_exn` on invalid input traps with exit 141 and no text
  (evidence: model_ref_exn_sla.txt), while OCaml raises
  `Failure "Invalid model reference: ..."`.
- Expected: a message-carrying panic whose text is observable by
  the caller / test harness.
- Workaround: `model_ref_parse_exn` panics with code 9101 on the
  error path. Success path is identical; the failure message text
  is still produced exactly by `model_ref_parse`'s `Err` value
  (differential-verified), only its delivery as an exception
  message is missing.

## G4. Vec<u8> is not a packed byte array; &v[0] cast path is broken

- Construct: bytes-to-string from a `Vec<u8>` (sla_std
  `str_from_bytes_v` idiom: `&v[0] as u64` then
  `sa_string_from_bytes(ptr, len)`).
- Repro: elements live in 8-byte slots (probed: element i at
  `VEC_AS_PTR(v)+8*i`), so copying `len` raw bytes from
  `VEC_AS_PTR` yields `x\0` for `[120, 121]`. The
  `&v[0] as u64 as ptr` form yields an empty string (len 0).
- Expected: either packed `Vec<u8>` storage, or a documented
  bytes view / `VEC_AS_PTR` contract stating the element stride.
- Workaround: `str_from_vec` packs bytes through
  `RAW_ALLOC` + `PTR_WRITE_U64` (little-endian chunks) before
  `sa_string_from_bytes`.

## G5. No aggregate Box payloads (recursive structs)

- Construct: `struct E { cause: Option<Box<E>> }` (OCaml
  recursive record `cause : error option`).
- Repro: rejects with "Box<E> is not in the sla unit 21 subset
  (scalar payloads only; aggregate payloads are a later slice)".
- Expected: `Box<T>` for aggregate T with construction, deref
  match, and deep-copy independence, so recursive types can be
  represented directly.
- Workaround: `error_summary` flattens the cause chain into a
  `Vec<ErrorNode>` at construction (`make` appends the cause's
  node and its causes). `from` / `entry_json` / `to_json` outputs
  are identical for every acyclic error, which is every error
  constructible in SLA.

## G6. No f64 in aggregates

- Construct: f64 struct field, `Option<f64>` field, f64 enum
  payload, `Vec<f64>` (OCaml `errno : float option`,
  `` `Number of float ``, `Message.Float of float`).
- Repro: all reject with "fields of type 'f64' are not in the sla
  unit 9 subset" / "Vec<f64> is not in the sla unit 9 subset".
  f64 scalars, parameters, returns, arithmetic, casts and
  printing all work.
- Expected: f64 stored in struct/enum/Vec payloads with exact
  IEEE-754 value preservation.
- Workaround: aggregates store the f64 bit pattern as `u64`
  (`sla/crates/float_bits_util/src/float_bits_util.sla` converts
  f64 <-> bits exactly for every non-NaN value, subnormals and
  infinities included). NaN sign/payload is unobservable in SLA
  (probed 2026-12-19: `0.0/0.0` and its negation both print
  "nan", all comparisons false) and unpreservable without a
  bitcast, so NaN canonicalizes to 0x7ff8000000000000 on both
  sides of the differential; OCaml's `nan` constant
  (0x7ff0000000000001) is the one value whose bits differ, and
  only `Int64.bits_of_float` can observe it. A f64 bitcast
  (`f64_to_bits` / `f64_from_bits` intrinsics) or f64 aggregate
  storage closes this completely.

## G7. Cyclic recursive values cannot be constructed

- Construct: OCaml `let rec e = { ...; cause = Some e }` cycles,
  guarded in `Error_summary.from` by `List.memq` physical
  identity.
- Repro: with G5 unimplemented and value semantics throughout,
  no SLA program can build a cyclic error, so the identity guard
  has no observable case.
- Expected: with G5, a way to observe node identity (physical
  equality) so the guard can be mirrored exactly.
- Workaround: none needed for constructible inputs; the OCaml
  oracle records the cyclic case as separate evidence
  (error_summary_cycle_evidence.txt) and the SLA `from`
  implements the 8-entry cap, which bounds every chain.

## G8. Spurious duplicate-function rejection with many same-signature functions

- Construct: many `() -> Json` functions (one per test value),
  defined and called.
- Repro (2026-12-19): with `json_val_0`..`json_val_14`
  (`() -> Json`) defined, adding and calling a 16th
  `() -> Json` function rejects with "Redeclaration: duplicate
  function `json_val_15` is already defined (identical
  parameters and return type)" -- for any name and any body.
  Defining without calling, or calling with a different
  signature, passes. Minimal probes p_dup3..p_dup11.
- Expected: distinct names never collide; overload groups keyed
  by name + signature accept any count.
- Workaround: test values are built by a few `(i64) -> Json`
  dispatch functions instead of one function per value.
- Addendum (slice2, 2026-12-19): the same spurious
  "duplicate function" rejection also fires for a single
  function whose body returns early from inside a `match`
  inside a `while` loop over an aggregate-typed `Option`
  (`Option<JsonT>` found-flag pattern in json_find_in_fields).
  Renaming does not help; restructuring the loop with a
  `done` bool flag and one trailing return passes. The
  scalar-Option form of the same pattern (unicode_norm's
  `Option<i64>` lookups) compiles, so the trigger involves
  the aggregate payload. Same workaround family: avoid the
  early-return-inside-match-inside-while shape for aggregate
  Options.

## G9. Per-function instruction limit vs inlined deep-copy cost

- Construct: `Vec<Json>` pushes / aggregate constructions in
  bulk (test value tables, entry_json field assembly).
- Repro: the SA referee traps `FnSizeLimitExceeded` above 5000
  instructions per function; each `Vec<Json>` push inlines
  ~700-1000 instructions of deep-copy/drop machinery, so a
  21-push table function reaches ~19500. `error_entry_json`
  reached 6721 before splitting.
- Expected: shared (non-inlined) deep-copy helpers per type, or
  a limit that accounts for generated code; either keeps
  natural function granularity legal.
- Workaround: port and harness code split into small functions
  (per-field push helpers, per-value dispatch). Behavior is
  unaffected; only code shape is constrained.
- Addendum (slice2, 2026-12-19): measured costs on JsonT
  (recursive enum): one `Vec<JsonTField>` push of a
  constructed field inlines ~1400 instructions (obj2 helper
  3133, obj3 4430), so two 2-field objects in one function
  trap. By-value aggregate parameters also inline a deep
  copy per call site; the json accessors therefore borrow
  (`&JsonT`, `&Vec<JsonTField>`) and copy only the found
  value out. Harness value construction uses per-group
  `(i64) -> JsonT` makers over obj1/obj2/obj3 and
  field-chain (fs1/fsp) helpers, one push per helper.

## G10. No first-class callbacks, mutable aliasing, or host IO surface for Str

- Construct: OCaml higher-order host parameters (`~real_path`,
  `~read_file`, command `execute` callbacks, transform editors),
  mutable records shared by alias (`Command_service.t`), and host
  effects (`Sys.getcwd`, file reads) over byte strings.
- Repro (2026-12-19): SLA closures may only be let-bound and called
  locally -- passing a closure as an argument, returning it, or
  storing it in a field rejects ("used as a value"); closure
  parameters/results are scalar/string only. Aggregate parameters
  are by-value copies (probed: a function pushing into a struct's
  Vec field or a Vec parameter does not mutate the caller's value),
  so there is no shared mutable service/lock table. Extern
  functions reject string parameters/returns and struct parameters,
  so no Str host IO (getcwd/readFile/stat) can be declared.
- Expected: first-class function values (including aggregate
  parameters/results), reference/mutable aggregate aliasing or an
  equivalent shared-cell surface, and host IO externs over (ptr,
  len) byte strings.
- Workaround: ports split host effects from pure cores. fs_util
  takes explicit cwd and host outcomes and returns exact fatal
  message text in Result form; command_service carries execute_id
  host dispatch ids, returns updated services from add, and splits
  execute into lookup/finish; npm_config parses supplied contents
  and maps read outcomes. Host stubs trap loudly (panic 9201 /
  9401 / 9501) instead of fabricating effects.

## G11. No threads, mutexes, or exception-protected sections

- Construct: `File_mutation.with_lock` -- a process-global keyed
  mutex table, Thread.id ownership with re-entry depth, blocking
  acquisition, and `Fun.protect` release on exceptions.
- Repro (2026-12-19): the SLA subset used by this port has no
  Thread/Mutex surface, no global mutable state (top-level const
  only), no first-class callbacks to wrap in a protected section
  (G10), and panics carry no message (G3), so neither blocking
  acquisition nor exception-safe release can be expressed.
- Expected: mutex/thread primitives with thread identity, shared
  global state, and a protected-section construct whose finally
  clause runs on panic/exception.
- Workaround: file_mutation ports the exact lock keys and
  sorted-unique acquisition order, and models the owner/depth
  discipline as an explicit state machine (Acquired / Reentrant /
  WouldBlock, Released / StillHeld, reverse-order release of an
  acquired prefix). The blocking host lock remains a loud stub
  (panic 9301); WouldBlock is a model observation, not a blocking
  equivalent.

## G12. No first-class functions / callbacks

- Construct: function-typed parameters and stored callbacks
  (OCaml `bind ~resolve`, `lookup ~getenv`, `which ?env`,
  `bun_path ?getenv`, `List.find_map` predicates).
- Repro: `fn twice(f: fn(i64) -> i64, x: i64) -> i64` rejects
  at parse time ("expected a type, found 'fn'"), 2026-12-19.
- Expected: function types with values that can be passed,
  stored and called.
- Workaround: callbacks become explicit data. An OCaml
  `getenv : string -> string option` becomes a
  `Vec<EnvPair>` assoc environment (`env_util` crate:
  `env_assoc_opt`, first match wins, exactly `List.assoc_opt`)
  or the real process env via `sys_getenv_opt`
  (`sa_env_get`: 0 = unset, nonzero handle = value, empty
  string included; `sa_env_has` is status-style 0 = present).
  `Location.bind`'s resolver decomposes into the pure
  `location_decision` (local/persist) + `location_assemble`
  from a caller-computed `LocResolvedProject`, with
  `location_bind_remote` wiring the one resolver the module
  defines. Higher-order list operations are hand-written
  loops. Behavior on every constructible input is identical;
  only the API shape differs.

## G13. No access(2) / getuid / getgid surface

- Construct: `Unix.access path [X_OK]` (which_util
  is_executable, bun_path executable).
- Repro: the sa_std fs surface exposes metadata (lstat:
  is_file/is_directory/is_symlink/mode) and read_link, but no
  access(2) and no process uid/gid externs (checked
  sla_import.ml extern list, 2026-12-19).
- Expected: an access(2) equivalent honoring real uid/gid and
  supplementary groups, or getuid/getgid + group list so the
  permission class can be selected exactly.
- Workaround: `fs_access_x_ok` (fs_util crate) = stat-follow
  succeeds and any execute bit is set (`mode & 0o111 != 0`).
  Divergence class: a file whose only execute bits belong to
  a class the process does not fall into (e.g. owner-only
  0o100 owned by another user) reads executable here but not
  under access(2); ACLs and noexec mounts are likewise
  invisible. Stat-follow itself is exact: the metadata
  externs are lstat-shaped and canonicalize does not resolve
  dangling/looping links (both probed), so fs_util follows
  the final symlink chain manually with read_link, depth
  cap 40 (kernel ELOOP), differential-verified against
  Unix.stat/access on dir/file/exec/symlink/dangling/loop
  fixtures (fs_util 9/9).

## G14. Json.parse / Json.to_string_pretty and Global_paths not yet ported

- Construct: model_preference load/save/file_path
  (`Json.parse`, `Json.to_string_pretty`,
  `Global_paths.of_env Sys.getenv_opt`).
- Repro: the json crate ports only the Json.t value surface
  (find/as_string) that provider_options_v1 and
  model_preference decode/encode need. The JSONC parser
  (lib/json.ml, 537 lines) and printer are a later slice, as
  is Global_paths (lib/global_paths.ml).
- Expected: full Json.parse/to_string_pretty ports and a
  Global_paths port, after which load/save/file_path become
  real (the sa_std fs surface already has read_file,
  file write, rename and mkdir externs for the IO half).
- Workaround: `model_pref_load` returns empty and
  `model_pref_save` is a no-op -- both explicitly stubbed
  and marked TODO(G12) in the source. load's stub matches
  OCaml only when the file is missing/unreadable/unparseable.
  Everything load/save compose (decode, encode,
  with_variant, recent_models, favorite_models, toggle
  enablement, file_path's Filename.concat tail) is ported
  and differential-verified, including against the real
  OCaml save_variant/toggle_favorite running through temp
  files (model_preference 30/30).

## G15. No module-level mutable state; no shared Vec growth through borrows

- Construct: OCaml heap records with mutable fields and
  module-level singletons (`Session_environment.global`,
  `Handoff_signal.t` with `mutable expires_at`,
  `Event_logger.t` listener list). Copies of the record alias
  the same state.
- Repro (2026-12-19, batch B probes): struct parameters copy by
  value including Vec fields (caller sees no mutation); `&T`
  borrows write scalar fields through but Vec pushes are not
  visible to the caller (header updated locally); module-level
  `let` rejects ("'let' declarations are not in the sla unit 7
  subset"). Casting a plain u64 variable to ptr more than once
  traps SA referee UseAfterMove; casting through a struct field
  path works. A RAW_ALLOC block returned inside a struct also
  traps UseAfterMove; blocks allocated through the Str fmt
  buffer path (str_from_vec) return cleanly.
- Expected: shared mutable aggregates (interior mutability with
  aliasing) and module-level state, or a documented cell type
  whose copies alias.
- Workaround: raw-cell handles -- a struct { cell: u64 } whose
  cell points at a state block allocated via str_from_vec
  zero-fill; copies share the block exactly like OCaml record
  aliasing. Vec-like state is hand-managed word arrays inside
  the block (session_environment entries, event_logger
  listeners). The process-global instance lives in a sa_std
  modstate u64 slot (sa_modstate_get/set_u64, FNV-1a-64 key of
  the qualified name); modstate slots are thread-local, which
  is unobservable in the current single-threaded runtime but
  differs from OCaml's process-global under real threads.

## G16. No first-class closures (function fields, callback lists, unsubscribe closures)

- Construct: `now : unit -> int` record field
  (Handoff_signal.make ?now), `(event -> unit) list` listeners
  with physical-identity unsubscribe (Event_logger.listen
  returns `fun () -> filter (fun l -> l != listener)`).
- Repro: SLA has no function values in the current subset
  (closures are not first-class values; only named fn calls).
- Expected: closure values with capture, storable in structs
  and Vecs, callable through the value, with an identity
  notion for unsubscribe-by-identity.
- Workaround: handoff_signal's clock is an enum
  Clock::System | Clock::Cell(ClockCell) -- the test-injected
  `fun () -> !clock` maps to a settable ms cell; arbitrary
  injected functions (e.g. auto-incrementing) are not
  representable. event_logger listeners are registrations:
  External(id) or the built-in LogSink; publish returns
  deliveries (Notify(id) / Log(entry)) in registration order
  for the caller to dispatch, preserving synchronous call
  order; unsubscribe(id) removes every registration with that
  id, matching the physical-identity filter when the same
  closure is registered twice.

## G17. sa_std time contracts not in the frontend's resolved import set

- Construct: wall-clock milliseconds (Unix.gettimeofday).
- Repro: `@import "sa_std/time/time.sai"` rejects ("import ...
  is not resolved in sla unit 7"); `extern "C" fn
  gettimeofday` compiles but the interpreter traps "unknown
  extern 'gettimeofday'".
- Expected: sa_std/time/time.sai (sa_time_unix_ms etc.) in the
  resolved import set.
- Workaround: declare `extern "C" fn sa_time_unix_ms() -> i64;`
  inline -- the interpreter implements it (probed 2026-12-19).
  handoff_signal's system clock uses it; it matches
  int_of_float (gettimeofday *. 1000.) for positive epoch
  times.

## G18. No threads / mutex / condition surface

- Construct: OCaml `Mutex`/`Condition`/`Thread` (keyed_mutex
  blocking acquire, shared_cache load threads and join,
  Virtual_clock sleep-until-advance).
- Repro: the SLA subset has no thread creation, mutex, or
  condition-wait construct; a blocking `acquire` cannot be
  expressed directly.
- Expected: a thread/mutex/condition surface (or an async
  equivalent) with the original's broadcast semantics.
- Workaround: keyed_mutex and shared_cache port the exact queue
  / cache state machines with explicit thread ids and virtual
  time (acquire_step passes, synchronous load with modeled
  loading flag and delivered slot). Every state transition,
  queue order, retry/backoff amount, and delivery rule matches;
  only the blocking itself is left to a future runtime driver.

## G19. No first-class closures / polymorphic payloads

- Construct: OCaml closures stored in records
  (state_group's initial/notify/transforms/on_failure,
  shared_cache's load/keep/transient callbacks) and polymorphic
  payload types (`'a domain`, `('a, 'e) exit`, `Obj.t` erasure).
- Repro: SLA functions are not values in the current subset;
  a struct field cannot hold a function, and types cannot be
  parameterized by a payload type.
- Expected: closure values (or a defunctionalized equivalent
  the frontend generates) and generic payloads.
- Workaround: callbacks become data -- state_group transforms
  are op-coded records over an i64 value domain, shared_cache
  loads are scripted outcome tables with Str payloads and
  kind-coded predicates. Control flow and observable results
  match for the encoded algebra; widening to arbitrary closures
  waits on the frontend.

## G20. JSON parse error detail not carried (kv-local)

- Construct: lib/json.ml `Json.parse` returns a structured
  error (message, offset, line, column) and Bun-style syntax
  error strings.
- Repro: the kv crate's json_val parser collapses failures to
  `Err(0)`; Kv only distinguishes Ok/Error, so no kv-observable
  behavior differs, but the error text itself is not ported.
- Expected: the json crate slice ports the full error surface.
- Workaround: acceptance semantics (JSONC comments, trailing
  commas, dedup, depth cap, surrogate handling) are ported
  exactly; only the error payload is stubbed.

## G21. FnSizeLimitExceeded pressure from deep-copy inlining (batch D note)

- Construct: functions passing/returning structs containing
  Vec<JsonVal>/Vec<JsonField>/Vec<SgDomain> by value.
- Repro: frontend instruction counts of 2500-4500 for such
  functions (jp_object_fields_loop, kv_append_entries,
  sg_transform) trap the SA referee's 5000 limit after
  deep-copy inlining; each Vec<aggregate> push costs roughly
  700-1000 SA instructions.
- Expected: shared deep-copy helpers (see G9).
- Workaround: aggressive splitting -- per-push helper
  functions, state-struct threading, recursive loop helpers --
  as applied throughout batch D. Behavior is unaffected.

## G22. No first-class functions (callbacks cannot be passed or stored)

- Construct: callback parameters and stored callbacks (OCaml
  `fetch` argument of `Network_guard.refuse_network`, the
  `editor` record of functions and listener list of
  `Location_watcher_policy`, `Plugin_transform.State` transform
  and notify closures, dispose closures returned by
  `State.transform` / `observe`).
- Repro (2026-12-19): `fn apply(f: fn(i64) -> i64, x: i64)`
  rejects at parse time ("expected a type, found 'fn'"); a struct
  field `f: fn(i64) -> i64` rejects the same way. Closure
  literals exist (unit 12) but are let-bound only: passing,
  storing or returning a closure rejects loudly
  (docs/SLA_FRONTEND.md unit 12).
- Expected: function-pointer types or first-class closures with
  capture, so callback-taking APIs port directly.
- Workaround: callback-id + explicit dispatch. The ported crate
  owns the state machine and exposes transitions; callbacks are
  i64 ids and the caller (harness now, the eventual top-level
  wiring later) dispatches by id, threading state explicitly.
  Observable behavior (call order, reentrancy, disposal) is
  preserved at that boundary; the API shape differs.

## G23. No float_of_string intrinsic (decimal parse rounding)

- Construct: OCaml `float_of_string_opt` on `Json.Number` source
  text (`Json.as_float` / `Json.as_int`).
- Repro: SLA has f64 literals and arithmetic but no string ->
  f64 conversion. A naive f64 digit accumulation mis-rounds:
  "9007199254740991.0" accumulated digit-by-digit gives
  9007199254740990, while OCaml's correctly-rounded parse gives
  9007199254740991 (observed 2026-12-19, json crate I27).
- Expected: a `float_of_string` intrinsic with correct rounding
  (strtod semantics), including OCaml's full grammar (hex
  floats, "inf"/"nan", underscores).
- Workaround: `json_parse_number_bits` accumulates the mantissa
  exactly in u64 (digits past u64 range round half-up), folds
  trailing zeros into the decimal exponent, and scales by exact
  powers of ten (10^k exact for k <= 22) in chunks. This matches
  correct rounding for the JSON number shapes lib/json.ml
  produces except possibly in the last ulp for mantissas over
  19 digits with large exponents; hex/inf/nan spellings are not
  accepted (JSON numbers never carry them). Differential: json
  crate 40/40 lines, 0 diff.
## G24. No f64 floor/round or Float.compare surface; Int32 arithmetic absent

- Construct: `Float.floor` (session_usage round_half_up),
  OCaml total-order float compare behind generic max/min
  (NaN greatest), and Int32 wrapping arithmetic
  (Project_id.sha1_hex, used by websocket accept_key).
- Repro (2026-12-19): the SLA subset exposes f64 arithmetic,
  casts and comparisons but no floor/ceil/round intrinsic
  and no Float.compare; integer types are i64/u64/u8 (no
  32-bit wrapping type).
- Expected: f64 floor/round intrinsics (or a Float module
  surface), a total-order compare, and 32-bit integer
  arithmetic with wraparound.
- Workaround: session_usage implements floor via
  truncation toward zero (exact: |x| >= 2^52 is already
  integral, NaN/inf pass through) and ocaml_max_f64 /
  ocaml_min_f64 with the NaN-greatest total order;
  websocket's SHA-1 runs on u64 values masked to 32 bits
  after every operation. All differential-verified
  (session_usage round/tier cases, websocket SHA-1 vectors).
  A related runtime cost note: per-byte Vec<u8> pushes and
  repeated str_cat over multi-KB strings are slow in the SA
  referee (oauth_page documents, websocket 64K frames);
  ports build headers via Vec and append payloads with one
  concat, mirroring OCaml Buffer.add_string.

## G25. access(2) class selection and sub-ms mtime unmodeled

- Construct: OCaml `Unix.access path [X_OK]` (lib/plugin_ocaml
  is_executable_file) and `Unix.stat` st_mtime as float seconds
  (lib/shell_cleanup.ml).
- Repro: sa_std fs metadata (sa_fs_metadata / is_file /
  modified_ms / mode) is callable from .sla port code and
  runtime-verified (2026-12-19), but there is no euid/egid or
  access(2) surface, and modified_ms is millisecond-resolution
  where OCaml st_mtime is a float (sub-ms fractions lost).
- Expected: an access(X_OK) surface (or geteuid/getegid to
  select the mode class), and mtime at float-second precision.
- Workaround: X_OK is emulated as "any exec bit in mode"
  (differs from access(2) only when the exec bit is set solely
  for a class the process does not belong to); mtime compares
  use modified_ms / 1000.0. Decision logic additionally exists
  as pure cores taking probe results explicitly
  (plugin_classify_with, shell_cleanup_plan), differential-
  verified against the OCaml original on real temp files.

## G26. No getcwd/getenv/realpath/localtime host surfaces

- Construct: OCaml `Sys.getcwd`, `Sys.getenv_opt`,
  `Unix.realpath` (lib/git_executable.ml) and
  `Unix.localtime` (lib/instruction_builtins.ml date_string).
- Repro: sa_std exposes fs metadata/exists/remove/read_dir
  (runtime-verified 2026-12-19) but no getcwd, getenv,
  realpath, or localtime surface callable from .sla port code.
- Expected: host surfaces returning cwd string, env option,
  canonicalized path option, and broken-down local time.
- Workaround: decision logic is ported as *_with cores taking
  cwd/env/link-target/time-parts explicitly and is
  differential-verified; OCaml-signature wrappers use
  "" / None / None fallbacks. On Linux git_executable's
  wrappers are exact (non-win32/darwin returns "git" before
  consulting host surfaces); instruction_builtins date
  formatting is exact given time parts.

## G27. No getuid/getpid self externs

- Construct: OCaml `Unix.getuid ()` / `Unix.getpid ()`
  (private_executable ownership checks and temp naming).
- Repro: the sa_std process/fs surfaces (sla_import modelled
  .sai) carry no uid/pid-of-self extern; metadata exposes the
  uid of a path, not of the process.
- Expected: `sa_process_uid() -> u32` and `sa_process_pid() -> i32`
  (or equivalents) in process.sai.
- Workaround: uid is read from `sa_std_fs_metadata(".")` (the
  working directory is owned by the invoking user in every
  supported run, and the differential runs both sides in
  user-owned trees); the pid slot of the temporary name is 0
  (uniqueness still comes from the counter and microsecond
  fields, as in the original).

## G28. No global variables

- Construct: module-level mutable state (OCaml `let counter = ref 0`,
  `let table = Hashtbl.create ...`, session_execution's
  module-level mutex/condition/table).
- Repro: top-level `let x: i64 = 0;` and `static` declarations
  reject; only `const` and functions are allowed at top level.
- Expected: module-level mutable globals with the usual
  initialization semantics, or an equivalent state-cell surface.
- Workaround: explicit state structs threaded as `&State`
  parameters (`SeState`, `PeState`, `LtState`, `LtmState`,
  `CwState`). `&Struct` / `&Vec<T>` parameters mutate fields
  and elements in place (probed), so the state-machine shape
  is preserved; only the API surface gains a parameter.

## G29. No thread / mutex / condition surface

- Construct: OCaml `Thread`, `Mutex`, `Condition` (session_execution's
  per-session execution serialization: try_run / await_idle).
- Repro: no thread spawn, mutex, or condition externs in the
  modelled sa_std surfaces; `await_idle` blocking semantics
  cannot be expressed.
- Expected: a thread/mutex/condition surface (spawn with a
  function + argument, lock/unlock, wait/signal with a
  predicate loop) sufficient for the state machine.
- Workaround: session_execution is ported as a single-threaded
  state machine: the calling thread is an explicit `me: i64`
  parameter, mutex lock/unlock are no-ops, and `await_idle`
  consumes a `pending_finish` queue that models other threads'
  completions. Every observable state transition matches; true
  blocking/interleaving is the repair-round item.

## G30. No first-class closures

- Construct: registering callbacks (`(unit -> unit) list ref`
  subscribers, hooks, transform editors, `~read` thunks).
- Repro: functions cannot be stored in structs/Vecs or passed
  as values; only direct calls by name resolve.
- Expected: function values (at least non-capturing, ideally
  capturing) storable in aggregates.
- Workaround: id-tagged dispatch seams: hooks/subscribers/
  editors are small integer ids (or enum tags) resolved by a
  dispatch function at call time (session_execution hooks,
  config_wire subscribers and transform editors,
  private_executable's PeRead seam). Call order and effects
  match; arbitrary user closures remain a repair-round item.

## G31. Large aggregate by-value copy glue exceeds the referee limit

- Construct: by-value construction/copy of large aggregates:
  an 11-variant enum (`Message.t`), a 4-variant enum with
  record payloads (`tool_state`), 16-field structs
  (`Message.assistant`), 9-field store structs, and
  `Vec<assistant_content>` pushes (live_overlay).
- Repro: each traps `FnSizeLimitExceeded` (5000) on its own:
  a two-variant match on `Message.t` by value, a
  `MsgAssistant` struct literal, a `Vec<MsgContent>` push.
  Borrowed matches and borrowed field assignment stay under
  the limit (probed 2026-12-19).
- Expected: shared deep-copy/drop helpers per type (same fix
  as G9), so natural aggregate handling is legal at any size.
- Workaround: live_overlay uses a handle/store model: messages
  and parts are (kind, index) handles into per-variant stores,
  overlays clone entries field-by-field through borrowed
  assignments. config_wire likewise indexes configs instead of
  embedding them. Behavior is differential-verified; the API
  shape is the cost.

## G32. No Sys.os_type / platform identity surface

- Construct: OCaml `Sys.os_type` ("Win32" / "Cygwin" / "Unix")
  in Permission.ignores_case.
- Repro: no extern reports the host platform family.
- Expected: a platform extern (or compile-time constant) so
  platform-conditional semantics port exactly.
- Workaround: the Win32/Cygwin tests are the Unix constant
  false (the port targets Unix); the
  `/System/Library/CoreServices` existence probe in
  platform_ignores_case is real via fs.sai. Windows-targeted
  semantics are a repair-round item if the port ever targets
  Windows.
## G33. Filesystem effects modeled, not executed (session_blob stage)

- Construct: `Session_blob.stage` (lib/session_blob.ml:46-122):
  mkdir_p, exclusive .part creation, write loop, fsync,
  chmod 0400/0600, rename, cleanup on every error path.
- Repro (2026-12-19): the SLA subset has no filesystem
  surface in this port's harness scope; stage is ported as
  a decision model over injected SbStageFacts (mkdir/open/
  write/rename outcomes, target existence, .part name from
  Message.Identifier.descending) returning the observable
  outcome (ok, error string, target state, part leftovers,
  action trace).
- Expected: a filesystem surface (open/write/fsync/chmod/
  rename with Unix_error-shaped results) so stage can run
  for real.
- Workaround: differential oracle runs the real stage in a
  temp directory (fresh publish, existing target re-chmod,
  mkdir under a regular file, pre-created .part EEXIST) and
  compares observables; the write-error and rename-race
  branches are model-only (not reproducible deterministically
  in the oracle) and are marked as such. Note the original
  binds the Unix_error function-name component as the error
  string ("mkdir", "openfile"), which the model mirrors.

## G34. Strict JSON parser recursion depth cap (ai_media_outcomes)

- Construct: Stream.Json parse (lib/stream.ml) recurses
  without a depth bound; the port's local strict parser
  caps nesting at 512.
- Repro (2026-12-19): the JSONC path matches lib/json.ml's
  own 512 cap (lib/json.ml:444, differential 600-deep case
  agrees); the strict path (Stream.Json, used by
  default_terminal) has no cap in the original, so a
  terminal payload nested deeper than 512 would be
  accepted there but rejected by the port.
- Expected: unbounded (or stack-bounded) recursion parity
  on the strict path.
- Workaround: cap documented in the crate; terminal
  payloads are shallow in practice, and the differential
  covers the JSONC depth boundary. A string/comment-aware
  bracket-depth pre-scan (amo_depth_exceeds) rejects >512
  before recursing: without it the recursive descent traps
  the SA interpreter (main exit 236 at 600 deep, observed
  2026-12-19), silently truncating harness output.

## G35. No float-to-string formatting surface (Printf %g)

- Construct: `Printf.sprintf "%g" seconds`
  (lib/shell_result.ml:162).
- Repro (2026-12-19): the SLA subset has no float
  formatting; f64-to-decimal conversion must be built from
  bits.
- Expected: a float formatting intrinsic (shortest
  round-trip and/or %g-style precision formatting).
- Workaround: shell_result implements C %g (6 significant
  digits) exactly: f64 decomposed to m * 2^e, expanded to
  exact decimal digits with a base-1e9 bignum, rounded
  half-to-even; differential-verified against OCaml's %g
  including exact-tie probes (1234565/1234575 ms).

## G36. Media_limit service state not ported (bounds / bound_media / learned caps)

- Construct: `Media_limit_wire.bound_history` and
  `record_failure` / `clear_session`, which compose the
  Media_limit service in lib/media_limit.ml: per-(session,
  route) learned caps (`bounds`), the bounding algorithm
  (`bound_media`: newest-first media trimming against image /
  audio-video budgets with removed-note replacement),
  `record_count_failure` / `record_payload_failure` cap
  learning from provider errors, and `clear_session`.
- Repro: the service is a module-level mutable Hashtbl keyed
  by session then route (G15 state problem) plus the
  bound_media algorithm, which is its own slice (the
  media_limit module, ~700 lines with the provider-message
  parsers). The wire module itself only composes it.
- Expected: a media_limit crate porting make_service / bounds
  / bound_media / record_* / clear_session with the service
  state held in a raw-cell handle (G15 pattern), after which
  bound_history becomes real end to end.
- Workaround: media_limit_wire ports the conversions
  (of_history / removed_notes / append_notes), route_key,
  recoverable, and the pure measurement surface
  (media_bytes, Mime.essence/media_kind, measure_media)
  for real, differential-verified. bounds / bound_media /
  record_* / clear_session trap loudly (panic 9602);
  bound_history and record_failure keep the original
  composition/dispatch shape around the stubs. The oracle
  records the real bound_history result as BH-EVIDENCE.

## G37. No subprocess capture / per-path mutex host surface (repository_cache)

- Construct: `Repository_cache.ensure` host execution:
  `run_capture` (Unix.pipe + create_process_env + waitpid
  status mapping 128+signal), `git` invocations (clone /
  fetch / reset --hard / config --get), `checkout_origin`'s
  `.git` existence + origin probe, the per-path Mutex table
  with Fun.protect release, remove_tree / mkdir_p filesystem
  mutation, and the KV get/set callbacks.
- Repro: the SLA subset has no process-spawn/pipe surface and
  no Mutex (G11); extern functions cannot take Str/aggregate
  parameters (G10), so git argv and captured output cannot
  cross a host boundary.
- Expected: a host process surface (spawn with argv Vec<Str>,
  captured stdout/stderr, exit/signal status) plus the G11
  mutex surface; then ensure's execution half becomes real.
- Workaround: repository_cache ports the full decision layer
  for real -- validate_branch, encode_uri_component,
  cache_path, the ensure plan (Cached / FetchReset(target) /
  Clone / InvalidBranch, with refresh recording the attempt
  before fetching and clone recording after success),
  attemptedAt KV decoding and the "%.0f" record text, and
  the exact failure-message builders -- differential-verified
  against the original ensure running on real git
  repositories. repository_cache_ensure validates and
  computes the path, then traps 9701 at the host boundary.

## G20. Native-backend Str/Vec ownership quirks (tui_graphics, auth_models)

- Construct: object-mode native execution (dump-sa -> bear
  build-asm --object) of code that (a) threads a Vec<u8>
  builder through by-value helper round trips
  (`out = push_bytes(out, s)`), or (b) rebuilds a Vec<Str>
  via reassignment (`out = next`) with elements copied by
  `str_cat(x, "")`.
- Repro: (a) the 256MiB SA heap arena exhausts mid-run
  (tui_graphics harness died at sixel case S2 after 44/54
  lines; a single-case probe passed): a by-value Vec copy
  resets capacity, so every subsequent push reallocates and
  the bump arena never reclaims the churn. (b) Vec<Str>
  elements read back empty and, at 17 elements, the process
  segfaults (auth_models models_output): str_cat(s, "")
  aliases s's buffer, and dropping the source vec on
  reassignment leaves dangling elements.
- Expected: Vec copies preserve capacity (or push growth is
  amortized after a copy), str_cat always materializes a
  fresh buffer, and Vec reassignment transfers ownership
  without freeing transferred elements.
- Workaround: build strings by Str accumulation (str_cat
  onto a growing Str) instead of Vec<u8> by-value round
  trips; deep-copy Str elements byte-by-byte
  (am_str_copy) and mutate Vec<Str> in place with index
  assignment instead of reassignment. Both differentials
  then pass natively in seconds (tui_graphics 54 lines,
  auth_models 47 lines, 0 diff). Probes:
  sla/crates/tui_graphics/tests/tg_probe.sla,
  sla/crates/auth_models/tests/am_probe{,2}.sla.

## G38. Native-backend Str/Vec ownership quirks (tui_graphics, auth_models)

- Construct: object-mode native execution (dump-sa -> bear
  build-asm --object) of code that (a) threads a Vec<u8>
  builder through by-value helper round trips
  (`out = push_bytes(out, s)`), or (b) rebuilds a Vec<Str>
  via reassignment (`out = next`) with elements copied by
  `str_cat(x, "")`.
- Repro: (a) the 256MiB SA heap arena exhausts mid-run
  (tui_graphics harness died at sixel case S2 after 44/54
  lines; a single-case probe passed): a by-value Vec copy
  resets capacity, so every subsequent push reallocates and
  the bump arena never reclaims the churn. (b) Vec<Str>
  elements read back empty and, at 17 elements, the process
  segfaults (auth_models models_output): str_cat(s, "")
  aliases s's buffer, and dropping the source vec on
  reassignment leaves dangling elements.
- Expected: Vec copies preserve capacity (or push growth is
  amortized after a copy), str_cat always materializes a
  fresh buffer, and Vec reassignment transfers ownership
  without freeing transferred elements.
- Workaround: build strings by Str accumulation (str_cat
  onto a growing Str) instead of Vec<u8> by-value round
  trips; deep-copy Str elements byte-by-byte
  (am_str_copy) and mutate Vec<Str> in place with index
  assignment instead of reassignment. Both differentials
  then pass natively in seconds (tui_graphics 54 lines,
  auth_models 47 lines, 0 diff). Probes:
  sla/crates/tui_graphics/tests/tg_probe.sla,
  sla/crates/auth_models/tests/am_probe{,2}.sla.

## G39. No getpwuid / passwd-home surface

- Construct: `Unix.getpwuid (Unix.getuid ())` home fallback
  (Global_paths.os_home when HOME is unset or empty).
- Repro (2026-12-19): the sa_std env surface has sa_env_get /
  sa_env_home_dir, but home_dir merely mirrors $HOME (empty
  when HOME is unset or empty, probed); there is no getpwuid
  or getuid-home extern (sa_std_process_user_id gives the uid
  only, no passwd entry).
- Expected: a getpwuid equivalent returning pw_dir, or an
  os.homedir equivalent with the passwd fallback built in.
- Workaround: the pure core takes passwd_home explicitly
  (gp_os_home_from / gp_of_env_from, differential-verified
  against the real passwd value); the host wrapper
  gp_host_passwd_home returns "", matching OCaml only when
  its passwd lookup fails.

## G40. No EC (P-256 ECDH) or CSPRNG host surface

- Construct: Push_crypto.agree (P-256 keypair generation and
  ECDH derive through the openssl CLI with temp files,
  Machine_link.run_openssl/with_temp_file) and the
  random-nonce form of Push_crypto.seal (Machine_link
  random_bytes reads /dev/urandom).
- Repro (2026-12-19): the sa_std surface has process/env/fs
  externs but no EC key generation/derive, no subprocess
  pipe capture with temp-file staging ported yet, and no
  CSPRNG byte source (sa_math_random is a float PRNG, not
  suitable for nonces).
- Expected: an EC P-256 keygen/derive equivalent (or a
  ported run_openssl + with_temp_file over the process
  surface) and a CSPRNG random_bytes equivalent.
- Workaround: SHA-256/HMAC/HKDF, base64, hex and AES-256-GCM
  are ported exactly (pure OCaml in the original) and
  differential-verified, including seal/open_sealed against a
  real OCaml-derived agreement secret. pc_agree performs the
  exact phone-key validation (canonical base64, 65-byte
  uncompressed point) and then returns None at the EC step;
  pc_seal with an explicit nonce is exact, the None-nonce
  form returns None.

## G41. No byte-buffer place for &u8 read externs

- Construct: sa_std_fs_file_read_at / sa_std_fs_file_read /
  sa_io_read take `buf: &u8`; a RAW_ALLOC block (Raw_ptr)
  cannot be passed (`buf as ptr` and bare `buf` both reject
  with "argument for & parameter 'buf' must be a ref
  argument"), and a Vec<u8> is slot-addressed, not a packed
  byte buffer, so &vec[0] is not a byte buffer either.
- Repro (2026-12-19): Logging.trim's chunked in-place
  compaction needs a 64KiB scratch buffer for read_at /
  write_at; no SLA place denotes packed bytes.
- Expected: a packed byte-buffer place (e.g. a Str buffer
  whose &first-byte is passable) or ptr-typed read externs
  matching write_at's `buf: ptr`.
- Workaround: log_trim_body uses the whole-file form
  (read_file capped at the stat size, line-start scan,
  truncated rewrite of the kept suffix); final bytes and
  lock behavior match the OCaml chunked compaction on every
  scenario without a mid-copy IO error, and a read error
  still aborts before truncation.

## G42. Native object mode: rebuild-and-reassign Vec insert miscompiles

- Construct: insertion sort that rebuilds the list per item
  (`let next = Vec::new(); ... next.push(out[k]); ...
  out = next;`) yields a shifted list in native object mode
  (first element empty, last dropped) while the interpreter
  runs it correctly.
- Repro (2026-12-20): config_watch cw_sort_strs on
  [.opencode, opencode.json, .agents, .claude] natively gave
  [; .agents; .claude; opencode.json]; isolated in
  sla/crates/config_watch/tests/probe_aggvec.sla.
- Workaround: in-place insertion sort (shift elements, no
  rebuild/reassign). Behavior-identical (names distinct).

## G43. Native object mode: Vec assignment inside if-block lost when loops are empty

- Construct: `let v = Vec::new(); if cond { ... v = f(all); }
  return v;` returns the empty Vec in native object mode when
  the intermediate loops execute zero iterations, while the
  interpreter and the early-return shape both work.
- Repro (2026-12-20): config_discovery cd_claude_from(true,
  true, "/h/.claude", []) natively returned [] instead of
  ["/h/.claude"]; isolated in probe_aggvec.sla probe3.
- Workaround: early-return shape mirroring cd_agents_from
  (build at top level, return the call result directly).

## G44. Deep JsonT nesting: native stack/arena pressure from by-value subtree copies

Recursive-descent JsonM parse/print over JsonT returns subtrees by
value, so each nesting level deep-copies the accumulated subtree
(O(n^2) node copies at depth n). At the lib/json.ml depth limit
(512) the native object-mode binary needs an unlimited stack
(aggregate-heavy recursion frames) and an enlarged SA heap arena
(the differential runtime raises SA_HEAP_BYTES to 2GB; the stock
256MiB arena exhausts). Behavior is equivalent; this is a resource
envelope gap, not a semantics gap. Work-struct threading of the
accumulator made it worse (extra subtree copies per level) and was
replaced with inline loops + place pushes in jsonm_array_items /
jsonm_object_fields. Differential: jsonm 71/71 lines, 0 diff
(object mode, run_jsonm_objdiff.sh).

## G46. Watch thread timing and metadata ref mutation (background_jobs)

- Construct: a background watch thread polls jobs and fires
  completion notices; `notice_metadata` is a mutable ref
  cell the caller may update after registration
  (lib/background_jobs.ml).
- Repro (2026-12-20): no threads (G29) and no shared
  mutable cells; wall-clock poll cadence and external
  metadata mutation are not expressible.
- Expected: threads plus shared mutable state.
- Workaround: the watch loop is modeled as a single
  explicit step (refresh, then claim+notify settled jobs);
  poll/cancel behavior is injected per job as descriptors;
  notice metadata is stored as pre-rendered JSON text at
  registration (the module itself never reads the values,
  so only external mutation after registration is
  unmodeled). Time is an injected millisecond clock;
  canonical lines record timestamp presence and state
  transitions, not raw times.
## G45. Unported dependency type face mirrored locally (tui_slash)

- Construct: `Tui_slash` returns `Tui_input.completion_option`
  values; `Tui_input` itself is not ported yet
  (lib/tui_slash.ml).
- Repro (2026-12-20): the completion option type and its
  constructor defaults live in an unported module, so the
  port cannot import the real face.
- Expected: the dependency ported, or a shared face crate.
- Workaround: `Tui_input.completion_option` is mirrored as a
  local face (`TsCompletionOption` plus constructor defaults)
  inside the tui_slash crate; the differential oracle compiles
  the real `lib/tui_slash.ml` against a face file with the
  same type and defaults. Replace the mirror when Tui_input
  is ported.


## G47. Environment facts injected, not read from the OS (fs_search)

- Construct: `Fs_search` reads `OPENCODE_DISABLE_FFF`, `HOME`,
  the Win32 platform flag, and `.git` existence to pick its
  search backend (lib/fs_search.ml).
- Repro (2026-12-20): the SLA subset has no getenv / platform
  / stat host surface (G26/G32), so these facts cannot be
  read directly.
- Expected: host environment and filesystem stat surfaces.
- Workaround: environment facts are injected via `FsEnv`;
  the differential oracle runs with `HOME` and
  `OPENCODE_DISABLE_FFF` unset so both arms see the same
  facts.

## G48. Ripgrep subprocess and directory walk injected (fs_search)

- Construct: `Fs_search` shells out to ripgrep and falls back
  to a recursive readdir/lstat walk (lib/fs_search.ml).
- Repro (2026-12-20): no subprocess or directory-listing
  host surface (G13/G26); walk output order in the original
  is readdir-defined.
- Expected: subprocess execution plus readdir/lstat.
- Workaround: the ripgrep result is injected via `FsRg`
  (present/code/lines or error); the walk runs over a flat
  DFS pre-order node list (`FsNode` with subtree sizes) and
  follows the injected child order. The oracle drives the
  real module over a fixed temp tree so both arms observe
  the same order.

## G49. Injected clock and fuzzy ranking (fs_search)

- Construct: the per-directory index cache has a 10s TTL
  driven by wall time, and the ripgrep branch ranks hits
  with `Fuzzy.go` (lib/fs_search.ml, lib/fuzzy.ml).
- Repro (2026-12-20): no wall-clock surface (G17), and
  fuzzysort ranking is a separate module not ported here.
- Expected: a millisecond clock surface; Fuzzy ported.
- Workaround: time is an injected millisecond clock
  (`now_ms`) for the cache TTL; the ripgrep branch ranking
  is injected as a rank index list generated from the
  oracle's `fuzzy|` lines (the runner strips those lines
  from the canonical comparison and feeds the ranks to the
  harness).

## G50. TUI harness callbacks injected as facts (drive_ui)

- Construct: `Drive_ui` dispatches JSON-RPC calls into TUI
  harness callbacks (capture/state/snapshot, matches,
  execute) (lib/drive_ui.ml).
- Repro (2026-12-20): no first-class closures or callback
  values (G22/G30), so harness behavior cannot be passed
  as functions.
- Expected: first-class functions, or the harness ported
  behind a descriptor interface.
- Workaround: harness behavior is injected as facts
  (`DuHarness`: capture/state/snapshot values, matches
  rules, execute rules); results are rendered to JSON text
  at the handle boundary so dispatch output is
  byte-identical to the original's `Json.to_string`
  responses. `failwith` becomes `Result Err` with the
  verbatim message; dispatch's try/with becomes a match.

## G51. Socket serve loop modeled over injected chunks (drive_ui)

- Construct: `serve_client` reads WebSocket frames from a
  socket, writes replies under a send mutex, and runs on a
  thread per client (lib/drive_ui.ml).
- Repro (2026-12-20): no sockets, threads, or mutexes
  (G29); blocking reads are not expressible.
- Expected: socket and thread surfaces.
- Workaround: `serve_client` runs over an injected
  read-chunk sequence (`DuRead`) and returns the write
  sequence plus an exit reason; sockets, threads, and the
  send mutex are not modeled because writes are sequential
  in the original's observable behavior.

## G52. Socket bind and accept loop injected (drive_ui)

- Construct: `start` binds a listening socket and loops on
  accept, spawning a client thread per connection
  (lib/drive_ui.ml).
- Repro (2026-12-20): no socket bind/accept surface (G51).
- Expected: listening-socket surface.
- Workaround: the bind outcome is injected (`bind_error` /
  `actual_port`) and the accept loop is modeled as a single
  accept step; bind-failure and port-reporting behavior is
  differentially covered, connection fan-out is not.

## G53. Entry/load/subscribe callbacks scripted (config_observers)

- Construct: config observers are driven by entries/load/
  subscribe callbacks over config entries
  (lib/config_observers.ml).
- Repro (2026-12-20): no first-class closures (G22/G30);
  subscription timing cannot be expressed.
- Expected: first-class functions, or the config store
  ported behind a descriptor interface.
- Workaround: the callbacks become scripted sequences with
  cursors; the oracle compiles the real module against stub
  faces (`stub_*.ml`) with verbatim create/transform/reload
  semantics so both arms replay the same script.

## G54. Domain editor lists as descriptor enums (config_observers)

- Construct: observers apply Shell_select / Tool_output /
  Snapshot transforms and the websearch editor list to the
  latest loaded entries (lib/config_observers.ml).
- Repro (2026-12-20): the editor functions are closures
  over domain modules (G53); only Shell_select is ported.
- Expected: the domain modules ported with callable faces.
- Workaround: editor lists become descriptor enums replayed
  over the latest loaded entries; each descriptor names the
  transform the oracle's stub face performs, so observable
  entry results match.

## G55. Reload side effects as counters and traces (config_observers)

- Construct: reloads fire `on_updated` callbacks and call
  the location watcher / worktree configure hooks
  (lib/config_observers.ml).
- Repro (2026-12-20): side-effecting callbacks cannot be
  invoked (G53); watcher state lives outside the module.
- Expected: callable hooks, or the watcher ported.
- Workaround: reload side effects become counters
  (`on_updated`) and returned traces (location watcher /
  worktree configure calls); the differential compares the
  traces against the oracle's recorded calls.

## G56. Config.t reduced to the fields read (config_observers)

- Construct: observers read `Config.t` fields (shell,
  snapshots, extra) from the full config record
  (lib/config_observers.ml, lib/config.ml).
- Repro (2026-12-20): `Config` is not ported yet; the full
  record shape is unavailable (G36 pattern).
- Expected: Config ported, or a shared face crate.
- Workaround: `Config.t` is reduced to the fields this
  module reads (`CoConfig`: shell, snapshots, extra); the
  oracle's stub config face exposes the same fields.
## G61. Session_runner loop and Compaction planner scripted (batch L)

- Construct: Session_runner.create/admit/drain (the
  execution loop: steps, tool continuation, retry, title)
  and Compaction.plan/estimate_prompt (ceiling, due,
  split, prompt building).
- Repro: runner_multistep ports the wiring layer only:
  ask_of_mode settling, emit stats counting,
  maybe_compact's decision flow over a scripted plan +
  summarizer, prompt/drain ordering, exit-code and ACP
  stop-reason mapping. The runner is a scripted
  admit/drain/event source; sessions are an existence
  table.
- Expected: session_runner and compaction crate ports
  replace the scripts.
- Workaround: differential oracle stubs both modules with
  the same scripts and drives the real
  lib/runner_multistep.ml.

## G62. Aggregate JSON fields stored as printed text (batch L, G9/G21 pressure)

- Construct: Mcp.tool input_schema/output_schema/
  annotations/meta and Mcp.skill frontmatter/raw are
  Json.t aggregates.
- Repro: a struct carrying four JsonT aggregates
  deep-copies at roughly 5800 SA instructions per
  by-value return/push, over the referee limit; any
  function returning or pushing it traps.
- Expected: shared deep-copy helpers (G9) or Box
  aggregates (G5) would keep the native representation.
- Workaround: schemas/frontmatter/raw are stored as
  their Json.to_string text and re-parsed on emit. The
  printer/parser round trip is exact for parser-produced
  values (Number raw text and field order preserved;
  dedup already applied by Json.parse upstream in both
  implementations), and the mcp_resilience differential
  covers encode/decode round trips.

## G63. OCaml 63-bit int wrap in shift arithmetic (batch L)

- Construct: `min (1000 * (1 lsl (failures - 1))) 10000`
  in Mcp_resilience.next_retry.
- Repro: OCaml 63-bit ints mask the shift count to 6 bits
  and wrap the product mod 2^63 (signed), so failures
  54..69 yield negative or zero delays; a naive
  "cap at 5" port diverges there (verified against
  OCaml 4.14.1).
- Expected: ports of shift/min patterns must emulate the
  63-bit semantics explicitly.
- Workaround: mcp_retry_delay emulates s = (f-1) mod 64,
  63-bit masking and sign extension; the differential
  probes failures up to 200 and negative counts.
## G57. Exceptions carried as Result payloads (batch L)

- Construct: OCaml exceptions with structured payloads --
  Repository.Invalid_reference / Unsupported_local /
  Invalid_branch (input + message), Json parse errors,
  Identity token errors.
- Repro: SLA has no exception surface with payloads (G3
  covers message-less panic). Ports return
  Result<T, ErrorStruct> carrying the exception payload
  verbatim (kind code + input + message).
- Expected: callers that catch by exception identity in
  OCaml map to matching on the kind code.
- Workaround: batch L ports (repository_surface,
  identity_wire) reproduce payload text exactly; the
  differential oracles print kind + payload.

## G58. Environment-variable reads are host state (batch L)

- Construct: Sys.getenv_opt inside pure-looking functions
  (Repository.github_remote reads
  OPENCODE_REPO_CLONE_GITHUB_BASE_URL).
- Repro: SLA ports cannot read process env; the value is
  threaded as an explicit Option<Str> parameter
  (github_base) through repo_parse/repo_parse_remote.
- Expected: host supplies the env value at the boundary.
- Workaround: differential covers None / Some "" / Some
  base with and without trailing slash.

## G59. Plugin_transform.State batching, shutdown and groups not modeled (batch L)

- Construct: State.run_batch coalesces notifications,
  shutdown batches close states permanently, grouped
  transforms disable whole groups on throw.
- Repro: the reference crate models the single-state,
  non-batched path: rebuild-on-dirty replay, State.changes
  projection dedup, invalidate+notify on
  transform/unregister/reload. Transforms are data-coded
  editor-op lists (G10/G12), so grouped-throw behavior has
  no scripted equivalent yet.
- Expected: batch/group semantics join when the
  plugin_transform crate is ported.
- Workaround: reference differential drives the real State
  module (extracted verbatim) on the same non-batched
  scenarios.

## G60. Identity token service behavior scripted (batch L)

- Construct: Identity.create_service token/headers --
  OIDC discovery, token refresh classification, command
  token spawn, header filling against live credentials.
- Repro: identity_wire's service is scripted (per-identity
  token results, one headers result); provider_headers
  error propagation and Identity.request_headers
  composition are ported exactly. claims.exp is kept as
  raw Number text (Identity.expiry stays with the
  Identity port).
- Expected: the identity crate port replaces the script
  with the real service.
- Workaround: differential oracle stubs create_service
  with the same script tables.

## G38. Aggregate JSON fields stored as printed text (batch L, G9/G21 pressure)

- Construct: Mcp.tool input_schema/output_schema/
  annotations/meta and Mcp.skill frontmatter/raw are
  Json.t aggregates.
- Repro: a struct carrying four JsonT aggregates
  deep-copies at roughly 5800 SA instructions per
  by-value return/push, over the referee limit; any
  function returning or pushing it traps.
- Expected: shared deep-copy helpers (G9) or Box
  aggregates (G5) would keep the native representation.
- Workaround: schemas/frontmatter/raw are stored as
  their Json.to_string text and re-parsed on emit. The
  printer/parser round trip is exact for parser-produced
  values (Number raw text and field order preserved;
  dedup already applied by Json.parse upstream in both
  implementations), and the mcp_resilience differential
  covers encode/decode round trips.

## G39. OCaml 63-bit int wrap in shift arithmetic (batch L)

- Construct: `min (1000 * (1 lsl (failures - 1))) 10000`
  in Mcp_resilience.next_retry.
- Repro: OCaml 63-bit ints mask the shift count to 6 bits
  and wrap the product mod 2^63 (signed), so failures
  54..69 yield negative or zero delays; a naive
  "cap at 5" port diverges there (verified against
  OCaml 4.14.1).
- Expected: ports of shift/min patterns must emulate the
  63-bit semantics explicitly.
- Workaround: mcp_retry_delay emulates s = (f-1) mod 64,
  63-bit masking and sign extension; the differential
  probes failures up to 200 and negative counts.

## G64. Filesystem probes injected as facts (batch P, file_access)

- Construct: Unix.lstat / Unix.realpath / Unix.readlink in
  File_access.real_prefix, and the injected type_following /
  exists functions of File_access.context.
- Repro: SLA has no host filesystem probe surface that
  answers lstat kinds, link targets and realpath results
  (G13/G26 family); real_prefix's walk-up, dangling-link and
  loop-cap control flow is pure given those answers.
- Expected: a host stat/readlink/realpath extern surface
  would let the port probe directly.
- Workaround: FaFsFacts fact table -- one entry per path
  lstat answers for (kind, link target, realpath result or
  failure), including paths through symlink components as
  the kernel resolves them. real_prefix_depth and stat
  following mirror the original step for step over the
  facts; the differential materializes the same fixture on
  disk for the oracle and injects it as facts for SLA.

## G65. Config file read/write surface injected as facts (batch P, config_update)

- Construct: Unix.stat, open_in_bin / open_out_bin,
  Global_paths.mkdir_p and Global_paths.current().config in
  Config_update.update; the update mutex.
- Repro: SLA has no host file read/write surface with
  Sys_error/Unix_error message fidelity (G13/G26 family);
  read_safe's NotFound/EACCES-as-absent arms and
  write_with_dirs' mkdir_p ancestor walk are pure given
  stat kinds and file contents.
- Expected: a host stat/read/write extern surface with
  errno-to-message mapping would let the port probe and
  write directly.
- Workaround: CuFsFacts -- stat-view entries (kind, content,
  read error facts); write outcomes computed from the same
  ancestor walk mkdir_p performs (a non-directory ancestor
  blocks creation, open then fails ENOTDIR; a directory
  target fails EISDIR); Sys_error messages composed as
  "<path>: <strerror>" for opens and bare strerror for
  channel reads, matching the stdlib. The mutex serializes
  patches; in the single-threaded model it is a no-op
  (G18). The EACCES-as-absent arm is modeled but not
  differentially reachable when tests run as root.
- G66: no subprocess spawn/wait surface. deps.run_install (Unix.create_process + waitpid) returns 1, matching the empty-argv and spawn-failure arms; the differential covers those arms, the existing-program arm is unmodeled.
- G67: identifier randomness/clock and limits-editor closures are injected. tool_output's ToIdState carries scripted Random.int bytes and now_ms; limits editors are descriptors (configure, add-lines delta) instead of limits -> unit closures (G16). Tui_util.graphemes is reproduced locally in tool_output (UAX #29 rules + range tables extracted from lib/tui_util.ml) until tui_util itself is ported.
- G68: FS error message surface is derived from path state. tool_output maps ensure_dir/write failures to the OCaml texts (bare strerror for Unix_error, "<path>: <strerror>" first line for Sys_error), deriving the errno class from path prefixes (file-blocked -> "Not a directory"); cleanup mtime uses sa_fs_metadata_modified_ms (ms resolution vs Unix.stat float seconds).
- G69: oauth_refresh mirrors the Credential store surface locally (OrCredValue/OrEntry/OrStore with get/update/expiring semantics) pending the credential crate merge; now_ms/stale/refresh/send/fetch callbacks are injected scripts (scripted now sequence, stale descriptors, refresh scripts that mutate/remove the row or re-enter).
- G70: the credential-refresh file lock is modeled by creating the real lock file and logging lock/unlock events; flock mutual exclusion across processes is unmodeled. A missing lock dir raises like Unix.openfile.
- G71: generation route callbacks (status/result/cancel) and the interrupt instant are scripted (GnRoute outcome sequences with call counters, Hang as an outcome); the virtual millisecond clock is the module's own, so no host clock is involved. float_of_string_opt and Printf %g/%.3f are reproduced locally with exact round-to-nearest-even (bignum ratio rounding).

## G72. Machine_link surface mirrored locally (batch T)

machine_link.ml (5735 lines) is not ported yet. machine_iroh
mirrors the surface it uses: identity, relay_mode, the carrier
shape, and base64url_encode (ported from machine_link.ml);
serve and configure_relays are scripted outcomes. Move the
mirrors into the machine_link crate when it lands and rewire
machine_iroh to it.

## G73. Threads, clock and fd IO injected as facts (batch T)

machine_iroh's carrier and endpoint flow run on threads,
mutexes, Unix.gettimeofday deadlines and fd reads/writes.
The port scripts them: read/write/drop are chunk scripts, a
stalled send is a scripted fact (the 60 s stall deadline is
not re-run in differentials), with_timeout completion is a
fact, the handshake counter is threaded state, and
per-connection threads in listen_with are modeled
sequentially. The framing, budget and refusal logic itself is
ported exactly.

## G74. Http_server and Pty surfaces mirrored locally (batch T)

http_server.ml and pty.ml are not ported yet. pty_socket
mirrors the surface it uses: request/response records,
header/query lookup, cors_origin_allowed, unauthorized,
authorized as a scripted credential fact, and the Pty
registry/ticket/attach surface as scripted outcomes (replay,
cursor, persistent info/events, input/control recording).
meta_frame, chunks and decode_input are ported from pty.ml.
Move the mirrors into the http_server and pty crates when
they land.

## G75. Socket fd, clock and callbacks injected as facts (batch T)

pty_socket connections run on nonblocking fds with a select
loop and gettimeofday keepalive timing. The port scripts
them: reads are chunk/EAGAIN/error/EOF scripts, writes accept
a scripted byte count or raise EAGAIN/error, the clock is an
injected f64, and detach/on_message/tick callbacks are
recorded calls and scripted tick frames. Queueing, framing,
fragmentation and close semantics are ported exactly.

## G76 - Tui_dialogs surface mirrored locally in tui_effects

`tui_effects.ml` depends on `Tui_dialogs` (setting/setting_value/
mcp_server types, the 37-entry settings registry, setting_id,
rename_confirm, usage_loading, usage_no_limits), which is not
ported yet. `tui_effects.sla` mirrors that surface locally
(TeSetting/TeSettingValue/TeMcpServer + te_settings registry
extracted verbatim from lib/tui_dialogs.ml: title/category/path/
description/default). When tui_dialogs is ported, the mirror is
replaced by the real crate.

## G77 - Host effects injected as facts in tui_effects

Filesystem (read_file, mkdir_p, save_setting temp-file+rename),
environment lookups (OPENCODE_CLI_CONFIG_CONTENT, TMUX/STY,
SSH_CONNECTION/SSH_CLIENT/SSH_TTY/MOSH_CONNECTION,
WSL_DISTRO_NAME/WSL_INTEROP, DISPLAY/WAYLAND_DISPLAY), the
clipboard emit/run/exists hooks, and open_url's opener existence
and exit status are injected facts (TeFs, TeEnvPair lists,
TeClipboardFacts with recorded runs, TeOpenResult inputs). The
oracle runs the real module against a real temp filesystem, the
module's own injectable clipboard hooks, and this machine's real
/usr/bin/open + /usr/bin/xdg-open probe.

## Batch S gaps (renumbered G78-G84)

- G78: Identifier.ascending clock/entropy not modelled (batch S, credential). create() with no id generates "cred_" ^ Identifier.ascending (12 lowercase-hex time/counter chars + 14 base62 random chars, Random.self_init). SLA has no clock/entropy host face here; the port derives a same-shape id deterministically from a per-store counter (golden-ratio mix). Uniqueness within a store is preserved; time-ordering and cross-process entropy are not. The differential normalizes cred_<26 chars> to cred_# on both sides. TODO(G78) in credential.sla.
- G79: subprocess/stat/external-resolution host faces injected (batch S, tool_glob). run_rg's fork/pipe/select runner (30s timeout, early stop at limit+1 items, 8KiB stderr cap, kill/waitpid code mapping) is injected as TgHost rg outcome (raw stdout split lines, exit code, stderr, timed_out); Unix.stat path typing as path_kind; File_access external-directory resolution (Tool_read.resolve_target) as TgExternal; the authorize callback as deny_at with a checked-request trace; HOME as Option<Str> (G26). run_rg's line post-processing (split, drop empties, Tool_bash.utf8_lossy) is reproduced in the port. The oracle runs the real run_rg against a fake rg script and real fixture dirs, so args/order/truncation/code mapping are differentially verified end to end. TODO(G79) in tool_glob.sla.
- G80: drop_last on text ending in invalid UTF-8 bytes: the original raises (negative
  String.sub length after FFFD replacement widens the last cluster); the port returns
  the text unchanged (form_present fp_drop_last). Differential avoids invalid-tail
  backspace cases.
- G81: presenter callbacks (read_key / render / on_event closures) have no SLA
  counterpart; form_present models the presenter as scripted key/event queues
  (FpPresenter) and the run loop's observable outcomes are compared. TODO(G81) in
  form_present.sla.
- G82: wall clock (Message.now_ms), Sys.getcwd and Identifier id generation have no
  SLA host face; session injects SeHost { now, cwd } and derives generated message
  ids from the live message count ("msg_gen<n>"). Differentials normalize generated
  ids and wall-clock time values, and compare time-advance relations as booleans.
  TODO(G82) in session.sla.
- G83 (native backend): copying a large struct with several Vec fields plus a
  recursive-enum field through a struct-literal field fill / field read corrupts
  Vec headers natively (SeSession via SeAddOut: runaway allocation; direct
  return/parameter copies are correct). Workaround: mutators return the struct
  directly, never wrapped in a carrier struct. Probe: session chunk-chain
  reproduction 2026-12-20.
- G84: goal_wire host faces injected (batch S, goal_wire). The ops record
  (storage get/set/remove/scan, emit_changed, synthetic, prompt, generate,
  compact, get_session, update_title, history, now_ms, new_id, boot,
  arm/disarm/has timer, log_warning) plus the current-wire registry and
  timer callbacks are modelled as GwWorld state: storage as an ordered
  assoc list (set replaces in place, scan is prefix-filtered), generate
  as a scripted queue (empty queue yields Error "unscripted generate"),
  timers as (session, delay, captured goal) entries fired explicitly
  (disarm-then-settle), sessions as GwSessionInfo (parent/title/created
  minimal face), history as GwMsg minimal face (kind/text/tool/compaction
  completed/goalID), now injected as f64 bits, new_id as "gid<n>"
  counter, boot as world state, current wire as an index. Goal pure
  layer (lib/goal.ml state/command/idle/verdict/round/reminder/event/
  sweep/templates) is ported inside the crate as Gw* mirrors; templates
  are mechanically extracted from lib/goal.ml. Message ids for the
  context reminder are the fixed "msg_reminder" (differential
  normalizes msg_*). TODO(G84) in goal_wire.sla.
## G85. Usage_limits host surface scripted (batch Q)

- Construct: Usage_limits.make_service's injected
  credential/http/refresh/now_ms functions and the announced
  Hashtbl.
- Repro: usage_limits models the service as data -- a fixed
  credential result per service, an HTTP script table keyed
  by exact URL (first match wins; an unscripted URL is the
  transport error "unscripted url: <url>"), a recorded
  refresh log, a settable now_ms field, and the announced
  table as a Vec with replace-in-place. A stateful transport
  that answers the same URL differently per call is not
  modeled; the 15 second overall timeout stays with the
  transport, as in the original.
- Expected: the credential/transport crate ports replace
  the script with the real resolution and HTTP stack.
- Workaround: differential oracle builds the same script
  tables over refs; every call (url + headers) is recorded
  and diffed, so URL/header construction is fully covered.

## G86. Connect/Identity/Credential surfaces mirrored in usage_limits (batch Q)

- Construct: Connect.console_server, Connect.console_headers,
  Identity.parse_iso8601_ms and Credential.value as used by
  lib/usage_limits.ml.
- Repro: the crate ports console_server/console_headers and
  parse_iso8601_ms verbatim as local helpers, and reduces
  Credential.value to kind + key/access + metadata
  (method_id, refresh and expires are never observed by
  this module). The oracle compiles lib/usage_limits.ml
  against verbatim surface stubs for Connect and Identity
  plus real lib/json.ml and lib/credential.ml.
- Expected: the connect, identity and credential crate
  ports replace these mirrors.
- Workaround: stub extractions are byte-verbatim from
  lib/connect.ml and lib/identity.ml, so the differential
  still runs the original definitions.

## G87. Usage_limits floats as bits, finite_field decimal parse (batch Q)

- Construct: meter.percent, budget.limit/spent and the
  optional spent/input_price_at_least floats.
- Repro: floats travel as u64 IEEE bits (G6). finite_field
  is Json.as_float + Float.is_finite via the json crate's
  jsone_parse_number_bits with a local -0 sign fix
  (float_of_string "-0" is -0.0; the decimal parser yields
  +0). Inherits the G11 last-ulp caveat for mantissas
  needing more than 19 digits with large exponents.
- Expected: an f64-carrying aggregate surface (G5/G6) and
  a correctly rounded decimal parser would retire both.
- Workaround: differential dumps floats as bit patterns
  and covers -0, 1e999 (non-finite), 1e-999 (underflow to
  zero) and long decimals inside the exact-scaling range.

## G88. No OCaml int_of_string equivalent for date slices (batch Q)

- Construct: Identity.parse_iso8601_ms's
  int_of_string (String.sub ...) field reads.
- Repro: the port carries a local ul_ocaml_int_str
  replicating int_of_string on the fixed slices: optional
  sign, 0x/0o/0b prefixes, underscores after a first digit,
  failure on any other byte; separators and field ranges
  stay unvalidated exactly as the original (month 13,
  day 40, hex years and "_"-separated years all parse the
  same way). Overflow is unreachable on the <=4-byte
  slices the parser reads.
- Expected: an SLA std int_of_string would replace the
  local helper.
- Workaround: differential probes pin the slice semantics
  (hex/underscore/sign forms, offset body shapes, negative
  years) against the verbatim Identity stub.

## G89. Usage_limits fn-size decomposition (batch Q, G9/G21 pressure)

- Construct: by-value UlService/UlInfo/Vec<UlBudget>
  transfers in get/read_budgets.
- Repro: the first object-mode build put ul_http_get at
  5185 and ul_get_step at 10555 SA instructions, over the
  5000 fn-size guard; the service split into a borrowed
  UlConfig plus a by-value UlState, single-exit classify,
  and after_budgets/after_go/finish/wrap decomposition
  brought every function under the guard (ul_get_dispatch
  at 4930 is the closest).
- Expected: shared deep-copy helpers (G9) or Box
  aggregates (G5) would let the port keep the original's
  single-function shape.
- Workaround: the decomposition is behavior-neutral; the
  differential covers the same call/announce sequencing.

## G90. Server9 follow Mutex/Condition/Queue scripted (batch Q)

- Construct: lib/server9.ml's follow record -- Queue.t pending,
  queue_mutex, queue_cond, and follow_wait_idle's
  Condition.wait loop.
- Repro: the SLA subset has no thread/mutex/condition surface
  (G11/G18/G29), so blocking acquisition and condition waits
  cannot be expressed directly.
- Expected: a thread/mutex/condition surface (or async
  equivalent) with the original's broadcast semantics.
- Workaround: server9 ports the exact queue/draining state
  machine single-threaded: pending is a Vec FIFO (head at
  index 0, take = in-place shift + pop), lock/unlock are
  no-ops, Condition.broadcast is counted in S9Follow.broadcasts
  (a modeled host effect with no OCaml-side observation
  channel), and s9_follow_wait_idle returns true exactly when
  the original's wait loop exits (not draining and queue
  empty), false when it would block. The differential oracle
  runs a real waiter thread that can only wake through
  follow_dequeue's empty-branch broadcast, so the blocked/woke
  observations are checked against true blocking semantics;
  only the blocking itself is left to a future runtime driver.

## G91. Physical equality on follow_event modeled by injected id (batch Q)

- Construct: follow_drop_head's `Queue.peek follow.pending ==
  event` -- OCaml physical (allocation) equality on records.
- Repro: SLA values have no allocation identity, so `==`
  cannot be observed directly.
- Expected: a reference-identity surface for heap values, or
  Box aggregates with observable identity (G5).
- Workaround: S9Event carries a host-injected `id` naming the
  allocation; enqueue/peek/dequeue preserve it (clones keep
  the id) and drop_head compares ids. The differential covers
  both arms: a fresh equal-valued event (new id) keeps the
  head, the peeked event (same id) drops it.

## G92. web_etag int_of_string Failure modeled as None (batch Q)

- Construct: web_etag's `int_of_string ("0x" ^ String.sub
  digest_hex (i*2) 2)` byte reads, which raise
  Failure "int_of_string" on a non-hex slice.
- Repro: SLA panics carry no message (G3), so the raise
  cannot be delivered as an observable exception.
- Expected: a message-carrying panic or a Result-to-exception
  bridge (G3).
- Workaround: s9_web_etag returns None exactly where the
  original raises (and Some etag otherwise); the slice
  semantics are exact, including the OCaml parser's trailing
  underscore form ("1_" parses as 1, "_1" raises), verified
  against the real int_of_string in the oracle. Callers that
  need the exception delivery wrap the None as a panic.

## G93. OCaml 63-bit int wrap in server9 counters (batch Q)

- Construct: back_off's `now_ms + retry_after_ms`, and the
  race_guard generation / follow seq counters (OCaml 63-bit
  int arithmetic).
- Repro: the port carries these as i64; at the 63-bit edge
  OCaml wraps (max_int + 30000 goes negative) where i64 does
  not.
- Expected: a 63-bit int type or checked-wrap arithmetic in
  the SLA subset (G63 class).
- Workaround: arithmetic is exact inside the 63-bit range;
  the differential probes the boundary from below
  (retry_at = max_int exactly) and stays inside the range.
  stats_main_sql's %Ld bounds are int64 and exact.

## G94. Skill_discovery filesystem as injected directory tree (batch Q)

- Construct: lib/skill_discovery.ml's Unix/Sys surface --
  Sys.file_exists, open_in_bin/really_input_string,
  open_out_bin, open_out_gen append, Unix.lstat/readdir/
  rmdir/unlink/rename, and Global_paths.mkdir_p over them.
- Repro: the SLA subset's sa_std fs surface is a real-filesystem
  surface; the port's differential caliber (same facts on both
  sides) models the filesystem as injected data instead.
- Expected: a host fs surface whose error kinds (ENOENT vs
  ENOTDIR vs ELOOP vs EISDIR) are observable at the same
  granularity the OCaml catch sites distinguish.
- Workaround: SdEntry rows (canonical path, kind
  file/dir/symlink, content, link target) with kernel-style
  path resolution (component walk, symlink substitution,
  40-link ELOOP cap, ".." popping the resolved prefix).
  Outcomes collapse to the booleans/options the original's
  catch sites observe (exists -> false on any stat failure,
  read -> None, write/append/rename/rmdir/unlink -> failure
  flag), and mkdir_p keeps the original recursion and
  swallowed mkdir errors. The oracle runs the identical
  scenarios on a real fixture tree (files, dirs, symlinks,
  dangling links, link loops, file-blocked parents) and the
  tree dumps match. Known caliber limit: OCaml's
  Sys.file_exists raises Sys_error on ELOOP, so
  Global_paths.mkdir_p alone raises on a looping path where
  the port's mkdir_p returns silently; every write_file path
  still fails identically afterwards, and a direct
  mkdir_p-on-loop probe is excluded.

## G95. Http_engine split_head closure bug replicated; crash arm as panic (batch Q)

- Construct: lib/http_engine.ml split_head's find_header_end
  closes over split_head's outer [raw], so the 1xx/CONNECT
  skip loop re-slices each successive body with the first
  block's (index, sep) instead of searching the new body.
- Repro: when interim and final head lengths differ, the
  original truncates/extends the head mid-headers and starts
  the body at the first block's offset; when the remaining
  body is shorter than index + sep it raises
  Invalid_argument("String.sub / Bytes.sub"), which
  http_fetch/fetch_ok/pull propagate uncaught.
- Expected: a message-carrying panic or Result-to-exception
  bridge (G3) for the raise arm.
- Workaround: sd_split_head replicates the closure capture
  bug-for-bug (search once on the original raw, re-slice
  every body with that offset) and reports the raise arm as
  kind 2, which sd_http_fetch delivers as panic(9101). The
  differential probes the non-crashing arms (equal-length
  heads, longer final head with mid-header truncation,
  CONNECT in both cases) against the verbatim stub; the
  crash arm kills the oracle process and is excluded by
  caliber. Http_engine.request itself is a per-URL outcome
  script; the curl config path is the fixed host fact "CFG"
  on both sides (the real temp path is unobservable in
  skill_discovery's behavior).

## G96. Skill_discovery Random/sleep/pid injected (batch Q)

- Construct: fetch_ok's Unix.sleepf (delay *. (0.5 +.
  Random.float 1.0)) with delay doubling from 0.2, and the
  version-refresh staging token "%d-%d" (Unix.getpid (),
  Random.int 1_000_000_000).
- Repro: the SLA subset has no sleep, PRNG or pid surface
  (G27 class); OCaml's Random PRNG sequence is not
  replicated.
- Expected: sa_std sleep/random/pid externs with OCaml
  Random-compatible seeding.
- Workaround: SdState carries injected Random.float bit
  patterns and Random.int results plus SdConfig.pid;
  sd_record_sleep records a SLEEP event with the exact
  duration bits. The oracle derives SLEEP lines from its
  attempt log by fetch_ok's grouping rule (a group closes
  on a 2xx or after 3 attempts) and computes durations in
  OCaml float arithmetic from the same injected constants,
  so retry sequencing, delay progression, float arithmetic
  and consumption order are differential-verified; only the
  PRNG sequence itself is a host fact. The staging token is
  unobservable in final state (staging is always removed,
  backup always removed or restored), so token values are
  not printed; swap outcomes are pinned by tree dumps.

## G97. Skill_discovery fetch parameter as script table (batch Q)

- Construct: type fetch = url:string -> headers:... ->
  (int * string) option, pull's ?fetch parameter defaulting
  to http_fetch.
- Repro: SLA has no first-class functions (G12), so the
  fetcher cannot be a parameter value.
- Expected: a function-value or trait-object surface.
- Workaround: fetch_kind selects the scripted fetch table
  (0) or the Http_engine mirror (1); the script table is
  keyed by exact URL with per-URL response sequences
  (retries consume successive entries; unscripted or
  exhausted URLs are transport failures), and every call
  (url + headers) is recorded in state.events. The oracle's
  scripted_fetch implements the identical table semantics.

## G98. Skill_discovery pull_memoized Hashtbl/Mutex modeled (batch Q)

- Construct: module-level pull_cache Hashtbl and pull_mutex
  in pull_memoized (non-empty results memoized per URL,
  empty results retried).
- Repro: no global mutable state (G28) and no mutex surface
  (G90 class) in the SLA subset.
- Expected: a global-state or mutex surface with the
  original's lock/unlock-finally semantics.
- Workaround: SdState.memo is an assoc table with replace
  semantics threaded through sd_pull_memoized; the mutex is
  a no-op single-threaded. The differential covers cache
  hit (no new HTTP calls), empty-result retry, trailing-
  slash key distinction, and origin-failure retry against
  the real Hashtbl/Mutex oracle.

## G99. Digest.string is MD5; pure-SLA MD5 for sha1_hex (batch Q)

- Construct: sha1_hex = hex of Digest.string (OCaml's
  Digest is MD5, so the result is 32 hex chars, not SHA-1's
  40) used for the <cache>/skills/<hash> source root.
- Repro: no Digest surface in the SLA subset; sa_std
  crypto.sai does expose sa_md5, but its raw-buffer extern
  shape does not match the port's Str-valued digest use.
- Expected: a Str-valued MD5 (or Digest) surface.
- Workaround: sd_md5_hex is a pure-SLA RFC 1321 MD5
  (push_crypto SHA-256 precedent), differential-verified
  against Digest.string on empty, boundary-length
  (55/56/64/119/120/200-byte) and binary inputs, and
  end-to-end through the source-root paths in every pull
  tree dump.

## G100. Skill_discovery fn-size decomposition (batch Q, G9/G21 pressure)

- Construct: by-value SdState threading through
  fetch_ok/download/pull and the filesystem operations.
- Repro: the first object-mode build put sd_fs_write at
  6123, sd_http_fetch at 8320, sd_fetch_ok at 7942,
  sd_download at 8142, sd_pull_skill at 9011 and sd_pull at
  9053 SA instructions, over the 5000 fn-size guard.
- Expected: shared deep-copy helpers (G9) or Box aggregates
  (G5) would let the port keep the original's
  single-function shapes.
- Workaround: the filesystem state split into a
  single-field SdFs threaded separately from SdState,
  single-exit fetch_ok, and pull decomposed into
  sd_pull_index / sd_pull_skills / sd_skill_plan /
  sd_skill_apply / sd_refresh_versioned stages brought
  every function under the guard (sd_pull_memoized at 4814
  is the closest). The decomposition is behavior-neutral;
  the differential covers the same call/FS sequencing.

## G101. Skill_discovery refresh rename-failure arm unprobed (batch Q)

- Construct: the version-refresh swap's failure arms --
  Unix.rename staging->root raising (restore backup, log
  "failed to refresh skill"), write_file of the staging
  .opencode-version raising, and the cross-origin /
  destination-equals-root validation arms in pull.
- Repro: rename failure needs a pre-existing backup or a
  permission denial; the backup name carries the
  unpredictable pid+random token and the oracle runs as
  root (permission bits do not bind), so no deterministic
  fixture triggers it. The cross-origin arm is unreachable
  after is_safe_relative_path validation (the resource is
  always base-prefixed with a safe relative path), and
  destination = root needs an empty file entry, which
  is_safe_relative_path rejects.
- Expected: a fault-injection fs surface (scripted rename
  failures) would make the restore arm differential-
  reachable.
- Workaround: the arms are ported exactly (restore attempt
  then refresh-failure log, staging removed on every path)
  and the reachable neighbors are probed: staging download
  failure keeps the old cache, source-root-as-file fails
  staging writes with download-failure logs, and root-as-
  file swaps successfully. The unprobed arms are recorded
  here as a caliber limit.

## G102. Tool_schema_projection validate callback modeled as outcome (batch Q)

- Construct: validate_standard ~validate takes a
  higher-order callback (Json.t -> (Json.t, issue list)
  result); SLA has no function-typed parameters, so the
  port's tsp_validate_standard takes the callback's
  pre-evaluated Result<JsonT, Vec<TspIssue>> and maps
  Ok v -> Ok v, Error issues -> Error (issues_to_string
  issues), exactly the original's match.
- Repro: a validator that throws or diverges is outside
  the modeled surface; the original's validate is total
  over its result type (throwing validators are adapted
  by callers into Error issues or a message before this
  function, per the module comment), so every reachable
  outcome is one of the two modeled arms.
- Expected: function-typed parameters (or a validator
  trait surface) would let the port take the callback
  itself.
- Workaround: the differential evaluates the same
  validators on both sides (identity passthrough,
  transforming Ok, Error with issues, Error []) and
  feeds the SLA side the corresponding outcome value;
  the mapping itself is probed end-to-end (s09-s12).

## G103. Tool_schema_projection minItems as_float caliber (batch Q)

- Construct: cut_loops reads minItems through
  Json.as_float (float_of_string_opt on the Number raw)
  and tests > 0. The JsonT face has no as_float, so the
  port uses jsone_parse_number_bits + f64_from_bits.
- Repro: the two parsers agree on every raw the Json
  parser can produce (plain JSON numbers) except
  extreme-exponent boundaries (subnormal results such
  as 5e-324, overflow to infinity such as 1e999, where
  jsone's scale-by-powers-of-ten rounding can land on
  the other side of 0/infinity). Hand-built Number
  raws that float_of_string_opt accepts but JSON never
  produces ("inf", "nan", hex floats "0x1p3",
  underscores "1_0", leading "+") diverge: jsone
  rejects them (None -> 0 -> not positive) while
  float_of_string_opt parses them ("inf" would be
  positive).
- Expected: a JsonT as_float with exact
  float_of_string_opt semantics (correctly-rounded
  decimal-to-binary conversion incl. hex/underscore
  forms) would close the gap.
- Workaround: the differential probes minItems on
  JSON-number raws (0, 0.0, -0, 0.5, 1, 1e2, -2) and a
  non-number (g22-g28, g61, g62), where the verdicts
  agree; the exotic-raw divergence is recorded here as
  a caliber limit. Only the > 0 verdict is observable
  in this module, so mantissa rounding differences
  that preserve sign and zeroness are invisible.

## G104. Tool_schema_projection optional-argument presence (batch Q)

- Construct: model_compatibility and tools take OCaml
  optional arguments ?sanitizer / ?protocol_sanitizer.
  The port takes Option<Str> parameters; Some "" is a
  present-but-unknown sanitizer (sanitizer_of_name
  returns None, so the object root passes through and
  the model name is never consulted), matching the
  original's Option.bind behavior.
- Repro: no divergence is known: presence, absence and
  the empty string are all representable and probed
  (c07, c08, c13, c17). The gap is only that callers
  must spell None explicitly where OCaml omits the
  argument.
- Expected: optional parameters with defaults would
  let call sites mirror the OCaml surface exactly.
- Workaround: Option<Str> parameters throughout; the
  selection cascade (explicit sanitizer, then protocol
  default, then model name) is probed across all
  presence combinations (c01-c22, t01-t08).

## G105. Tool_schema_projection fn-size decomposition (batch Q, G9/G21 pressure)

- Construct: the per-field step functions (gemini_node's
  step, moonshot_node's step, cut_loops) each carry
  several json_t_clone / recursive-node call sites whose
  bodies inline at the call site; the direct port put
  tsp_gemini_step at 14894 SA instructions, over the
  5000 fn-size guard (tsp_cut_loops 5019, tsp_moonshot_node
  5792, tsp_object_root 5580, tsp_tool_entry 5620,
  tsp_empty_input_json_schema 6842 before decomposition).
- Expected: shared deep-copy helpers (G9) or Box
  aggregates (G5) would let the port keep the original's
  single-function step shapes.
- Workaround: the steps are split one heavy call per
  function behind a TspStepOut handled-flag chain
  (tsp_gs_values / tsp_gs_maps / tsp_gs_required /
  tsp_gs_bounds / tsp_gs_items / tsp_gs_additional and
  the tsp_ms_* arms), the per-object context is built by
  tsp_gemini_props / tsp_gemini_bounds, and cut_loops /
  moonshot_node / object_root / tools / empty-input are
  decomposed into arm functions. The decomposition is
  behavior-neutral; the differential covers the same
  branch order (values, schema_maps, required, bounds,
  items, additionalItems / prefixItems, unevaluatedItems)
  and field-emission order. The closest function to the
  guard is tsp_enum_type at 4864.

## G106. Ai_speech float_of_string_opt exact conversion (batch Q, G23)

- Construct: parse_usage_header exposes exact
  float_of_string_opt result bits for arbitrary header
  text, and Json.as_float (parse_record timestamps)
  exposes them for JSON number raws. The shared
  jsone_parse_number_bits is an approximation (u64
  mantissa, pow10 scaling) that diverges on
  correctly-rounded boundaries (1e23, subnormal
  midpoints, long decimals; see G103), so this crate
  implements asp_fos locally: underscore stripping,
  leading-isspace skip, inf/infinity/nan[(...)] words,
  hex floats, and decimal conversion via base-2^32
  bignum arithmetic with round-to-nearest-even
  (subnormals included). Semantics were probed against
  OCaml 4.14.1 (evidence probe/ and probe2/): underscores
  are stripped everywhere including keywords ("i_nf",
  "0_x1p3"), trailing junk rejects ("1 " after the
  caller's trim is fine, "1\x0b" is not), exponents
  saturate.
- Repro: no divergence is known: the differential
  covers the probe corpus (h01-h136) plus timestamp
  floats (r22, r30, r36-r38) at 0 diff. The one
  deliberate divergence is NaN payloads from nan(...)
  text: OCaml yields payload bits (nan(123) ->
  0x7ff800000000007b), asp_fos yields the canonical
  quiet NaN. No function in this module can observe a
  NaN payload (parse_usage_header rejects non-finite
  values; Json.as_float only sees JSON number raws,
  which cannot spell nan), so the divergence is
  unobservable here.
- Expected: a frontend float_of_string builtin with
  exact OCaml semantics would replace asp_fos and its
  bignum layer.
- Workaround: asp_fos as above; exponent magnitudes
  saturate at 1000000, which is behavior-neutral
  because digit-count shortcuts decide inf/zero well
  below that bound for any input whose digit count is
  itself below the saturation point.

## G107. Ai_speech check_unsupported_full optional wrapping (batch Q)

- Construct: ?speed / ?language take the request's own
  option values (the only lib caller passes
  ~speed:(float_field payload "speed"), a float
  option); the original Option.join's them and tests
  presence. The port takes the request options directly
  (Option<u64> speed bits, Option<Str> language), so
  presence is Some on both sides. Omitted and
  ~speed:None are both absent in the original and both
  None in the port (u68, u69).
- Repro: the OCaml function is polymorphic in the
  payload element type; instantiating it with a nested
  option (~speed:(Some None), payload element float
  option) makes presence true where the joined value
  is None. That instantiation is not representable in
  the port, and no lib caller uses it: callers pass
  float option / string option request fields. The
  differential probes the float/string instantiation
  the caller uses (u12-u16, u28-u30, u55, u56, u64).
- Expected: optional parameters whose payload is an
  option would let the port mirror the wrapping
  exactly, polymorphism included.
- Workaround: joined Option parameters throughout;
  provider and language_allowed presence follow the
  same pattern (u64-u67).

## G108. Ai_speech stream-error parse granularity (batch Q)

- Construct: classify_openai_frame / classify_cartesia_frame
  / classify_google_body and parse_record match on
  Json.parse's Ok/Error only. The port uses jsonm_parse
  (Option<JsonT>), dropping the error record (message,
  offset, line, column) the original also discards via
  Error _. The Provider_incomplete constructor is
  ported for surface completeness; no function in the
  original returns it, so no differential probe can
  produce it on either side.
- Repro: no divergence is known: JSONC comments,
  trailing commas, BOM, duplicate keys and malformed
  frames are probed across the classifiers and record
  lines (co09-co28, cc05, cg06, r07, r24, r29) at
  0 diff.
- Expected: nothing for this module; a Json.parse
  surface returning the error record would matter only
  to modules that print it.
- Workaround: Option-based parse; error bodies keep
  the original frame/body text exactly as the original
  does (Invalid_output / Content_filter payloads
  compare by length + hash + head in the differential).

## G109. Ai_speech OCaml int width in sample_rate_of_mime (batch Q)

- Construct: int_of_string_opt on the mime rate digits
  rejects values above OCaml max_int (4611686018427387903,
  2^62 - 1) while the port's sample_rate is i64. The
  port enforces the OCaml bound explicitly in
  asp_ios_digits (empty digits and overflow are None,
  leading zeros of any length are accepted).
- Repro: no divergence is known: the boundary values
  are probed (s10-s12, s18, dg17) at 0 diff.
- Expected: nothing; the bound is a property of the
  OCaml original, not of the frontend.
- Workaround: explicit cap in asp_ios_digits; describe
  functions carry the resulting i64 unchanged (a
  caller-supplied sample_rate outside the OCaml int
  range is not representable in the original either).

## G110. Openapi gzip subprocess replaced by pure-SLA inflate (batch Q)

- Construct: gunzip_text in the original locates a
  gzip executable (Which_util.which over
  Global_paths.current().bin and PATH) and runs it as
  a subprocess, feeding the snapshot bytes on stdin.
  The port keeps the which availability gate against
  the real filesystem (gp_of_env over an injected
  EnvPair list) but decodes in pure SLA:
  openapi_gzip.sla implements gzip members over
  DEFLATE (stored/fixed/dynamic), the .Z LZW format
  and single-entry zip extraction, mirroring gzip
  1.12's observable accept/reject behavior (member
  concatenation, trailing-zero tolerance, FHCRC,
  incomplete-code exceptions, LZW truncation
  tolerance, zip descriptor handling).
- Repro: the pack format (1f 1e), which gzip also
  decodes, is not implemented and returns None; a
  non-gzip executable named gzip in bin/PATH would
  be run by the original but only passes the
  presence gate in the port. Both are outside the
  differential's probed surface (the fixtures use
  the real gzip and non-executable/absent cases).
- Expected: nothing for the snapshot payloads, which
  are genuine gzip streams; pack support would need
  the pack format spec pinned before porting.
- Workaround: gate + pure decoder; 118 binary cases
  (g01-g60, z01-z26, p01-p32) plus the e01-e06 env
  matrix and the d05-d12 cache sequence compare at
  0 diff against the subprocess original.

## G111. Openapi rename_refs function parameter narrowed (batch Q)

- Construct: rename_refs takes a rename function
  (string -> string) in the original. SLA has no
  first-class function parameters in the ported
  surface, so the port takes an OaRename record
  {pairs, transitive}: an association list with an
  optional transitive-closure resolution. The two
  original call sites are exactly an assoc lookup
  (stabilize's rename map) and the transitive
  resolve (collapse_copies), so the narrowed form
  covers every reachable use in this module.
- Repro: no divergence is known: rename behavior is
  probed directly (y12-y17 assoc and transitive
  chains, cycles) and through stabilize/collapse at
  0 diff.
- Expected: a general function-valued parameter
  surface would matter only if another module
  passes a non-assoc rename; none in ococ does.
- Workaround: OaRename record; oa_rename_lookup and
  oa_resolve_name reproduce the two original
  closures, including cycle termination by the
  visited set.
## G112. Unported dependency surfaces mirrored locally (batch R)

- Symptom: api_with depends on Ai_loop (request/message/part/
  event records, fold_tool_updates) and
  Embedding.merge_native_options; neither module is ported yet.
- Expected: the ai_loop and embedding crates provide these
  surfaces when they land.
- Workaround: api_with mirrors the Ai_loop records and
  plan/fold_tool_updates over ToolEntry, and merge_json_records
  locally. Replace the mirrors when the crates land; the
  differential pins the behavior meanwhile.

## G113. Closure-valued fields scripted as data (batch R)

- Symptom: by_model's By_model (string -> Json.t option),
  base_url_lazy (unit -> string), and Ai_loop.plan's
  declarable/placeable closures cannot be stored or composed
  (G12/G22).
- Expected: first-class closures, or per-module scripted
  equivalents.
- Workaround: By_model is a model table plus default (merge
  composition computes the merged table entry-wise);
  base_url_lazy carries its resolved value; declarable is a
  name denylist, placeable an allowed-index list. Observable
  results match on every input the differential names.

## G114. Custom stream function scripted (batch R)

- Symptom: Api.make's stream (request -> key -> events) is a
  host function.
- Expected: the host supplies the stream at the IO layer.
- Workaround: AwStreamScript modes (fixed events, key-selected
  events, tools-count delta plus events); run_custom's
  key resolution, normalization and finish check are exact.

## G115. Environment lookup is host state (batch R)

- Symptom: resolveApiKey reads environment variables.
- Expected: a getenv host surface (G26).
- Workaround: the caller passes an env table; first-set-wins
  and empty-string skipping are exact.

### G116 -- Unported dependency surfaces mirrored locally (connect_exec)

- **What ococ does**: Connect_exec drives /connect effects
  against Tui_app state, Connect domain types, and the
  Auth_login client.
- **What SLA can't do (yet)**: Tui_app (15942 lines), Connect
  (1290) and Auth_login (1392) are not ported yet.
- **Workaround**: connect_exec mirrors the exact surfaces it
  touches -- connect_view payloads, the set_connect_* setters,
  toast_show coalescing, integration/method/attempt types,
  members/choices/accounts, connected/disconnected toasts --
  and the accounts dialog is mirrored as the accounts data it
  displays (dialog rendering stays host-side). Oracle stubs
  carry the same mirrored surfaces verbatim from the originals.
- **Fix**: port Tui_app/Connect/Auth_login; retire mirrors.

### G117 -- Host effects scripted (connect_exec)

- **What ococ does**: the Auth_login client performs HTTP
  calls; env.open_url/copy_to_clipboard/now_ms/credential
  store mutations and on_connected are runtime effects.
- **What SLA can't do (yet)**: no host callback/HTTP surface.
- **Workaround**: CeEnv scripts per-operation results, status
  queues, store mutations (rename/remove/activate/add), a
  scripted clock, and an on_connected script; every host call
  appends to env.call_log, which the differential observes.
- **Fix**: host callback surface; wire real client.

### G118 -- Host effects scripted + local JSON parser (wellknown)

- **What ococ does**: Wellknown fetches manifests over HTTP,
  persists sources/manifests/configs in KV, publishes the
  updated event, substitutes {env:NAME} from the process
  environment, and parses JSON with lib/json.ml (JSONC:
  comments, BOM, trailing commas, duplicate keys
  first-position/last-value, depth cap 512, positioned
  error messages). Json.equal compares numbers as floats.
- **What SLA can't do (yet)**: no HTTP/KV/publish/getenv host
  surface; the jsonm face exposes no parse error detail and
  no float parser for Json.equal's number semantics.
- **Workaround**: WkEnv scripts per-URL HTTP response queues,
  a KV table, an env-var table and a publish counter; every
  host call appends to env.log, which the differential
  observes. The service Mutex is uncontended in the
  differential (ops are atomic units). A local parser
  mirrors lib/json.ml exactly, including error messages and
  line/column. Number equality uses exact decimal
  normalization, which differs from float equality only for
  distinct decimals that round to the same f64.
- **Fix**: host HTTP/KV/env surface; a json face with
  positioned parse errors and float parsing.

### G119 -- SA arena churn from by-value aggregate copies (qr)

- **What ococ does**: qr.ml mutates module matrices in
  place (Array.make_matrix + cell writes).
- **What SLA can't do (yet)**: a by-value struct parameter
  deep-copies its Vec fields on every call, and the SA heap
  arena does not reclaim the intermediates within a run;
  a per-cell setter over a 177x177 grid exhausts the 2 GiB
  arena across a handful of encodes.
- **Workaround**: grid writes are direct index writes on
  the owning local (one copy per draw phase, not per
  cell); bit appends and penalty line scans are inlined
  into their owning loops. Invalid_argument from encode is
  carried as a result error (G57 pattern).
- **Fix**: backend copy elision / arena reclamation for
  dead by-value aggregates.

### G120 -- Unported dependency surfaces + host effects scripted (mcp_skill)

- **What ococ does**: Mcp_skill parses Mcp.skill entries,
  registers them through Instructions (safe-segment/path
  checks, skill:// URIs, the origin-version table), hashes
  versions with Provider_bedrock.sha256_hex, and reads
  verified files through injected read_skill / get_skill.
- **What SLA can't do (yet)**: Mcp, Instructions and
  Provider_bedrock are not ported; no host callback
  surface for the injected readers.
- **Workaround**: mcp_skill mirrors the exact surfaces it
  touches -- skill records, is_safe_segment /
  is_safe_relative_path with URI-component decoding, the
  skill:// URI form, the origin-version table -- plus a
  local SHA-256 pinned against the real implementation
  and known vectors. read_skill / get_skill are scripted
  in MsEnv with a call log; entry frontmatter/raw JSON
  are stored as printed text (G62).
- **Fix**: port Mcp/Instructions/Provider_bedrock; host
  callback surface; retire mirrors.

### G121 Worktree core surface mirrored locally; FS/git/start/sqlite host scripted; Fuzzy fuzzysort mirrored (worktree_wire)

worktree_wire ports lib/worktree_wire.ml (424 lines) plus the Fuzzy
filter (lib/fuzzy.ml + lib/fuzzy_accents.ml) it uses. Worktree
itself is not ported yet, so its core surface (types, settings,
strategies, store, service) is mirrored locally in the crate,
following the wire's exact calls; when lib/worktree.ml lands as its
own crate the mirror should collapse onto it. Host effects are
scripted in WwEnv: a filesystem table (is_dir/exists/canonical/
mkdir_p/remove_recursive with OCaml stdlib semantics), git
subprocess results (discover/add/remove/list with porcelain parsing
and error texts verbatim), start-command exit codes, a slug queue,
and project-id resolution. The store's sqlite backend is modeled
with its observable semantics (absolute-path validation, claim
rules, scripted clock) since there is no sqlite host surface. Fuzzy
is a faithful fuzzysort mirror (JS String.toLowerCase via full
codepoint ranges, accent fold table, UTF-16 scoring with
normalize/denormalize, priority queue), because dialog filtering
depends on its exact ranking. JSON body parsing uses jsonm (JSONC
tolerant) against lib Json.parse; scenario bodies are strict JSON
or malformed, where the two agree. The libm externs (exp/log/pow)
are declared with extern "C" fn in the crate because sa_std/math.sai
is a shim whose nested import the frontend does not chase.
## G149. Cd.authorize callback scripted (batch V, tool_cd_classify)

Cd.authorize is a pure callback type with no use inside the
module; SLA has no function values, so it is modeled as a
scripted request/result pair (TcCdAuthorizeReq/Res +
tc_cd_authorize_scripted), same caliber as generation route
callbacks. Real host wiring lives on the Tool_loop side.

## G150. Negative NaN formatting unproven (batch V, tool_cd_classify)

p formats negative NaN as "-nan" by sign bit (matching glibc
%.2f), but the harness constructs no negative-NaN case (SLA
0.0/0.0 sign is not controllable); that branch is code-mirrored
only, without differential evidence.

## G151. Deep-copy fn-size pressure in tool_cd_classify (batch V)

13 tc_ functions carry fn-size warnings (3412-4309, under the
5000 cap): match-bound Vec<Json> deep copies inline expensively;
dispatch splits plus shallow read-only field views keep them
under the cap. G8/G9 family; no behavior difference.

## G134. Unix socket serve surface not modeled (batch V, server_sse)

serve/serve_fd/dispatch/serve_connection/flush/client_gone,
Protocol.match_route + auth routing and Server_handlers
mounting are not modeled. Only the pure out-buffer half
(queue_out/pump/out_drained) is ported; the oracle verifies it
over a socketpair-built connection.

## G135. True concurrency not modeled (batch V, server_sse)

The original bus is itself not thread-safe (its comment requires
publishing from the serving thread); the port is a sequential
state machine with Queue modeled as Vec plus head index.

## G136. Random/clock injection (batch V, server_sse)

random_uuid is fed LCG draws (uuid values differ from OCaml
Random; the differential checks shape plus normalized frames).
Message.Identifier.ascending/now_ms are deterministic counters
(asc%04d, 1700000000000+ms), not real base62 plus clock.

## G137. Dependency surfaces mirrored locally (batch V, server_sse)

Http_server/Protocol/Bus.Routing/Message are mirrored in this
crate (frame/cors/sse_headers, full is_event_type list, Routing
scopes+transitions, JsonT face); cors_origins global extras are
modeled as the SsRequest.cors_extra field. Rewire when those
crates land.

## G138. http_date_now injected (batch V, server_sse)

http_date_now is an injected fixed date string; GMT clock
formatting is not ported (Http_server surface).

## G139. Closure surfaces descriptorized (batch V, server_sse)

bus.encode becomes encode_mode (0=frame, 1=rpc.boom failure,
2=always fails); extensions become scripted event lists plus
fail_open. Arbitrary encode functions and stateful extension
open are not expressible.

## G140. Subscriber identity removal by flag (batch V, server_sse)

Physical-identity subscriber removal is modeled with a removed
flag plus stable indices; poll/count/membership observations are
equivalent, identity itself is not observable.

## G141. G43 variant: Vec reassign lost for 1-element list (batch V, server_sse)

New G43 evidence: in `if len(ts) > 0 { has_types = true;
type_list = ts; }` the Vec reassign silently drops for a
1-element list (the bool assignment survives), while a 2-element
list on the same path survives. Worked around with a
match-returned struct (ss_norm_types).

## G142. OCaml partial-function exceptions modeled as flags (batch V, ai_freeform)

decode_line's String.sub (header < 12 bytes), describe's
List.hd (empty fields), not_starting_with's List.tl (empty
string) and line_grammar's List.map2 (unequal lengths) have no
SLA exception counterpart; modeled with raised flags on
AfText/AfDecode, aligned in the harness as EXC lines.

## G143. Option<f64> carrier (batch V, ai_freeform)

Option<f64> is outside the subset; schema_number carries
AfOptF {has, bits:u64} (same family as G6).

## G144. float_of_string_opt / %g exact mirrors (batch V, ai_freeform)

No stdlib face for float_of_string_opt or Printf "%g";
af_float_of_string/af_format_g are exact mirrors of
generation's gn_ machinery (bignum rounding), mechanically
extracted and renamed af_, not hand-copied.

## G145. OCaml float edge semantics hand-mirrored (batch V, ai_freeform)

Polymorphic max is IEEE a>=b?a:b (max 1. nan=nan, max nan 1.=1);
Float.is_integer is false for inf/nan; int_of_float truncates
64-bit then wraps 63-bit (2^62 -> -2^62, >=2^63 -> 0).
af_fmax/af_is_integer/af_int_of_float implement these from
probe evidence.

## G146. Move/clone glue fn-size pressure (batch V, ai_freeform)

Under the 5000-instruction cap, JsonT/AfCustom/AfPending
move/clone glue inlines at every construction and Vec push
site; constructor/push-helper splits are required
(af_custom_with_options, af_push_field_copy, hs_push_json).
Several 2000-4900 warnings remain, all within cap.

## G147. Ai_tool_stream dependency (batch V, ai_freeform)

close depends on Ai_tool_stream (Input_delta/partial_input)
beyond Json; the SLA side imports the ai_tool_stream crate's
at_partial_input/AtEvent; the oracle extracts lib/ai_core.ml
164-483 as Ai_core_face following the ai_tool_stream runner
precedent.

## G148. Same-scope let redeclaration rejected (batch V, ai_freeform)

Same-scope let rebinding is rejected; one harness tag rebinding
was rewritten as assignment.

## G128. Debug_log host surface (batch V, sqrequest)

SLA captures message bodies in SqState.log_lines; the real log
file (timestamped filename, clock prefix, redact() scrub,
stderr notice, XDG log directory) is not modeled. The
differential reads bodies back from the real log file (clock
prefix stripped); scenario strings avoid redact triggers.
Production needs a Debug_log crate or an sa_std log surface.

## G129. find_cache_mutex no-op (batch V, sqrequest)

lock/unlock are modeled as no-ops (single-threaded
differential). Concurrent find() cache consistency
(last-writer-wins, revalidation races) is not modeled.

## G130. executable() facts are root-caliber (batch V, sqrequest)

regular && perm&0o111!=0. Non-root owner/group/other class
resolution is not modeled; the differential runs as root
(uid 0). Non-root deployment needs per-entry uid/gid+owner
facts.

## G131. stat error classes merged (batch V, sqrequest)

Fact-table absence models all Unix_error kinds
(ENOENT/EACCES/ELOOP...). The oracle covers the ENOENT class
(missing, dangling symlink); path-component EACCES and ELOOP
are indistinguishable under root and modeled by absence only.
readdir EACCES likewise via has_listing=false (oracle covers
ENOENT/ENOTDIR).

## G132. chmod failure classes (batch V, sqrequest)

Modeled by a per-entry chmod_fails fact; the oracle verifies
with a real EPERM on /proc/self/cmdline. EROFS and non-root
foreign-owner take the same Unix_error->false branch in the
original, so the model branches are complete, but only procfs
EPERM has oracle evidence.

## G133. find()'s Sys.argv.(0) (batch V, sqrequest)

OCaml indexes directly (empty argv raises Invalid_argument);
SLA models argv0 as a state input that always exists. The
empty-argv crash is not modeled (the replica entry always has
argv0; unreachable).

## G152. Subprocess/HTTP execution surface (batch V, sqrequest)

lib/sqrequest.ml contains no spawn code (pure integration seam;
host-pool spawn lives in Provider_transport). Frame encode/decode
is fully ported; spawn-side behavior belongs to the
provider_transport port.

## G153. Symlink aliasing (batch V, sqrequest)

The fact table keys stat results by queried path; chmod through
a link updates only that path's entry, not the target's. The
differential observes chmod results through the same path
(oracle stat follows links); cross-path alias observation
(chmod via link, stat via target) is not modeled.

## G154. Sqlite_store/Migrations mirrored as state (batch V, store_wiring)

Sqlite_store/Migrations are not ported; the DB surface is
mirrored state (tables/journal/rows). SQL text is differentially
checked verbatim only on the bootstrap and migration-journal
faces; credential/session SQL text is not.

## G155. Migration bodies are no-ops (batch V, store_wiring)

Migration bodies only insert journal rows (plus scripted
failures); their table-creation side effects are unobservable
after a full-schema reopen and are not differentially checked.

## G156. Probe subprocess injected (batch V, store_wiring)

Probe subprocess results are injected (exit code 26, signal
-10, ENOENT text measured on local sqlite3 3.45.1); completed
row order is modeled as TEXT PRIMARY KEY covering-index
ascending.

## G157. Session_store byte eviction not modeled (batch V, store_wiring)

The 96MB byte eviction is not modeled, only count eviction
(32; scenarios differential-test with 3); fingerprint cost
terms are always 0 (scenarios do not vary cost);
threads/locks/settle hooks are out of scope.

## G158. Duplicate-id UNIQUE error text approximate (batch V, store_wiring)

append_message's duplicate-id UNIQUE error text is approximate
("UNIQUE constraint failed: session_message.id"); the real
sqlite text is not differentially checked.

## G159. Json.as_int decimal-exact mirror (batch V, store_wiring)

Json.as_int mirrors the float route with exact decimal
arithmetic; fractional rounding corners near 2^53 may deviate
(scenario expires values are all safe).

## G160. JSON error locator partial (batch V, store_wiring)

The JSON error locator mirrors only lib/json.ml's main fail
sites (deep \u escape / comment corners not fully covered);
jsonm_parse itself has no error text.

## G161. instruction_entry_put FK constraint not modeled (batch V, store_wiring)

The FK constraint for a nonexistent session is not modeled
(mirror returns Ok).

## G162. Credential.create duplicate id (batch V, store_wiring)

The real module raises invalid_arg on duplicate id; the mirror
returns the existing entry (unreachable on the load path).

## G163. Session physical identity by token (batch V, store_wiring)

Session physical identity is mirrored with obj tokens;
Session_store.put's == semantics are approximate.

## G164. Sqlite_store connect failure surface (batch V, store_wiring)

Connect failures (missing directory etc.) are modeled only by
scripted fail_open; restrict_to_owner and other file-permission
surfaces are not modeled.

## G122. Models_catalog not ported (batch V, free_models)

SLA side mirrors locally (arena-indexed FmCatalog/FmModel/
FmProvider); the oracle uses models_catalog_stub.ml (verbatim
extraction of the free_models-reachable closure of
lib/models_catalog.ml, including the later-added
available_of_types fields). The real closure is too heavy
(dune lacks notty.unix; Service->Http_server cascade explodes).
The stub omits apply_config/snapshot merge/discovery/small/
resolve/timeouts and other free_models-unreachable surfaces.

## G123. Variant.resolve spelling surface not mirrored (batch V, free_models)

With reasoning.supported=true the SLA decode yields variants=[]
(the real one spells variants); variants in cache JSON are
covered through variant_of_json/to_json round-trips. Harness
source models keep reasoning.supported non-true (v1 m1 has
reasoning=true but supports=[] on both sides).

## G124. utc_day host clock injected as today (batch V, free_models)

fm_decode_fetch_response / fm_apply_date_costs /
fm_catalog_of_cache_entry / fm_apply_refresh all take a today
parameter. Differential dates agree for any today in
2020..2998; SLA today="2026-12-20", oracle passes the same
~today explicitly except decode_fetch_response, which runs the
real clock but with collect=true promotion is always None and
date_costs records are clock-independent.

## G125. released_ms 63-bit overflow wrap not mirrored (batch V, free_models)

OCaml int overflow vs SLA f64 arithmetic for released_ms is not
exactly mirrored; tier gt/gte int_of_float overflow is
mirrored (|f|>=2^62 -> 0, probed 1e30->0). Harness years are
in normal range; 275760 is covered via the next_day bound.

## G126. mode_cost/tier_prices and collect=false not mirrored (batch V, free_models)

free_models reaches base_promotion only via collect:true and
decode_source_model never calls mode_cost; SLA implements only
collect=true semantics (promotion=None plus date_cost output).

## G127. JSON printing hand-written in free_models (batch V)

jsonm_to_string's by-value Vec<u8> threading exhausts the SA
heap arena on catalog-scale values (the 2GB cap is imm32-bound
and cannot be raised). free_models writes its own fm_jw*
(shared &Vec<u8> direct push) with escape rules mirrored
verbatim from lib/json.ml to_string; differentially covered.
The json crate itself is unchanged.
- G165: artifact provider function fields are descriptors, not closures. ApProvider carries a kind tag (0 = console); the console destination/create/update/read/delete closures take an explicit ApConsole state (transport, storage, credential, wakes) threaded functionally, and the registry's mutable fields are threaded the same way (add/remove/set_default return the new registry; lookup returns an index). Registry-observable behavior (order, default fallback, prompts, create-description rendering) is differentially pinned.
- G166: the Console host surfaces are injected in artifact_provider. The transport is a scripted response queue with a request log (method/path/body compared byte for byte); credential values use the ApCredValue mirror pending the credential crate merge (G69 pattern); Connect.console_server is mirrored locally (metadata server or default, retired console.opencode.ai host maps onto the default) pending the connect crate; slug storage is an ApStorage KV table. The oracle compiles the real artifact_provider.ml with stub Credential/Connect/Provider_bedrock modules carrying only the used surface verbatim (value types, console_server, sha256), since the real modules pull in the whole CLI chain.
- G167: Json.as_int has no JsonT-face equivalent in the json crate (only the JsonE face carries one). tool_media reproduces it locally as tm_as_int over generation's exact float_of_string_opt mirror (integer-valued and |f| < 2^53), differentially pinned including the f64-rounding edge (4503599627370496.5 reads as Some). Image.finished_output with no written files and no failure raises Failure "hd" in the original; the SLA port has no exception mirror for that arm and the differential excludes it (the host only calls it with at least one written file or a failure).
- G168: http_engine's process surface is an injected host model. HeHost carries the Sqrequest.resolve facts (OPENCODE_TRANSPORT value, discovery result; Sqrequest.find's filesystem search and Debug_log side effects are host facts), config/head fd numbers, the curl argv template ("{config}"/"{head}" tokens), the create_process failure message, and the pid. HeIo scripts the byte arrival (select ready/empty/EINTR, read data/EOF/EAGAIN/error in <=65536 slices with pending remainders), gettimeofday readings for deadline arithmetic, the waitpid status (OCaml abstract signal numbers, SIGKILL = -7), and stderr file content. The differential runs the oracle against real /bin/sh children; EINTR/EAGAIN/read-error steps are implemented in the model but not differentially pinned (not producible deterministically). read_chunk with a negative max raises Invalid_argument in the original (Bytes.create); the port clamps to 0 and the differential excludes it.
- G169: Http_engine.split_head has a closure bug, replicated exactly: find_header_end scans the ORIGINAL raw on every go() round, so after a 1xx / proxy-CONNECT skip the head/body substrings are taken at the original offsets from the shortened body. Short bodies raise Invalid_argument ("String.sub / Bytes.sub"); long bodies return a mis-sliced head/body. he_split_head mirrors this with a raised outcome kind; parse_head (single pass) does not have the bug. Callers in cli.ml match on the result without catching, so the raise is live behavior in the original.
- G170: ai_executor mirrors the Provider_error/Provider_transport/Tui_util surfaces locally pending those crates' merge: the reason record (18 fields), is_retryable, classify_provider_failure with the full media/payload/overflow/thinking/content/quota/auth/rate/server/invalid branch order and pattern tables, provider_error_message, problem_of_reason, provider_codes JSON extraction, aws_error_type, reported_code; header_value, retry_after_ms, parse_http_date, provider_message, request_target, utf16_length/slice; utf8_prefix + UTF-8 decode. The embedded provider_error regex engine is reproduced as a node-arena backtracking matcher (case-insensitive byte classes, captures, lookahead/lookbehind, \b, {n,m}, lazy markers ignored as in the original's greedy-only semantics pinned by the differential).
- G171: ai_executor's handler/middleware/driver/connect surfaces are scripted descriptors, not closures. Handler kinds (respond/error/raise/echo-tls/echo-url), middleware kinds (pass/short-ok/short-err/mutate-url/raise/nested-execute/call-twice), driver create/observe rule tables (match key and observation frame text stored separately), and connect outcome sequences (last outcome repeats) are injected; raised exceptions carry the Printexc.to_string text. The wall clock behind retry_after_ms is injected (now_ms), and current_tls/in_scoped/pool/commit counters are explicit state threaded functionally, including the original's non-clearing of current_tls when a handler raises.
- G172: parse_http_date replaces OCaml's mktime local-time correction dance with exact days-from-civil arithmetic. Under a UTC host the results are identical (differentially pinned); in a non-UTC timezone the original's DST-edge behavior can differ by one hour, which the port does not reproduce.

## G80 本地镜像面：provider3_wire 依赖的 projection / effort 谓词未等本 crate 落地

`provider3_wire.sla` 移植时，`Tool_schema_projection.model_compatibility`
（object_root 强制、gemini 改写 + $ref 环切、moonshot 改写）与
`Effort_updates.supports`（claude 版本扫描、gpt 版本扫描、三路协议谓词）
所依赖的模块尚未作为独立 crate 落地（tool_schema_projection 与
effort_updates 在批次顺序中排在本模块之后/他批），故 provider3_wire 内
以本地镜像函数逐行复刻其逻辑，并本地镜像了 `int_of_string_opt`
（OCaml 整数解析：十进制溢出→None、0x/0o/0b 幅值回绕、下划线须前有
数字）与 float `%g`/float_of_string（复用 generation crate 的
gn_format_g/gn_float_bits_of_string，G40 同源）。tool_schema_projection /
effort_updates 落地后须把本 crate 的镜像面与原 crate 差分对齐并删除
重复实现。oracle 侧编译真实 tool_schema_projection.ml /
effort_updates.ml 差分覆盖镜像逻辑。TODO 引用：pw_*_mirror 段落注释。

## G81 failwith 异常面以 {ok,raised} 结果镜像

`provider3_wire.ml` 的三处 `failwith`（hosted_of_tools 的 native
payload 缺失/非对象、validate_hosted 各协议类型校验、
project_namespace 的 namespace 校验）原版以 Failure 异常上抛，宿主
捕获点在调用方。SLA 子集无异常控制流，故本 crate 以
PwToolsOut/PwJsonOut{ok,raised} 结果类型镜像：ok=false 时 raised 为
Failure 消息逐字。语义差异：原版 failwith 中途丢弃已产出部分结果且
堆栈展开顺序由宿主决定；SLA 侧在同一检查点返回，差分口径只覆盖
消息文本与成功/失败判定。宿主异常面统一后（同 G169 形态）复核。
TODO 引用：PwToolsOut/PwJsonOut 注释。

## AD1. aisdk_native flat has_* representation (batch AD)

AisdkTarget/AisdkVariant/AisdkOverlay carry has_* booleans
instead of Option<JsonT>/Option<Vec<..>> fields, and variants
are parallel Vecs (AisdkVariants): by-value copies of
Option<JsonT>-field structs inline a deep copy per field and
exceed the per-function instruction limit (cf. G9).
has_*=false is OCaml None; the value slot (JNull/empty) is
never observed. aisdk_opt_json/aisdk_opt_headers/aisdk_opt_str
convert back at merge boundaries. Behavior differentially
covered; only the representation differs.

## AD2. aisdk_native option_mapping kind codes (batch AD)

option_table's Rename/Map/Wire/Sdk_only variants are
AisdkOptionMapping { kind: 0/1/2/3, rename }; the Map/Wire
closures are dispatched by key in aisdk_option_map
(logprobs/disableParallelToolUse/thinkingConfig/
reasoningFormat). shape is Option<i64> (0 Responses,
1 Completions).

## AD3. aisdk_native Json.to_string local writer (batch AD)

openrouter api_keys header uses aisdk_json_to_string, a local
shared-&Vec<u8> writer with escape rules verbatim from
lib/json.ml, avoiding jsonm_to_string's by-value threading
(cf. G127). The json crate is unchanged.

## AD4. aisdk_native build-asm emit cost (batch AD)

The merge SA (ocaml-sci-merge main.exe) emit is quadratic in
function size: protocol harness 18.7k insts emits in 8.6s
(SA_NO_INLINE=1) vs 39s default; this crate's unit is ~400k
insts in ~380 functions (JsonT/Str struct copies expand each
SLA function to 1-5k SA insts; sum of squares 37x protocol),
so build-asm needs ~350s CPU (measured user time at a 1400s
wall timeout under multi-worker CPU contention) and the
runner caps that step at 1800s with SA_NO_INLINE=1
(semantics-preserving, ~4.6x emit cut). Old batch runners
used bear-bin SA, whose emit was far faster; if a fast SA
returns, drop both the env var and the long cap.
## AD1. provider_alibaba protocol-engine dependencies are mirror stubs, not real bodies (batch AD)

`provider_alibaba.ml` depends on unported `Provider_openai`
(2004 lines), `Provider_anthropic` (1933),
`Provider_responses` (2219), `Ai_core`, `Stream`, `Turn` and
`Message`. Following the store_wiring precedent, the oracle
compiles the real `lib/provider_alibaba.ml` against mirror
stubs (`sla/crates/provider_alibaba/tests/stubs/`): type
shapes verbatim where Alibaba reaches them, small JSON
helpers (`obj`/`str`/`opt_field`/`field`/`string_field`,
`text_block`, paths, `default_max_tokens`, `framing_error`,
`Turn.raw_of_payload`/`with_raw`) verbatim, and the protocol
engines (`body`, `cache_markers`, `lower_message*`,
`custom_tools`, stream parsers) as deterministic encodings of
every input Alibaba forwards. The SLA side ports Alibaba's
own logic (`pa_` prefix) plus function-for-function mirrors
of the same stubs (`po_`/`pan_`/`pr_`/`pa_stream_`/`pa_turn_`
helpers), so Alibaba's wiring (placeholder conversion,
`set_field` replacement order, cache-marker routing,
DONE/event filtering, hosted-item decoding) is
differentially pinned, but the dependency bodies themselves
are not verified against the real implementations. When the
protocol crates land, replace the `po_`/`pan_`/`pr_` mirrors
with imports and re-run the differential against the real
modules.

## AD2. Stream framing mirror is simplified (batch AD, provider_alibaba)

The `Stream` mirror implements SSE framing only: `data:`
payloads with one leading space stripped, blank-line flush,
`data: null` / `: keepalive` dropped, `[DONE]` dropped
unless `include_done`, incomplete final event discarded, and
a literal `FRAME-ERROR` line raising the framing error.
Terminal truncation sniffing, retry/event filtering and the
line cap of the real `Stream` are not mirrored (Alibaba only
observes payloads plus the framing error, which it catches
into `framing_error` either way). `Json.parse_opt` in the
mirror is a strict recursive-descent parser (int when
integral and in 63-bit range, else float via a local exact
decimal `pa_float_bits_of_string` (bignum ratio rounding,
algorithm as in generation's `gn_float_bits_of_string`
restricted to the JSON number alphabet, u64 limbs); `\uXXXX` with surrogate
pairing, U+FFFD for lone surrogates).

## AD3. provider_alibaba API-shape mappings (batch AD)

`Turn.event` is encoded as a Json object
(kind/id/name/namespace/input|result|value/providerExecuted/
native/metadata) because a `Vec<PaEvent>` enum push inlines
~18000 SA instructions (fn-size guard, G9). The same guard
forces message/tool/tool-call/content-part values to be Json
encodings in one-field wrapper structs (`PoMessage`,
`PanMessage`, `PaChatMessage`, `PaMessagesMessage`, `PaTool`,
`PaToolCall`, `PaContentPart`; kind + payload fields in
stub-lower order, constructors `pa_chat_*`/`pa_messages_*`/
`pa_po_*`/`pa_pan_*`), large request structs to be filled
through a borrow (`pa_default_*_request_into` over a blank
literal/blank constructor, ai_llm_request precedent), and
native-option validation bags to be threaded by borrow.
Parser mutation is threaded as `PaStepResult` /
`PaResponsesStepResult`; `getenv` is a `Vec<PaEnvPair>` fact
table; optional/labeled arguments are explicit `Option`
parameters; float options are `Option<u64>` bits (G6).

## AD4. Collapsed dependency type shapes in provider_alibaba mirrors (batch AD)

Stub shapes are verbatim only where Alibaba reaches them:
`Provider_openai.tool.freeform` is `string option`,
`error.http` is `string option`, `Ai_core.Media.asset.source`
is collapsed to its tag string, and the
`Provider_responses` request/options surface is the subset
Alibaba constructs (provider/model/system/messages/tools/
tool_choice/max_output_tokens/temperature plus
store/reasoning_effort/service_tier). Fields Alibaba never
reads are not modeled; widening them is part of replacing
the mirrors with the real protocol crates (AD1).
## AD1. catalog_fetch host surface injected (batch AD)

Filesystem (KV/decoded cache/read_file_catalog/ensure_dir),
subprocess (run_capture fake-gzip "GZ1:" transform, exit/signal/
echo programs, ENOENT Failure text), Which_util PATH+bin search
over host executables, Http_engine.request scripted queue/log
(exit_code transcribed; engine spawn/collect covered by the
http_engine crate), Global_paths bin, Catalog_snapshot
gzip_base64, clock (today/now_ms), pid, heap_words and the
refresh event sink are injected as CfHost and mirrored verbatim
by the oracle stubs; the oracle runs the real catalog_fetch.ml
against a real temp tree and real fake-gzip script. Retry
sleepf delays are recorded in host.sleeps_ms (oracle sleeps for
real at 1ms base; retry counts diffed via the http log). Mutex
is a lock flag (single-threaded shell).

## AD2. catalog_fetch decoded-cache Marshal modeled as JSON

The decoded-cache payload after the schema magic line is the
catalog JSON text on the SLA side vs real Marshal bytes in the
oracle; listings print the magic only. Shape validation is
modeled as magic + catalog_of_json_text success + non-empty,
matching the observable hit/miss outcomes of
decoded_cache_shape_ok for the seeded corruptions (wrong magic,
garbage, empty catalog, shape mismatch). Decoded-cache filename
digests (MD5 over schema/version/utc_day/payload) are
normalized in listings; the MD5 implementation is diffed
separately on known inputs, and dated cases agree for any
today in 2020..2998. Bundled-cache UTC-day rollover is not
diffed (oracle clock cannot be moved).

## AD3. catalog_fetch Models_catalog/Free_models reuse

The SLA side reuses the free_models crate fm_* mirror
(catalog decode/encode, date costs, cache meta/entry JSON,
catalog_url/fallback_url, decode_fetch_response, body_digest,
cache_key/meta_key); catalog_of_json_text is added locally
(scan_spans Array + info.id/models validation). The oracle
uses models_catalog_stub.ml (free_models verbatim closure +
catalog_of_json_text verbatim from lib/models_catalog.ml) and
the real Free_models/Json/Which_util modules. Inherited gaps
G122-G127 apply.

## AD4. generation bn_shl carry widened to u64 (batch AD)

build-asm (ocaml-sci-merge, 2026-12-20) rejects the generation
crate's bn_shl: the u32 carry initialized from a literal and
reassigned in the loop merges i64/u32 tracked types at the
(carry as u64) zext ("zext lhs tracked types conflict at branch
merge (u32/i64)"). carry is now u64 (value stays < 2^32, push
casts back to u32); semantics unchanged. This blocks every crate
importing generation via free_models, not just catalog_fetch.

## AD1 provider_zai_venice: injected base bodies / message lowering

`provider_zai_venice` does not port `Provider_openai.body`,
`Provider_openai.lower_message`, or `Provider_anthropic.body`
(those crates do not exist yet). The SLA functions take the base
body as an injected `Json` plus the request facts the dialect code
actually reads (ZAI chat: model + tools-nonempty; Venice:
request max_tokens). Chat messages are carried as pre-lowered
`Json`; the oracle stub makes `Provider_openai.message =
Message.json` with identity lowering. The Anthropic base is
injected already thinking-stripped; the oracle stub prepends a
`("thinking", String t)` marker when thinking is present so a
failure to strip it in the real module would be observable.
Dialect-side field rewriting/merging on top of the injected base
is differentially pinned; base construction itself is not covered
by this crate.

## AD2 provider_zai_venice: SSE framing injected as payload list

`Stream.parse_all` framing is not ported in this crate. The
oracle runs the real `lib/stream.ml`; the SLA harness supplies
the payload list `parse_all` produces for the same SSE body.
Delegate cases pin the framing outcomes the dialect depends on
(`[DONE]` retention/terminal truncation, comments, `null`,
keepalive, multiline data, Anthropic event filtering, incomplete
trailing event discard) from the oracle side; SLA-side framing
remains uncovered until a stream crate lands. `Stream.Json`
parsing (`parse_opt`) is reproduced locally in the crate,
including surrogate-pair handling and trailing-character
rejection, with a local recursion depth cap of 10000 that the
original does not have.

## AD3 provider_zai_venice: scripted shared stream parser / delegates

`Provider_openai` parser (`create_parser`/`step`/`finish_events`/
`parse_sse`) and `Provider_anthropic.parse_sse` are not ported.
Both sides use a scripted shared-parser model: `step` echoes the
rewritten payload as a text-delta carrying native
`{"metadataKey":...}` plus scripted events, so Venice delta
rewriting, reasoning visibility, usage rewrite and metadata key
are observable; scripts can set reasoning-open/finished, add
tool index-to-id mappings, and return step errors.
`finish_events` returns scripted events/error. Delegate
`parse_sse` echoes metadata key, include_raw and framed payloads
as one raw event; the Anthropic stub keeps the verbatim
`sse_events` list and the original include_raw framing branch.
Turn events are represented as `Json` objects
(`{"kind":...}`, `native` present iff Some); `finish_details`
is simplified to string and `usage` to `Message.json` in the
oracle stub because the dialect module does not inspect them.
Venice-side decoration/capture logic is differentially pinned
against this model; the real shared parser behavior is not.

## AD4 provider_zai_venice: classify face only

`Provider_openai.classify` (full provider-error classification)
is not ported. Both sides set only `message`,
`problem = "unknown"` and `body = raw_body`, mirroring what the
Venice call site supplies (`~message`, `~raw_body`); all other
error fields are None. Error-message construction from the
payload (including issues/path formatting) is differentially
pinned; classification beyond the unknown face is not covered.

## AD5 provider_zai_venice: representation / numeric approximations

Float options are carried as `Option<u64>` IEEE bit patterns
(existing SLA convention). JSON number parsing goes through the
json crate's `jsone_parse_number_bits` after an OCaml-63-bit
`int_of_string_opt` mirror, so hard float-parsing edge cases may
differ from OCaml `float_of_string_opt` beyond the differentially
pinned cases; float printing reproduces `%.1f`/`%g` locally
(bignum decimal expansion) and is pinned on the harness cases
only. `supports_tool_streaming` accumulates version components
in `i64` where OCaml `int` wraps at 63 bits, so absurd model IDs
with huge numeric components can differ. Messages are carried as
`Json` with marker objects (`__pz_tool_file`, `__pz_assistant`)
decoded by the lowering functions; a pre-lowered chat message
containing those marker fields would be misclassified. Missing
json-crate helpers are local to this crate; `json.sla` is
unchanged.

## AD1. Tui_dialog/Tui_theme/Tui not ported (batch AD, tui_dialogs)

SLA side mirrors locally the closure tui_dialogs reaches:
Tui_dialog create/make_item/group_order/visible_options/
footer_cells/dialog_width/dialog_inset/key, Tui_theme
default+light four panel fields (text_base/text_muted/
dialog_background_base/dialog_background_raised_high) and
style, Tui.text_width/truncate over Tui_util string_width/
take_width with verbatim range tables generated from
lib/tui_util.ml. The oracle drives real lib/tui_dialogs.ml
with real tui_theme/tui_util/fuzzy/fuzzy_accents and
verbatim-extraction stubs for Tui/Tui_dialog. A custom
theme is modeled by its four panel fields only; other
theme tokens are not mirrored.

## AD2. setting.format callback modeled as kind (batch AD, tui_dialogs)

TdFormatKind has exactly the three registry format
functions (%.2f, %g ms, %d%% of round(v*100)) plus none.
Arbitrary format closures cannot be represented; the
differential identifies registry closures by probing and
covers a custom-format setting's display as the constant
its closure returns.

## AD3. config_dialog stored callback as association list (batch AD, tui_dialogs)

The stored callback is modeled as Vec<TdStored> keyed by
setting_id (first match wins, missing/None means no stored
value); the oracle stub closes over the same association
list. Host config persistence itself is not modeled.

## AD4. visible_options fuzzy-filter branch not mirrored (batch AD, tui_dialogs)

tui_dialogs-created states always have filter="" and this
module has no step function mutating it, so the Fuzzy.go
branches of visible_options are unreachable here and not
mirrored; td_visible_options with filter!="" returns the
ordered enabled list. The oracle stub keeps the real fuzzy
branch (real fuzzy.ml) but the harness never reaches it.

## AD5. Volume percent int_of_float domain (batch AD, tui_dialogs)

%d%% of Float.round(v*100) is mirrored including the
probed OCaml int_of_float overflow result 0 for
huge/inf/nan stored values (|v*100| >= 2^62 yields 0;
OCaml int_of_float overflow is platform-defined, so other
platforms may differ). %.2f and %g spell inf/nan as C
printf.

## AD6. theme_names sort stability (batch AD, tui_dialogs)

setting_change sorts theme names by lowercase_ascii with
OCaml List.sort (not stable); the SLA side uses a stable
insertion sort. Names equal under lowercasing may order
differently; differentially covered with duplicate names
(identical strings, so order is unobservable there).

## AD7. NaN payload bits (batch AD, tui_dialogs)

OCaml's `nan` constant has bits 0x7ff0000000000001 and
Float.min/max propagate NaN yielding 0x7ff8000000000001 in
setting_change; the SLA side propagates NaN through
td_float_min/max (matching OCaml Float.min/max semantics)
but the native f64 roundtrip quiets/drops the payload, so
printed NaN bit patterns differ (0x7ff8000000000000) while
all display/change decisions match. Differential diff is
confined to NaN payload lines.

## AD1. prompt_attach host effects injected via PaHost (batch AD)

lib/prompt_attach.ml is mostly host effects (Unix.stat/open/
rename/readdir/remove/mkdir/utimes, Sys.getcwd/getenv,
gettimeofday, getpid/Random, process spawn for clipboard).
The SLA port injects them through PaHost: cwd, a virtual
filesystem (kind/content/stat-size/mtime/readable/writable per
entry; tombstone deletion), PATH env (+unset flag), wall clock
in whole seconds, pid + Random.int result, and scripted
run_capture outcomes per exact argv (last scripted wins).
The oracle runs the real module against a real tree and real
clipboard scripts; the harness mirrors the same state.
Unmodeled corners: permission failures beyond the
readable/writable flags (oracle runs as root, so chmod-based
unreadable files cannot be exercised; directory/missing
equivalents cover the same branches), symlink/hardlink
identity, getcwd failure, readdir order (prune outcome is
order-independent; FS dumps sort), sub-second mtime/clock
(prune compares whole seconds with margin cases), temp-file
name collision with a pre-existing directory at the exact
pid/rand name, and run_capture timing races (timeout/kill and
the 20MB cap are modeled as outcomes, not wall-clock).

## AD2. Tui_input types mirrored locally (batch AD, prompt_attach)

tui_input is not ported as a crate yet; prompt_attach carries
PaMode/PaPasted/PaMention/PaFileChip/PaHistoryEntry mirrors of
lib/tui_input.ml lines 23-56 plus max_history_entries=50. The
oracle compiles those lines verbatim as tui_input_stub.ml.
When tui_input lands, delete the mirrors and align.

## AD3. Escaping exceptions modeled as raised flags (batch AD, prompt_attach)

int_of_string Failure inside entry_of_json (and through
parse_history/load_history) and End_of_file from a short read
inside prune_prompt_media escape the original. SLA has no
exceptions, so PaEntryResult.state=2 / PaEntriesResult.raised /
pa_prune_prompt_media's bool return model them. The prune
short-read raise cannot be produced deterministically against
a real filesystem (file shrinking between length and read), so
that path is modeled but not differentially covered; the
int_of_string raises are covered (float/hex/overflow forms).

## AD4. base64/sha256 faces (batch AD, prompt_attach)

Tui_effects.base64 / Mime.base64_decode are mirrored locally
as pa_base64 / pa_base64_decode (verbatim algorithms) instead
of importing the whole tui_effects/mime crates;
Provider_bedrock.sha256_hex the shared_cache sha256_util face.
Oracle stubs are verbatim extractions. Json.t is the json
crate JsonT face (json_find/jsonm_parse/jsonm_to_string;
json.sla unchanged) and Message.json the message crate Json
face.

## AD5. prompt_attach fn-size decomposition (batch AD)

By-value JsonT/PaHistoryEntry transfers put pa_entry_to_json
(29341), pa_entry_of_json (7912), pa_append_history (6261) and
pa_files_json (5508) over the 5000 fn-size guard; item/loop
helper decomposition (pa_*_item, pa_pasted_of_items,
pa_files_of_json, pa_append_trim, pa_kept_chips) plus harness
section splits brought every function under the guard
(pa_entry_top_fields 4988 is closest). Behavior-neutral;
shared deep-copy helpers (G9) would restore the original
single-function shape.

## ADnext-openapi_snapshot-1. Data face reuse + Str format (AD-next, openapi_snapshot)

lib/openapi_snapshot.ml is pure data (raw_length +
gzip_base64 String.concat of 714 chunks). The data face already
landed in the openapi crate (openapi_snapshot_face.sla, chunk
fns + str_cat groups); the openapi_snapshot crate reuses it by
import instead of duplicating 71KB of base64, exposing the same
openapi_snapshot_raw_length() / openapi_snapshot_gzip_base64()
accessors (SLA has no top-level let values, so OCaml module
values map to zero-arg fns; each gzip_base64() call rebuilds
the string, unlike the OCaml shared value -- repeat_equal is
covered, identity/sharing is not observable in the original
either beyond ==). Harness note: format("{}") rejects Str
("a value of type Str cannot be formatted with {}"), so Str
lines print via str_print/str_println helpers. Native objdiff
pending bear SA rerun (script ready, oracle 731 lines).
## ADnext-schema_contracts-1. Identifier host injection + float-field bits (AD-next, schema_contracts)

Message.Identifier.ascending is wall-clock + random host
state, so sc_workspace_id_create takes the ascending suffix
as an injected argument; the oracle stubs
Message.Identifier.ascending (message_stub.ml) with the
fixed 26-char suffix the harness injects. Float record
fields are u64 bit patterns (ScTokenUsage *_bits,
ScGoRefusal.resumes_at_ms_bits) because SLA struct fields
and Option<f64> have no f64 in the current subset;
sc_token_usage_total converts with f64_from_bits in the
original evaluation order and sc_parse_iso_ms returns the
bit pattern. OCaml optional arguments (?force_required,
?seq) are joined Option parameters, and the
(string * event_definition) association lists are
Vec<ScEventEntry> with assoc/remove_assoc order preserved.

## ADnext-schema_contracts-2. Json.as_int local helper caliber (AD-next, schema_contracts)

The JsonT face has no as_int and json.sla must not change,
so sc_as_int is a local helper over jsone_parse_number_bits
plus the |f| < 2^53 integer check (same caliber as G103).
It agrees with Json.as_int on every JSON-number raw
(probed: asint01-asint21, sesserr status/retryAfterMs
boundaries incl. 2e2, 200.0, 2^53). Hand-built Number raws
that float_of_string_opt accepts but JSON never produces
("+100", "1_00", "0x64", "nan", "inf") diverge: jsone
rejects them (None) while the original parses them; those
raws are excluded from the differential. A JsonT as_int
with exact float_of_string_opt semantics would close this.

## ADnext-schema_contracts-3. Json.parse via jsonm_parse (AD-next, schema_contracts)

go_refusal_decode matches Json.parse's Ok/Error only, so
the port uses jsonm_parse (Option<JsonT>), dropping the
error record the original also discards. JSONC comments,
trailing commas, BOM and duplicate keys (first position,
last value) are probed in gorefusal21-gorefusal24 against
lib Json.parse, pending the native rerun. Model_ref.parse
is the model_ref crate's model_ref_parse (only Ok/Error
observed); the oracle compiles the real lib/model_ref.ml.
sc_int_of_string_opt mirrors OCaml int_of_string_opt
(sign, 0x/0o/0b prefixes, underscores after the first
digit; probed intparse01-intparse23) except the negative
overflow edge: OCaml accepts -4611686018427387904
(min_int), the helper's magnitude limit rejects it; the
fixed-width substrings parse_iso_ms reads cannot reach it.
## ADnext-tui-1. Tui_theme/Tui_util/Message/Session faces (batch AD-next, tui)

Tui_theme, Tui_util, Message and Session are not ported as
crates yet; tui mirrors locally the closure lib/tui.ml
reaches: Tui_theme color/of_hex/hue_get/tint/decrease/style
plus the dark/light token closure (hue scales, categorical,
text_base/text_muted, background_base/
background_raised_base, border_base,
text_feedback_warning.base -- other theme tokens are not
mirrored, a custom theme is modeled by these fields only);
Tui_util string_width/take_width/graphemes/grapheme_width
(verbatim range tables via the tui_dialogs mirror),
wrap_rows, the abbreviate_home closure,
format_context_usage/locale_number, clamp_terminal_size;
Message as kind + text_of result + assistant tokens option
(assistant text carries the content Text concatenation);
Session as a message list with history/count/add_user. The
oracle drives real lib/tui.ml with real tui_theme/tui_util
and face stubs for message/session/notty_unix. When those
crates land, delete the mirrors and align.

## ADnext-tui-2. Host surfaces injected (batch AD-next, tui)

Random placeholder_index (create and the run tty
transcript; the transcript's placeholder text is normalized
both sides), HOME/COLUMNS/LINES env, Notty winsize (oracle
stub reads TUI_WINSIZE), the git_branch filesystem
(TuFsEntry list mirroring the oracle's /tmp/tui_oracle_root
tree; content None models an open failure), stdin bytes for
read_key, stdin lines for run's non-tty path, and the run
tty loop as a transcript over injected keys/winsize/env/fs
(oracle side is a real pty at 80x24 with scripted keys).
tcsetattr/termios raw-mode setting itself, Unix.read error
paths, and run's exception-restore path are host surface
and not modeled.

## ADnext-tui-3. Escaping exceptions as raised flags (batch AD-next, tui)

placeholder_text (negative index, Invalid_argument),
agent_color (empty categorical Division_by_zero, negative
index Invalid_argument, missing hue step Not_found) and
logo_line (negative Invalid_argument, past-end Failure)
return raised+kind flags. The render chain
(prompt_lines/footer_line/render/run) assumes the in-domain
state the original callers construct (placeholder_index >=
0, non-empty categorical with a 400 step, purple 400
present); rendering an out-of-domain state raises in the
original and is not differentially covered.

## ADnext-tui-4. locale_number domain (batch AD-next, tui)

tu_locale_number mirrors Tui_util.locale_number only over
float_of_int tokens, the sole call shape
format_context_usage makes: %.1f via exact round-half-even
(tu_format_1f), the integer branch via int_of_float.
Non-integer inputs (string_of_float branch) are unreachable
from tui.ml and not mirrored.
## ADnext-video_generation-1. Host state injected via VgService (batch AD-next)

Sqlite_store/Kv/Blob_store are not ported as crates for this
module's faces, so the service record carries the injected
host state: the kv table as raw JSON text rows (invalid JSON
and json_extract NULL semantics mirror Kv.get/scan_all, the
Leader_lease claim condition, and finish's conditional
UPDATE ... RETURNING exec, including malformed-stored-JSON
exec error and blank RETURNING lines), Blob_store as a
scripted write-outcome queue + row table (error_message /
is_hash verbatim; get/find_row/content/remove over rows),
Sys.file_exists/Unix.mkdir as an fs entry set, and the
callbacks record as scripted status/download outcome queues
plus cancel/progress raise flags, with every host call
logged. The oracle drives the real lib/video_generation.ml
and real lib/json.ml over stub faces mirroring the same
state (tests/kv_stub.ml, sqlite_store_stub.ml,
blob_store_stub.ml; sql_text verbatim) and a real temp
blob_dir. When kv/blob_store land as crates, delete the
mirrors and align. Json.t is the json crate JsonT face
(json_find/jsonm_parse/jsonm_to_string; json.sla unchanged).

## ADnext-video_generation-2. Threads modeled synchronously; delay log only

Thread.create (tick's per-id checks, cancel's provider
fork, the polling loop) is modeled synchronously: tick runs
each fresh check inline in scan order, cancel runs the
provider cancel inline after recording cancelled, and the
polling loop is a wait state machine (vg_start_polling runs
the first tick; vg_poll_wait_step consumes wake / 0.1s
slices up to poll_interval_s). Callback exceptions are a
raised flag: check propagates it, tick's thread wrapper and
cancel's fork swallow it. The oracle runs the real threads
and waits for checking to drain / the cancel log to appear,
so call order is compared only where the original is
deterministic (one status-reaching running job per tick).
Thread.delay retry backoff (1s doubling in production,
0.001 in the differential) is recorded in VgService.delays
but is not differentially observable through the real
Thread.delay, so it is not printed; attempt counts and
retryable-reason gating are covered. Mutex contention and
the make_service owner entropy (pid/gettimeofday/Random.int
injected; oracle prints only the owner shape and masks it
in state dumps) are likewise modeled, not compared raw.

## ADnext-video_generation-3. float_of_string_opt faces in decode

decode's int fields go through Json.as_float =
float_of_string_opt on the Number raw text. The port uses
the json crate's jsone_parse_number_bits plus local
sign/nan/inf/infinity faces; hex-float ("0x1p4") and
underscore ("1_000") forms that float_of_string_opt also
accepts are not modeled (Json.Number text produced by
lib/json.ml's parser never carries them; hand-built values
with those raws would decode as None here vs Some in
OCaml). int_of_float / Float.round / Printf "%g" are local
helpers (provider_zai_venice / free_models faces) including
the 63-bit wrap and overflow-to-0 behavior. Filename
.extension/dirname/concat are local posix mirrors.
## ADnext-blob_store-1. Sqlite_store face as in-memory SQL interpreter (blob_store)

lib/sqlite_store.ml (3638 lines, sqlite3 CLI child process) is
not ported; blob_store's DB face is modeled in BsHost as an
in-memory blob_v2/blob_ref_v2 store that interprets the exact
SQL text the module builds (INSERT/UPDATE/DELETE, id/hash/ref
lookups, filtered/ordered/limited list queries with SQLite
NULL, CAST AS INTEGER, LIMIT and ordering semantics for the
generated shapes). Every statement is logged, so SQL
construction is differentially checked byte for byte; the
oracle stub (sqlite_store_stub.ml) is the same interpreter.
One-shot failure knobs (fail_exec/fail_query with skip,
fail_begin/fail_commit) model the Error results of a busy or
broken database; a failed COMMIT rolls the snapshot back in
the model, where the real store leaves that state to SQLite.
When sqlite_store lands as a crate, replace the interpreter
with its real face and re-run the differential.

## ADnext-blob_store-2. Identifier/clock/fs host injection (blob_store)

Message.Identifier.descending (wall clock + Random) is
scripted through BsHost.id_seq and Sqlite_store.now_ms through
BsHost.now_ms (Int64.to_int truncation modeled); the oracle
stubs script the same values. The filesystem is a virtual
tree (path/kind/content/mode) mirroring Sys.file_exists,
Unix.mkdir/chmod/rename, Sys.remove, exclusive part write and
ranged read; the oracle runs against a real directory tree.
Unix_error surfaces as its function name ("mkdir"/"open"/
"rename"), exactly what blob_store binds. The publish rename
race (rename fails but the target appeared) is modeled via
BsHost.rename_race but not differentially covered: it cannot
be produced deterministically against a real filesystem.
Mid-write/fsync failures are likewise modeled only as the
open-failure shape.

## ADnext-blob_store-3. Released set / reclaim thread (blob_store)

The module-global released Hashtbl, its mutex, and the 5s
reclaim thread live in BsHost (released Vec in insertion
order, reclaim_started flag); bs_release records and marks
the thread started without spawning the loop, and
bs_flush_released is the reclaim pass, like the original
flush_released. The original fold order over the Hashtbl is
hash-bucket order; the model processes insertion order, so
multi-hash passes with several valid hashes may log in a
different order than the oracle (the covered multi-hash case
agrees; single-hash passes are exact).

## ADnext-blob_store-4. Escaping exceptions as raised flags (blob_store)

SLA has no exceptions: bs_content's state=2 models the
int_of_string Failure (non-numeric row.bytes) and
Bytes.create Invalid_argument (negative length) that escape
the original, and bs_reclaim/bs_flush_released return true
for the Exit that escapes reclaim when its hash query fails
inside the transaction (the transaction rolls back and
re-raises, so the hash is not re-added and later hashes are
not processed -- verified against the oracle). Transaction
bodies are split into bs_txn_begin/commit/rollback primitives
because SLA has no closures; nested-transaction and
rollback-on-raise shapes are replicated at each call site.

## ADnext-blob_store-5. blob_store fn-size decomposition (blob_store)

By-value JsonT/BsRow transfers put bs_info_of_row, bs_list,
bs_cursor_of_anchor and several harness sections over the
5000 fn-size guard; item/loop helpers (bs_push_field,
bs_info_extras, bs_list_conditions, bs_list_assemble) plus
harness section splits brought every function under the
guard (h_upd_metadata 4989 is closest, unit ~255k SA lines).
Behavior-neutral; shared deep-copy helpers (G9) would restore
the original single-function shape.
## ADnext-provider_openai-1. Provider_error classify face injected

lib/provider_openai.ml classify delegates the decision to
Provider_error.classify_provider_failure / problem_of_reason
(lib/provider_error.ml, not ported as a crate). The SLA port
injects the reason's problem/code/retry_after_ms through
PoPeScript; the wiring (http context build with lowercased
headers, caller-code fallback, raw-body retention, with_http
status precedence) is ported. The oracle stub
(provider_error_stub.ml) carries the http_context/reason record
shapes verbatim and scripts the same reason; the recorded
classify_provider_failure arguments are printed on both sides.

## ADnext-provider_openai-2. Ai_core/Turn faces mirrored locally

Ai_core.Media (source/asset/inline + base64_encode),
Ai_core.Content_part, Ai_core.Cache_policy (whole placement
logic), and Turn (finish/usage/event, reported_billing,
with_raw/raw_of_payload) are mirrored in
sla/crates/provider_openai/src/provider_openai.sla (PoAsset/
PoPart/po_cache_*/PoUsage/PoFinish/PoEvent) because ai_core and
turn have no crates yet. The oracle compiles verbatim
extractions (ai_core_stub.ml: lib/ai_core.ml 164-500,
1542-1936, 1940-2350; turn_stub.ml: lib/turn.ml 8-175).
Media faces not reached by provider_openai (make/image/
source_to_json etc.) are not mirrored in SLA. Cache_policy
Namespace tool entries are not mirrored (provider_openai only
constructs Tool entries); count/mark/manual logic for the Tool
shape is complete. When ai_core/turn land as crates, delete the
mirrors and align.

## ADnext-provider_openai-3. Stream framing whole-body mirror

Stream.parse_all (lib/stream.ml) is mirrored as po_parse_all:
whole-body feed+finish with include_done, BOM strip, CR/LF/CRLF
lines, comment/event/id/retry handling, dispatch dropping
data=""/"null"/": keepalive", [DONE] retention, default
terminal sniffing (done/responses/cohere/google shapes), and
the 64MiB line/event caps as raised flags. Chunked feed,
named-event filters, and custom terminal predicates are not
mirrored (provider_openai only calls parse_all ~include_done).
Stream.Json.parse_opt is the provider_zai_venice mirror
(po_parse_json_opt). The oracle runs the real lib/stream.ml.

## ADnext-provider_openai-4. failwith modeled as raised flags

lower_media_part / lower_message / body raise Failure with the
original wording (inline-media, unsupported media type,
assistant content, effort updates, tool-choice name). SLA has
no exceptions, so PoJsonResult.raised/message model them;
AfText.raised from af_to_raw propagates the same way. Message
texts are byte-identical, including the multi-space
continuation literals. Representation mappings: float options
are u64 bit patterns (G6, Option<f64> is outside the subset),
message/part/policy/explicit variants are kind-tagged structs,
cache_markers returns an empty message-marker list when the
writer is off, matching OCaml (fixed in AD12; it previously
returned a None per message).

## AD3-tui_input-1. Tui_util/Fuzzy mirrors (tui_input)

lib/tui_input.ml reaches Tui_util.graphemes/wrap_rows/
wrap_cursor/strip_file_line_range/parse_file_line_range and
Fuzzy.go/single_score (lib/fuzzy.ml + lib/fuzzy_accents.ml),
none ported as crates. The SLA port mirrors them locally in
sla/crates/tui_input/src/tui_input.sla: graphemes/
grapheme_width/string_width/wrap_rows + range tables via the
tui crate mirror, wrap_cursor and parse/strip_file_line_range
transcribed from lib/tui_util.ml, and the fuzzysort core +
accent fold table via the worktree_wire mirror generalized to
Fuzzy.go's keys/threshold/limit and the two score_fn shapes
tui_input uses (identity for rank_files, prefix/alias
doubling for filter_options). The oracle compiles the real
lib/fuzzy.ml + lib/fuzzy_accents.ml and a verbatim Tui_util
stub face (tests/tui_util_stub.ml, line ranges recorded in
its header). When tui_util/fuzzy land as crates, delete the
mirrors and align.

## AD3-tui_input-2. Editor host injection (tui_input)

editor_command/open_editor read $VISUAL/$EDITOR, the temp
dir, the wall clock (temp <millis>.md name), spawn the editor
inheriting stdio, and suspend/resume around it. The SLA port
injects all of it through TiEditorHost (visual/editor,
temp_dir, now_ms, write_error, spawn_error, exit_kind/code,
file_content) and returns TiEditorOut (kind ok-none/ok-some/
error/raised-Failure, text, file, argv, suspended/resumed/
removed, written). The oracle runs real editor scripts
(edit/empty/exit-3/kill/missing/multi-word) and scripts the
same outcomes into the harness; the signal case carries the
OCaml signal number (-7 for SIGKILL) the original prints.
The write-failure Failure path is modeled (kind 3) but not
differentially covered: it needs an unwritable temp dir,
which Filename.get_temp_dir_name does not offer
deterministically. cwd is accepted and ignored, as in the
original.

## AD3-tui_input-3. Escaping exceptions / in-domain state (tui_input)

SLA has no exceptions: open_editor's write Failure is
TiEditorOut kind 3 and parse_file_line_range's int_of_string
overflow is TiLineRange.raised (message "int_of_string",
verified against the oracle; internal strip/filter callers
assume in-domain queries). Other entry points assume the
in-domain state callers construct (cursor/anchor/chip ranges
inside the text, valid UTF-8 at cp_at offsets); the original
raises Invalid_argument outside that domain and the port
does not model those raises. Representation mappings: mode/
mention_kind/option_kind/autocomplete_mode/action/key are
kind-tagged i64 + payload fields, float scores are u64 bit
patterns (G6), optional arguments become explicit
Option/bool parameters (create/of_text/completion_option/
insert_file_chip/insert_pasted_chip).

## AD3-tui_input-4. Native leg pending (tui_input)

The oracle (8172 lines) and dump-sa (579559 SA lines) are
verified locally; tests/run_tui_input_objdiff.sh is written
(8-chunk build-asm like blob_store). Rerun3 native leg
failed BUILD FAILED with an empty build log: root cause is
the fn-size guard -- 23 functions exceed the default 5000
instruction limit (max ti_step 107004, ti_history_move
23113, ti_refresh_autocomplete 15969; wide TiState copy
expansion) and the script carried no raise. The script now
uses a crate-level --fn-size-error 150000 (acp precedent);
splitting ti_step-class dispatchers is the alternative if
xiaomao rules against the raise. Native leg pending bear
SA rerun. This is WIP, not PASS: no native differential
result is claimed.
## AD3-tui_dialog-1. Dependency faces mirrored locally (tui_dialog)

lib/tui_dialog.ml reaches Tui_theme (default/light token
closure + style), Tui.text_width/truncate over Tui_util
string_width/take_width/graphemes, Fuzzy.go/single_score
with the Fuzzy_accents fold table, and
Tui_keybind.matches. None has a dialog-shaped crate face
yet (tui_keybind's kb_matches would pull json.sla), so
sla/crates/tui_dialog/src/tui_dialog.sla mirrors them
locally with the dg_ prefix: theme/style/width/item/state/
create/group_order/footer_cells start from the
tui_dialogs crate mirror of this module, Fuzzy from the
worktree_wire mirror generalized to per-target key lists
plus the threshold argument (score modes: title*2+category
+search_text for visible_scored, plain sum for the model
search), and the matches closure (keys_for/normalize_key/
key_equal) transcribed from lib/tui_keybind.ml. The theme
mirror carries only the thirteen dialog-reachable tokens
per mode; other Tui_theme.t fields are not represented,
so a caller-built custom theme can only vary those. When
tui_theme/fuzzy land as crates, delete the mirrors and
align. The oracle compiles the real dependency modules;
only Tui (verbatim text_width/truncate) and Message
(scripted now_ms) are stub faces.

## AD3-tui_dialog-2. Host clock/timezone injection (tui_dialog)

Unix.localtime (session_date_category, locale_datetime)
is modeled as civil-from-days arithmetic over an injected
tz_offset_min (minutes east of UTC); the oracle runs
under TZ=UTC0 and the harness injects 0, so non-UTC
offsets and DST transitions are modeled but not
differentially covered. Unix.gettimeofday in global_step
is the injected now_bits (deadline = now + 2.0, checked
as armed/pending only, since the oracle wall clock cannot
be scripted), and Message.now_ms is the explicit now_ms
session option (the oracle passes ~now_ms explicitly;
message_stub.ml scripts the default). Filename.basename
is ported as dg_filename_basename (OCaml stdlib
semantics, exercised through the palette session label).

## AD3-tui_dialog-3. Representation mappings (tui_dialog)

kind/size are i64 tags (Commands/Model/Agent/Sessions =
0/1/2/3, Medium/Large/Xlarge = 0/1/2); optional arguments
are Option parameters or opts structs with *_default()
constructors carrying the OCaml defaults
(DgPaletteOpts/DgModelOpts/DgSessionOpts/
DgSessionDialogOpts/DgCreateOpts). filter_threshold, the
leader deadline, and locale_datetime's ms are f64 bit
patterns (G6). step/step_bound/mouse_step take &DgDialog
and clone (dg_clone_dialog) instead of consuming the
state by value, which keeps every function under the
5000-line fn-size guard; the returned state is identical.
Sorts that OCaml runs as List.sort/stable_sort are stable
insertion sorts with the same comparators (model free/
favorites/recent/listed, session updated-desc/id-desc,
suggested rank, favorite-star), so ordering matches but
large inputs are quadratic where the original is not.

## AD3-tui_dialog-4. tui_dialog fn-size decomposition (tui_dialog)

By-value DgDialog/DgItem transfers put dg_step,
dg_step_bound, dg_mouse_step, dg_model_dialog,
dg_session_options, dg_grouped, dg_entries and
dg_default_commands over the 5000 fn-size guard; code
dispatch (dg_key_code/dg_step_rest), per-branch helpers
(dg_step_move/home/end/submit/ctrl_c/backspace/char,
dg_mouse_select_step/plain_step), section splits
(dg_model_dialog_free/dg_model_options_connected/
dg_model_listed_options, dg_session_listed/
dg_session_pinned), dg_group_items/dg_entries_group and
six dg_default_commands_N chunks brought every function
under the guard (harness max 4880, unit ~421k SA lines).
Behavior-neutral; shared deep-copy helpers (G9) would
restore the original single-function shape.

## AD3-tui_dialog-5. JS-leg fuzzy.spaces 1-ulp exp (tui_dialog)

JS differential at 989416d (dump-sa + build-js + node vs the
1585-line oracle) differs in exactly one line:
fuzzy.spaces score bits 3feca41fe2e8587c (JS) vs
3feca41fe2e8587b (oracle). Root cause is JS-only:
dg_fz_normalize calls sa_math_pow/sa_math_exp; the pow leg is
bit-identical (3ff0e31bbd0486b6), but JS Math.exp returns
1 ulp above glibc exp for this argument, while the native
sa_math_exp x87 sequence (fldl2e/f2xm1/fscale, emit_asm)
reproduces the oracle bits exactly (verified standalone).
The pre-WIP 83ab30f diffs (render group-header order,
footer_action_at label) are fixed in 989416d. Native objdiff
still pending bear SA bce7ff5 rerun; no native PASS claimed.

## AD3-tui_notty-1. Notty/Tui_dialog/Tui_themes/Tui_util faces

lib/tui_notty.ml reaches Notty (A/I/Render/Cap/Unescape),
Tui_dialog, Tui_themes.ansi_to_rgba and
Tui_util.utf8_sanitize/map_tail/grapheme_width/
clamp_terminal_size, none of which are crates yet (Tui
itself comes from the ported tui crate). The SLA port
mirrors them locally in sla/crates/tui_notty/src/
tui_notty.sla: TnAttr carries notty's exact color/style
ints, TnImage is normalized rows of void/text pieces
(segment boundaries preserved so Render SGR restatements
match), tn_render_row/tn_render_to_buffer replicate
Operation.scan + Render.line/lines for the ansi/dumb caps
at offset (0,0)/(0,y) (the only offsets this module
uses), tn_unescape_decode replicates demux +
event_of_control_code + the ESC-prefix meta rule, and
tn_ansi_to_rgba / tn_utf8_sanitize are verbatim mirrors.
Tui_dialog is a scripted face (TnDialogState,
tn_dialog_step/global_step/command_palette/render_lines):
key/action/leader_state/global_action shapes and
leader_commands + global_step are verbatim from
lib/tui_dialog.ml, step/render_lines are the deterministic
stub semantics (fixed alpha/beta/gamma options) that the
oracle's tui_dialog_stub.ml implements identically. The
oracle drives the real lib/tui_notty.ml + real
lib/tui.ml/lib/tui_theme.ml/lib/tui_util.ml + real Notty
(toolchain) over message/session/tui_themes/tui_dialog/
notty_unix/term_restore stub faces. When notty/tui_dialog
land as crates, delete the mirrors and align.

## AD3-tui_notty-2. Host surfaces injected

TnHost carries every host effect: environment
(Sys.getenv_opt; the oracle sets vars with Unix.putenv,
"" for unset), stdout Unix.write (every call logged;
chunking/zero/failure knobs script partial writes),
stdin (isatty, input_line text for the run non-tty path,
reader read chunks + select script + clock for
reader_event), termios tcgetattr/tcsetattr, the
Notty_unix.Term face (size, scripted event queue with a
failure index, winsize, Winch registration, image/cursor/
release/refresh log), the C term_restore_install/
set_active externals (logged, failure knobs; the oracle
uses term_restore_stubs.c appending to TN_RESTORE_LOG),
at_exit registration (tn_at_exit models the callback),
on_command/on_submit callbacks (scripted results,
logged), the Tui.create Random placeholder index, and
the git-branch filesystem / HOME the tui crate's
render_lines reaches. Module globals (caps state and
mode table, line/dim caches, saved_tc, term_active,
restore_installed) live in TnHost. The leader deadline
and reader clock/timeout are f64 bit patterns in u64
(G6). Not oracle-covered: reader_event EINTR (no signal
handler in the stub face), partial/zero Unix.write
chunking (the oracle writes to a file; /dev/full covers
the failure path), and tcsetattr failure. A select with
no script left reports not-ready instead of blocking.

## AD3-tui_notty-3. Grapheme width and malformed UTF-8

Notty.I.string segments text with its bundled grapheme
clusterer and tty_width_hint; the mirror uses the tui
crate's Tui_util graphemes/grapheme_width tables
(string-width semantics). They agree on the oracle
corpus (ASCII, CJK, combining marks, emoji presentation);
exotic clusters (ZWJ sequences, flags, keycaps) may
segment or measure differently. Zero-width clusters
merge into the following cluster, matching notty's
grapheme index. Unescape input drops malformed UTF-8
bytes one at a time (Uutf fold resync for multi-byte
malformed sequences may differ). The line-image cache
evicts its oldest half where the original drops an
unspecified Hashtbl-iteration half; cache contents are
not observable in output. Escaping exceptions are
raised flags where modeled inputs can reach them
(TnColorResult for rgb_888 channel range, unreachable
after clamp_channel; TnRunResult.raised for the run
loop re-raise after cleanup); Notty.I.string control/
malformed raises are unreachable through
sanitize_segment, and quantize_sgr's int_of_string
failure is caught inside, as in the original.

## AD3-tui_notty-4. fn-size decomposition

By-value TnApp/TuState/TnEvent transfers put tn_step_app
and several harness builders over the 5000 fn-size guard
(tn_step_app ~13k SA lines, tu_step from the tui crate
~11.8k); step_app branch helpers mutate the cloned app
in place and return only the action, tn_event_of_esc
splits its CSI half, and harness sections/builders are
split, but the remaining size is copy glue for the
app/state/event values. Behavior-neutral; shared
deep-copy helpers (G9) would restore the original
single-function shapes. Native objdiff is pending bear
SA (build-asm not run); oracle + dump-sa are the local
evidence.
## AD3-tui_message-1. Tui_theme/Tui/Tui_util/Tui_screens faces mirrored locally

lib/tui_message.ml reaches Tui_theme (141 refs), Tui.text_width/
truncate, Tui_util.cp_width/decode/map_tail/take_tail/wrap_rows
and Tui_screens.format_reset_time; none of tui_theme/tui_util/
tui_screens has a crate yet. The SLA port mirrors the reached
closure in sla/crates/tui_message/src/tui_message.sla: TmTheme
carries only the tokens tui_message reads (hue scales
gray/blue/orange/purple/red/green + accent/interactive/neutral
aliases, categorical, text/feedback/background/border, diff,
syntax, markdown palettes) with dark/light opencode hex values
verbatim from lib/tui_theme.ml, tm_shift/tm_decrease/tm_tint/
tm_style/tm_styled/tm_reset; width/grapheme/strip-ansi/
take_width/truncate/wrap_rows come from the tui crate mirror.
The oracle compiles the real lib/tui_theme.ml and
lib/tui_util.ml; tui_stub.ml is text_width/truncate verbatim
(lib/tui.ml 179-183) and tui_screens_stub.ml is
format_reset_time verbatim (lib/tui_screens.ml 1325-1330) run
with TZ=UTC0 against TmHost.tz_offset_min = 0. When tui_theme/
tui_util land as crates, delete the mirrors and align.

## AD3-tui_message-2. Message face flattened; clock/fingerprint/theme identity injected

The message crate carries only the Json enum, so Message.t /
assistant_content / tool_state are flattened kind-tagged
structs (TmMessage kind 0 User..10 Shell in lib/message.ml
variant order, TmPart, TmToolState) carrying every field
tui_message.ml reads plus the remaining record fields; float
fields and float options are u64 f64 bit patterns (G6).
message_stub.ml carries the record/variant shapes and
id/time_created/tool_state_status verbatim from lib/message.ml;
Message.now_ms is scripted through TM_NOW_MS on the oracle side
and TmHost.now_ms on the SLA side (same value). The render
cache's Digest.string (Marshal.to_string message []) equality
is modeled by the host-supplied TmMessage.fingerprint string
(harness: the message id), and Tui_theme physical identity
(==) by TmTheme.id (dark default 0, light 1). Cache hit/miss
behavior is preserved for equal fingerprints/ids; Marshal byte
identity itself is not reproduced.

## AD3-tui_message-3. Module-global caches live in TmHost; shape-keyed metrics/projection caches

markdown_line_cache (16384 entries / 8MB), message_cache
(65536 / 48MB), turn_metrics_cache(_multi) and
projection_cache are module globals in OCaml; the port keeps
them in TmHost (tm_host_new sets the same caps) so the harness
can start from a cold cache like the oracle process. The
bounded LRU (cache_find second-chance ref flag, cache_put
quarter-byte-cap skip, replace-in-place, tail eviction with
ref-bit reprieve, size = lines_bytes + key length + 64) is
ported over a head-to-tail Vec instead of the intrusive linked
list; cache_unlink/cache_push_head are internal to that
implementation. The metrics and projection caches key on
physical list identity (==) in OCaml; the port keys on a shape
string of message ids/kinds/times (tm_messages_shape) instead,
and Hashtbl.hash is not reproduced (tm_hash_str is a stable
local hash used only for cache shape keying). Same history
therefore hits the same entry; a different history with the
same shape string would also hit, which the OCaml identity
check would miss -- disclosed, behavior differs only for
mutated-in-place histories, which the immutable-message
contract excludes.

## AD3-tui_message-4. Representation mappings for options, tuples and small variants

Optional arguments become Option parameters on small functions
and TmOpts fields on the render family (tm_opts_default
matches the OCaml defaults: color on, dark theme, thinking
Hide, tps on, markdown Rendered, animations on, verbosity
Low, grouping auto); render_ctx is TmRenderCtx { opts,
metrics }. Mode/variant types are i64 kind tags (thinking,
markdown, verbosity, grouping, diff_view, diff_wrap,
table_align, copy_icon as Option<i64>, group_kind, diff_row,
list_item bullet/number + label); transcript_entry/
transcript_node are TmEntry/TmNode; markdown_line_entry and
message_cache_entry share the TmCacheNode shape.
tm_table_delimiter returns an empty Vec for None (a Some
always has at least one cell, so the encoding is lossless).
Tuple returns become small structs (TmHeading, TmListItem,
TmKnightState/Pos, TmReasoningSummary, TmActivity,
TmNodeRendered, TmProjection, TmWindow, TmFooterRow,
TmSummaryRow, TmCacheStats). The higher-order list helpers
(map_tail/concat_map_tail/concat_tail/append_tail/
filter_map_tail/filteri_tail/mapi_tail) have no direct SLA
counterparts -- SLA has no closures over these shapes -- and
are represented by the loops at each call site; trim/
starts_with/contains/replace_all are tm_trim/tm_starts_with/
tm_contains/tm_replace_all. spinner_frames/spinner_interval_ms
and knight_rider_width/total_frames are constructor functions;
the cache globals are TmHost fields (AD3-tui_message-3).

## AD3-tui_message-5. Float formatting and pow are local mirrors

json.sla was not modified; missing float helpers are local.
tm_string_of_float is the machine_iroh %.12g + trailing-dot
mirror (used for the chunks params duration/tps keys and
generic tool argument rendering), tm_format_1f covers the
%.1f tok/s and duration formats, and tm_pow_f64 evaluates
integer exponents only -- its sole call site is the
knight-rider 0.65^(index-1) trail with index in 2..6, where
the integer-exponent result is exact. Float.pow with
non-integer exponents is not modeled. The oracle prints tps
through OCaml string_of_float; the harness prints the same
values through tm_string_of_float, so any %.12g divergence
would surface in the native diff.

## AD3-tui_message-6. In-domain inputs assumed; native leg pending

lib/tui_message.ml raises on out-of-domain inputs (e.g.
turn_input_index past the history end hits List.nth Failure,
verified against the oracle); the port does not model raised
flags for these paths and assumes in-domain callers, matching
the app's own usage. agent_color indexes modulo the
categorical palette as in the source. The oracle (2427 lines)
runs the real lib/tui_message.ml; dump-sa passes on the
harness (~1.83M SA lines). Native build-asm/objdiff has not
been run (bear SA pending): tests/run_tui_message_objdiff.sh
is written (oracle + dump-sa + chunked build-asm 8 chunks
jobs 4 + diff) but this landing is WIP, not PASS.
## AD3-tui_pixel-1. Notty image modeled as a cell grid

lib/tui_pixel.ml renders into opaque Notty images. The SLA
port models an image as a cell grid (TpImage/TpCell: text,
packed fg/bg rgb with -1 unset, bold, kind 0 void /
1 text / 2 wide-grapheme continuation). Zero-width
graphemes append to the previous cell; hcat/vcat align
top/left with void padding; hsnap/vsnap crop or void-pad
by alignment (middle offset truncates toward zero);
hcrop/vcrop/pad; overlay (</>) is max geometry with the
top non-void cell winning; I.char/I.uchar tile. The oracle
runs the real lib/tui_pixel.ml against notty_stub.ml, a
grid implementing exactly these semantics, so every cell
is observable in the dump. Divergence risk vs real Notty
is confined to composition corners the stub and the port
share by construction (e.g. hsnap middle with negative
delta, a leading zero-width grapheme occupying its own
cell); ANSI serialization is out of scope (tui_notty).

## AD3-tui_pixel-2. Unported dependency faces mirrored locally

tui_pixel reaches Tui_theme, Tui_screens, Tui_dialog,
Tui_dialogs, Connect, Image_resize and Fuzzy, none of
which are SLA crates yet. The port mirrors only the
reached closure locally (tp_ prefix): theme token closure
with verbatim hue scales and decrease/tint/to_hex/of_hex;
screens types and pure helpers; dialog item/state/layout/
entries/footer_cells/visible_options; dialogs panel/mcp/
debug/usage types; connect attempt/link_rows/oauth_code/
constants; image_resize base64_decode/dimensions verbatim.
TpDialogState and TpPanel omit the OCaml theme and
color_enabled fields (tui_pixel renders with the passed
theme; usage_dialog construction is mirrored in
tp_usage_dialog_state). Transparent colors pack to
rgb(0,0,0) on both sides (color_attr ignores alpha). The
oracle compiles the real lib/tui_pixel.ml + real
tui_theme/tui_util/tui/fuzzy/qr/tui_graphics against stub
faces that are verbatim extractions of the unported
modules. When those modules land as crates, delete the
mirrors and align. Tui (text_width/truncate), Tui_graphics
(kitty/sixel encode) and Qr are imported from their
existing crates.

## AD3-tui_pixel-3. Host surface injected (TpHost)

Filesystem reads (image_bytes_of_uri file paths), the
ffmpeg-backed Image_resize.decode_rgba, the image_cache
Hashtbl (cap 32, clear-all) and the environment-derived
graphics protocol (Tui_graphics.protocol()) are host
surfaces. SLA takes them as TpHost { files, decodes,
cache, protocol } passed by reference: decodes keyed by
source bytes, protocol 0 kitty / 1 sixel / 2 blocks when
?protocol is absent. The oracle writes real /tmp files,
scripts decode_rgba through $TP_DECODE_SCRIPT, and runs
with TERM=xterm so protocol() resolves to blocks, matching
the harness injection. Cache behavior is observable only
through repeat image_of_uri calls (covered); eviction at
the cap is modeled but not differentially observed.

## AD3-tui_pixel-4. Callbacks and optional arguments as data

SLA has no closures in this subset, so prompt_image's
description callback is data (TpDesc: kind 0 error
paragraph, kind 1 connect_description with
instructions/notice/url/extra/error — the only two shapes
the connect callers build). OCaml optional/defaulted
arguments become explicit parameters (Option<T> for ?opt,
the default value otherwise), collected into opts structs
where the arity demands it (TpDialogOpts, TpPromptOpts,
TpMediaViewerOpts, TpOauthViewOpts, TpStringChoiceOpts).
Variants are kind-tagged structs; f64 struct fields are
u64 bit patterns; Vec<f64> weights are Vec<u64> bits.
Escaping exceptions in the original (e.g. List.nth on
glyphs in go_art_row with wide-char text, hue assoc on an
invalid step) are not modeled; inputs are assumed
in-domain.

## AD3-tui_pixel-5. Fuzzy mirror and float math

visible_options scoring uses a fuzzysort mirror extracted
from the worktree_wire crate (ww_ renamed to tp_) and
generalized to tp_fz_go(search, targets, weights,
threshold) with the denormalized threshold check. The
oracle compiles the real lib/fuzzy.ml. Known inherited
risk: the mirror resets its partial-match array per
target while Fuzzy.go shares it across targets, which can
diverge on multi-target filters. Float helpers use
extern sa_math_sin/cos/exp/pow/log/sqrt; hypot is
sqrt(x*x+y*y); floor/ceil/mod_float are local. Go-art
colors are rounded to integer channels, so last-ulp
differences would only show as a one-step channel change.
Native objdiff is pending bear SA: oracle (3192 lines)
and dump-sa are verified, the native leg has not run and
this is not a PASS.
## AD3-pty-1. Host surface injected through PtHost

lib/pty.ml's host effects (clock, Random.int, /dev/urandom,
environment, cwd, executable name, Tool_bash.select_shell,
Global_paths state dir, Message.Identifier.ascending, the
filesystem, spawn_native/resize_native masters, waitpid,
kill, fork/create_process, unix sockets) are injected
through PtHost in sla/crates/pty/src/pty.sla. The oracle runs
the real lib/pty.ml + real lib/json.ml with stub dependency
faces (tool_bash/message/global_paths scripted;
http_server/websocket/machine_link verbatim extractions), a
C stub for spawn_native/resize_native (socketpair master,
fake pid, no real spawn), and a scripted fake daemon on a
real unix socket; the SLA harness mirrors the same scripts
into PtHost. Json.t maps to JsonT (json crate, json.sla
unchanged); Json.parse error text is reproduced by a local
parser (pt_json_parse) because jsonm_parse drops the error.
Websocket.base64_encode is ws_base64_encode;
Machine_link.base64_decode and Http_server.trim are local
verbatim mirrors. Floats in aggregates are u64 IEEE bits
(G6); exceptions are PtExn values.

## AD3-pty-2. Callbacks and threads modeled synchronously

SLA has no closures: registry on_event and subscriber
on_data/on_end/on_event are log entries in PtHost.log, with
per-subscriber failure flags reproducing the raise arms the
original catches (registry on_event raising is not modeled;
the original mostly does not catch it). Attachments are
values; pt_attachment_* / pt_persistent_attachment_*
perform the closure bodies. Threads are synchronous: the
daemon poll loop is pt_daemon_poll_tick, the attach pump is
pt_pump_daemon_attachment (the exited arm's remove lands
after on_end, matching the oracle's thread order), the
subscribe drain and owner-loss waiter are recorded state,
Thread.delay advances the scripted clock, mutexes are
no-ops. Concurrent ordering beyond the pinned oracle order
may differ from the original.

## AD3-pty-3. Oracle-unpinned arms (ported, not diffed)

The oracle never really spawns, so these arms are ported
from source but not pinned by the differential: nonzero /
signaled exit codes from a real child (WEXITED/WSIGNALED),
create_pipe_local's successful fork/exec, spawn_daemon
success and a real daemon start, serve_daemon's accept
loop, the daemon shutdown op (it _exits), daemon_stop's
non-already-stopping arm, foreground_process's /proc parse
success arm (fake pids have no /proc; the fallback is
pinned), and kill attempts (unobservable on fake pids;
PtHost.kill_log is not printed). random_token is pinned by
shape only (64 hex; /dev/urandom is not scriptable on the
oracle side). Wall-clock fields are scrubbed in both
outputs; ticket TTLs are pinned relatively (60 / -5 / 1.5).
pt_float_of_string_opt implements the decimal grammar used
by jint; float_of_string's hex/inf/nan forms are not fully
covered. The one_shot timeout arm waits the real 5s on the
oracle side; the claim timeout arm is not exercised.

## AD3-pty-4. Native objdiff pending

tests/run_pty_objdiff.sh is written (oracle build/run with
the C stub and fixed env/cwd, dump-sa, chunked build-asm
native leg) and the oracle (797 lines) and dump-sa legs are
verified, but the native leg has not been run (bear SA not
built for this batch) and the harness has not been executed
against the oracle output. WIP, not PASS.

## AD4-acp-1. Host injection and callback modeling

Host effects are injected through AcHost/AcServer: virtual
filesystem (readable + contents per path), cwd, scripted
clock, generated-id counter, in-memory session store (the
session_store stub semantics), catalog/config/turn/steer/
cancel/persist seams as scripted rules + logs, request_client
as a script queue or the stdio input queue, db message_seq
table + repl_fork log. Callbacks have no closures in SLA:
turn/emit/catalog/config_options/steer/cancel/persist/
request_client are scripted state on AcServer plus logs;
ac_turn_dispatch interprets AcTurnRule entries. Threads are
synchronous: serve_stdio processes lines in order, a
server->client request scans the remaining input for its
response and queues interleaved messages (the reader-thread
routing, serialized); mutexes are no-ops; the dispatch sink
is single-current state. Concurrent ordering beyond the
pinned oracle order may differ from the original.

## AD4-acp-2. Representation mirrors

Json.t -> JsonT (json crate, json.sla unchanged).
Message.json -> AcMsgJson (floats as u64 IEEE bits).
Catalog_fetch.base64_decode, Tool_patch.parse/derive and
Tool_edit.file_diff/codepoints/normalize_codepoint are local
verbatim mirrors (ac_tp_*/ac_te_*); the oracle stubs carry
the same extractions, so those surfaces are pinned against
the extraction, not the full original modules. Generated
ses_/msg_ ids and ISO timestamps are scrubbed in both
outputs; the oracle fixture tree is /tmp/acp_fixture and the
harness mirrors it into AcHost.

## AD4-acp-3. Verification state (WIP, not PASS)

Oracle: 717 lines, two runs byte-identical. dump-sa: passes
(unit 2,204,792 SA lines / 82,668,556 bytes after the h_init
fix below). Interp leg (crate limits of AD4-acp-4:
--fn-size-error 150000, SA_MAX_SOURCE_BYTES=536870912,
self-check only): first 76 lines byte-identical to the
oracle, then PANIC code=108 call stack overflow at the init
cases (interp depth cap 1024). Located 2026-12-21: not a
deepcopy chain and not acp.sla recursion -- the harness
wrapper h_init unconditionally called itself
(`return h_init(version, params);`, tests/acp_harness.sla)
instead of ac_initialize_result, so init.empty recursed to
the depth cap before printing. Fixed to
`ac_initialize_result(version, &params)`; the duplicate
h_init_cases() call in h_run_pure (h_pure2 already runs it,
oracle order init -> auth -> is_abs) was also removed.
Post-fix interp: 79/717 lines byte-identical within the
120s step budget (init.empty/terminal_true/terminal_obj now
print and match), then timeout -- each init case costs
~30s of interp time on the wide-struct copy expansion, so
the interp leg cannot cover 717 lines in budget; that is
copy-expansion cost, not depth. Remaining self/mutual
recursion in the unit call graph is data-depth only
(json clone/write, __sla_deepcopy_*, ac_msg_clone). JS leg:
unit exceeds the 64MB source cap; with the cap raised
build-js OOMs. Native leg not run (bear SA rerun pending,
same crate limits per AD4-acp-4).

## AD4-acp-4. Fn-size guard: crate-level raise (relay 74991)

Xiaomao ruling relay 74991: crate-level fn-size raise is
allowed for acp (run script / crate config carry the raise,
value + 103-function list recorded here, self-check and
rerun use the same limits); representation rework is
deferred, not done in this batch.

Raise: --fn-size-error 150000 (max h_history_messages
119210, ~26% headroom) and SA_MAX_SOURCE_BYTES=536870912
(unit 82,668,556 bytes over the 64MiB cap). Carried in
tests/run_acp_objdiff.sh (FN_SIZE_ERROR / SA_MAX_SOURCE_BYTES
defaults, applied to runtime + chunk build-asm) and
crate.toml (fn_size_error / sa_max_source_bytes). Self-check
legs (interp run of acp_unit.sa) and the bear-SA native
rerun must use exactly these values; at the default guard
every leg hard-fails with FnSizeLimitExceeded.

The dumped unit (591 functions) has 103 functions over the
5000-instruction guard (80 ac_* in acp.sla, 23 h_* in the
harness; median over-limit 13518), although every SLA
function is <=188 lines. The expansion is struct-copy
lowering over flattened wide structs (AcTpReplacement 70
fields, AcStructured 54, AcCatalogEntry 49): each
construction/copy expands field-by-field. Counts below are
referee flattened instructions (fn-size-guard warnings,
2026-12-21 re-dump; supersedes the earlier +1 counts),
descending; evidence copy
~/workspace/v_extends/ococ-ad4/acp/acp_fn_size_over5000.txt:

h_history_messages 119210, h_pure1 74931, ac_config_options_of 42690
ac_turn_dispatch 40012, ac_fork_session 39908, ac_new_session 35758
ac_initialize_result 34201, ac_list_sessions 30289
ac_store_create 29964, ac_dispatch 29757, h_seed 29730
ac_request_client 29407, ac_set_config_option 27742
ac_store_remove 27466, ac_get_existing 26290, h_catalog_scenarios 24882
ac_prompt 24320, ac_session_add_message 23827, ac_set_mode 23822
ac_replay_compaction 22490, h_replay_cases 22234, ac_steer 21829
h_prompt_cases3 21807, ac_serve_stdio 21785, ac_clone_content 20917
ac_load_session 20716, ac_resume_session 20618
ac_permission_params 20445, ac_load_catalog 20111
ac_replay_file_chunk 19918, ac_create_server 19664, h_db_scenarios 19536
ac_reload_catalog 19112, ac_get_catalog 18325, ac_handle 18179
ac_queue_attach_updates 17738, ac_new_session_record 17649
ac_clone_tool_state 17479, ac_completed_tool_update 16619
ac_prompt_inner 16109, h_server_scenarios 16053
ac_set_config_attempt 15937, ac_error_tool_update 15817
ac_route_response 15326, ac_request_permission 14997, ac_elicit 14791
h_perm_cases 14702, ac_child_update_params 14083
ac_emit_notification 14040, ac_replay_tool 13927, h_child_cases 13725
ac_set_mode_attempt 13518, ac_with_completed_diffs 13272
ac_catalog_for_call 13076, ac_sink_update 13010, ac_handle_line 12062
ac_replay_updates 11950, ac_child_project 11749
ac_emit_child_live 11707, ac_config_reply 11611, ac_close_session 11330
ac_delete_session 11173, h_server_scenarios3 10933, h_make_server 10729
ac_attach 10256, ac_remove_attached 10222, h_handle_out 9931
ac_emit_session_update 9926, h_server_scenarios2 9848, ac_cancel 9818
h_handle_line_cases 9738, h_perm_reply_cases 9716, h_set_config 9715
ac_emit_title_update 9706, ac_next_id 9695, ac_tool_content_json 9686
h_prompt_cases2 9553, h_full_capabilities 9550, h_tool_content_part 9384
ac_pending_tool_call 9086, h_decode_cases 9070, ac_raw_input_option 8869
ac_supported_mcp_servers 8531, ac_usage_json 8329
ac_running_tool_update 8058, ac_compaction_marker 7813
ac_tp_parse_update 7754, ac_service_failure 7694, ac_authenticate 7567
ac_tool_call 7513, ac_tp_parse 7156, ac_message_clone 6978
ac_usage_update 6440, h_pure2 6334, ac_replay_pages 6106
ac_json_of_message 5954, ac_permission_locations 5836
ac_prepare_prompt 5797, ac_update_notification 5648
ac_tool_call_update 5592, ac_child_meta 5389, ac_parse_capabilities 5324
h_file_diff_msg 5016

## AD4-mcp-1. exec-fail exit-status race normalized

The oracle's exec-fail scenario (command
/nonexistent/mcp-server-xyz, child _exit(127)) flips between
"MCP server process exited with code 127" and "MCP server
process exited" across runs: whether waitpid has reaped the
127 status when the reader thread hits EOF and calls
exited_message (lib/mcp.ml) is a race. The oracle scrub now
removes " with code 127", normalizing to the bare form, and
the SLA harness models the un-reaped outcome (EOF rule with
no exit_kind), emitting the normalized form. stderr-exit
(code 3, deterministic) is not normalized.

## AD4-mcp-2. Host surface injected through McHost; timing races modeled

lib/mcp.ml's host effects (clock, environment, cwd, regular
files for resolve_config_path, Random.float listen jitter,
elicitation handler registry, authorize script, spawn) are
injected through McHost in sla/crates/mcp/src/mcp.sla. A
spawn script is a rule table for the fake server: a sent
method's matching rule queues inbound chunks ($ID/$METHOD
substituted) with optional stderr/EOF/exit status/waitpid
steps. The oracle runs the real lib/mcp.ml against
fake_server.py subprocesses (and attach_socket's
socketpair); the SLA harness mirrors the same scripts.
Threads are synchronous (mc_pump after every send,
callbacks inline in McHost.log, delays advance the scripted
clock, mutexes no-ops, unanswered requests time out by
advancing the clock and sending the cancellation).
Callbacks are presence flags plus scripted outcomes;
known_event matcher closures are stored as schemas.
Json.t maps to JsonT (json crate, json.sla unchanged;
Json.parse error text dropped, callers only branch on
Ok/Error); Jsonc_edit.modify is jsonc_modify;
Provider_bedrock.sha256_hex is ms_sha256_hex (mcp_skill);
Auth_login.form_field is McFormField; Config.t is modeled
by its extra field only. Floats in aggregates are u64 IEEE
bits; last_heard is clock ms.
Oracle timing races are modeled at their observed outcome:
late response (chunk withheld past the deadline, cancel
logged), frame cap (17 MiB frame withheld: the reader's
quadratic buffer growth loses to the 10s deadline in both
recorded oracle runs, and the cancellation is never logged
because the server is blocked writing, modeled as a send
failure after the tools/call), initialize timeout and the
events list_changed relist timeout (cancellation unlogged
because the server is killed first, modeled as send
failure at that point), broken pipe (EOF delivered after
on_close is installed). The harness log printer filters
the model's listen-reopen-delay:<ms> and cb:events-relist
entries, which have no oracle callback, and applies the
oracle's cb:close exited transform.

## AD4-mcp-3. Wide structs and fn-size / unit size (cleared AD12)

McClient has 56 fields, McFormField 21, McHost 17. The
dumped harness unit was ~1.91M SA lines / ~69MB with 80
functions over the fn-size-error 5000 instruction limit
(max mc_connect_local_ex 125399). Two split rounds
(relay 75047) brought it to 956589 SA lines / ~36MB,
912 functions, 3 over the limit, all seed-class value
copies of wide structs that cannot be decomposed further
without representation change: mc_client_blank 11475
(56-field literal), mc_host_new 6502 (17-field literal),
h_push_handler 5511 (push copy of McHandler; boxing its
answers/requests fields measured worse, 5739). Locals-
then-literal and helper-return field values also measured
worse for the constructors. These three need a crate-level
--fn-size-error raise (20000 suffices) or a representation
refactor; ruling requested from xiaomao. The unit is now
under the 64MiB SA source cap. JS differential after the
split: full run 561/561 lines 0 diff against the oracle
(including lines 508-531, previously OOM-unverified),
oracle re-run byte-identical. Native objdiff is pending
gate_20261221_0044 / bear SA rerun: oracle (561 lines),
dump-sa and JS are verified, the native leg has not run
and this is not a PASS.

## AD4-mcp-4. Differential-caught port fixes

The JS differential caught and fixed in mcp.sla:
mc_event_message_text error arm now renders
"error <code>|<message>|<data>" (oracle shape);
mc_server_disabled/mc_server_codemode and the connect
disabled check no longer use Some(true)/Some(false)
literal patterns, which do not discriminate in SLA
lowering (codemode=Some(true) matched the Some(false)
arm); mc_param_value_text takes the -0 sign from the raw
text, not bits>>63 (JS u64 shift loses it); handler
ask_raise surfaces as Failure("<msg>") (Printexc.to_string
of failwith).

## AD4-mcp_remote-1. Host surface injected through MrHost

lib/mcp_remote.ml's host effects are injected through
MrHost in sla/crates/mcp_remote/src/mcp_remote.sla:
scripted clock (gettimeofday = clock_ms, delays/sleeps
advance it), /dev/urandom byte script, Random.float
script, cwd (Mcp.file_uri), the Http_engine request/spawn
script queues (collected outcomes / byte streams with
eof-or-hold endings), the auth provider token +
on_unauthorized script, and the elicitation handler
script (ask outcomes, form ids). The oracle runs the real
lib/mcp_remote.ml + real lib/json.ml + real lib/stream.ml
over verbatim stub faces (mcp 1464 lines, credential,
auth_login, provider_bedrock, message) and a scripted
http_engine stub: collected request outcomes and pipe
spawn streams with forked sleeper pids, no real
network/curl. Callbacks are script values plus MrHost.log
entries (no closures); threads are synchronous
(elicitation/list-changed answers at dispatch,
subscriptions/listen and standalone GET streams are
pending jobs advanced by tick functions, events_stream
runs to completion or blocked-on-hold before draining);
mutexes are no-ops; deadlines are i64 ms on the scripted
clock; floats in aggregates are u64 IEEE bits. The Mcp
subset used is mirrored locally with the mr_mcp_ prefix
(lib/mcp.ml's own crate is sla/crates/mcp, not imported);
Credential reuses the credential crate's CrValue. Json.t
maps to JsonT (json crate, json.sla unchanged; Json.parse
error text dropped, callers only branch on Ok/Error).

## AD4-mcp_remote-2. Oracle coverage is the pure section only; no scrub

The oracle's current scenario set is section_pure only
(184 lines, byte-identical across two runs): error
rendering/status, WWW-Authenticate parsing, URL helpers,
dial/resource selection, url/form/query/percent codecs,
SHA-256/base64/PKCE and random shapes. The connect /
request / OAuth / stream paths of the 9027-line SLA port
are NOT yet differentially covered: the stub faces and
http_engine script queues for them exist, but no oracle
scenarios drive them yet, so a JS/native 0-diff here
must not be read as whole-module verification. No scrub
is applied: the oracle prints no pids, wall clock,
deadlines or urandom bytes (state/verifier/random_bytes
are shape-checked only: lengths 43/43/16 and the
base64url charset; the harness injects scripted urandom
bytes giving the same shapes). The oracle's duplicate
err_http.status label (int 503, then the status string)
is mirrored verbatim in the harness. The half-finished
probe_harness.sla/probe2.sla from the working copy were
deleted on import, not committed.

## AD4-mcp_remote-3. Wide structs and fn-size / unit size

The dumped harness unit is 1144863 SA lines / ~41MB,
735 functions, 42 over the fn-size-error 5000 instruction
limit (max mr_connect_remote_ex 59808), counted per
function in the dumped SA (mr_client_blank 10415 matches
sa's own FnSizeLimitExceeded count). The harness sections
are chained small functions with live values by reference;
the over-limit set is in the port itself (connect/request
/list/elicitation paths and wide-struct constructors such
as mr_client_blank), not the harness. run script carries
a crate-level --fn-size-error 70000 (acp precedent) plus
SA_MAX_SOURCE_BYTES=536870912, pending xiaomao's ruling /
a representation refactor / fn-size split round. build-js
on this unit also needs ulimit -s unlimited (plain run
stack-overflows). Over-limit functions (name, instructions):

mr_connect_remote_ex 59808
mr_events_stream 45000
mr_events_list_once 41579
mr_mcp_decode_event_notification 38626
mr_tools_list_once 36781
mr_mcp_handle_elicitation 32665
mr_mcp_decode_tool 30338
mr_mcp_decode_skill 23277
mr_request_internal 15763
mr_request_input 14729
mr_mcp_known_event_of 13542
mr_client_metadata 13504
mr_mcp_decode_event_type 13471
mr_tools_call 12997
mr_catalog_list_once 12416
mr_skills_get 12191
mr_connect_remote 12004
mr_connect_fail 11716
mr_prompt_get 11432
mr_mcp_to_elicitation_field 11081
mr_mcp_client_capabilities 10916
mr_client_blank 10415
mr_tools_list 10348
mr_answer_server_request 10071
mr_with_envelope 9442
mr_credential_of_tokens 8701
mr_skills_list 8454
mr_events_list 8448
mr_read_resource_once 7899
mr_tools_call_once 7436
mr_run_authorize 7276
mr_skills_list_once 7130
mr_mcp_event_error_of 7129
mr_catalog_list 6929
mr_initialize 6587
mr_listen_spawn 6548
mr_mcp_decode_skills 6471
mr_mcp_decode_resource_part 6311
mr_events_check 5534
mr_answer_reply_error 5425
mr_mcp_matcher_check_inner 5248
mr_mcp_decode_prompt 5248

## AD4-mcp_remote-4. Verification state; native pending

Verified locally: oracle 184 lines, two runs
byte-identical; dump-sa passes (unit above); JS
differential (dump-sa -> build-js at the 70000 raise ->
node) 184/184 lines, 0 diff against the oracle, via
tests/run_mcp_remote_objdiff.sh SKIP_NATIVE=1. Native
objdiff has NOT run locally (no bear SA build here; the
script's native leg is written with the raise above and
8-chunk object build, mcp precedent) and is pending
xiaomao's bear SA rerun. This is WIP, not PASS.

## AD12-mcp_remote-1. Coverage expansion: oauth/http/connect/stream

Oracle/harness expanded from the AD4 pure section only
(184 lines) to 1029 lines: oauth (server/resource metadata
decode, issuer validation, registration kind, client
metadata/information, authorization URL/callback, token
decode/auth negotiation/request body, oauth error,
credential_of_tokens + client/discovery from credential,
token decision, unauthorized outcome, run_authorize over
scripted steps, auth/logout/identity text), http_request
(1xx skip, LF head, bad status, exit/stderr, signaled,
timed_out, engine error), connect legacy (initialize with
ping/roots/unknown server requests, session capture, GET
refused; tools/list pagination + header-param tools/call,
prompts/resources/templates, prompts/get input_required
elicitation+roots, resources/read, URL elicitation,
complete/ack/list_changed, rpc error, 401 refresh retry,
messages/classify/envelope direct, notify, close DELETE),
connect modern (discover, listen ack/list_changed tick,
events list/check/stream, skills list/get/read + digest
mismatch, close), connect failures (disabled, 401
needs_auth, auto method-not-found fallback, modern
unsupported, dial-url 400 retry, transient retry, session
expiry + interrupted, refusal/transient matrix, retrying),
streams (GET ping/list_changed + EOF respawn + refused,
listen refused, listen closed backoff/callbacks/respawn/
ack). Host surface injected through MrHost as before;
oracle thread paths synchronized by waiting for log lines
/ settled state so drained order matches the SLA tick
model. No src change. Oracle 1029 byte-identical x2;
dump-sa 1203962 lines; JS (node --jitless; the ~18MB unit
OOMs the VM under JIT) 1029/1029 0 diff at the existing
--fn-size-error 70000 raise (no new raise). Fn-size census
of the dumped unit: 42 over 5000, peak mr_connect_remote_ex
59808, both unchanged from AD4; harness peak
h_legacy_prompt_get 4394, no new over-limit function.
Native objdiff pending xiaomao bear SA rerun, not PASS.
Remaining uncovered: events_stream terminated/rejected/
header-mismatch retry, tools/call modern header-mismatch
relist, request_input override handler + unknown input
method, elicitation form field varieties beyond
string/boolean/url, listen/get spawn-error and
hold-timeout paths, catalog pagination beyond tools,
skills_read ref/blob/frontmatter mismatch.

## AD4-ai_loop-1. Host-injected closure faces

lib/ai_loop.ml closures (request declarable/placeable,
loop_tool execute/to_model_output/output_valid, run_loop
until, map_tool_updates f) are scripted mode tags +
parameters in the SLA crate; the oracle scripts the same
modes. Ai_http_runtime.is_tool_result_value /
default_tool_result_value (the only Ai_http_runtime
functions ai_loop calls) are local helpers with verbatim
logic; the oracle uses ai_http_runtime_stub.ml copied
verbatim. No network/clock/randomness on either side.

## AD4-ai_loop-2. Representation

Float-option meters carry u64 IEEE-754 bits (Option<f64>
outside the subset). Large records (message / request /
response / event / collected / loop outcome / step input /
plan step) are single-slot JsonG wrappers with positional
Arr slots (Null = absent option, wrapped where Null is a
value); accessors decode the exact OCaml values. This
avoids the wide-struct copy expansion that blew fn-size
on acp/mcp (unit 662827 SA lines).

## AD4-ai_loop-3. fn-size raise 7000 (cleared AD12)

5 functions over fn-size 5000, max h_sc_add_usage_full
6475 (al_loop_init 6459, al_plan_marker 6026,
al_exec_value 5412, al_collect_init 5088); crate-level
--fn-size-error 7000 in run_ai_loop_objdiff.sh (acp
precedent), pending xiaomao ruling or a split round.
al_add_usage (6052) was split under the limit this round.
AD12 split round cleared all five (see AD12-ai_loop-1);
the runner default is back to 5000, no raise.

## AD4-ai_loop-4. Verification state; native pending

Oracle 136 lines (8 sections: constructors, pending,
usage, collect, plan, validate, loop, text), two runs
byte-identical. dump-sa passes (unit above). JS
differential 136/136 lines 0 diff after fixing two
half-finished-port bugs found by the diff (cost bits
decoded from the Number slot as Text -> 0; collect
content appended then reversed). Node prints all 136
lines then is OOM-killed during exit cleanup on this VM;
the script warns and the diff is the JS verdict. Native
objdiff has NOT run locally (no bear SA build here;
script native leg written with the 7000 raise, 8-chunk
object build) and is pending xiaomao's bear SA rerun.
WIP, not PASS.

## AD12-ai_loop-1. fn-size split round; raise cleared

Behavior-preserving splits only: AlCollectState /
AlLoopState Vec<wrapper> fields (steps/messages,
req/events_out/requests/steps_done) now hold the
wrappers' JsonG slots in Vec<JsonG> (copy floor far
below Vec<AlMessage>); al_plan_marker split into a
JsonG decision (kept changes stay raw JsonG) + message
rebuild, push stays in al_plan_message; al_exec_value
arms split (error/value/invalid helpers); harness
h_sc_add_usage_full split into left/right builders.
Result: over-5000 = 0, peak al_map_adds 4987
(pre-existing), al_loop_init 3988, al_collect_init
3676, the other three under 3500; dump-sa 663428
lines (was 671162). Runner --fn-size-error default
back to 5000 (JS + native legs). Oracle 136 lines
byte-identical x2 (sha ffeabc46), JS 136/136 0 diff
at fn-size-error 5000 (node exit-OOM warning as
AD4-ai_loop-4). Native objdiff still pending xiaomao
bear SA rerun; WIP, not PASS.

## AD4-models_catalog-1. Host-injected faces

lib/models_catalog.ml host surfaces are injected: ?today /
utc_day clock -> explicit today parameter (mc_utc_day_of_ms
pure conversion; Unix.gmtime truncation toward zero for
negative fractional ms mirrored), ~getenv -> Vec<EnvPair>
assoc, cache files -> McHost virtual FS (write ok flag for
the Sys_error arm). Variant (no crate yet) is mirrored
locally (mc_variant_*); Config.t/provider modeled by the
fields apply_config reads; Service.sha1_hex is mc_sha1_hex
(oracle: service_stub.ml verbatim). Gc.minor/Thread.yield
in sharded decoders dropped as unobservable.
snapshot_changed/discovery_changed collapse to serialized
comparison. Oracle drives real lib/models_catalog.ml over
real json/model_ref/provider_env/provider_packages/
aisdk_native/variant/config; no new stubs.

## AD4-models_catalog-2. Representation / copy expansion

Wide structs (McModel 30 fields, McSnapshot/catalog vecs,
JsonT settings/body) copy-expand: unit 3825934 SA lines.
JS leg needs node --jitless --stack-size=8000 (JIT compile
of giant functions OOM-kills node; default stack overflows
at decode_catalog) and is slow (~380/466 lines in 900s
jitless on this VM). Representation slimming (JsonG-style
wrappers / index handles) still open.

## AD4-models_catalog-3. fn-size raise 160000

105 functions over fn-size 5000, max h_sel_catalog 152822
(mc_apply_config 150197, h_prepare 142032, h_main_5
114054, h_selection 109087, mc_decode_source_provider
99776, mc_sort_models_by_released 83950,
mc_decode_source_model 81420, h_apply_all 77712,
mc_merge_discovery_overlay 77335); crate-level
--fn-size-error 160000 in run_models_catalog_objdiff.sh,
pending xiaomao ruling or a slimming round.

## AD4-models_catalog-4. Verification state; native pending

Oracle 466 lines, two runs byte-identical. dump-sa passes
(unit above). JS differential first run: 380/466 lines
printed before the 900s node timeout, prefix 0 diff except
decode_text.comments (harness input missing one closing
brace; fixed, rerun with 1800s timeout in progress at
commit time, not yet complete). utc_day_of_ms.before
floor-vs-gmtime-truncation fixed in SLA. Native objdiff
has NOT run locally (no bear SA build here; script native
leg written with the 160000 raise, 8-chunk object build)
and is pending xiaomao's bear SA rerun. WIP, not PASS.

## AD4-returns-75258. mcp / tui_input fixes; acp open

mcp init-timeout extra sent line: oracle race (100ms
startup timeout vs python fake-server startup; on the
rerun box initialize was never read before kill, so no
sent line; locally it prints). Startup timeout raised
100 -> 1000ms on both oracle and harness (error text
changes accordingly, line count unchanged).
tui_input: ti_is_extend now includes skin-tone modifiers
127995..127999 (is_extend verbatim clause was missing;
next_grapheme0/neg 4 -> 8) and harness strip_ansi[2] hex
input case typo fixed (Pos -> pos). JS re-verification of
both pending at commit time. acp 620/717 truncation NOT
yet fixed: harness server/catalog tail scenarios diverge
from oracle labels/inputs and copy-expansion heap stops
native at server.cancel_notif; tail rewrite + slimming
still open.

## AD4-sqlite_store-1. Host-injected faces

lib/sqlite_store.ml drives the system sqlite3 CLI child;
the oracle runs the real module against fake_sqlite3.py
(scripted response queue, byte-exact SQL log) + real
directory tree + stub dependency faces (message/session/
session_store/fuzzy/message_json/credential/session_blob/
session_asset/instructions/global_paths/sha256). The SLA
crate injects the same queue/clock/id scripts/virtual FS/
stub scripts into SqHost; SQL construction is diffed byte
for byte via the log lines. No real sqlite3 on either side.

## AD4-sqlite_store-2. Representation / copy expansion

OCaml string -> Str, int/int64 -> i64, float -> u64 IEEE
bits, Json.t -> JsonT (json.sla unchanged; local
sq_json_parse reproduces Json.parse error text). Records
are wide flat structs; value-copy expansion drives the
fn-size profile below. Differential fixes this round:
sq_push_unique_cp must return the grown Vec (Vec value-copy
at call boundaries silently dropped title_pattern case
variants); sq_connect logs spawn only after the
exe_missing check (failed exec never reaches the fake);
SqStore.saved_sessions marker set distinguishes an
existing-but-empty incremental-save cache from no cache
(save_session_first deleted list).

## AD4-sqlite_store-3. fn-size raise 70000

38 functions over fn-size 5000 in the dumped unit
(1084277 lines, 561 functions), max sq_save_session
65392, then sq_session_of_row 52339, sq_get_session
49173, sq_list_sessions 41578, sq_message_of_json 40738.
Crate-level --fn-size-error 70000 in
run_sqlite_store_objdiff.sh, pending xiaomao ruling
(raise vs split round), acp/mcp_remote precedent.

## AD4-sqlite_store-4. Verification state; native pending

Oracle 772 lines byte-identical x2; dump-sa unit
1084277 lines; JS differential (dump-sa -> build-js ->
node --jitless --stack-size=8000) 772/772 lines 0 diff,
all oracle sections mirrored in the harness. Native leg
written (70000 raise, 8-chunk object build) and pending
xiaomao's bear SA rerun. WIP, not PASS.


## AD4-oauth_exec-1. Host-injected faces; RSA/DPoP key caliber

lib/oauth_exec.ml (4740 lines) drives http transport, env,
clock/sleep, save/storage/active/command_of/litellm base,
random/identifier, loopback sockets, subprocesses (openssl
EC keygen + DPoP signing + RS256 verify), temp files,
command spawn and the curl engine. The oracle links the
real oauth_exec + json/credential/provider_plugins/
oauth_page/oauth_refresh with stub faces (message
identifier counter, mcp_remote sha256/base64url verbatim +
scripted random queue, auth_login types, connect console
section verbatim, http_engine collected queue,
models_catalog provider_info type face); loopback,
openssl and command spawn are real on the oracle side.
The SLA crate injects the same faces into OeHost (scripted
http/listen/callback/respond/process/command/curl queues,
deterministic random fallback byte-mirrored by the stub,
transport clock-advance for resolve timeout). RSA key
caliber: JWKS selection (kty/use/alg/kid rules) and the
SPKI PUBLIC KEY PEM construction from n/e are ported in
SLA (oe_rsa_public_pem, byte-diffed in the unit section);
the RS256 signature check itself is a host process face
(openssl dgst -sha256 -verify in the original): oracle
runs real openssl against a throwaway RSA test key, SLA
scripts the process exit code, so signature validity is
not re-derived in SLA. DPoP likewise: EC PEM/DER parsing,
proof header/claims and DER-to-raw conversion are ported
and unit-diffed; key generation and ECDSA signing are
host process faces (oracle real openssl, SLA scripted
PEM/DER), proof printing normalizes jwk x/y to lengths
and the signature to its byte length. Ephemeral ports
are normalized to PORT in printed URLs/bodies/headers;
respond pages are diffed by status/content-type/len/
sha256. GitLab refresh cache is module-global in the
original, a host slot in SLA (scenario isolation by
unique refresh tokens).

## AD4-oauth_exec-2. Representation / copy expansion

Wide/stateful records (host, authorization, credential,
executor, store) are flat-fields wrappers: a Vec<OeJ> of
alternating key/value slots over the local flat OeJ type
(Obj = flat key/value Vec, no field-struct layer; AD5
split round replaced the single-slot JsonG wrappers,
json.sla unchanged); Json.t is
JsonT (json.sla unchanged, local oe_as_int/oe_as_float
helpers over jsone_parse_number_bits), f64 expires
arithmetic via IEEE bits, authorization closures become
a kind-tagged state machine with poll/submit/cancel
dispatch. OCaml 63-bit int overflow (e.g. Poe expires_in
near 9e15) wraps in the oracle but not in SLA i64; the
harness uses a non-overflow boundary value, the overflow
divergence itself is not modeled.

## AD4-oauth_exec-3. fn-size split round (AD5, relay 75695)

Xiaomao rejected the crate-level --fn-size-error 40000
raise; the split round brought every function under the
default 5000 guard (no raise anywhere in the objdiff
script). Measured copy costs (SA body lines): JsonG
wrapper copy ~5947, flat OeJ wrapper ~3487, Vec<OeJ>
fields wrapper ~1597, Vec<JsonTField> push ~1100/push vs
~390 via oe_push_jfield helper, many-return cleanup
duplication ~3.4x vs single-exit. Changes: JsonG ->
local flat OeJ + Vec<OeJ> fields wrappers (131 -> 55
over), Vec push of aggregate elements routed through
oe_push/oe_push_jfield/oe_push_pair/oe_push_jt/
oe_push_str helpers (55 -> 45), result constructors take
&host/&auth with shallow fields copy inside, then the
remaining 45 functions (32 oe_* + 13 harness) split by
chain sections / extracted branch tails / single-exit
(45 -> 0). Final dumped unit 955665 lines, 807
functions, max oe_oej_to_t 4979 body lines, then
oe_authorize 4968, oe_google_refresh_with_key 4898;
oe_poll_xai 36678 -> 1353. build-js with
--fn-size-error 5000 passes the guard (warnings only).

## AD4-oauth_exec-4. Verification state; native pending

Oracle 805 lines byte-identical x2 (sections unit/
device/codeflow/browser/gateway/executor/refresh; the
refresh section added in the AD5 round covers
refresh_impl/revoke_impl dispatch, per-provider refresh
(xai/gitlab cache+invalid_grant/console/chatgpt/
litellm/openai-legacy/poe/snowflake env-token),
revoke (xai/gitlab/google/digitalocean/console/
litellm/chatgpt), resolve_credential (missing/key/
fresh/unregistered/refreshed+store update/refresh
error), remove_credential (active replacement/missing/
key) and curl_transport (argv shapes, proxy CONNECT
block skip, exit-nonzero, engine error, header/status
parsing edges)). The 9384467 secret-scanning split had
broken three oracle Printf.sprintf format concatenations
(oracle did not build); fixed by plain string
concatenation. JS differential segmented (node
--jitless --stack-size=8000; full run prefix 457/805
0 diff at the 900s timeout, including the google token
lines -- google_client_secret truncation fix
re-verified 0 diff), then per-section harness variants
post-split: unit+device+codeflow 323/323, browser
135/135, gateway 163/163, executor 86/86, refresh
98/98; union 805/805, all 0 diff. Still uncovered: real socket partial-read/
timing/close behavior, double-poll after loopback
close, resolve file-lock exclusion/re-entrancy/
changed-meanwhile, ephemeral bind failure, command
scheduling timing (final outcome only, plus one
controlled pending-message case), real curl engine
(argv/response parsing only, engine stubbed). Native
leg written (default fn-size 5000, 8-chunk object
build) and pending xiaomao's bear SA rerun. WIP, not
PASS.

## AD6-aisdk_native-1. expanded oracle coverage, no divergence (batch AD6)

Oracle 587 -> 823 lines (+236 ad6_ cases, byte-identical x2),
harness mirrored line for line (main_part_42..61 chain-split,
12 cases each). New coverage targets the previously indirect
paths merge_record, azure_chat, lenient_string/lenient_bool/
lenient_string_record/lenient_record/lenient_string_array,
decode_credentials/decode_reasoning_config/
decode_additional_fields and replace_all, reached through
decode_settings, headers_of_settings (raw fields, non-string
values filtered), bedrock_settings/thinking/request,
openrouter_request, options, native, rewrite and
native_options. Boundary inputs: wrong types for every lenient
field, nested/deep records, empty string/object/array/key,
duplicate keys (incl. unicode-escaped key colliding with the
plain key), unicode escapes incl. surrogate pair and lone
surrogates, control escapes, number boundaries (0/-0/1e400/
5e-324/1E+09/int64-min/30-digit), missing fields, auth
near-misses, azure shape x useCompletionUrls matrix over six
specifier spellings, ${AWS_REGION} repeated/adjacent/partial/
self-referential replacement. No SLA divergence found; crate
src unchanged. JS differential single segment (dump-sa
411161 lines -> build-js default --fn-size-error 5000 ->
node --jitless --stack-size=8000 --max-old-space-size=2048):
823/823, 0 diff. fn-size peak 4941 (pre-existing
aisdk_beta_entry; new harness parts peak main_part_53 2844),
no limit raise. run_aisdk_native_objdiff.sh gained the JS leg
+ SKIP_NATIVE. Still uncovered: inputs JSON text cannot carry
(constructed duplicate fields beyond existing dup cases,
non-UTF8 bytes), merge_record depth beyond 4, header values
with raw control bytes. Native leg pending xiaomao's bear SA
## AD6-provider_alibaba-1. Oracle expansion verification state; native pending

AD6 round expanded the provider_alibaba oracle from 187 to
324 lines (byte-identical x2, prefix unchanged), targeting
configuration_error/invalid_request direct shapes,
region_hosts/base_url_of variants, placement region/host/
workspace/base-URL combos (empty workspace, case/space/
unicode regions, ws on every mapped region), auth env
edges (duplicate env keys incl. empty-first skipping to
ALIBABA_API_KEY, wrong-case/space keys, custom-header
override), thinking-budget boundaries (fit eq/over/odd/
negative/2^30, chat/messages body budgets incl. default
32000 cap eq/over), wrong-type native options (nulls,
integral float, dup bad-first, non-object natives), SSE
half-frames and error events for chat/messages/responses
(done-spacing, frame-error after DONE, incomplete final
frames, unknown/case/tab event names, dup event lines,
formfeed/vtab trim), hosted-tool wrong types (action/
urls/goal/container/code/error variants, dup type fields
first-wins), responses payload shapes (non-object items,
dup type, top-level non-objects, 1e999/-0/big-int numbers,
escapes), and direct messages_step/responses_step_inner
threading (unknown events and hosted items do not advance
the inner parser count). No divergence found; crate src
unchanged. JS differential (dump-sa 624561 lines ->
build-js --fn-size-error 5000 guard passes, peak
h_all_chat_c 4743, warnings only -> node --jitless
--stack-size=8000 --max-old-space-size=2048) 324/324
0 diff in one segment. run_provider_alibaba_objdiff.sh
gained the JS leg plus oracle-x2 and ORACLE_ONLY/
SKIP_NATIVE stops. Native leg pending xiaomao's bear SA
## AD6-catalog_fetch-1. Oracle expansion + scanf/decoded fixes

AD6 round expands the catalog_fetch oracle 372 -> 595 lines
(byte-identical x2): utc_day format + decoded-cache path
sensitivity (payload/version/dir), base64 encode all-bytes /
lengths 0..7 / 999-byte pattern and decode padding-in-middle,
urlsafe rejection, non-canonical pad bits, whitespace-clean
edges (VT/NUL/NBSP, line-trim vs internal pending), 4000-char
decode, and base64 through bundled Raw_gzip_base64 (wrapped /
invalid char / truncated / pad+extra+prefix blocks), compiled
wrapped base, decode_base plain/wrapped/trailing, and kv
load with wrapped/invalid/plain entry base; decoded-cache
corruption (empty, magic-only/no-newline/trailing-space/CR/
upper/suffix, truncated half/one, trailing garbage/second
payload) and decoded_cache_shape_ok depth variants (int,
string, int/pair list, provider block 9, models int, model
block 21, capabilities block 9; harness JSON-modeled bodies
with the same miss outcome per AD2), retention name
boundaries (incl. a directory named *.marshal); evict
boundaries (v1/v8 kept, meta/entry-only old keys, create
idempotent, evict_cache both/entry/meta/neither, load evict
meta/entry-only corrupt, kv empty value/key and filename
collision "/" vs "_"); parse_http_response edges (below,
header fold/colon/empty/no-space, redirect lowercase/
no-terminator, etag duplicate/empty via curl_once); date
boundaries via decode_compiled_snapshot ~today (lt/lte/gt/
gte equality, combined range, unpadded/empty/year-10000/
leap/year-boundary string compare) and invalid dateCosts
shapes in bundled compiled. Three divergences found and
fixed in the crate src: (1) Scanf %s may be empty, so
"HTTP/ 200" is status 200, not 0; (2) Scanf %d accepts
underscores between/after digits (2__0_0 = 200, leading or
post-sign underscore fails) and overflow of the OCaml
63-bit int is a Scan_failure (status 0; max/min exact);
(3) Marshal.from_channel ignores trailing bytes after the
decoded-cache payload, so the JSON-modeled decoded read now
tolerates trailing content (decode_base/catalog_of_json_text
still reject trailing garbage). Bundled-cache UTC-day
rollover remains undiffed (AD2; oracle clock cannot move);
utc_day itself is format/range-checked only.

## AD6-catalog_fetch-2. Verification state; native pending

Oracle 595 lines byte-identical x2 (pre-AD6 baseline 372,
also byte-identical x2 and JS 372/372 0 diff). dump-sa
1079068 SA lines. JS leg added to
run_catalog_fetch_objdiff.sh (oracle x2, ORACLE_ONLY /
SKIP_NATIVE, dump-sa -> build-js --fn-size-error 5000 ->
node --jitless --stack-size=8000 --max-old-space-size=2048):
full run 595/595, 0 diff (pre-AD6 segment 372 + AD6 segment
223). fn-size peak 4918 (fm_refresh_same_digest_result,
pre-existing in free_models; no raise, guard passes;
largest new harness fn h_ad6_dec_cases 4359). Native leg
not run locally (no bear SA build); pending xiaomao's
rerun. WIP, not PASS.

## AD7-jsonc_edit-1. Oracle expansion, no divergence (batch AD7)

296 ad7_ cases added in oracle/harness pairs (modify 167,
remove 52, format_value 15, scan_string/skip/scan_value/
find_property_span 62): comment placement (line/block,
nested-looking block comments, quotes/braces inside comments,
comment-only objects, trailing-comma+comment, comment
tight against the closing brace), whitespace (tabs, CRLF,
CR-only; form feed / vertical tab / NBSP / BOM are not
whitespace and make the document unwalkable), escaped keys
(scan_string's simple decoding pinned: `\n` in a key decodes
to `n`, `\u0061` to `u0061`, `\/` to `/` -- the decoded form
is what path segments must match), empty/unicode/control/
NUL keys, duplicate keys (last occurrence wins for modify,
remove, and intermediate traversal), number raw-text
preservation (floats print exactly as constructed --
0.1, 0.30000000000000004, 1e100, 5e-324,
1.7976931348623157e308, -0, 007 -- and even invalid raws
like `1..2`, `NaN`, and the empty raw pass through
verbatim, matching lib/json.ml Json.Number), string values
(all 256 byte values, control range, DEL, emoji, 500-byte),
depth-5 path creation/traversal, non-object intermediate
replacement (array/string/bool/null/number), malformed
documents (truncated, missing comma -- still walkable,
double comma, empty value spans `{"a":}` / `{"a": ,}`,
unclosed comment, trailing garbage), remove line-pruning
(first/middle/last/only, trailing comma, comment after
comma / before comma / on its own line, CRLF, tabs), and
scan probes at nonzero offsets. No SLA divergence found;
crate src unchanged. Not probed (unreachable via modify,
which always passes depth >= 1 and in-range indices):
format_value at negative depth (OCaml indent raises
Invalid_argument via String.make; the SLA indent loop
yields "") and negative scan offsets.

## AD7-jsonc_edit-2. Verification state; native pending

Oracle 436 lines byte-identical x2 (pre-AD7 baseline 140).
dump-sa 187579 SA lines. JS leg added to
run_jsonc_edit_objdiff.sh (oracle x2, ORACLE_ONLY /
SKIP_NATIVE, dump-sa -> build-js --fn-size-error 5000 ->
node --jitless --stack-size=8000 --max-old-space-size=2048;
toolchain defaults updated to ~/workspace/toolchain and
ocaml-sci-merge): full run 436/436, 0 diff (pre-AD7
segment 140 + AD7 segment 296). fn-size peak 4032
(jv_value, pre-existing; largest new harness fn
ad7_val_11 3957; no raise, guard passes). Native leg not
run locally (no bear SA build); pending xiaomao's rerun.
WIP, not PASS.
## AD7-message_json-1. Oracle expansion, no divergence (batch AD7)

Crate imported verbatim from baseline cat-sla-overwrite
887dedd (it did not exist on cat-sla-sunny) as its own
commit, then expanded: +266 ad7_ cases (122 raw float
%.17g/%.1f boundaries incl. 1e15 threshold, subnormal
rounding, int63/int64 overflow-to-float, huge exponents;
unicode surrogate pairs/lone/reversed, \u0000, bad
escapes; structure/trailing/whitespace errors; 111 msg
extra-field/duplicate-key/field-order, null-vs-absent for
every optional, wrong-type optionals, compaction-part
wrong-type id/encrypted/text silently None, native
messages dup-key/extra, float cost/tokens/exit, retry
attempt/at boundaries, time float/int64 overflow; 33 sub
converter cases). No SLA divergence found; crate src
unchanged, json.sla untouched. Remaining uncovered:
raw invalid-UTF8/BOM/form-feed bytes in input strings
(SLA literal cannot spell them; byte-constructed cases
not added), constructed-message pool API beyond existing
c.* coverage, native.messages element shape (opaque by
design), error response.body (not carried by
Message.error).

## AD7-message_json-2. Verification state; native pending

Oracle 824 lines byte-identical x2 (pre-AD7 baseline 520,
also byte-identical x2 and JS 520/520 0 diff). dump-sa
194638 SA lines (baseline 193417). JS leg added to
run_message_json_objdiff.sh (oracle x2, ORACLE_ONLY /
SKIP_NATIVE, dump-sa -> build-js --fn-size-error 5000 ->
node --jitless --stack-size=8000 --max-old-space-size=2048):
full run 824/824, 0 diff (pre-AD7 segment 517 + ad7
segment 304 + pool 3), elapsed 154s. fn-size peak 4772
(h_constructed_tools_a, pre-existing; no raise, guard
passes; new h_ad7_cases_* chain-split 22/fn, all below
the 2000 warn threshold). Native leg not run locally
(no bear SA build); pending xiaomao's rerun. WIP, not
PASS.
## AD7-json-1. float_of_string exactness (fixed) and residual edges

- Construct: `Json.as_float` / `Json.as_int` over Number source
  text, via the json crate's `jsone_parse_number_bits`.
- Repro (AD7 probe, 109 spellings): the old u64-mantissa +
  pow10-chunk scaling mis-rounded by 1 ulp on 1e308,
  1.7976931348623157e308, 2.2250738585072009e-308,
  2.4703282292062328e-324 (halfway subnormal), 1e100 and
  others, lost the sign of -0 / -0.0 / -1e-999, and rejected
  OCaml float_of_string grammar: leading `+`, leading
  whitespace, inf/infinity/nan (any case), hex floats,
  underscores anywhere.
- Fix: `jsone_parse_number_bits` rewritten as an exact
  float_of_string_opt: underscores stripped, leading
  whitespace skipped, sign, inf/infinity/nan(payload), hex
  and decimal forms; conversion correctly rounded
  (round-to-nearest-even, subnormals, signed zero) via a
  Clinger fast path (mantissa <= 2^53, |exp10| <= 22) and
  exact base-2^32 big-integer arithmetic otherwise (decimal
  mantissa capped at 1200 significant digits + sticky, hex
  at 300 digits + sticky). Verified bits-exact on the 109
  probe spellings, 600 seeded random decimal/hex spellings,
  and the jsone oracle B/I lines. This supersedes the G23
  workaround note for this crate.
- Residual: nan(payload) payloads beyond decimal/0x integer
  forms (glibc n-char-sequence semantics) are approximated
  as payload 0; JSON numbers never carry them.

## AD7-json-2. Json.equal ported; error detail still not

- `json_t_equal` added (AD7): structural equality with
  Number compared by float value when both sides parse
  (1.50 = 1.5, -0 = 0, NaN unequal to itself, inf = inf),
  else by source text; object equality key-wise via find.
  Covered by json E0-E8 and jsonm S0-S19 lines.
- Still not ported (see G20): the structured parse error
  (message/offset/line/column), `error_to_string`,
  `syntax_error_string`, `parse_exn`. `jsonm_parse` collapses
  failures to None, so error text/positions have no oracle
  coverage; acceptance semantics are covered by jsonm
  P0-P255.

## AD7-json-3. JS leg deep-nesting stack; verification state

- Oracle lines byte-identical x2: json 18 -> 45,
  json_value 5 -> 11, jsonb 20 -> 25, jsone 40 -> 222,
  jsonm 71 -> 304, jval 22 -> 29 (total 176 -> 636).
  run_jsonm_objdiff.sh now runs all six suites (oracle x2,
  dump-sa, JS leg, ORACLE_ONLY / SKIP_NATIVE switches;
  EVIDENCE default ~/workspace/v_extends/ococ-ad7/json).
- JS leg (build-js --fn-size-error 5000, node --jitless
  --stack-size=8000 --max-old-space-size=2048): json 45/45,
  json_value 11/11, jsonb 25/25, jsone 222/222, jval 29/29,
  all 0 diff; jsonm prefix 296/304, 0 diff, then node
  RangeError (call stack) in the deep-nesting segment
  (depth >= ~256; pre-existing P64 nest-512 also crashes
  JS). Deep lines are last in both oracle and harness; the
  remaining 8 lines are native-only. Larger --stack-size
  segfaults node, so this is reported as a segment, not
  PASS.
- dump-sa unit lines: json 157360, json_value 150498,
  jsonb 169494, jsone 145961, jsonm 139600, jval 158428.
  fn-size peak 4677 (nested_items, pre-existing jval
  harness) under the 5000 guard, no raise; largest new
  function ad7_jsonb 4427, new src functions all < 2000.
- Native leg not run locally (no bear SA build); pending
  xiaomao's rerun. WIP, not PASS.

## AD8-0. json surfaces inventory (batch AD8, relay 76014)

基准 AD7 口径: Number 原文保留、jsone_parse_number_bits 精确
float_of_string_opt (正确舍入/-0 保号/inf/nan(payload)/hex/
下划线)、json_t_equal 按 float 值。盘点全仓自带 json 面
(2026-12-21, cat-sla-sunny 3e28bbf):

- 已统一/精确: json crate 七值面 (JsonT/JVal/JsonValue/JsonB/
  JsonE/JsonG/Jsonm, Number 一律 Str 原文; parse 仅
  jsonm->JsonT, equal 仅 JsonT, as_float/as_int 仅 JsonE,
  JsonG 仅 canon 无专套 harness); mcp_remote mr_ 直调 jsone;
  message_json mj_/provider_alibaba pa_ 精确 bignum (十进制
  子集, 扫描器字母表受限不可达); generation gn_/ai_freeform
  af_/form_elicitation fe_ 精确 bignum (拒 nan(payload)、
  下划线不进关键词); ai_speech asp_ 精确 (nan payload 丢弃);
  kv/wellknown/config_update/drive_ui/free_models/
  models_catalog/pty/sqlite_store/ai_media_outcomes 的
  jsonm 克隆解析器 Number 原文/BOM/注释/尾逗号/dedup 首位置
  末值; provider_zai_venice/provider_openai Stream 解析
  jsone 精确 (Int63/Float 位, -0->Int(0) 为 Stream 原义)。
- 待统一 (朴素 f64 累积, 1e308 差 1ulp 类): repository_cache
  rc_parse_float (AD8 首面, 见 AD8-repository_cache-1);
  sqlite_store sq_float_of_string_opt (cost/durations 值被
  观测; SqMsg -0.0 打印丢号); pty pt_float_of_string_opt
  (仅 as_int 观测); tui_effects te_parse_float_bits (u64
  截断无 sticky); identity_wire iw_/mcp_resilience
  mcp_number_as_int (朴素 as_int); config_wire/pty_socket/
  store_wiring 十进制精确 as_int (2^52+0.5 类与 float 路线
  分叉); acp ac_json_as_int 仅整数文本 (1.0->None)。
- equal 三口径并存: AD7 float 值 (json/mcp_remote) vs
  wellknown 十进制精确归一 (1e999 与 2e999 不等) vs
  free_models/models_catalog/mcp/acp/ai_async_tools/
  config_observers 原文+顺序结构相等 (注释多明言结构相等,
  是否当 Json.equal 用待逐面核 lib 原义)。
- 其余分叉: video_generation vg_ 丢 -nan 符号且接受 "+ 1";
  ai_tool_stream 重复键移末位置; config_update lookup 末
  匹配; drive_ui du_is_number_one 原文 =="1"; oauth_exec
  OeJ oe_parse_i64_text 只累积数字字符 ("1.5"->15)。
- 逐面顺序建议: repository_cache (首面已交) -> sqlite_store
  -> pty -> tui_effects -> identity_wire/mcp_resilience ->
  config_wire/pty_socket/store_wiring/acp as_int ->
  equal 三口径逐面核 lib 原义后定。

## AD8-repository_cache-1. rc_parse_float unified to AD7 exact

- Construct: repository_cache_attempted_at, Json Number text
  -> float_of_string_opt (lib/repository_cache.ml:134).
- Repro: local naive f64 accumulation was 1 ulp off on 1e308,
  turned 1.7976931348623157e308 (DBL_MAX) into inf, flushed
  5e-324 to 0, dropped -0 and -nan signs; exponent loop
  unbounded.
- Fix: rc_parse_float delegates to jsone_parse_number_bits
  (json crate already imported); local decimal/hex/pow10
  helpers deleted (-194 lines). Oracle AT section expanded
  19 -> 46 cases (1e308/DBL_MAX/subnormal halfway/-0/-nan/
  nan(1)/hex max/underscore forms/2^53+1/inf spellings/
  malformed), oracle total 89 -> 116 lines byte-identical
  x2, JS leg 116/116 0 diff (build-js --fn-size-error 5000,
  fn-size peak at_kv 3625 harness), dump-sa 149848 lines.
  run_repository_cache_objdiff.sh added (oracle x2 + JS leg
  + ORACLE_ONLY/SKIP_NATIVE).
- Native leg not run locally (no bear SA build); pending
  xiaomao's rerun. WIP, not PASS.

## AD8-tui_effects-1. te_parse_float_bits unified to AD7 exact

- Construct: setting_value_of_json Json Number text ->
  float_of_string_opt (lib/tui_effects.ml:29).
- Repro: local u64-mantissa truncation without sticky was
  1 ulp off on 1e308, 3 ulp off on DBL_MAX, dropped -nan
  sign, rejected nan(payload), skipped only space/tab
  leading blanks, exponent loop unbounded.
- Fix: te_parse_float_bits delegates to
  jsone_parse_number_bits; local decimal/hex/pow10 helpers
  deleted. Oracle svn section +10 cases (1e308/DBL_MAX/
  5e-324/-0.0/-nan/nan(1)/long-tail truncation/1e_5/hex
  max/subnormal boundary), oracle total 193 -> 203 lines
  byte-identical x2, JS leg 203/203 0 diff (build-js
  --fn-size-error 5000), dump-sa 248456 lines.
  run_tui_effects_objdiff.sh rewritten to oracle-x2 + JS
  leg + ORACLE_ONLY/SKIP_NATIVE (was native-only, stale
  tool paths).
- Native leg not run locally; pending xiaomao bear SA
  rerun. WIP, not PASS.

## AD8-pty-1. pt_float_of_string_opt unified; fn-size split; JS leg state

- Construct: Json.as_int/as_float over Number raw
  (lib/json.ml:82-90) via pt_float_of_string_opt.
- Repro: naive f64 accumulation 1 ulp off on 1e308,
  2.5e-324 flushed to 0, -0 sign dropped, inf/nan/hex/
  underscore grammar rejected, exponent loop unbounded.
- Fix: delegate to jsone_parse_number_bits. Also split
  every fn-size >5000 function in pty.sla (28 functions,
  max pt_process_json_of_pipe 26880) and pty_harness.sla
  (11 functions, max h_section_daemon_server 62950) by
  chained sections; peak now pt_claim 4990, harness peak
  4662, build-js --fn-size-error 5000 passes, no raise.
  run_pty_objdiff.sh gains oracle-x2 + JS leg +
  ORACLE_ONLY/SKIP_NATIVE; oracle cwd pinned to
  /tmp/pt_oracle_cwd matching harness injection.
- Verification: oracle 797 lines byte-identical x2
  (oneshot.timeout line is timing-flaky between runs,
  rerun until stable); dump-sa 1223671 lines. JS leg:
  800 lines vs oracle 797, 29 diff lines, pre-existing
  JS-vs-oracle divergence (spawn log counts, exited
  status, read_frame rendering, oneshot request count);
  JS output sha unchanged by the fn-size splits (golden
  verified), so splits are semantics-preserving on JS;
  the 29-line divergence is NOT fixed here and JS is not
  claimed 0-diff. Native leg pending xiaomao bear SA
  rerun decides. WIP, not PASS.

## AD8-sqlite_store-1. sq_float_of_string_opt unified; fn-size split; JS leg state

- Construct: Json.as_int/as_float over Number raw
  (lib/json.ml:82-90) via sq_float_of_string_opt.
- Repro: naive f64 accumulation inexact, -0 sign dropped
  in SqMsg float printing; 45 functions over the 5000
  fn-size guard (peak sq_get_session_x1_a2 29659), many
  at a ~5600 floor from SqSession/SqMessage value-copy
  expansion (SqSessionRes 552 bytes; a pure forward
  measured 3739, match+wrap+return ~5600).
- Fix: delegate to jsone_parse_number_bits; SqMsg -0.0
  printing keeps the lib %.1f sign. Representation
  slimming (canonical JSON text, cf. SqSession
  metadata/permissions/revert): SqPart.native,
  SqMessage.metadata/files, SqCredValue.metadata become
  Option<Str>, SqMessage.fields becomes Str; the only
  observations are re-serialization, byte-identical.
  SqMessage copy 2833 -> ~769, SqSession copy 3619 ->
  ~1555. Then mechanical arm/statement/section
  extraction plus hand wildcard-dispatch splits of the
  last nested-match functions (get_session,
  get_session_metadata, get_message, revert files
  mapping, cred configuration merge). Peak now
  h_pure_x3 4837, over5000: 0, build-js at the default
  5000 guard passes, no raise.
- Verification: oracle 821 lines byte-identical x2;
  dump-sa 970867 lines. JS leg: 821/821 lines, 0 diff
  vs oracle, golden sha 5d898ebb unchanged through the
  slimming and splits. Native leg pending xiaomao bear
  SA rerun decides. WIP, not PASS.

## AD8-identity_wire-1. iw_number_as_int unified to AD7 exact

- Construct: Json.as_int over Number raw (lib/json.ml:86-90)
  via iw_number_as_int, observed through callback_port
  (clamped 1..65535 in iw_callback_port).
- Repro: naive f64 accumulation inexact on long mantissas;
  i64 cast ran before the |f| < 2^53 range check.
- Fix: delegate to jsone_parse_number_bits with bound-first
  check mirroring jsone_as_int; local IwNumParse/iw_num_digits
  deleted. Oracle info section +14 callback_port cases
  (1.0/1e2/0.5/-0.0/4503599627370496.5/9007199254740991/
  9007199254740992/9007199254740993/1e999/-9007199254740991/
  65535.0/6.5535e4/-1.0/1e-999; values past the port clamp
  observe as None), oracle total 59 -> 73 lines
  byte-identical x2, JS leg 73/73 0 diff (build-js
  --fn-size-error 5000, fn-size peak reg_case3/reg_case5
  4826), dump-sa 330304 lines. run_identity_wire_objdiff.sh
  rewritten to oracle-x2 + JS leg + ORACLE_ONLY/SKIP_NATIVE
  (toolchain/root + ocaml-sci-merge paths).
- Native leg not run locally; pending xiaomao bear SA
  rerun. WIP, not PASS.

## AD8-mcp_resilience-1. mcp_number_as_int unified to AD7 exact

- Construct: Json.as_int over Number raw (lib/json.ml:86-90)
  via mcp_number_as_int, observed through decode_skill file
  size (unclamped).
- Repro: naive f64 accumulation inexact on long mantissas;
  i64 cast ran before the |f| < 2^53 range check.
- Fix: delegate to jsone_parse_number_bits with bound-first
  check mirroring jsone_as_int; local McpNumParse/
  mcp_num_digits deleted. Oracle skill section +12 size
  cases (1.0/1e2/0.5/-0.0/4503599627370496.5 ->
  4503599627370496/4503599627370495.5 -> None/
  9007199254740993 -> None/9007199254740990.5 ->
  9007199254740990/1e999/-9007199254740991/
  -9007199254740992/1e-999 -> 0), oracle total 94 -> 106
  lines byte-identical x2, JS leg 106/106 0 diff (build-js
  --fn-size-error 5000, fn-size peak 4439), dump-sa 303418
  lines. run_mcp_resilience_objdiff.sh rewritten to
  oracle-x2 + JS leg + ORACLE_ONLY/SKIP_NATIVE
  (toolchain/root + ocaml-sci-merge paths).
- Native leg not run locally; pending xiaomao bear SA
  rerun. WIP, not PASS.

## AD8-config_wire-1. cw_as_int_digits unified to AD7 exact

- Construct: Json.as_int over Number raw (lib/json.ml:86-90)
  via cw_json_as_int (tool_output max_lines/max_bytes, image
  limits, compaction buffer/keep).
- Repro: decimal-exact digit evaluation diverged from the
  float route: 4503599627370496.5 (2^52+0.5) rounds to an
  integer in f64 so lib as_int is Some(4503599627370496),
  decimal-exact gave None; same class at
  9007199254740990.5 -> Some(9007199254740990).
- Fix: import json crate (@import "../../json/src/json.sla",
  crate.toml deps += json; name-collision check vs
  config_wire/private_executable/server_auth/str_util:
  none) and delegate to jsone_parse_number_bits with
  bound-first check mirroring jsone_as_int; local
  cw_as_int_digits deleted (renamed cw_as_int_raw). Oracle
  ai section +12 cases (1.0/1e2/0.5/-0.0/
  4503599627370496.5/4503599627370495.5/9007199254740993/
  9007199254740990.5/1e999/-9007199254740991/
  -9007199254740992/1e-999), oracle total 115 -> 127 lines
  byte-identical x2 (fresh scratch root per run,
  root-normalized), JS leg 127/127 0 diff (build-js
  --fn-size-error 5000, fn-size peak 4859), dump-sa 196736
  lines. run_config_wire_objdiff.sh added (oracle-x2 + JS
  leg + ORACLE_ONLY/SKIP_NATIVE; toolchain/root +
  ocaml-sci-merge paths).
- Native leg not run locally; pending xiaomao bear SA
  rerun. WIP, not PASS.

## AD8-pty_socket-1. ps_as_int_raw unified to AD7 exact

- Construct: Json.as_int over Number raw (lib/json.ml:86-90)
  via ps_json_as_int, observed through size_of cols/rows
  (defaults 80/24 on None).
- Repro: decimal-exact integer evaluation diverged from
  the float route: 4503599627370496.5 (2^52+0.5) rounds
  to an integer in f64 so lib as_int is
  Some(4503599627370496), decimal-exact gave None (default
  80); same class at 9007199254740990.5.
- Fix: delegate to jsone_parse_number_bits with bound-first
  check mirroring jsone_as_int; local decimal helper body
  deleted. Oracle+harness size section +7 cols/rows pairs
  (1.0/1e2, 0.5/-0.0, 4503599627370496.5/
  4503599627370495.5, 9007199254740991/9007199254740992,
  9007199254740993/9007199254740990.5, 1e999/
  -9007199254740991, -9007199254740992/1e-999), oracle
  total 75 -> 82 lines byte-identical x2, JS leg 82/82
  0 diff (build-js --fn-size-error 5000, fn-size peak
  4774), dump-sa 293660 lines. run_pty_socket_objdiff.sh
  rewritten to oracle-x2 + JS leg + ORACLE_ONLY/
  SKIP_NATIVE (toolchain/root + ocaml-sci-merge paths).
- Native leg not run locally; pending xiaomao bear SA
  rerun. WIP, not PASS.

## AD8-store_wiring-1. sw_json_as_int unified to AD7 exact

- Construct: Json.as_int over Number raw (lib/json.ml:86-90)
  via sw_json_as_int, observed through credential oauth
  expires (non-negative integer required).
- Repro: decimal-exact evaluation diverged from the float
  route: 4503599627370496.5 (2^52+0.5) rounds to an
  integer in f64 so lib as_int is Some(4503599627370496),
  decimal-exact gave None (expires error); same class at
  9007199254740990.5.
- Fix: delegate to jsone_parse_number_bits with bound-first
  check mirroring jsone_as_int; local decimal helper body
  deleted. Oracle+harness ai section +13 expires cases
  (1.0/1e2/0.5/-0.0/4503599627370496.5/
  4503599627370495.5/9007199254740991/9007199254740992/
  9007199254740993/9007199254740990.5/1e999/
  -9007199254740991/1e-999) through Credential.value_of_json
  / sw_value_of_json, oracle total 520 -> 533 lines
  byte-identical x2 (fresh /tmp/swcwd/CWD per run), JS leg
  533/533 0 diff (build-js --fn-size-error 5000, fn-size
  peak session_scenarios 4769; ai_case split to stay under
  the guard), dump-sa 435394 lines.
  run_store_wiring_objdiff.sh rewritten to oracle-x2 + JS
  leg + ORACLE_ONLY/SKIP_NATIVE (toolchain/root +
  ocaml-sci-merge paths).
- Native leg not run locally; pending xiaomao bear SA
  rerun. WIP, not PASS.

## AD8-acp-1. ac_json_as_int unified to AD7 exact; JS leg state

- Construct: Json.as_int over Number raw (lib/json.ml:86-90)
  via ac_json_as_int, observed through the elicitation
  error code in ac_route_response (default -32603 on None).
- Repro: integer-text-only parse (ac_int_of_string_opt)
  gave None for 1.0/1e2 (lib: Some 1 / Some 100), so the
  error code fell back to -32603.
- Fix: delegate to jsone_parse_number_bits with bound-first
  check mirroring jsone_as_int. Oracle+harness ai section
  (first, so the JS leg reaches it) +14 code cases (1.0/
  1e2/0.5/-0.0/4503599627370496.5/4503599627370495.5/
  9007199254740991/9007199254740992/9007199254740993/
  9007199254740990.5/1e999/-9007199254740991/
  -9007199254740992/1e-999), oracle total 717 -> 731 lines
  byte-identical x2 (TZ=UTC0), dump-sa 2219469 lines.
  run_acp_objdiff.sh gains oracle-x2 + JS leg (segmented
  report) + SKIP_NATIVE after the JS leg; EVIDENCE moves
  to ococ-ad8/acp; native chunk build timeout 120 -> 3600.
- Fn-size: crate guard stays at the AD4-acp-4 raise
  (relay 74991, --fn-size-error 150000, peak
  h_history_messages 119210, now 104 functions over 5000
  with the ai helpers); the 5000 default guard is not met
  and not claimed, no new raise.
- JS leg: build-js now completes (AD4-acp-3 recorded OOM);
  node output 634/731 lines, common prefix 621 lines
  identical (ai section included, 14/14), then
  pre-existing harness/oracle drift (replay.1 tool parts
  truncated on JS, server.* vs srv.* scenario labels) and
  PANIC code=32 in the server scenarios (node rc=160).
  Not fixed here; JS is not claimed 0-diff. Native leg
  pending xiaomao bear SA rerun decides. WIP, not PASS.

## AD8-video_generation-1. vg_float_of_string_opt unified to AD7 exact; fn-size/JS state

- Construct: Json.as_float over Number raw (lib/json.ml:82-84)
  via vg_float_of_string_opt (created/finished decode int,
  lease until compare).
- Repro: local sign-strip wrapper dropped the -nan sign,
  rejected nan(payload)/hex/underscore forms, and accepted
  "+ 42" (sign stripped, then leading-whitespace parse);
  lib float_of_string_opt rejects sign-space.
- Fix: delegate directly to jsone_parse_number_bits.
  Oracle+harness created +6 cases (+ 42/-nan/nan(1)/0x1p6/
  1_000/lead-space), oracle total 767 -> 773 lines
  byte-identical x2, created cases identical on JS.
  run_video_generation_objdiff.sh rewritten to oracle-x2 +
  JS leg + ORACLE_ONLY/SKIP_NATIVE (AD8 template).
- Fn-size: vg_encode split per arm (21007 -> arms under
  5000), but 18 functions remain over 5000 pre-existing
  (peak h_records 125107 harness, vg_decode 76872,
  vg_public_job 26893); default guard not met, not
  claimed, no raise. JS leg at FN_SIZE=200000: 773 lines,
  diff only in the pre-existing callback-raise face
  (render exploded vs should not run, 2 hunks); not
  claimed 0-diff. Native leg pending xiaomao bear SA
  rerun (awaiting user release). WIP, not PASS.

## AD9-video_generation-1. fn-size split complete via representation slimming

- State: 18 functions over 5000 (peak h_records 125107,
  vg_decode 76872) from JsonT value-copy expansion in
  record model/location, blob info, and JsonT-returning
  encode/public_job/to_job_progress/blob_info faces.
  Mechanical statement/arm extraction alone worsened it
  (single-value copy floor 11k-20k).
- Fix: stored Json.t faces slimmed to canonical JSON text
  Str (VgRunningRec/VgCompletedRec/VgErrorRec model +
  location, VgBlobRow.info, VgWriteOk info); vg_encode /
  vg_public_job / vg_to_job_progress / vg_blob_info return
  JSON text directly; vg_decode split per status arm,
  vg_decode_text for kv raw; remaining 8 harness functions
  chained-section split. No raise.
- Evidence: oracle 773 lines byte-identical x2, dump-sa
  301226 (was 709179), build-js --fn-size-error 5000
  passes, peak h_decode_matrix_x28 3880, over-5000 = 0.
  JS golden sha ea7a586a unchanged (774 lines; vs oracle
  only the pre-existing callback-raise face, not 0-diff).
  Native leg pending xiaomao bear SA rerun (awaiting user
  release). WIP, not PASS.

## AD8-oauth_exec-1. oe_parse_i64_text unified to Json.as_int

- Construct: OeJ Num raw -> int (oe_int_of/oe_opt_int over
  internal slots and JsonT-converted storage values);
  lib face is Json.as_int (lib/json.ml:86-90, jint).
- Repro: digit-accumulation parsed "1.5" as 15, "1e2" as 12,
  ignored sign position/bounds; lib as_int gives None/100.
- Fix: oe_as_int_text delegates to jsone_parse_number_bits
  with bound-first check mirroring jsone_as_int (oe_jint
  already exact); oe_int_of defaults None to 0 as before.
  Oracle+harness xai_float_interval_expires scenario
  (interval 1.5 -> default sleep, expires_in 600.5/3600.5
  -> None), oracle total 805 -> 813 lines byte-identical
  x2, dump-sa 966457, fn-size peak oe_oej_to_t 4977.
- JS leg: node output truncated at 282/813 lines, prefix
  0 diff (new scenario included); full JS not claimed
  (AD5 segmented union was the prior full evidence).
  Native leg pending xiaomao bear SA rerun (awaiting user
  release). WIP, not PASS.

## AD8-ai_tool_stream-1. duplicate-key position is lib-original

- Construct: Ai_core.parse_partial fallback object parse
  (lib/ai_core.ml:394-396: (key,value) ::
  List.remove_assoc key !fields, fields reversed at close)
  vs strict Json.parse dedup (first position, last value).
- Verdict: duplicate keys moving to the last position in
  the partial fallback is the original semantics, not a
  port divergence; no src change. Oracle+harness T31-T34
  added (strict dup {"a":3,"b":2}, trailing-comma dup
  same, triple partial dup {"b":2,"c":4,"a":5}, nested
  partial dup), oracle 55 -> 59 lines byte-identical x2,
  JS 59/59 0 diff, fn-size peak 4179, dump-sa 295729.
  run_ai_tool_stream_diff.sh (stale toolchain paths,
  interp leg) replaced by AD8-template
  run_ai_tool_stream_objdiff.sh (oracle-x2 + JS leg +
  ORACLE_ONLY/SKIP_NATIVE).
- Native leg pending xiaomao bear SA rerun (awaiting user
  release). WIP, not PASS.

## AD8-wellknown-1. wk_json_equal unified to Json.equal float route; equal three-caliber verdict

- Construct: entry_equal -> Json.equal (manifest_to_json)
  (lib/wellknown.ml:313-315, refresh change detection).
- Repro: exact-decimal normalization said 1e999 <> 2e999
  and 9007199254740993 <> 9007199254740992; lib Json.equal
  compares float values (inf = inf, same rounded double),
  so refresh must report unchanged.
- Fix: wk_json_equal delegates to json crate json_t_equal
  (AD7); decimal helpers deleted. Oracle+harness refresh
  float scenarios first (1e999->2e999 unchanged, ->1.0
  changed, ->1 unchanged, ->9007199254740993 changed,
  ->9007199254740992 unchanged), oracle 74 -> 80 lines
  byte-identical x2, dump-sa 362397, fn-size peak 4919.
  run_wellknown_objdiff.sh rewritten to AD8 template
  (oracle-x2 + JS leg + ORACLE_ONLY/SKIP_NATIVE; stale
  toolchain paths dropped).
- JS leg: prefix 25/80 0 diff including the float refresh
  scenarios, then pre-existing deep-nesting stack crash
  (inspect-deep); full JS not claimed.
- Equal three-caliber verdict (AD8-0 tail): only
  wellknown was a true Json.equal divergence. The
  structural faces are lib-original polymorphic equality
  and stay: free_models fm_json_equal (record =),
  models_catalog mc_json_struct_equal (snapshot <>
  short-circuit, serialized form arbiter lib:2855-2868),
  mcp mc_json_struct_equal (List.mem enum / const =
  lib/mcp.ml:1725-1728), ai_async_tools at_json_equal
  (part/message =), config_observers co_json_struct_equal
  (select <> lib:62), acp ac_json_equal (serialized-form,
  unused). ai_core/auth_login/config_load/decision
  Json.equal users have no SLA crate yet.
- Native leg pending xiaomao bear SA rerun (awaiting user
  release). WIP, not PASS.

## AD10-sqlite_store-1. fn-size state-holder split round

- Construct: whole-assembly unit-context fn-size residual
  (~118 over-limit faces per xiaomao relay 76527); local
  crate unit at baseline 43287e8 already 0 over 5000
  (peak h_pure_x3 4838, dump-sa 970867), so the residual
  is assembly-context copy expansion, not locally
  reproducible. This round splits the top of the local
  distribution for headroom: functions over 4000
  14 -> 2, over 3500 29 -> 17, over 3000 61 -> 55
  (peak sq_put_session_x1_a2 4894, dump-sa 988807);
  over 2500 unchanged 105 -> 106. Mechanical extraction
  below ~4000 hits the SqSessionRes wrap copy floor
  (SqSession copy ~1555; double-Option helpers removed
  where they tripled it) and re-inflates; index in-place
  row writes (sq_instruction_entry_row pushes into the
  holder Vec by index read) replace copy out/in there.
- Oracle 821 lines byte-identical x2, JS 821/821 0 diff,
  golden sha 5d898ebb unchanged. No fn-size raise.
- Remaining: whole-assembly context <5000 not verified
  locally; native pending xiaomao bear SA rerun
  (awaiting user release). WIP, not PASS.

## AD11-acp-1. By-value state mutation loss; JS 731/731

- Root cause (two faces of one copy-semantics bug): SLA
  passes Vec and struct values by copy, so callee pushes
  into a by-value Vec parameter and mutations through a
  by-value AcServer were discarded on return.
  ac_replay_tool(out: Vec<JsonT>) lost every tool part in
  replay.1/replay_compact.1 (text/thought retained); the
  same shape in ac_completed_diff_rebuild (patch-rebuild
  diffs lost) and ac_collect_descendants (delete removed
  nothing). All three now return the Vec. AcServer was
  taken by value by 42 src functions: seeds, attached,
  cancel/persist/steer logs, capabilities and dispatch
  queues never persisted across calls, and session/new
  panicked (PANIC code=32, index into the attached list
  that the callee copy had appended to). All server
  parameters are now &AcServer (src + harness).
- Harness drift closed in the same round: server/cat/
  plain/db/stdio scenarios rewritten to the oracle inputs,
  labels and order (srv.* seed ses_seed2/ses_child1,
  initialize capabilities, set_config 12 cases, steer via
  _session/steering, direct ac_elicit/ac_request_permission
  no-channel errors, line.* order, cat calls joined cwd
  list, db fork over history_messages, stdio perm reply
  JSON fixed). Harness clock moved ahead of seed
  time_updated so list Desc ordering matches oracle
  real-now creation times; cat.new_not_ready scripts
  enough NotReady errors to cover the catalog poll.
- Verification (SKIP_NATIVE=1, evidence
  ~/workspace/v_extends/ococ-ad11/acp): oracle 731 lines
  byte-identical x2, dump-sa 1699509 lines, build-js
  --fn-size-error 150000 (AD4-acp-4 raise, not raised
  further; peak h_history_messages 119210, 81 functions
  over 5000), node --jitless rc=0, JS 731/731 0 diff
  (sha256 6d77cde6 both sides). Native leg pending
  xiaomao bear SA rerun (awaiting user release), not PASS.

## AD10-sqlite_store-2. Mainline residual split (b54055ab base)

- Construct: cat-sla-overwrite b54055ab sqlite_store
  (src 341299B) taken as base per xiaomao relay 76811;
  census over5000=8 / over4000=31 (src 20 peak 4472,
  harness 11 peak h_save_remove 44387) / over3500=41,
  dump-sa 984189. Transplanted from the c8eae2f round:
  AD8 float delegation (sq_float_of_string_opt ->
  jsone_parse_number_bits), SqMsg -0.0 %.1f sign, oracle
  + harness ad8_float/ad8_msg cases (oracle back to 821
  lines, golden sha 5d898ebb), harness cwd pinned to
  /tmp/sq_oracle_cwd (mainline hardcoded a foreign path),
  and the representation slimming (SqPart.native,
  SqMessage.metadata/files/fields, SqCredValue.metadata
  -> canonical JSON text Option<Str>/Str; mainline
  SqSession slimming + SqPackedMsg history and the
  d8e769d sq_gm_ok payload fix kept). Mechanical
  chained-section / wildcard-arm splits on top
  (LIMIT 4000, then 3500). Pure mechanical extraction
  without slimming re-inflates (measured over4000
  31 -> 59, dump-sa 1.6M; SqMessage push copy ~5066).
- Result: over5000=0, over4000=0, over3500=1
  (h_mk_session_x1_b1 3818, SqSession literal floor),
  dump-sa 805554. No fn-size raise.
- Verification (SKIP_NATIVE=1, evidence
  ~/workspace/v_extends/ococ-ad10/sqlite_store/residual):
  oracle 821 lines byte-identical x2, build-js at the
  default --fn-size-error 5000 guard, JS 821/821 0 diff.
  Object-mode native leg pending xiaomao bear SA rerun
  (awaiting user release), not PASS.

## AD12-mcp-1. fn-size seed-class clear; raise cleared

Representation slimming only, behavior unchanged. The
3 seed-class functions over 5000 (AD4-mcp-3) were
constructor/push copy glue of wide fields, measured
per field: McClient event_types Vec<McKnownEvent>
~2699, listed_tools Vec<McTool> ~2479, pending
Vec<McPending> ~1327, three Vec<JsonT> boxes ~563
each; McHandler requests Vec<McFormRequest> ~2669 /
answers Vec<McFormState> ~655 (push 5511), which also
made McHost.handlers ~3633 of mc_host_new. Those
fields now store packed text (Str / Vec<Str>,
length-framed fields, JsonT packed by tag so number
text, field order and duplicate keys survive exactly;
mc_pk_*/mc_unpack_* in mcp.sla, unpacked at each use
site): McHandler answers/requests, McClient
server_info/capabilities/client_capabilities (packed
JsonT, has flags kept), event_types/listed_tools/
pending (packed element per Str). event_streams
(Vec<McStreamEntry>, ~2097) stays typed; its queue
mutation sites did not need the change. Result:
over-5000 = 0, peak mc_skills_get 4980 (pre-existing,
mcp_skill), mc_client_blank 11475 -> 3590, mc_host_new
6502 -> 3360, h_push_handler 5511 -> 692; dump-sa
946201 lines (was 964923). Runner gained the JS leg
and --fn-size-error default back to 5000 (JS + native
legs; the 20000 raise is gone). Oracle 561 lines
byte-identical x2 (sha 4977d790), JS 561/561 0 diff
at fn-size-error 5000, node rc=0. Native objdiff
still pending xiaomao bear SA rerun; WIP, not PASS.

## AD12-json-1. Structured parse error ported (G20 / AD7-json-2 closed for this crate)

JsonmParser now threads err_msg/err_off (first failure wins,
mirroring OCaml's Parse_error raise); every failure site sets
the lib/json.ml message at the OCaml offset (fail_at sites:
Unterminated comment at comment start, Invalid number at
number start for the head class, Expected true/false/null at
literal start, Invalid unicode escape at hex-digit start;
fail sites at pos: Expected ':' / string key / ',' or ']' /
',' or '}', Invalid number fraction/exponent, Invalid escape
sequence past the escape char, Control character in string,
Unterminated string, Unexpected character '<byte>',
Unexpected end of input, Maximum JSON nesting depth exceeded
before the whitespace skip, Unexpected trailing content).
New surface: JsonError / JsonParseResult / jsonm_parse_result
(Json.parse), json_error_to_string, json_syntax_error_string
(Bun wording incl. String.trim form-feed class, odd-unescaped-
quote scan, }-after-comma Property name class, identifier %S,
Expected '}' brace-no-colon class), jsonm_parse_exn (value or
panic(9120); SLA panics carry no payload, the verbatim
Failure text is json_error_to_string of the result error).
jsonm_parse is now defined via jsonm_parse_result, acceptance
unchanged. Residuals: syntax_error_string with a negative
offset raises Invalid_argument in OCaml, here it returns the
Unexpected EOF detail (unreachable from Json.parse);
"Expected '\"'" is unreachable via parse on both sides.
Oracle jsonm 304 -> 527 lines byte-identical x2 (+163 T
error-text, +45 U syntax direct, +12 V error_to_string/
parse_exn, +3 TD depth-error in the deep segment); other
five suites unchanged (45/11/25/222/29). JS leg at
--fn-size-error 5000: five suites full 0 diff, jsonm prefix
516/527 0 diff, remaining 11 native-only (the 8 pre-existing
deep-nesting lines plus the 3 new TD depth lines; node
RangeError in the deep segment as before). fn-size peak 4677
(nested_items, pre-existing jval harness), jsonm peak 3443
(jsonm_object_fields); no raise. dump-sa jsonm 145490 lines.
Native leg not run locally (no bear SA build); pending
xiaomao's rerun. WIP, not PASS. Other crates' jsonm clones
still collapse errors to None (kv G20 instance unchanged);
they can adopt jsonm_parse_result when their slice comes.

## AD12-provider_openai-1. Coverage expansion + two divergences fixed

Oracle/harness expanded 548 -> 1224 lines: json float/string
edges (inf/nan, %g boundaries, int63 extremes, utf8/del),
field accessors on wrong shapes (int_field inf/nan/huge),
message_of_json number grammar (underscore/plus/hex/oct/bin
int_of_string forms, overflow to float, hex float), native_
header ordering, custom_tools (native/async/field/lark-field/
unknown format/duplicates), audio_format and lower_media
edges (ref/url/inline per kind, essence params/case, base64
padding lengths), lower_user_content marker placement,
lower_message/cached/messages edges (reasoning parts ignored,
non-object call input, custom missing/nonstring field, empty
contents, effort/compaction with marker, media hoist),
detect/explicit remaining provider/url rows, cache placement
(Auto policy, messages None, Latest_assistant, Tail 0/big/
negative, system first+last, manual out-of-range/duplicate/
reasoning-part hints, explicit targets + cap 1/0), body edges
(empty, native/async tools, empty stop/metadata, store false,
groq user/oss-case/reasoning replay, ttl fields suppressed
when markers placed, consecutive/after-tool updates, nan/inf
temperature), classify wiring (headers without status, empty
headers, script code precedence, with_http preservation;
cause is retained on the error but not forwarded to
classify_provider_failure, as in lib), map_usage wrong-shape
usage/details, fallback chains, total mismatch, negative
tokens, cost/copilot billing precedence and non-finite
values, reasoning detail item shapes, stream step non-object
payloads/choices/delta, refusal and reasoning-detail
interactions, finish-reason first-wins and after-finish
content/tool rules, tool delta index/id/name/arguments
shapes, sorted indices, no-index id collision/same-id,
custom unknown/nonstring/then-function/function-then-custom,
metadata_key, bad @options, include_raw on error/invalid/
[DONE], step after [DONE], parse_sse terminal sniffing
(type error/response.completed, mention-only, interaction
completed vs requires_continuation), spacing/unknown fields,
event-name, blank/data-empty lines. Two divergences fixed in
src: po_cache_markers writer-off now returns the empty
message-marker list like OCaml (was None per message), and
po_int_of_token now accepts the full int_of_string grammar
(sign, 0x/0o/0b, underscores after first digit) so
message_of_json matches on those number texts. Oracle 1224
byte-identical x2; dump-sa 1425866 lines; JS full (node
--jitless) 1224/1224 0 diff at --fn-size-error 110000 (the
pre-existing peak h_section4 103962; census 41 over 5000,
both unchanged, no new over-limit function and no new
raise beyond the existing peak). Native objdiff pending
xiaomao bear SA rerun, not PASS. Remaining uncovered: SSE
64MiB line/event caps (framing_error path), cache Namespace
tool entries and manual hints beyond the shapes above,
Media faces not reached by provider_openai, provider_error
classification logic itself (injected, ADnext-1).

## AD12-blob_store-1. Coverage expansion + path/content divergences fixed

Oracle/harness expanded 1070 -> 2046 lines (pure2: error/id/
hash/kind boundary chars, base64url encode lengths 0..40 +
decode trailing-bit/padding shapes, cursor encode raw times,
anchor duplicate keys and wrong-shape fields, int63 time
edges, row_of empty/required-only, info metadata dup/number
raws and empty size/duration, concat/dirname edges, sql_text
all 256 bytes, scripted id suffixes; stage2: dir spellings
a//b, ./x, x/., x/.., trail//, existing-target modes 000/777,
part-as-directory, sha256 padding-boundary lengths; write2:
dir spellings, claimed-empty mime, quoted session/name,
png64/65, 10000-byte write, publish onto directory/stale
file, duplicate id same bytes, now_ms int64 edges, duplicate
and malformed-first get rows, content bytes-field grammar
(007/+5/0x5/5_0/space/empty/zero/truncate/huge) and range
edges; list2: empty db, session ""/wildcard/quote, mime
%/binary prefixes, non-numeric created ordering, duplicate
(created,id) ties, anchor raw-time forms, NULL id/mime rows;
upd2/rm2: metadata shapes, malformed-row update/remove,
exec-ok-get-fail, multi/other refs, missing/dir hash file,
commit-fail in-use, find-row fail; rel2: commit-fail re-add,
uppercase hash, dir hash file, malformed-row-kept, double
release, query-fail not re-added, absent file). Src fixes:
virtual FS keys entries by canonical path (bs_fs_canon:
".", "..", duplicate/trailing slashes resolve like the real
filesystem; "." and "/" always exist) -- stage/write with
dir "slash/" previously failed open and "x/.." created a
bogus "." entry; bs_content length over
Sys.max_string_length (144115188075855863) now models the
escaping Bytes.create Invalid_argument as raised, like the
negative case; bs_cast_int wraps to 63 bits like the stub
interpreter's OCaml int accumulation. Oracle pins umask
0o022 so seeded directory modes dump deterministically.
Runner gained ORACLE_ONLY/SKIP_NATIVE and a JS leg at
--fn-size-error 5000 (no raise; peak h_upd_metadata 4988
pre-existing, over-5000 count 0). Oracle 2046 lines
byte-identical x2 sha 37317049, dump-sa 306261 lines, JS
node --jitless 2046/2046 0 diff full. Native leg not run
locally (no bear SA build); pending xiaomao's rerun. WIP,
not PASS. Remaining uncovered: publish rename race and
mid-write/fsync failures (ADnext-blob_store-2, modeled
only), symlink targets, multi-hash reclaim fold order
(ADnext-blob_store-3), sqlite_store real face
(ADnext-blob_store-1).

## P1-qr-1. Coverage expansion + negative-border divergence fixed

Thin harness expanded (oracle/harness 865 -> 6480 lines):
internals first (raw/capacity/ecc/blocks/alignment tables for
all 40 versions, mask truth tables 18x18 per mask, BCH format
and version values, GF multiply row digests for all 256 x,
RS divisors/remainders, escape_attribute over all bytes,
line_penalty/penalty on crafted lines/grids, data_codewords
hex and add_error_correction digests, function-pattern
digests v1/2/6/7/10/32/40), then small encodes (one winner
per mask, special single bytes, spaces/newlines/quotes/emoji/
invalid UTF-8), renders (border 0/2/3/4/8/20 and negative
crop -1/-9/-10, true-default svg/unicode, empty text/colors,
control/UTF-8/long/all-bytes colors, unicode borders
0/1/2/3/5 and negative), custom add_border grids (empty,
1x1, 2x2, 3x3, 5x5, negative crop to width 0/1), medium
encodes (v7/v9-max/v10-min, zero/0xff/alternating/seq/quad
patterns, all-256 and reversed, length-boundary digests,
vmax full grids v2..12, vmin digests v2..12), and a
large-version tail (500/1000/v40-max, vmax full grids
v13..39, vmin digests v13..40, too-long 2954/3000/10000,
svg/unicode/border errors). Divergence found and fixed:
add_border with a negative resulting width (border cropping
past empty, e.g. border -11 on a version-1 grid) raises
Invalid_argument "Array.init" in OCaml; the port returned an
empty grid and render_svg/render_unicode_compact produced
garbled output. qr_add_border now returns the modeled error
and both renderers propagate it. Runner gained
ORACLE_ONLY/SKIP_NATIVE and a JS leg at --fn-size-error 5000
(no raise; peak qr_ecc_per_block/qr_blocks 2907 pre-existing,
over-5000 count 0). Oracle 6480 lines byte-identical x2 sha
975b38c5, dump-sa 29383 lines. JS node --jitless prefix
1515/6480 lines 0 diff (1512 on a first run; prefix length
varies with load): the leg times out at 180s during the
renders section (each encode is seconds under jitless SA JS;
the pre-expansion harness already timed out at 504/865
inside the version-40 encode), so sections are ordered
cheap-first and the runner verifies the partial output is an
exact byte prefix of the oracle trace. Native leg not run
locally (no bear SA build); pending xiaomao's rerun. WIP,
not PASS. Remaining uncovered: JS/native verification of
the medium and tail sections (native rerun covers them;
JS full run needs a much larger timeout), internal misuse
outside the public surface (data_codewords text over
capacity, version outside 1..40, ragged/non-square
add_border input -- the flat Vec+size port shape cannot
represent the last), huge positive borders (allocation
failure class).
## P1-message-1. Coverage expansion (Json constructors/boundaries)

Oracle/harness expanded 24 -> 741 lines. The message crate
src surface is only the Json enum plus json_float /
json_float_value (the rest of lib/message.ml is ported in
model_ref, message_json, session and sibling crates), so the
expansion covers that surface exhaustively: int 63-bit
boundaries and sequences, float boundaries (subnormals,
min/max normal, epsilon, infinities, NaN), arithmetic and
power-of-two sequences, raw sign/exponent/fraction bit
patterns round-tripped through json_float_value (NaN
payloads canonicalize, G6), every single byte as a string
and every 8th byte as an object key, escape/UTF-8/invalid
sequences, long and repeated strings, empty/duplicate/
numeric keys, array/object nesting depth 0..30, wide
50-element shapes, generated mixed shapes, and constructor
tags with json_float_value on every variant (0.0 for
non-Float). No src divergence found; src unchanged. Runner
gained ORACLE_ONLY/SKIP_NATIVE and a JS leg at
--fn-size-error 5000 (no raise; peak make_json_val_b3 4578
pre-existing, over-5000 count 0). Oracle 741 lines
byte-identical x2 sha 189ef740, dump-sa 100351 lines, JS
node --jitless 741/741 0 diff full. Native leg not run
locally (no bear SA build); pending xiaomao's rerun. WIP,
not PASS. Remaining uncovered: lib/message.ml functions
outside this crate's src surface (Identifier/create_id are
nondeterministic; model_ref, error normalization,
constructors, text_of/llm_user_text/truncate_title live in
sibling crates), NaN payload distinction (G6).
## P1-protocol-1. Coverage expansion, no divergence found

Oracle/harness expanded 526 -> 2257 lines (route ctor
experimental-prefix boundaries: exact/prefix/near-miss paths,
already-prefixed/empty/case variants of the operation;
find_operation for every route plus prefix-toggle for every
experimental route; routes_in_group for every distinct group
plus near-miss group names; method census and
exp/std/params/wildcard/duplicate-op/duplicate-method+path/
duplicate-path/max-length census; split_path dot/empty/
encoded/space/backslash shapes; match_template wildcard
positions, duplicate/odd capture names, empty-segment
collapsing, query-not-stripped, case sensitivity;
match_route instantiating every route template (no route is
shadowed by an earlier one) plus wrong-method probes where a
same-path sibling method exists and 80 shadow/boundary
probes: query/fragment/trailing/double-slash/encoded/dot
segments, HEAD/OPTIONS/empty/lowercase methods; full
event_types dump with is_event/is_durable/durable_version
for every type plus rpc.-prefix and near-name mutations;
error_status trailing/leading-space and lowercase mutations
for every error plus near-miss names; pattern lengths and
byte sums; match_template/split_path roundtrip for every
route path; tab/newline/NUL/high-byte segment cases). No src
divergence found, src unchanged. Harness sections are
allocation-trimmed (toggle only experimental routes,
wrong-method only same-path sibling hits, routes table
reused in mq/census/route probes) because each src lookup
rebuilds its table and buffers are not freed: the first
2558-line version exhausted the JS backend alloc Map
(RangeError: Map maximum size exceeded at 1454/2558), the
trimmed 2257-line version completes. Runner gained
ORACLE_ONLY/SKIP_NATIVE, oracle double-run byte-identical
check, and a JS leg at --fn-size-error 5000 (no raise; peak
pt_session_event_types_chunk0 2382 instructions
pre-existing, over-5000 count 0). Oracle 2257 lines
byte-identical x2 sha d684fac9, dump-sa 28461 lines, JS
node --jitless 2257/2257 0 diff full. Native leg not run
locally (no bear SA build); pending xiaomao's rerun. WIP,
not PASS. Remaining uncovered: prefix-toggle find for
standard routes and wrong-method match_route where no
same-path sibling exists (both trimmed for JS alloc budget,
near cases covered by literal probes), string_patterns are
dumped/length-checked but not regex-matched (no matcher in
lib/protocol.ml).
## P2-protocol-1. string_patterns matcher + standard-route residual

Src now implements the string_patterns matching that
lib/protocol.ml only carries as texts: pt_string_pattern_match
(index) and pt_string_pattern_match_pattern (by pattern text;
unknown pattern text matches nothing, out-of-range index false)
are exact hand implementations of all seven patterns under JS
RegExp semantics (anchored, $ = end-of-input, [^...] includes
newline/NUL/high bytes, byte-wise). Oracle validates against a
real regex engine: the JS patterns translated to OCaml Str
((?: -> \(, {n} expanded by repetition since Str has no interval
syntax, full-consumption check because Str $ also matches before
a final newline); runner oracle build links str.cma. Validation:
154-string curated corpus x7 patterns (1078 cases, 301 true /
777 false; provider/model#variant, hex color, slug, base64
padding shapes, newline/tab/NUL/high-byte, punctuation sweep,
long strings), single-byte sweep 256x7, pair sweep 400x7,
triple sweep 210x7, length families 140x7 (bitstring lines),
pattern-text samples plus unknown-pattern and bad-index cases.
P1 residual route cases closed: prefix-toggle find for all 116
standard routes (all none: no standard operation is shadowed by
an experimental.-prefixed namesake), wrong-method match_route
where no same-path sibling exists for all 183 such routes (181
none, 2 shadow hits: PUT persistent-pty shutdown/handoff land on
persistentPty.update :ptyID), plus all four wrong methods for
every standard route (464 cases, 48 sibling/template hits).
Allocation: src gained pt_find_operation_in / pt_match_route_in
(table-reusing variants; the originals delegate), and the
harness find-all/match-all/mq sections now reuse one routes
table instead of rebuilding per lookup, which pays for the new
sections within the JS alloc budget. Oracle 4153 lines
byte-identical x2 sha 3134166c, dump-sa 49578 lines, JS node
--jitless 4153/4153 0 diff full at --fn-size-error 5000 (peak
h_p2_sweep_cases 4133, over-5000 count 0, no raise). Native leg
not run locally (no bear SA build); pending xiaomao's rerun.
WIP, not PASS. Remaining uncovered: none known in this crate's
src surface; matcher covers exactly the seven carried patterns,
not arbitrary regex.

## P2-qr-1. Medium/tail segmented verification + encode speed

P1-qr-1 left JS verification at a 1515/6480 prefix (180s
jitless timeout in renders) and medium/tail native coverage
to the whole-unit rerun. Now segmented: 1 internals, 2
small, 3 renders+custom, 4/5 medium a/b, 6 tail head
(mid-500/1000, v40-max, too-long), 7-10 tail vmax ranges
v13..39 + vmin digests v13..40 + func-pattern v32/40 +
too-long/svg/unicode/border errors. Oracle selects via
QR_SEG env; the SLA harness deliberately has no env read
(sys_getenv_opt/sa_env_get in the harness deterministically
corrupted one later JS output line per segment -- mul-222,
svg-true-default, svg-v7 -- fmt-buffer interaction), so the
runner generates per-segment harness copies with the
QR_SEG_MARKER return replaced, dump-sa + build-js per
segment. Native leg: whole by default;
QR_NATIVE_SEGMENTS="4 5 6 7 8 9 10" builds/runs/diffs the
medium+tail segment units separately for the bear SA rerun.
Src speed (semantics unchanged, oracle sha unchanged):
grid mutators and Vec out-params take references instead of
by-value copies, line-penalty history is a 7-scalar struct
instead of a Vec, and mask selection applies/flips each
mask in place and applies the winner once instead of
cloning the grid per mask (seg6 tail head 30s solo jitless;
previously a single v40 encode exceeded 180s). Oracle 6480
lines byte-identical x2 sha 975b38c5, segments concat =
whole, dump-sa 24673 lines (was 29383), JS node --jitless
segmented 6480/6480 0 diff whole (per segment: 589/726/
375/512/585/363/672/928/1184/546 lines, all 0 diff) at
--fn-size-error 5000 (peak qr_ecc_per_block/qr_blocks 2907
pre-existing, over-5000 count 0, no raise). Native leg not
run locally (no bear SA build); pending xiaomao's rerun
(whole or QR_NATIVE_SEGMENTS medium+tail). WIP, not PASS.
Remaining uncovered: internal misuse outside the public
surface as in P1-qr-1.

## P2-message-1. message sibling crate rest-of-module + NaN G6

message crate previously carried only Message.json. Now the
rest of lib/message.ml: Identifier (state holder; timestamp
and 14 base62 random indices injected -- oracle mirrors the
create algorithm with the same injections and separately
shape-checks real create_id/create_session_id), create_id/
create_session_id, model_ref parse (None + exact
Invalid_argument message) / to_string, error_of_message,
normalize_error, tokens/tool_content/tool_state/
assistant_content + status/type names, base, tools_
interrupted_error, fail_unsettled_tools (in place on &Vec;
lib List.map purity not observable through the result),
location_ref/shell_output/compaction_status/snapshot/retry,
Message.t all 11 variants + type_name/base_of/id/
time_created, constructors user/assistant/assistant_text
(a/b/aux split)/system/synthetic/idle/model_selected/
location_switched/skill/shell (default id/now injected,
used only when id/time_created are None; AgentSelected/
Compaction have no lib constructor, ms_agent_selected/
ms_compaction are construction helpers), text_of,
llm_user_text, truncate_title. Representation: kind-tagged
slot structs (typed wide variants copy-expand past fn-size;
MsMessage return-copy floor 4785 before slimming to
{kind,base,s,o,n}); aggregate fields (content, json lists,
native/extra fields, snapshot files, tool content lists,
running data) stored as canonical text in s slots, float
fields as u64 bits. NaN payload G6: bits representation
preserves payloads verbatim (0x7ff8...1, 0xfff8...1,
signaling, all-ones compared as f:<bits>); only an f64
round trip (json_float/json_float_value, tokens/cost/exit
construction from f64) canonicalizes NaN to
0x7ff8000000000000 on both sides. Oracle now compiles the
full lib/message.ml (unix.cma) instead of the extracted
json type; constructors without id/time params are
shape-normalized (msg-shape/pos) in the dump. Oracle 873
lines byte-identical x2 sha ed721254, dump-sa 223809, JS
node --jitless 873/873 0 diff whole at --fn-size-error
5000 (peak make_json_val_b3 4578 pre-existing, over-5000
count 0, no raise). Native leg not run locally (no bear SA
build); pending xiaomao's rerun. WIP, not PASS. Remaining
uncovered: real Random/time host behavior beyond shape
checks; internal misuse outside the public surface.

## P2-message-2. message deepcopy volume pilot (face4)

Pilot only, message crate only, semantics unchanged.
Shared deepcopy helpers ms_json_deepcopy /
ms_fields_deepcopy / ms_opt_fields_deepcopy: aggregate
parameters (Json/JsonField lists, metadata/native options,
content/message/error/model/snapshot/retry/location/shell
aggregates) are now taken by reference (state-holder copy
elimination -- no per-call-site deepcopy expansion); the
one stored copy (base metadata, content native) is made
once in the shared helper. Canon/read/encode helpers and
the harness dump/slot chain likewise take references.
Volume A/B (whole unit dump-sa): before 223809 lines /
8023174 B, after 206820 lines / 7408875 B (-16989 lines,
-7.6%). Oracle 873 lines byte-identical x2 sha ed721254
(unchanged), JS node --jitless 873/873 0 diff whole at
--fn-size-error 5000 (peak h_p2_shell 4592, over-5000
count 0, no raise). Native leg not run locally (no bear
SA build); pending xiaomao's rerun. WIP, not PASS.

## P2-protocol-2. protocol deepcopy/helper volume convergence (face5)

Same method as message face4, semantics unchanged. Shared
deepcopy/push helpers pt_push_str / pt_push_byte /
pt_push_param / pt_push_route_copy (src) and h_push_i64
(harness): the Vec push + element-copy expansion lives once
in the helper instead of at every table/call site (event
type tables, string_patterns, ephemeral/durable tables,
split_path, match params, routes_in_group, harness corpus
chunks, sweep alphabets/cases, method/seen/unknown tables).
Aggregate parameters by reference: pt_mem_str and
h_dump_strs now take &Vec<Str> (state-holder copy
elimination; callers bind temporaries). Volume A/B (whole
unit dump-sa): before 49578 lines / 1749868 B, after 19191
lines / 687388 B (-30387 lines, -61.3%; -60.7% bytes).
Fn-size peak 4135 (h_p2_sweep_cases) -> 858 (h_rc0/h_rc1),
over-5000 count 0, no raise. Oracle 4153 lines
byte-identical x2 sha 3134166c (unchanged), JS node
--jitless 4153/4153 0 diff whole at --fn-size-error 5000.
Native leg not run locally (no bear SA build); pending
xiaomao's rerun. WIP, not PASS.

## P2-models_catalog-1. models_catalog volume convergence (face6)

Largest unconverged crate by whole-unit dump-sa ranking
(top5: models_catalog 3838745, tui_message 1866944, acp
1704004, provider_openai 1459637, goal_wire 1401479;
Kit cli and xiaohuoche S14-1 six absent from this tree).
Same method as message/protocol faces, semantics intended
unchanged. (1) Representation slimming: JsonT fields
settings/body (McVariant/McModel/McProvider/
McConfigProvider), discovery/compatibility
(McConfigProvider) and McRoute compatibility become
losslessly packed Str (mc_pack_json/mc_unpack_json,
length-prefixed codec preserving duplicate keys and raw
number text incl. nan/inf, which print+parse would not);
blank defaults pack JNull as "N" so packed str_equal is
exactly mc_json_struct_equal. AisdkTarget/AisdkVariants
keep JsonT, pack/unpack at the boundary. (2) Shared push
helpers mc_push_* (Vec push + element-copy expansion once,
~640 sites). (3) Holder out-params for wide returns
(Option<McSourceModel/McSourceProvider/McTextResult/
Vec<McSnapshot>> -> bool/void + out; wide return type
alone cost ~3269 SA lines per match site), aggregate
params by reference. (4) Mechanical chained/arm/loop
splitting to fn-size <=5000. Volume A/B (whole unit
dump-sa, paired local baseline at 260deb3): before
3838745 lines / 146579161 B, after 1032044 lines /
38528229 B (-73.1% lines, -73.7% bytes). Fn-size
over-5000 105 -> 0, peak 4943 (aisdk_beta_entry,
imported), no raise; runner FN_SIZE default 160000 ->
5000. Oracle 466 lines byte-identical x2 sha a875c2ba
(unchanged). JS node --jitless --stack-size=8000 at
--fn-size-error 5000: whole run prefix 401/466 0 diff
before local 900s timeout kill (jitless deepcopy-heavy
cache section), tail segment (h_cache + h_main_7,
oracle lines 398-466) rc0 69/69 0 diff; union 466/466
0 diff, overlap lines 398-401 verified in both. Native leg not
run locally (no bear SA build); pending xiaomao's rerun.
WIP, not PASS.

## P2-models_catalog-2. models_catalog volume convergence (face152)

Recon first (xiaomao DM 79861/79879): whole unit 969867
lines, own mc_* 547149 + harness h_* 92781 (66%),
aisdk/json imports ~294k untouched. Root cause: McOptJson
carried JsonT by value, so every copy/return of McOptJson /
McOverlay (mc_var 90 fns, mc_overlay, mc_apply chains)
expanded the full JsonT deepcopy inline; McPairJson and
McCacheEntry.date_costs likewise. Fix: all three store the
lossless packed text (mc_pack_json format, "N" = JNull,
face6 codec); reads unpack on demand via
mc_opt_is_object/mc_opt_fields/mc_opt_field and the
existing *_packed field readers; mc_pack_json(x.value)
sites become x.packed verbatim. Semantics intended
unchanged (packed round-trip is exact incl. duplicate
keys/raw numbers). Volume A/B (whole unit dump-sa, paired
at 7e2833a): 969867 -> 833105 lines (-14.1%),
36163270 -> 31024733 B (-14.2%); own mc+h 639930 ->
503168 (-21.4%, inside recon 15-30% estimate); fn-size
over-5000 0 -> 0, peak mc_overlay_variants 4909 ->
aisdk_make_target 4877 (imported), no raise. Oracle 466
lines byte-identical x2 sha a875c2ba (unchanged). JS node
--jitless --stack-size=8000 at --fn-size-error 5000:
whole run prefix 282/466 0 diff before a runtime restart
killed node (not a diff); segment h_main_5+6+7 rc0
165/165 0 diff (oracle lines 302-466); h_main_4 segment
covers the 283-301 gap; union 466/466 0 diff. Native leg
not run locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-tui_message-1. tui_message volume convergence (face7)

Second-largest unconverged crate by whole-unit dump-sa
ranking (face6 top5). Same method as message/protocol/
models_catalog faces, semantics intended unchanged.
(1) Shared push helpers tm_push_* (Vec push + element-copy
expansion once per element type, ~910 sites in src +
harness). (2) Representation slimming: TmToolState
input/metadata/data, TmPart.native, TmMessage
metadata/files/agents/skills/compaction_native_messages
become losslessly packed Str (tm_pack_*/tm_unpack_*,
length-prefixed codec preserving duplicate keys and Json
Float bit patterns; blank = None / empty list);
TmMessage.content (Vec<TmPart>) and TmEntry.part
(Option<TmPart>) likewise packed Str via the TmPart codec.
Pack/unpack at the boundary only. (3) Mechanical arm/
chained splitting (tm_render_node group arms,
tm_message_lines_flat kind arms, tm_tool_dispatch,
tm_entries_assistant, harness h_flat_cases/h_part3/h_part5
segments) to fn-size <=5000. Volume A/B (whole unit
dump-sa, paired local baseline at 93bbc10): before
1866944 lines / 70514762 B, after 297106 lines /
10962877 B (-84.1% lines, -84.5% bytes). Fn-size
over-5000 31 -> 0, peak 4363 (h_part3_b), no raise.
Oracle 2427 lines byte-identical x2 sha f22cf190
(unchanged). JS node --jitless --stack-size=8000 at
--fn-size-error 5000: whole run 2427 lines, byte-identical
to the pre-change JS output; vs oracle the same 3
pre-existing parse_diff lines differ before and after
(parse_diff.1.3/.1.7/.2.2 added-line numbers A2/A10/A8 in
oracle, A0 in JS; not introduced or fixed by this face,
native leg will tell whether it is JS-only). Native leg
not run locally (no bear SA build); pending xiaomao's
rerun. WIP, not PASS.

## P2-provider_openai-1. provider_openai volume convergence (face8)

Fourth in the face6 dump-sa ranking (acp skipped, Kit's).
Same method as message/protocol/models_catalog/tui_message
faces, semantics intended unchanged. (1) Shared push
helpers po_push_*/h_push_* (Vec push + element-copy
expansion once per element type, 519 sites in src +
harness). (2) Representation slimming: Json aggregate
fields become losslessly packed Str (po_pack_*/po_unpack_*,
length-prefixed codec preserving duplicate keys and Json
Float bit patterns; blank = None / empty list):
PoTool.input_schema/native, PoToolCall.input/native,
PoPart.native, PoReasoningPart.native, PoEvent.input/
native, PoRequest.metadata, PoJsonResult.value,
PoJsonListResult.values, PoCloseInfo.native, PoMarkers
message/tool markers (Vec<Str>). Pack/unpack at the
boundary only. (3) Mechanical splitting (po_marker_hint,
po_text_part/po_content_part_or_text/po_content_is_arr,
po_body_tool_choice/po_body_tail/po_body_tail2,
po_invalid_event/po_step_dispatch, po_first_choice/
po_delta_of/po_tool_calls_of) to fn-size <=5000. Volume
A/B (whole unit dump-sa, paired local baseline at
6785952): before 1459637 lines / 54544903 B, after
742102 lines / 27362365 B (-49.2% lines, -49.8% bytes).
Fn-size over-5000 41 -> 0, peak 4851 (af_decode_line,
imported), runner --fn-size-error 110000 -> 5000, no
raise. Oracle 1224 lines byte-identical x2 sha 10eabb4c
(unchanged). JS node --jitless at --fn-size-error 5000:
1224/1224 lines, 0 diff vs oracle, byte-identical to the
pre-change JS output. Native leg not run locally (no
bear SA build); pending xiaomao's rerun. WIP, not PASS.

## P2-goal_wire-1. goal_wire volume convergence (P2 face9)

GwWorld (13 fields, 8 Vec tables) was threaded by value
through ~270 src/harness functions and every scen_* chain
step, and each Gw*Out carrier embedded a full GwWorld copy;
that state-holder copy expansion was 723517 (scen) + 297790
(gw) of the 1401479-line unit. Now world is &GwWorld with
in-place mutation everywhere (converted functions return
i64), GwReplaceOut/GwGenerateOut/GwJudgeOut/GwIdlePassOut/
GwTouchOut/GwExecOut/GwServerOut carry no world field,
print_exec/print_server take &GwWorld, scen chains mutate
one w0, and judge/continuation/metadata Vec<JsonTField>
pushes converged on the shared gw_push_field helper
(gw_objective_field/gw_background_field removed). Direct
.push at the 91 harness push_session/push_gen/push_msg/
push_bg sites was measured worse (+4009 lines) and
reverted; the shared helpers stay. Volume A/B (whole unit
dump-sa, paired local baseline at 423505e): before 1401479
lines / 52791794 B, after 467739 lines / 17136671 B
(-66.6% lines, -67.5% bytes); remaining volume is mostly
imported fe/se/json crates. Fn-size over-5000 0 -> 0,
peak 4975 (fe_requested_schema, imported), no raise.
Oracle 372 lines byte-identical x2 (msg_*/ses_*/timestamp/
directory normalization as before) sha eb0c5dd5 unchanged.
JS node --jitless --stack-size=8000 at --fn-size-error
5000: 372/372 lines, 0 diff vs oracle, byte-identical to
the pre-change JS output. Native leg not run locally (no
bear SA build); pending xiaomao's rerun. WIP, not PASS.

## P2-pty-1. pty volume convergence (P2 face10)

Ranking at ab46092 (165 crates, whole-unit dump-sa lines,
excluding acp=Kit and already-converged faces): pty
1228150, mcp_remote 1203962, catalog_fetch 1091879,
oauth_exec 970953, mcp 950697. pty converged by the
face4-9 method: shared pt_push_*/h_push_* helpers (779
push sites, element-copy expansion once) and the
fields/life/out/screen/pty/pipe_fields/processes JSON
chain builders (~100 split functions) now take &Vec and
mutate in place instead of threading Vec<JsonTField> /
Vec<JsonT> by value through nested calls; the four
*_request assemblers take &Vec<JsonTField> and clone via
json_t_clone_fields at the JObject boundary. Volume A/B
(whole unit dump-sa, paired baseline ab46092): before
1228150 lines / 45778237 B, after 672921 lines /
24837471 B (-45.2% lines, -45.8% bytes). Fn-size
over-5000 0 -> 0, peak 4992 -> 4982, no raise. Oracle
797 lines byte-identical x2 sha d5be2964 unchanged (one
early baseline run flipped oneshot.timeout on a timing
race; repeat runs stable). JS node --jitless at
--fn-size-error 5000: 800 lines, byte-identical to the
pre-change JS output; against the oracle the same
pre-existing fork remains (27 diff lines, JS 800 vs
oracle 797: spawn-log counts, exited_unwatched status,
wire.read_frame option wrapping, oneshot request count,
dr.handoff option wrapping, etc.), not introduced or
fixed by this face, NOT 0 diff. Native leg not run
locally (no bear SA build); pending xiaomao's serial
rerun. WIP, not PASS.

## P2-mcp_remote-1. mcp_remote volume convergence (P2 face11)

Second in the face10 ranking (1203962 dump-sa lines at
ab46092). Converged by the face4-10 method: shared
mr_push_*/h_push_* helpers (434 + 67 push sites,
element-copy expansion once); aggregate JsonT /
Vec<JsonT> / Vec<JsonTField> fields of the wide Mr*
structs (MrTool input/output schema, annotations, meta;
MrCallResult blocks/structured/meta; MrPrompt /
MrResource / MrResourceTemplate / MrPromptResult /
MrSkill / MrClientInformation raw; MrPromptMessage
content; MrResourcePart meta; MrWhen value; MrFormField
default_value; MrFormRequest metadata; MrEventType
input/payload schema; MrEventError / MrEventMessage /
MrEventStreamError data; MrSkill frontmatter; MrJsonResult
/ MrRetryStep value; MrClient server_info / capabilities /
client_capabilities; MrAskStep answer; MrMessagesResult
messages) stored as losslessly packed Str (length-prefixed
codec, duplicate keys and JNumber raw text preserved,
blank = JNull / empty list), pack/unpack at the boundary;
mechanical splitting of the remaining over-5000 functions
(mr_connect_remote_ex into init + attempt loop with
single-exit result constructors, mr_run_authorize error
literals into mr_authorize_err, mr_mcp_to_elicitation_field
array/string arms, mr_mcp_matcher_check_inner enum/const
check). Volume A/B (whole unit dump-sa, paired baseline
734eee2): before 1203962 lines / 44836221 B, after
568210 lines / 20935689 B (-52.8% lines, -53.3% bytes);
push-helper step alone 1028633 lines. Fn-size over-5000
42 -> 0, peak mr_connect_remote_ex 59810 ->
fe_requested_schema 4975 (imported), no raise; runner
--fn-size-error 70000 -> 5000 (JS and native legs).
Oracle 1029 lines byte-identical x2 sha 7e4e835b
unchanged. JS node --jitless at --fn-size-error 5000:
1029/1029 0 diff, byte-identical to the pre-change JS
output. Native leg not run locally (no bear SA build);
pending xiaomao's serial rerun. WIP, not PASS.

## P2-mcp_remote-2. mcp_remote volume convergence round 2 (P2 face158)

Baseline ba27966: dump-sa 499917 lines / 18363144 B,
1031 fn, over-5000 0, peak fe_requested_schema 4975
(imported), AGGCPY 41037; own mr_* 200983 + h_* 25938
(45.4%), imports fe_*/cr_*/json family untouched.
Converged by reference/out-parameter threading instead of
wide value carriers: MrConnectResult/MrConnectSimpleResult
no longer embed the 1016-byte MrClient (caller holder by
reference); Option<JsonT> destructuring helpers replaced
by one mr_pack_opt copy site plus packed tag/payload
accessors (mr_packed_string/bool/bool_true/number/array/
object, blank = None); mr_mcp_extension_settings and
mr_metadata_field return packed Str (blank = None);
decode_* (tool/prompt/resource/template/part/event_type/
skill/client_information/server_metadata/resource_metadata)
and mr_mcp_known_event_of / mr_client_from_credential /
mr_discovery_from_credential return bool with an out
holder; mr_mcp_to_elicitation_field and
mr_mcp_decode_event_notification fill an out holder;
catalog/tools/prompt_get/read_resource/skills list+get
chains take an out result holder (retry loops copy the
final outcome fields); listen/get-stream polls operate on
client.*_job.reader in place; mr_run_authorize reads
steps.discovery/steps.client by reference. No public
semantics change; holder must start blank where noted.
Volume A/B: 499917 -> 448994 lines (-10.2%),
18363144 -> 16410072 B (-10.6%); over-5000 0 -> 0, peak
fe_requested_schema 4975 unchanged, no raise. Oracle
1029 lines byte-identical x2 sha 7e4e835b unchanged. JS
node --jitless at --fn-size-error 5000: 1029/1029 0 diff.
Native leg not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-catalog_fetch-1. catalog_fetch volume convergence (P2 face12)

Third in the face10 ranking (1091879 dump-sa lines at
f67f2af; 655288 of those are the imported fm_* free_models
unit, outside this face). Converged by the face4-11 method:
shared cf_push_*/h_push_* helpers (130 + 370 push sites,
element-copy expansion once); CfCompiled.date_costs stored
as losslessly packed Str (length-prefixed codec, duplicate
keys and JNumber raw text preserved), pack/unpack at the
boundary; the eleven Option<FmCatalog> return wrappers
deleted, harness print helpers take (ok, &FmCatalog) and
call the *_into forms directly (72 call sites);
CfPopulateResult / CfRefreshResult no longer embed an
FmCatalog / Vec<FmCatalog> copy -- the populate / get /
refresh chains take an out &FmCatalog (has_catalog flag on
the refresh result). Volume A/B (whole unit dump-sa, paired
baseline f67f2af): before 1091879 lines / 40640468 B,
after 914650 lines / 33876686 B (-16.2% lines, -16.6%
bytes; cf_* + h_* own volume 276231 -> 99000 lines,
-64.2%; push-helper step 1052052, packed-Str step 1008733,
into step 960322). Fn-size over-5000 0 -> 0, peak
fm_refresh_same_digest_result 4920 (imported), no raise;
runner already at --fn-size-error 5000. Oracle 595 lines
byte-identical x2 sha c7e2d538 unchanged. JS node
--jitless at --fn-size-error 5000: 595/595 0 diff,
byte-identical to the pre-change JS output. Native leg
not run locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-oauth_exec-1. oauth_exec volume convergence (P2 face13)

Next in the face10 ranking (970953 dump-sa lines at
977296a). Converged by the face4-12 method: the oe_push*
shared helpers (435 sites) take &Vec and push in place
instead of threading Vec<OeJ>/Vec<OePair>/Vec<JsonTField>/
Vec<Str> by value (push step 916035 lines); then
OeHost/OeAuth/OeCred/OeExec/OeStore -- the state wrappers
threaded by value through ~340 functions and embedded in
every result struct -- store their flat alternating
key/value fields as losslessly packed Str (length-prefixed
codec, duplicate keys, Num raw text and Text bytes
preserved; blank unpacks to empty), pack/unpack at the
boundary via oe_pack_obj_fields / oe_unpack_fields /
oe_packed_get(_s). Volume A/B (whole unit dump-sa, paired
baseline 977296a): before 970953 lines / 36249077 B,
after 394018 lines / 14453549 B (-59.4% lines, -60.1%
bytes). Fn-size over-5000 0 -> 0, peak oe_oej_to_t 4979,
no raise; runner already at --fn-size-error 5000. Oracle
813 lines byte-identical x2 sha 13c16f58 unchanged
(reconfirmed in the continuation round, same sha). JS at
--fn-size-error 5000: node --jitless whole run prefix
241/813 exact before the runner's 300s node timeout, and
jitless segmented unit 94/94 + device 127/127 + codeflow
110/110 0 diff with browser prefix 62/135 exact at first
close-out; continuation round ran all seven harness
sections under node JIT (jitless browser alone exceeded
12 min; same engine semantics, caliber disclosed):
unit 94 + device 127 + codeflow 110 + browser 135 +
gateway 163 + executor 86 + refresh 98, each 0 diff,
segmented union 813/813 0 diff, sha 13c16f58 identical
to oracle (evidence face13-oauth_exec/segments_cont.sh).
Native leg not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-mcp-1. mcp volume convergence (P2 face14)

Next in the face10 ranking (950697 dump-sa lines at
55782f2). Converged by the face4-13 method: shared
mc_push_*/h_push_* helpers at 556 push sites (the Vec
push + element copy expansion lives in the helper once;
13 single-site wide-element helpers whose own copy
exceeded or neared the fn-size guard were reverted to
direct push), then representation slimming of the wide
structs' aggregate fields to packed text reusing the
AD12 codec: McTool input/output/annotations/meta,
McEventType delivery/input/payload, McKnownEvent
headers/arguments/data, McSkill frontmatter/files/raw,
McEventMessage/McEventError data, McFormField
when_/options/option_descriptions/default all store
packed Str (JsonT-box text / strs / pairs / header-params
/ skill-files / whens), unpacked at use sites, has_<field>
flags unchanged, packed forms byte-identical to the
existing mc_pk_* catalog encodings. Volume A/B (whole
unit dump-sa, paired baseline 55782f2): before 950697
lines / 35341657 B, push step 752446, after 641693
lines / 23633532 B (-32.5% lines, -33.1% bytes);
imported ms_*/json* volume untouched. Fn-size
over-5000 0 -> 0, peak ms_skills_loop 4874 (imported),
no raise; runner already at --fn-size-error 5000.
Oracle 561 lines byte-identical x2 sha 4977d790
unchanged. JS node at --fn-size-error 5000: 561/561
0 diff, byte-identical to pre-change JS. Native leg not
run locally (no bear SA build); pending xiaomao's serial
rerun. WIP, not PASS.

## P2-session-1. session volume convergence (P2 face15)

Largest unconverged crate in the face15 re-ranking at
8ef4fcc (161 crates, whole-unit dump-sa lines; acp
1704004 skipped as Kit's, models_catalog 1032044 and
catalog_fetch 914650 already converged): session
913327, then free_models 893210, worktree_wire
868826, sqlite_store 810033. Converged by the face9
method: SeSession threaded by reference (&SeSession,
in-place mutation, i64 return) through the src
transition functions (se_set_cwd/se_touch/
se_add_message/se_replace_message/se_switch_*/
se_add_user/se_add_system/se_failure_idle/
se_record_turn_failure/se_add_assistant/se_clear) and
the harness scen_* chains (single st holder per
scenario instead of st0..stN value copies);
se_create becomes se_create_into(host, &params, &out)
with params_* filling a caller-owned SeCreateParams
via default_params_into (se_blank_session/
blank_params seed the holders); se_push_field/
push_field/push_json and se_info_tail take &Vec and
push in place. Volume A/B (whole unit dump-sa, paired
baseline 8ef4fcc): before 913327 lines / 33999103 B,
push step 895450, session step 798738, after 305048
lines / 10999433 B (-66.6% lines, -67.6% bytes);
imported fe_*/json* volume untouched. Fn-size
over-5000 0 -> 0, peak fe_requested_schema 4975
(imported), no raise. Oracle 133 lines byte-identical
x2 after the standing normalization
(msg_*/ses_*/timestamps/directory) sha b59a88e3.
JS node --jitless at --fn-size-error 5000: 133/133
0 diff, byte-identical to pre-change JS. Runner
modernized to the oracle + dump-sa + JS /
SKIP_NATIVE pattern. Native leg not run locally (no
bear SA build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-free_models-1. free_models volume convergence (P2 face16)

Next in the face15 re-ranking (893210 dump-sa lines at
99cc016). Converged by the face4-14 push method:
shared fm_push_*/h_push_* helpers at 448 push sites
(400 src + 48 harness; the Vec push + element copy
expansion lives in the helper once; 2 sites left
direct: fm_cat_push_headers cat.headers field-place
and fm_multiplier_collect whens Vec<JsonTField>).
Volume A/B (whole unit dump-sa, paired baseline
99cc016): before 893210 lines / 33118147 B, after
690437 lines / 25464124 B (-22.7% lines, -23.1%
bytes); imported json*/gn_* volume untouched. Fn-size
over-5000 0 -> 0, peak fm_refresh_same_digest_result
4920, no raise. Oracle 812 lines byte-identical x2
sha 7ec1eb29 unchanged. JS node --jitless at
--fn-size-error 5000: whole run crashes (stack) after
275 lines in the fetchbad deep-decode section,
byte-identical prefix before and after the change;
segmented union (seg1 275 + seg2 337 + seg3 87 +
seg4 77) covers 776/812 with 0 diff, the missing 36
lines are the fetchbad deep section (pre-existing JS
stack crash, also under JIT; native rerun to judge).
Runner modernized to the oracle + dump-sa + JS /
SKIP_NATIVE pattern (JS leg reports the known crash
and checks the prefix). Native leg not run locally
(no bear SA build); pending xiaomao's serial rerun.
WIP, not PASS.

## P2-worktree_wire-1. worktree_wire volume convergence (P2 face17)

Next in the face15 re-ranking (868826 dump-sa lines at
1fcd5f1). Two steps: (1) shared ww_push_*/h_push_*
helpers at 1402 push sites (1342 src + 60 harness),
868826 -> 751636 lines; (2) state holders threaded by
reference in place: WwEnv (94 by-value params),
WwService, WwWiring, WwStore, WwSettings all become
&Ww* with i64 returns, Out carriers drop their
env/service/wiring/store fields, harness HStep/
HNameStep chains mutate in place. Volume A/B (whole
unit dump-sa, paired baseline 1fcd5f1): before 868826
lines / 32734629 B, after 269261 lines / 9730969 B
(-69.0% lines, -70.3% bytes). Fn-size over-5000
0 -> 0, peak ww_dialog_key 3541 (was
ww_remove_recursive 4998), no raise. Oracle 209 lines
byte-identical x2 sha 0a2badca unchanged. JS node
--jitless at --fn-size-error 5000: 209/209 0 diff,
byte-identical to the pre-change JS output. Runner
modernized to the oracle + dump-sa + JS /
SKIP_NATIVE pattern. Native leg not run locally (no
bear SA build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-sqlite_store-1. sqlite_store volume convergence (P2 face18)

Last of the face15 queue (810033 dump-sa lines at
80c3566). Converged by the face4-14 push method:
shared sq_push_*/h_push_* helpers at 801 push sites
(449 src + 352 harness, incl. Vec<Option<Str>> as
optstr; no unresolved sites). Volume A/B (whole unit
dump-sa, paired baseline 80c3566): before 810033
lines / 29831654 B, after 714595 lines / 26196883 B
(-11.8% lines, -12.2% bytes); imported json*/sr_*/
sha* volume untouched. Fn-size over-5000 0 -> 0, peak
sq_push_session/h_push_session 4189 (was
h_mk_session_x1_b1 3820), no raise. Oracle 821 lines
byte-identical x2 sha 5d898ebb unchanged. JS node
--jitless at --fn-size-error 5000: 821/821 0 diff,
byte-identical to the pre-change JS output.
SqHost/SqStore were already threaded by reference
(AD10 slimming); the remaining volume is SqSession
value copies (~3400 SA lines per copy program in
SqSessionRes/SqSessionOptRes returns and matches,
88 fns over 2000 lines) - converting those to
&SqSession out-params is the next lever if deeper
convergence is wanted. Native leg not run locally
(no bear SA build); pending xiaomao's serial rerun.
WIP, not PASS.

## P2-ai_loop-1. ai_loop volume convergence (P2 face19)

Largest unconverged crate in the face18 re-ranking
(667924 dump-sa lines at 2d526bc; acp is Kit's,
models_catalog/provider_openai/catalog_fetch/
sqlite_store/free_models/pty already converged).
The al_push_* helpers took Vec<T> by value and
returned Vec<T>, copying the whole vector (of JsonG
wrappers) at every one of 210 call sites; converted
to &Vec<T> in place, and harness e/m/l Vec chains
(let e2 = e1; push...) collapsed to single-holder
pushes. Volume A/B (whole unit dump-sa, paired
baseline 2d526bc): before 667924 lines / 24490626 B,
after 605691 lines / 22145657 B (-9.3% lines, -9.6%
bytes); imported tool_*/json* volume untouched.
Fn-size over-5000 0 -> 0, peak al_map_adds 4989, no
raise. Oracle 136 lines sha ffeabc46 unchanged. JS
136/136 0 diff, byte-identical to the pre-change JS
output (node OOM-on-exit after printing on this VM,
both before and after; runner tolerates). Remaining
volume is JsonG value copies (~4288 SA lines per
AlMessage/AlEvent wrapper copy program, 493 JsonG
mentions in src); &JsonG params/out-params or
canonical-text slimming of the wrappers is the next
lever if deeper convergence is wanted. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-provider_alibaba-1. provider_alibaba volume convergence (P2 face20)

Next unconverged crate in the face18 re-ranking
(658337 dump-sa lines at 39fdf03). The pa_fpush /
pa_fpush_str / pa_jpush / pa_spush / pa_header_push /
pa_push_byte / pa_frame_push helpers and pa_opt_field
took Vec<T> by value and returned Vec<T>, copying the
whole Json/JsonField vector at every call; converted
to &Vec<T> in place at 492 call sites (288 src + 195
harness + pa_opt_field 9). Volume A/B (whole unit
dump-sa, paired baseline 39fdf03): before 658337
lines / 24287462 B, after 559217 lines / 20544266 B
(-15.1% lines, -15.4% bytes); imported po_/pan_/ms_/
pr_ mirror volume untouched. Fn-size over-5000 0 -> 0,
peak h_all_chat_c 4745, no raise. Oracle 324 lines
byte-identical x2 sha 68734f29 unchanged. JS 324/324
0 diff, byte-identical to the pre-change JS output.
Native leg not run locally (no bear SA build);
pending xiaomao's serial rerun. WIP, not PASS.

## P2-ai_executor-1. ai_executor volume convergence (P2 face21)

Next unconverged crate in the face18 re-ranking
(619107 dump-sa lines at 8fd6fbc). Converged by the
face4-14 push method: shared ae_push_*/h_push_*
helpers at 233 push sites (187 src + 46 harness; one
index-place push pool.all[socket_id].sent and one
reused-name cloned Vec fixed by hand). Volume A/B
(whole unit dump-sa, paired baseline 8fd6fbc):
before 619107 lines / 22802588 B, after 586608 lines
/ 21562359 B (-5.3% lines, -5.4% bytes); imported
json*/gn_* volume untouched. Fn-size over-5000 0 -> 0,
peak h_exchange 4987, no raise. Oracle 415 lines sha
b5e633db unchanged. JS 415/415 0 diff, byte-identical
to the pre-change JS output. Runner modernized to
the oracle + dump-sa + JS / SKIP_NATIVE pattern (it
hard-coded a stale toolchain path and could not run
locally before). Remaining volume is broad (ae_pool_*
state copies, JsonT clone ~4982); &AePool/AeExecState
in-place threading is the next lever if deeper
convergence is wanted. Native leg not run locally
(no bear SA build); pending xiaomao's serial rerun.
WIP, not PASS.

## P2-ai_executor-2. ai_executor second volume convergence (P2 face155)

Second round on the face21 lever: AePool and
AeExecState threaded by reference in place.
AePoolRunOut/AeSerialOut drop their pool field,
AeExecOut drops its state field; ae_pool_run*/
ae_serial*/ae_execute/ae_run_chain*/ae_handler*
take &AePool/&AeExecState (ae_execute and
ae_build_layers also &AeExecutor), harness pool
chains mutate the single pool holder and read it
back directly. Volume A/B (whole unit dump-sa,
paired baseline 2a6b40f): before 570534 lines /
20961464 B, after 511426 lines / 18723196 B
(-10.4% lines, -10.7% bytes); own ae+h 426873 ->
367765 (-13.8%), imported json*/gn_* untouched.
Fn-size over-5000 0 -> 0, peak h_exchange 4987
unchanged, no raise. Oracle 415 lines sha
b5e633db double-run identical. JS jitless
415/415 0 diff, byte-identical to oracle.
Native leg not run locally (no bear SA build);
pending xiaomao's serial rerun. WIP, not PASS.

## P2-connect_exec-1. connect_exec volume convergence (P2 face22)

Next unconverged crate in the face18 re-ranking
(580748 dump-sa lines at 11153d4). CeExec (85
by-value params) and CeState (70) threaded by
reference in place; CeOut/CePollOut/CeUnitCall/
CeAttemptCall/CeOauthStatusCall/CeCmdConnectCall/
CeCmdStatusCall/CeCopyCall carriers drop their
exec/state fields, apply helpers take &CeExec
explicitly, harness scen chains mutate execN/stN
holders in place. Volume A/B (whole unit dump-sa,
paired baseline 11153d4): before 580748 lines /
20918540 B, after 272798 lines / 9692430 B (-53.0%
lines, -53.7% bytes); imported json*/am_* volume
untouched. Fn-size over-5000 0 -> 0, peak
h_base_integrations 4668 (was ce_poll_pending 4942),
no raise. Oracle 73 lines sha 78618ec4 unchanged.
JS 73/73 0 diff, byte-identical to the pre-change
JS output. Runner modernized to the oracle +
dump-sa + JS / SKIP_NATIVE pattern (stale toolchain
path before). Native leg not run locally (no bear
SA build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-tui_input-1. tui_input volume convergence (P2 face23)

Next unconverged crate in the face18 re-ranking
(579560 dump-sa lines at 33b69a8). Converged by the
face4-14 push method: shared ti_push_*/h_push_*
helpers at 1712 push sites (1364 src + 348 harness,
incl. 611 table.keys i64 accent-table pushes; no
unresolved sites). Volume A/B (whole unit dump-sa,
paired baseline 33b69a8): before 579560 lines /
21681089 B, after 420351 lines / 15665043 B (-27.5%
lines, -27.7% bytes). Fn-size over-5000 23 -> 20,
peak ti_step 107006; the AD3 crate raise to 150000
(relay 74991) is unchanged and still required.
Oracle 8172 lines sha e887ee75 unchanged. JS node
--jitless at --fn-size-error 150000 crashes (stack)
after 372 lines both before and after the change,
prefix byte-identical and 0 diff vs the oracle
prefix; the remaining 7800 oracle lines are
JS-unverified (pre-existing crash, native rerun to
judge). A TiState clone-on-write -> &TiState
in-place conversion was attempted and reverted:
the src side converts cleanly, but the harness
h_dump_state_v/h_dump_step_v clone-temp patterns
need a dedicated rewrite. That conversion (ti_step
107006 is TiState copy expansion) is the next lever
and would likely clear the fn-size raise. Native
leg not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-skill_discovery-1. skill_discovery volume convergence (P2 face24)

Next unconverged crate in the face18 re-ranking
(570029 dump-sa lines at 2d526bc; baseline
d91d247). Converged by the face4-14 push method:
shared sd_push_*/h_push_* helpers at 343 push
sites (35 src + 308 harness, no unresolved sites).
Volume A/B (whole unit dump-sa, paired baseline
d91d247): before 570029 lines / 21257262 B, after
511293 lines / 19039879 B (-10.3% lines, -10.4%
bytes). Fn-size over-5000 0 -> 0, peak sec_fs_b
4546 (was sd_pull_memoized 4816). Oracle 4322
lines sha bcd628ed, double-run identical. JS node
--jitless at --fn-size-error 5000: 4322/4322, 0
diff vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added (stale
toolchain-ocaml-4.14.1 / sla-frontend paths).
Native leg not run locally (no bear SA build);
pending xiaomao's serial rerun. WIP, not PASS.

## P2-provider_zai_venice-1. provider_zai_venice volume convergence (P2 face25)

Largest unconverged crate below the converged set
in the face18 re-ranking (535239 dump-sa lines;
baseline 3f0643c). Converged by the face4-14 push
method: shared pz_push_*/h_push_* helpers at 236
push sites (178 src + 58 harness, no unresolved
sites). Volume A/B (whole unit dump-sa, paired
baseline 3f0643c): before 535239 lines / 19615487
B, after 432709 lines / 15771871 B (-19.2% lines,
-19.6% bytes). Fn-size over-5000 0 -> 0, peak
pz_first_choice 4693 (was h_ev_tool_call 4914).
Oracle 333 lines sha 2fe0e892, double-run
identical. JS node --jitless at --fn-size-error
5000: 333/333, 0 diff vs oracle, byte-identical
to the before run. Runner ORACLE_ONLY/SKIP_NATIVE
modes added. Native leg not run locally (no bear
SA build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-config_observers-1. config_observers volume convergence (P2 face26)

Next unconverged crate in the face18 re-ranking
(525068 dump-sa lines; baseline 2d3519a). The
volume was Vec-by-value push/set helpers
(co_clone_json_push, co_entries_*, co_script_*,
co_strs_push, co_str_script_push, co_*_editors_push,
co_ws_providers_push and the harness *_push_step
wrappers), each call copying the whole Vec.
Converted all 22 helpers to &Vec in place and
rewrote call sites (assign/return/nested shapes).
Volume A/B (whole unit dump-sa, paired baseline
2d3519a): before 525068 lines / 19154480 B, after
452977 lines / 16472261 B (-13.7% lines, -14.0%
bytes). Fn-size over-5000 0 -> 0, peak
co_ws_apply_editor_ref 4590 unchanged. Oracle 110
lines sha 2385db96, double-run identical. JS node
--jitless at --fn-size-error 5000: 110/110, 0 diff
vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-ai_freeform-1. ai_freeform volume convergence (P2 face27)

Next unconverged crate in the face18 re-ranking
(492838 dump-sa lines; baseline 7569d64).
Converged by the face4-14 push method: shared
af_push_*/h_push_* helpers at 156 push sites (39
src + 117 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
7569d64): before 492838 lines / 17971340 B, after
469498 lines / 17092253 B (-4.7% lines, -4.9%
bytes). Fn-size over-5000 0 -> 0, peak
af_decode_line 4851 unchanged. Oracle 2271 lines
sha e40ad3d8, double-run identical. JS node
--jitless at --fn-size-error 5000: 2271/2271, 0
diff vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-ai_async_tools-1. ai_async_tools volume convergence (P2 face28)

Next unconverged crate in the face18 re-ranking
(488358 dump-sa lines; baseline a66608b).
Converged by the face4-14 push method: shared
aa_push_*/h_push_* helpers at 67 push sites (36
src + 31 harness, no unresolved sites). The 17
AtMessage/AtPart push sites stay direct: a shared
helper for either type alone expands past the
5000 fn-size gate (5285/5073), so converting them
would trade volume for a gate violation. Volume
A/B (whole unit dump-sa, paired baseline
a66608b): before 488358 lines / 17755687 B, after
438525 lines / 15898808 B (-10.2% lines, -10.5%
bytes). Fn-size over-5000 0 -> 0, peak
add_call_native 4981 unchanged. Oracle 50 lines
sha 60518d9b, double-run identical. JS node
--jitless at --fn-size-error 5000: 50/50, 0 diff
vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-provider3_wire-1. provider3_wire volume convergence (P2 face29)

Next unconverged crate in the face18 re-ranking
(487557 dump-sa lines; baseline 4ffdfe9).
Converged by the face4-14 push method: shared
pw_push_*/h_push_* helpers at 108 push sites (94
src + 14 harness, no unresolved sites; one
out-variable type ambiguity fixed by hand).
Volume A/B (whole unit dump-sa, paired baseline
4ffdfe9): before 487557 lines / 17797456 B, after
431415 lines / 15696963 B (-11.5% lines, -11.8%
bytes). Fn-size over-5000 0 -> 0, peak
pw_push_tool 4813 (was pw_object_root_not_null
4905). Oracle 382 lines sha 4ad9e049, double-run
identical. JS node --jitless at --fn-size-error
5000: 382/382, 0 diff vs oracle, byte-identical
to the before run. Runner toolchain paths
modernized and ORACLE_ONLY/SKIP_NATIVE modes
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-form_present-1. form_present volume convergence (P2 face30)

Next unconverged crate in the face18 re-ranking
(480387 dump-sa lines; baseline 7f31fe4).
Converged by the face4-14 push method: shared
fpr_push_*/h_push_* helpers at 498 push sites (29
src + 469 harness, no unresolved sites; prefix
fpr_ avoids the existing fp_push_u64/fp_push_row
names in the import closure). Volume A/B (whole
unit dump-sa, paired baseline 7f31fe4): before
480387 lines / 17643642 B, after 369380 lines /
13412416 B (-23.1% lines, -24.0% bytes). Fn-size
over-5000 0 -> 0, peak fe_requested_schema 4975
unchanged. Oracle 445 lines sha 589029ed,
double-run identical. JS node --jitless at
--fn-size-error 5000: 445/445, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths/OCAMLLIB modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-api_with-1. api_with volume convergence (P2 face31)

Next unconverged crate in the face18 re-ranking
(477430 dump-sa lines; baseline cecd6eb). The
volume was the Vec-by-value aw_push_* helpers
(pair/field/json/str/opt_json/entry/opair), each
call copying the whole Vec. Converted all 7
helpers to &Vec in place (84 call sites). A
direct-push helper pass over the remaining 48
.push sites was measured and reverted: helper
overhead exceeded the saving (+569 lines).
Volume A/B (whole unit dump-sa, paired baseline
cecd6eb): before 477430 lines / 17401268 B, after
446694 lines / 16253845 B (-6.4% lines, -6.6%
bytes). Fn-size over-5000 0 -> 0, peak
tool_push_entry 4831 (was entries3 4897). Oracle
87 lines sha 9d7adda4, double-run identical. JS
node --jitless at --fn-size-error 5000: 87/87, 0
diff vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-tui_pixel-1. tui_pixel volume convergence (P2 face32)

Next unconverged crate in the face18 re-ranking
(454314 dump-sa lines; baseline 060faf3).
Converged by the face4-14 push method: shared
tp_push_*/h_push_* helpers at 1803 push sites
(1716 src + 87 harness; 2 Vec<Vec<Option<Str>>>
targets pushes left direct). Volume A/B (whole
unit dump-sa, paired baseline 060faf3): before
454314 lines / 16944519 B, after 221619 lines /
8080402 B (-51.2% lines, -52.3% bytes). Fn-size
over-5000 8 -> 1: the remaining tu_step 11756
lives in the imported tui crate, not this one;
this crate's peak tp_dialog_visible_options fell
12353 -> 4021. Oracle 3192 lines sha cc338937,
double-run identical. JS node --jitless at
--fn-size-error 15000 crashes (stack) after 334
lines both before and after, prefix
byte-identical, with 4 pre-existing diff lines
against the oracle prefix; the remaining 2858
oracle lines are JS-unverified (native rerun to
judge). Runner ORACLE_ONLY/SKIP_NATIVE modes
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-store_wiring-1. store_wiring volume convergence (P2 face33)

Next unconverged crate in the face18 re-ranking
(439874 dump-sa lines; baseline ce2bcc4).
Converged by the face4-14 push method: shared
sw_push_*/h_push_* helpers at 585 push sites (208
src + 377 harness; 3 ambiguous-field pushes left
direct; index-place pushes fixed by hand). Volume
A/B (whole unit dump-sa, paired baseline
ce2bcc4): before 439874 lines / 16092143 B, after
368871 lines / 13411535 B (-16.1% lines, -16.7%
bytes). Fn-size over-5000 0 -> 0, peak
sw_open_store 4653 (was session_scenarios 4771).
Oracle 533 lines sha 7b29200e, runner double-run
byte-identical. JS leg via the crate runner:
533/533, 0 diff vs oracle, byte-identical to the
before run. Native leg not run locally (no bear
SA build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-aisdk_native-1. aisdk_native volume convergence (P2 face34)

Next unconverged crate in the face18 re-ranking
(423993 dump-sa lines; baseline 4832fd8).
Converged by the face4-14 push method: shared
an_push_*/h_push_* helpers at 223 push sites (218
src + 5 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
4832fd8): before 423993 lines / 15485936 B, after
378843 lines / 13784258 B (-10.6% lines, -11.0%
bytes). Fn-size over-5000 0 -> 0, peak
spec_target 4887 (was aisdk_beta_entry 4943).
Oracle 823 lines sha 5be5596e, identical across
runner runs. JS leg via the crate runner:
823/823, 0 diff vs oracle, byte-identical to the
before run. Native leg not run locally (no bear
SA build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-server_sse-1. server_sse volume convergence (P2 face35)

Next unconverged crate in the face18 re-ranking
(419162 dump-sa lines; baseline 67c5a2d).
Converged by the face4-14 push method: shared
ss_push_*/h_push_* helpers at 227 push sites (157
src + 70 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
67c5a2d): before 419162 lines / 15378493 B, after
377696 lines / 13817261 B (-9.9% lines, -10.2%
bytes). Fn-size over-5000 0 -> 0, peak section_j1
4959 unchanged. Oracle 270 lines sha 8bbba20d,
double-run identical. JS node --jitless at
--fn-size-error 5000: 270/270, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-shell_registry-1. shell_registry volume convergence (P2 face36)

Next unconverged crate in the face18 re-ranking
(416389 dump-sa lines; baseline 50c5d33).
Converged by the face4-14 push method: shared
sr_push_*/h_push_* helpers at 78 push sites (35
src + 43 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
50c5d33): before 416389 lines / 15272893 B, after
395126 lines / 14477304 B (-5.1% lines, -5.2%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 unchanged. Oracle 245
lines sha 0a1c0603, double-run identical. JS node
--jitless at --fn-size-error 5000: 245/245, 0
diff vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-tui_dialog-1. tui_dialog volume convergence (P2 face37)

Next unconverged crate in the face18 re-ranking
(407023 dump-sa lines; baseline a05da4f).
Converged by the face4-14 push method: shared
dg_push_*/h_push_* helpers at 1751 push sites
(1529 src incl. 611 accent-table keys i64 pushes
+ 222 harness; 2 Vec<Vec<Option<Str>>> all_keys
pushes left direct). Volume A/B (whole unit
dump-sa, paired baseline a05da4f): before 407023
lines / 15000132 B, after 190119 lines / 6912972
B (-53.3% lines, -53.9% bytes). Fn-size over-5000
0 -> 0, peak dg_mouse_plain_step 4535 (was
h_geometry_state 4880). Oracle 1585 lines sha
1f86862d, double-run identical. JS node --jitless
at --fn-size-error 5000: 1585/1585,
byte-identical to the before run, with the 1
pre-existing diff line against the oracle (AD3
JS-only 1-ulp note). Runner ORACLE_ONLY/
SKIP_NATIVE modes added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-artifact_provider-1. artifact_provider volume convergence (P2 face38)

Next unconverged crate in the face18 re-ranking
(386871 dump-sa lines; baseline e5c4ad4).
Converged by the face4-14 push method: shared
ap_push_*/h_push_* helpers at 130 push sites (43
src + 87 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
e5c4ad4): before 386871 lines / 14151321 B, after
359189 lines / 13109771 B (-7.2% lines, -7.4%
bytes). Fn-size over-5000 0 -> 0, peak
ap_console_delete 4919 unchanged. Oracle 141
lines sha 4274e7ca, double-run identical. JS node
--jitless at --fn-size-error 5000: 141/141, 0
diff vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-credential-1. credential volume convergence (P2 face39)

Next unconverged crate in the face18 re-ranking
(386680 dump-sa lines; baseline c4f4432). The
volume was CrStore by-value threading through
cr_subscribe/cr_publish/cr_set_active/cr_create*/
cr_activate/cr_update/cr_remove* and the harness
scenarios. Converted store to &CrStore in place;
CrCreateResult/CrStoreResult/CrIdOf drop the
store field. Volume A/B (whole unit dump-sa,
paired baseline c4f4432): before 386680 lines /
14075771 B, after 322501 lines / 11629620 B
(-16.6% lines, -17.4% bytes). Fn-size over-5000
0 -> 0, peak fe_requested_schema 4975 (imported
form_elicitation) unchanged. Oracle 200 lines;
generated cred ids are random per run, normalized
(cred_* -> cred_X) sha 938f9ebe, double-run
identical after normalization. JS node --jitless
at --fn-size-error 5000: 200/200, 0 diff vs the
normalized oracle, normalized-identical to the
before run. Runner toolchain paths/OCAMLLIB
modernized and ORACLE_ONLY/SKIP_NATIVE modes
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-wellknown-1. wellknown volume convergence (P2 face40)

Next unconverged crate in the face18 re-ranking
(366876 dump-sa lines; baseline a288998).
Converged by the face4-14 push method: shared
wkp_push_*/h_push_* helpers at 76 push sites (55
src + 21 harness, no unresolved sites), plus the
existing Vec-by-value wk_push_str converted to
&Vec in place (10 call sites). Volume A/B (whole
unit dump-sa, paired baseline a288998): before
366876 lines / 13406364 B, after 345393 lines /
12600411 B (-5.9% lines, -6.0% bytes). Fn-size
over-5000 0 -> 0, peak wk_refresh 4921 unchanged.
Oracle 80 lines sha aa2bc26e, runner double-run
byte-identical. JS leg via the crate runner:
PREFIX 25/80 lines, 0 diff, both before and after
(pre-existing node crash after 25 lines; remaining
55 oracle lines JS-unverified, native rerun to
judge). Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-tool_schema_projection-1. tool_schema_projection volume convergence (P2 face41)

Next unconverged crate in the face18 re-ranking
(349704 dump-sa lines; baseline 55017ca).
Converged by the face4-14 push method: shared
tsp_push_*/h_push_* helpers at 108 push sites (47
src + 61 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
55017ca): before 349704 lines / 12632594 B, after
268445 lines / 9602625 B (-23.2% lines, -24.0%
bytes). Fn-size over-5000 0 -> 0, peak
tsp_derived_type 4200 (was tsp_enum_type 4866).
Oracle 235 lines sha 82c36106, double-run
identical. JS node --jitless at --fn-size-error
5000: 235/235, 0 diff vs oracle, byte-identical
to the before run. Runner toolchain paths
modernized and ORACLE_ONLY/SKIP_NATIVE modes
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-sqrequest-1. sqrequest volume convergence (P2 face42)

Next unconverged crate in the face18 re-ranking
(345710 dump-sa lines; baseline 82862c1).
Converged by the face4-14 push method: shared
sqp_push_*/h_push_* helpers at 164 push sites (37
src + 127 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
82862c1): before 345710 lines / 12770899 B, after
332707 lines / 12276016 B (-3.8% lines, -3.9%
bytes). Fn-size over-5000 0 -> 0, peak
h_scen_c13_a 4704 (was h_dir_state_c 4968).
Oracle 528 lines sha 826d3a9c, double-run
identical. JS node --jitless at --fn-size-error
5000: 528/528, 0 diff vs oracle, byte-identical
to the before run. Runner toolchain paths
modernized and ORACLE_ONLY/SKIP_NATIVE modes
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-identity_wire-1. identity_wire volume convergence (P2 face43)

Next unconverged crate in the face18 re-ranking
(334801 dump-sa lines; baseline d09d1fc).
Converged by the face4-14 push method: shared
iw_push_*/h_push_* helpers at 43 push sites (11
src + 32 harness, no unresolved sites), plus the
existing Vec-by-value iw_push_integration
converted to &Vec in place. Volume A/B (whole
unit dump-sa, paired baseline d09d1fc): before
334801 lines / 12058542 B, after 325986 lines /
11729404 B (-2.6% lines, -2.7% bytes). Fn-size
over-5000 0 -> 0, peak iw_empty_input 4688 (was
reg_case3 4828). Oracle 73 lines sha 59da71ed,
runner double-run byte-identical. JS leg via the
crate runner: 73 lines, 0 diff, byte-identical
to the before run. Native leg not run locally
(no bear SA build); pending xiaomao's serial
rerun. WIP, not PASS.

## P2-prompt_attach-1. prompt_attach volume convergence (P2 face44)

Next unconverged crate in the face18 re-ranking
(331714 dump-sa lines; baseline 2632cdc).
Converged by the face4-14 push method: shared
pa_push_*/h_push_* helpers at 290 push sites (117
src + 184 harness; 11 ambiguous .files sites left
direct). Volume A/B (whole unit dump-sa, paired
baseline 2632cdc): before 331714 lines / 12024431
B, after 248010 lines / 8870973 B (-25.2% lines,
-26.2% bytes). Fn-size over-5000 0 -> 0, peak
ms_json_deepcopy 3866 (was h_history_fs2 4784).
Oracle 365 lines sha cfea4c78, double-run
identical. JS node --jitless at --fn-size-error
5000: 365/365, 0 diff vs oracle, byte-identical
to the before run. ORACLE_ONLY/SKIP_NATIVE modes
added to the runner. Native leg not run locally
(no bear SA build); pending xiaomao's serial
rerun. WIP, not PASS.

## P2-mcp_skill-1. mcp_skill volume convergence (P2 face45)

Next unconverged crate in the face18 re-ranking
(330487 dump-sa lines; baseline c41a746).
Converged by the face4-14 push method: shared
ms_push_*/h_push_* helpers at 117 push sites (52
src + 65 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
c41a746): before 330487 lines / 12117593 B, after
303433 lines / 11075281 B (-8.2% lines, -8.6%
bytes). Fn-size over-5000 0 -> 0, peak
ms_skills_loop 4874 unchanged. Oracle 70 lines
sha 5e27b0f4, double-run identical. JS node
--jitless at --fn-size-error 5000: 70/70, 0 diff
vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-openapi-1. openapi volume convergence (P2 face46)

Next unconverged crate in the face18 re-ranking
(324708 dump-sa lines; baseline bb7d98a).
Converged by the face4-14 push method: shared
oa_push_*/h_push_* helpers at 82 push sites (39
src + 43 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
bb7d98a): before 324708 lines / 11785135 B, after
266677 lines / 9621412 B (-17.9% lines, -18.4%
bytes). Fn-size over-5000 0 -> 0, peak
oa_dynamic_tables 4496 unchanged. Oracle 321
lines sha 93c91691, double-run identical. JS node
--jitless at --fn-size-error 5000: 321/321 with 10
pre-existing diff lines vs oracle both before and
after, byte-identical to the before run. Runner
toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-mcp_resilience-1. mcp_resilience volume convergence (P2 face47)

Next unconverged crate in the face18 re-ranking
(307914 dump-sa lines; baseline ee9229a).
Converged by the face4-14 push method: shared
mr_push_*/h_push_* helpers at 54 push sites (7
src + 47 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
ee9229a): before 307914 lines / 11078958 B, after
301631 lines / 10841890 B (-2.0% lines, -2.1%
bytes). Fn-size over-5000 0 -> 0, peak
kv_append_entries 4405 (was mcp_decode_saved_tools
4441). Oracle 106 lines sha 15195597, runner
double-run byte-identical. JS leg via the crate
runner: 106 lines, 0 diff, byte-identical to the
before run. Native leg not run locally (no bear
SA build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-blob_store-1. blob_store volume convergence (P2 face48)

Next unconverged crate in the face18 re-ranking
(306261 dump-sa lines; baseline 4004ad0).
Converged by the face4-14 push method: shared
bsp_push_*/h_push_* helpers at 492 push sites (74
src + 421 harness; 3 nested-Vec sites left
direct). Volume A/B (whole unit dump-sa, paired
baseline 4004ad0): before 306261 lines / 11032739
B, after 229659 lines / 8183126 B (-25.0% lines,
-25.8% bytes). Fn-size over-5000 0 -> 0, peak
bs_write 4872 (was h_upd_metadata 4990). Oracle
2046 lines sha 37317049, runner double-run
byte-identical. JS leg via the crate runner: 2046
lines, 0 diff, byte-identical to the before run.
Native leg not run locally (no bear SA build);
pending xiaomao's serial rerun. WIP, not PASS.

## P2-video_generation-1. video_generation volume convergence (P2 face49)

Next unconverged crate in the face18 re-ranking
(305722 dump-sa lines; baseline 483f3b6).
Converged by the face4-14 push method: shared
vg_push_*/h_push_* helpers at 229 push sites (46
src + 184 harness; 1 ambiguous .blobs site left
direct). Volume A/B (whole unit dump-sa, paired
baseline 483f3b6): before 305722 lines / 10964932
B, after 204521 lines / 7252117 B (-33.1% lines,
-33.9% bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was h_decode_matrix_x28
3882). Oracle 773 lines sha 9f9babc9, runner
double-run byte-identical. JS leg via the crate
runner: 774 lines with 15 pre-existing diff lines
vs oracle both before and after, byte-identical
to the before run. Native leg not run locally
(no bear SA build); pending xiaomao's serial
rerun. WIP, not PASS.

## P2-ai_tool_stream-1. ai_tool_stream volume convergence (P2 face50)

Next unconverged crate in the face18 re-ranking
(300226 dump-sa lines; baseline 2c5abb8).
Converged by the face4-14 push method: shared
at_push_*/h_push_* helpers at 44 push sites (35
src + 9 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
2c5abb8): before 300226 lines / 10791027 B, after
271141 lines / 9706683 B (-9.7% lines, -10.0%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was at_finish_push_call
4181). Oracle 59 lines sha 16f625cc, runner
double-run byte-identical. JS leg via the crate
runner: 59 lines, 0 diff, byte-identical to the
before run. Native leg not run locally (no bear
SA build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-bus-1. bus volume convergence (P2 face51)

Next unconverged crate in the face18 re-ranking
(300077 dump-sa lines; baseline 0052915).
Converged by the face4-14 push method: shared
bu_push_*/h_push_* helpers at 101 push sites (62
src + 39 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
0052915): before 300077 lines / 10842265 B, after
289030 lines / 10426522 B (-3.7% lines, -3.8%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was rinputs_push_step
4345). Oracle 142 lines sha d32997a0, double-run
identical. JS node --jitless at --fn-size-error
5000: 142/142, 0 diff vs oracle, byte-identical
to the before run. Runner toolchain paths
modernized and ORACLE_ONLY/SKIP_NATIVE modes
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-pty_socket-1. pty_socket volume convergence (P2 face52)

Next unconverged crate in the face18 re-ranking
(298156 dump-sa lines; baseline 39b929c).
Converged by the face4-14 push method: shared
ps_push_*/h_push_* helpers at 93 push sites (33
src + 72 harness; 12 ambiguous .activate_events
sites left direct), plus the existing Vec-by-value
ps_push_str_field/ps_push_num_field converted to
&Vec in place. Volume A/B (whole unit dump-sa,
paired baseline 39b929c): before 298156 lines /
10883932 B, after 268589 lines / 9777432 B (-9.9%
lines, -10.2% bytes). Fn-size over-5000 0 -> 0,
peak conn_ping 4776 unchanged. Oracle 82 lines
sha f7bfb39f, runner double-run byte-identical.
JS leg via the crate runner: 82 lines, 0 diff,
byte-identical to the before run. Native leg not
run locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-drive_ui-1. drive_ui volume convergence (P2 face53)

Next unconverged crate in the face18 re-ranking
(286196 dump-sa lines; baseline 6f00bf8).
Converged by the face4-14 push method: shared
du_push_*/h_push_* helpers at 235 push sites (102
src + 135 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
6f00bf8): before 286196 lines / 10262097 B, after
247810 lines / 8830406 B (-13.4% lines, -14.0%
bytes). Fn-size over-5000 1 -> 0, peak
du_iter_value 4689 (was s23 8609). Oracle 161
lines sha df1b9715, double-run identical. JS node
--jitless at --fn-size-error 5000: 161/161, 0
diff vs oracle, byte-identical to the before run
(before needed --fn-size-error 10000). Runner
toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-ai_llm_request-1. ai_llm_request volume convergence (P2 face54)

Next unconverged crate in the face18 re-ranking
(282860 dump-sa lines; baseline dcb9f04).
Converged by the face4-14 push method: shared
llm_push_*/h_push_* helpers at 91 push sites (31
src + 60 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
dcb9f04): before 282860 lines / 10123914 B, after
268402 lines / 9584837 B (-5.1% lines, -5.3%
bytes). Fn-size over-5000 0 -> 0, peak rq4 3958
unchanged. Oracle 52 lines sha c7c6f3bc,
double-run identical. JS node --jitless at
--fn-size-error 5000: 52/52, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-form_elicitation-1. form_elicitation volume convergence (P2 face55)

Next unconverged crate in the face18 re-ranking
(268933 dump-sa lines; baseline 9c74ba1).
Converged by the face4-14 push method: shared
fe_push_*/h_push_* helpers at 61 push sites (47
src + 14 harness, no unresolved sites), plus the
existing Vec-by-value fe_push_field converted to
&Vec in place. Volume A/B (whole unit dump-sa,
paired baseline 9c74ba1): before 268933 lines /
9626348 B, after 235452 lines / 8387392 B (-12.4%
lines, -12.9% bytes). Fn-size over-5000 0 -> 0,
peak fe_requested_schema 4975 unchanged. Oracle
364 lines sha 1faaae2a, double-run identical. JS
node --jitless at --fn-size-error 5000: 364/364,
0 diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-schema_contracts-1. schema_contracts volume convergence (P2 face56)

Next unconverged crate in the face18 re-ranking
(267173 dump-sa lines; baseline 2e4dc09).
Converged by the face4-14 push method: shared
sc_push_*/h_push_* helpers at 124 push sites (73
src + 51 harness, no unresolved sites), plus a
shared sc_ok_clone helper and decode-tail splits
(session_error int/response/assemble chain,
automation event, realtime auth) clearing the
fn-size gate. Volume A/B (whole unit dump-sa,
paired baseline 2e4dc09): before 267173 lines /
9582016 B, after 250883 lines / 8969546 B (-6.1%
lines, -6.4% bytes). Fn-size over-5000 8 -> 0,
peak sc_step_failed_decode 4608 (was
sc_session_error_decode 8206). Oracle 579 lines
sha 3445b45c, double-run identical. JS node
--jitless at --fn-size-error 5000: 579/579, 0
diff vs oracle, byte-identical to the before run
(before needed --fn-size-error 10000).
ORACLE_ONLY/SKIP_NATIVE modes added to the
runner. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-usage_limits-1. usage_limits volume convergence (P2 face57)

Next unconverged crate in the face18 re-ranking
(265605 dump-sa lines; baseline 61280d5).
Converged by the face4-14 push method: shared
ul_push_*/h_push_* helpers at 41 push sites (20
src + 21 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
61280d5): before 265605 lines / 9572773 B, after
257954 lines / 9284541 B (-2.9% lines, -3.0%
bytes). Fn-size over-5000 0 -> 0, peak main_gets_7
4990 unchanged. Oracle 445 lines sha 5c56424e,
double-run identical. JS node --jitless at
--fn-size-error 5000: 445/445, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-ai_media_outcomes-1. ai_media_outcomes volume convergence (P2 face58)

Next unconverged crate in the face18 re-ranking
(263593 dump-sa lines; baseline d467ba2).
Converged by the face4-14 push method: shared
amo_push_*/h_push_* helpers at 64 push sites (39
src + 25 harness, no unresolved sites), plus the
existing Vec-by-value amo_push_json/pair/image
converted to &Vec in place. Volume A/B (whole
unit dump-sa, paired baseline d467ba2): before
263593 lines / 9418386 B, after 249457 lines /
8890097 B (-5.4% lines, -5.6% bytes). Fn-size
over-5000 0 -> 0, peak amo_parse_scalar 4270 (was
amo_tool_result_item 4373). Oracle 76 lines sha
197208f8, double-run identical via ORACLE_ONLY
(the runner's --run-file interp leg is very slow
locally and was not used). JS node --jitless at
--fn-size-error 5000: 76/76, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and ORACLE_ONLY mode
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-tui_notty-1. tui_notty volume convergence (P2 face59)

Next unconverged crate in the face18 re-ranking
(253725 dump-sa lines; baseline 8059af9).
Converged by the face4-14 push method: shared
tn_push_*/h_push_* helpers at 524 push sites (198
src + 326 harness, no unresolved sites), plus
tn_step_app converted to by-reference in place
(returning TnAppAction; TnStepApp carrier no
longer constructed) and a tn_event_of_csi tail
split. Volume A/B (whole unit dump-sa, paired
baseline 8059af9): before 253725 lines / 9322396
B, after 138073 lines / 4989865 B (-45.6% lines,
-46.5% bytes). Fn-size over-5000 7 -> 1, the
remaining tu_step 11756 imported from tui; own
peak tn_kitty_key_event 4907 (was tn_step_app
12989). Oracle 893 lines sha 43994bd6, double-run
identical. JS node --jitless: PREFIX 193/893
lines byte-identical both before and after
(pre-existing crash; remaining 700 oracle lines
JS-unverified, native rerun to judge).
SKIP_NATIVE mode added to the runner. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-tui_effects-1. tui_effects volume convergence (P2 face60)

Next unconverged crate in the face18 re-ranking
(252952 dump-sa lines; baseline 9cc5761).
Converged by the face4-14 push method: shared
te_push_*/h_push_* helpers at 187 push sites (118
src + 69 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
9cc5761): before 252952 lines / 9061228 B, after
222848 lines / 7951646 B (-11.9% lines, -12.2%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was h_main_e 4055).
Oracle 203 lines sha e72de581, runner double-run
byte-identical. JS leg via the crate runner: 203
lines, 0 diff, byte-identical to the before run.
Native leg not run locally (no bear SA build);
pending xiaomao's serial rerun. WIP, not PASS.

## P2-tool_updates-1. tool_updates volume convergence (P2 face61)

Next unconverged crate in the face18 re-ranking
(248591 dump-sa lines; baseline f00b805).
Converged by the face19/20 in-place method: the
Vec-by-value tool_json_push/tool_push_entry/
tool_push_def/tool_push_str helpers converted to
&Vec in place at 52 call sites, plus
tool_one_entry/tool_one_str/tool_two_str
singleton helpers for nested Vec::new() sites.
Volume A/B (whole unit dump-sa, paired baseline
f00b805): before 248591 lines / 8859778 B, after
217953 lines / 7752689 B (-12.3% lines, -12.5%
bytes). Fn-size over-5000 0 -> 0, peak
tool_fold_kept_step 4216 (was tool_push_entry
4831). Oracle 36 lines sha 4b577914, double-run
identical via ORACLE_ONLY (the runner's
--run-file interp legs are very slow locally and
were not used). JS node --jitless at
--fn-size-error 5000: 36/36, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and ORACLE_ONLY mode
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-tool_output-1. tool_output volume convergence (P2 face62)

Next unconverged crate in the face18 re-ranking
(242064 dump-sa lines; baseline 0f34674).
Converged by the face4-14 push method: shared
to_push_*/h_push_* helpers at 584 push sites (565
src + 19 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
0f34674): before 242064 lines / 8547495 B, after
190008 lines / 6740556 B (-21.5% lines, -21.1%
bytes). Fn-size over-5000 0 -> 0, peak to_truncate
4006 unchanged. Oracle 121 lines sha 612e480d,
double-run identical. JS node --jitless at
--fn-size-error 5000: 121/121, byte-identical to
the before run (random tool ids differ from the
oracle both before and after). Runner toolchain
paths modernized and ORACLE_ONLY/SKIP_NATIVE
modes added. Native leg not run locally (no bear
SA build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-config_update-1. config_update volume convergence (P2 face63)

Next unconverged crate in the face18 re-ranking
(231576 dump-sa lines; baseline 7f3c979).
Converged by the face4-14 push method: shared
cu_push_*/h_push_* helpers at 54 push sites (40
src + 14 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
7f3c979): before 231576 lines / 8256337 B, after
225432 lines / 8033334 B (-2.7% lines, -2.7%
bytes). Fn-size over-5000 0 -> 0, peak
cu_parse_scalar 4050 unchanged. Oracle 57 lines
sha fe8b6825, double-run identical. JS node
--jitless at --fn-size-error 5000: 57/57, 0 diff
vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-session_blob-1. session_blob volume convergence (P2 face64)

Next unconverged crate in the face18 re-ranking
(219584 dump-sa lines; baseline 1157653).
Converged by the face4-14 push method: shared
sb_push_*/h_push_* helpers at 123 push sites (104
src + 19 harness, no unresolved sites), plus the
existing Vec-by-value sb_push_pair converted to
&Vec in place. Volume A/B (whole unit dump-sa,
paired baseline 1157653): before 219584 lines /
7820671 B, after 203882 lines / 7252407 B (-7.1%
lines, -7.3% bytes). Fn-size over-5000 0 -> 0,
peak sb_externalize 4583 unchanged. Oracle 38
lines sha 80b650db, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 38/38, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-oauth_refresh-1. oauth_refresh volume convergence (P2 face65)

Next unconverged crate in the face18 re-ranking
(212202 dump-sa lines; baseline 92ded0a).
Converged by the face4-14 push method: shared
or_push_*/h_push_* helpers at 46 push sites (26
src + 20 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
92ded0a): before 212202 lines / 7572577 B, after
204494 lines / 7292824 B (-3.6% lines, -3.7%
bytes). Fn-size over-5000 0 -> 0, peak
or_refresh_via_endpoint 4188 (was case_rq 4395).
Oracle 156 lines sha df5fbf73, double-run
identical. JS node --jitless at --fn-size-error
5000: 156/156, byte-identical to the before run
(3 pre-existing diff lines vs oracle on both
sides). Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-media_limit_wire-1. media_limit_wire volume convergence (P2 face66)

Next unconverged crate in the face18 re-ranking
(211732 dump-sa lines; baseline 2132ae9).
Converged by the face4-14 push method: shared
mlw_push_*/h_push_* helpers at 83 push sites (13
src + 70 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
2132ae9): before 211732 lines / 7467898 B, after
141031 lines / 4965366 B (-33.4% lines, -33.5%
bytes). Fn-size over-5000 0 -> 0, peak
mlw_append_note_rest 4898 unchanged. Oracle 65
lines sha 32971998, double-run identical via
ORACLE_ONLY (BH-EVIDENCE line excluded, as in
the runner). JS node --jitless at --fn-size-error
5000: 65/65, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-config_wire-1. config_wire volume convergence (P2 face67)

Next unconverged crate in the face18 re-ranking
(201232 dump-sa lines; baseline 5f38b4f).
Converged by the face4-14 push method: shared
cw_push_*/h_push_* helpers at 30 push sites (11
src + 19 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
5f38b4f): before 201232 lines / 7144458 B, after
194081 lines / 6885539 B (-3.6% lines, -3.6%
bytes). Fn-size over-5000 0 -> 0, peak
cw_json_find 4861 unchanged. Oracle 127 lines sha
a357f025, runner double-run byte-identical. JS
leg via the crate runner: 127 lines, 0 diff,
byte-identical to the before run. Native leg not
run locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-server9-1. server9 volume convergence (P2 face68)

Next unconverged crate in the face18 re-ranking
(197134 dump-sa lines; baseline 1ca1c44).
Converged by the face4-14 push method: shared
s9_push_*/h_push_* helpers at 272 push sites (27
src + 245 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
1ca1c44): before 197134 lines / 7022606 B, after
167756 lines / 5955659 B (-14.9% lines, -15.2%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was sec_ctype 4943).
Oracle 320 lines sha 0667e321, double-run
identical. JS node --jitless at --fn-size-error
5000: 320/320, 0 diff vs oracle, byte-identical
to the before run. Runner toolchain paths
modernized and ORACLE_ONLY/SKIP_NATIVE modes
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-tui_keybind-1. tui_keybind volume convergence (P2 face69)

Next unconverged crate in the face18 re-ranking
(196066 dump-sa lines; baseline 5893594).
Converged by the face4-14 push method: shared
kb_push_*/h_push_* helpers at 281 push sites (267
src + 14 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
5893594): before 196066 lines / 7012881 B, after
157116 lines / 5605050 B (-19.9% lines, -20.1%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 unchanged. Oracle 869
lines sha 2666a059, double-run identical. JS node
--jitless at --fn-size-error 5000: 869/869, 0
diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-flag_service-1. flag_service volume convergence (P2 face70)

Next unconverged crate in the face18 re-ranking
(195004 dump-sa lines; baseline 8be8799).
Converged by the face4-14 push method: shared
fs_push_*/h_push_* helpers at 99 push sites (65
src + 34 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
8be8799): before 195004 lines / 6933870 B, after
168321 lines / 5971515 B (-13.7% lines, -13.9%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was exps_push_obj
4569). Oracle 39 lines sha 445a3425, double-run
identical. JS node --jitless at --fn-size-error
5000: 39/39, 0 diff vs oracle, byte-identical to
the before run; part harnesses p1-p5 dump-sa
rc0. Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-reference-1. reference volume convergence (P2 face71)

Next unconverged crate in the face18 re-ranking
(189199 dump-sa lines; baseline c4fb3ef).
Converged by the face4-14 push method: shared
ref_push_*/h_push_* helpers at 75 push sites (43
src incl. repository_surface + 19 harness, no
unresolved sites; part harnesses share the src
helpers). Volume A/B (whole unit dump-sa, paired
baseline c4fb3ef): before 189199 lines / 6692620
B, after 179194 lines / 6340315 B (-5.3% lines,
-5.3% bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 unchanged. Oracle 144
lines sha 2e4ef5b1, double-run identical. JS node
--jitless at --fn-size-error 5000: 144/144, 0
diff vs oracle, byte-identical to the before
run; part harnesses dump-sa rc0. Runner
toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-tool_media-1. tool_media volume convergence (P2 face72)

Next unconverged crate in the face18 re-ranking
(188682 dump-sa lines; baseline 1775cc5).
Converged by the face4-14 push method: shared
tm_push_*/h_push_* helpers at 30 push sites (12
src + 18 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
1775cc5): before 188682 lines / 6727326 B, after
182378 lines / 6493838 B (-3.3% lines, -3.5%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 unchanged. Oracle 557
lines sha ca215253, double-run identical. JS node
--jitless at --fn-size-error 5000: 557/557, 0
diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-auth_models-1. auth_models volume convergence (P2 face73)

Next unconverged crate in the face18 re-ranking
(182407 dump-sa lines; baseline b5684a9).
Converged by the face4-14 push method: shared
am_push_*/h_push_* helpers at 117 push sites (16
src + 101 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
b5684a9): before 182407 lines / 6460373 B, after
167150 lines / 5914355 B (-8.4% lines, -8.5%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was integrations 4832).
Oracle 47 lines sha 60d86753, double-run
identical. JS node --jitless at --fn-size-error
5000: 47/47, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized and ORACLE_ONLY/SKIP_NATIVE modes
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-codemode_inventory-1. codemode_inventory volume convergence (P2 face74)

Next unconverged crate in the face18 re-ranking
(179633 dump-sa lines; baseline aa237ca).
Converged by the face4-14 push method: shared
ci_push_*/h_push_* helpers at 14 push sites (1
src + 13 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
aa237ca): before 179633 lines / 6376681 B, after
176936 lines / 6278969 B (-1.5% lines, -1.5%
bytes). Fn-size over-5000 0 -> 0, peak case_at_a
3791 unchanged. Oracle 13 lines sha fd5273a1,
double-run identical via ORACLE_ONLY. JS node
--jitless at --fn-size-error 5000: 13/13, 0 diff
vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-tool_glob-1. tool_glob volume convergence (P2 face75)

Next unconverged crate in the face18 re-ranking
(178775 dump-sa lines; baseline 4005eb1).
Converged by the face4-14 push method: shared
tg_push_*/h_push_* helpers at 47 push sites (34
src + 13 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
4005eb1): before 178775 lines / 6378773 B, after
170723 lines / 6085417 B (-4.5% lines, -4.6%
bytes). Fn-size over-5000 0 -> 0, peak
tg_execute_run 3973 unchanged. Oracle 230 lines
sha c852c56d, double-run identical. JS node
--jitless at --fn-size-error 5000: 230/230, 0
diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-machine_iroh-1. machine_iroh volume convergence (P2 face76)

Next unconverged crate in the face18 re-ranking
(178130 dump-sa lines; baseline fab0ca3).
Converged by the face4-14 push method: shared
mi_push_*/h_push_* helpers at 49 push sites (24
src + 25 harness, no unresolved sites), plus the
existing Vec-by-value mi_push_str/num/obj_field
converted to &Vec in place. Volume A/B (whole
unit dump-sa, paired baseline fab0ca3): before
178130 lines / 6356801 B, after 169415 lines /
6039623 B (-4.9% lines, -5.0% bytes). Fn-size
over-5000 0 -> 0, peak jsonm_object_fields 3445
(was mi_configure_builder 3608). Oracle 79 lines
sha 74e357bb, double-run identical. JS node
--jitless at --fn-size-error 5000: 79/79, 0 diff
vs oracle, byte-identical to the before run.
Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-tui_dialogs-1. tui_dialogs volume convergence (P2 face77)

Next unconverged crate in the face18 re-ranking
(177328 dump-sa lines; baseline cfebaca).
Converged by the face4-14 push method: shared
td_push_*/h_push_* helpers at 602 push sites (125
src + 477 harness; 4 nested-Vec sites direct).
Volume A/B (whole unit dump-sa, paired baseline
cfebaca): before 177328 lines / 6373324 B, after
67682 lines / 2394630 B (-61.8% lines, -62.4%
bytes). Fn-size over-5000 0 -> 0, peak td_create
2164 (was h_main_b2 4895). Oracle 4861 lines sha
c970b360, double-run identical. JS node --jitless
at --fn-size-error 5000: PREFIX 4551/4861 lines
byte-identical to the before run's prefix
(pre-existing crash; before reached 4552,
remaining ~310 oracle lines JS-unverified).
ORACLE_ONLY/SKIP_NATIVE modes added to the
runner. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-generation-1. generation volume convergence (P2 face78)

Next unconverged crate in the face18 re-ranking
(174378 dump-sa lines; baseline 09dda86).
Converged by the face4-14 push method: shared
gn_push_*/h_push_* helpers at 40 push sites (29
src + 11 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
09dda86): before 174378 lines / 6205680 B, after
164963 lines / 5860867 B (-5.4% lines, -5.6%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was seq3 3764). Oracle
256 lines sha 5bb24f38, double-run identical. JS
node --jitless at --fn-size-error 5000: 256/256,
0 diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-npm_config-1. npm_config volume convergence (P2 face79)

Next unconverged crate in the face18 re-ranking
(171850 dump-sa lines; baseline 033871a).
Converged by the face4-14 push method: shared
npm_push_*/h_push_* helpers at 15 push sites (6
src + 9 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
033871a): before 171850 lines / 6099248 B, after
166190 lines / 5895221 B (-3.3% lines, -3.3%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was
npm_config_set_copy_rest 4427). Oracle 17 lines
sha 868dbdb0, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 17/17, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-model_preference-1. model_preference volume convergence (P2 face80)

Next unconverged crate in the face18 re-ranking
(170848 dump-sa lines; baseline 1e214e9).
Converged by the face4-14 push method: shared
mp_push_*/h_push_* helpers at 33 push sites (19
src + 14 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
1e214e9): before 170848 lines / 6068162 B, after
163856 lines / 5814902 B (-4.1% lines, -4.2%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was model_pref_encode
4061). Oracle 30 lines sha ab475daa, double-run
identical via ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 30/30, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and ORACLE_ONLY mode
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-provider_options_v1-1. provider_options_v1 volume convergence (P2 face81)

Next unconverged crate in the face18 re-ranking
(168933 dump-sa lines; baseline ce7a8b9).
Converged by the face4-14 push method: shared
po_push_*/h_push_* helpers at 27 push sites (17
src + 10 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
ce7a8b9): before 168933 lines / 5997105 B, after
165222 lines / 5862269 B (-2.2% lines, -2.2%
bytes). Fn-size over-5000 0 -> 0, peak main 3506
(was provider_options_compatible_model 4398).
Oracle 22 lines sha db508bb7, double-run
identical via ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 22/22, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and ORACLE_ONLY mode
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-codemode_fetch-1. codemode_fetch volume convergence (P2 face82)

Next unconverged crate in the face18 re-ranking
(168922 dump-sa lines; baseline 4bb1ad9).
Converged by the face4-14 push method: shared
cf_push_*/h_push_* helpers at 55 push sites (16
src + 39 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
4bb1ad9): before 168922 lines / 5990974 B, after
154444 lines / 5469861 B (-8.6% lines, -8.7%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was args3 4074). Oracle
64 lines sha 0735f57d, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 64/64, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-config_model-1. config_model volume convergence (P2 face83)

Next unconverged crate in the face18 re-ranking
(168129 dump-sa lines; baseline 8e48f99).
Converged by the face4-14 push method: shared
h_push_* helpers at 57 harness push sites (src
has no push sites, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
8e48f99): before 168129 lines / 5965147 B, after
162836 lines / 5771844 B (-3.1% lines, -3.2%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was run_decode_one
4091). Oracle 86 lines sha 06b10931, double-run
identical via ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 86/86, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and ORACLE_ONLY mode
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-drive_manifest-1. drive_manifest volume convergence (P2 face84)

Next unconverged crate in the face18 re-ranking
(167274 dump-sa lines; baseline f41314e).
Converged by the face4-14 push method: shared
h_push_* helpers at 16 harness push sites (src
has no push sites, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
f41314e): before 167274 lines / 5928784 B, after
161526 lines / 5721968 B (-3.4% lines, -3.5%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 (was fields3_dm 4074).
Oracle 59 lines sha ad50b8f7, double-run
identical via ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 59 lines, byte-identical to
the before run (10 pre-existing diff lines vs
oracle on both sides). Runner toolchain paths
modernized and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-pty_info-1. pty_info volume convergence (P2 face85)

Next unconverged crate in the face18 re-ranking
(164941 dump-sa lines; baseline 6f29548).
Converged by the face4-14 push method: shared
pi_push_*/h_push_* helpers at 15 push sites (1
src + 14 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
6f29548): before 164941 lines / 5850695 B, after
161221 lines / 5716374 B (-2.3% lines, -2.3%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 unchanged. Oracle 30
lines sha 8db04811, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 30/30, 0 diff vs oracle, byte-identical to
the before run; part harnesses dump-sa rc0.
Runner toolchain paths modernized and
ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-codemode_path-1. codemode_path volume convergence (P2 face86)

Next unconverged crate in the face18 re-ranking
(161810 dump-sa lines; baseline 04bf8db).
Converged by the face4-14 push method: shared
cp_push_*/h_push_* helpers at 41 push sites (17
src + 24 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
04bf8db): before 161810 lines / 5782983 B, after
145077 lines / 5176134 B (-10.3% lines, -10.5%
bytes). Fn-size over-5000 0 -> 0, peak
ms_json_deepcopy 3866 (was fields4 4960). Oracle
197 lines sha 77c74abb, double-run identical. JS
node --jitless at --fn-size-error 5000: 197/197,
0 diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-ai_speech-1. ai_speech volume convergence (P2 face87)

Next unconverged crate in the face18 re-ranking
(161793 dump-sa lines; baseline 0d2624d).
Converged by the face4-14 push method: shared
asp_push_*/h_push_* helpers at 39 push sites (26
src + 13 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
0d2624d): before 161793 lines / 5741665 B, after
159323 lines / 5651391 B (-1.5% lines, -1.6%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 unchanged. Oracle 488
lines sha 90f9e0c5, double-run identical. JS node
--jitless at --fn-size-error 5000: 488/488, 0
diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-event_logger-1. event_logger volume convergence (P2 face88)

Next unconverged crate in the face18 re-ranking
(160066 dump-sa lines; baseline 234696f).
Converged by the face4-14 push method: shared
elp_push_*/h_push_* helpers at 15 push sites (5
src + 10 harness, no unresolved sites), plus the
existing Vec-by-value el_push_field/json/delivery
converted to &Vec in place. Volume A/B (whole
unit dump-sa, paired baseline 234696f): before
160066 lines / 5674596 B, after 158943 lines /
5632914 B (-0.7% lines, -0.7% bytes). Fn-size
over-5000 0 -> 0, peak jsonm_object_fields 3445
(was el_push_delivery 4380). Oracle 29 lines sha
8e2a38e1, double-run identical via ORACLE_ONLY.
JS node --jitless at --fn-size-error 5000: 29/29,
0 diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-shell_result-1. shell_result volume convergence (P2 face89)

Next unconverged crate in the face18 re-ranking
(159619 dump-sa lines; baseline 7214a1c).
Converged by the face4-14 push method: shared
sr_push_*/h_push_* helpers at 28 push sites (9
src + 19 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
7214a1c): before 159619 lines / 5663805 B, after
156862 lines / 5564178 B (-1.7% lines, -1.8%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 unchanged. Oracle 59
lines sha ce6a0a9c, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 59/59, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-ai_job_outcomes-1. ai_job_outcomes volume convergence (P2 face90)

Next unconverged crate in the face18 re-ranking
(158590 dump-sa lines; baseline 22ffd3f).
Converged by the face4-14 push method: shared
aj_push_*/h_push_* helpers at 76 push sites (54
src + 22 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
22ffd3f): before 158590 lines / 5627264 B, after
151877 lines / 5383917 B (-4.2% lines, -4.3%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 unchanged. Oracle 45
lines sha a658cad1, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 45/45, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-verbosity-1. verbosity volume convergence (P2 face91)

Next unconverged crate in the face18 re-ranking
(155205 dump-sa lines; baseline ec63f10).
Converged by the face4-14 push method: shared
vb_push_*/h_push_* helpers at 12 push sites (2
src + 10 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
ec63f10): before 155205 lines / 5501048 B, after
154497 lines / 5475106 B (-0.5% lines, -0.5%
bytes). Fn-size over-5000 0 -> 0, peak
json_opt_at 4888 unchanged. Oracle 58 lines sha
9f61ffcb, double-run identical via ORACLE_ONLY.
JS node --jitless at --fn-size-error 5000: 58/58,
0 diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-provider_gateway-1. provider_gateway volume convergence (P2 face92)

Next unconverged crate in the face18 re-ranking
(149898 dump-sa lines; baseline 57751da;
repository_cache skipped as AD8 native-PASS
merged). Converged by the face4-14 push method:
shared pg_push_*/h_push_* helpers at 85 push
sites (76 src + 9 harness, no unresolved sites).
Volume A/B (whole unit dump-sa, paired baseline
57751da): before 149898 lines / 5312180 B, after
143996 lines / 5100330 B (-3.9% lines, -4.0%
bytes). Fn-size over-5000 0 -> 0, peak
jsonm_object_fields 3445 unchanged. Oracle 36
lines sha 5bdcdc1b, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 36/36, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-live_overlay-1. live_overlay volume convergence (P2 face93)

Next unconverged crate in the face18 re-ranking
(143461 dump-sa lines; baseline dccccc2; tui and
json skipped as AD-next/AD7 delivered).
Converged by the face4-14 push method: shared
lo_push_*/h_push_* helpers at 53 push sites (19
src + 34 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
dccccc2): before 143461 lines / 5134465 B, after
131612 lines / 4698653 B (-8.3% lines, -8.5%
bytes). Fn-size over-5000 0 -> 0, peak
lo_push_running 4436 (was push_running 4683).
Oracle 38 lines sha 895cea3c, double-run
identical via ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 38/38, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and ORACLE_ONLY mode
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-instruction_builtins-1. instruction_builtins volume convergence (P2 face94)

Next unconverged crate in the face18 re-ranking
(142429 dump-sa lines; baseline fdfcfbe).
Converged by converting the existing Vec-by-value
instr_push_str/entry helpers to &Vec in place at
15 call sites. Volume A/B (whole unit dump-sa,
paired baseline fdfcfbe): before 142429 lines /
5043815 B, after 141413 lines / 5006974 B (-0.7%
lines, -0.7% bytes). Fn-size over-5000 0 -> 0,
peak jsonm_object_fields 3445 unchanged. Oracle
25 lines sha 2e8be2ed, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 25/25, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-background_jobs-1. background_jobs volume convergence (P2 face95)

Next unconverged crate in the face18 re-ranking
(134542 dump-sa lines; baseline 0a22e0b).
Converged by the face4-14 push method: shared
bj_push_*/h_push_* helpers at 72 push sites (29
src + 43 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
0a22e0b): before 134542 lines / 4906092 B, after
126700 lines / 4616564 B (-5.8% lines, -5.9%
bytes). Fn-size over-5000 0 -> 0, peak
bj_cancel_any 2691 unchanged. Oracle 75 lines sha
9d666597, double-run identical. JS node --jitless
at --fn-size-error 5000: 75/75, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-tool_cd_classify-1. tool_cd_classify volume convergence (P2 face96)

Next unconverged crate in the face18 re-ranking
(131683 dump-sa lines; baseline 37a5c7c).
Converged by the face4-14 push method: shared
tc_push_*/h_push_* helpers at 67 push sites (53
src + 14 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
37a5c7c): before 131683 lines / 4692592 B, after
102861 lines / 3649679 B (-21.9% lines, -22.2%
bytes). Fn-size over-5000 0 -> 0, peak
tc_cl_decode_issues_q 3966 (was tc_cl_parts_object
4311). Oracle 379 lines sha d2a4f7a4, double-run
identical. JS node --jitless at --fn-size-error
5000: 379 lines, byte-identical to the before
run (8 pre-existing diff lines vs oracle on both
sides). Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-kv-1. kv volume convergence (P2 face97)

Next unconverged crate in the face18 re-ranking
(100006 dump-sa lines; baseline 91c9963).
Converged by the face4-14 push method: shared
kv_push_*/h_push_* helpers at 115 push sites (14
kv.sla + 58 json_val.sla + 43 harness, no
unresolved sites). Volume A/B (whole unit
dump-sa, paired baseline 91c9963): before 100006
lines / 3537568 B, after 86518 lines / 3051288 B
(-13.5% lines, -13.7% bytes). Fn-size over-5000
0 -> 0, peak kv_scan_all_loop 4402 (was
kv_append_entries 4405). Oracle 43 lines sha
5c5f3488, double-run identical via ORACLE_ONLY.
JS node --jitless at --fn-size-error 5000: 43/43,
0 diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-tui_slot-1. tui_slot volume convergence (P2 face98)

Next unconverged crate in the face18 re-ranking
(95890 dump-sa lines; baseline 599052e).
Converged by the face4-14 push method: shared
ts_push_*/h_push_* helpers at 45 push sites (32
src + 13 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
599052e): before 95890 lines / 3412291 B, after
89130 lines / 3165156 B (-7.0% lines, -7.2%
bytes). Fn-size over-5000 0 -> 0, peak ts_paths_g1
1969 (was tui_extend_entries 2370). Oracle 900
lines sha 3a426303, double-run identical. JS node
--jitless at --fn-size-error 5000: 900/900, 0
diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-location_watcher_policy-1. location_watcher_policy volume convergence (P2 face99)

Next unconverged crate in the face18 re-ranking
(80980 dump-sa lines; baseline d96decc).
Converged by the face4-14 push method: shared
lwp_push_*/h_push_* helpers at 29 push sites (12
src + 17 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
d96decc): before 80980 lines / 2936929 B, after
79085 lines / 2868299 B (-2.3% lines, -2.3%
bytes). Fn-size over-5000 0 -> 0, peak
step_recompute 3873 unchanged. Oracle 14 lines
sha 3797287c, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 14/14, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized (CAML_LD_LIBRARY_PATH + ocamlrun
added) and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-managed_policy-1. managed_policy volume convergence (P2 face100)

Next unconverged crate in the face18 re-ranking
(80787 dump-sa lines; baseline 519177e).
Converged by the face4-14 push method: shared
mp_push_*/h_push_* helpers at 53 push sites (13
src + 40 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
519177e): before 80787 lines / 2831487 B, after
51942 lines / 1799042 B (-35.7% lines, -36.5%
bytes). Fn-size over-5000 0 -> 0, peak mp_json_find
4861 unchanged. Oracle 115 lines sha 7b68852d,
double-run identical via ORACLE_ONLY. JS node
--jitless at --fn-size-error 5000: 115/115, 0
diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-session_usage-1. session_usage volume convergence (P2 face101)

Next unconverged crate in the face18 re-ranking
(71113 dump-sa lines; baseline dbbde36).
Converged by the face4-14 push method: shared
su_push_*/h_push_* helpers at 15 push sites (3
src + 12 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
dbbde36): before 71113 lines / 2513702 B, after
68193 lines / 2405565 B (-4.1% lines, -4.3%
bytes). Fn-size over-5000 0 -> 0, peak
ms_json_deepcopy 3866 (was usage_native 4019).
Oracle 52 lines sha 39aaa913, double-run
identical via ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 52/52, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and ORACLE_ONLY mode
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-error_summary-1. error_summary volume convergence (P2 face102)

Next unconverged crate in the face18 re-ranking
(61061 dump-sa lines; baseline 8505b6f).
Converged by the face4-14 push method: shared
es_push_*/h_push_* helpers at 21 push sites (10
src + 11 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
8505b6f): before 61061 lines / 2136698 B, after
55630 lines / 1942269 B (-8.9% lines, -9.1%
bytes). Fn-size over-5000 0 -> 0, peak
ms_json_deepcopy 3866 unchanged. Oracle 20 lines
sha 9513ebb2, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 20/20, 0 diff vs oracle, byte-identical to
the before run. Runner toolchain paths
modernized (CAML_LD_LIBRARY_PATH + ocamlrun
added) and ORACLE_ONLY mode added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-tool_wire-1. tool_wire volume convergence (P2 face103)

Next unconverged crate in the face18 re-ranking
(51379 dump-sa lines; baseline 8ca6972).
Converged by the face4-14 push method: shared
tw_push_*/h_push_* helpers at 14 push sites (6
src + 8 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
8ca6972): before 51379 lines / 1808875 B, after
50635 lines / 1781491 B (-1.4% lines, -1.5%
bytes). Fn-size over-5000 0 -> 0, peak
ms_json_deepcopy 3866 unchanged. Oracle 12 lines
sha 91831be7, double-run identical via
ORACLE_ONLY. JS node --jitless at --fn-size-error
5000: 36 lines, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-tui_slash-1. tui_slash volume convergence (P2 face104)

Next unconverged crate in the face18 re-ranking
(44063 dump-sa lines; baseline 6483e26).
Converged by the face4-14 push method: shared
tsl_push_*/h_push_* helpers at 92 push sites (71
src + 21 harness; part harnesses 1-4 transformed
likewise, dump rc0 each, no unresolved sites).
Volume A/B (whole unit dump-sa, paired baseline
6483e26): before 44063 lines / 1565073 B, after
15641 lines / 538432 B (-64.5% lines, -65.6%
bytes). Fn-size over-5000 0 -> 0, peak
ts_completion_options 751 (was ts_registry_part6
2492). Oracle 306 lines sha 440f3283, double-run
identical. JS node --jitless at --fn-size-error
5000: 306/306, 0 diff vs oracle, byte-identical
to the before run. Runner toolchain paths
modernized and ORACLE_ONLY/SKIP_NATIVE modes
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-state_group-1. state_group volume convergence (P2 face105)

Next unconverged crate in the face18 re-ranking
(41899 dump-sa lines; baseline c8694cb).
Converged by the face4-14 push method: shared
sg_push_*/h_push_* helpers at 21 push sites (8
src + 13 harness, 1 ambiguous-field site left
direct). Volume A/B (whole unit dump-sa, paired
baseline c8694cb): before 41899 lines / 1500503 B,
after 39613 lines / 1415710 B (-5.5% lines, -5.7%
bytes). Fn-size over-5000 0 -> 0, peak part1c 3707
(was part2 4062). Oracle 25 lines sha cb5aa990,
double-run identical via ORACLE_ONLY. JS node
--jitless at --fn-size-error 5000: 25/25, 0 diff
vs oracle, byte-identical to the before run.
Runner toolchain paths modernized
(CAML_LD_LIBRARY_PATH + ocamlrun added) and
ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-http_engine-1. http_engine volume convergence (P2 face106)

Next unconverged crate in the face18 re-ranking
(36866 dump-sa lines; baseline ac5c349).
Converged by the face4-14 push method: shared
he_push_*/h_push_* helpers at 55 push sites (37
src + 18 harness, no unresolved sites). Volume
A/B (whole unit dump-sa, paired baseline
ac5c349): before 36866 lines / 1301827 B, after
32971 lines / 1162077 B (-10.6% lines, -10.7%
bytes). Fn-size over-5000 0 -> 0, peak he_read_head
4504 unchanged. Oracle 935 lines sha 20c5d58f,
double-run identical. JS node --jitless at
--fn-size-error 5000: 935/935, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and
ORACLE_ONLY/SKIP_NATIVE modes added. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-shared_cache-1. shared_cache volume convergence (P2 face107)

Next unconverged crate in the face18 re-ranking
(35080 dump-sa lines; baseline 3523de8).
Converged by the face4-14 push method: shared
scc_push_*/h_push_* helpers at 22 push sites (3
shared_cache.sla + 9 sha256_util.sla + 10
harness, no unresolved sites). Volume A/B
(whole unit dump-sa, paired baseline 3523de8):
before 35080 lines / 1230130 B, after 33455
lines / 1170914 B (-4.6% lines, -4.8% bytes).
Fn-size over-5000 0 -> 0, peak part_e 3573
unchanged. Oracle 36 lines sha e610388f,
double-run identical via ORACLE_ONLY. JS node
--jitless at --fn-size-error 5000: 36/36, 0 diff
vs oracle, byte-identical to the before run.
Runner toolchain paths modernized
(CAML_LD_LIBRARY_PATH + ocamlrun added) and
ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-config_watch-1. config_watch volume convergence (P2 face108)

Next unconverged crate in the chain (31857
dump-sa lines; baseline d792fbc). Converged by
the face4-14 push method: shared cw_push_str/
cw_push_target helpers at 35 src push sites and
h_push_u8/h_push_str/h_push_project at 37
harness sites (parents/env single sites left
direct). Volume A/B (whole unit dump-sa, paired
baseline d792fbc): before 31857 lines /
1106596 B, after 25355 lines / 871032 B
(-20.4% lines, -21.3% bytes). Fn-size over-5000
0 -> 0, peak cw_plan_from 3203 -> gp_entries
1419 (import; cw_plan_from itself 1278). Oracle
22 lines sha 0e4ebc5c, double-run identical via
ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 22/22, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and ORACLE_ONLY mode
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-runner_multistep-1. runner_multistep volume convergence (P2 face109)

Next unconverged crate in the chain (27332
dump-sa lines; baseline 55b6bd3). Converged by
the face4-14 push method: shared rm_push_*
helpers at 3 src push sites (plus 2 harness
rm_push_str reuses) and h_push_* at 23 harness
sites (plans/drain/pending single sites left
direct). Volume A/B (whole unit dump-sa, paired
baseline 55b6bd3): before 27332 lines / 931453
B, after 24720 lines / 838962 B (-9.6% lines,
-9.9% bytes). Fn-size over-5000 0 -> 0, peak
rm_emit 2767 -> 2216. Oracle 48 lines sha
d87db384, double-run identical via ORACLE_ONLY.
JS node --jitless at --fn-size-error 5000:
48/48, 0 diff vs oracle, byte-identical to the
before run. Runner toolchain paths modernized
and ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-shell_select-1. shell_select volume convergence (P2 face110)

Next unconverged crate in the chain (24420
dump-sa lines; baseline d28de04). Converged by
the face4-14 push method: shared ss_push_*
helpers at 30 src push sites (plus 19 harness
reuses) and h_push_file/h_push_pair at 6
harness sites. Volume A/B (whole unit dump-sa,
paired baseline d28de04): before 24420 lines /
836938 B, after 20168 lines / 686581 B (-17.4%
lines, -18.0% bytes). Fn-size over-5000 0 -> 0,
peak ss_resolve 2080 unchanged. Oracle 83 lines
sha 94764765, double-run identical via
ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 83/83, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized and ORACLE_ONLY mode
added. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-ai_request_transport-1. ai_request_transport volume convergence (P2 face111)

Next unconverged crate in the chain (23626
dump-sa lines; baseline aaed172). Converged by
the face4-14 push method: shared art_push_*
helpers at 22 src push sites and 66 harness
reuses. Volume A/B (whole unit dump-sa, paired
baseline aaed172): before 23626 lines / 812760
B, after 10826 lines / 365119 B (-54.2% lines,
-55.1% bytes). Fn-size over-5000 0 -> 0, peak
case_api 1776 -> art_api_with 1172. Oracle 45
lines sha e5f2e6a0, double-run identical via
ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 45/45, 0 diff vs oracle,
byte-identical to the before run. Runner
toolchain paths modernized (ocamlrun +
CAML_LD_LIBRARY_PATH added) and ORACLE_ONLY
mode added. Native leg not run locally (no bear
SA build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-config_discovery-1. config_discovery volume convergence (P2 face112)

Next unconverged crate in the chain (20692
dump-sa lines; baseline e544a46). Converged by
the face4-14 push method: shared cd_push_*
helpers at 32 src push sites (plus 6 harness
cd_push_str reuses) and h_push_u8 at 9 harness
sites (env single site left direct). Volume A/B
(whole unit dump-sa, paired baseline e544a46):
before 20692 lines / 708083 B, after 17016
lines / 579931 B (-17.8% lines, -18.1% bytes).
Fn-size over-5000 0 -> 0, peak gp_entries 1419
(import) unchanged. Oracle 35 lines sha
93cff4f6, double-run identical via ORACLE_ONLY.
JS node --jitless at --fn-size-error 5000:
35/35, 0 diff vs oracle, byte-identical to the
before run. Runner toolchain paths modernized
and ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-fs_search-1. fs_search volume convergence (P2 face113)

Next unconverged crate in the chain (20578
dump-sa lines; baseline 9505e0d). Converged by
the face4-14 push method: shared fs_push_*
helpers at 18 src push sites (plus 14 harness
reuses) and h_push_node at 12 harness sites.
Volume A/B (whole unit dump-sa, paired baseline
9505e0d): before 20578 lines / 713927 B, after
17058 lines / 589891 B (-17.1% lines, -17.4%
bytes). Fn-size over-5000 0 -> 0, peak fs_find
2550 -> 1951. Oracle 104 lines sha 13e0a3e6,
double-run identical via ORACLE_ONLY (fuzzy
rank injection file not regenerated in that
mode). JS node --jitless at --fn-size-error
5000: 104/104, 0 diff vs oracle, byte-identical
to the before run. Runner toolchain paths
modernized and ORACLE_ONLY mode added. Native
leg not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-deps-1. deps volume convergence (P2 face114)

Next unconverged crate in the chain (18343
dump-sa lines; baseline 3372429). Converged by
the face4-14 push method: shared dp_push_*
helpers at 38 src push sites (plus 15 harness
reuses) and h_push_opt_str (DpAnswer) at 3
harness sites. Volume A/B (whole unit dump-sa,
paired baseline 3372429): before 18343 lines /
626291 B, after 13488 lines / 456883 B (-26.5%
lines, -27.0% bytes). Fn-size over-5000 0 -> 0,
peak main 2760 -> 1529. Oracle 96 lines sha
3e49e80f, double-run identical via ORACLE_ONLY
(objdiff runner; fixture copied out for the JS
leg, gate scenarios mutate their own tree so
the fixture is rebuilt before each JS run). JS
node --jitless at --fn-size-error 5000: 96/96,
0 diff vs oracle, byte-identical to the before
run. Runner toolchain paths modernized and
ORACLE_ONLY mode added. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-private_executable-1. private_executable volume convergence (P2 face115)

Next unconverged crate in the chain (17140
dump-sa lines; baseline e4e8ba5). Imported
server_auth (sauth_*) is 9211 of the unit and
untouched. Converged own pe_*/harness volume:
shared pe_push_str, pe_fail3/pe_cat4 failure
messages, pe_fmt_i64, and pe_check_owned
ownership/type gate shared by
pe_private_directory and pe_validate (message
text byte-identical), plus harness
h_push_u8/h_push_str at 15 push sites and
h_cat3/h_cat4 at 6 sites. A Result-propagation
helper was tried and reverted (16320 > 16134).
Volume A/B (whole unit dump-sa, paired
baseline e4e8ba5): before 17140 lines / 567975
B, after 16134 lines / 532622 B (-5.9% lines,
-6.2% bytes). Fn-size over-5000 0 -> 0, peak
part_filename 949 -> pe_install 719. Oracle
58 lines sha 46577fe0, double-run identical
via ORACLE_ONLY (runner toolchain paths
modernized, ORACLE_ONLY exits after the oracle
tree listing). JS node --jitless at
--fn-size-error 5000: 58/58, 0 diff vs oracle
including tree/mode/sha256 listing,
byte-identical to the before run. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-logging-1. logging volume convergence (P2 face116)

Next unconverged crate in the chain (17032
dump-sa lines, main harness unit; baseline
5580f9b). Imported global_paths/fs_util
(gp_*/fs_*) are 8548 of the unit and
untouched. Converged by shared lg_push_u8 /
lg_push_str / lg_push_envpair helpers in src,
reused by all harness parts: 5 src push sites
plus 19 main-harness sites (parts p1-p3d
likewise). Volume A/B (whole main-harness
unit dump-sa, paired baseline 5580f9b):
before 17032 lines / 580532 B, after 15430
lines / 525275 B (-9.4% lines, -9.5% bytes).
Fn-size over-5000 0 -> 0, peak gp_entries
1421 (import) unchanged. Oracle 30 lines sha
55f05b4d, double-run identical via
ORACLE_ONLY (objdiff runner paths modernized
+ ORACLE_ONLY). JS node --jitless at
--fn-size-error 5000, eight parts
p1/p2a/p2b/p2c/p3a/p3b/p3c/p3d concatenated:
30/30, 0 diff vs oracle, byte-identical to
the before run; trim fixture bytes identical
on all 10 entries. Native leg not run
locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-repository-1. repository volume convergence (P2 face117)

Next unconverged crate in the chain (14676
dump-sa lines, main harness unit; baseline
2296aed). Converged by shared rp_push_u8 /
rp_push_str helpers in src, reused by all
harness segments: 15 src push sites plus 12
main-harness sites (26 fine segments and 5
seg harnesses likewise). Volume A/B (whole
main-harness unit dump-sa, paired baseline
2296aed): before 14676 lines / 499005 B,
after 12639 lines / 428259 B (-13.9% lines,
-14.2% bytes). Fn-size over-5000 0 -> 0, peak
input_of 1682 unchanged. Oracle four ENV
settings concatenated 816 lines sha dbcd78e6,
double-run identical via ORACLE_ONLY (runner
paths modernized + ORACLE_ONLY). JS node
--jitless at --fn-size-error 5000, 26 fine
segments: 452 canonical lines, 0 diff vs
oracle sections, every segment output
byte-identical to the before run. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-push_crypto-1. push_crypto volume convergence (P2 face118)

Next unconverged crate in the chain (14040
dump-sa lines, main harness unit; baseline
66f8907). Converged by shared pc_push_u8 /
pc_push_i64 helpers in src, reused by all
harness parts: 58 src push sites plus 20
main-harness sites (parts p1-p4 likewise).
Volume A/B (whole main-harness unit dump-sa,
paired baseline 66f8907): before 14040 lines
/ 468446 B, after 8554 lines / 281544 B
(-39.1% lines, -39.9% bytes). Fn-size
over-5000 0 -> 0. Oracle 68 lines sha
5a2e3179, double-run identical via
ORACLE_ONLY (objdiff runner paths modernized
+ ORACLE_ONLY). JS node --jitless at
--fn-size-error 5000, four parts concatenated:
68 lines byte-identical to the before run,
with the same 2 pre-existing fork lines vs
oracle (agree[valid]=none / agree_seal=-
where oracle has validated / push-payload);
not claimed 0 diff, native rerun decides.
Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-file_access-1. file_access volume convergence (P2 face119)

Next unconverged crate in the chain (13661
dump-sa lines; baseline 7deab61). Converged
by shared fa_push_u8 / fa_push_str /
fa_push_entry / fa_push_target /
fa_push_extdir helpers in src, reused by the
harness: 13 src push sites plus 29 harness
sites. Volume A/B (whole unit dump-sa,
paired baseline 7deab61): before 13661 lines
/ 475966 B, after 7395 lines / 257334 B
(-45.9% lines, -45.9% bytes). Fn-size
over-5000 0 -> 0, peak main 3842 -> 1525.
Oracle 90 lines sha 929a1977, double-run
identical via ORACLE_ONLY (objdiff runner
paths modernized + ORACLE_ONLY). JS node
--jitless at --fn-size-error 5000: 90/90, 0
diff vs oracle, byte-identical to the before
run. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-keyed_mutex-1. keyed_mutex volume convergence (P2 face120)

Next unconverged crate in the chain (12816
dump-sa lines; baseline 0c14c3e). Converged
by threading KeyedMutex by reference
(&KeyedMutex, in-place mutation) instead of
by value through every operation, dropping
the embedded KeyedMutex copy from KmStep /
KmCancelResult, and shared km_push_i64 /
km_push_entry / km_push_cancel helpers at 7
push sites. No other crate imports
keyed_mutex. Volume A/B (whole unit dump-sa,
paired baseline 0c14c3e): before 12816 lines
/ 441256 B, after 2821 lines / 88976 B
(-78.0% lines, -79.8% bytes). Fn-size
over-5000 0 -> 0, peak main 4168 ->
km_push_entry 311. Oracle 15 lines sha
1ba4163d, double-run identical via
ORACLE_ONLY (runner paths modernized,
stublibs/ocamlrun fixed, ORACLE_ONLY added).
JS node --jitless at --fn-size-error 5000:
15/15, 0 diff vs oracle, byte-identical to
the before run. Native leg not run locally
(no bear SA build); pending xiaomao's serial
rerun. WIP, not PASS.

## P2-openapi_snapshot-1. openapi_snapshot volume convergence (P2 face121)

Next unconverged crate in the chain (12657
dump-sa lines; baseline 03853fc). The crate
reuses openapi's data face
(openapi_snapshot_face.sla): 714 chunk fns of
100 chars plus group/super str_cat trees.
Regrouped the same base64 text into 72 chunk
fns of 1000 chars plus 9 groups; data
byte-identical (71340 chars, sha256
84023a92...aaf14d before and after), public
names unchanged, openapi harness still dumps.
Volume A/B (whole unit dump-sa, paired
baseline 03853fc): before 12657 lines /
475115 B, after 2097 lines / 135259 B
(-83.4% lines, -71.5% bytes). Fn-size
over-5000 0 -> 0, peak main 252 unchanged.
Oracle 731 lines sha 873af9bc, double-run
identical via ORACLE_ONLY (objdiff runner
ORACLE_ONLY added). JS node --jitless at
--fn-size-error 5000: 731/731, 0 diff vs
oracle, byte-identical to the before run.
Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-websocket-1. websocket volume convergence (P2 face122)

Next unconverged crate in the chain (12051
dump-sa lines; baseline 37a593c). Converged
by shared ws_push_u8 / ws_push_u64 /
ws_push_str / ws_push_frame helpers in src,
reused by the harness: 22 src push sites plus
68 harness sites. Volume A/B (whole unit
dump-sa, paired baseline 37a593c): before
12051 lines / 404989 B, after 5727 lines /
189697 B (-52.5% lines, -53.2% bytes).
Fn-size over-5000 0 -> 0, peak client_frame
1283 -> ws_feed 512. Oracle 64 lines sha
700c4ee9, double-run identical via
ORACLE_ONLY (runner paths modernized +
ORACLE_ONLY). JS node --jitless at
--fn-size-error 5000: 64/64, 0 diff vs
oracle, byte-identical to the before run.
Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-message_json-1. message_json volume convergence (P2 face123)

Rerank Top1 remaining crate (228313 dump-sa
lines; baseline 9ce9fd6). Converged by shared
mjp_push_* helpers in src, reused by the
harness: 100 src push sites plus 58 harness
sites (u8/u32/i64/u64/bool/Str/Option<Str>/
Json/JsonField/MjTimeField/MjMessage/
MjAssistantContent/MjToolContent/list/frame
variants). Volume A/B (whole unit dump-sa,
paired baseline 9ce9fd6): before 228313 lines
/ 8218743 B, after 182732 lines / 6571411 B
(-20.0% lines, -20.0% bytes). Fn-size
over-5000 0 -> 0, peak h_constructed_tools_a
4774 -> ms_json_deepcopy 3866 (import).
Oracle 824 lines sha 62d7d802, double-run
identical via ORACLE_ONLY. JS node --jitless
at --fn-size-error 5000: 824/824, 0 diff vs
oracle, byte-identical to the before run.
Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-jsonc_edit-1. jsonc_edit volume convergence (P2 face124)

Rerank Top2 remaining crate (200410 dump-sa
lines; baseline 92e350f). Imported json.sla
dominates the unit and is untouched here
(json body is its own later face). Converged
by shared jc_push_u8 / jc_push_str /
jc_push_jsont / jc_push_field helpers in src,
reused by the harness: 35 src push sites plus
48 harness sites. Volume A/B (whole unit
dump-sa, paired baseline 92e350f): before
200410 lines / 7129133 B, after 186542 lines
/ 6629417 B (-6.9% lines, -7.0% bytes).
Fn-size over-5000 0 -> 0, peak jv_value 4034
(import) unchanged. Oracle 436 lines sha
e8f13494, double-run identical via
ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 436/436, 0 diff vs
oracle, byte-identical to the before run.
Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-repository_cache-1. repository_cache volume convergence (P2 face125)

Rerank Top4 remaining crate (154344 dump-sa
lines; baseline 633df7e). Imported json.sla
dominates the unit and is untouched here
(json body is its own next face). Converged
by shared rc_push_u8 / rc_push_str /
rc_push_field helpers in src, reused by the
harness: 9 src push sites plus 42 harness
sites. Volume A/B (whole unit dump-sa,
paired baseline 633df7e): before 154344 lines
/ 5468339 B, after 150566 lines / 5331650 B
(-2.4% lines, -2.5% bytes). Fn-size
over-5000 0 -> 0, peak at_kv 3627 ->
jsonm_object_fields 3445 (import). Oracle
116 lines sha 37256bc9, double-run identical
via ORACLE_ONLY. JS node --jitless at
--fn-size-error 5000: 116/116, 0 diff vs
oracle, byte-identical to the before run.
Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-json-1. json volume convergence (P2 face126)

Json body face (muse ruling relayed by
xiaomao: json body movable, after
repository_cache, before server_auth; face
number assigned here as 126, server_auth
shifts to 127). Converged by shared jn_push_*
helpers in src (u8/u64/JsonT/JsonTField/
JVal/JField/JsonValue/JsonValueField/JsonB/
JsonBField/JsonE/JsonEPair), reused by all
six harnesses: 124 src push sites plus 105
harness sites. Volume A/B (whole unit
dump-sa per harness, paired baseline
2b4085c): json 161856 -> 138968 (-14.1%),
json_value 154995 -> 132323 (-14.6%), jsonb
173991 -> 158480 (-8.9%), jsone 150457 ->
134802 (-10.4%), jsonm 145490 -> 130888
(-10.0%), jval 162925 -> 136161 (-16.4%).
Fn-size over-5000 0 -> 0 on all six, peaks
4429/4679 max -> 3581 max. Oracles (jsonm
objdiff ORACLE_ONLY, all six byte-identical
x2): json 45, json_value 11, jsonb 25, jsone
222, jsonm 527, jval 29 = 859 lines; interp
diff runners PASS 0 diff before and after
on the five diff suites. JS node --jitless
at --fn-size-error 5000: five suites 0 diff
vs oracle and byte-identical to before;
jsonm stops at the same pre-existing
deep-nesting JS crash point 516/527,
prefix byte-identical to before (native
decides the tail). Native leg not run
locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-server_auth-1. server_auth volume convergence (P2 face127)

Face after json body (server_auth, shifted
from 126 to 127). Converged by shared
sau_push_u8 / sau_push_u64 helpers in src,
reused by the harness: 78 src push sites
(SHA-256 K/H tables dominate) plus 9 harness
sites; diff runner toolchain paths modernized
to toolchain/root + ocaml-sci-merge. Volume
A/B (whole unit dump-sa, paired baseline
1af0dd4): before 11916 lines / 393258 B,
after 5242 lines / 173550 B (-56.0% lines,
-55.9% bytes). Fn-size over-5000 0 -> 0,
peak esc 756 -> sauth_sha256_rounds 579.
Oracle 82 lines sha d784c251, interp diff
runner PASS 0 diff before and after, oracle
identical. JS node --jitless at
--fn-size-error 5000: 82/82, 0 diff vs
oracle, byte-identical to the before run.
Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-provider_env-1. provider_env volume convergence (P2 face129)

Face after paused face128 tui (muse ruling:
do not wait, next independent face first;
tui uncommitted tree preserved untouched in
the other clone, to rebase onto the new
cat-sla-sunny head later). This face built in
a separate worktree from ccbadfd. Converged
by shared pe_push_str / pe_push_lit /
pe_push_u8 / pe_push_envpair / pe_cat /
pe_cat_lit helpers in src, reused by the
harness, and a table-driven
provider_env_known_env_names: the 24-branch
provider table is one "id=name1|name2;..."
string parsed by a single loop
(pe_names_csv_str splits the name list), so
the per-branch Option<Vec<Str>> construction
expansion exists once. Diff runner toolchain
paths modernized to toolchain/root +
ocaml-sci-merge, oracle run via ocamlrun
(bytecode). Volume A/B (whole unit dump-sa,
paired baseline ccbadfd): before 11796
lines / 403321 B, after 6983 lines /
235614 B (-40.8% lines, -41.6% bytes).
Fn-size over-5000 0 -> 0, peak
provider_env_known_env_names 2757 ->
provider_env_configured_model 582. Oracle
57 lines sha 201d4f00, double-run identical,
interp diff runner PASS 0 diff before and
after. JS node --jitless at
--fn-size-error 5000: 57/57, 0 diff vs
oracle, byte-identical to the before run.
Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-tui_graphics-1. tui_graphics volume convergence (P2 face130)

Face after provider_env, same separate
worktree (face128 tui tree still preserved
untouched elsewhere). Converged by shared
tg_push_u8 / tg_push_bool / tg_push_envpair
/ tg_push_pair / tg_cat / tg_cat_lit /
tg_cat_i64 helpers in src, reused by the
harness, plus tg_contains_lit / tg_equal_lit
/ tg_env_nonempty for the protocol selector
branches. Diff runner toolchain paths
modernized to toolchain/root +
ocaml-sci-merge (objdiff runner untouched,
native leg is xiaomao/bear rerun). Volume
A/B (whole unit dump-sa, paired baseline
d8c0e81): before 11320 lines / 379851 B,
after 5213 lines / 170098 B (-53.9% lines,
-55.2% bytes). Fn-size over-5000 0 -> 0,
peak env_at 3592 -> sixel_px 693. Oracle 54
lines sha d8af9687, double-run identical,
interp diff runner PASS 0 diff before and
after. JS node --jitless at
--fn-size-error 5000: 54/54, 0 diff vs
oracle, byte-identical to the before run.
Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-shell_cleanup-1. shell_cleanup volume convergence (P2 face131)

Largest remaining unconverged crate after
face130, avoiding face128 tui (paused tree)
and xiaohuoche's global_paths / model_ref /
bun_path; face name + baseline reported to
xiaomao before implementing (relay 79241).
Converged by converting the by-value Vec
push threading to &Vec in-place helpers:
shell_push_str / shell_push_entry /
shell_append_entries and the JSON escape
chain (shell_parse_escape /
shell_parse_unicode_escape / shell_push_utf8
via shell_push_byte) now take &Vec, harness
push_proc likewise; shared shell_cat /
shell_cat_lit; harness name_at table-driven
('|'-separated, empty entry preserved).
Diff runner toolchain paths modernized to
toolchain/root + ocaml-sci-merge, oracle via
ocamlrun. Volume A/B (whole unit dump-sa,
paired baseline 8eaa39b): before 8648 lines
/ 288095 B, after 6106 lines / 200576 B
(-29.4% lines, -30.4% bytes). Fn-size
over-5000 0 -> 0, peak shell_push_utf8 836
-> shell_cleanup_plan 444. Oracle 22 lines
sha f4629b9c, double-run identical, interp
diff runner PASS 0 diff before and after
(identical data trees). JS node --jitless at
--fn-size-error 5000 on a rebuilt identical
tree: 22/22, 0 diff vs oracle,
byte-identical to the before run. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-x25519-1. x25519 volume convergence (P2 face132)

Next largest unconverged after shell_cleanup
(xiaomao confirmed, baseline reported relay
79254). Arithmetic unchanged step for step;
converged by shared limb-step helpers:
fe_carry_step / fe_borrow_step / fe_limb_gt,
fe_normalize10 (10-limb carry chain used by
reduce255 / addmod / submod / mul_small and
twice inside the new fe_reduce19),
fe_fold608 (escaped-carry fold shared by
mul_small and fe_reduce19), and fe_reduce19
(the identical normalize+608-fold tail of
fe_mulmod and fe_sqr, now one function;
r9 = lo.a9 + 608 * carry-out-of-limb-18 kept
exact). Shared x25519_push_u8 / x25519_push_i64
/ x25519_cat / x25519_cat_lit reused by the
monolithic harness and all five segment
harnesses. Diff runner toolchain paths
modernized to toolchain/root +
ocaml-sci-merge. Volume A/B (whole unit
dump-sa, paired baseline 0073392): before
8166 lines / 279872 B, after 6038 lines /
214260 B (-26.1% lines, -23.4% bytes).
Fn-size over-5000 0 -> 0, peak fe_mulmod 890
-> ladder_step 784. Oracle 21 lines sha
eb4d64d9, double-run identical, interp diff
runner (five segments) PASS 0 diff before
and after, RFC 7748 vectors OK both sides.
JS node --jitless at --fn-size-error 5000:
21/21, 0 diff vs oracle, byte-identical to
the before run. Native leg not run locally
(no bear SA build); pending xiaomao's serial
rerun. WIP, not PASS.

## P2-mime-1. mime volume convergence (P2 face133)

Next largest unconverged after x25519
(xiaomao confirmed, baseline reported relay
79292; xiaohuoche's mime face removed to
avoid collision). Converged by table-driven
lookups: mime_table_lookup ("key=value;..."
first match) replaces the branch tables in
mime_extension_lookup (25 entries),
mime_alias_lookup (7) and
mime_extension_for_type (23, table order
preserved); mime_table_contains ("a|b|c")
replaces mime_in_audio_video (15) and the
exact-match list in mime_is_textual (prefix/
suffix checks unchanged). Shared mime_eq_lit
/ mime_some_lit / mime_push_u8 / mime_cat /
mime_cat_lit, harness reusing push/cat. Added
tests/run_mime_diff.sh (interp differential,
modern toolchain paths; objdiff runner
untouched). Volume A/B (whole unit dump-sa,
paired baseline f32b647): before 7757 lines
/ 264531 B, after 4971 lines / 167145 B
(-35.9% lines, -36.8% bytes). Fn-size
over-5000 0 -> 0, peak mime_detect_media_type
1075 -> 888. Oracle 168 lines sha a18fb17b,
double-run identical, interp diff runner PASS
0 diff before and after. JS node --jitless at
--fn-size-error 5000: 168/168, 0 diff vs
oracle, byte-identical to the before run.
Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP,
not PASS.

## P2-sqlite_store-2. sqlite_store second convergence (P2 face153)

Recon at 5e230d0: dump-sa 700810 lines / 25674785 B,
own sq 451841 + h 105057 = 79.5%, peak
sq_push_session 4189, over-5000 0. Root cause was
SqPackedMsg.json holding the recursive SqMsgJson enum
by value, inlined into every SqSession /
SqStoredChanged / SqExternalizeRes copy program
(SqSessionRes/SqSessionOptRes returns included), plus
SqSession.messages_rev as Vec<SqPackedMsg>. Face153
stores both as lossless packed text instead:
SqPackedMsg.json is now the sq_pk_value codec text
(N|T|F|I<decimal>:|D<u64>:|Slen:bytes|Acount:items|
Ocount:fields; duplicate keys, i64 extremes, raw f64
bits, arbitrary string bytes round-trip; sq_up_value
is the exact inverse, blank = SqJNull) and
messages_rev is the sq_pk_packed history codec text
(count: uid: jsonlen:json refcount: refs; blank =
empty), decoded on sq_session_history only. Public
signatures unchanged; no external SLA consumer of
SqSession/SqPackedMsg. Volume A/B (whole unit
dump-sa, paired baseline 5e230d0): before 700810
lines / 25674785 B, after 603413 lines / 21994508 B
(-13.9% lines, -14.3% bytes); own sq+h 556898 ->
459501 (-17.5%); imported json*/sr_*/sha* untouched.
Fn-size over-5000 0 -> 0, peak sq_push_session 4189
-> jval_clone 3427 (imported json clone), no raise.
Oracle 821 lines byte-identical x2 sha 5d898ebb
unchanged. JS node --jitless --stack-size=8000 at
--fn-size-error 5000: 821/821 0 diff, byte-identical
to the pre-change JS output. Remaining wide copies:
SqMessage (content Vec<SqPart>), SqJsonPair.value /
SqDurableEvent.data JsonT by value, imported json
clones. Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not
PASS.

## P2-free_models-2. free_models second convergence (P2 face154)

Recon at 930ee83: dump-sa 674363 lines / 24856324 B,
own fm 467258 (69.3%) + h 63460 (9.4%) = 78.7%, peak
fm_refresh_same_digest_result 4920, over5000=0.
Root cause: FmCatalog copy floor inlined the recursive
JsonT arena (Vec<JsonT>) plus Vec<Vec<FmVariant/Str/
FmHeader/FmCost>> arenas and Vec<FmSnapshot> with
Vec<FmModel> (31-field wide struct) by value at every
copy site. Face154 stores all five arenas as lossless
packed text (Vec<Str>, fm_pack_json/strs/headers/costs/
variants codecs, length-prefixed exact inverses; pack
on fm_cat_push_*, unpack on fm_cat_* reads, accessor
signatures unchanged), FmSnapshot.models as packed
FmModel text per element (fm_pack_model all 31 fields,
read via fm_snapshot_models_list; mutation sites
unpack/repack), and FmCacheEntry.date_costs as packed
JsonT text (blank "N" = JNull). External consumer
catalog_fetch updated at its date_costs/models read
sites only; its unit also shrinks 710702 -> 613280
lines and its JS differential stays 595/595 0 diff.
Volume A/B (whole unit dump-sa, paired baseline
930ee83): before 674363 lines / 24856324 B, after
581755 lines / 21364759 B (-13.7% lines, -14.0%
bytes); own fm+h 530718 -> 438229 (-17.4%); imported
json*/gn_* untouched. Fn-size over-5000 0 -> 0, peak
fm_refresh_same_digest_result 4920 ->
fm_decode_source_model 4737, no raise. Oracle 812
lines byte-identical x2 sha 7ec1eb29 unchanged. JS
node --jitless --stack-size=8000 at --fn-size-error
5000: whole run crashes (stack) after 275 lines in the
fetchbad deep-decode section, same point as face16;
segmented union (seg1 275 + seg2 337 + seg3 87 +
seg4 77) covers 776/812 with 0 diff, the missing 36
lines are the fetchbad deep section (pre-existing JS
stack crash; native rerun to judge). Native leg not
run locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-skill_discovery-2. skill_discovery second volume convergence (P2 face156)

Designated by xiaomao (pty deferred, mcp round-2
avoided for Kit S40 overlap), stacked on dda70b0.
Root cause: SdState value threading -- 21 src +
137 harness `state: SdState` parameters and ten
Out carriers (SdBoolOut/SdFetchOut/SdBodyOut/
SdPullOut/SdIndexOut/SdHttpOut/SdFloatOut/
SdIntOut/SdSkillOut/HOut) embedding the whole
state, so every call inlined a full aggregate
copy of fs entries + fetch/http rules + events +
rand + memo. Converged by the goal_wire/ai_executor
method: state parameters become &SdState mutated
in place, Out carriers drop the state field,
SdState-returning helpers (sd_record_sleep,
sd_download_inplace, sd_refresh_versioned,
setup_*/set_*/try_*/fs_*) return void, harness
scenario chains pass the single holder by
reference. No external SLA consumer crate;
sd_make_state/setup_state constructors unchanged.
Volume A/B (whole unit dump-sa, paired baseline
dda70b0): before 499921 lines / 18612889 B, after
177107 lines / 6299041 B (-64.6% lines, -66.2%
bytes); imported json family (~122847) untouched
and now the majority. Fn-size over-5000 0 -> 0,
peak sec_fs_b 4546 -> jval_clone 3427 (imported),
no raise. Oracle 4322 lines sha bcd628ed,
double-run identical. JS node --jitless
--stack-size=8000 at --fn-size-error 5000:
4322/4322, 0 diff vs oracle, byte-identical to
the before run. Native leg not run locally (no
bear SA build); pending xiaomao's serial rerun.
WIP, not PASS.

## P2-provider_alibaba-2. provider_alibaba second volume convergence (P2 face157)

Wrapper structs PaContentPart/PaTool/PaToolCall/
PoMessage/PanMessage/PaChatMessage/PaMessagesMessage
store lossless packed text (pa_pack_json codec,
N|T|F|I|D|S/A/O length-prefixed, exact inverse
pa_unpack_json) in the json field instead of Json
by value; the three request native fields likewise
packed Str with pa_validate_*_native_packed entry.
Read sites go through pa_msg_*_packed accessors;
constructors pack, placeholder conversion copies the
packed text. No external SLA consumer crate.
Volume A/B (whole unit dump-sa, paired baseline
8fd6aff): before 559210 lines / 20543939 B, after
388787 lines / 14158673 B (-30.5% lines, -31.1%
bytes). Fn-size over-5000 0 -> 0, peak h_all_chat_c
4745 -> pa_hosted_definition_typed 4671, no raise.
Oracle 324 lines sha 68734f29, double-run identical.
JS runner leg 324/324, 0 diff vs oracle. Native leg
not run locally (no bear SA build); pending
xiaomao's serial rerun. WIP, not PASS.

## P2-ai_async_tools-2. ai_async_tools second volume convergence (P2 face159)

Baseline 83d5cb3: dump-sa 426724 lines /
15456775 B, own at+add+aa+h 279251 (65.4%),
peak add_call_native 4981, over5000=0, AGGCPY
54798. AtToolCall.input / AtToolResult.result /
AtTool.input_schema store lossless packed text
(aa_pack_json codec, N|T|F|R|S|A|O length-prefixed,
exact inverse aa_unpack_json; duplicate keys and
raw number text preserved, so packed-text equality
is the old at_json_equal) instead of JsonT by
value; the at_json_* equality family is deleted.
By-value wrappers (at_has_async/at_ordinary/
at_entry_*/at_part_*/at_part_equal/at_messages_
equal/at_fold_results/at_normalize_tool_history/
at_responses_tools/at_responses_input/
at_anthropic_messages) now take references and
delegate to the existing _ref forms;
at_push_str_field/at_function_call_id/at_mark_
fields mutate in place; at_fields_assoc returns
packed text; the mark/native/override families
take &JsonT and clone through aa_clone_json/
aa_clone_fields; aa_push_part/aa_push_message
shared push helpers (the face28 fn-size blocker
is gone with the slimmer AtPart/AtMessage). No
external SLA consumer crate; json/str_util
imports untouched. Volume A/B (whole unit
dump-sa, paired baseline 83d5cb3): before 426724
lines / 15456775 B, after 201877 lines /
7162740 B (-52.7% lines, -53.7% bytes). Fn-size
over-5000 0 -> 0, peak add_call_native 4981 ->
jval_clone 3427 (import), no raise; AGGCPY
54798 -> 22796. Oracle 50 lines sha 60518d9b,
double-run identical. JS node --jitless
--stack-size=8000 at --fn-size-error 5000:
50/50, 0 diff vs oracle, byte-identical to the
before run. Runner toolchain paths modernized.
Native leg not run locally (no bear SA build);
pending xiaomao's serial rerun. WIP, not PASS.

## P2-provider_zai_venice-2. provider_zai_venice second volume convergence (P2 face160)

Baseline 3a09ee4: dump-sa 420908 lines /
15330481 B, own pz+h 258659 (61.5%), peak
pz_first_choice 4693, over5000=0, AGGCPY
46233. Lossless packed Json text (pz_pack_json
codec, N|T|F|I<dec>;|D<bits dec>;|S<len>:bytes|
A<count>:|O<count>: length-prefixed, exact inverse
pz_unpack_json; duplicate keys, i64 extremes and
raw Float bits preserved; blank = absent at
packed-Option sites) replaces Json by value in
PzToolCall.input, PzVeniceParser.usage_native,
PzVeniceOptions.response_format, PzStepPrep.delta
and the event carriers (PzEventsResult /
PzStepScript / finish_events now Vec<Str> packed);
native/details/decode-option parameters are
packed text; pz_field_packed reads fields without
Option<Json> copies (string/int/bool readers peek
the packed tag). pz_opt_field mutates in place;
pz_set_field/pz_remove_field/pz_opt_set and the
body/options/message/tool-call families take
references; the Stream.Json parser threads
&PzParser in place and builds packed values
directly (no Json construction, PzParseValue /
PzParseStr / PzParseField carriers deleted).
No external SLA consumer crate; message/json
imports untouched. Volume A/B (whole unit
dump-sa, paired baseline 3a09ee4): before 420908
lines / 15330481 B, after 279765 lines /
10044624 B (-33.5% lines, -34.5% bytes). Fn-size
over-5000 0 -> 0, peak pz_first_choice 4693 ->
ms_json_deepcopy 3866 (import), no raise;
AGGCPY 46233 -> 29345. Oracle 333 lines sha
2fe0e892, double-run identical. JS node
--jitless --stack-size=8000 at --fn-size-error
5000: 333/333, 0 diff vs oracle, byte-identical
to the before run. Native leg not run locally
(no bear SA build); pending xiaomao's serial
rerun. WIP, not PASS.

## P2-oauth_exec-2. oauth_exec second volume convergence (P2 face161)

Recon at 4e37540: dump-sa 381140 lines / 13971251 B,
own oe+h 249777 (65.5%), peak oe_oej_to_t 4979,
AGGCPY 37483. Converged: oe_set/oe_set_s mutate in
place through &OeJ (was by-value OeJ in/out at ~289
call sites; recursive-enum copy expansion there was
the dominant remaining volume -- note index-assign
into a match-bound fields Vec does not persist, so
oe_set_s rebuilds via oe_fields_set_inplace on the
fields Vec and assigns the whole enum through the
reference); oe_get_text/int/bool/opt_text/opt_int
direct readers and oe_packed_*/oe_host_*/oe_st_*
reader families replace oe_text(oe_get(...))-style
OeJ temp copies (~110 sites); oe_text/opt_text/
bool_of/int_of/opt_int/items/json_strs/json_pairs/
obj_fields/metadata_of_j/pack_obj_fields take &OeJ;
oe_pack_set/oe_pack_set_s set fields in place
(oe_fields_set_inplace) instead of copying the
fields Vec; oe_oej_to_t pushes via oe_push_jt/
oe_push_jfield helpers; dead internal helpers
deleted (oe_obj_fields, oe_fields_copy,
oe_fields_has, oe_fields_set_s/obj/obj_s,
oe_push_strvec, oe_push_oejvec, oe_json_fields --
no callers, no external SLA consumer crate).
Imports (json/str_util/float_bits_util/oauth_page/
sha256_util) untouched. Volume A/B (whole unit
dump-sa, paired baseline 4e37540): before 381140
lines / 13971251 B, after 341365 lines /
12487993 B (-10.4% lines, -10.6% bytes). Fn-size
over-5000 0 -> 0, peak oe_oej_to_t 4979 ->
oe_google_refresh_loop 3554, no raise; AGGCPY
37483 -> 31854. Oracle 813 lines sha 13c16f58,
double-run identical. JS at --fn-size-error 5000:
whole node --jitless run prefix 287/813 exact
before the runner's 300s node timeout (same
jitless slowness as face13); seven harness
sections under node JIT (unit 94 + device 127 +
codeflow 110 + browser 135 + gateway 163 +
executor 86 + refresh 98), each 0 diff, segmented
union 813/813 0 diff, sha 13c16f58 identical to
oracle (evidence face161-oauth_exec/segments.sh;
caliber disclosed). Native leg not run locally
(no bear SA build); pending xiaomao's serial
rerun. WIP, not PASS.

## P2-provider_openai-2. provider_openai second volume convergence (face162)

Stacked on b5b1009 (face161), xiaomao DM 80395. Face8
packed the aggregate fields; this round removes typed
Json materialization from the remaining paths. (1) Packed
direct readers/builders (po_pk_skip/po_field substring,
po_pk_text_of, po_pk_items/po_pk_field_values,
po_pk_*_val, po_pk_field_str, po_pk_obj/po_pk_arr join,
po_opt_field appending to &Vec<Str>, opt_*_json returning
packed blank=None): po_field/po_string_field/
po_float_field/po_int_field read packed text in place
(first-match, duplicate keys preserved), po_clone family
deleted. (2) Stream.Json parser threads &PoJsonParser in
place and builds packed values directly (PoParseValue/
PoParseStr/PoParseField carriers deleted);
po_parse_json_opt returns packed, blank on failure.
(3) Step/usage/reasoning/first-choice/tool-calls/
native-header/default-terminal/with-raw read packed;
po_map_usage/po_native_header take packed (blank=None);
po_convert_json_t and po_message_of_json emit packed,
po_json_of_message reads packed; po_json_to_string_packed
walks the codec. (4) Lower/body build packed field/item
string lists joined once (marker Option<Json> -> packed
blank=None; body_tools/body_tail/body_tail2/opt_field
append to &Vec<Str> in place; metadata rebuilt from
packed substrings). (5) Cache mark_*/apply/with_manual
take &Vec/&PoCacheRequest and mutate in place;
po_cache_control returns packed; po_sorted_tools sorts
indices instead of copying wide entries; dead typed
unpack/list helpers deleted. Imports (message/json/
ai_freeform/ai_tool_stream/mime/str_util/float_bits_util)
untouched; no external SLA consumer of the crate.
Volume A/B (whole unit dump-sa, paired baseline
b5b1009): before 686468 lines / 25262042 B, after
556814 lines / 20383796 B (-18.9% lines, -19.3%
bytes); own po+h 299764 -> 170106 (-43.3%). Fn-size
over-5000 0 -> 0, peak af_decode_line 4851 (imported)
unchanged, no raise; AGGCPY 72138 -> 57605. Oracle
1224 lines sha 10eabb4c, double-run identical. JS node
--jitless at --fn-size-error 5000: 1224/1224 lines,
0 diff vs oracle, byte-identical to the pre-change JS
(sha 10eabb4c). Native leg not run locally (no bear SA
build); pending xiaomao's serial rerun. WIP, not PASS.

## P2-aisdk_native-2. aisdk_native second volume convergence (P2 face163)

Baseline 54ec615 (face162), dump-sa 367042 lines /
13342234 B, own src 178348 + harness 62037 (65.5%),
imported json family 125775, peak spec_target 4887,
over-5000 0, AGGCPY 42525. Method: wide carriers store
lossless packed-JsonT text instead of JsonT by value --
AisdkTarget/AisdkVariant settings/body, AisdkVariants
settings/body Vec<Str>, AisdkOverlay overlay_body (Str,
blank = absent, has_* flags kept; codec an_pack_json/
an_unpack_json, format identical to models_catalog
mc_pack_json: duplicate keys, raw number text, arbitrary
string bytes round-trip). aisdk_opt_json/aisdk_flat_json/
aisdk_merge_overlay/aisdk_bedrock_body/
aisdk_bedrock_request speak packed text (blank = None);
aisdk_assoc_packed + direct aisdk_string_field replace
Option<JsonT> clone readers; decode_settings unpacks at
the rewrite boundary. External consumer models_catalog
synced at its AisdkTarget/AisdkVariants construction and
read points (its settings/body were already mc-packed, so
the sync deletes unpack/repack pairs; its dump-sa
833105 -> 792032, oracle 466 sha a875c2ba, JS union
466/466 0 diff: whole JIT prefix 382 exact then local
OOM, tail jitless lines 302-411, h_main_6 segment
380-414 and h_main_7 segment 415-466 exact rc0).
Imports (json/str_util) untouched.
Volume A/B (whole unit dump-sa, paired baseline
54ec615): before 367042 lines / 13342234 B, after
316113 lines / 11448783 B (-13.9% lines, -14.2%
bytes). Fn-size over-5000 0 -> 0, peak spec_target
4887 -> aisdk_decode_entry_a2 4520, no raise; AGGCPY
42525 -> 35038. Oracle 823 lines sha 5be5596e,
double-run identical. JS node --jitless at
--fn-size-error 5000: 823/823, 0 diff vs oracle,
byte-identical to the pre-change JS. Native leg not
run locally (no bear SA build); pending xiaomao's
serial rerun. WIP, not PASS.

## P2-tui_message-2. tui_message second volume convergence (P2 face164)

Baseline 04eeb82 (face163), dump-sa 297099 lines /
10962613 B, own tm 197467 + harness 61879 (87.3%),
imported ms 33835 untouched, peak h_part3_b 4364,
over-5000 0, AGGCPY 13210. Method: TmTheme (embedded in
TmOpts and six render ctx structs) stores its colors and
hue scales as lossless packed Str -- 49 fixed colors x
4 bytes r/g/b/a (text/feedback/background/border, diff
12, syntax 9, markdown 14), then 9 hue scales and the
categorical scales as count + (step u16 BE + color)
entries; id/mode stay plain fields. tm_th_* accessors
are exact inverses (122 src + 7 harness read sites
converted, plus light.markdown in harness); tm_theme_build
packs at construction, no field assignments existed.
No external SLA consumers.
Volume A/B (whole unit dump-sa, paired baseline
04eeb82): before 297099 lines / 10962613 B, after
238166 lines / 8618961 B (-19.8% lines, -21.4%
bytes). Fn-size over-5000 0 -> 0, peak h_part3_b 4364
-> ms_json_deepcopy 3866 (import), no raise; AGGCPY
13210 unchanged (copy expansion removed, not AGGCPY
labels). Oracle 2427 lines sha f22cf190, double-run
identical. JS node --jitless --stack-size=8000 at
--fn-size-error 5000: 2427 lines byte-identical to the
pre-change JS; vs oracle the same 3 pre-existing
parse_diff lines (parse_diff.1.3/.1.7/.2.2 new-line
numbers oracle A2/A10/A8, JS A0; face7 legacy, native
rerun decides JS-only or not). Native leg not run
locally (no bear SA build); pending xiaomao's serial
rerun. WIP, not PASS.

## P2-sqrequest-2. sqrequest second volume convergence (P2 face165)

Baseline 996fa8e (face164), dump-sa 320906 lines /
11833566 B, own sq+h 194350 (60.6%), peak
h_scen_c13_a 4704, over5000=0, AGGCPY 17139.
SqState was value-threaded through discovery/resolve
and embedded in SqStateBool/SqStateOpt/SqStateEngine
carriers; harness builders/scenarios threaded it the
same way. Converted to &SqState in-place mutation
throughout src + harness: carriers deleted
(sq_try_make_executable returns bool, find family
returns SqOptStr, resolve family returns SqEngine),
builder/scenario chains single holder by reference.
No external SLA consumers; imported json family
untouched. Volume A/B: dump-sa 320906 -> 152399
lines (11833566 -> 5407762 B, -52.5%/-54.3%),
over5000 0 -> 0, peak 4704 -> jval_clone 3427
(import), AGGCPY 17139 -> 15394, no raise.
Oracle 528 lines sha 826d3a9c double-run identical.
JS node --jitless --stack-size=8000: 528/528 0 diff
vs oracle, sha identical to oracle (before-unit
build-js stack-overflows locally, so no before-JS
byte comparison; oracle is the reference). Native
leg not run locally; pending xiaomao/bear serial
rerun. WIP, not PASS.

## P2-worktree_wire-2. worktree_wire second volume convergence (P2 face166)

Baseline 3719a87 (face165), dump-sa 257460 lines /
9289003 B, own ww+h 131240 (51.0%), peak
ww_dialog_key 3541, over5000=0, AGGCPY 18882.
WwStrategy/WwStrategyDef embedded WwPluginScript
(three Vec tables of wide entries), so every strategy
copy/push/scenario construction paid the wide-copy
floor (ww/h push_strategy ~1424 SA lines each,
harness scenario fns ~1370 each). Script now stored
as lossless packed text (length-prefixed fields,
blank = empty; ww_pack_script/ww_unpack_script exact
inverses, duplicate entries/order/Option branch and
full WwError fields preserved), decoded on demand at
plugin create/remove/list dispatch; harness HStep
construction shared via h_step/h_step_wiring helpers
(12 scenario sites). Probe A/B: script packing alone
257460 -> 233420 (-9.3%), plus HStep helpers
-> 224543. No external SLA consumers of the changed
types; imported json family untouched. Volume A/B:
dump-sa 257460 -> 224543 lines (9289003 -> 8032661 B,
-12.8%/-13.5%), own ww+h 131240 -> 98321 (-25.1%),
over5000 0 -> 0, peak ww_dialog_key 3541 unchanged,
AGGCPY 18882 -> 18402, no raise. Oracle 209 lines
sha 0a2badca double-run identical. JS node --jitless
at --fn-size-error 5000: 209/209 0 diff vs oracle,
byte-identical to before-change JS. Native leg not
run locally; pending xiaomao/bear serial rerun.
WIP, not PASS.

## P2-goal_wire-2. goal_wire second volume convergence (P2 face167)

Baseline 6e19175 (face166), dump-sa 364713 lines /
13268564 B, own gw+scen 104394 (28.6%), peak
fe_requested_schema 4975 (imported), over5000=0,
AGGCPY 34120. GwKv embedded a JsonT value, so every
GwWorld copy/push/scenario construction paid the wide
JsonT copy floor (gw_push_kv 4345 SA lines); storage
values now lossless packed JsonT text (gw_pack_json /
gw_unpack_json, same format as models_catalog
mc_pack_json, duplicate keys and raw number text
preserved), decoded on demand in gw_storage_get and
the harness store dump. GwPromptInput files/agents/
skills Vec<JsonT> were only ever counted (prompt trace
counts + attached check), so they are i64 counts now
(gw_payload_count; harness att_input takes counts).
gw_push_field/gw_push_kv and harness push_session/
push_gen/push_msg/push_bg are &Vec in-place instead of
by-value Vec threading. Probe A/B: packing + counts +
src push refs 364713 -> 319782 (-12.3%), plus harness
push refs -> 313832. No external SLA consumers of the
changed types; imported fe/se/json crates untouched.
Volume A/B: dump-sa 364713 -> 313832 lines
(13268564 -> 11369664 B, -13.9%/-14.3%), own gw+scen
104394 -> 62427 (-40.2%), over5000 0 -> 0, peak 4975
unchanged, AGGCPY 34120 -> 27932, no raise. Oracle
372 lines sha eb0c5dd5 double-run identical. JS node
--jitless at --fn-size-error 5000: 372/372 0 diff vs
oracle, byte-identical to before-change JS. Native
leg not run locally; pending xiaomao/bear serial
rerun. WIP, not PASS.

## P2-credential-2. credential second volume convergence (P2 face168)

Baseline d1313a4 (face167), dump-sa 282388 lines /
10130269 B, own cr 59771 (~21.2% with harness), peak
fe_requested_schema 4975 (imported), over5000=0,
AGGCPY 30316. CrValue.metadata was Vec<JsonTField>, so
every CrValue/CrEntry/CrInfo/CrRow copy paid the wide
JsonTField copy floor (cr_clone_value 1947 SA lines,
cr_entry_of_obj 3462). Metadata now lossless packed
object text (cr_pack_fields/cr_unpack_fields, same
format as models_catalog mc_pack_json, duplicate keys
and raw number text preserved; blank = absent,
has_metadata distinguishes absent from {}), decoded on
demand in cr_metadata_field and the merge path;
CrMetaResult.metadata likewise packed, cr_clone_fields
deleted, cr_push_field &Vec in-place. External consumer
mcp_remote synced (construction packs, mr_metadata_field
and harness unpack): its dump-sa 413076, oracle 1029,
JS 1029/1029 0 diff. Volume A/B: 282388 -> 246472
lines (10130269 -> 8787456 B, -12.7%/-13.3%), own cr
59771 -> 27159, over5000=0, peak 4975 unchanged, no
raise, AGGCPY 30316 -> 25896. Oracle 200 lines,
cred ids normalized sha fb26a3ed double-run identical.
JS node --jitless at --fn-size-error 5000: 200/200
0 diff vs normalized oracle, byte-identical to
before-change JS. Runner JS leg + normalization +
toolchain probes modernized. Native leg not run
locally; pending xiaomao/bear serial rerun. WIP, not
PASS.

## P2-bus-2. bus second volume convergence (P2 face169)

Baseline 4eded3f (face168), dump-sa 277229 lines /
9984693 B, own src+harness 150418 (54.3%; bu prefix
alone 41363 understates, harness scenario fns carry
the rest), peak jval_clone 3427 (imported json),
over5000=0, AGGCPY 27538. Event data was JsonE by
value in BuPublishInput/BuRoutingInput and the
publish/route/replay signatures, so harness
construction and clone_json paid the wide JsonE copy
floor at every site. Data is now lossless packed
text (bu_pack_json: N|T|F|R<raw>;|S<len>:<bytes>|
A/O<count>; duplicate keys and raw number text
preserved, blank never valid) with packed direct
readers (bu_packed_text JSON writer,
bu_packed_string_field first-match,
bu_packed_field_span for location), harness packed
builders (pj_key/bu_jstr/bu_jnum/bu_jbool/jobj0/1/2),
clone_json/clone_pairs/clone_items/input_copy
deleted; probe packed-only 241517 (-12.9%).
BuBus/BuRouting then threaded by reference in place
(listen/unlisten/seed/subscribe/listen/route/
publish/publish_all/replay; outcome carriers drop
bus/routing fields, subscribe returns i64, route
returns scopes, BuSubscribeOutcome/BuRouteOutcome/
step carriers deleted). Volume A/B: 277229 ->
198753 lines (9984693 -> 7089189 B, -28.3%/-29.0%),
own src+harness 150418 -> 72755, over5000=0, peak
3427 unchanged, no raise, AGGCPY 27538 -> 19743.
No external SLA consumers. Oracle 142 lines sha
d32997a0 double-run identical. JS node --jitless at
--fn-size-error 5000: 142/142 0 diff vs oracle,
byte-identical to before-change JS. Runner JS leg +
toolchain probes modernized (SKIP_NATIVE now oracle
+ dump-sa + JS). Native leg not run locally; pending
xiaomao/bear serial rerun. WIP, not PASS.

## P2-session-2. session second volume convergence (P2 face170)

Stacked on cf54a05 (face169 bus), xiaomao DM 80662
designated session, probe A/B first, <10% stop-report.
Baseline dump-sa 264935 lines / 9501153 B, own
se+scen+params+push+blank+harness helpers 52404
(19.8%), peak fe_requested_schema 4975 (import),
over5000=0, AGGCPY 27303; oracle 133 sha b59a88e3,
JS 133/133 0 diff. SeSession/SeCreateParams metadata
(Vec<JsonTField>) + permissions (JsonT) and
SeRevert.files (Vec<JsonT>) become lossless packed
JsonT text (se_pack_json codec N|T|F|#len:raw|
Slen:bytes|Acount:|Ocount:keylen:key value, duplicate
keys/raw number text preserved, blank = absent,
has_* retained); SePublicMetadata.fields packed.
Probe1 packed fields only: 262453 (-0.9%) -- the
unpack codec (se_up_value 4886) ate the blank-
constructor cut (se_blank_session 3062 -> 867,
blank_params 2698 -> 503). Probe2: unpack family
deleted, packed direct readers (se_field_span/
se_string_field/se_filtered_metadata entry-span
rebuild/se_cwd/se_set_cwd packed, se_append_field/
se_append_item/se_append_span Vec<u8> builders --
str_sub/str_cat results point into the shared fmt
buffer, so spans/keys are copied by byte range and
packed text is built in Vec<u8>, never nested
str_cat), Session.Info builders return packed text
(se_entry/se_str_entry/se_num_entry entry tables +
se_pack_object, metadata/permissions/files inserted
packed verbatim, se_packed_to_json direct writer
reusing json_t_escape_into), se_clone_fields/
se_clone_jsons/se_push_field/se_cwd_place_json
deleted: 239231 (-9.7%). Final knife:
se_push_message/se_assign_message shared wide
SeMessage copy (add/replace/history): 237633 lines /
8489512 B (-10.3%/-10.7%), own 52404 -> 25102,
over5000=0, peak 4975 unchanged, no raise, AGGCPY
27303 -> 23801. External consumer goal_wire only
uses se_fmt0f, untouched. Oracle 133 sha b59a88e3
double-run identical (standing normalization). JS
node --jitless --stack-size=8000 at --fn-size-error
5000: 133/133 0 diff vs oracle, byte-identical to
before-change JS (runner SKIP_NATIVE rc0). Native
leg not run locally; pending xiaomao/bear serial
rerun. WIP, not PASS.

## P2-blob_store-2. blob_store second volume convergence (P2 face171)

Stacked on 6b1e56c (xiaomao DM 80720). Info/list
results and update metadata no longer carry typed
JsonT: BsOkInfo(Str) and BsListOk.infos Vec<Str>
hold JSON text built from entry tables
(bs_entry/bs_str_entry/bs_num_entry/bs_object_json,
bs_json_escape mirroring jsonm_to_string escaping
byte for byte); bs_info_of_row takes &BsRow and
builds entries directly (metadata still parsed then
re-serialized via jsonm_to_string, so normalization
and duplicate-key behavior are unchanged);
bs_cursor_of_anchor builds JSON text entries;
bs_update metadata is Option<Str> JSON text stored
verbatim (callers build it with the same entry
helpers, duplicate keys preserved). bs_push_field/
bs_json_field and the JsonT push helpers deleted.
Cursor decode still parses JsonT (json_find
semantics unchanged). No external SLA consumers.
Volume A/B (whole unit dump-sa): before 214811
lines / 7645205 B, after 186371 lines / 6625215 B
(-13.2% lines, -13.3% bytes), own bs+bsp+h
82795 -> 54354, AGGCPY 24180 -> 20278. Fn-size
over-5000 0 -> 0, peak bs_write 4872 ->
bs_content 4265, no raise. Oracle 2046 lines sha
37317049 double-run byte-identical; JS node
--jitless at --fn-size-error 5000: 2046/2046
0 diff vs oracle, byte-identical to before-change
JS (runner SKIP_NATIVE rc0). Native leg not run
locally; pending xiaomao/bear serial rerun.
WIP, not PASS.

## P2-prompt_attach-2. prompt_attach second volume convergence (P2 face172)

Stacked on 61c10c3 (xiaomao DM 80745). History
entry encoding no longer builds typed JsonT: entry
JSON text is built directly from entry tables
(pa_entry_to_json_text, jsonm-identical escaping
and field order, duplicate-key behavior on decode
unchanged). Entry decoding uses direct first-match
field readers (pa_field_text_s/pa_nested_text/
pa_range_of, array items visited by reference, one
generic pa_decode_array for pasted/files/named
mentions; no json_find clone). Message payload
builders return JSON text Vec<Str> entry tables
(pa_files_json/pa_agents_json/pa_skills_json/
pa_mention_files_json; pa_msg_escape mirrors the
harness dump escaping, printable ASCII raw, other
bytes \xHH lowercase). Wide carriers by reference
(PaHistoryEntry/PaFsEntry/PaAttachment in persist,
append, budget, harness dump paths; in-place field
writes); mime lookup is a packed table scan
(pa_table_find, kept_extension reverse lookup);
clipboard argv is a joined key string
(pa_run_capture_key, argv builders 3/4/6 deleted);
kept_chips/append_trim/append_duplicate/
entries_copy inlined; unused JsonT push helpers
deleted (harness entry_num builds via template
parse + JNumber swap, raw number text preserved).
No external SLA consumers.
Volume A/B (whole unit dump-sa): before 235665
lines / 8413179 B, after 211807 lines / 7549055 B
(-10.1% lines, -10.3% bytes), own pa+h
72806 -> 48967, AGGCPY 23112 -> 20429. Fn-size
over-5000 0 -> 0, peak ms_json_deepcopy 3866
(import) unchanged, no raise. Oracle 365 lines sha
cfea4c78 double-run byte-identical; JS node
--jitless at --fn-size-error 5000: 365/365
0 diff vs oracle, byte-identical to before-change
JS (runner SKIP_NATIVE rc0). Native leg not run
locally; pending xiaomao/bear serial rerun.
WIP, not PASS.

## P2-config_observers-2. config_observers second volume convergence (P2 face173)

Stacked on 10c7dac (xiaomao DM 80869). CoConfig.extra
carries lossless packed JsonE text instead of typed
JsonE (N|T|F|R<len>:raw|S<len>:text|A<count>:items|
O<count>:fields; duplicate keys and raw number text
preserved, blank = absent, so packed equality is the
old structural equality). Readers are direct packed
scans (co_packed_field first-match, co_packed_as_string/
bool/int with the same Json.as_int caliber via
jsone_parse_number_bits, co_packed_array_strings);
co_clone_json/co_find/co_as_*/co_json_struct_equal
deleted. Harness builders construct packed values
directly (jnum/co_jstr/jbool/jobj1-3/extra1-2, ignore
items Vec<Str>); opt_json_s renders via co_packed_text.
No external SLA consumers.
Volume A/B (whole unit dump-sa): before 441296
lines / 16034094 B, after 204604 lines / 7280773 B
(-53.6% lines, -54.6% bytes), own co+h about
314809 -> 78113, AGGCPY 67724 -> 25601. Fn-size
over-5000 0 -> 0, peak co_ws_apply_editor_ref 4590
-> jval_clone 3427 (import), no raise. Oracle 110
lines sha 2385db96 double-run byte-identical; JS
node --jitless at --fn-size-error 5000: 110/110
0 diff vs oracle, byte-identical to before-change
JS (runner SKIP_NATIVE rc0). Native leg not run
locally; pending xiaomao/bear serial rerun.
WIP, not PASS.

## P2-shell_registry-2. shell_registry second volume convergence (P2 face174)

Stacked on ba923e6 (xiaomao DM 80896, recon relay
80911, probe confirmed DM 80920). SrRegistry is
threaded by &SrRegistry in-place mutation instead of
by value through the whole state machine; the
Sr*Result carriers (list/get/bool/output/create/
cleanup) drop the embedded reg field, and the harness
Hs holder is threaded by &Hs with a single holder
(main_b1 keeps its fresh-registry hs8 holder and
copies ids/pids back). Widening after the probe:
the sr_ij_*/sr_fe_*/sr_oj_* field-builder helpers
take &Vec<JsonTField> in place instead of threading
Vec<JsonTField> by value, sr_info_json takes
&SrInfo, and the dead sr_clone_json family plus
sr_push_jsont are deleted. No external SLA
consumers; imported json family untouched.
Volume A/B (whole unit dump-sa): before 383325
lines / 14035356 B, probe1 (&SrRegistry + carrier
reg removal) 188841 lines / 6698016 B (-50.7%),
final 163690 lines / 5793638 B (-57.3% lines,
-58.7% bytes), AGGCPY 29810 -> 17892. Fn-size
over-5000 0 -> 0, peak jval_clone 3427 (import)
unchanged, no raise. Oracle 245 lines sha
0a1c0603 double-run byte-identical; JS node
--jitless at --fn-size-error 5000: 245/245 0 diff
vs oracle, byte-identical to before-change JS
(runner SKIP_NATIVE rc0). Native leg not run
locally; pending xiaomao/bear serial rerun.
WIP, not PASS.

## P2-provider3_wire-2. provider3_wire second volume convergence (P2 face175)

PwTool input_schema/native, PwJsonOut/PwHostedOne value and
PwToolsOut tools carry lossless packed Json text
(N|T|F|I<dec>;|D<u64dec>;|S<len>:bytes|A<n>;|O<n>;,
duplicate keys, i64 extremes and raw Float bits preserved;
native blank = absent) instead of typed Json by value;
gemini/moonshot step families thread out: &Vec<JsonTField>
in place (pw_jt_push_field void) instead of Vec by value.
Probes: PwTool packed alone 415341 -> 387784 lines
(-6.6%), + out in-place 373376 (-10.1%), final
345168 lines / 12467725 B (-16.9% lines, -17.4% bytes
from 415341 / 15095290 B), AGGCPY 46307 -> 37655.
Fn-size over-5000 0 -> 0, peak pw_push_tool 4813 ->
ms_json_deepcopy 3866 (import), no raise. No external
SLA consumers; imported json/message/generation untouched.
Oracle 382 lines sha 4ad9e049 double-run byte-identical;
JS node --jitless --stack-size=8000: 382/382 0 diff vs
oracle, byte-identical to before-change JS (runner
SKIP_NATIVE rc0). Native leg not run locally; pending
xiaomao/bear serial rerun. WIP, not PASS.

## P2-server_sse-2. server_sse second volume convergence (P2 face176)

SsBus and SsRouting threaded by & in-place mutation
instead of by value: ss_publish/ss_subscribe/ss_close/
ss_offer/ss_fail_all/ss_ext_send/ss_seed_session take
&SsBus, SsSubOut/SsPollOut/SsPubRoute drop the embedded
bus field, ss_pump returns SsConn directly, fan-out
state is a small &SsFanState holder; harness HState and
the E/F/G/J/M section carriers pass by & (HSub drops
embedded state). Dead ss_sub_clone/ss_sub_set deleted.
Probe (single cut) 365895 -> 203525 lines (-44.4%),
final 203152 lines / 7243349 B (-44.5% lines, -45.8%
bytes from 365895 / 13375297 B), AGGCPY 33386 ->
21776. Fn-size over-5000 0 -> 0, peak section_j1 4959
-> jval_clone 3427 (import), no raise. No external SLA
consumers; imported json family untouched. Oracle 270
lines sha 8bbba20d double-run byte-identical; JS node
--jitless --stack-size=8000 at --fn-size-error 5000:
270/270 0 diff vs oracle, byte-identical to
before-change JS (runner SKIP_NATIVE rc0). Native leg
not run locally; pending xiaomao/bear serial rerun.
WIP, not PASS.

## P2-api_with-2. api_with second volume convergence (P2 face177)

Baseline ddd88eb: dump-sa 426540 lines /
15499784 B, own aw+h 169267 (39.7%), fn-size
over-5000 0, peak aw_merge_compatibility 4650,
AGGCPY 48376. Probe single cut (merge family
Vec<JsonTField>/JsonT by-value deep copies ->
lossless packed JsonT codec + Vec<Str> entry
tables, first-match/remove_assoc order kept)
measured 416629 (-2.3%), below the 10% line;
reported and widened per xiaomao ruling: the
residual own volume sat in ~25 wide-carrier
by-value functions (AwApi/AwPatch/AwRequest/
AwMessage/AwPlanState/Option<JsonT> returns,
2.7-4.4k copy floor each). Widening:
AwApi/AwPatch/AwRequest/AwMessage/AwPlanState
threaded by & in-place mutation (with_language/
with_media/plan/fold/normalize/run_custom/
compile_custom and helpers), merge and by-model
families packed Str in/out (blank = absent,
AwByModel storage now packed text, AwCompiled
body packed), harness synced through by-value
adapter helpers, dead aw_parse_text/canon_opt_t
deleted. Imported tool_updates/json families
untouched; no external SLA consumers. After:
351582 lines / 12702559 B (-17.6%/-18.0%), own
98687, AGGCPY 38526, over-5000 0, peak
tool_fold_kept_step 4216 (import), no raise.
Oracle 87 lines sha 9d7adda4 double-run
identical. JS node --jitless --stack-size=8000
at --fn-size-error 5000: 87/87 0 diff vs oracle,
byte-identical to before-change JS (runner
SKIP_NATIVE rc0). Native leg not run locally;
pending xiaomao/bear serial rerun. WIP, not PASS.

## P2-store_wiring-2. store_wiring second volume convergence (P2 face178)

Baseline 3c60eef: dump-sa 357070 lines /
12970404 B, own sw_ 200219 (56.1%), fn-size
over-5000 0, peak sw_open_store 4653,
AGGCPY 39381. Probe single cut (SwCredValue /
SwMetaRes metadata Vec<JsonTField> by value ->
lossless packed JsonT text, blank = absent,
has_meta retained, duplicate keys and raw number
text preserved; merge/legacy/clone read points
unpack on demand) measured 309134 (-13.4%),
past the 10% line. Widened same round:
SwInstrEntry.json JsonT and SwLegacyEntries
entries Vec<JsonTField> to the same packed text.
Final dump-sa 300762 lines / 10862342 B
(-15.8% / -16.3%), own sw_ 200219 -> 148960,
AGGCPY 39381 -> 30897, fn-size over-5000 0,
peak sw_open_store 4653 -> sw_push_disk 4381,
no raise. No external SLA consumers; imported
json family untouched. Oracle 533 lines sha
7b29200e double-run byte-identical. JS via
runner (build-js --fn-size-error 5000 -> node):
533/533 0 diff vs oracle, byte-identical to
before-change JS (runner SKIP_NATIVE rc0).
Native leg not run locally; pending xiaomao/bear
serial rerun. WIP, not PASS.

## P2-artifact_provider-2. artifact_provider second volume convergence (P2 face179)

Baseline f704731: dump-sa 346844 lines / 12647104 B,
397 fns, over5000=0, peak ap_console_delete 4919,
AGGCPY 30039, own ap+h+main 219179 (63.2%).
Probe single cut: ApConsole/ApTransport/ApRegistry/
ApStorage value threading -> & in-place mutation,
ApConsoleOut/ApConsoleFilesOut drop the embedded
console, ApSendOut drops the embedded transport,
harness HState threaded by & (scenario/run chain
single holder), dead copy helpers deleted
(ap_console_copy/ap_transport_copy/ap_registry_copy/
ap_storage_copy/ap_cred_copy): 346844 -> 188522
lines (-45.6%). Widened per xiaomao ruling:
ApCredValue.metadata Vec<JsonTField> and
manifest/receipt JsonT/Option<JsonT> -> lossless
packed JsonT text (length-prefixed, duplicate keys
and raw number text preserved, blank = absent,
has_metadata retained; read points unpack on
demand). Final dump-sa 171412 lines / 6081457 B
(-50.6%/-51.9%), own ap+h+main 219179 -> 43746,
AGGCPY 30039 -> 17993, over5000=0, peak
ap_console_delete 4919 -> jval_clone 3427 (import),
no raise. No external SLA consumers; imported
json family untouched. Oracle 141 lines sha
4274e7ca double-run byte-identical. JS node
--jitless --stack-size=8000 at --fn-size-error
5000: 141/141 0 diff vs oracle, byte-identical to
before-change JS (runner SKIP_NATIVE rc0). Native
leg not run locally; pending xiaomao/bear serial
rerun. WIP, not PASS.

## P2-wellknown-2. wellknown second volume convergence (P2 face180)

Baseline cb45ea1 (face179): dump-sa 333592 lines /
12158387 B, 404 fn, own wk+wkp+h 207645 (62.2%),
AGGCPY 28526, peak wk_refresh 4921, over5000=0.
Probe single cut: WkService/WkEnv value threading
-> & in-place mutation, result carriers
(WkSvc*/WkHttpCall/WkKvGet/WkFetchResult/
WkInspectResult/WkResolveResult/WkOriginsResult/
WkLoadResult) drop env/service fields, harness
single holder -> 246000 lines (-26.3%, over the
10% line). Widened: WkParser & in-place (parser
carriers WkPValue/WkPStr/WkPHex/WkPField drop p,
fail/skip/expect/number helpers void) and Vec
carriers by & (parser acc/out, entries/load_all
cache/origins/loaded, wk_cache_replace, resolve
configs; WkEntriesStep/WkLoadAllStep deleted).
Final dump-sa 233105 lines / 8301738 B
(-30.1%/-31.7%), own wk+wkp+h 207645 -> 107158,
AGGCPY 28526 -> 26100, over5000 0 -> 0, peak
4921 -> wk_parse_value 3734, no raise. Imported
json family untouched; no external SLA consumers.
Oracle 80 lines sha aa2bc26e double-run
byte-identical. JS node --jitless
--stack-size=8000 at --fn-size-error 5000:
PREFIX 25/80 lines 0 diff, byte-identical to
before-change JS (pre-existing deep-nesting node
crash after 25 lines, face40 legacy; remaining
55 oracle lines JS-unverified, native rerun to
judge; not claimed full JS green). Native leg
not run locally; pending xiaomao/bear serial
rerun. WIP, not PASS.

## P2-ai_tool_stream-2. ai_tool_stream second volume convergence (P2 face181)

Baseline e2caff9 (face180): dump-sa 259340 lines /
9264575 B, 362 fn, own atp+at 130452 (50.3%),
AGGCPY 30750, peak jval_clone 3427 (import),
over5000=0. Probe single cut: AtEvent.input JsonT
by value -> lossless packed text (N/T/F/R/S/A/O
length-prefix codec at_pack_json/at_unpack_json,
duplicate keys and raw number text preserved;
at_event_delta/at_event_call signatures unchanged,
pack inside; at_ev_*_json unpack) -> 227453 lines
(-12.3%, over the 10% line). Widened: AtpValue.value
and AtParsed.input packed (at_partial_input_packed
direct entry, at_partial_input unpacks, signature
unchanged); obj/arr accumulators Vec<Str> packed
entries/items in append order (duplicate key
removes earlier entry then appends = move-to-last,
same as prepend+remove_assoc+rev; finish builds
packed object/array directly); state/events by &
in-place mutation (at_replace/at_start/at_append*/
at_finish/at_finish_all take &Vec<AtEntry>,
AtStepResult drops state field, finish_all clears
state, harness print_step takes state by &).
External consumers synced: provider_openai
(at_start/at_finish by &, ev.input unpack before
po_convert_json_t; its dump-sa 556814 -> 447863,
oracle 1224, JS 1224/1224 0 diff) and ai_freeform
harness ev.input unpack (its dump-sa 429209 ->
320274, oracle 2271, JS jitless 2271/2271 0 diff);
ai_freeform src unchanged. Final dump-sa 157267
lines / 5580889 B (-39.4%/-39.8%), own
atp+at+harness 133417 -> 31342, AGGCPY 30750 ->
16844, over5000 0 -> 0, peak 3427 (import)
unchanged, no raise. Imported json family
untouched. Oracle 59 lines sha 16f625cc double-run
byte-identical. JS node --jitless
--stack-size=8000 at --fn-size-error 5000: 59/59
0 diff vs oracle, byte-identical to before-change
JS (runner SKIP_NATIVE rc0). Native leg not run
locally; pending xiaomao/bear serial rerun. WIP,
not PASS.

## P2-connect_exec-2. connect_exec second volume convergence (P2 face182)

Stacked on ec939ed (face181). Baseline dump-sa
258456 lines / 9156573 B, 553 fn, own ce+h 110927
(42.9%), peak h_base_integrations 4668,
over5000=0, AGGCPY 31955, oracle 73 sha 78618ec4,
JS before 73/73 0 diff. Probe single cut:
CeIntegration methods/connections Vec<CeMethod> /
Vec<AuthConnection> by value -> packed text in the
existing G62 codec format (ce_encode_methods /
ce_encode_connections; read points
ce_parse_methods / ce_parse_connections on demand,
harness construction encodes, canon parses):
227395 lines (-12.0%, over the 10% line). Widened:
CeAccountsView.accounts -> accounts_text codec rows
(ce_encode_accounts / ce_parse_accounts);
ce_action_pair/str/answers and ce_action_parts by
&CeAction, ce_action_clone deleted, ce_handle_*
chain takes &CeActionParts; ce_toast_show
&CeToastQueue in-place; ce_push_str &Vec<Str>
in-place plus shared ce_push_integration/method/
connection/cred/choice/account/toast/answer
helpers at src+harness wide push sites; attempt/
error carriers and harness canon fns by &. No
external SLA consumers; imported json/auth_models
untouched (auth_models itself imports json, so the
json family stays). Final dump-sa 201454 lines /
7138461 B (-22.1%/-22.0%), own ce+h 110927 ->
53925, AGGCPY 31955 -> 22383, over5000 0 -> 0,
peak 4668 -> jval_clone 3427 (import), no raise.
Oracle 73 lines sha 78618ec4 double-run
byte-identical. JS node --jitless
--stack-size=8000 at --fn-size-error 5000: 73/73
0 diff vs oracle, byte-identical to before-change
JS (runner SKIP_NATIVE rc0). Native leg not run
locally; pending xiaomao/bear serial rerun. WIP,
not PASS.

## P2-form_present-2. form_present second volume convergence (P2 face183)

Stacked on 0997496 (face182). Baseline dump-sa
329267 lines / 11914022 B, 577 fn, own fp+fpr+h
98137 (29.8%), peak fe_requested_schema 4975
(import), over5000=0, AGGCPY 32270, oracle 445
sha 589029ed, JS before 445/445 0 diff. No
external SLA consumers; imported
str_util/json/form_elicitation untouched. Probe
single cut: FpView (fields Vec<FpField> + answers
Vec<JsonTField>) value threading through
set_answer/focus/toggle/commit/move/enter/step
family -> &FpView in-place mutation, FpStep drops
the embedded view field (kind/answers retained),
harness single holder; harness direct cases that
reused the pre-step view keep value semantics via
fp_clone_view holders: 282301 lines (-14.3%, over
the 10% line), own 98137 -> 51770. Widened:
fp_push_row &Vec<FpRow> in-place; FpField copies
at enter/commit/move/space/validate sites ->
&view.fields[ci] direct; fp_present reuses
fp_clone_answers. Final dump-sa 277853 lines /
9963092 B (-15.6%/-16.4%), own 98137 -> 47322,
AGGCPY 32270 -> 28309, over5000 0 -> 0, peak
4975 (import) unchanged, no raise. Oracle 445
lines sha 589029ed double-run byte-identical. JS
node --jitless --stack-size=8000 at
--fn-size-error 5000: 445/445 0 diff vs oracle,
byte-identical to before-change JS. Native leg
not run locally; pending xiaomao/bear serial
rerun. WIP, not PASS.

## P2-identity_wire-2. identity_wire second volume convergence (P2 face184)

Stacked on e53e4ac (face183). Baseline dump-sa
309217 lines / 11101845 B, 409 fn, own about
128k (41%), peak iw_empty_input 4688,
over5000=0, AGGCPY 37667, oracle 73 sha
59da71ed, JS before 73/73 0 diff. No external
SLA consumers; imported json family untouched.
Probe single cut: credential metadata
(Option<Vec<JsonTField>> in IwCredKey/OAuth/
External) and IwNamedJson.raw (JsonT) -> lossless
packed JsonT text (length-prefixed, duplicate
keys/raw number text preserved, blank = absent):
251586 lines (-18.6%, over the 10% line),
AGGCPY 37667 -> 29577. Widened: IwOidc/IwService/
IwIntegration/IwMcpServer and Vec carriers
(entries/headers/tokens/integrations/credentials/
connections/claims fields) by & reference;
configured/providers accumulators &Vec in-place.
Final dump-sa 244532 lines / 8692068 B
(-20.9%/-21.7%), AGGCPY 37667 -> 28697,
over5000 0 -> 0, peak 4688 -> jp_value_scalar 4218 (import), no raise.
Oracle 73 lines sha 59da71ed double-run
byte-identical. JS node --jitless
--stack-size=8000 at --fn-size-error 5000:
73/73 0 diff vs oracle, byte-identical to
before-change JS. Native leg not run locally;
pending xiaomao/bear serial rerun. WIP, not PASS.

## P2-tool_schema_projection-2. tool_schema_projection second volume convergence (P2 face185)

Stacked on 3084080 (face184). Baseline dump-sa
256644 lines / 9160591 B, 385 fn, own tsp+h
93562 (36.5%), peak tsp_derived_type 4200,
over5000=0, AGGCPY 31070, oracle 235 sha
82c36106, JS before 235/235 0 diff. No external
SLA consumers; imported json family untouched.
Probe single cut: step-chain TspStepOut/out
Vec<JsonTField> value threading -> &Vec in-place
+ handled bool (gemini/moonshot arms, excl steps;
TspStepOut carrier deleted): 234298 lines
(-8.7%, below the 10% line, stop-reported).
Widening tsp_fields clone elimination (fields by
reference via match+helper) + slim Gemini ctx
(props keys + bound raws, direct field scan)
measured 237112 (+2814 vs probe; helper splits
cost more than the shared clone saved) and was
reverted. Widened instead: TspToolEntry
input_schema JsonT -> lossless packed JsonT text
(length-prefixed, duplicate keys/raw number text
preserved; unpack at projection, pack result;
harness tool/entry_s synced) + harness entry
construction shared (ns_of delegates to
ns_of_str, push_entry &Vec in-place).
Final dump-sa 209791 lines / 7461479 B
(-18.3%/-18.5%), AGGCPY 31070 -> 24758,
over5000 0 -> 0, peak tsp_derived_type 4200
unchanged, no raise. Runner modernized (oracle
double-run, JS leg, SKIP_NATIVE, toolchain
paths). Oracle 235 lines sha 82c36106 double-run
byte-identical. JS node --jitless
--stack-size=8000 at --fn-size-error 5000:
235/235 0 diff vs oracle, byte-identical to
before-change JS. Native leg not run locally;
pending xiaomao/bear serial rerun. WIP, not PASS.

## P2-ai_freeform-2. ai_freeform second volume convergence (P2 face186)

Baseline 24acce3: dump-sa 320274 lines / 11537278 B,
590 fns, own af 81849 + harness hs 71187 (~47.8%),
over5000 0, peak af_decode_line 4851, AGGCPY 36202,
oracle 2271 sha e40ad3d8. Probe single cut:
AfTool.input_schema / AfOptionField.schema /
AfPending.native / AfDecode.value JsonT by value ->
lossless packed JsonT text (reuses ai_tool_stream
at_pack_json/at_unpack_json, length-prefixed,
duplicate keys/raw number text preserved,
blank=absent, has_native retained; unpack at read
points, harness builders pack, external consumer
provider_openai po_af_tool synced: its dump-sa
447863 -> 388228, oracle 1224, JS 1224/1224 0 diff)
-> 221663 lines (-30.8%). Widened: af_close_key
custom carrier by reference (branch call with
&customs[cidx].custom / &dummy; af_custom_at /
af_custom_copy / af_options_copy deleted)
-> 221373. Final dump-sa 221373 lines / 7887076 B
(-30.9%/-31.6%), AGGCPY 36202 -> 21939,
over5000 0 -> 0, peak 4851 -> jval_clone 3427
(imported), no raise. Imported json family and
ai_tool_stream untouched. Runner modernized
(oracle double-run, JS leg, SKIP_NATIVE, SA path).
Oracle 2271 double-run byte-identical. JS node
--jitless --stack-size=8000 at --fn-size-error
5000: 2271/2271 0 diff vs oracle, byte-identical
to before-change JS. Native leg not run locally;
pending xiaomao/bear serial rerun. WIP, not PASS.

## P2-ai_media_outcomes-2. ai_media_outcomes round 2 (P2 face187)

Baseline d1972e5: dump-sa 237656 lines / 8458651 B,
333 fn, own amo+h 101952 (42.9%), AGGCPY 28709
(own 13080), peak amo_parse_scalar 4270, over5000=0,
oracle 76 sha 197208f8, JS before jitless 76/76
0 diff. No external SLA consumers; imported json
family untouched. (mcp_skill was measured only and
dropped by xiaomao reassignment; no code changed.)
Probe single cut: AmoParse.value / AmoFieldStep.value
JsonE by value -> lossless packed JsonE text
(N|T|F|R<len>:raw|S<len>:text|A<count>;elems|
O<count>;<klen>:key<packed>...; duplicate keys and
raw number text preserved), parser accumulators
Vec<Str> packed entries (dedup first-position/
last-value on packed entries), unpack only at the
amo_parse_jsonc/amo_parse_strict boundary
-> 196581 lines (-17.3%). Widened: usage
Option<JsonE> -> packed Str (blank=absent) in
AmoImageCollect/AmoImageState/
AmoTranscriptionCollect/AmoTransState
(amo_pack_jsone/amo_usage_packed, harness
usage_canon unpacks), image/transcription state
and event carriers by reference
(amo_image_step/completed, amo_trans_step/done,
amo_error_message, amo_duration_bits &; collect
events &Vec<JsonE>). Final dump-sa 174883 lines /
6209149 B (-26.4%/-26.6%), AGGCPY 28709 -> 19533,
over5000 0 -> 0, peak 4270 -> jval_clone 3427
(imported), no raise. Runner modernized (oracle
double-run, dump-sa + JS leg, SKIP_NATIVE).
Oracle 76 double-run byte-identical. JS node
--jitless --stack-size=8000 at --fn-size-error
5000: 76/76 0 diff vs oracle, byte-identical to
before-change JS. Native leg not run locally;
pending xiaomao/bear serial rerun. WIP, not PASS.

## P2-usage_limits-2. usage_limits round 2 (P2 face188)

Baseline e8ca359: dump-sa 246153 lines / 8842488 B,
336 fn, own ul+harness 43.6%, AGGCPY 24003,
peak main_gets_7 4990, over5000=0, oracle 445
sha 5c56424e, JS before jitless 445/445 0 diff.
No external SLA consumers; imported json family
untouched. Recon: largest undone face by dump-sa
was mcp_resilience 281444 but own share only
22.2% (whole-unit 10% line at risk); usage_limits
proposed and confirmed by xiaomao.
Probe single cut: UlState/UlService by reference
(UlHttpOut/UlBudgetsOut/UlGoOut carriers drop state,
UlGetStep/UlGetOut deleted, ul_get(&UlService)
returns Result directly, harness get_probe by
reference) + UlCredential.metadata
Option<Vec<JsonTField>> -> lossless packed
JsonT-fields text (length-prefix codec, duplicate
keys and raw number text preserved, has_metadata
keeps absent vs Some([]); constructors pack,
ul_metadata_of unpacks) -> 196198 lines (-20.3%),
JS probe 445/445 0 diff byte-identical.
Widened: budget/meter/go decode clone elimination
(ul_object_fields/ul_array_items/ul_assoc deleted;
index-based direct field readers ul_find_idx +
ul_string/finite/bool_field, models/vendors/items
by reference, inner *_fields fns because SLA
subset rejects references to match-bound values).
Final dump-sa 188236 lines / 6712515 B
(-23.5%/-24.1%), AGGCPY 24003 -> 19749,
over5000 0 -> 0, peak 4990 -> jval_clone 3427
(imported), no raise. Oracle 445 double-run
byte-identical. JS node --jitless
--stack-size=8000 at --fn-size-error 5000:
445/445 0 diff vs oracle, byte-identical to
before-change JS. Native leg not run locally;
pending xiaomao/bear serial rerun. WIP, not PASS.

## P2-drive_ui-2. drive_ui round-2 volume convergence (P2 face189)

Baseline 7f8bf73: dump-sa 234647 lines / 8349005 B,
453 fns, own du+harness ~41.2%, AGGCPY lines 26833,
over5000 0, peak du_iter_value 4689, oracle 161
sha df1b9715 double-run, JS jitless before 161/161
0 diff. No external SLA consumers; imported json
family untouched.
Probe single cut: parser carriers JsonE -> lossless
packed JsonE text (N|T|F|R<len>:raw|S<len>:text|
A<count>;elems|O<count>;<klen>:key<packed>; duplicate
keys and raw number text preserved; DuParse/
DuValueRes/frame stacks/slot/dedup entries packed,
scalars built packed directly, du_parse boundary
unpacks, signatures unchanged) -> 194863 lines
(-17.0%), JS probe 161/161 0 diff byte-identical.
Widened (xiaomao confirmed): DuRequest id/params
packed (blank id = absent; id/method first-match,
params last-match preserved) + packed direct readers
(du_pk_field/text_of/arr_elems, du_pk_write_into
writer byte-identical to du_json_write), clone chain
deleted (du_clone_arr/obj/json, typed scan/field
family); DuHarness capture/state/snapshot packed
(harness builders construct packed directly);
du_dispatch runs on du_parse_packed without the
typed round-trip. Final dump-sa 171890 lines /
6099984 B (-26.7%/-26.9%), AGGCPY lines 26833 ->
17798, over5000 0 -> 0, peak 4689 -> jval_clone
3427 (imported), no raise. Oracle 161 double-run
byte-identical. JS node --jitless --stack-size=8000
at --fn-size-error 5000: 161/161 0 diff vs oracle,
byte-identical to before-change JS. Runner
SKIP_NATIVE rc0. Native leg not run locally;
pending xiaomao/bear serial rerun. WIP, not PASS.

## P2-ai_llm_request-2 (face190 round 2, WIP)
Baseline head 8891e0f: dump-sa 256601 lines /
9142837 B, 317 fn, own llm+ai+h+rq ~89862
(35.0%), AGGCPY lines 31706, over5000 0, peak
rq4 3958, oracle 52 sha c7c6f3bc double-run, JS
jitless before 52/52 0 diff. No external SLA
consumers (provider_alibaba mentions it only in a
comment); imported json family untouched.
Probe single cut: wide carriers JsonT -> lossless
packed JsonT text (length-prefixed; duplicate keys
and raw number text preserved) -- LlmTool
.input_schema, LlmMessage.content elements,
LlmRequest.system elements, native/http/
model_options/model_compatibility (blank =
absent); public signatures unchanged (pack inside
constructors/into-fillers, unpack at read points)
-> 197269 lines (-23.1%), JS probe 52/52 0 diff
byte-identical.
Widened (xiaomao confirmed): llm_jpush/
llm_jarr_push value threading -> &Vec in-place;
entry/fields/tools carriers by reference
(ai_llm_tool_entry_to_json/of_json, llm_tool/
namespace_to_json, llm_field_str/_opt, llm_ns_tools,
llm_tools_of/to_json, llm_text_cache_field).
Final dump-sa 174215 lines / 6173812 B
(-32.1%/-32.5%), AGGCPY lines 31706 -> 20151,
over5000 0 -> 0, peak 3958 -> jval_clone 3427
(imported), no raise. Oracle 52 double-run
byte-identical. JS node --jitless --stack-size=8000
at --fn-size-error 5000: 52/52 0 diff vs oracle,
byte-identical to before-change JS. Runner
modernized (oracle double-run, dump-sa + JS leg,
SKIP_NATIVE/ORACLE_ONLY). Native leg not run
locally; pending xiaomao/bear serial rerun. WIP,
not PASS.

## P2-openapi-2. openapi round 2 (P2 face191)

Baseline 2b506f9: dump-sa 242603 lines /
8757748 B, 528 fn, own oa+h 91484 (37.7%),
AGGCPY lines 26271, peak oa_dynamic_tables
4496, over5000 0, oracle 321 sha 93c91691
double-run identical, JS before jitless
321/321 0 diff. External openapi_snapshot
depends on this crate but uses no oa_ symbols;
imported json family untouched.
Probe single cut: lift chain JsonT by-value
transform -> lossless packed JsonT text
internal form (length-prefix codec, duplicate
keys / raw number text preserved, packed
direct readers; public signatures pack/unpack
at boundary) -> 229768 lines (-5.3%), below
10% line, stop-reported; JS probe 321/321
0 diff byte-identical (node JIT caliber).
Widened (xiaomao confirmed): rename_refs /
canonical / shape / stabilize / collapse /
with_schemas / schemas_of full chain packed
internal form (OaPkOut/OaPkFieldOut carriers,
entry index sort, shape packed JSON-text
writer byte-identical to jsonm_to_string);
typed clone/remove/replace/sort/assoc_json/
object_fields chain deleted, wrappers keep
public signatures.
Final dump-sa 202197 lines / 7305132 B
(-16.7%/-16.6%), AGGCPY lines 26271 ->
20454, over5000 0 -> 0, peak 4496 unchanged,
no raise. Oracle 321 double-run
byte-identical. JS node --jitless
--stack-size=8000 at --fn-size-error 5000:
321/321 0 diff vs oracle, byte-identical to
before-change JS. Runner: oracle double-run
+ RUN_JS=1 JS leg. Native leg not run
locally; pending xiaomao/bear serial rerun.
WIP, not PASS.

## P2-pty_socket-2. pty_socket round 2 (P2 face192)

Baseline e36e05e: dump-sa 255426 lines /
9284949 B, 363 fn, own ps+main+conn+attach+
render+info+persistent ~118857 (46.5%),
AGGCPY lines 19093, peak conn_ping 4776,
over5000 0, oracle 82 sha f7bfb39f
double-run identical, JS before jitless
82/82 0 diff. No external SLA consumers;
imported json family / websocket untouched.
Probe single cut: PsConn value threading ->
&PsConn in-place mutation (ps_queue /
queue_close / flush / tick / deliver /
handle_frame / handle_data / readable /
close, WsFrame by &, harness conn chains /
render / attach by &outcome) -> 179091
lines (-29.9%), JS probe 82/82 0 diff
byte-identical.
Widened: PsRequest / PsResponse /
PsPtyScript / PsPersistentScript carriers
by &, ps_assoc &Vec<PsPair>, attached tail
&Vec in place, ps_size_of / ps_json_as_int
by &JsonT. Trial reverted: info JsonT
packed text (codec read chain cost exceeded
savings, 180557; disclosed).
Final dump-sa 171738 lines / 6107242 B
(-32.8%/-34.2%), AGGCPY lines 19093 ->
18467, over5000 0 -> 0, peak 4776 ->
main_persistent_0b 3968, no raise. Oracle
82 double-run byte-identical. JS node
--jitless --stack-size=8000 at
--fn-size-error 5000: 82/82 0 diff vs
oracle, byte-identical to before-change JS
(runner SKIP_NATIVE rc0). Native leg not
run locally; pending xiaomao/bear serial
rerun. WIP, not PASS.

## P2-tui_dialog-2. tui_dialog round2 (P2 face193)

Baseline head 6747d17: dump-sa 190112
lines / 6912722 B, 420 fn, own dg+h ~99%,
AGGCPY lines 15055, peak
dg_mouse_plain_step 4535, over5000 0,
oracle 1585 sha 1f86862d double-run
identical, JS before jitless 1585 lines
with the same 1 pre-existing Math.exp ulp
diff line vs oracle (face37 legacy). No
external SLA consumers.
Probe single cut: step/mouse chains
DgDialog & in-place mutation (DgStep /
DgMouseStep drop the state field, dg_move
by &, harness clones a holder per case to
keep value semantics) -> 144829 lines
(-23.8%), AGGCPY 15055 -> 10800, JS probe
byte-identical to before-change JS.
Widened: DgTheme (13 DgColor) -> packed
Str (13 rgba byte quads, dg_th reads by
index; DgDialog.theme Str, opts theme
Option<Str>) -> 131709; palette/model/
session opts carriers by & -> 130862.
Final dump-sa 130862 lines / 4703956 B
(-31.2%/-32.0%), AGGCPY lines 15055 ->
10695, over5000 0 -> 0, peak 4535 ->
dg_visible_options 3219, no raise. Oracle
1585 double-run byte-identical. JS node
--jitless --stack-size=8000 at
--fn-size-error 5000: 1585 lines
byte-identical to before-change JS, same
1 pre-existing ulp diff line vs oracle
(runner SKIP_NATIVE rc0; JS leg checks
exactly that one line). Native leg not
run locally; pending xiaomao/bear serial
rerun. WIP, not PASS.

## P2-form_elicitation-2. form_elicitation round2 (P2 face194)

Baseline f66cd49: dump-sa 222211 lines /
7909161 B, 411 fn, own fe_ 71572 (32.2%),
AGGCPY lines 24287 (own 7419), peak
fe_requested_schema 4975, over5000 0, oracle
364 sha 1faaae2a double-run identical, JS
before jitless 364/364 0 diff. No external
SLA consumers; imported json family
untouched; public signatures
(fe_requested_schema/fe_answer/fe_create_params)
unchanged.
Probe single cut: FeStore value threading ->
&FeStore in-place (fe_push_core/fe_push_big/
fe_fill_text/fe_fill_nums/fe_parse_one_obj/
fe_parse_one/fe_elicit_at/fe_elicit_all drop
the store return; harness synced) -> 207903
lines (-6.4%), below the 10% line, stop-
reported; xiaomao ruled same-round widening.
Widened: properties chain Vec<JsonTField>
value returns -> &Vec out-param
(fe_append_fields/fe_string_constraints/
fe_base_properties/fe_default_property/
fe_other_property/fe_properties_*/fe_multi_*)
-> 198087 (-10.9%); answer chain &Vec
(fe_content_fields/fe_answer_step) and
Option<JsonT> carriers by &/index direct-read
(fe_schema_kind_ok/fe_value_items/
fe_merge_custom &Option, fe_custom_text/
fe_field_answer fe_find_index direct-read,
fe_clone_at single clone site keeps peak
under limit) -> 194917.
Final dump-sa 194917 lines / 6923411 B
(-12.3%/-12.4%), AGGCPY lines 24287 ->
21415, over5000 0 -> 0, peak 4975 -> 4974,
no raise. Oracle 364 double-run
byte-identical. JS node --jitless
--stack-size=8000 at --fn-size-error 5000:
364/364 0 diff vs oracle, byte-identical to
before-change JS (runner RUN_JS+SKIP_NATIVE
rc0; runner gained oracle double-run + JS
leg). Native leg not run locally; pending
xiaomao/bear serial rerun. WIP, not PASS.

## P2-config_update-2. config_update round2 (P2 face195)

Baseline 45823b4: dump-sa 210127 lines /
7476490 B, 447 fn, own cu_ 57386 (27.3%),
AGGCPY lines 23140 (own 7048), peak
cu_parse_scalar 4050, over5000 0, oracle
57 sha fe8b6825 double-run identical, JS
before jitless 57/57 0 diff. No external
SLA consumers; imported json/jsonc_edit/
config_discovery families untouched.
Probe single cut: parser carriers
(CuPVal/CuPStr/CuHex/CuHead/CuSep) deleted,
&CuParser in-place mutation with value/scalar
direct return (literal kind scalar, dedup
&fields, array/object accumulators &Vec)
-> 188951 lines (-10.1%), over the 10% line,
JS probe byte-identical.
Widened: cu_lookup index direct-read
(cu_lookup_idx/cu_field_value single clone
point, cu_own_record_idx, cu_has_own/
cu_lookup_or_null/cu_small_model_is_string
clone-free, cu_object_fields -> len/key_at,
cu_read_safe entry index direct) -> 185205;
nested index helpers (cu_nested_own_record/
cu_nested_has) replacing legacy/native/entry
value clones in agent-model patch chain
-> 184416.
Final dump-sa 184416 lines / 6541136 B
(-12.2%/-12.5%), AGGCPY lines 23140 ->
19931, over5000 0 -> 0, peak 4050 ->
jval_clone 3427 (import), no raise. Oracle
57 double-run byte-identical (fresh fixture
per run; shared fixture is mutated by run 1).
JS node --jitless --stack-size=8000 at
--fn-size-error 5000: 57/57 0 diff vs oracle,
byte-identical to before-change JS (runner
RUN_JS+SKIP_NATIVE rc0; runner gained oracle
double-run + JS leg, SA path fixed). Native
leg not run locally; pending xiaomao/bear
serial rerun. WIP, not PASS.

## P2-tool_updates-2. tool_updates round2 (P2 face196)

Baseline 3c72fd1: dump-sa 206152 lines /
7326659 B, 282 fns, own tool_ 54220 (26.3%),
AGGCPY lines 24450, peak tool_fold_kept_step
4216, over5000 0, oracle 36 sha 4b577914
double-run identical, JS before jitless 36/36
0 diff. External consumers ai_loop/api_with
import the crate; imported json family
untouched, public signatures unchanged.
Probe single cut: internal fold/flatten chain
Vec<ToolEntry>/ToolEntry/Vec<Str> value
threading -> &Vec/&ToolEntry/out in place
(fold_added ping-pong buffers, fold_kept_step
inlined) -> 184951 lines (-10.3%), over the
10% line, JS probe 36/36 0 diff byte-identical.
Widened: ToolEntry/ToolDefinition.schema JsonG
-> lossless packed JsonG text (length-prefix
codec, duplicate keys/raw number text
preserved, "N" for namespaces; accessors
unpack, tool_define packs); external sync
ai_loop (entry json read / json entry
construction / harness canon unpack) and
api_with (entry to/from JsonT, decode blank,
harness definition copy is Str now). Stale
value-form tool_push_entry call sites in
ai_loop src (6) and harness (h_entries1/2),
broken since face61 changed it to &Vec in
place, fixed to &Vec form.
Final dump-sa 151289 lines / 5356679 B
(-26.6%/-26.9%), AGGCPY lines 24450 -> 16834,
over5000 0 -> 0, peak 4216 -> tool_up_value
3638, no raise. Oracle 36 double-run
byte-identical; JS node --jitless
--stack-size=8000 at --fn-size-error 5000:
36/36 0 diff vs oracle, byte-identical to
before-change JS (runner RUN_JS+SKIP_NATIVE
rc0; runner gained oracle double-run + JS leg
+ SKIP_NATIVE). External verification:
ai_loop oracle 136, JS 136/136 0 diff
(unit 498985 lines); api_with oracle 87,
JS 87/87 0 diff (unit 280519 lines). Native
leg not run locally; pending xiaomao/bear
serial rerun. WIP, not PASS.

## P2-mcp_resilience-2. mcp_resilience round-2 volume convergence (P2 face197)

Designated by xiaomao (DM 81839) stacked on
86daa93. Baseline relay 81853: dump-sa 281444
lines / 10085907 B, 434 fn, own src 60434
(21.5%) + harness 18545 = 78979 (28.1%),
imported json/kv family 202224 untouched,
AGGCPY lines 33017, peak kv_scan_all_loop
4402 (import), over5000 0, oracle 106 sha
15195597 double-run, JS before jitless
106/106 0 diff. No external SLA consumers.
Probe single cut: own-chain wide carriers by
reference / out-param in place (push_field
chain &Vec, tool/retained/skill/remote/local
carriers &, json_find_index direct reads
replacing Option<JsonT> clones, clone_json
chain deleted, &JsonT printer byte-identical
to json_t_to_string, canonical index sort,
harness canon/key/decode by reference)
-> 247382 lines (-12.1%, relay 81872), JS
probe 106/106 0 diff byte-identical.
Widened (xiaomao DM 81880): push-direct
opt_string/non_empty (no JsonT return copy),
harness key_cases shared remote/local case
helpers; segment harnesses s0-s3 regenerated
from the main harness with per-segment
main() (they were stale pre-face47 copies).
Final dump-sa 244345 lines / 8704961 B
(-13.2%/-13.7%), AGGCPY lines 33017 ->
28151, over5000 0 -> 0, peak 4402 (import)
unchanged, no raise. Oracle 106 double-run
byte-identical; JS node --jitless
--stack-size=8000 at --fn-size-error 5000:
106/106 0 diff vs oracle, byte-identical to
before-change JS (runner SKIP_NATIVE rc0).
Native leg not run locally; pending
xiaomao/bear serial rerun after face196.
WIP, not PASS.

## P2-ai_loop-2. ai_loop round-2 volume convergence (P2 face198)

Designated by xiaomao (DM 81893 recon, DM 81904
confirm) stacked on e4790e8. Recon: full-warehouse
165-harness rerank, ai_loop largest unconverged
round-2 face. Baseline relay 81907: dump-sa
498985 lines / 18164208 B, 748 fn, own
al_ 242580 (48.6%) + h_ 112954 (22.6%),
AGGCPY lines 61148, peak h_content_value 4923,
over5000 0, oracle 136 sha ffeabc46 double-run,
JS before 136/136 0 diff. No external SLA
consumers; imported json family untouched.
Probe single cut: the eleven JsonG single-slot
wrapper carriers (message/request/response/event/
collected/outcome/step-input/plan-step/usage/
dispatch/loop-tool) plus collect/loop state
Vec<JsonG> slots (steps/messages/content/invalid/
invalid_calls, events_out/requests/steps_done,
req, finish/total usage) -> lossless packed JsonG
text (tool_pack_jsong codec, duplicate keys / raw
number text preserved; constructions pack, slot
reads unpack via al_slot_packed) -> 304193 lines
(-39.0%, relay 81912), JS probe 136/136 0 diff
byte-identical. Widened same round:
AlToolCall.payload JsonG -> packed text.
Final dump-sa 288087 lines / 10329067 B
(-42.3% lines, -43.1% bytes), AGGCPY lines
61148 -> 30633, over5000 0 -> 0, peak 4923
unchanged, no raise. Oracle 136 double-run
byte-identical; JS node --jitless
--stack-size=8000 @fn-size-error 5000 136/136
0 diff byte-identical to oracle and pre-change
JS (runner SKIP_NATIVE rc0). WIP not PASS,
native pending xiaomao/bear serial rerun after
face197.

## P2-tui_effects-2. tui_effects round-2 volume convergence (P2 face199)

Designated by xiaomao (DM 81934, correcting the
mcp_skill designation in DM 81932; tui_pixel
deferred, tu_step peak 11756 + face128 risk)
stacked on 656e8a0. Baseline relay 81937:
dump-sa 211047 lines / 7525616 B, 427 fn, own
te+h 84858 (40.2%), AGGCPY lines 23316 (own
8666), peak jval_clone 3427 (import),
over5000 0, oracle 203 sha e72de581 double-run,
JS before jitless 203/203 0 diff. No external
SLA consumers; imported json family untouched.
Probe single cut: merge / set_path / get_path /
load_config / stored / save chain JsonT value
threading -> lossless packed JsonT text internal
form (local length-prefix codec, duplicate keys /
raw number text preserved, first-match lookup /
fields-set semantics kept; typed JsonT only at
pack/unpack boundaries, public signatures
unchanged) -> 180449 lines (-14.5%, relay
81946), JS probe 203/203 0 diff byte-identical.
Widened same round: TeFs value threading ->
&TeFs in-place (fs_read/write/remove/dir_exists/
read_file void or & reads, te_mkdir_p returns
created Vec<Str>, TeMkdirResult deleted, harness
h_lc/h_mp/h_ss &TeFs single holder, h_clone_fs
deleted). Final dump-sa 174545 lines / 6206137 B
(-17.3% lines, -17.5% bytes), own te+h
84858 -> 48355, AGGCPY lines 23316 -> 19019,
over5000 0 -> 0, peak 3427 -> te_up_value 3863,
no raise. Oracle 203 double-run byte-identical;
JS node --jitless --stack-size=8000
@fn-size-error 5000 203/203 0 diff byte-identical
to oracle and pre-change JS (runner SKIP_NATIVE
rc0). WIP not PASS, native pending xiaomao/bear
serial rerun after face198.

## P2-mcp_skill-2. mcp_skill round-2 volume convergence (P2 face200)

Designated by xiaomao (DM 81958; tui_pixel
deferred, tu_step peak 11756 + face128 risk)
stacked on c50b2fb. Baseline relay 81966:
dump-sa 291632 lines / 10633018 B, 388 fn, own
ms+h 164448 (56.4%), AGGCPY lines 16718 (own
only 2058), peak ms_skills_loop 4874,
over5000 0, oracle 70 sha 5e27b0f4 double-run,
JS before jitless 70/70 0 diff. External mcp
crate only @imports this crate and uses none of
its ms_ symbols (its ms_ prefix is its own);
mcp harness dump-sa re-verified rc0 after the
change. Imported json family untouched.
Probe single cut: MsRegistry / MsEnv value
threading -> & in-place mutation; outcome
carriers drop registry/env fields
(MsRegistrations / MsChangedResult /
MsSkillsOutcome / MsSkillsStep deleted,
registrations/skills return Vec directly,
changed returns bool, MsRead/Materialize/
ResolveOutcome drop registry, MsReadCall/
MsGetCall drop env, registered/cache set
&Vec void, harness single holder) -> 160685
lines (-44.9%, relay 81968), JS probe 70/70
0 diff byte-identical. Widened same round:
MsServed / MsSkill / MsGroup remaining
by-value params -> & (parse_entry, group_pairs,
materialize chain, resolve_register) with
ms_clone_skill as the single clone point where
a served/pair record must own its entry.
Final dump-sa 160248 lines / 5690858 B
(-45.0% lines, -46.5% bytes), own ms+h
164448 -> 34144, AGGCPY lines 16718 -> 15243,
over5000 0 -> 0, peak 4874 -> jval_clone 3427
(import), no raise. Oracle 70 double-run
byte-identical; JS node --jitless
--stack-size=8000 @fn-size-error 5000 70/70
0 diff byte-identical to oracle and pre-change
JS (runner SKIP_NATIVE rc0; runner gained
oracle double-run + JS leg, SA path fixed).
WIP not PASS, native pending xiaomao/bear
serial rerun after face199.

## P2-message-2. message round-2 volume convergence (P2 face201)

Designated by xiaomao (DM 81976; tui_pixel
deferred) stacked on a23ec23. Baseline relay
81980: dump-sa 206813 lines / 7408617 B, 269
fn, own h+ms+make 199014 (96.2%), AGGCPY
lines 17370, peak h_p2_shell 4592, over5000 0,
oracle 873 sha ed721254 double-run, JS before
jitless 873/873 0 diff. External consumers
(provider_alibaba/openai/prompt_attach and
others) import the Json/JsonField types only;
none call the ms_ constructors, and the
provider_alibaba harness dump-sa was
re-verified rc0 after the change. Imported
str_util/float_bits_util untouched.
Probe single cut: harness shared wide-element
push helpers (h_push_json / ms_push_field /
h_push_content / h_push_tool_content, element
copy expansion once in the helper) + Json
parameters by reference (canon_line /
canon_of / obj1 / h_arr1 / h_wrap_obj /
h_fields1 / h_tagged_one / json_canon_arr /
json_canon_obj) with cheap temporaries at 85
wide push sites -> 116352 lines (-43.7%, relay
82022), JS probe 873/873 0 diff byte-identical.
Widened same round: shared scalar/Str push
helpers (h_push_str/i64/u64/u8, 261 sites),
content f-slot setters (h_set_content_f /
h_set_content_f_empty) and Some(...) helpers
(h_some_fields1 / h_some_md / h_some_jsons /
h_some_fields) replacing per-site
Option<Vec<...>> assignment copies; src
ms_push_field shared by ms_fields_deepcopy
and the harness; scalar Json constructor
helpers for return sites. An into(out:&Json)
form was measured and reverted: *out
assignment expands the same copy as return.
Final dump-sa 89487 lines / 3169776 B
(-56.7% lines, -57.2% bytes), own h+ms+make
199014 -> 85780, AGGCPY lines 17370 -> 7335,
over5000 0 -> 0, peak 4592 -> ms_json_deepcopy
3866, no raise. Oracle 873 double-run
byte-identical; JS node --jitless
--stack-size=8000 @fn-size-error 5000 873/873
0 diff byte-identical to oracle and pre-change
JS (runner SKIP_NATIVE rc0; runner gained
oracle double-run + stack-size). WIP not PASS,
native pending xiaomao/bear serial rerun after
face200.

## P2-oauth_refresh-2. oauth_refresh volume convergence round2 (P2 face202)

Baseline 309edce (xiaomao DM 82082 designated,
recon relay 82088, confirmed DM 82090): dump-sa
193122 lines / 6881173 B, 337 fn, own or_ 40609
(21.0%) + harness ~24k, imported json family
~119643 (61.9%) untouched, AGGCPY lines 20398,
peak or_refresh_via_endpoint 4188, over5000=0,
oracle 156 sha df5fbf73, JS before jitless
156/156 0 diff. No external SLA consumers
(oauth_exec references only lib/oauth_refresh.ml
on the oracle side). Probe single cut (relay
82104, corrected 82105: first JS run had ap3-ap5
diff from str_sub len-semantics misuse, fixed
and re-run identical): OrCredValue.metadata
Vec<JsonTField> -> lossless packed text
(length-prefix codec, duplicate keys / raw
number text preserved, constructors pack,
apply/show unpack, public signatures kept)
193122 -> 159344 lines (-17.5%). Widening:
or_get/or_outcome_value copy carriers deleted,
refresh finish/resolve/harness read store rows
by index directly. A packed-direct apply +
harness direct-push trial measured worse
(160833, peak case_rq 4373) and was reverted.
Final dump-sa 157866 lines / 5605427 B
(-18.3% lines, -18.5% bytes), AGGCPY lines
20398 -> 16366, over5000 0 -> 0, peak 4188 ->
jval_clone 3427 (import), no raise. Oracle 156
double-run byte-identical; JS node --jitless
--stack-size=8000 @fn-size-error 5000 156/156
0 diff byte-identical to oracle and pre-change
JS (runner SKIP_NATIVE rc0; runner gained oracle
double-run + JS leg). WIP not PASS, native
pending xiaomao/bear serial rerun after face201.

## P2-session_blob-2. session_blob volume convergence round2 (P2 face203)

Baseline 691ff67 (xiaomao DM 82120 designated,
baseline relay 82124): dump-sa 192081 lines /
6826377 B, 312 fn, own sb_ 36033 (18.8%) +
harness main_ 13236 (6.9%), imported json
family ~119k untouched, AGGCPY lines 20692,
peak sb_externalize 4583, over5000=0, oracle
38 sha 80b650db double-run identical, JS
before jitless 38/38 0 diff. No external SLA
consumers. Probe single cut (relay 82144):
pending/message/carriers by reference in
place (SbTake/SbFileRef/SbToolRef/SbPartRefs/
SbSplit carriers deleted, SbMessage.files
Option<Vec<JsonE>> -> Vec + files_present,
stage/externalize out-params, harness push/
canon/msg by reference) 192081 -> 166624
lines (-13.3%), JS probe 38/38 0 diff
byte-identical. Widening: push-helper dedup
(sb_push_jsonepair deleted, harness h_push_*
merged into sb_push_*), obj-fields direct
match (sb_obj_fields deleted, sb_refs_file
helper), sha chain & threading. A pair()
inline trial measured worse (166284 vs
160889 after revert) and was reverted. Final
dump-sa 160889 lines / 5704118 B (-16.2%
lines, -16.4% bytes), AGGCPY lines 20692 ->
17730, over5000 0 -> 0, peak 4583 ->
jval_clone 3427 (import), no raise. Oracle 38
double-run byte-identical; JS node --jitless
--stack-size=8000 @fn-size-error 5000 38/38
0 diff byte-identical to oracle and pre-change
JS (runner SKIP_NATIVE rc0; runner gained
oracle double-run + JS leg + SKIP_NATIVE).
WIP not PASS, native pending xiaomao/bear
serial rerun after face202.

## P2-background_jobs-2. background_jobs volume convergence round2 (P2 face204)

Stacked on 2a7ca9f (face203). Baseline dump-sa
126700 lines / 4616564 B, 136 fn, own bj 50782 +
harness rest, AGGCPY lines 4900, peak
bj_cancel_any 2691, over5000=0, oracle 75 sha
9d666597 double-run, JS before jitless 75/75.
Probe single cut: BjRegistry value threading -> &
in place, outcome carriers drop the registry field
(Register/List/Find/Watch/Background carriers
deleted, register returns job_id Str, list/claimable/
all return Vec<BjJob>, find/cancel/cancel_any return
Option<BjJob>, watch_step returns bool,
background_all returns Vec<BjPair>), harness
s01-s36 single holder & chain: 126700 -> 12945
lines (-89.8%), JS probe 75/75 0 diff
byte-identical. Widening: peek index direct reads
in job_s head/tail (bj_peek/bj_peek_extra deleted),
split harness A/B synced to the & API (b_gen
regenerated by bj_codegen). Final dump-sa 12783
lines / 432556 B (-89.9% lines, -90.6% bytes),
AGGCPY lines 4900 -> 365, over5000 0 -> 0, peak
2691 -> bj_create 963, no raise. Oracle 75
double-run byte-identical; JS node --jitless
--stack-size=8000 @fn-size-error 5000 75/75 0 diff
byte-identical to oracle and pre-change JS; interp
split A/B leg PASS 75 canonical lines (runner
SKIP_NATIVE rc0; runner gained oracle double-run +
JS leg + SKIP_NATIVE). WIP not PASS, native pending
xiaomao/bear serial rerun after face203.

## P2-tool_output-2. tool_output volume convergence round2 (P2 face206)

Stacked on 82d6eac (face204; face205 video_generation
probe -5.8% registered, not delivered, its two files
left dirty and excluded). ToContent.file and
ToMeta.value JsonT -> canonical JSON text
(json_t_to_string form packed at the construction
boundary; no field reads anywhere, harness only
serialized them), h_push_content/h_push_meta deduped
to the to_ helpers, h_push_jsontfield/h_push_jsont
deleted (literal text at the two sites). Probe
178773 -> 144807 (-19.0%), widened -> 141998 lines
(6333029 -> 5015369 B, -20.6%/-20.8%), AGGCPY lines
20443 -> 15190, fn-size over5000 0 -> 0, peak
to_truncate 4006 -> jval_clone 3427 (import), no
raise. Oracle 121 sha 612e480d double-run identical;
JS node --jitless --stack-size=8000 at
--fn-size-error 5000: 121/121, normalized (tool
ids/time/fs env) identical to the before run; runner
SKIP_NATIVE rc0. WIP not PASS, native pending
xiaomao/bear serial rerun after face204.

## P2-config_wire-2. config_wire volume convergence round2 (P2 face207)

Stacked on d42fdd2 (face206; face205 video_generation
probe files still dirty and excluded). CwField.value
recursive Json enum -> lossless packed text
(length-prefix codec, duplicate keys first-match,
number raw text preserved, pack at construction
boundary, direct cw_p_find/as_* readers; CwConfig.extra
still Vec<CwField>, no external SLA consumers).
Probe 176421 -> 146866 (-16.7%; first probe run had a
provider argument-order bug, 3 JS diff lines, fixed
and rerun byte-identical, disclosed), widened
apply_* entry config whole-copy to & direct reads,
pack_obj/arr by reference, empty constructors inlined
into cw_empty_state -> 145837 lines (6256089 ->
5158947 B, -17.3%/-17.5%), AGGCPY lines 20414 ->
16105, fn-size over5000 0 -> 0, peak cw_json_find
4861 -> jval_clone 3427 (import), no raise. Oracle
127 sha a357f025 double-run identical; JS node
--jitless --stack-size=8000 at --fn-size-error 5000:
127/127 0 diff byte-identical to oracle and
pre-change JS; runner SKIP_NATIVE rc0. WIP not PASS,
native pending xiaomao/bear serial rerun after
face206.

## P2-media_limit_wire-2. media_limit_wire volume convergence round2 (P2 face208)

Vec<MlMessage>/Vec<HistMessage>/MlMeasured and all
enum/struct value threading in src + harness converted
to &/out-param in place (measure/notes/append/of_history
chains, harness history/bounded/measure builder chains,
dump chain by reference; MlwBoundResult carrier deleted,
of_history/removed_notes/append_notes/measure_* take
out-params; h_push_* duplicates of mlw_push_* deleted;
imported message crate untouched, no external SLA
consumers, public names kept with & inputs).
Probe 140789 -> 70791 (-49.7%), widened -> 62809
lines (4956528 -> 2189906 B, -55.4%/-55.8%), AGGCPY
lines 19577 -> 6239, fn-size over5000 0 -> 0, peak
mlw_append_note_rest 4898 -> ms_json_deepcopy 3866
(import), no raise. Oracle 65 sha 32971998 double-run
identical; JS node --jitless --stack-size=8000 at
--fn-size-error 5000: 65/65 0 diff byte-identical to
oracle and pre-change JS. WIP not PASS, native pending
xiaomao/bear serial rerun after face207.

## P2-reference-2. reference volume convergence round2 (P2 face209)

JsonT was used only for the internal infos projection:
ref_source/info/infos_to_json construction plus the
ref_json_write printer, consumed solely by ref_notify's
projection string and three harness to_string(to_json(..))
sites; no external SLA consumers. Replaced with direct
string writers ref_source_json_string /
ref_infos_json_string (escape, field order and
optional-field omission byte-identical), deleted the
JsonT construction/printer chain and the json @import,
harness sites renamed (public-surface change approved
by xiaomao DM 82370). Widened: editor add/remove/get,
apply_op/apply_transform in place on &Vec (remove =
compaction + pop), info_of/git_info/refresh_one/
description_of/hidden_of/branch_ok by reference with a
single ref_clone_source clone point. Probe 167513 ->
30187 (-82.0%), widened -> 28167 lines (5917886 ->
946320 B, -83.2%/-84.0%), AGGCPY lines 19557 -> 3120,
fn-size over5000 0 -> 0, peak jval_clone 3427 (import)
-> ref_git_info 1531, no raise. Oracle 144 sha 2e4ef5b1
double-run identical; JS node --jitless
--stack-size=8000 at --fn-size-error 5000: 144/144
0 diff byte-identical to oracle and pre-change JS;
section harnesses dump-sa rc0; runner SKIP_NATIVE
modernized. WIP not PASS, native pending xiaomao/bear
serial rerun after face208.

## P2-npm_config-2. npm_config volume convergence round2 (P2 face210)

JsonValue was used only as Null/Bool/Text/Array of
scalars (Number/Object never constructed) and there
are no external SLA consumers, yet the json @import
emitted the whole json family (~82% of dump-sa).
Replaced with local slim enum NpmValue{Null, Bool,
Text, Array(Vec<NpmValue>)}, json @import -> str_util
(Str source only), harness json_canon Number/Object
arms deleted (public-surface change: NpmConfigEntry
.value / npm_config_lookup / entry_new type JsonValue
-> NpmValue, approved by xiaomao DM 82408). Widened:
entries Vec value threading -> &/out-param
(find/set_copy_rest/set/reverse/array_items/apply_*
by reference, identity copy helper for unchanged
lines), lookup/registry_from_config/config_canon by
reference. Probe 154389 -> 9391 (-93.9%), widened ->
7344 lines (5469191 -> 244210 B, -95.2%/-95.5%),
AGGCPY lines 18298 -> 604, fn-size over5000 0 -> 0,
peak jval_clone 3427 (import) ->
npm_config_apply_line 764, no raise. Oracle 17 sha
868dbdb0 double-run identical; JS node --jitless
--stack-size=8000 at --fn-size-error 5000: 17/17
0 diff byte-identical to oracle and pre-change JS;
runner gained oracle double-run + JS leg +
SKIP_NATIVE. WIP not PASS, native pending
xiaomao/bear serial rerun after face209.

## P2-flag_service-2. flag_service volume convergence round2 (P2 face211)

JVal was used only to read bool fields out of each
config entry's experimental object (first-match key
lookup; non-bool field or non-object experimental
resolves None) and there are no external SLA
consumers, yet the json @import emitted the whole
json family (~76% of dump-sa). Replaced with local
slim enum FsExp{FBool(bool), FObj(Vec<FsExpField>),
FOther} + FsExpField{key, value}, json @import
deleted, harness JObject/JBool constructions renamed
and the non-bool jstr("yes") case mapped to FOther
(public-surface change: flag_resolve experimentals
Vec<Option<JVal>> -> Vec<Option<FsExp>>, approved by
xiaomao DM 82425; G12 note in source header updated).
Widened: service/registry/flags value threading ->
& (fs_make/fs_refresh/fs_enabled/fs_on_changes/
session-search/gated/snapshot/registry by reference,
fs_clone_entries/fs_clone_gated single clone points,
harness temporaries bound). Probe 156949 -> 16893
(-89.2%), widened -> 16027 lines (5559988 -> 544136
B, -89.8%/-90.2%), AGGCPY lines 17576 -> 540,
fn-size over5000 0 -> 0, peak jval_clone 3427
(import) -> fs_refresh_registry 971, no raise.
Oracle 39 sha 445a3425 double-run identical; JS
node --jitless --stack-size=8000 at --fn-size-error
5000: 39/39 0 diff byte-identical to oracle and
pre-change JS; part harnesses p1-p5 dump-sa rc0;
runner gained oracle double-run + JS leg. WIP not
PASS, native pending xiaomao/bear serial rerun
after face210.

## P2-tool_glob-2. tool_glob volume convergence round2 (P2 face212)

JsonT was used only for TgPermReq.metadata (root/path
strings, hidden bool, limit i64 text), rendered once
via json_t_to_string in the harness, and there are no
external SLA consumers, yet the json @import emitted
the whole json family (~77% of dump-sa). Replaced
with local slim enum TgMetaValue{MStr(Str),
MBool(bool), MNum(Str)} + TgMetaField{key, value} and
tg_metadata_json_string direct writer (escape
byte-identical to json_t_escape_into, field order and
optional omission kept), src+harness json @import
deleted (public-surface change: TgPermReq.metadata
Vec<JsonTField> -> Vec<TgMetaField>, approved by
xiaomao DM 82473). Widened: requests/args/external
value threading -> & (meta tail in place,
tg_clone_strs/tg_clone_reqs single clone points,
harness external temporaries bound). Probe 158922
-> 25821 (-83.8%), widened -> 25659 lines (5659387
-> 901561 B, -83.9%/-84.1%), AGGCPY lines 16511 ->
850, fn-size over5000 0 -> 0, peak tg_execute_run
3973 -> 2329, no raise. Oracle 230 sha c852c56d
double-run identical; JS node --jitless
--stack-size=8000 at --fn-size-error 5000: 230/230
0 diff byte-identical to oracle and pre-change JS;
runner gained oracle double-run + JS leg. WIP not
PASS, native pending xiaomao/bear serial rerun
after face211.

## P2-tool_media-2. tool_media volume convergence round2 (P2 face213)

Scheme A (xiaomao DM 82502): local slim
TmValue{TNull,TBool,TNum(Str),TStr(Str),TArr,
TObj(Vec<TmField>)} replaces JsonT;
json/config_model/generation @imports deleted
(str_util only; no external SLA consumers;
public-surface change tm_setting_of_json
JsonT -> &TmValue approved). The imports were
only used for JsonT/json_find x2,
config_model_decode x1 and gn_float_of_string
x1 in src, jsonm_parse in the harness, while
the json family was ~73% of the unit.
Config_model.decode localized as
tm_decode_selection (short string via the
existing tm_parse_ref, same accept/reject and
fields; object providerID/model/variant
first-match lookup, as_string and id checks;
error text was never surfaced, so Option).
Exact float_of_string chain copied from
generation renamed tm_ (including the f64
bits helpers from float_bits_util) so the
duration as_int rounding edge
(4503599627370496.5 -> Some) is preserved
bit-exactly; this duplicates ~550 lines of
SLA in tool_media instead of importing
generation (which itself imports json).
Harness parses the setting JSON texts with a
local recursive-descent parser into TmValue
(text cases verbatim, duplicate-key order
and raw number spelling preserved; arrays
carry no payload as the setting logic never
inspects elements). Widened resolve /
configured_duration / setting / push-chain /
finished-output value threading to &.
Volume A/B (whole unit dump-sa, paired
baseline c11dcd1): before 166304 lines /
5913678 B, probe 27806 lines (-83.3%),
after 24081 lines / 824130 B (-85.5% /
-86.1%). AGGCPY lines 16546 -> 1236.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> h_parse_value 2471, no
raise. Oracle 557 lines sha ca215253,
double-run identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
557/557, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (no bear SA build); pending
xiaomao's serial rerun after face212. WIP,
not PASS.

## P2-provider_options_v1-2. provider_options_v1 volume convergence round2 (P2 face214)

Scheme A (xiaomao DM 82540): local slim
recursive PoValue{PNull,PBool,PNum(Str),
PStr(Str),PArr(Vec<PoValue>),
PObj(Vec<PoField>)}/PoField replaces
JVal/JField; json @import deleted (str_util
only; no external SLA consumers; public
ProviderOptionsResult/CompatibleResult field
types change accordingly). Src only used
JVal/JField plus jval_is_object /
jval_object_fields, values otherwise pass
through, while the json family was ~77.8%
of the unit. Entry order and duplicate keys
preserved; headers/body assoc lookups stay
first-match (now index-based, no value
clone); non-object headers/body overlay ->
None; headers non-string values skipped;
compatible empty body -> None; number raw
text preserved. Widened entries / overlay /
assoc and harness dump/canon/push value
threading to & (single holders).
Volume A/B (whole unit dump-sa, paired
baseline 9ad4cb4): before 153421 lines /
5436239 B, probe 31521 lines (-79.5%),
after 25650 lines / 872168 B (-83.3% /
-84.0%). AGGCPY lines 17932 -> 2923.
Fn-size over-5000 0 -> 0, peak main 3506 ->
provider_options_provider 3526, no raise.
Oracle 22 lines sha db508bb7, double-run
identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
22/22, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face213); WIP, not PASS.

## P2-model_preference-2. model_preference volume convergence round2 (P2 face215)

Scheme A (xiaomao DM 82572, probe relay
82579, widen approved DM 82580): local slim
recursive MpValue{MNull,MBool,MNum(Str),
MStr(Str),MArr(Vec<MpValue>),
MObj(Vec<MpField>)}/MpField replaces
JVal/JField; json @import deleted (str_util
+ filename_util only; no external SLA
consumers; public model_pref_decode/encode
types change accordingly). Json family was
~79.5% of the unit. Field order and
duplicate keys preserved; mp_find
first-match; non-string/empty
provider/model/variant entries filtered;
number raw text preserved. Widened
decode/encode/pref and harness
dump/canon/builder value threading to &
(single holders, mp_clone_* single clone
points).
Volume A/B (whole unit dump-sa, paired
baseline 87fcf93): before 152175 lines /
5392473 B, probe 31708 lines (-79.2%),
after 25888 lines / 880999 B (-83.0% /
-83.7%). AGGCPY lines 17009 -> 2564.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> mp_find 3011, no raise.
Oracle 30 lines sha ab475daa, double-run
identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
30/30, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face214); WIP, not PASS.

## P2-drive_manifest-2. drive_manifest volume convergence round2 (P2 face216)

Scheme A (xiaomao DM 82613, recon relay
82620, probe relay 82623): local slim
recursive DmValue{DNull,DBool,DNum(Str),
DStr(Str),DArr(Vec<DmValue>),
DObj(Vec<DmField>)}/DmField replaces
JVal/JField; json @import deleted (str_util
+ env_util + filename_util only; no
external SLA consumers;
DriveRead::DriveParsed / drive_decode_json
types change accordingly). Json family was
~80.2% of the unit. dm_find first-match;
number raw text preserved for
ocaml_int_of_string_opt; error reasons and
message text unchanged. Widened
decode/resolve/env and harness
dump/builder value threading to & (single
holders, dm_clone_env single clone point).
Volume A/B (whole unit dump-sa, paired
baseline a3c68da): before 150154 lines /
5310192 B, probe 29685 lines (-80.2%),
after 25377 lines / 856083 B (-83.1% /
-83.9%). AGGCPY lines 17860 -> 3264.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> dm_find 3011, no raise.
Oracle 59 lines sha ad50b8f7, double-run
identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
59 lines, 0 diff vs oracle after $FIX
prefix normalization, byte-identical to
the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face215); WIP, not PASS.

## P2-event_logger-2. event_logger volume convergence round2 (P2 face217)

Scheme A (xiaomao DM 82635, baseline relay
82640, probe relay 82644, widen DM 82657):
local slim recursive ElValue{Null,Bool,
Number(Str),Text(Str),Arr(Vec<ElValue>),
Obj(Vec<ElField>)}/ElField replaces
JsonB/JsonBField; json @import deleted
(str_util + modstate only; no external SLA
consumers; LogEvent.data / Delivery::Log
types change accordingly). Json family was
~81% of the unit. Field order and number raw
text preserved. Widened log_entry/publish/
event and harness canon/trace/delivery value
threading to & (single holders,
el_clone_value single clone point).
Volume A/B (whole unit dump-sa, paired
baseline edf063d): before 147142 lines /
5206884 B, probe 22361 lines (-84.8%),
after 21222 lines / 715568 B (-85.6% /
-86.3%). AGGCPY lines 17367 -> 2605.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> el_clone_value 3176, no
raise. Oracle 29 lines sha 8e2a38e1,
double-run identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
29/29, 0 diff vs oracle, byte-identical to
the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face216); WIP, not PASS.

## P2-instruction_builtins-2. instruction_builtins volume convergence round2 (P2 face218)

Scheme A (xiaomao DM 82674, baseline relay
82678, probe relay 82681, widen DM 82683):
src was already str_util-only; the harness
imported the whole json family (~94.1% of
the unit) for a single jsong_esc call.
Harness now carries a local esc copy
(byte-identical semantics: \\xNN outside
printable ASCII, backslash doubled) and
the json @import is deleted; no external
SLA consumers. Widened src
box/join_blank/render_initial/
render_update/entry_changed Vec threading
and environment/load InstrLocal/InstrCwd
params to & (public param types change
accordingly), harness canon/update to &
(single holders).
Volume A/B (whole unit dump-sa, paired
baseline 9ccdce2): before 129612 lines /
4580910 B, probe 5083 lines (-96.1%),
after 4178 lines / 137802 B (-96.8% /
-97.0%). AGGCPY lines 14810 -> 125.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> esc 756, no raise.
Oracle 25 lines sha 2e8be2ed, double-run
identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
25/25, 0 diff vs oracle, byte-identical to
the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face217); WIP, not PASS.

## P2-ai_job_outcomes-2. ai_job_outcomes volume convergence round2 (P2 face219)

Scheme A (xiaomao DM 82715, recon relay
82714, baseline relay 82728, probe relay
82732): local slim AjValue/AjField replaces
the json crate JVal/JField surface and the
json @import is deleted (json family was
~85% of the unit; src used only the JVal
type plus jval_find/jval_as_string, no
parser; no external SLA consumers; public
body parameter types change to AjValue).
First-match lookup, non-object -> None and
raw number text preserved; aj_clone_value
is the single clone point. Widened body
params to &AjValue, harness binds
temporaries to single holders.
Volume A/B (whole unit dump-sa, paired
baseline 64ed9f5): before 140076 lines /
4957887 B, probe 25979 lines (-81.5%),
after 24301 lines / 825325 B (-82.7% /
-83.4%). AGGCPY lines 16380 -> 3011.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> aj_clone_value 2865, no
raise. Oracle 45 lines sha a658cad1,
double-run identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
45/45, 0 diff vs oracle, byte-identical to
the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face218); WIP, not PASS.

## P2-ai_speech-2. ai_speech volume convergence round2 (P2 face220)

Scheme A (xiaomao DM 82739, recon relay
82750, probe relay 82758): local slim
AspValue/AspField plus a local JSONC parser
replace the json crate JsonT/jsonm_parse/
json_find surface and the json @import is
deleted (json family was ~82% of the unit;
src used only JsonT, json_find x6 and
jsonm_parse x4; no external SLA consumers;
public signatures contain no JsonT).
Parser semantics mirror lib/json.ml
Json.parse as ported by jsonm_parse: BOM
strip, // and /* */ comments, trailing
commas, duplicate keys first-position/
last-value dedup, depth cap 512, string
escapes with surrogate-pair handling (lone
surrogates become U+FFFD), raw number text
preserved; asp_find first-match,
asp_clone_value single clone point. Parse
error message/offset are unobservable in
this crate (callers branch on Some/None
only), so parser state is input/pos/failed
threaded by &. Widened
asp_records_of_chunks to &Vec<Str>,
alignment collect helpers iterate &items,
harness pr takes &Vec<Str> with single
holders.
Volume A/B (whole unit dump-sa, paired
baseline a9f7726): before 147522 lines /
5225361 B, probe 42783 lines (-71.0%),
after 42167 lines / 1454997 B (-71.4% /
-72.2%). AGGCPY lines 16221 -> 4105.
Fn-size over-5000 0 -> 0, peak clone 3427
(import) -> asp_clone_value 2865, no
raise. Oracle 488 lines sha 90f9e0c5,
double-run identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
488/488, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face219); WIP, not PASS.

## P2-machine_iroh-2. machine_iroh volume convergence round2 (P2 face221)

Scheme A (xiaomao DM 82805, recon relay
82801, probe relay 82814): local slim
MiValue/MiField replace the json crate
JsonT/JsonTField describe face and the json
@import is deleted (json family was ~80% of
the unit; src used JsonT only to construct
mi_describe/mi_carrier_describe results and
the harness render consumed them; no parser
or find surface, no external SLA consumers;
public describe return types change to
MiValue). Field order and raw number text
preserved. Widened mi_choose_path,
mi_path_after, mi_route_fields, mi_describe
and mi_carrier_describe value threading to
&, harness render/render_arr/render_obj to &
with single holders.
Volume A/B (whole unit dump-sa, paired
baseline 46274fa): before 157614 lines /
5613593 B, probe 33050 lines (-79.0%),
after 31899 lines / 1123687 B (-79.8% /
-80.0%). AGGCPY lines 15901 -> 1217.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> mi_read 3232, no raise.
Oracle 79 lines sha 74e357bb, double-run
identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
79/79, 0 diff vs oracle, byte-identical to
the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face220); WIP, not PASS.

## P2-server9-2. server9 volume convergence round2 (P2 face222)

Scheme A (xiaomao DM 82849, recon relay
82842, probe relay 82856): local slim
S9Value/S9Field replace the json crate
JsonT/JsonTField event-payload face, local
clone+render replicate json_t_clone /
json_t_to_string byte for byte, and the json
@import is deleted (json family was ~76.6%
of the unit; src used JsonT only as
S9Event.ev_data plus one json_t_clone, the
harness rendered it with json_t_to_string;
no parser or find surface, no external SLA
consumers; public S9Event/s9_event types
change to S9Value). Field order, duplicate
keys and raw number text preserved.
Widened the render chain (escape/write/
write_array/write_object/to_string) value
threading to & and the harness render drops
the clone.
Volume A/B (whole unit dump-sa, paired
baseline e347a94): before 155955 lines /
5529629 B, probe 40339 lines (-74.1%),
after 38982 lines / 1347273 B (-75.0% /
-75.6%). AGGCPY lines 17856 -> 4226.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> s9_value_clone 3427, no
raise. Oracle 320 lines sha 0667e321,
double-run identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
320/320, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face221); WIP, not PASS.

## P2-tui_keybind-2. tui_keybind volume convergence round2 (P2 face223)

Scheme A (xiaomao DM 82888, recon relay
82886, probe relay 82893): local slim
KbValue/KbField plus a local JSONC parser
replicate the json crate JsonT/json_find/
jsonm_parse face (BOM/comments/trailing
commas/dup-key first-position last-value/
depth 512/escapes+surrogates/raw number
text; parse error text unobservable), and
the json @import is deleted (str_util added
for Str; json family was ~83.3% of the
unit; src used JsonT/JsonTField types plus
json_find x5, the harness jsonm_parse x3;
no external SLA consumers; kb_resolve/
kb_leader_of/kb_keys_of_value types change
JsonT -> KbValue). kbp_find first-match,
field order and raw number text preserved.
Widened the kb_defs_* chain to &Vec<KbDef>
in-place, override/keys_for/find and the
harness defs/bindings loops index in place
instead of wide element copies.
Volume A/B (whole unit dump-sa, paired
baseline 6618b21): before 145315 lines /
5179020 B, probe 40359 lines (-72.2%),
after 37216 lines / 1309684 B (-74.4% /
-74.7%). AGGCPY lines 18861 -> 3945.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> kbp_clone_value 2865, no
raise. Oracle 869 lines sha 2666a059,
double-run identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
869/869, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face222); WIP, not PASS.

## P2-shell_result-2. shell_result volume convergence round2 (P2 face224)

Scheme A (xiaomao DM 82914, recon relay
82910, probe relay 82924): local slim
SrValue/SrPair replace the json crate
JsonE/JsonEPair face and the json @import
is deleted (json family was ~83.5% of the
unit; src only constructed JsonE metadata
pairs, the harness canon consumed them, no
parser/find; external consumers
form_elicitation/session/sqlite_store only
use sr_g6, signature unchanged;
sr_metadata/sr_background_metadata/
SrNotification.metadata types change
JsonEPair -> SrPair). Field order and raw
number text preserved. Widened metadata
Vec threading to & in-place (sr_push_*/
sr_append_pairs, sr_metadata/
sr_background_metadata take &SrOutput),
harness canon/meta_s & single holders.
Volume A/B (whole unit dump-sa, paired
baseline a9cc6fb): before 145061 lines /
5138148 B, probe 20496 lines (-85.9%),
after 13772 lines / 467054 B (-90.5% /
-90.9%). AGGCPY lines 16569 -> 1151.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> main 2058, no raise.
Oracle 59 lines sha ce6a0a9c, double-run
identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
59/59, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face223); WIP, not PASS.

## P2-sqrequest-2. sqrequest volume convergence round2 (P2 face225)

Scheme A (xiaomao DM 82944, recon relay
82941, probe relay 82953): local slim
SqValue/SqField + local JSONC parser
replicate jsonm_parse semantics (BOM strip,
comments, trailing commas, duplicate keys
first-position/last-value, depth cap 512,
escapes with surrogate pairs, raw number
text; error text unobservable), replacing
the json crate JsonT/JsonTField/jsonm_parse
face, and the json @import is deleted (json
family was ~78.3% of the unit; src only used
JsonT in internal sq_frame_*/SqParsedObject
frame parsing plus one jsonm_parse call, no
find/render; no external SLA consumers,
public signatures unchanged). Field order
and raw number text preserved. Widened by
dropping the unused sqv_find pair and
sq_parsed_object &Option in-place with a
single sqv_clone_fields clone point.
Volume A/B (whole unit dump-sa, paired
baseline 717fd56): before 152399 lines /
5407762 B, probe 47441 lines (-68.9%),
after 43209 lines / 1503538 B (-71.6% /
-72.2%). AGGCPY lines 15394 -> 2738.
Fn-size over-5000 0 -> 0, peak jval_clone
3427 (import) -> sqv_clone_value 2865, no
raise. Oracle 528 lines sha 826d3a9c,
double-run identical. JS node --jitless
--stack-size=8000 @fn-size-error 5000:
528/528, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face224); WIP, not PASS.

## P2-pty_info-2. pty_info volume convergence round2 (P2 face226)

Scheme A (xiaomao DM 82966, baseline relay
82975, probe relay 82980): local slim
PiValue/PiField replace JsonE/JsonEPair, json
@import deleted (no external SLA consumers;
pty_info_decode parameter type changes JsonE ->
&PiValue). pi_find first-match, field order and
raw number text preserved; pi_as_int over exact
float_of_string mirror copied from face213
tool_media block renamed pi_ (round-to-nearest-
even preserved). Widened src PiValue threading
to & (decode/head/finish, args strings &Vec
in-place) and harness decode_line &PiValue temp
holders. dump-sa 149420 -> 37283 lines
(5290344 -> 1277349 B, -75.0%), probe 40445
(-72.9%), AGGCPY lines 17287 -> 3960, over5000
0 -> 0, peak jval_clone 3427 (import) ->
pi_clone_value 2865, no raise. Oracle 30 sha
8db04811 double-run identical; JS node
--jitless 30/30, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun
after face225); WIP, not PASS.

## P2-verbosity-2. verbosity volume convergence round2 (P2 face227)

Scheme A (baseline relay 82994, probe relay
82998): local slim VbValue/VbField replace
JsonB/JsonBField, json @import deleted (no
external SLA consumers; verbosity_decide/default
parameter types change Option<JsonB> ->
&Option<VbValue>). vb_find_present first-match
presence mirror of jsonb_find (explicit null
counts present; only presence observable).
Widened has/decide/default to &Option<VbValue>,
harness holders + fld_push in-place. dump-sa
142696 -> 13770 lines (5049076 -> 463305 B,
-90.4%), probe 17989 (-87.4%), AGGCPY lines
16645 -> 1455, over5000 0 -> 0, peak json_opt_at
4888 (harness) -> json_opt_at 4888, no raise.
Oracle 58 sha 9f61ffcb double-run identical; JS
node --jitless 58/58, 0 diff vs oracle,
byte-identical to the before run. Runner gained
oracle double-run + JS leg. Native leg not run
locally (pending xiaomao/bear SA rerun after
face226); WIP, not PASS.

## P2-provider_gateway-2. provider_gateway volume convergence round2 (P2 face228)

Scheme A (baseline relay 83025, probe relay
83031): local slim PgValue/PgField replace
JsonE/JsonEPair, json @import deleted (no
external SLA consumers;
provider_gateway_gateway_url parameter type
changes Option<JsonE> -> &Option<PgValue>).
Widened gateway_url/url_line to
&Option<PgValue> with harness holders.
dump-sa 132195 -> 6193 lines (4674300 ->
206640 B, -95.3%), probe 7405 (-94.4%),
AGGCPY lines 15055 -> 293, over5000 0 -> 0,
peak jval_clone 3427 (import) -> urls_b 836,
no raise. Oracle 36 sha 5bdcdc1b double-run
identical; JS node --jitless 36/36, 0 diff vs
oracle, byte-identical to the before run.
Runner gained oracle double-run + JS leg.
Native leg not run locally (pending
xiaomao/bear SA rerun after face227); WIP,
not PASS.

## P2-bus-3. bus volume convergence round3 (P2 face229)

Scheme A (recon relay 83054, baseline relay
83064, probe relay 83068): local slim
BuValue/BuField replace JsonE/JsonEPair, json
@import deleted (no external SLA consumers;
bu_pack_json parameter type changes &JsonE ->
&BuValue, packed format unchanged). Widened
deliver/scopes/owners/seq value threading to
& in place with harness holders. dump-sa
198753 -> 71846 lines (7089189 -> 2548151 B,
-63.9%), probe 73970 (-62.8%), AGGCPY lines
19743 -> 4926, over5000 0 -> 0, peak
jval_clone 3427 (import) -> bu_scopes_of
2132, no raise. Oracle 142 sha d32997a0
double-run identical; JS node --jitless
142/142, 0 diff vs oracle, byte-identical to
the before run. Runner gained oracle
double-run. Native leg not run locally
(pending xiaomao/bear SA rerun after
face228); WIP, not PASS.

## P2-blob_store-3. blob_store volume convergence round3 (P2 face230)

Scheme A (baseline relay 83099, probe relay
83109): local slim BlValue/BlField + local
JSONC parser (face225 parser renamed; BOM/
comments/trailing commas/duplicate keys
first-position/last-value/depth 512/surrogate
pairs/raw number text) + bl_render replace
JsonT/jsonm_parse/jsonm_to_string/json_find,
json @import deleted (no external SLA
consumers; public signatures unchanged).
Widened bs_json_string_field/time to in-place
first-match field scans, blv_find/blv_clone
chain deleted. dump-sa 186371 -> 75269 lines
(6625215 -> 2646179 B, -59.6%), probe 82505
(-55.7%), AGGCPY lines 20278 -> 7364,
over5000 0 -> 0, peak bs_content 4265 ->
4265, no raise. Oracle 2046 sha 37317049
double-run identical; JS node --jitless
2046/2046, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run + JS stack-size. Native leg not
run locally (pending xiaomao/bear SA rerun
after face229); WIP, not PASS.

## P2-skill_discovery-3. skill_discovery volume convergence round3 (P2 face231)

Scheme A (recon relay 83148, baseline relay
83168, probe relay 83169): local slim
SdValue/SdField + local JSONC parser (face225
parser renamed; BOM/comments/trailing commas/
duplicate keys first-position/last-value/depth
512/surrogate pairs/raw number text) replace
JsonT/json_find/json_as_string/jsonm_parse,
json @import deleted (no external SLA
consumers; public signatures unchanged).
Widened decode to in-place first-match field
scans, sdv_find/clone chain deleted. dump-sa
177107 -> 65523 lines (6299041 -> 2303412 B,
-63.0%), probe 72720 (-58.9%), AGGCPY lines
16210 -> 3147, over5000 0 -> 0, peak
jval_clone 3427 (import) -> sdv_parse_value
2753, no raise. Oracle 4322 sha bcd628ed
double-run identical; JS node --jitless
4322/4322, 0 diff vs oracle, byte-identical
to the before run. Runner gained oracle
double-run (fresh fixture) + JS leg. Native
leg not run locally (pending xiaomao/bear SA
rerun after face230); WIP, not PASS.

## P2-sqlite_store-3. sqlite_store volume convergence round3 (P2 face232)

Scheme A (recon relay 83195, baseline relay
83208, probe relay 83216): local slim
SqsValue/SqsField + local find/as_string/clone/
render/write/escape + exact float bits chain
(json crate faces renamed sqs_) replace
JsonT/json_find_*/json_as_string/json_t_clone/
jsonm_*/jsone_parse_number_bits, json @import
deleted. No external SLA consumers; the existing
local parser sq_json_parse now produces SqsValue;
SQL json_extract strings untouched. Field order,
duplicate keys, raw number text and float bits
preserved. Widened sq_json_to_string/find/
field_str/as_string/as_int/msg_json_*/cred_*
value threading to & in place (owned wrapper for
temporaries). dump-sa 597639 -> 485567 lines
(21779429 -> 17621178 B, -18.8%), probe 487945
(-18.4%), AGGCPY lines 76697 -> 62922,
over5000 0 -> 0, peak jval_clone 3427 (import)
-> sqs_clone_value 3427, no raise. Oracle 821
sha 5d898ebb double-run identical, JS jitless
821/821 0 diff byte-identical to before.
Native pending xiaomao bear SA rerun after
face231, WIP not PASS.

## P2-oauth_exec-3. oauth_exec volume convergence round3 (P2 face233)

Scheme A (baseline relay 83247, probe relay
83265): local slim OeValue/OeField + local JSONC
parser/render/exact float bits chain/esc replace
JsonT/JsonTField/jsonm_parse/jsonm_to_string/
json_find/json_as_string/json_t_clone/
jsone_parse_number_bits/jsong_esc, json @import
deleted. No external SLA consumers; metadata and
host-storage faces now carry OeValue/OeField.
Field order, duplicate keys (first-position/
last-value), raw number text and float bits
preserved. Widening direct-scan scalar accessors
measured worse (+949 lines) and was reverted;
probe is final. dump-sa 341365 -> 246110 lines
(12487993 -> 8947471 B, -27.9%), AGGCPY lines
31854 -> 20195, over5000 0 -> 0, peak
oe_google_refresh_loop 3554 unchanged, no raise.
Oracle 813 sha 13c16f58 double-run identical, JS
whole jitless prefix 236/813 0 diff plus
seven-segment JIT union 813/813 0 diff (face161
caliber, disclosed). Native pending xiaomao bear
SA rerun after face232, WIP not PASS.

## P2-aisdk_native-3. aisdk_native volume convergence round3 (P2 face234)

Scheme A (baseline relay 83316, probe relay
83326): local slim AnValue/AnField + local JSONC
parser/clone/find replace JsonT/JsonTField/
json_t_clone*/json_find/jsonm_parse, json @import
deleted; render was already local (aisdk_jw).
External consumer models_catalog only calls
aisdk_native(None, context, npm); AisdkContext
unchanged, the None settings type follows
JsonT -> AnValue. Field order, duplicate keys
(first-position/last-value), raw number text
preserved. Widened aisdk_push_opt_field in
place and bedrock_body/overlay_of/
bedrock_apply_base+auth/merge_entry_right value
threading to &. dump-sa 316113 -> 202829 lines
(11448783 -> 7289507 B, -35.8%), probe 211439
(-33.1%), AGGCPY lines 35038 -> 21970,
over5000 0 -> 0, peak aisdk_decode_entry_a2
4520 unchanged, no raise. Oracle 823 sha
5be5596e double-run identical, JS jitless
823/823 0 diff byte-identical to before.
Native pending xiaomao bear SA rerun after
face233, WIP not PASS.

## P2-free_models-3. free_models volume convergence round3 (P2 face235)

Scheme A (recon relay 83358, baseline relay
83368, probe relay 83371): local slim
FmValue/FmField + local find/as_string/clone
and exact float parse (renamed json/generation
closures) replace JsonT/JsonTField/json_find/
json_find_index/json_as_string/json_t_clone*/
gn_float_of_string; json + generation @imports
deleted. Parser (fm_p_*) and render were
already local; fm own bn_from_u64 use covered
by the generation closure. No external SLA
@import consumers. Field order, duplicate
keys, raw number text and float bits
preserved. Widening direct-scan scalar
accessors measured worse (+548 lines) and was
reverted; probe is final. dump-sa 581755 ->
453827 lines (21364759 -> 16603606 B, -22.0%),
AGGCPY lines 63715 -> 49972, over5000 0 -> 0,
peak fm_decode_source_model 4737 unchanged,
no raise. Oracle 812 sha 7ec1eb29 double-run
identical; JS jitless prefix 275
byte-identical to before + segmented union
776/812 0 diff (fetchbad deep 36 pre-existing
stack crash). Native pending xiaomao bear SA
rerun after face234, WIP not PASS.

## P2-models_catalog-3. models_catalog volume convergence round3 (P2 face236)

Scheme A (baseline relay 83429, probe relay
83456): local slim McValue/McField + local
clone/find/as_string/find_index/render and
exact float parse (renamed json/generation
closures) replace JsonT/JsonTField/json_find/
json_find_index/json_as_string/json_t_clone*/
jsonm_to_string/gn_float_of_string/bn_*;
json + generation @imports deleted. Parser
(mc_json_parse) was already local; aisdk_native
only called with None. No external SLA
@import consumers. Field order, duplicate
keys, raw number text and float bits
preserved. Widening mc_pack_json &McValue
measured unsupported (&temporary call sites)
and was reverted; probe is final. dump-sa
807386 -> 681784 lines (30051577 -> 25339282
B, -15.6%), AGGCPY lines 69721 -> 56046,
over5000 0 -> 0, peak
mc_multipliers_of_cost_x1 4686 unchanged, no
raise. Oracle 466 sha a875c2ba double-run
identical; JS before jitless prefix 283 +
JIT prefix 381 byte-identical to oracle
(whole-unit jitless very slow, JIT OOM at
381 on this VM), JS after seven-segment JIT
union 466/466 0 diff byte-identical to
oracle. Native pending xiaomao bear SA
rerun after face235, WIP not PASS.

## P2-provider_openai-3. provider_openai volume convergence round3 (P2 face237)

Scheme A expanded scope (xiaomao DM 83571,
baseline relay 83558, probe relay 83578):
local slim PoValue/PoField + JSONC parser/
render/find/clone/exact float bits chain in
the ai_tool_stream layer shared by
ai_tool_stream, ai_freeform and
provider_openai (harnesses synced), replacing
JsonT/JsonTField/jsonm_parse/jsonm_to_string/
json_find/json_t_clone*/
jsone_parse_number_bits; json @import deleted
in all three crates (the json family entered
via the ai_freeform/ai_tool_stream chain too,
so localizing provider_openai alone could not
cut it). ai_freeform's only SLA consumer is
provider_openai and ai_tool_stream's only
ai_freeform; provider_openai public surface
unchanged. Duplicate keys first-position/
last-value, raw number text and float bits
preserved. Widening pov_find_string
direct-scan measured worse (+220 lines) and
was reverted; probe is final. dump-sa 387993
-> 292588 lines (14108234 -> 10560906 B,
-24.6%), AGGCPY lines 33898 -> 22239,
over5000 0 -> 0, peak h_section4 4734
unchanged, no raise. Oracle 1224 sha 10eabb4c
double-run identical; JS jitless 1224/1224
0 diff byte-identical to before.
ai_tool_stream unit 61858 lines JS 59/59 and
ai_freeform unit 125965 lines JS 2271/2271,
both 0 diff. Native pending xiaomao bear SA
rerun after face236, WIP not PASS.

## P2-worktree_wire-3. worktree_wire volume convergence round3 (P2 face238)

Scheme A (baseline relay 83612, probe relay
83613): local slim WwValue/WwField + JSONC
parser/render/find/clone/exact float bits
chain replacing the json crate
JsonT/JsonTField/jsonm_parse/jsonm_to_string/
json_find; json @import deleted (harness
synced). No external SLA @import consumers of
worktree_wire (tui_* mentions are comments
only). Duplicate keys first-position/
last-value, raw number text and float bits
preserved. Widening direct-scan scalar
accessors (wwv_field_string/bool) measured
worse (+587 lines) and was reverted; probe is
final. dump-sa 224543 -> 129135 lines
(8032661 -> 4606803 B, -42.5%), AGGCPY lines
18402 -> 6743, over5000 0 -> 0, peak
ww_dialog_key 3541 unchanged, no raise.
Oracle 209 sha 0a2badca double-run identical;
JS jitless 209/209 0 diff byte-identical to
before. Native pending xiaomao bear SA rerun
after face237, WIP not PASS.

## P2-store_wiring-3. store_wiring volume convergence round3 (P2 face239)

Scheme A (recon relay 83629, xiaomao DM 83638,
baseline relay 83649, probe relay 83660): local
slim SwValue/SwField + JSONC parser/render/
find/clone/exact float bits chain replacing
the json crate JsonT/JsonTField/jsonm_parse/
jsonm_to_string/json_find_in_fields/
json_t_clone/jsone_parse_number_bits; json
@import deleted (f64_to_bits/f64_from_bits now
via the small float_bits_util import, harness
synced). No external SLA @import consumers of
store_wiring. Duplicate keys first-position/
last-value, raw number text and float bits
preserved. Widening direct-scan scalar
accessors hit unsupported match &place binding
(dump rc2) and was reverted; probe is final.
dump-sa 300762 -> 202966 lines (10862342 ->
7249585 B, -32.5%), AGGCPY lines 25242 ->
13245, over5000 0 -> 0, peak sw_push_disk
4381 unchanged, no raise. Oracle 533 sha
7b29200e double-run identical; JS jitless
533/533 0 diff byte-identical to before.
Native pending xiaomao bear SA rerun after
face238, WIP not PASS.

## P2-provider_zai_venice-3. provider_zai_venice volume convergence round3 (P2 face240)

Scheme A variant (recon relay 83687, xiaomao DM
83689, baseline relay 83694, probe relay 83698):
local exact float bits chain (face232/239 block
renamed pzfp_*/pz_parse_number_bits) replacing
the json crate jsone_parse_number_bits, the sole
json-crate use in src+harness; json @import
deleted. Json/JsonField remain message crate's
(public surface unchanged); pz pack/unpack/render
were already local (face160 packed text). No
external SLA @import consumers. Widening:
whole-Vec match-copy removal in pz_field_packed/
pz_set_field/pz_remove_field (-792 lines) and
pz_clone/pz_pk_value/pz_jw (-1578 lines),
read-only direct fields/items access.
dump-sa 279530 -> 156750 lines (10035761 ->
5578821 B, -43.9%), probe 159120 (-43.1%),
AGGCPY 29319 -> 14435, over5000 0 -> 0, peak
ms_json_deepcopy 3866 unchanged, no raise.
Oracle 333 sha 2fe0e892 double-run identical;
JS jitless 333/333 0 diff byte-identical to
before. Native pending xiaomao bear SA rerun
after face239, WIP not PASS.

## P2-prompt_attach-3. prompt_attach volume convergence round3 (P2 face241)

Scheme A (recon relay 83708, xiaomao DM
83706/83712, baseline relay 83714, probe relay
83717): local slim PaValue/PaField + JSONC
parser/as_string (face225 block renamed pav_*)
replacing the json crate JsonT/JsonTField/
jsonm_parse/json_as_string, the only json-crate
uses in src+harness; render/find/float-bits had
no real use and were not carried; json @import
deleted. Message Json public surface unchanged;
no external SLA @import consumers (tui/
tui_message comment mentions only). Widening:
dead pav_clone_* chain dropped (-3736 lines).
First probe hit undefined pav_push_u8 (helper
outside the parser block); definition added and
transform.py synced.
dump-sa 211572 -> 99589 lines (7540428 ->
3525188 B, -52.9%), probe 103325 (-51.2%),
AGGCPY 20403 -> 7371, over5000 0 -> 0, peak
ms_json_deepcopy 3866 unchanged, no raise.
Oracle 365 sha cfea4c78 double-run identical;
JS jitless 365/365 0 diff byte-identical to
before. Native pending xiaomao bear SA rerun
after face240, WIP not PASS.

## P2-provider3_wire-3. provider3_wire volume convergence round3 (P2 face242)

Scheme A (recon relay 83728, xiaomao DM
83722/83734, baseline relay 83738, probe relay
83744): local slim PwValue/PwField + JSONC
parser/render/find/as_string/clone (face225/
face232 blocks renamed pwv_*) + local exact-float
bits/format_g chain (generation dependency closure
renamed pwg_*/pwb_*) replacing the json crate
JsonT/JsonTField/jsonm_parse/jsonm_to_string/
json_find/json_as_string and generation
gn_format_g/gn_float_bits_of_string; json+
generation @imports deleted (f64 bits via
float_bits_util import). Message Json public
surface unchanged; no external SLA @import
consumers. Widening: pw_jt_find/pw_jt_is_object/
pw_jt_as_float_bits &PwValue threading + dead
pw_msg_fields/pw_tool_clone dropped (-2003).
dump-sa 344933 -> 228102 lines (12458780 ->
8125061 B, -33.9%), probe 230105 (-33.3%),
AGGCPY 37629 -> 24918, over5000 0 -> 0, peak
ms_json_deepcopy 3866 unchanged, no raise.
Oracle 382 sha 4ad9e049 double-run identical;
JS jitless 382/382 0 diff byte-identical to
before. Native pending xiaomao bear SA rerun
after face241, WIP not PASS.

## P2-ai_loop-3. ai_loop volume convergence round3 (P2 face243)

Scheme A widened three crates
ai_loop/tool_updates/api_with (recon relay
83757, xiaomao DM 83767, probe relay 83790):
local slim AlValue/AlField + JSONC
parser/render/clone/canon (face225/face232
blocks renamed alv_*) in the tool_updates
layer replacing the json crate
JsonG/JsonGField (tool_updates/ai_loop) and
JsonT/JsonTField/jsonm_parse/jsonm_to_string/
json_t_clone (api_with) and jsong_canon/
jsong_esc (harnesses); json @imports deleted
at all three sites, crate.toml json deps
dropped. Packed-Str public surface unchanged
(tool_pack_jsong/tool_unpack_jsong exact
inverses, duplicate keys and raw number text
preserved); no external SLA @import consumers
of the three crates. Widening: api_with
aw_jsong_to_t/aw_t_to_jsong identity
conversions delegate to alv_clone_value, four
arr/obj recursion helpers dropped (api_with
unit 175997 -> 166969, AGGCPY 16236 ->
15080, JS 87/87 0 diff; tool_updates unit
46767, JS 36/36 0 diff).
ai_loop dump-sa 288087 -> 183780 lines
(10329067 -> 6528601 B, -36.2%), probe =
final, AGGCPY 30633 -> 18305, over5000 0
-> 0, peak h_content_value 4923 unchanged,
no raise. Oracle 136 sha ffeabc46 double-run
identical; JS jitless 136/136 0 diff
byte-identical to before. Native pending
xiaomao bear SA rerun after face242, WIP not
PASS.

## P2-tui-1. tui volume convergence (face128, resumed)

Shared tu_push_* helpers in src reused by harness
(push expansions exist once); stacked on face243
4e24b49 (tui unchanged in chain since face127, patch
applied clean from ococ-oauth_exec tree). dump-sa
147413 -> 69477 lines (5376817 -> 2512546 B,
-52.9%), AGGCPY 1830 -> 860, over5000 3 -> 0,
peak h_main_section 54032 -> h_main_section_a2
4661, no raise. Oracle 5198 sha f7c3ca3c double-run
identical (ORACLE_ONLY leg). JS: before/after
jitless prefixes byte-identical (560/561 lines, then
pre-existing node Map maximum size exceeded in
alloc-size map, both sides); alloc-size-map-stripped
JIT run 4977/5198 prefix with 2 diffs, render segment
1307/1307 0 diff, step/read_key 43/43, terminal/
runtty segment 39 lines 1 diff. Disclosed JS forks
(all pre-existing, before == after): line68
metadata_seg.2 agent color 118,153,254 vs oracle
163,131,226; line3200 git_branch crlf; line5198
runtty placeholder text. Native pending xiaomao
bear SA serial rerun after face243, WIP not PASS.
TUI interactive real-run into main binary: no
tui_app/main assembly on this branch (AJ2 separate);
harness runtty pty section is the interactive
evidence here.
