# Rattle port of duck-db (duck-rattle)

User direction (2027-01-02, main chat): the OCaml branch is
paused (duck-db pushed at phase362 `4d25ab8`); refactor the
current duck work with Rattle + precompiled std (`.rti`), then
continue. Method (user, same day): first copy the original
OCaml duck-db with 8 parallel threads, shard by module; after
the copy, fix and improve; when complete, compare Rattle vs
OCaml compile speed and the generated binary vs sqlite.

Copy phase rule: semantic / format / protocol equivalence
first, no improvements, no redesign. The OCaml implementation
is the reference and the differential oracle; it is read-only
on this branch.

## Invariants (unchanged from duck-db)

- Independent duck binary / daemon; ococ keeps calling it the
  way it calls sqlite. No sqlite fallback, ever.
- DUCKDB7 plaintext format and DUCKDB8 sealed envelope stay
  byte-compatible; daemon frame protocol stays compatible
  (hello version, op set, error classes).
- API surface keeps tracking sqlite semantics as closely as
  the OCaml version does, including its documented deviations
  (docs/DUCK-DB.md) until the fix/improve phase re-judges them.
- Encryption default on, machine-code mode by default in
  OCOC; basic compression / basic encryption only.
- PIE kept; fsync before ack; RSS budget gates unchanged
  (hot tree Pss < 40MiB gate, reader/daemon routing).
- Two true blockers unchanged and not cleared by the port:
  real opencode.db body differential, Windows/macOS CI run.
  No full-superiority-over-sqlite claim.

## Toolchain (R1, measured 2027-01-02)

- Compiler: community prebuilt Rattle, upstream
  anthropics/rattle commit `3237c1496`, binary SHA-256
  `f33002fbf311d44a0c1d4df229dbcbed5bdb06e401a992fb12f615fdc35747e0`
  (verified against the tutorial value), at
  `~/workspace/local-tools/rattle-3237c1496/rattle`.
  Research preview, compiler itself unverified.
- std source: same commit, `rattle/library/`, at
  `~/workspace/rattle-src/` (7 crates core/os/global/access/
  alloc/heap/std, ~206k lines).
- Precompiled std: `~/workspace/local-tools/rattle-stdlib-prebuilt/`
  (28 files `.rti/.rtc/.rtg/.rts`, 33MiB), built once in
  9.16s wall, 166.5MiB peak child RSS. Every build after
  that passes `.rti` roots only; passing std source roots
  recompiles all of std and is forbidden in build scripts.
- Bench (tutorial section 4): output `9227465 299999995`
  verified; build 75/26/19ms over 3 trials, ~29MiB peak;
  run 328ms. Binary is static-pie, 85KiB unstripped.
- First slice build (`rattle/build.sh`): 398ms cold,
  36.4MiB peak, 154KiB static-pie binary.

## Inventory (OCaml reference, phase362)

| module | lines | shard |
|---|---:|---|
| lib/duck_db.ml | 31987 | S1 core format/engine |
| lib/sqlite_store.ml | 12441 | S5 ococ store integration |
| lib/duck_fts.ml | 10344 | S2 FTS |
| lib/duck_serve.ml | 7872 | S3 daemon serve |
| lib/duck_domain.ml | 6762 | S4 domain ops |
| lib/duck_stubs.c | 4201 | S1 (C hot paths, re-judge in Rattle) |
| lib/duck_sealed.ml | 2939 | S6 sealed |
| lib/duck_client.ml | 2448 | S7 client |
| lib/duck_tokenizer.ml | 2085 | S6 tokenizer |
| lib/duck_cli.ml | 1260 | S7 CLI |
| lib/duck_geopoly.ml | 837 | S7 geopoly |
| lib/duck_backend.ml | 644 | S5 backend |
| bin/duck_reader_main.ml | 584 | S8 reader main |
| lib/duck_lookup.ml | 236 | S7 lookup |
| bin/duck_main.ml | 115 | S8 duck main |
| lib/duck_convert.ml | 94 | S7 convert |
| total | 84849 | 345 test_duck files as oracle corpus |

## Eight shards (copy phase, disjoint files)

Each shard writes only its own files under `rattle/src/`,
with its own synthetic tests under `rattle/test/`. No shard
commits; the coordinator integrates, wires modules into
`main.rt`, builds, and commits locally. Copy = direct
translation of the OCaml semantics, including error strings
and documented deviations, unless the Rattle std cannot
express it (then record the gap here, do not redesign).

- S1 core: `duck_db.ml` + `duck_stubs.c` ->
  `rattle/src/db_*.rt` (format frames, directory, segments,
  journal, kv/table engine, indexes, compaction, recovery).
  Largest shard; lands in sub-slices (format read, format
  write, engine ops, journal/recovery, indexes).
- S2 FTS: `duck_fts.ml` -> `rattle/src/fts.rt` (inverted
  index, phrase/prefix/boolean, bm25, packed sidecar).
- S3 serve: `duck_serve.ml` -> `rattle/src/serve.rt`
  (daemon protocol, group commit, checkpoint, helper
  delegation, connection bounds).
- S4 domain: `duck_domain.ml` -> `rattle/src/domain.rt`
  (33-table domain ops, FK dispatch, sync_rows).
- S5 store: `sqlite_store.ml` + `duck_backend.ml` ->
  `rattle/src/store.rt`, `rattle/src/backend.rt` (ococ
  integration seam, routing reader vs daemon).
- S6 sealed+tokenizer: `duck_sealed.ml` +
  `duck_tokenizer.ml` -> `rattle/src/sealed.rt`,
  `rattle/src/tokenizer.rt` (DUCKDB8, AES-256-GCM, machine
  key, FTS tokenization incl. CJK deviation).
- S7 client/cli/misc: `duck_client.ml`, `duck_cli.ml`,
  `duck_geopoly.ml`, `duck_lookup.ml`, `duck_convert.ml`
  -> `rattle/src/client.rt`, `cli.rt`, `geopoly.rt`,
  `lookup.rt`, `convert.rt`.
- S8 mains/reader/harness: `bin/duck_main.ml`,
  `bin/duck_reader_main.ml` -> `rattle/src/main.rt`
  (exists, R1 slice), `rattle/src/reader.rt`; owns the
  differential harness porting `test/test_duck_*.ml`
  checks to synthetic Rattle-side tests.

## Order

1. R1 (done): toolchain, precompiled std, bench, this plan,
   first slice `info` (DUCKDB7 header/directory, counts
   match OCaml dump oracle on a synthetic file).
2. Copy batch 1: each shard lands its first compilable
   sub-slice with synthetic tests (types + core entry points
   translated, gaps listed).
3. Copy batches until the whole surface builds as one
   `duck-rattle` binary and passes the differential corpus
   against OCaml duck and the sqlite oracle.
4. Fix/improve phase: only after the copy is complete.
   Re-judge documented deviations, C-stub hot paths (Rattle
   native vs FFI), proof mode (`--unproved` today; verdict
   path later).
5. Final comparison: Rattle vs OCaml compile speed (full
   and incremental, same change), generated binary vs
   sqlite item by item on the existing harness口径
   (bulk import, point ops, FTS, concurrency ack, reload,
   RSS/Pss, file size), wins/losses listed, no stable-
   superiority claim on fluctuating numbers.

## Differential acceptance per slice

- Synthetic data only. OCaml duck generates the fixture;
  Rattle side must read/produce byte-identical format or
  identical observable results (counts, rows, error class).
- Where the OCaml tests already pin a deviation from
  sqlite, the copy pins the same deviation and cites the
  phase; deviations are re-judged only in phase 4.
- Budget gates re-measured per integrated batch; PIE and
  ack-before-fsync checked, not assumed.

## Risks / std gaps (record as found)

- Rattle is a research preview; the prebuilt compiler is
  unverified. `--unproved` builds carry no theorem cover.
- std is Linux x86-64 only in this preview (env consts);
  Windows/macOS shapes from the OCaml port (drive-path
  identity, AF_UNIX, mmap guard) have no Rattle std
  counterpart yet and stay listed, not silently dropped.
- Explicit `Drop` derives are required on owned structs
  (found in R1 slice); ownership/linearity friction vs
  OCaml GC code is expected in every shard.
- Crypto (AES-256-GCM), zlib, mmap, unix sockets, fsync
  ordering, signal handling: std coverage to be verified
  shard by shard (S6/S3 first); gaps recorded here with
  the fallback chosen (FFI vs pure Rattle) in phase 4,
  not improvised during the copy.

## Batch 1 status (2027-01-02)

All 8 shards landed first sub-slices in parallel, disjoint
files, each with synthetic tests; coordinator re-ran all 9
test scripts green and wired all 14 modules into
`rattle/src/main.rt` (`pub mod ...;`): integrated build
132ms wall, 67.4MiB peak, `info` output unchanged.
Rattle source so far ~10.2k lines vs 84,849 OCaml lines
(~12% by lines; first slices are types/tables/codecs, the
engine/IO bodies are the bulk still to copy).

- S1 db_format.rt 907: cells, lane64, frames, header/
  directory emit+parse; OCaml-file differential ok.
- S2 fts.rt 2175: index build, query grammar, bm25;
  44 checks, hand-computed scores match.
- S3 serve.rt 1316: frame codec, hello gate, 59-op table;
  66 checks; daemon reply frames byte-identical to OCaml.
- S4 domain.rt 1112: 33 tables/271 columns, 428 op
  signatures, sync classify; phase358 shape matches.
- S5 store.rt 420 + backend.rt 376: routing decision
  table, --db handling, 33/42/38 declaration tables;
  275 checks.
- S6 sealed.rt 373 + tokenizer.rt 431: DUCKDB8 header,
  modes, tokenizer + lenq4; 51 checks. Std crypto gap:
  no AES-256-GCM/SHA-256/HMAC/PBKDF2/MD5/zlib/CSPRNG.
- S7 cli/client/geopoly/lookup/convert 2448: command
  table, request/reply codecs, geopoly core, pure-Rattle
  MD5; 71 checks.
- S8 reader.rt 991: reader/duck-main arg parsing, format
 判定, greet state machine; 35 checks byte-identical
  vs OCaml oracle where covered.

Next batches: S1 engine/journal/index bodies first (the
critical path every other shard waits on), then S3
dispatch/socket loop, S4 op bodies, S5 store dispatch,
S2 sidecar/manager, S6 crypto FFI decision, S7 IO/state,
S8 serve loop integration.

## Batch 2 status (2027-01-02)

All 8 shards landed second sub-slices in parallel, disjoint
files; coordinator wired `db_engine` into `main.rt`, re-ran
all 11 test scripts green (info, s1 format, s1 engine, s2,
s3, s4, s5, s6, s7, s8, diff_harness), integrated build
413ms wall, 121.5MiB peak child RSS, 154KiB static-pie
binary, `info` unchanged. Rattle source ~30.9k lines vs
84,849 OCaml lines (~36% by lines; bodies now, not just
types/tables, but persistence/IO/crypto execution is the
bulk still to copy).

- S1 db_engine.rt 2839 (new): in-memory engine, kv family,
  key indexes + sorted blocks/probe, keyed batch writes,
  journal encode/decode/replay with torn-tail rules,
  savepoint/txn; 129 checks; OCaml oracle dump + journal
  append/replay/torn/invalid-tail differential ok. No
  drop_table in OCaml core (not invented). Gaps: lazy
  snapshot/overlay, segment/index payload codec, snapshot
  plan/compaction, save/load IO + fsync, FK enforcement
  wiring, change feed, attach/sync/pragma/dump text.
- S2 fts.rt 5367: DUCKFTS6 packed sidecar codec + packed
  search, incremental sync/refresh/compact_dids, query
  boundaries, CJK superset pinned, bm25 weights; 113 ok;
  sqlite FTS5 13 queries ord+score identical; OCaml oracle
  sidecar suffix byte-identical (278B blob, trust stat
  daemon-only). Gaps: non-ASCII fold/porter/trigram apply,
  registry/manager/helper/demote, sidecar file IO.
- S3 serve.rt 3364: dispatch state machine (59 op classes,
  shape fall-through, poisoned/vanished guards), group
  commit decisions, checkpoint poll matrix, connection
  bounds, helper delegation decisions; 238 checks; OCaml
  daemon frame differential 7 sequences byte-identical.
  Gaps: socket loop, lockf, apply_op bodies, threads/IO;
  std has no high-level select/poll or lockf (raw syscall
  only), SO_SNDTIMEO equivalence unverified.
- S4 domain.rt 3197: MemDb generic CRUD, 21-entry FK
  registry + dispatch/cascade, kv, event_sequence,
  sync apply, savepoint/txn; batch2 19 checks against
  phase353/357/358/360/362 pinned shapes. Gaps: 428
  per-table op bodies + record codecs, classified kinds.
- S5 store.rt 1378 + backend.rt 1098: open/init/state/
  lock plans, 33-table build plan, migration/import plan,
  73-op dispatch table, error mapping; 439 checks. Gaps:
  family bodies, real IO/lock/daemon, reader lifecycle.
- S6 sealed.rt 1660 + tokenizer.rt 2752: DUCKDB8 frame/
  chunk/journal/terminator shapes, four-mode key-material
  plans, none-mode envelope roundtrip; tokenizer fold/
  category tables, unicode61 spans, Porter, trigram,
  lenq4; 240 checks; tokenizer OCaml differential
  byte-identical (fold/category checksums, Porter 23).
  Crypto gaps recorded with call sites, no FFI decision:
  AES-256-GCM, PBKDF2-HMAC-SHA256, zlib-1, MD5, CSPRNG.
- S7 client 2451/cli 1062/geopoly 1186/lookup 661/
  convert 293: client session/retry/reader-routing state
  machines, cli dispatch plans, geopoly overlap/within
  (phase216 shapes, no known geopoly gap), lookup and
  convert plans; 151 checks. Gaps: socket/process IO
  registry (15 shapes), embedded twins need S1/S6.
- S8 reader.rt 2405 + diff_harness.sh: DUCKDB4-7 snapshot
  load judgement, segment row decode, lookup/scan, torn
  journal judgement, generation fingerprint, serve
  startup plan + single-connection socket loop; 64 checks;
  diff_harness equal=54 gap=4 info=7. Gaps: journal
  replay (S1) honestly refused, DUCKDB1-3 migration,
  index probe, signals.

Next batches: S1 persistence (lazy snapshot/overlay,
segment/index payload, save/load + fsync order,
compaction) as critical path; S3 apply_op + socket loop;
S4 per-table op bodies; S6 crypto/zlib/CSPRNG shape
decision only when copy reaches execution; S2 manager/
registry; S5/S7 IO wiring on S1/S3; S8 journal replay
once S1 lands it.

## Batch 3 status (2027-01-02)

All 8 shards landed third sub-slices in parallel, disjoint
files; coordinator wired `db_persist` into `main.rt`, re-ran
all 12 test scripts green (info, s1 format/engine/persist,
s2, s3, s4, s5, s6, s7, s8, diff_harness equal=98 gap=2),
integrated build 768ms wall, 168.1MiB peak child RSS,
157792B static-pie binary, `info` unchanged. Rattle source
~65.4k lines vs 84,849 OCaml lines (~77% by lines; note
tokenizer tables are duplicated into fts.rt for the
standalone-crate shape, dedup at integration).

- S1 db_persist.rt 3894 (new): compact codec, segment/index
  payload, snapshot plan/compaction, lazy snapshot/overlay,
  save/load IO + fsync order, FK enforcement, change feed;
  102 checks; Rattle snapshot save byte-identical to OCaml
  import snapshot (359B), OCaml dump/integrity ok on Rattle
  files, vacuum equivalence. Gaps: preserving/reuse layout
  family (canonical contiguous written, offsets may differ),
  base-digest same-size flip + identical-rename rebind,
  lockf, symlink/read-only/windows guards, cross-file txn
  recovery, DUCKDB1/2 decode, X/Y/Z index decode.
- S2 fts.rt 10668: fold/porter/trigram apply, registry/
  manager, helper/demote, sidecar file IO; batch3 34
  checks; sqlite FTS5 +12 queries ord+score identical,
  OCaml sidecar 9 indexes byte-identical. Gaps: lazy
  postings decode, snippet/highlight marks, packed mmap,
  performance shapes.
- S3 serve.rt 7671: apply_op bodies (46), dispatch txn/
  savepoint/batch/idem/stream, socket loop, lockf via raw
  fcntl_setlk (same POSIX lock, excludes OCaml daemon);
  274 checks; 52-frame apply_op sequence replies
  byte-identical vs OCaml daemon (fts_stats source frame
  is the one located divergence, pinned). Gaps:
  persistence ack durability (S1 wiring), FTS manager/
  helper delegation, batch raw/spool, sealed mount.
- S4 domain.rt 11432: 428/428 per-table op bodies, 28
  record codecs, classified kinds; 62 batch3 checks;
  ~90-op oracle sequence 88 seq/dump lines identical.
  Gaps: journal/lazy raise points (S1), keyed probe
  visibility, attached schema, change feed wiring.
- S5 store.rt 4261 + backend.rt 1976: family bodies,
  open/import/lock execution, daemon/reader lifecycle
  state machines; 667 checks. Gaps: S1 load/save seam,
  S7 socket/process IO seam, record codecs, stats JSON.
- S6 sealed.rt 4525 + tokenizer.rt 2828: pure-Rattle
  MD5/SHA-256/HMAC/PBKDF2/AES-256-GCM/zlib/CSPRNG, sealed
  execution + session IO; 300 checks; four-mode seal/
  unseal bidirectional byte-identical vs OCaml. Recorded
  deviation: deflate bytes not libz-identical (cross-
  inflate identical both ways). Gaps: session IO whole-
  buffer, scrub_env_key, hostname/stat granularity.
- S7 client 5149/cli 2035/geopoly 1325/lookup 884/
  convert 428: IO execution bodies, embedded twin seams;
  233 checks; client vs OCaml daemon + CLI differentials
  ok. Gaps: std has no process spawn/kill/wait (hook
  seams), lockf via flock (semantic difference recorded),
  embedded attach twin, backend bodies behind traits.
- S8 reader.rt 4343: journal replay wiring, DUCKDB1-3 +
  schema migration judgement, index probe, signalfd
  SIGHUP/SIGQUIT; 104 checks; harness equal=98 gap=2.
  Gaps: migration persist + .bak-v0, SIGXCPU/SIGPIPE std
  gap, replay materialization boundary.

Next batches: coordinator integration wiring (S1 persist
into S3 ack path, S5 load/save seam, S4 change feed, FTS
manager into serve, embedded twins, main.rt command
surface beyond info), then remaining copy tails
(preserving layout, snippet marks, record codecs, stats),
then fix/improve, then three-way comparison. Std gaps
recorded, no FFI decision: process spawn/kill/wait,
lockf high-level, SIGPIPE/SIGXCPU, select/poll high-level.

## Batch 4 status (2027-01-02)

All 8 shards landed fourth sub-slices (integration wiring +
remaining families), coordinator wired `main.rt` command
surface (267 -> 4564 lines, real CliBackend over S1/S3/S6,
convert hook, reader twin) and added `test_e2e.sh`.
Rattle source 82,678 lines vs 84,849 OCaml (~97% by lines;
tokenizer tables deduped into tokenizer.rt). All 13 test
scripts green (info, s1 format/engine/persist, s2, s3, s4,
s5, s6, s7, s8, diff_harness equal=121 gap=1, e2e).
Integrated build (.rti only) ~1.3-1.9s, 2,259,368B binary.
End-to-end: import-sqlite -> integrity/dump/pragma ->
serve socket write/read/FTS -> kill -9 restart recovery ->
stop/backup/vacuum/checkpoint/analyze/reindex -> fts-serve
-> recover -> seal/sealed-info/unseal -> export-sqlite +
sqlite3 check -> reader open/list/get; same flow vs OCaml
oracle identical after byte-count normalization only.

- S1 db_persist 7994: preserving/reuse layout, base-digest
  flip + identical-rename rebind, symlink/read-only/windows
  guards, cross-file txn intent protocol + recovery,
  DUCKDB1/2/3 decode + migration, X/Y/Z index decode, ack
  seam (ack_append/checkpoint/compact); 139 checks, OCaml
  oracle differentials incl preserving/migration/txn files.
- S2 fts 10220: snippet/highlight marks, lazy postings,
  packed heap-copy backing (std no mmap, recorded),
  tokenizer dedup; sqlite FTS5 snippet/highlight 15 cases
  identical, sidecar byte-identical.
- S3 serve 9215: S1 persistence into ack path (fsync before
  ack), FTS manager into serve, batch raw/spool, sealed
  mount; seq9 e2e + restart + seq10 sealed main replies
  byte-identical vs OCaml daemon.
- S4 domain 14306: change feed wiring, journal/lazy raise
  points, keyed probe visibility, attached schema ops;
  oracle 108 lines identical.
- S5 store 5778 + backend 2225: S1 load/save seam, 28
  record codecs, stats JSON five entries, embedded twin
  (no daemon fallback); 688 checks, OCaml reads Rattle file.
- S6 sealed 5809 + tokenizer 2976: streaming session IO
  (no whole-buffer), scrub child-env shape, hostname/stat;
  four-mode seal/unseal bidirectional identical incl 150KB.
- S7 client 5472/cli 2557/convert 464: main command
  surface entries, embedded attach twin, process hooks
  seam (std spawn/kill/wait gap recorded); 272 checks,
  help/reader help byte-identical vs OCaml mains.
- S8 reader 5155: migration persist + .bak-v0, replay
  overlay boundary, embedded reader twin; harness
  equal=121 gap=1 (SIGXCPU/SIGPIPE std gap only).

Copy remaining (near zero, all recorded): process
spawn/kill/wait + putenv + SIGPIPE/SIGXCPU + mmap/packed
residency (std gaps, no FFI decision), group-commit
concurrency/deferred checkpoint threads, FTS helper
delegation, integrity multi-problem listing + segment
salvage, sqlite convert tails (external/contentless fts5,
WAL nonempty, schema-from normalization), load_no_migrate
distinction, reader-serve full op surface, deflate bytes
not libz-identical. Next: fix/improve, then three-way
comparison (OCaml compile speed, generated vs sqlite).

## Fix/improve batch (2027-01-02, 8 threads + integration)

Copy remaining list attacked shard by shard; all 15 test
scripts green (13 prior + test_s5_convert + test_s8_helper;
diff_harness equal=121 gap=1). Integrated build (.rti only)
1.33-1.47s over 3 trials, peak child RSS ~223MiB,
2,693,200B static-pie.

Cleared:
- Group-commit concurrency + deferred/background checkpoint
  true execution in serve.rt (leader election, gather pause,
  ack after one fsync in arrival order, single-flight
  checkpoint thread, poisoned/vanished guards wired, txn
  cross-frame exclusion + disconnect rollback). 8x50 writes:
  Rattle 400/53-90 commits/wall 116-126ms vs OCaml
  400/53-56/122-127ms (fluctuating, no superiority claim);
  kill -9 ack writes all survive; checkpoint ack_max 0.5ms.
  Also fixed lazy-shell materialize-before-adopt data loss.
- Integrity multi-problem listing + segment salvage +
  load_no_migrate in db_persist.rt, wired into main.rt
  (integrity-check/pragma/recover); 8 corrupt fixtures
  byte-identical vs OCaml oracle, salvage dump identical.
- Sqlite convert tails in convert.rt, wired into main.rt:
  WAL replay (effective image, torn/bad tail to last commit,
  -journal refusal), external/contentless FTS5 rebuild,
  schema-from normalization (UNIQUE to named index, DESC
  index b-trees); e2e byte-exact vs OCaml differential.
- Reader-serve full op surface: 10 supported / 54 explicitly
  refused ops, frame bounds byte-identical transcript;
  fixed overlay stream rows, Int64 underscore grammar,
  idle partial-header worker death.
- Deflate now libz level-1 byte-identical (pure Rattle
  deflate_fast + trees block choice; 628+300 fuzz + 72
  script cases vs python zlib/libz 1.3); sealed four-mode
  bidirectional compatibility unbroken.
- putenv overlay + pidfd wait detection + reap_async +
  SIGPIPE-ignored probe + HUP/QUIT signalfd in client.rt;
  FTS helper env-scrub delivery, dead-connection probe/
  respawn, exe guard, helper signal clean exit in cli.rt;
  main.rt prewarm wiring (no spawn hook = in-process
  fallback).
- Packed FTS residency trim: multi-index sidecar resident
  274B for a 156281B file; truncation guard re-proves stat
  and drops resident form, never faults.

Remaining bounds (recorded, no FFI taken):
- True spawn/kill/reap and file-backed mmap: Rattle std
  linux has 289 syscall wrappers, no fork/execve/clone/
  kill/wait/mmap/munmap/madvise, and user crates cannot
  declare #[system_call] (compiler rejects, probed).
  Needs std wrappers or a user FFI ruling. SIGXCPU has no
  std Signal variant (default terminate, pinned rc=152).
  Wait is detection-only (no exit status, zombie owned by
  spawn hook); putenv overlay invisible to direct std::env
  readers in other modules.
- FTS helper per-op delegation inside serve dispatch needs
  a serve.rt hook field (main.rt prewarm wired only);
  helper ops still run in-process with identical results.
- Convert writer tails: affinity conversion, expression/
  partial index write-out, autoindex/sqlite_sequence
  synthesis, WITHOUT ROWID / fts5 export shapes, rtree/
  geopoly named skip, normalize render fine diffs.
- Non-UTF-8 frame fields lossy in reader; snapshot-gen
  parallel apply not done (apply serial under srv mutex);
  deflate byte-identity verified vs libz 1.3, max input
  262144B verified.

Hotspot profile for the final comparison (synthetic 20k
rows, medians): import-sqlite 27.8ms, export-sqlite
27.3ms, dump 37.8ms (sqlite3 .dump 85.3ms), integrity
5.7ms (sqlite 7.2ms), vacuum 7.8ms; duck file 2354958B
vs sqlite 2498560B (0.94x). Known hot areas to measure
head-to-head next: daemon point ops + mixed-read IPC,
churn reload, FTS build/search, checkpoint tail, hot
tree Pss (heap-copy packed backing vs OCaml mmap),
sealed seal/unseal throughput, compile speed full and
incremental vs OCaml dune.
