# Rattle vs OCaml compile speed, generated duck vs sqlite

Final comparison step of the user method (2027-01-02):
copy with 8 threads, fix/improve, then compare OCaml
compile speed and the generated binary vs sqlite.
Measured 2027-01-02 on this machine, synthetic data only,
warmup 2 + 5 reps median unless noted, loadavg ~1.
Fluctuating numbers are not stable-superiority claims.
**No full-superiority-over-sqlite claim: the Rattle build
wins some items and loses others, listed below.**

## Method and caveats (read before the tables)

- Runtime corpus: 20,000 rows `t(id text, body text,
  n integer)`, body = 24 words from a 10-word vocabulary
  + row tag (the phase362 harness shape). sqlite source
  4,726,784B, WAL + `synchronous=FULL` for sqlite writes.
- Duck numbers go through the daemon frame protocol
  (unix socket, ack after fsync); sqlite numbers are
  in-process (python sqlite3) unless noted. IPC is part
  of the duck cost by design; sqlite has no IPC.
- Bench files live on `/tmp` (tmpfs): fsync is cheap
  there for every contender, so write-ack numbers are
  CPU/path cost, not disk durability cost. Same ack
  semantics, weaker absolute meaning.
- `row_get` by `id` on the imported table: OCaml duck
  scans (no key index on this shape, ~6ms/row), Rattle
  duck answers from its key index, sqlite uses the
  primary-key b-tree. Same op, different plans; the
  production reader route is not this op.
- OCaml `fts_create` is delegated to the FTS helper:
  the 0.7ms is the ack, first build completion was
  ~107ms, repeats hit the packed cache (2-3ms). Rattle
  builds in-process synchronously (no spawn in std).
- OCaml daemon Pss excludes its FTS helper process;
  Rattle daemon Pss includes the in-process FTS index.
  That asymmetry is itself a remaining bound (below).

## Compile speed: Rattle vs OCaml

Rattle: `rattle/build.sh`, precompiled std `.rti` only
(one-time std precompile was 9.16s / 33MiB, R1).
OCaml: 4.14.1 switch, dune 3.25.0, `-j 2`,
`bin/duck_main.exe bin/duck_reader_main.exe`.
Scope difference: the OCaml full build compiles the
whole shared lib the duck binaries link (sqlite_store
included, ~85k duck lines plus the rest of lib);
the Rattle build is the single duck-rattle crate
(~83k lines). Incremental = one comment appended.

| item | Rattle | OCaml | verdict |
|---|---:|---:|---|
| full build | 1.30s | 87.1s (1 warmup + 3) | Rattle ~67x |
| incremental, main-file comment | 1.36s (whole crate) | 0.27s (leaf relink) | OCaml ~5x |
| incremental, core comment | 1.36s (whole crate) | 5.55s (duck_db.ml dependents) | Rattle ~4x |
| peak build RSS | 216MiB | 486MiB | Rattle |
| product size | 2,693,200B static-pie, one binary | duck 6,433,288B + reader 4,614,648B, dynamic PIE, unstripped | Rattle |

Compile conclusion: full and core-touch rebuilds are
decisively faster in Rattle; leaf-touch incremental
is faster in OCaml because dune relinks only, while
Rattle recompiles the crate. Rattle has no incremental
mode in this build script (`--incremental`/`--watch`
exist in the compiler, unmeasured here).

## Generated binary vs sqlite (Rattle duck, OCaml duck alongside)

Medians, ms unless noted. Lower is better.

| item | Rattle duck | OCaml duck | sqlite | verdict |
|---|---:|---:|---:|---|
| bulk import 20k (import-sqlite / insert txn) | 43.1 | 126.9 | 121.2 | Rattle wins |
| file size after import | 4,085,976B (0.864x) | 4,085,976B (0.864x) | 4,726,784B | duck wins, identical format |
| point get x1000 (daemon / in-process) | 286 | 5,554 (scan shape) | 8.9 | sqlite wins; Rattle >> OCaml on this shape |
| mixed point p95 (single) | 0.359 | 6.748 | 0.012 | sqlite wins (IPC floor + plan) |
| update x200 row_put ack each | 395 | 35.6 | 2.5 (each commit, tmpfs) | sqlite wins; Rattle 11x behind OCaml |
| delete x200 + restore | 1,290 | 66.7 | 1.8 | sqlite wins; Rattle 19x behind OCaml |
| FTS build 20k | 8,655 | ~107 first / 0.7 ack | 62.3 | sqlite wins; Rattle 81x behind OCaml first build |
| FTS phrase `"database cache"` x1 | 24,799 | 2.3 | ~26 (523/20) | OCaml wins; Rattle ~1000x behind |
| FTS bm25 `database` x1 | 218.8 | 1.2 | ~22 (449/20) | OCaml wins; Rattle ~180x behind |
| concurrent write 8x50 kv ack | 1,952 | 102 | 84 (each commit) | sqlite/OCaml close; Rattle 19x behind |
| reload (daemon start+hello+point / open+point) | 44.7 | 29.2 | 0.3 | sqlite wins; ducks close |
| checkpoint CLI | 10.0 | 4.6 | ~0 (wal, tmpfs) | sqlite wins |
| integrity-check CLI | 12.4 | 32.4 | 43.5 | Rattle wins |
| seal+unseal 4.66MB machine mode | 12,414 | 196 | n/a | Rattle 63x behind (pure-Rattle crypto) |
| daemon Pss fresh | 23,212KiB | 3,750KiB | 19,189KiB (bench proc) | OCaml wins; Rattle over the 40MiB hot-tree gate once FTS is resident |
| daemon Pss after FTS build/search | 106,584-171,712KiB | 3,338-4,594KiB (+helper) | n/a | Rattle loses badly, in-process index |

## Conclusions

Already won (Rattle vs both, this corpus): compile
full/core-touch, product size, bulk import, file size
(tied with OCaml), integrity-check, point get vs the
OCaml scan shape.

Close: reload vs OCaml duck, checkpoint CLI order of
magnitude, mixed-read p95 vs OCaml on indexed shape.

Still behind, honestly: everything FTS (build 8.7s,
phrase 24.8s, bm25 219ms vs OCaml 107ms/2.3ms/1.2ms
and sqlite 62ms/~26ms/~22ms), sealed throughput
(12.4s vs 196ms), update/delete ack path (11-19x
behind OCaml), concurrent write (19x), daemon memory
with FTS resident (107-172MiB vs OCaml ~4MiB+helper;
breaks the <40MiB hot-tree Pss gate), and vs sqlite
in-process point/update/delete (IPC + path cost).

So: the Rattle port is compile-fast and format-true,
and wins bulk/file-size/integrity, but it is **not**
yet a performance replacement for the OCaml duck, and
neither duck beats sqlite across the board on this
corpus. The big Rattle gaps are algorithmic hot paths
copied for equivalence (FTS search/build, pure-Rattle
crypto, ack path), not the language compile story.

## Remaining bounds

- No spawn/kill/reap or file-backed mmap in Rattle std
  (no fork/execve/kill/wait/mmap wrappers; user crates
  cannot declare syscalls, probed). Consequences:
  FTS helper delegation and packed-mmap residency are
  in-process heap copies, which is most of the FTS
  memory gap; wait is detection-only; SIGXCPU has no
  std variant. Needs std wrappers or a user FFI ruling.
- FTS helper per-op delegation inside serve dispatch
  not wired (prewarm only); helper ops run in-process
  with identical results.
- Convert writer tails, non-UTF-8 frame fields lossy
  in reader, snapshot-gen parallel apply not done
  (see docs/RATTLE-PORT.md fix/improve batch).
- Two true blockers unchanged: real opencode.db body
  differential and Windows/macOS CI run, both awaiting
  user ruling; Rattle std is Linux x86-64 in this
  preview, so Win/mac shapes have no counterpart yet.
- Bench caveats above: tmpfs fsync, sqlite in-process
  vs duck daemon IPC, row_get plan shape, OCaml FTS
  ack-vs-completion, helper Pss exclusion.

## Perf batch 1 (2027-01-02, lion order: write path,
## phrase/bm25, seal; then FTS residency)

Same synthetic 20k corpus shape, warmup 2 + 5 median,
harness now in `rattle/test/bench_perf.py` (daemon
frame protocol, tmpfs). Seal corpus file is 3.65MB
here vs 4.66MB in the table above, so seal is not
byte-identical input; scale roughly x1.28.

| item | before | after | OCaml ref |
|---|---:|---:|---:|
| update x200 ack | 395 | 29.6 | 35.6 |
| delete x200 + restore | 1,290 | 112.7 | 66.7 |
| concurrent 8x50 kv ack | 1,952 | 87.5 | 102 |
| FTS build 20k | 8,655 | 292 | ~107 first |
| FTS phrase | 24,799 | 7.1 | 2.3 |
| FTS bm25 | 218.8 | 4.5 | 1.2 |
| seal+unseal | 12,414 (4.66MB) | 1,365 (3.65MB) | 196 |

Root causes were algorithmic, not language: guard
savepoint deep-cloned the whole db per op (now undo
log), delete_where cloned the table, tail digest
rehashed ~1MiB per ack (now chunk-cached), enqueue
took the srv lock and starved group commit, FTS
encode/keyed/sync/phrase/candidate paths were O(n^2)
linear scans and per-occurrence posting clones,
packed decode duplicate-did check was a Vec scan,
MD5 update was quadratic copying, PBKDF2 had no
midstate, GHASH was byte-serial and computed twice
on decrypt, AES cloned state per round.

Memory, two numbers as lion asked (peak vs steady
after eviction): fresh daemon Pss 13.8MiB; FTS-only
sequence peak 38.5MiB and steady after demote+idle
eviction 38.5MiB -- eviction does not return memory
to the OS (no malloc_trim/madvise in std), the peak
is the floor, but the peak itself now fits the
40MiB gate on that sequence (compact positions/doc
keys, scoped+drop mirror, streaming encode/persist,
create-time demote to packed, light-mirror packed
search with streaming decode, no whole-table
materialization on query). In the full bench
sequence (writes before FTS) hot Pss is 45.6MiB,
still over the gate; stats after full idle eviction
re-materializes via ensure (43.3MiB, source=sidecar,
same shape as OCaml ensure).

Still behind, not softened: FTS build 292 vs OCaml
~107/sqlite 62, phrase/bm25 ~3-4x OCaml, seal ~7x
OCaml (pure-Rattle crypto, no AES/SHA hardware path
in std), delete+restore 1.7x OCaml, hot Pss in the
write+FTS sequence over the 40MiB gate. Rattle std
is Linux x86-64 only in this preview, so the
multi-platform gate is strictly further away than
OCaml's (which at least has Win/mac CI shapes);
no full-superiority claim.

## Perf batch 2 (2027-01-02, 8 shards)

Same synthetic 20k corpus, `bench_perf.py` warmup 2 + 5
median, tmpfs. Baseline re-measured this batch before
the shards (fts_build 300.5, phrase 7.0, bm25 4.4,
seal 1386, delete+restore 119, hot Pss 45.6MiB).

| item | batch1 | batch2 | OCaml ref | sqlite ref |
|---|---:|---:|---:|---:|
| update x200 ack | 29.6 | 13.4 | 35.6 | 2.5 |
| delete x200 + restore | 112.7 | 79.0 | 66.7 | 1.8 |
| concurrent 8x50 kv ack | 87.5 | 87.0 | 102 | 84 |
| FTS build 20k | 292 | 95.8 | ~107 first | 62.3 |
| FTS phrase | 7.1 | 2.43 | 2.3 | ~26 |
| FTS bm25 | 4.5 | 1.15 | 1.2 | ~22 |
| seal+unseal 3.65MB | 1365 | 291.7 | 196 (4.66MB) | n/a |
| Pss after FTS / search / idle | 45.6MiB hot | 21.5 / 24.2 / 20.8MiB | ~4MiB+helper | n/a |

What moved: FTS build was tokenize-bound (per-char
options clone, no ASCII fast scan; now plain-u61 ASCII
run scan with borrowed slices, sidecar byte-identical);
phrase/bm25 were decode-materialize + full-sort bound
(now streaming packed decode, bounded top-k, occ on
demand, results byte-identical); seal was GHASH
bit-loop + byte AES + unexpanded SHA (now GHASH byte
table, AES T-tables, SHA/MD5 unrolled, PBKDF2 inner
specialized; envelope bytes unchanged); ack path
re-read and re-hashed the tail chunk per ack (now
lane128 state continuation, syscall dedup); delete
rebuilt the kept table per ack (now adaptive in-place
removal). Hot Pss: the premise "no malloc_trim in
std" was wrong -- `std::alloc::release_kept()` exists
and was never called; demote/search-knob/idle now
release kept pages, so resident Pss fits the 40MiB
gate on the write+FTS sequence. Transient VmHWM
during FTS build (mirror+index co-resident) is still
~44.5MiB; the gate is met for resident, not for the
instantaneous build peak.

Background snapshot never swapped: save_snapshot
settle moved the generation base identity onto the
.ckpt temp, then the swap guard required
base_path == db_path, so it always fell back to the
locked snapshot (data safe, serialization wasted).
Fixed by restoring the captured base identity before
the guard; eligible checkpoints now truly swap
(strace-verified rename ckpt->db, no unlink, no
locked redo), doubt still falls back locked. The
OCaml reference has the same defect since phase286
(save_snapshot settles base_path to the temp,
base_prefix_matches requires db_path); OCaml side
not touched in this batch, flagged for lion/muse.

Still behind, not softened: FTS build 95.8 vs sqlite
62.3 (now under OCaml ~107), seal ~1.5x OCaml
(PBKDF2 120k iters is format-fixed, ~49% of the
total; pure-Rattle crypto, no AES/SHA hardware path),
delete+restore 79.0 vs OCaml 66.7 (full-table pred
scan, no hidden index cache), phrase/bm25 at OCaml
parity within noise, conc at the group-commit
scheduling floor. Rattle std Linux x86-64 only;
multi-platform gate still further than OCaml.
No full-superiority claim. All 15 test scripts +
e2e OCaml differential green, diff_harness
equal=121 gap=1.

## OCaml reference never-swap: severity classification

Bookkeeping only (lion ruling): the OCaml branch is
user-paused as the differential oracle, so the defect
is recorded, not back-fixed -- changing the reference
mid-pause would move the differential baseline. If the
OCaml branch is ever revived or selected for the
inclusion gate, fix and verify against this spec.

Trigger: daemon background checkpoint at the 16x tail
bound (plain main, unsealed, no attachments,
OPENCODE_DUCK_BG_CHECKPOINT not off).
`background_snapshot` (lib/duck_serve.ml) loads a clean
generation `gen` of db_path, captures (ino, base_len),
serializes `save_snapshot gen tmp` to
`<db>.ckpt.<pid>.<n>`, then under the write lock checks
inode, size >= base_len, and
`D.base_prefix_matches gen srv.db_path` before copying
the journal tail onto the temp and renaming it over
the db file.

Root cause / introduction point: phase286 added
`base_prefix_matches` (lib/duck_db.ml), whose first
conjunct is `db.base_path = Some path`. But
`save_snapshot` settle unconditionally rebinds the
generation identity to its target:
`db.base_path <- Some path` with path = the .ckpt
temp (plus base_len/base_ino/digest of the temp).
So at guard time gen.base_path is the temp, never
db_path, the guard is false by construction, and the
swap has never happened since phase286. Expected
behaviour (the Rattle fix): restore the captured base
identity (path/ino/len/digest of db_path) after the
temp serialize and before the guard; eligible
checkpoints then copy tail, fsync, rename ckpt->db,
fsync directory, reload; any doubt still falls back
to the locked snapshot.

Classification: performance/space bookkeeping, NOT a
data-loss class. Evidence from the code path:

- Acked data never lives only in the .ckpt temp.
  Writers ack only after the journal frame is appended
  and fsynced on db_path itself (or a full snapshot
  rename lands); `gen` is a separate clean load of the
  already-acked prefix, and `save_snapshot gen tmp`
  writes only to its own temp + rename over tmp
  (hole-punching, reuse reads etc. touch the temp fd
  and read the base; db_path is never written).
- On guard failure the only cleanup is
  `Unix.unlink tmp` -- the discarded temp is a
  redundant serialization of state already durable in
  db_path (snapshot prefix + journal tail). Deleting
  it deletes no acked frame.
- `act` then runs the locked fallback under the write
  lock: `checkpoint_evict_classified srv.db db_path`
  -> `compact_classified` -> `save_snapshot` on the
  live db, i.e. the full snapshot including journal,
  temp + fsync + rename + hard directory fsync.
  Acked data is folded completely; if the tail metric
  is under threshold that round, the journal simply
  stays on db_path and replays on load.
- Crash windows: before/during the temp serialize or
  before cleanup, db_path is untouched and an orphan
  .ckpt file may remain (nothing reads .ckpt on load;
  space litter only). During the locked fallback it
  is the standard save_snapshot atomicity: crash
  before rename keeps the old file with its journal,
  after rename the new snapshot was fsynced before
  the rename. No window where an acked write exists
  only in the temp or is removed by its cleanup.

Cost actually paid since phase286: every 16x-bound
checkpoint pays a wasted full background serialization
plus the locked snapshot rewrite under the write lock
(the 156-291ms-on-20k stall phase255 meant to remove),
and orphan .ckpt litter on crash. Journal does get
folded by the locked path, so the file does not grow
unbounded from this defect alone.

## Perf batch 3 (2027-01-02, compile speed + perf, 8 shards)

User ruling: multi-platform has a solution elsewhere;
compile speed and performance are what must be fast.
Same synthetic 20k corpus, `bench_perf.py` warmup 2 + 5
median, tmpfs. One bench correction: conc8x50 kv_set
previously errored `no such table: kv` (imported corpus
had only table `t`), so earlier conc numbers measured
only the serve scheduling floor, not acked writes. The
bench now creates the kv table via serve before the
conc phase; commit_stats confirms real group-commit
acks (commits 656 = 600 update/delete/restore + create
+ 55 conc batches). Conc is therefore not comparable
to the batch1/2 conc line.

Compile speed: the compiler `--incremental` resident
session is now wired as `./build.sh --incremental`
/ `--watch` (dev loop only; product is a ~24MB dev
binary, resident ~0.5GiB). Verified end-to-end (version
string change reflected in the product): leaf/main body
change rebuild median 0.030s, vs one-shot leaf rebuild
= full build and OCaml leaf relink 0.27s. One-shot full
build median 1.54s this batch (warmup 1 + 5, load ~1,
crate now ~102k lines; batch2-era baseline 1.30s at
~83k lines -- no full-build improvement claimed, the
crate grew). Parallel codegen was already on by
default (`--threads 1` is ~2x slower); `--fuel` no
gain. Crate splitting was prototyped and rejected for
now (rattle/CRATE-SPLIT.md): .rti-cached 14-crate build
is slower than the monolith full build, +10.8% binary,
and any pub-interface change cascades; the resident
incremental session already eats the leaf-incremental
win in one crate.

| item | batch2 | batch3 | OCaml ref | sqlite ref |
|---|---:|---:|---:|---:|
| compile full one-shot | 1.30s | 1.54s (grew) | 87.1s | n/a |
| compile leaf incremental | 1.36s | **0.030s resident** | 0.27s | n/a |
| update x200 ack | 13.4 | 10.6 | 35.6 | 2.5 |
| delete x200 + restore | 79.0 | **37.0** | 66.7 | 1.8 |
| concurrent 8x50 kv ack | 87.0 (err path) | 104.8 (real ack) | 102 | 84 |
| FTS build 20k | 95.8 | **70.5** | ~107 first | 62.3 |
| FTS phrase | 2.43 | 2.70 | 2.3 | ~26 |
| FTS bm25 | 1.15 | 1.24 | 1.2 | ~22 |
| seal+unseal 3.65MB | 291.7 | **226.0** | 196 (4.66MB) | n/a |
| Pss fts/search/idle | 21.5/24.2/20.8MiB | 18.5/19.6/16.4MiB | ~4MiB+helper | n/a |
| FTS build transient VmHWM | ~44.5MiB | **32.1-34.0MiB** | n/a | n/a |
| reader point get p50/p95 | 0.054/0.070ms | **0.030/0.043ms** | n/a | 0.012 p95 in-proc |

What moved: delete via engine hidden eq-index probe
(serve wired to delete_keys_classified; index built
after 3 repeated eq deletes on >=2048-row tables,
stamp-invalidated, journal/undo order unchanged);
FTS build fused single-pass add_doc + encode sort-key
+ streaming fresh build in serve (sidecar bytes
identical, masked-checksum verified); seal GCM context
reuse + GHASH 4-block batching + buffered IO + nonce
pool (syscalls 11,335 -> 98, envelope bytes unchanged,
PBKDF2 120k format-fixed now ~57% of total); ack path
cached append fd + single-buffer journal encode
(persist syscalls per commit 10 -> 6, ack-before-fsync
unchanged, file sha identical); reader probe cache
(directory/block/chunk verification once per snapshot,
binary-search block locate); FTS transient peak via
streaming fresh build + drop-then-pack demote.

Still behind, not softened: FTS build 70.5 vs sqlite
62.3; seal ~1.15x OCaml on a smaller corpus (PBKDF2
floor); phrase/bm25 ~1.1x OCaml within noise; conc
real-ack 104.8 vs sqlite 84 (group-commit scheduling
floor, gather pause); one-shot full compile did not
improve (crate growth); incremental dev binary is
24MB and resident-only, no cross-process cache.
No full-superiority claim. All 15 test scripts + e2e
OCaml differential green, diff_harness equal=121 gap=1.

## Perf batch 4 (2027-01-02, 8 shards, beat-sqlite items)

User ruling: multi-platform has a solution elsewhere;
compile speed and performance are what must be fast.
Same synthetic 20k corpus, `bench_perf.py` warmup 2 + 5
median, tmpfs, two coordinator runs (load ~0.6-1.2);
ranges below span both runs, fluctuating numbers are
not stable-superiority claims.

| item | batch3 | batch4 | OCaml ref | sqlite ref |
|---|---:|---:|---:|---:|
| compile full one-shot | 1.54s | 1.63s (crate grew, ~104k lines) | 87.1s | n/a |
| compile repeat identical (opt-in cache hit) | n/a | **0.11-0.13s** | n/a | n/a |
| compile leaf incremental (resident) | 0.030s | 0.030s (unchanged) | 0.27s | n/a |
| import-sqlite 20k | n/a (43.1 batch0) | 48.9-51.9 | 126.9 | 121.2 |
| update x200 ack | 10.6 | 10.8-14.2 | 35.6 | 2.5 |
| delete x200 + restore | 37.0 | **31.0-32.5** | 66.7 | 1.8 |
| concurrent 8x50 kv ack | 104.8 | **35.4-37.2** | 102 | 84 |
| FTS build 20k | 70.5 | 67.4-68.0 | ~107 first | 62.3 |
| FTS phrase | 2.70 | 2.63-2.64 | 2.3 | ~26 |
| FTS bm25 | 1.19-1.28 | 1.19-1.28 | 1.2 | ~22 |
| seal+unseal 3.65MB | 226.0 | 218-223 | 196 (4.66MB) | n/a |
| checkpoint passive/full (clean) | ~10 CLI | **~1ms wall** | 4.6 | ~0 wal |
| reader point x1000 | 30ms p50 (batch3 reader) | **27.0, p50/p95 25/36us** | n/a | p95 12us in-proc |
| Pss fts/search/idle | 18.5/19.6/16.4MiB | 17.4-18.6/18.6-19.7/15.3-16.4MiB | ~4MiB+helper | n/a |

What moved: conc was gather-pause-bound -- the fixed
1.5ms sleep per batch was ~78% of wall while batches
had already filled; gather is now a maximum window
(adaptive: proven-concurrency target, 400us quiet,
knob cap), batch count unchanged (53-60, fsync count
does not grow), wall ~1/3, under the sqlite 84 /
OCaml 102 reference numbers on this corpus (tmpfs
fsync caveat stands; not a stable-superiority claim
beyond this shape). Checkpoint passive/full on a
clean snapshot no longer does a full load + whole-file
digest to learn frames=0: a proof-checked fast path
(header/directory checksum frames, snapshot_end ==
file size, no txn sidecar, stat re-check) returns
0|0|0 at process-floor cost, any doubt falls back to
the original load path byte-for-byte. Import dropped
~5 per-row body copies (owned image/rows/cells);
CPU -16-23% in shard A/B, coordinator wall within
noise of batch0. Delete hidden-index build is now
decorated-sort with one clone per distinct key and
deleted_ids instead of a per-row id array. FTS build
got a custom open-addressing postings table, stack
build groups, inline positions, radix encode sort
(sidecar masked-identical); shard A/B -4% wall / -6%
CPU, coordinator median still above sqlite 62.3.
Seal AES first-two-round constant folding (keystream
byte-identical); PBKDF2 120k format-fixed remains
~57%, total within noise of batch3. Client ensure
prologue 25-30 -> 6-9us/op, reader serve 6 -> 2
syscalls/frame, point RTT ~54 -> ~27-32us/op.
Update ack persist guards/digest/encode allocation
trim, ~5-9% in shard A/B, coordinator within noise.
Compile: full one-shot did not improve (crate growth;
front-end+MIR and codegen ~half each, link ~2%, no
free flag -- threads default optimal, fuel=0 is a
dev-only -26% CPU at +121% size, -O3 needs toolchain
.rtb). Repeat identical builds can opt into a
content-hash cache (`DUCK_RATTLE_CACHE=1`, hit
0.11-0.13s, sha-verified; acceptance/release must
not use it, a hit runs no compile).

Still behind, not softened: FTS build 67-68 vs sqlite
62.3; update/delete vs sqlite in-process (IPC +
ack-fsync design cost, tmpfs caveat); seal ~1.1x
OCaml on a smaller corpus (PBKDF2 floor); reload
still pays serve full materialize (~18ms CPU, next
target: lazy materialize / deferred load digest in
serve+db_persist); reader point without a declared
index is a full scan (daemon has the hidden index,
slim reader does not, memory-priority bound);
one-shot full compile flat. No full-superiority
claim. All 15 test scripts + e2e OCaml differential
green (s2 on tmpfs; the packed-resident check fails
on workspace-disk TMPDIR at HEAD too, pre-existing),
diff_harness equal=121 gap=1.

## Perf batch 5 (2027-01-02, 8 shards, beat-sqlite items)

User ruling unchanged: multi-platform has a solution
elsewhere; compile speed and performance must be fast.
Same synthetic 20k corpus, `bench_perf.py` warmup 2 + 5
median, tmpfs, coordinator A/B interleaved vs the
batch4 binary (load ~0.5-1.6); ranges span runs,
fluctuating numbers are not stable-superiority claims.

| item | batch4 | batch5 | sqlite ref |
|---|---:|---:|---:|
| FTS build 20k | 67.4-68.0 | **52.3-53.9** | 62.3 |
| FTS phrase / bm25 | 2.63 / 1.19-1.28 | 2.59-2.71 / 1.15-1.18 | ~26 / ~22 |
| reload hello (start+hello) | ~20.3 | **8.8-9.0** | 0.3 open+point |
| update x200 ack (first after reload) | 10.8-14.2 | 19.6-22.0 (incl. one-time fold) | 2.5 in-proc |
| update x200 ack (steady, 2nd 200) | 10.7-11.5 | 11.3 | 2.5 in-proc |
| delete x200 + restore | 31.0-32.5 | 30.2-36.1 | 1.8 in-proc |
| concurrent 8x50 kv ack (tmpfs) | 35.4-37.2 | 34.0-40.2 | 84 |
| seal+unseal 3.65MB | 218-223 | **183-189** | n/a |
| reader point, no declared index | ~7.4-8.2ms CPU/op scan | **p50 20-27us** | p95 12us in-proc |
| compile full one-shot | 1.63s | 1.64s (crate grew) | n/a |
| compile repeat identical (opt-in cache) | 0.11-0.13s | **0.040s** | n/a |
| Pss fts/search/idle | 17.4-18.6/18.6-19.7/15.3-16.4MiB | 18.4/20.8/18.1MiB | n/a |

What moved: FTS build hash-reuse chain + SWAR token
scan + slimmer build groups + buffered encode
(sidecar byte-identical); FTS build now measures
under the sqlite 62.3 reference on this corpus in
every coordinator rep (52-54), still not a
stable-superiority claim beyond this shape. Reload:
serve no longer materializes all tables before hello
(deferred shell; hello/ping/stats/indexed point
answer without folding, first full op folds), and
load no longer hashes the whole base (pending
manifest of per-frame lane64 trailers + gap lane128,
materialized only when the stat fingerprint cannot
prove the base unchanged; flip/rename/touch/torn
differential green). The update200 bench number
rises because the one-time ~11ms fold moved from
daemon start (untimed) into the first timed writes;
hello+first200 total improves (31.0-31.8 -> 29.2-29.9)
and steady-state update is unchanged. Reader: hidden
hash-offset index (16B/row, <=4MiB, LRU, idle evict)
for >=2048-row tables without a declared index;
point get drops from full scan to declared-index
class. Client: idle-close probe gated, reply fast
path, 3 -> 2 syscalls/op (production client path;
bench_perf drives the daemon directly and does not
see it). Seal: record-level batch parallelism
(<=4 threads) + MD5 overlap + allocation cuts;
wall -18% in shard A/B, total CPU +16%, PBKDF2 120k
floor now ~72% of the pair; none mode +~1.3ms/dir.
Compile: no new free flag (front-end+MIR ~1.46s CPU
+ codegen ~1.02s CPU is the one-shot floor); opt-in
cache hit hashing slimmed.

Real-disk conc (new `bench_perf.py --disk`, same
directory, btrfs on virtual disk, fsync probe median
30-67ms vs tmpfs 0.003ms): conc8x50 duck 2.7-4.6s vs
sqlite WAL+FULL 17.6-20.0s (ratio 0.14-0.26, no rep
reversed) -- group commit pays ~52-73 fsyncs vs
sqlite 400 serial commits; the advantage is fsync
count under concurrency on expensive-fsync media,
not CPU. Single-writer update200 on disk: duck
10.6-11.4s vs sqlite 7.9-9.6s, ratios overlap per rep,
no verdict; both ~40-57ms/ack on this disk.

Still behind, not softened: update/delete vs sqlite
in-process (IPC + ack-fsync design cost); seal
PBKDF2 floor; reload hello 8.8ms still pays process
start + whole-file read + journal replay; one-shot
full compile flat; deferred tables answer ping/stats
after the file vanishes or a segment corrupts (lazy
residency shape, first full op reports it); pending
manifest proof strength is lane64 per frame (the
format's own trailer strength), weaker than lane128
against a crafted same-size collision; seal CPU
total up. No full-superiority claim. All 15 test
scripts + e2e OCaml differential green,
diff_harness equal=121 gap=1.

## Perf batch 6 (2027-01-02, 8 shards)

Same synthetic 20k corpus, `bench_perf.py --extended`
warmup 2 + 5 median, tmpfs, load ~1.0-1.5;
coordinator run, ranges/fluctuation not stable-
superiority claims. /dev/null on this box is a
broken regular file; bench daemon output now goes
to a real log file.

| item | batch5 | batch6 | sqlite ref |
|---|---:|---:|---:|
| update x200 ack (first, incl fold) | 19.6-22.0 | 18.5 (ext first200 17.7) | 2.5 in-proc |
| update steady200 (ext) | 11.3 | 10.1 / steady2 8.6 | 2.5 in-proc |
| delete x200 + restore | 30.2-36.1 | 29.1 | 1.8 in-proc |
| concurrent 8x50 kv ack (tmpfs) | 34.0-40.2 | 44.2 (noise) | 84 |
| FTS build 20k | 52.3-53.9 | 59.3 (load) | 62.3 |
| FTS phrase / bm25 | 2.59-2.71 / 1.15-1.18 | 2.54 / 1.24 | ~26 / ~22 |
| reload spawn-to-socket (ext) | hello 8.8-9.0 total | spawn 1.46, hello seg 5.31, first op 9.31 | 0.3 open+point |
| seal+unseal 3.65MB wall | 183-189 | 186.9; CPU -6.9% shard A/B | n/a |
| compile full one-shot | 1.64s | 1.65s median (109k lines, grew) | n/a |
| Pss fts/search/idle | 18.4/20.8/18.1MiB | 18.1/21.0/18.2MiB | n/a |

What moved: serve frame path -- buffered conn read
(1 read/frame), vanished stat merged and skipped
for reads, notify only with waiters, move-not-clone
fields/queue/reply (syscalls/write ~17.6 -> ~10.1,
ping200 6.0-6.3 -> 3.4-3.8ms shard A/B); client
single-op apply/batch now plain-op shaped (client
CPU -42/-50% isolated, 2 syscalls/op unchanged);
reload load is ranged segmented (segment payload
zero-read at load, manifest trailers only, replay
slice-parse skip-validate unwatched): 20k load CPU
3.55 -> 1.15ms shard A/B, journal-5000 1.84 ->
1.32; seal AES table/rk locals + adaptive worker
cap (pure-crypt 2) + copy bypass: CPU total -6.9%
at same wall, PBKDF2 still ~59% of CPU. FTS build
anti-overfit: overflow hash probe (was O(tokens x
distinct) past 16 distinct/col), postings hash
folds all 8B blocks (same-head/tail vocab was
19.7x sqlite, now 1.07x; manydistinct 39x ->
1.25x), streaming unicode61/porter/ascii/trigram
tokenize (cjk 4.35x -> 2.5x, trigram 7.6x -> 2.3x),
porter in-place stem + memo. Extended bench shapes
(large_vocab build 119.2, long_doc 60.7, cjk 267.3,
rare_term 69.6ms) now in harness opt-in.

Deferred lazy shape fixed: stats/commit_stats/
attached over a vanished/shrunk/corrupt deferred
base now materialize first and report the fold's
io/corrupt error instead of shell counts (decision
table in store.rt, wired in serve dispatch+apply;
ping/identify keep OCaml liveness exemption,
kv_get/row_get per-table probe unchanged, healthy
deferred still answers lazy). Reader-path stats
snapshot shape unchanged (OCaml phase228 parity,
needs ruling to change). Compile: no new lever
(frontend+MIR ~53% + codegen ~38% CPU; threads/
concat/pipeline/strip all measured, strip -7.4%
size at +0.09s not enabled); one-shot stays ~1.65s
as crate grows, resident incremental ~30ms and
opt-in cache hit remain the fast paths.

Still behind, not softened: update/delete vs
sqlite in-process (IPC + ack-fsync design cost);
cjk/cjkpure/trigram FTS build 2.3-2.8x sqlite
(partly uni+bi token volume, semantic superset);
porter/bigvocab/longtoken/caps build 1.1-1.4x;
seal PBKDF2 floor; reload first-op fold ~9.3ms;
one-shot compile flat. No full-superiority claim.
All 15 test scripts + diff_harness (equal=121
gap=1) + e2e OCaml differential green.

## Perf batch 7 (2027-01-02, 8 shards)

Same synthetic 20k corpus, `bench_perf.py --extended`
warmup 2 + 5 median, tmpfs (/dev/shm), coordinator
run load ~1.2-2.0; shard A/B ratios below are paired
interleaved medians under concurrent load, absolute
bench numbers fluctuate and are not stable-superiority
claims. Extended bench now carries same-shape sqlite
FTS5对照 for 10 shapes (duck/sqlite order alternates
per rep); cjk/cjkpure sqlite has no CJK uni+bi layer
(vocab 20, 0 hits asserted), so those ratios compare
different token volumes (semantic superset, deliberate).

| item | batch6 | batch7 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 59.3 (load) | 55.9 | 62.3 |
| ext cjk build | 267.3 (no sqlite col) | 215.5 | 67.3 (ratio 3.12, superset) |
| ext cjkpure build | n/a | 191.7 | 49.7 (3.83, superset) |
| ext trigram build | n/a | 639.8 | 265.3 (2.33) |
| ext porter build | n/a | 88.7 | 83.2 (1.04) |
| ext bigvocab build | n/a | 221.0 | 459.5 (0.47) |
| ext longtoken build | n/a | 85.2 | 248.8 (0.34) |
| ext caps build | n/a | 76.5 | 57.5 (1.34) |
| ext large_vocab/long_doc/rare build | 119.2/60.7/69.6 | 113.4/61.5/66.7 | 97.4/51.1/56.6 |
| reload first op / fold est | 9.31 / ~9.3 | 7.40 / 7.33 | 0.3 open+point |
| update steady200 / steady2 | 10.1 / 8.6 | 13.0 / 10.1 (noise) | 2.5 in-proc |
| delete x200 + restore | 29.1 | 31.7 (noise) | 1.8 in-proc |
| concurrent 8x50 kv ack | 44.2 (noise) | 37.7 | 84 |
| seal+unseal 3.65MB | 186.9 | 178.7 | n/a |
| Pss fts/search/idle3s | 18.1/21.0/18.2MiB | 17.2/18.3/15.7MiB | OCaml ~4MiB+helper |
| compile full one-shot | 1.65s | 2.07s (load, 111k lines) | OCaml 87.1s |

What moved: tokenizer fold/token identity-range fast
paths + exact-length UTF-8 decode (cp-domain and
random-byte differential hashes identical, sidecar
payload identical; paired cjk build B/A 0.81,
cjkpure 0.82, trigram_cjk 0.92, scan micro 0.59).
FTS build: postings bucket tag pre-check, pack8/hash
loads, encode radix constant-digit skip + chunked
equal-key runs, porter cross-doc stem memo (paired
0.57), caps SWAR fold, 32 stack build groups
(longtoken paired 0.31, bigvocab 0.87, caps 0.94;
long_doc +3-6% shard regression, ~sqlite parity).
Reload fold: move-not-clone rows, owned-payload
cursor, ranged frame reads, read_at, in-place chunk
table compare (fold wall paired 9.03 -> 7.41ms;
parallel fold tried and reverted, CPU/memory).
Serve ack: per-request ack slots (notify only the
waiter), gather park + adaptive quiet (commit-time
scaled, 40-400us), field moves, direct ok encode
(conc syscalls/op 8.85 -> 6.42, commits unchanged,
paired conc wins 6-7/8 rounds). Client: coarse-clock
probe gate + direct put/replace/delete executors
(client user CPU -16-18% isolated; not yet wired
into store/backend callers, end-to-end wall is
daemon-ack dominated). Memory: idle-only
release_kept watchdog (CPU-quiescence gated;
unconditional release measured +2MiB churn and
rejected), reader-serve/fts-serve release points,
store saved-cache cap 16 sessions (reader row_list
Pss 30.7 -> ~19.4MiB, idle bench 18.7 -> 16.1MiB
shard probe; fresh 2.4MiB already under OCaml).

Reader stats shape: differential evidence prepared,
no shape change. 21 scenarios x 4 paths (rattle
reader / OCaml reader oracle / rattle serve / OCaml
daemon), 47 assertions: reader stats byte-identical
to OCaml reader in all states (snapshot counts;
reload is the freshness boundary); serve-rattle
deferred is the only path erroring on post-load
vanished/shrunk/corrupt, and pre-existing segment
corruption at load is invisible to stats everywhere.
New residency divergence (not stats): rattle reader
serves old rows from memory after
vanished/shrunk/corrupt/replaced, OCaml reader
re-reads segments and errors. Options: A keep
snapshot parity (recommended unless health
consistency outranks parity), B health-gate reader
stats like serve (breaks OCaml parity, gate still
misses pre-load corruption), C refresh on stats
(largest change, diverges from both readers).
Awaiting ruling; stats speed needs no work
(60-102us/op vs OCaml reader ~3ms/op).

Still behind, not softened: cjk/cjkpure/trigram
build 2.3-3.8x sqlite (partly uni+bi token volume,
semantic superset; remainder in fts groups/postings/
sidecar); caps/large_vocab/long_doc/rare build
1.1-1.3x; porter ~1.04x; update/delete vs sqlite
in-process (IPC + ack-fsync design cost, single-write
10 syscalls/op floor); reload fold ~7.3ms (row
materialization + dual lane64 validation); idle Pss
~16MiB vs OCaml ~4MiB+helper (live table ~9MiB, no
table idle evict, FTS in-process std-bound); seal
PBKDF2 floor; one-shot compile flat-to-up with crate
growth, resident incremental/cache remain fast paths.
No full-superiority claim. All 15 test scripts +
diff_harness (equal=121 gap=1) + e2e OCaml
differential green (coordinator run).

## Perf batch 8 (2027-01-02, 9 shards, RT+C ruling)

User ruling added: hard bones may use RT+C (Rattle +
C FFI hot kernel). Same synthetic 20k corpus,
`bench_perf.py --extended` warmup 2 + 5 median, tmpfs,
coordinator run loadavg ~0.9-1.5; shard A/B ratios are
paired interleaved medians under concurrent load.
Extended sqlite对照 as batch7 (cjk/cjkpure semantic
superset, different token volume).

| item | batch7 | batch8 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 55.9 | 65.1 (load) | 62.3 |
| ext cjk build | 215.5 | **148.7** | 68.7 (ratio 2.17, superset) |
| ext cjkpure build | 191.7 | **126.6** | 50.9 (2.48, superset) |
| ext trigram build | 639.8 | **254.3** | 266.0 (0.96) |
| ext porter build | 88.7 | 89.5 | 82.7 (1.08) |
| ext caps build | 76.5 | 79.4 | 60.2 (1.24) |
| ext large_vocab/long_doc/rare | 113.4/61.5/66.7 | 112.1/60.2/71.8 | 95.0/50.1/56.9 |
| reload fold est | 7.33 | **6.58** | 0.3 open+point |
| update steady200/steady2 | 13.0/10.1 | 10.9/10.1 | 2.5 in-proc |
| delete x200 + restore | 31.7 | 30.3 | 1.8 in-proc |
| concurrent 8x50 kv ack | 37.7 | 37.4 | 84 |
| seal+unseal 3.65MB | 178.7 | **136.2** | n/a |
| Pss fts/search/idle3s | 17.2/18.3/15.7MiB | 18.5/19.3/16.2MiB | OCaml ~4MiB+helper |
| compile full one-shot | 2.07s (load) | 3.22-3.27s (C pipeline) | OCaml 87.1s |
| product size | ~3.1MB | 4,508,128B static-pie | OCaml duck+reader ~11MB |

RT+C landed (S9): FFI probe proved the pipeline
bodies -> object -> imports -> system linker image
(`cc -static-pie`) -> `link --image`; one-shot `build`
rejects foreign calls, `.rt` has no cfg gating, so
rollback is runtime env `DUCK_RATTLE_C=0` (pure-Rattle
body retained, C error also falls back). PBKDF2-SHA256
C kernel in `rattle/c/duck_hot.c` (SHA-NI dispatch +
portable fallback, no malloc/libm/IO), 120k iters
format-fixed unchanged, envelope bytes unchanged,
four-mode on/off cross-differential byte-identical,
C vs hashlib 32/32. Seal pair interleaved on/off
1.60-1.71x in shard A/B; coordinator median 136.2ms.
Costs, not hidden: product +~1.5MB (static libc),
one-shot compile 3.2s vs ~1.6-2.1s (pipeline steps
serial; resident incremental degraded to full-pipeline
per trigger, ~25ms leaf loop lost), BuildID covers
image only. Test crates including sealed.rt build via
`rattle/test/build_foreign.sh` (s3/s6/diff_harness).

What else moved: FTS fresh-build memo grouping
(direct-mapped pack8 key -> postings slot, stamp/
pending positions, first-seen slot order; rollback
`OPENCODE_DUCK_FTS_BUILD_MEMO=off`) -- shard paired
cjk B/A 0.677, cjkpure 0.669, trigram 0.397, sidecar
masked byte-identical; trigram now under sqlite on
this shape, cjk/cjkpure still 2.2-2.5x on superset
token volume. Tokenizer general/query paths: ASCII
SWAR span scan, per-char allocation removal in
override check, category/is_cjk/mark fast paths
(micro B/A 0.22-0.51, hashes identical); the four
1.1-1.3x ASCII build shapes never call tokenizer.rt
(fts inline scan), root causes reported in fts.rt
(caps first-seen owned allocs, long_doc BuildGroups
layout/spill reallocs, large_vocab probe+encode).
Reload fold: compact segment inline slice decode,
frame buffer reuse, packed dual-lane64 single pass
(fold min 7.55 -> 6.24ms plain, 8.22 -> 6.86 packed;
remaining ~3.6ms is 60k-allocation representation
floor). Idle table eviction in serve (idle >=2s knob
`OPENCODE_DUCK_TABLE_EVICT_IDLE_MS`, clean+health
gated, stats captured, first op rematerializes;
hardened idle extra -2.5MiB, held-open bench idle
only -0.2-0.6MiB, first-op rematerialize 219-617ms
on tail-1001 shape -- tail replay keyed full scans,
pre-existing restart cost, head配套 item) plus
adopt dummy-copy leak fix. Domain: evict/restore
interface (not serve-wired; live table is db_engine),
hits-only update/FK paths (domain put200 ~50x in
micro harness, not on serve path), journal capacity
shrink at checkpoint. Reader: row_list/stream direct
wire encode (reader-serve row_list Pss 17.0 -> 4.6MiB,
stream 19.6 -> 5.3MiB, idle 11s 19.6 -> 5.0MiB),
index idle eviction + caps + release points.
Client direct executors: backend/store dispatch seam
(`DirectApplyTransport`, frame bytes identical,
client CPU paired -5%); integration-layer supply not
wired (store/backend daemon apply is not on the
production main path; cell Text(Vec<u8>)->Text(String)
copy is the remaining gap). Bench `--hardened`
opt-in shapes (variance/reload segments/idle Pss/
long_doc ABBA A/B) added, defaults unchanged.

Still behind, not softened: cjk/cjkpure build
2.2-2.5x sqlite (superset volume; C column-sink /
fused scan kernels evaluated, not landed);
caps/large_vocab/long_doc/rare build 1.17-1.24x;
porter 1.08x; update/delete vs sqlite in-process
(IPC + ack-fsync design cost); reload fold 6.6ms +
hello ~5.2ms floor unexplained; idle Pss ~16MiB vs
OCaml ~4MiB+helper (held-open heap segments, FTS
in-process); seal next item AES-GCM/GHASH C;
one-shot compile slower with C pipeline and resident
incremental degraded. No full-superiority claim.
All 15 test scripts + diff_harness (equal=121 gap=1)
+ e2e OCaml differential green (coordinator run;
s3 gc tail-mult initially failed on full /tmp --
selftest db is hardcoded /tmp -- green after
cleaning this line's test products, HEAD src failed
identically before cleanup).

## Perf batch 9 (2027-01-02, 8 shards, RT+C)

Same synthetic 20k corpus, `bench_perf.py
--extended` warmup 2 + 5 median, tmpfs,
coordinator run loadavg ~1.1-1.2 (1m);
shard A/B ratios are paired interleaved
medians under concurrent load. Extended
sqlite对照 as batch7/8 (cjk/cjkpure
semantic superset, different token volume).

| item | batch8 | batch9 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 65.1 (load) | 56.4 | 62.3 |
| ext cjk build | 148.7 | **130.1** | 63.4 (2.03, superset) |
| ext cjkpure build | 126.6 | **111.7** | 51.9 (2.20, superset) |
| ext trigram build | 254.3 | 258.9 | 266.3 (1.02) |
| ext porter build | 89.5 | **79.8** | 82.1 (0.93) |
| ext caps build | 79.4 | **66.7** | 55.7 (1.20) |
| ext large_vocab/long_doc/rare | 112.1/60.2/71.8 | **90.3/57.2/66.0** | 92.9/48.0/55.5 |
| reload hello / fold est | ~5.2 / 6.58 | **0.33 / 6.72** | 0.3 open+point |
| update steady200/steady2 | 10.9/10.1 | 9.3/8.9 | 2.5 in-proc |
| delete x200 + restore | 30.3 | 27.9 | 1.8 in-proc |
| concurrent 8x50 kv ack | 37.4 | 33.6 | 84 |
| seal+unseal 3.65MB | 136.2 | **105.9** | n/a |
| Pss fts/search/idle3s | 18.5/19.3/16.2MiB | 18.8/19.9/16.9MiB | OCaml ~4MiB+helper |
| compile full one-shot | 3.22-3.27s | 3.73s (load) | OCaml 87.1s |
| product size | 4,508,128B | 4,562,256B static-pie | OCaml duck+reader ~11MB |

RT+C second/third kernels: AES-256-GCM
(AES-NI+PCLMULQDQ dispatch, portable
fallback; envelope bytes unchanged,
four-mode on/off cross-differential
byte-identical, seal shard A/B 0.875x)
and a fused C column scan for plain-u61
(`rattle/c/duck_scan.c`, flat 4xu64 sink
records, refusal/`DUCK_RATTLE_C=0` falls
back to the pure stream; coordinator
wired it into `stream_u61_plain`, token
stream/sidecar identical, s2 oracle
differential green). Flat scan itself is
~7ms/20k cjk columns; production cjk
build fell 148.7 -> 130.1, the remainder
is sink/postings/sidecar, not scanning.

What else moved: ASCII fast scan routed
through the memo sink (it had bypassed
it; caps/large/rare shard B/A 0.78-0.89);
accept loop polls the listener instead of
sleeping 5ms (hello 5.21 -> 0.29ms shard
A/B, same eviction/idle cadence); tail
replay keyed frames get a walk-scoped key
cache (1001 single-entry B frames on 20k
rows: >120s -> 6.6ms, differential-pinned;
D/R row-equality scans remain); IPC
batch-frame + pipeline-ack client/backend
APIs (frame bytes identical, ack-after-
fsync preserved; serve read-ahead for
pipeline fsync merging not landed);
reader/domain idle eviction at 2s and a
linear sm_index rebuild (1227 -> 9-19ms);
build pipeline compiles `c/*.c` in
parallel with bodies/object and resident
incremental is restored via shadow-source
kernel stubs (leaf ~35ms under load,
dev binary kernels refuse to pure Rattle;
one-shot acceptance build unchanged,
product sha identical on frozen HEAD).

Still behind, not softened: cjk/cjkpure
build 2.0-2.2x sqlite (superset volume;
sink/postings/sidecar remainder);
caps/long_doc/rare build 1.19-1.20x;
update/delete vs sqlite in-process (IPC +
ack-fsync design cost; batch frame is the
fsync-merging shape); reload fold ~6.7ms;
idle Pss ~17MiB vs OCaml ~4MiB+helper;
seal remainder PBKDF2 C + deflate + IO,
GHASH latency chain next; one-shot
compile ~3.7s under load with the C
pipeline. No full-superiority claim.
All 15 test scripts + diff_harness
(equal=121 gap=1) + e2e OCaml
differential green (coordinator run;
test_s2_fts moved to the foreign
pipeline for the scan kernel).

## Perf batch 10 (2027-01-02, 8 shards, RT+C)

Same synthetic 20k corpus, `bench_perf.py
--extended` warmup 2 + 5 median, tmpfs,
coordinator run loadavg ~0.9-1.1 (1m);
shard A/B ratios are paired interleaved
medians under concurrent load. Extended
sqlite对照 as batch7-9 (cjk/cjkpure semantic
superset, different token volume).

| item | batch9 | batch10 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 56.4 | 55.6 | 62.3 |
| ext cjk build | 130.1 | 133.4 | 62.8 (2.09, superset) |
| ext cjkpure build | 111.7 | 119.3 | 49.5 (2.34, superset) |
| ext trigram build | 258.9 | 274.1 | 264.8 (1.03) |
| ext porter build | 79.8 | **75.0** | 81.6 (0.91) |
| ext caps build | 66.7 | 67.1 | 57.0 (1.19) |
| ext large_vocab/long_doc/rare | 90.3/57.2/66.0 | 87.4/61.6/65.8 | 97.7/49.4/56.8 |
| reload hello / fold est | 0.33 / 6.72 | 0.31 / **5.92** | 0.3 open+point |
| update steady200/steady2 | 9.3/8.9 | 14.6/10.9 (load) | 2.5 in-proc |
| delete x200 + restore | 27.9 | 26.4 | 1.8 in-proc |
| concurrent 8x50 kv ack | 33.6 | 33.1 | 84 |
| seal+unseal 3.65MB | 105.9 | 107.5 | n/a |
| Pss fts/search/idle3s | 18.8/19.9/16.9MiB | 18.3/19.1/16.1MiB | OCaml ~4MiB+helper |
| compile full one-shot | 3.73s (load) | 3.73s median | OCaml 87.1s |
| product size | 4,562,256B | 4,591,936B static-pie | OCaml duck+reader ~11MB |

What landed: serve read-ahead pipeline fsync
merging (pipelined run of up to 64 group-write
frames enqueued under one gc hold, one commit
fsync covers the run, acks in frame order after
the covering fsync; create_table is a barrier --
create+write in one commit generation drops rows,
a pre-existing engine/batch-frame hole now
registered, not fixed here; rollback
`OPENCODE_DUCK_SERVE_READ_AHEAD=off`; shard
pipeline200 commits 200 -> 4, kill-9 ack rows
all survive). C FTS sink/flush/sidecar-encode
kernels (`duck_sink.c`, layout self-check,
refusal/`DUCK_RATTLE_C=0` pure fallback, sidecar
payload byte-identical on/off; shard paired
cjk B/A ~1.04 -- sink/flush/encode segments fell
but create total is now half outside the sink:
serve row loop, shrink trim, persist, demote).
C deflate (`duck_deflate.c`, byte-identical to
libz level 1 135/135 and four-mode envelopes
on/off identical; deflate body ~3x in shard A/B,
coordinator seal median flat under load --
inflate remains pure Rattle). Reader idle
snapshot LZ pack (reader-serve idle Pss
7.87 -> 2.05MiB, never re-reads the file, pack
verified by decompress-compare; daemon idle
unchanged). Reload fold direct-write decode
(fold est 6.72 -> 5.92; remaining ~3.6ms is the
60k-allocation representation floor, C fold
kernel evaluated and not landed). Client direct
executor supply layer (zero-conversion DirectCell
channel, batch CPU paired C/A 0.66 in shard
harness; production store/backend callers not
yet switched -- coordinator recipe registered).
Tokenizer span/scan allocation cuts (micro
0.59-0.79x, hashes identical) plus bench
`--decomp`: caps/long_doc/rare gap is common
per-token/per-entry fts.rt cost (~10ns/token
excess), not case fold or tokenizer; next fts
list priced (per-token sink checks, per-entry
Vec allocs, encode/write, per-doc path).
Compile: composition measured (~3.3 CPU serial
rattle chain + ~1.8 CPU cc; duck_hot.c ~1.0),
`-pipe` + threads nproc-1 + nice cc landed
(product bytes unchanged; gain mainly under
shared-CPU load, idle machine flat); clang
default / lld / imports subset / -O1 kernels
measured and left as ruling items.

Still behind, not softened: cjk/cjkpure build
2.1-2.3x sqlite (superset volume; remainder
serve row loop + postings memory traffic);
caps/long_doc/rare build 1.16-1.23x;
update/delete vs sqlite in-process (IPC +
ack-fsync design cost; pipeline/batch shapes
now merge fsyncs serve-side); reload fold
~5.9ms representation floor; daemon idle Pss
~16MiB vs OCaml ~4MiB+helper; seal inflate
pure + PBKDF2 format floor; one-shot compile
~3.7s structural. No full-superiority claim.
All 15 test scripts + diff_harness
(equal=121 gap=1) + e2e OCaml differential
green (coordinator run).

## Perf batch 11 (2027-01-02, 8 shards, RT+C)

Same synthetic 20k corpus, `bench_perf.py
--extended` warmup 2 + 5 median, tmpfs,
coordinator run loadavg ~0.6-0.9 (1m);
shard A/B ratios are paired interleaved
medians under concurrent load. Extended
sqlite对照 as batch7-10 (cjk/cjkpure semantic
superset, different token volume).

| item | batch10 | batch11 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 55.6 | **47.4** | 62.3 |
| ext cjk build | 133.4 | 130.3 | 62.9 (2.08, superset) |
| ext cjkpure build | 119.3 | **109.3** | 49.5 (2.18, superset) |
| ext trigram build | 274.1 | **242.0** | 259.5 (0.93) |
| ext porter build | 75.0 | **66.3** | 82.4 (0.81) |
| ext caps build | 67.1 | **55.7** | 56.1 (1.01) |
| ext large_vocab/long_doc/rare | 87.4/61.6/65.8 | 78.7/**53.3**/**54.5** | 94.2/48.9/56.1 |
| reload hello / fold est | 0.31 / 5.92 | 0.30 / **5.76** | 0.3 open+point |
| update steady200/steady2 | 14.6/10.9 (load) | **8.6/8.1** | 2.5 in-proc |
| delete x200 + restore | 26.4 | 26.1 | 1.8 in-proc |
| concurrent 8x50 kv ack | 33.1 | **31.2** | 84 |
| seal+unseal 3.65MB | 107.5 | 107.2 | n/a |
| Pss fts/search/idle3s | 18.3/19.1/16.1MiB | 18.3/19.2/16.2MiB | OCaml ~4MiB+helper |
| compile full one-shot | 3.73s median | ~4.2s (load, +2 kernels) | OCaml 87.1s |
| product size | 4,591,936B | 4,616,592B static-pie | OCaml duck+reader ~11MB |

What landed: fts.rt per-token cuts (lazy
BuildGroups, memo sink fusion + L1 probe,
stamp sizing on miss path, 3x entry growth;
shard paired CPU caps 0.895 / long_doc
0.885 / rare 0.870 / cjk 0.966; C scan+sink
for fast ASCII measured worse and reverted).
Serve FTS row loop borrowed (digest framing
from engine rows, borrowed indexed text,
open-addressing occurrence counter, shrink
skip when demote provably lands, saved-blob
small-cache keep; paired build -3.5%
default / -4-5% cjk, rollback
`OPENCODE_DUCK_FTS_SERVE_FAST=off`).
Create+write same-generation row-loss hole
fixed at root: snapshot settle no longer
evicts resident rows into lazy shells except
on the checkpoint-evict shape
(`evict_after_snapshot` one-shot flag);
fresh first write / txn commit / compaction
shapes all read back in-daemon now, OCaml
oracle identical, differential pins added.
Inflate C kernel (`duck_inflate.c`, 10-bit
Huffman tables, acceptance subset of pure
body with pure fallback on any refusal,
`DUCK_RATTLE_C=0` rollback; inflate-only
paired ratio 0.372, seal+unseal on/off
0.466-0.474 including all kernels; seal
pure-Rattle hotspots now all C). Client
direct production entries (`apply_ops_cells`,
DirectTransport generic forwarding surface,
UTF-8 eligibility gate retired, rollback
`OPENCODE_DUCK_CLIENT_DIRECT=off` with two
documented bounds; batch CPU paired 0.375,
update 0.966; main/cli forwarding impl for
the external composite remains integration
layer, no in-binary caller). Daemon idle
decomposition: held idle is allocator kept
segments on live connection threads, not
live data; packed-eviction mechanism +
shared idle codec landed in domain/reader,
connection-thread idle-slice release_kept
wired in serve (rollback
`OPENCODE_DUCK_CONN_IDLE_RELEASE=off`) and
fts demote clears preencoded -- coordinator
bench idle3s still 16.2MiB, no drop claimed;
segment ownership across apply/accept/conn
threads is the remaining shape. Compile:
default threads (nproc+1)/2 (product bytes
unchanged on frozen HEAD), clang/lld/-O1
opt-in switches measured as ruling items
(clang suggested flippable: -0.32 CPU and
faster kernels; not flipped here). Reload
fold C lane64 dual-verify kernel (warm
-0.31ms, end-to-end 1-3% unresolved under
load; C parse kernel priced negative and
not landed; allocation floor proven
representation-bound). Test crates including
db_persist moved to build_foreign.sh.

Still behind, not softened: cjk/cjkpure build
2.1-2.2x sqlite (superset volume); caps ~1.01x,
long_doc 1.09x; update/delete vs sqlite
in-process (IPC + ack-fsync design cost);
reload fold ~5.8ms representation floor;
daemon idle Pss ~16MiB vs OCaml ~4MiB+helper;
one-shot compile ~4.2s structural with C
pipeline. No full-superiority claim.
All 15 test scripts + diff_harness
(equal=121 gap=1) + e2e OCaml differential
green (coordinator run).

## Perf batch 12 (2027-01-02, 8 shards + C audit, RT+C)

Same synthetic 20k corpus, `bench_perf.py
--extended` warmup 2 + 5 median, tmpfs
(/dev/shm), coordinator run loadavg
~2.0-2.6 (1m); shard A/B ratios are paired
interleaved medians under concurrent load.
Extended sqlite对照 as batch7-11
(cjk/cjkpure semantic superset).

| item | batch11 | batch12 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 47.4 | **45.3** | 62.3 |
| ext cjk build | 130.3 | **100.6** | 63.0 (1.57, superset) |
| ext cjkpure build | 109.3 | **84.2** | 51.7 (1.68, superset) |
| ext trigram build | 242.0 | **223.3** | 262.3 (0.84) |
| ext porter build | 66.3 | 66.3 | 82.4 (0.80) |
| ext caps build | 55.7 | **54.8** | 55.8 (0.97) |
| ext large_vocab/long_doc/rare | 78.7/53.3/54.5 | 73.9/53.1/53.6 | 95.0/50.1/55.7 |
| reload hello / fold est | 0.30 / 5.76 | 0.28 / 5.80 | 0.3 open+point |
| update steady2 | 8.1 | 8.6 | 2.5 in-proc |
| delete x200 + restore | 26.1 | 24.1 | 1.8 in-proc |
| concurrent 8x50 kv ack | 31.2 | 32.2 | 84 |
| seal+unseal 3.65MB | 107.2 | **75.8** | n/a |
| Pss fts/search/idle3s | 18.3/19.2/16.2MiB | 18.6/19.5/**11.2MiB** | OCaml ~4MiB+helper |
| compile full one-shot | ~4.2s (load) | held (shard: CPU ~6.3, bytes unchanged) | OCaml 87.1s |
| product size | 4,616,592B | 4,635,088B static-pie | OCaml duck+reader ~11MB |

What landed: C hot-kernel audit
(docs/RATTLE-C-AUDIT.md, lion-ordered now
not later; every future C kernel ships
with audit): key material volatile-wiped
on every exit incl. tag mismatch (residue
probe 34B found -> 0; register/spill
residue documented bound), SHA-NI dispatch
now requires SSSE3+SSE4.1+OSXSAVE+XCR0
(was SHA bit only -- fault not fallback
under masked SSSE3), GCM counter-wrap /
overlap / PBKDF2 length refusals, inflate
fixed-table reuse (empty-block CPU
amplification 1.379s -> 0.002s) + overlap
refusal, deflate uninitialized scratch
read fixed (bytes unchanged), scan seg
overflow refusal, sink slots=1 shift-64 UB
+ NULL/overflow refusals, fold NULL/chunk
refusals; NI vs portable 908 lines
identical, ASan+UBSan clean, mutation
fuzz zero findings. Seal: PBKDF2 SHA-NI
register-resident rounds (kernel paired
0.59) + MD5 C block kernel, envelope
bytes unchanged, four-mode on/off cross
56/56. cjk constant-waste only (superset
semantics untouched): sink spread/shift
once per token, L1 hit no longer reads
1MiB memo entry, encode single-group fast
path, entries growth floor gated
(vocab<=2048; ungated large_vocab +33%
measured); shard paired cjk 0.814 /
cjkpure 0.797, sidecar payload identical
five arms. Idle floor decomposed first
(fresh ~3.1MiB, live t20k +8.7, FTS demote
value ~15.9, table evict ~5.1, conn-thread
kept segments ~5MiB the 16.2 cause:
batch11 release fired once at 250ms,
eviction frees cross-thread at 2s) --
conn idle release now periodic 250ms/1s
to 10s then 10s backoff, idle3s
16.2 -> 11.2MiB coordinator, multi-table
idle_3s 21978 -> 8524KiB shard; residual
pinned segments ~5-7MiB need std
allocator partial-segment purge or
allocation isolation, next lever.
Tokenizer pure SWAR ASCII scan + spans
(micro 0.60-0.88, hashes identical; caps/
long_doc/rare build does not route through
tokenizer.rt -- dispatch flip priced worse
1.08-1.36 and not flipped; recipe: port
alpha fast shape into fts inline scan).
Reload fold grouped row-Vec prealloc
(CPU-neutral paired 0.995, env rollback
kept; floor is cold allocator segment
growth, cap=0 arena Vec proven unsafe on
this std -- push writes past len; parallel
decode re-refused). Client kv batch/
pipeline production entries (kv set x200
seq 102.0 -> batch 11.1, delete 78.9 ->
3.11 shard harness; frames identical,
rollback single-source) + IPC design-cost
accounting written in client.rt (sqlite
in-process vs IPC+ack-fsync contract,
batch/pipeline benefit bounds). Store/
backend sequential executor without
per-op savepoint (paired ~0.16 synthetic)
+ composite dispatch entry, short-row
key-out-of-range panic fixed to classified
error, persisted bytes identical. Compile
held per lion (no file change; cc now
largest block 2.42 CPU, ruling items
clang/lld/-O1/cache unchanged).

Still behind, not softened: cjk/cjkpure
build 1.57-1.68x sqlite (superset volume,
constant waste cut only); long_doc 1.03x;
update/delete vs sqlite in-process (IPC +
ack-fsync design cost, accounting now
written); reload fold ~5.8ms representation
floor; daemon idle Pss ~11MiB vs OCaml
~4MiB+helper (pinned segments); one-shot
compile structural ~4s class. No
full-superiority claim.
All 15 test scripts + diff_harness
(equal=121 gap=1) + e2e OCaml differential
green (coordinator run).

## Perf batch 13 (2027-01-02, 8 shards, RT+C)

Same synthetic 20k corpus, `bench_perf.py
--extended` warmup 2 + 5 median, tmpfs,
coordinator run loadavg ~1.0-1.2; shard A/B
ratios paired under concurrent load.

| item | batch12 | batch13 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 45.3 | **40.6** | 62.3 |
| ext cjk build | 100.6 | **96.9** | 63.7 (1.53, superset) |
| ext cjkpure build | 84.2 | **90.1** (noise; shard paired CPU 0.871) | 50.2 (1.72, superset) |
| ext trigram build | 223.3 | **215.9** | 267.2 (0.82) |
| ext porter build | 66.3 | **63.9** | 84.6 (0.77) |
| ext caps build | 54.8 | **48.8** | 56.9 (0.87) |
| ext large_vocab/long_doc/rare | 73.9/53.1/53.6 | 77.7/**47.2**/**48.9** | 95.6/48.3/57.9 |
| reload hello / fold est | 0.28 / 5.80 | 0.33 / 5.90 | 0.3 open+point |
| update steady2 | 8.6 | 8.7 | 2.5 in-proc |
| delete x200 + restore | 24.1 | 34.7 (noise vals 23.3-37.6) | 1.8 in-proc |
| concurrent 8x50 kv ack | 32.2 | **31.7** | 84 |
| seal+unseal 3.65MB | 75.8 | **74.8** | n/a |
| Pss fts/search/idle3s | 18.6/19.5/11.2MiB | 17.5/18.6/**4.5MiB** | OCaml ~4MiB+helper |
| compile full one-shot | ~4.2s class | 4.69s wall (load; shard CPU -6.4%) | OCaml 87.1s |
| product size | 4,635,088B | 4,668,224B static-pie | OCaml duck+reader ~11MB |

What landed: cjk constant cuts (sink/flush
prefetch deletions, new C kernel
`duck_c_lane64_parts` sidecar checksum with
same-batch audit in docs/RATTLE-C-AUDIT.md,
entry_grow narrow-vocab floor, shrink scan
skip >262144 postings; shard paired CPU cjk
0.956 / cjkpure 0.871, sidecar payload
identical). Idle pinned-segment isolation:
survivor-state compaction at evict/demote
floor (clone live fields to accept heap,
bounded exclusions, env rollback), conn
buffer drop after first idle slice, release
cadence 250ms, rematerialize re-arms idle
clock; idle3s Pss 11.2 -> 4.5MiB coordinator
(vals 3.5-7.2), probe idle+5s 3.74MiB near
fresh 3.25; THP collapse bound remains
(std madvise lever). Reload fold strict
work cuts (burst row-head writes, memset
removal; three representation mechanisms
priced and refused again, paired 0.993
neutral, floor stands). long_doc alpha fast
shape shared in tokenizer.rt and wired into
add_doc_refs non-porter arm by coordinator
(call form; micro long D/A 0.913, caps
0.822; long_doc 53.1 -> 47.2 below sqlite
48.3 this run, ratio 0.987 not a stable-
superiority claim). Client production bulk:
pipeline window 64->256 ops (ack-lost bound
widening disclosed), count-only pipeline
sink, single-pass backpatch encode, wbuf
retention 1MiB; frames byte-identical
three-way, paired pipe_del 0.913->0.839.
Seal: PBKDF2 SHA-NI always_inline kernel
(paired CPU 0.911-0.915) + seal-side
derive/read/MD5 overlap (env rollback,
envelope bytes unchanged, audit same batch).
Compile: asymmetric threads (bodies/object),
/dev/shm temp guard, watch poll builtin,
cache-hit fork cuts, build_foreign per-kernel
selection with full-build fallback (foreign
fts crate CPU -67%); release product bytes
unchanged on frozen snapshot (sha identical).
Domain/backend: static schema/ops/fk tables,
init fast paths, borrowed record decode,
owned apply entries (store wiring recipe
recorded, not landed -- owned vs borrowed
paired flat); init_repeat paired 0.135,
domain_init_repeat 0.043, project_all 0.688.

Still behind, not softened: cjk/cjkpure
build 1.53-1.72x sqlite (superset volume);
update/delete vs sqlite in-process (IPC +
ack-fsync design cost; bench sequential
delete median noise-inflated this run);
reload fold ~5.9ms representation floor;
idle Pss ~4.5MiB median with THP-collapse
tail bound; one-shot compile ~4s class
structural with C pipeline. No
full-superiority claim.
All 15 test scripts + diff_harness
(equal=121 gap=1) + e2e OCaml differential
green (coordinator run).

## Perf batch 14 (2027-01-02, 8 shards, RT+C)

Same synthetic 20k corpus, `bench_perf.py
--extended` warmup 2 + 5 median, tmpfs,
coordinator run loadavg ~0.8-1.1; shard A/B
ratios paired under concurrent load.

| item | batch13 | batch14 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 40.6 | 40.5 | 62.3 |
| ext cjk build | 96.9 | 96.8 | 63.2 (1.52, superset) |
| ext cjkpure build | 90.1 | **72.6** | 50.9 (1.43, superset) |
| ext trigram / porter | 215.9/63.9 | 218.4/63.3 | 260.2/82.3 |
| ext caps | 48.8 | 48.8 | 56.5 |
| ext large_vocab/long_doc/rare | 77.7/47.2/48.9 | 78.8/**44.7**/47.8 | 97.0/48.8/55.9 |
| reload hello / fold est | 0.33/5.90 | 0.33/5.73 | 0.3 open+point |
| update steady2 | 8.7 | 8.3 | 2.5 in-proc |
| delete+restore | 34.7 noise | 29.7 | 1.8 in-proc |
| concurrent 8x50 kv ack | 31.7 | **19.4** | 84 |
| seal+unseal 3.65MB | 74.8 | **64.2** | n/a |
| Pss fts/search/idle3s | 17.5/18.6/4.5MiB | 17.5/18.4/4.4MiB | OCaml ~4MiB+helper |
| compile full one-shot | 4.69s load | 4.37-4.54s | OCaml 87.1s |
| product size | 4,668,224B | 4,777,792B static-pie | OCaml duck+reader ~11MB |

What landed: serve same-op write-run coalescing
(row_delete_keys / row_replace / kv_set runs +
single-op direct paths, full pre-validation with
run truncation at first unqualified op, env
rollback OPENCODE_DUCK_BATCH_COALESCE=off;
shard paired batch_replace200 939->4.0ms,
batch_kvset200 0.217, batch_delete200 0.266,
three-way base/new/off equivalence 57 steps,
kill-9 ack survival; journal is the coalesced
engine form, replay final state identical,
format unchanged). Client codec constants
(fused reply scan, pipeline ack fast parse,
batch prefix cache, single-pass frames, direct
point-read entry not yet wired into store;
paired CPU batch/kv/pipe 0.81-0.88, frames
byte-identical three-way). Seal overlap widened
(seal cap 8192 records, unseal derive overlap
mirror) + expanded-context GCM C kernel with
same-batch audit (envelope bytes identical four
modes; seal 74.8 -> 64.2 coordinator). cjk
constant cuts (Han fast lane, sink refusal
rollback + L1 seq/ti word, flush/encode/lane
constants; shard paired cjk 0.980 / cjkpure
0.947, audit same batch). Store owned wiring
landed (small-op paired 0.88-0.91, large flat --
allocation saving, no headline), domain/backend
positional init + borrowed project_get scan
(project_get 2000-row paired 0.0003-0.014).
Compile: -fno-semantic-interposition (objects
byte-identical), unified batched cobj cache key,
fork cuts; product bytes unchanged on frozen
snapshot. Reload fold: stored-hash single load
only (~1% at most); six new mechanisms priced
and refused with evidence (hash algebra invalid,
AVX-512DQ slower, mmap SIGBUS semantics, cap
shapes neutral, decode cuts slower, lazy put
needs serve/domain surface). Long idle: THP
collapse bound priced -- idle floor ~0.5MiB
Private_Dirty at 5-10s, +~4MiB at 15-20s from
two sparse 2MiB std segments, fresh/tiny daemon
same shape, re-compaction churn measured no
deflation and not shipped; std lever
(MADV_NOHUGEPAGE / partial purge / spare
release) required. Reader long-idle periodic
release bound landed (standalone reader crate;
integrated twin in main.rt not mirrored).

Still behind, not softened: cjk/cjkpure build
1.43-1.52x sqlite (superset volume);
update/delete sequential vs sqlite in-process
(IPC + ack-fsync design cost; batch forms now
coalesced); reload fold ~5.7ms representation
floor; long-idle (60s+) Pss +~4MiB THP tail
over idle3s floor; one-shot compile ~4.4s
structural. No full-superiority claim.
All 15 test scripts + diff_harness + e2e OCaml
differential green (coordinator run; s2 under
tmpfs TMPDIR per known environment bound).

## Perf batch 15 (2027-01-02, 8 shards, RT+C;
## coordinator re-dispatched after a stall, the
## 17-file shard tree was audited shard by shard
## and finished, not discarded)

Same synthetic 20k corpus, `bench_perf.py
--extended` warmup 2 + 5 median, tmpfs,
coordinator run loadavg ~0.7-0.9; sqlite
reference measured in the same run (cjk/cjkpure
semantic superset, different token volume).

| item | batch14 | batch15 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 40.5 | 41.7 | 62.3 |
| ext cjk build | 96.8 | **86.3** | 63.5 (1.38, superset) |
| ext cjkpure build | 72.6 | **67.5** | 50.0 (1.37, superset) |
| ext trigram / porter | 218.4/63.3 | 229.3/64.0 | 257.7/81.2 |
| ext caps | 48.8 | 47.5 | 55.7 |
| ext large_vocab/long_doc/rare | 78.8/44.7/47.8 | 74.8/44.9/48.1 | 98.6/50.8/56.3 |
| reload hello / fold est | 0.33/5.73 | 0.33/5.74 | 0.3 open+point |
| update steady2 | 8.3 | 8.2 | 2.5 in-proc |
| delete+restore | 29.7 | 28.7 | 1.8 in-proc |
| concurrent 8x50 kv ack | 19.4 | 20.3 | 84 |
| seal+unseal 3.65MB | 64.2 | **60.4** | n/a |
| Pss fts/search/idle3s | 17.5/18.4/4.4MiB | 17.3/18.3/4.5MiB | OCaml ~4MiB+helper |
| compile full one-shot | 4.37-4.54s | 4.29-4.39s (3 runs) | OCaml 87.1s |
| product size | 4,777,792B | 4,833,840B static-pie | OCaml duck+reader ~11MB |

What landed: cjk constants (deferred stamp
sizing, DigestSeen 1.5x table, shrink threshold
2x+64 with a 4x gross-reserve arm past 4096
postings, uninitialized radix aux -- recorded
soundness trade, scan Han roomy-cap, sink
phase A/B constants; rollback
OPENCODE_DUCK_FTS_CJK_CONST=off, exact `off`
only, read once per process). Sequential
ack constants (fields pool, lone-leader direct
batch, lazy conn clock; rollback
OPENCODE_DUCK_SEQ_FAST=off, read once, daemon
restart to roll back; ack-after-fsync and
kill-9 shape unchanged, arrivals during a
direct batch join the next batch). Reload fold
ref-span pre-read + fast ref decode (rollback
DUCK_RATTLE_FOLD_REF=off exact old shape,
DUCK_RATTLE_FOLD_REFSPAN=off keeps fast decode;
span scratch cap 16MiB and density-gated,
multi-corruption error-text priority may
differ, class unchanged; fold median flat this
run, representation floor stands). Long-idle:
watchdog allocation isolation (no periodic
release -- priced as no-deflate), reader-serve
twin mirrors standalone idle pack/evict/
long-idle release (never re-reads the file;
partial-frame client can pin the twin worker,
same shape as standalone, recorded bound;
twin idle expiry now shuts the worker down).
Compile: dirname/stat free-space probes and
mawk stub transform, product argv/inputs
untouched (opt-in cache TOCTOU and key
under-binding recorded in the audit doc;
acceptance builds do not use the cache).
Seal: fused NI GCM encrypt (ctx >=128B,
one-shot >=512B; nonce-alias tail hole found
in audit and fixed by keeping the nb copy to
the tail), unseal sub-batches and main-lane
scheduling (not rolled back by
DUCK_RATTLE_C=0; envelope bytes unchanged).
Client codec constants + point-read supply
layer (not yet wired into production callers;
reply text lossy for non-UTF-8 stored text, as
the legacy daemon path). Encode audit fix:
roomy invariant recomputed after generic
Many groups (pre-existing tight-buffer
overrun shape, see audit doc).

Still behind, not softened: cjk/cjkpure build
1.37-1.38x sqlite (superset volume); seq
update/delete vs sqlite in-process (IPC +
ack-fsync design cost; batch forms coalesced);
reload fold ~5.7ms representation floor;
long-idle THP tail (std lever); one-shot
compile ~4.3s structural. No full-superiority
claim. All 15 test scripts + diff_harness
(equal=121 gap=1) + e2e OCaml differential
green (coordinator run, tmpfs TMPDIR).

## Perf batch 16 (2027-01-03, 8 shards, RT+C)

Same synthetic 20k corpus, `bench_perf.py
--extended` warmup 2 + 5 median, tmpfs,
coordinator run loadavg ~1.1; sqlite
reference measured in the same run for
extended shapes (cjk/cjkpure semantic
superset, different token volume).

| item | batch15 | batch16 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 41.7 | 40.4 | 62.3 |
| ext cjk build | 86.3 | 92.6 (load) | 64.8 (1.41, superset) |
| ext cjkpure build | 67.5 | 74.5 (load) | 50.6 (1.46, superset) |
| ext trigram / porter | 229.3/64.0 | **217.5/62.7** | 260.0/83.1 |
| ext caps | 47.5 | 49.5 | 57.0 |
| ext large_vocab/long_doc/rare | 74.8/44.9/48.1 | 76.6/46.5/**47.6** | 99.7/48.9/58.0 |
| reload hello / fold est | 0.33/5.74 | 0.33/**5.68** | 0.3 open+point |
| update steady2 | 8.2 | 10.1 (noise vals 8.3-14.6) | 2.5 in-proc |
| delete+restore | 28.7 | **23.9** | 1.8 in-proc |
| concurrent 8x50 kv ack | 20.3 | 20.9 | 84 |
| seal+unseal 3.65MB | 60.4 | 60.4 | n/a |
| Pss fts/search/idle3s | 17.3/18.3/4.5MiB | 17.3/18.4/4.7MiB | OCaml ~4MiB+helper |
| compile full one-shot | 4.29-4.39s | 4.30-4.61s (3 runs, load) | OCaml 87.1s |
| product size | 4,833,840B | 4,866,768B static-pie | OCaml duck+reader ~11MB |

What landed: cjk compact scan record
(2-u64 fast non-porter records, sink
rec_stride 2/4, encode directory stride
6->4, flush overflow-check equivalent
simplification, add_doc reserve gate;
shard paired cjkpure CPU geomean 0.990,
sidecar payload identical, audit same
batch). Serve seq constants (narrow-mask
statx identity replacing two metadata()
calls, conn-local fields stash, hot-op
early dispatch, length dispatch; ack-
after-fsync unchanged, rollback
OPENCODE_DUCK_SEQ_FAST=off; shard large-
shape update daemon CPU paired 0.953).
Reload fold strict-work fast decode ring
for grouped no-spans shape (rollback
DUCK_RATTLE_FOLD_FASTDECODE=off; shard
paired fold CPU ~1.5%, four mechanisms
priced and refused with evidence).
Long idle priced closed: daemon/reader/
twin Pss flat to 130s, batch-15 isolation
holds, no application-layer mitigation
ships (bounded re-release and poll
backoff falsified; disconnect-race loser
+1.94MiB PD bound and twin constant
2MiB AHP remain std-lever items; comment-
only shard). Compile bodies threads
(nproc+1)/2 -> (nproc+3)/4 (th1 here;
shard full-build CPU paired median ~0.94,
frozen-snapshot product bytes identical).
Point-read wired into production
store/backend callers (exists_composite
first caller, known-schema composite
point read, dedicated rollback
OPENCODE_DUCK_CLIENT_POINT_READ=off;
four-arm frame differential identical,
point latency IPC-bound paired
0.989-0.998, no headline; main/cli
adapter recipe recorded). Engine/domain
quadratic removal: index-cache hash
grouping + binary probe (keyed update/
delete x50 at 20k distinct: ~172700/
109471ms -> 11.8/13.9ms shard paired),
hits-only p15_put, borrowed kv/domain
scans (get/list paired 0.003-0.15;
rollback DUCK_RATTLE_S7_FAST=off).
Seal wide GCM (VAES+VPCLMULQDQ 256B
groups, dispatch fully feature/OS gated,
fallback 128-bit NI then portable;
shard CPU sum paired 0.962-0.964,
envelope bytes unchanged, audit same
batch) + bench --seal-profile/--seal-ab.

Still behind, not softened: cjk/cjkpure
build ~1.4x sqlite this run (superset
volume; coordinator run under load,
shard paired CPU ~0.99); seq update/
delete vs sqlite in-process (IPC +
ack-fsync design cost; batch forms
coalesced, engine quadratic removed);
reload fold ~5.7ms representation floor;
long-idle std-lever bounds above;
one-shot compile ~4.3s class structural.
No full-superiority claim. All 15 test
scripts + diff_harness (equal=121 gap=1)
+ e2e OCaml differential green
(coordinator run, tmpfs TMPDIR).

## Perf batch 17 (2027-01-03, 8 shards, RT+C)

Same synthetic 20k corpus, bench_perf.py
--extended warmup 2 + 5 median, tmpfs,
coordinator run loadavg ~1.3; sqlite
reference same run (cjk/cjkpure superset).

| item | batch16 | batch17 | sqlite ref |
|---|---:|---:|---:|
| FTS build default 20k | 40.4 | 43.0 (load) | 62.3 |
| ext cjk / cjkpure build | 92.6/74.5 | 93.6/72.3 | 63.0/49.8 (superset) |
| ext trigram / porter | 217.5/62.7 | 223.5/64.2 | 263.1/85.0 |
| ext caps | 49.5 | 49.0 | 56.3 |
| ext large_vocab/long_doc/rare | 76.6/46.5/47.6 | 75.1/47.1/55.5 | 94.2/49.2/56.2 |
| reload hello / fold est | 0.33/5.68 | 0.33/5.58 | 0.3 open+point |
| update steady2 / delete+restore | 10.1/23.9 | 10.0/32.8 (noise) | 2.5/1.8 in-proc |
| concurrent 8x50 kv ack | 20.9 | 23.1 (load) | 84 |
| seal+unseal 3.65MB | 60.4 | 59.8 | n/a |
| Pss fts/search/idle3s | 17.3/18.4/4.7MiB | 17.3/18.1/4.1MiB | OCaml ~4MiB+helper |
| compile full one-shot | 4.30-4.61s | 5.69s wall under load (shard paired CPU 0.956, frozen bytes identical) | OCaml 87.1s |
| product size | 4,866,768B | 4,935,888B static-pie | OCaml ~11MB |

What landed: cjk fused scan+sink C kernel
duck_c_scan_sink_column (no scan records,
sidecar payload identical, ASan/UBSan
differential + fuzz, rollback
OPENCODE_DUCK_FTS_CJK_CONST=off) + encode
single-position arm; kernel micro cjkpure
scan+sink 7.9->7.2ms, encode 4.5->3.8ms,
daemon paired CPU ~0.97-0.99 noise-swamped.
Seq ack constants (retained shells, fast
ack encode/write, client fast-bulk/ack;
daemon CPU paired 0.986, ack-after-fsync
unchanged, rollbacks SEQ_FAST/FAST_BULK/
FAST_CODEC off). Reload fold priced
refusal comment-only (copy/prefetch/group
read all >=1.0 paired; ~5.6ms floor).
Compile immintrin subset shadow + cc
nice10 (frozen product bytes identical,
paired CPU 0.956; clang skips, failure
auto-falls-back). Seal in-place owned
records + adaptive reader prefetch +
PBKDF2 schedule reuse (paired CPU
0.940/0.957, envelope unchanged, audit
same batch). FTS query packed lone
term/prefix fast path, phrase two-pointer,
required-leaf candidates, NEAR borrow
(paired CPU phrase 0.91 bm25 0.83 prefix
0.83 NEAR 0.80 rare 0.66 rowprefix 0.34;
bit-identical selftests). Client/store
batch+point direct read wiring (frame
differential identical, ratios 0.85-0.92
get_many, 0.30-0.61 row_list). Write-path
periodic release_kept every 128 acked
groups (delete/restore/conc Pss -6 to
-7.3MiB paired, fts/search hot Pss
unchanged, rollback
OPENCODE_DUCK_WRITE_RELEASE_EVERY=off)
+ bench --mem-profile.

Still behind, not softened: cjk/cjkpure
build ~1.45-1.47x sqlite this run
(superset volume); seq update/delete vs
sqlite in-process (IPC + ack-fsync design
cost); reload fold ~5.6ms representation
floor; NEAR ~7.4ms daemon CPU; hot
search Pss ~18MiB; one-shot compile
structural. No full-superiority claim.
All 15 test scripts + diff_harness
(equal=121 gap=1) + e2e OCaml
differential green (coordinator run,
tmpfs TMPDIR).
