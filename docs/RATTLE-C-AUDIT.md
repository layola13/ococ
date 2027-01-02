# Rattle C hot-kernel audit (batch 12, lion order)

Scope: every kernel in `rattle/c/` at duck-rattle
HEAD `b3b9cca` plus the batch-12 in-flight changes
(MD5 blocks + register-resident SHA-NI PBKDF2 in
`duck_hot.c`). Read-only audit plus synthetic
probes (ASan/UBSan, `/tmp`); true holes fixed
inside `rattle/c/` only, no `src/*.rt` touched,
nothing committed or pushed. Per kernel below:
bounds, rollback, exception/refusal paths, key
material lifecycle and zeroization, dual-path
(NI/portable) equivalence, probe readings,
remaining bounds.

Method: one probe program (appendix, pinned for
replay) built three ways -- gcc ASan+UBSan
(`-fno-sanitize-recover=all`), the same with
`-DDUCK_FORCE_PORTABLE`, and clang `-O2` plain --
plus a non-sanitizer stack-residue build and
python oracles (`hashlib.pbkdf2_hmac`/`md5`,
`zlib.compress` level 1, FNV of expected raw
bytes). NI vs portable probe output is
byte-identical (908 lines); gcc-ASan vs clang
output is byte-identical after sequencing three
probe-side unspecified-evaluation-order /
uninitialized-buffer artifacts (not kernel
defects; the inflate mutation accept count
differing by compiler was the probe's
`in[rnd8() % n] = rnd8()` order, sequenced and
re-verified). Before/after-fix probe output is
identical except the intended refusal changes.
Full product `./build.sh` still links a
static-pie binary (4,635,088B) with the fixes.
`-Wall -Wextra` is clean for gcc and clang, NI
and portable (one pre-existing
`DUCK_FORCE_PORTABLE` unused-function warning
from batch 12 S7 fixed along the way).
Undefined symbols per kernel object stay within
`memcpy`/`memset`/`memmove`/`__stack_chk_fail`:
no malloc, no libm, no IO, as the README rules
require. No kernel keeps mutable static state
except the CPU-feature cache (atomic, racing
probes store the same value); all are reentrant
on caller-owned buffers, so parallel seal/FTS
workers may call concurrently.

Rollback, shared shape: `DUCK_RATTLE_C=0` (or
`off`/`false`/`no`, case-insensitive; any other
value, including empty, enables) is read on the
Rattle side per call (`sealed_pbkdf2`, deflate,
inflate, scan, sink, fold) or snapshotted at
context init (GCM ctx, MD5 ctx); fold also
honours `DUCK_RATTLE_FOLD_C`. Every kernel
refusal (nonzero return) falls back to the
pure-Rattle body in the same binary, which
re-decides; that is what makes C-side refusal
the safe direction everywhere below, and it is
why several fixes are "refuse shapes the caller
never passes" rather than new semantics.
`DUCK_FORCE_PORTABLE` is test-only, never set
by `build.sh`, and now forces both SHA-256 and
AES-GCM portable paths.

## True holes found and fixed

1. **Key material never wiped** (`duck_hot.c`).
   PBKDF2 `k`/`pad`/midstates/`u`/`acc`, GCM
   round keys, `H`, mask, GHASH table, keystream
   blocks all lived in stack buffers returned
   unwiped. Residue probe (call, return, scan
   16KiB of reused stack): the 34-byte synthetic
   material was found once on both NI and
   portable paths before, zero times after.
   All named key-material buffers are now wiped
   with volatile stores on every exit, including
   GCM tag-mismatch. Registers, xmm state and
   compiler spill slots outside the named
   buffers cannot be wiped from C; that is the
   recorded bound (see crypto section).
2. **SHA-NI dispatch under-checked.** It tested
   only CPUID leaf 7 EBX bit 29, but the SHA-NI
   code also emits SSSE3 (`pshufb`) and SSE4.1
   (`pblendw`) xmm instructions and needs OS XMM
   state. The AES path checked all of that; the
   SHA path did not. A hypervisor masking SSSE3
   while exposing SHA would fault instead of
   falling back. Both paths now require leaf-1
   SSSE3+SSE4.1+OSXSAVE and XCR0 bit 1.
3. **GCM counter wrap unbounded.** The 32-bit
   CTR suffix starts at 2; a single call over
   `0xfffffffe` blocks (~64GiB) would wrap
   through the J0/mask block and reuse
   keystream. Now refused (`-1`); envelope
   records are chunk-bounded (256KiB) far below,
   and caller chunking remains the end-to-end
   bound because refusal falls back to pure.
   Encrypt tag buffer overlapping in/out is
   also refused (tag is written after GHASH
   over `out`); decrypt reads the tag fully
   before writing, so overlap stays safe there.
   PBKDF2 material/salt lengths over 2^61
   (u64 bit-length wrap shape) refuse.
4. **Inflate empty-fixed-block CPU
   amplification.** Fixed-Huffman tables were
   rebuilt (memset+fill, ~9.5KiB) per block: a
   250,008-byte stream of 200,000 empty fixed
   blocks took 1.379s vs zlib's ~3ms. Tables
   are now built once per call and reused
   across fixed blocks (stack-resident, no
   static state): same stream 0.002s, output
   and acceptance unchanged. Input here is
   post-GCM-authentication plaintext, so this
   was a self-DoS / authenticated-corruption
   shape, not a pre-auth one; fixed anyway.
   In/out overlap, previously a documented
   must-not, now refuses.
5. **Deflate indeterminate read.** The caller
   passes uninitialized scratch capacity; the
   window slide read and transformed every
   `prev` slot including never-inserted ones.
   Transformed values were never observed via
   the chain (probe: output byte-identical to
   libz level 1 with `0xa5`-poisoned scratch),
   but the read itself is the defect. `prev`
   is now memset with `head`; bytes unchanged.
   Stored-block `memcpy` of length 0 from a
   possibly-NULL `in`, and two
   `out_pos + n` overflow shapes, hardened.
6. **Scan segment overflow.** `cjk_seg_in` near
   `INT64_MAX` signed-overflowed in emit
   (UBSan-confirmed). Now refuses to pure.
   Header also claimed "no overlong" UTF-8;
   in fact both C scan and pure
   `tok_utf8_decode` accept overlong forms
   whose codepoint lands in a CJK range
   (probe: 4-byte overlong U+4E2D tokenizes as
   one unigram on the C path, matching pure).
   Equivalence held; the comment now says so.
7. **Sink UB and NULL crashes.**
   `memo_slots == 1` (or `l1_slots == 1`) made
   `memo_at` shift by 64 (UBSan-confirmed);
   NULL buffers crashed in sink/flush/encode
   instead of refusing; encode term-length
   overflow could wrap the bound check into a
   `memcpy` overrun shape; flush trusted
   `entries_off` against `slot_stride` and a
   NULL entries pointer with `len < cap`.
   All now refuse (`-3`/`-1`) before touching
   state, with `rec_count`/position u32-wrap
   shapes refused in phase A.
8. **Fold had no validation at all.** NULL
   data/out pointers crashed; chunk arithmetic
   overflow shapes unguarded. Now `-1` to the
   pure pass.

Not holes, verified and left alone: inflate
accepts trailing garbage before the adler and
CINFO > 7 headers, and scan accepts overlong
UTF-8 -- the pure bodies accept exactly the
same shapes (read in `sealed.rt` /
`tokenizer.rt`), so C acceptance stays a
subset of pure and error classification is
unchanged. Tightening C alone would only add
fallback traffic; tightening semantics is a
pure-body decision for the coordinator.

## duck_hot.c -- PBKDF2 / AES-GCM / MD5

Bounds. PBKDF2: dkLen fixed 32, `iters == 0`
refuses, NULL-with-nonzero-length refuses,
lengths over 2^61 refuse; iteration count is
format-fixed 120,000 and header-capped at
2,000,000 upstream, so pre-auth CPU is bounded
by the header parse, not this kernel. Salt
streaming handles every residue class (probe
salt lengths 0..200 across the 52/56/64/120
boundaries, material 0..200 across the
hash-the-key threshold at 64). GCM: key 32 /
nonce 12 / tag 16 fixed by shape, len bounded
by the counter rule above, GHASH length block
is `len * 8` in u64 (no wrap under the bound).
MD5: whole 64-byte blocks only, non-multiple
length refuses with state untouched (probe:
state words unchanged on every refusal shape).

Rollback / refusal. Any nonzero return falls
back to pure; GCM decrypt returns 1 on tag
mismatch with `out` untouched (probe: sentinel
buffer verified byte-for-byte, tampered tag,
ciphertext and nonce shapes, lengths 0..65537)
and the pure body re-decides, costing one
extra pure GHASH on a file refused either way.
In-place (`in == out`) encrypt/decrypt is
supported and probed; partial overlap is not
claimed. PBKDF2 `out` aliasing material is
safe (material is copied to `k` before any
output write; probed).

Key lifecycle. The raw key lives in the Rattle
GCM context (caller lifecycle, out of scope);
the C side expands round keys per call into
stack buffers and now wipes them, plus `H`,
the reflected `H`, mask, J0, keystream and
counter buffers, the portable GHASH table
(H-derived multiples, 8KiB stack) and GHASH
partial/length blocks, on success and on
tag-mismatch. PBKDF2 wipes `k`, both pads,
both midstates, `u`, `acc`, the hashed-key
buffer, and every tail/`ih`/`h` copy, on both
the SHA-NI register loop exit and the portable
exit; `compress_portable` wipes its message
schedule. Remaining bound: values held only in
registers/xmm (SHA-NI midstates and accumulator
in the batch-12 register loop, NI round keys
between spills, GHASH accumulator) and any
compiler spill slots outside the named buffers
are not reachable from C. The residue probe
found nothing after the fix on either path,
but that is a stack-scan result, not a proof
about registers. MD5 state is the digest
output and its message words are plaintext;
no wipe, by design. Portable AES is T-table
and portable GHASH is table/bitwise with
data-dependent lookups, as in the pure body:
no constant-time claim beyond the NI path
(tag compare itself is fold-all-bytes on both
paths, no early exit).

Dual-path equivalence. Probe: 560 PBKDF2 cases
byte-identical NI vs portable and vs
`hashlib.pbkdf2_hmac`; GCM lengths
0,1,15,16,17,31,32,47,48,63,64,65,80,127,128,
255,256,511,512,513,640,1024,4097,65537
(crossing the 64-byte GHASH-table threshold,
the 4-block CTR/GHASH interleave and the
512-byte 8-block GHASH aggregation) identical
ct/tag both paths, zero-key vectors match the
known AES-256-GCM values; MD5 block state
words identical and full-digest shape matches
`hashlib.md5`. The batch-12 register-resident
PBKDF2 loop and MD5 kernel are covered by the
same cases (iters 1..100, MD5 0..64000 bytes).
Stack: PBKDF2 frame 736B, portable GHASH
8,336B (the table), GCM portable 464B / NI
368B at `-O2 -fstack-usage`.

Remaining bounds: register/spill key residue
above; portable-path timing; GCM length bound
is kernel-level only (pure fallback + caller
chunking is the end-to-end story); CPUID cache
is process-global and never re-probed (a
migration to a lesser CPU mid-process is out
of model, same as before).

Batch 13 S6 update (seal守成, same kernel
file): the SHA-NI PBKDF2 compression is now
`always_inline` with a struct return instead
of an out-of-line call per compression with
digest words round-tripping through stack
slots, the fixed tail rounds take message+K
pre-added once, and each schedule vector is
computed into a fresh variable right after
the rounds that last read its inputs so
msg1/msg2 latency overlaps the rnds2 chain.
No semantic change: same compressions, same
order, derived key byte-identical (probe vs
`hashlib.pbkdf2_hmac` at iters 1..100000,
refusal shapes unchanged), paired CPU ratio
~0.91 against the batch-12 loop. Audit
re-check for the new shape: the schedule
vectors w0..w11 are message-derived key
material held in registers and any compiler
spill slots -- the same recorded bound as the
batch-12 register loop, no new named stack
buffer, nothing new to wipe; the stack-residue
probe still finds the synthetic material zero
times on NI and portable paths. ASan+UBSan
probe (PBKDF2 material/salt length grid, GCM
lengths 0..70000 incl. tag-mismatch
out-untouched, MD5 blocks + refusal) is clean
and NI vs `DUCK_FORCE_PORTABLE` output is
byte-identical. Rollback unchanged:
`DUCK_RATTLE_C=0` selects the pure body; the
kernel's refusal contract is untouched. The
seal-side derive overlap in `sealed.rt` (same
batch, not a C kernel) spawns the PBKDF2 on a
thread while the main thread reads/queues/
MD5s plaintext; the factor material Vec moves
to that thread and drops there, the derived
key returns by value -- same material/key
lifecycle as the sequential derive, no extra
copy retained. `DUCK_RATTLE_SEAL_OVERLAP=0`
restores the sequential shape.

## duck_inflate.c -- zlib inflate

Bounds. Output is exact-length: every write
path (literal, match copy, stored memcpy)
checks `produced` against `out_cap` before
writing, so a decompression bomb refuses at
the cap instead of allocating; the caller only
routes `orig_len <= 256MiB` here and preallocates
exactly that. Match distance must be within
produced output; length/distance symbol and
extra-bit ranges, oversubscribed tables,
repeat overshoot, stored LEN/NLEN, FDICT and
header check bits all refuse. Each block
consumes input bits (minimum 10 bits for an
empty fixed block, stored header 4 bytes), so
block count is O(in_len); match copying is
O(out_cap). Huffman symbol indices in the
puff walk are bounded by the counts array
(offset < sum of counts up to that length,
verified by construction, ASan-clean over
40,000 seeded mutations).

Refusal / classification. Acceptance is a
subset of the pure body: incomplete codes,
empty distance table, single-code shapes and
other gaps refuse at decode and pure
re-decides. Probe: 66 corpus streams (level
1/9/0, fixed, Huffman-only, RLE strategies x
11 raw shapes incl. empty, 1MiB zeros, 64KiB
random, window-slide) all succeed with
FNV-identical output; cap-1 and cap+1 refuse
on every nonempty case. 40,000 seeded
mutations (bit flips / truncations / byte
sets of a dynamic and a stored stream): 118
accepted, every one with output byte-identical
to the original (final-block padding-bit
shapes), 39,882 refused, no sanitizer finding.
Trailing garbage and CINFO>7 accept, FDICT
refuses -- all matching pure, see above.

Key material: none (plaintext decompression);
no wipe. Stack is the cost: 24,304B frame
(five Huffman structs incl. the fixed-table
cache) at `-O2`; parallel unseal workers each
carry that. No static state.

Remaining bounds: dynamic-block table rebuild
still costs three table memsets per block
(measured 0.128s for 50,000 crafted empty
dynamic blocks / 587,508 bytes; zlib rejects
that shape outright, C and pure accept it --
authenticated-chunk self-DoS shape only, left
as a bound rather than a generation-stamp
table redesign). Trailing-garbage/CINFO
leniency is inherited from pure.

## duck_deflate.c -- zlib deflate level 1

Bounds. Output writes are all guarded
(`put_byte`/`put_bits`/stored memcpy set an
error flag instead of overrunning; tiny caps
0, 1 and exact-minus-1 refuse on every corpus
shape, ASan-clean). Scratch size is refused
below `DUCK_DEFLATE_SCRATCH_U32`; the layout
static-asserts against the advertised size.
Match search reads stay inside the window
invariant (`strstart + lookahead <= 65536`,
8-byte compare explicitly bounded by `in_len`
on both sides); chain length is capped at 4,
so CPU is O(in_len) with a small constant even
on adversarial input, and an undersized
`out_cap` still costs a full compression pass
before refusing (caller passes
`n + n/2 + 4096`, so this is a bound note, not
a path taken). Heap/tree arrays are
HEAP_SIZE-bounded by construction
(elems <= 286, internal nodes <= 570).

Equivalence. Byte-identical to libz
`compress2` level 1 on all 11 corpus shapes
(empty through 1MiB zeros, random, runs,
window-slide), with scratch poisoned
`0xa5` before every call -- which is also the
evidence that the `prev` memset fix changes
no output byte. Rollback `DUCK_RATTLE_C=0`;
any refusal falls back to pure.

Key material: none, but scratch holds
plaintext-derived literals/distances/hash
chains in caller-owned memory, fresh per call
and dropped after; the kernel does not wipe
the 213KiB scratch (cost on every record).
That lifecycle is the caller's; recorded here
as the bound. Same shape as the pure body's
buffers.

## duck_scan.c -- fused u61 column scan

Bounds. `text_len <= 0xffffffff` (record
fields are u32), record/arena writes are
capacity-checked with needed counts reported
and counting run to completion
(`REC_CAP`/`ARENA_CAP`); sufficient capacities
are `text_len + 1` records / `text_len` arena
bytes and the caller pre-sizes to them.
Segment accumulator overflow now refuses.
Bail shapes (2-byte sequences, non-CJK,
invalid/truncated/greedy-continuation UTF-8)
return `BAIL` with outputs unwritten; partial
records may stand in the buffers and the
caller discards the whole column -- never a
partial result semantically. 20,000 seeded
random-byte columns: 561 accepted, 19,439
bailed, 0 other, ASan-clean, count/arena
within caps on every accept.

Equivalence. ASCII words (folded copies in
arena), Han runs with interleaved
unigram/bigram order, kana/radical separator
gaps, CJK ext-B, carried segment accounting
and small-cap reporting all pinned in the
probe dump, identical across builds. Overlong
leniency matches pure (above). No key
material; token bytes are column plaintext in
caller buffers. Rollback `DUCK_RATTLE_C=0`
(scan also has the batch-12 pure-ASCII arm
ahead of it on the Rattle side; refusal from
either reaches the pure body).

Remaining bound: classification tables are
hand-coded ranges verified against
`tokenizer.rt` at batch 9; if the pure tables
move, this kernel must move with them -- the
probe pins current shapes only.

## duck_sink.c -- FTS sink / flush / encode

Bounds. Phase A refuses long-token (>8 byte)
columns before touching any state (probe:
memo FNV unchanged), reports capacity without
committing the overflowing term, and the
caller pre-sizes touched/spill/misses to
`rec_count` and clears memo/L1/stamp on any
non-REFUSE error, so a mid-column CAP/STATE
cannot leave tentative entries trusted by the
next column (verified in `fts.rt` call site).
Stamp sequence wrap is handled caller-side
(reset at `u32::MAX`). Phase B appends only
within each entries Vec's capacity, marks done
only once appended, reports growth/Many terms
as pending; refusal mid-flush leaves earlier
appends standing and the caller drops the
rest rather than double-appending (documented
at the call site). Encode refuses
non-monotonic dids, negative/huge position
deltas and malformed tags; a short output
reports a grown capacity and writes nothing
the caller keeps. Layout-reading kernels
(flush/encode) depend on the caller's
per-process layout self-check; the audit
added stride/NULL/overflow guards but the
Posting/Vec layout itself remains
toolchain-shaped by design.

Probe: two-column hit/miss/spill sequence
(first column 5 misses, second 0 misses via
memo+L1+stamp, spill list past four positions),
long-token refusal, small-cap, flush
pending reasons 1 (full) and 2 (Many) with
posting bytes pinned, encode bytes pinned
for inline + Many postings, cap/non-monotonic/
negative-delta/bad-tag/empty shapes. No key
material. Rollback `DUCK_RATTLE_C=0` plus the
layout self-check disabling both kernels.

Remaining bounds: memo/L1/stamp are persistent
caller scratch holding term keys (pack8 of
token bytes) across columns -- index data, not
key material, lifecycle is the index's. Phase
A count field is u32 per term; a column with
over 2^32 occurrences of one term is refused
by the new `rec_count` bound before it can
wrap.

## duck_fold.c -- lane64 dual verify

Bounds. Read-only over `data`/`stored`;
chunk starts are frame-lane aligned by the
multiple-of-32 rule, anything else refuses.
A chunk mismatch does not stop the pass (the
caller reports the frame checksum first) and
the frame hash always completes. Probe:
lengths 0..65537 x chunk 0/32/64/1024, stored
match/mismatch/short, hashes pinned in the
dump and chunk verdicts cross-checked against
per-chunk single-mode hashes. No key material
(frame bytes are the caller's buffer). Rollback
`DUCK_RATTLE_C=0` or `DUCK_RATTLE_FOLD_C=off`.
Remaining bound: lane64 is a checksum, not a
MAC; integrity against tampering rests on the
sealed envelope, as before.

## Probe readings summary

- PBKDF2 560/560 vs hashlib, NI == portable.
- GCM 24 lengths round-trip + tamper-refuse +
  in-place, NI == portable, zero vectors ok.
- MD5 blocks 0..64000B + full digest vs hashlib.
- Inflate 66/66 corpus, cap discipline,
  40,000 mutations 118 accept-same / 39,882
  refuse, no sanitizer findings.
- Deflate 11/11 byte-identical to libz level 1,
  poisoned scratch, tiny-cap refusals.
- Scan shapes + 20,000 fuzz columns, sink
  hit/miss/spill/flush/encode pinned bytes,
  fold 52 length/chunk lines.
- Crash modes (sink slots=1, fold/sink/encode/
  flush NULL): all crashed or UBSan-failed
  before, all refuse cleanly after.
- Residue: material found 1x before, 0x after,
  both paths. Inflate amplification:
  1.379s -> 0.002s (fixed), dynamic bound
  0.128s / 587,508B recorded.
- Product build links static-pie, `--help`
  smoke ok. A concurrent batch-12 S1 sink
  change (memo spread/shift precompute) landed
  during the audit; probe output re-verified
  byte-identical on the merged tree. Not run: the 15 test scripts /
  diff harness / e2e differential (coordinator
  acceptance; other shards' `src/*.rt` in
  flight), MSan/valgrind (runtime not installed
  on this box; the deflate indeterminate read
  is established from the caller contract plus
  poisoned-scratch equivalence, not MSan).

## Batch 13 additions

- `duck_c_lane64_parts` (duck_sink.c, new):
  sidecar persist checksum, four-lane Lane64
  same recurrence/seeds/32B folding/tail/total
  mixing as the pure stream; caller uses it
  only at total >= 64KiB. Bounds: full
  validation before folding -- NULL directory
  (part_count > 0), NULL out_lane, NULL part
  with nonzero length, total-length u64
  overflow all refuse with `*out_lane`
  untouched; parts read-only, not retained,
  no malloc/IO/layout reads; memcpy loads so
  part pointers need no alignment. Refusal or
  `DUCK_RATTLE_C=0` falls back to the pure
  stream, value byte-identical; pure function,
  no state commit. No ISA dispatch (baseline
  x86-64); `-DDUCK_FORCE_PORTABLE` probe
  output byte-identical. ASan+UBSan probe:
  100000B random data in nine chunkings
  (1/7/31/32/33/64/1000/99991/100000) all
  equal and match the python oracle
  (92ff372a3de7021b); empty/zero-length/NULL+0
  equal the empty lane (a60157b1e8a1d1fc);
  unaligned part matches oracle; four refusal
  shapes rc=-1 with out holding its sentinel.
  No key material.
- duck_sink.c prefetch deletions (sink L1,
  flush Vec-head/posting-tail): constant-only,
  entry selection/posting order/sidecar bytes
  unchanged, spill/encode probe bytes pinned.
- duck_hot.c PBKDF2 SHA-NI kernel
  (always_inline compression, struct return,
  schedule vectors w0..w11): message-derived
  key material in registers/spill slots, same
  documented bound class as batch 12, no new
  named stack buffer to wipe; residue probe
  NI/portable 0 hits. ASan+UBSan probe
  (PBKDF2 material/salt length grid, GCM
  0..70000 incl. tag-mismatch out untouched,
  MD5 blocks + refusals) clean; NI vs
  `DUCK_FORCE_PORTABLE` byte-identical;
  PBKDF2 vs hashlib iters 1..100000 exact,
  refusal shapes unchanged. Derived key
  byte-identical (same compression, same
  order).

## Batch 14 additions

- duck_scan.c Han three-byte fast lane +
  bigram key derivation; duck_sink.c phase-A
  fused len check with refusal rollback of
  cache writes (miss/touched lists, L1 clear),
  L1 third word seq|ti<<32 with ti/slot/field
  validation before use (forged shapes refuse
  -3), flush four-u64 posting stores, encode
  roomy-output bounds elision, lane64 register
  lanes. Differential harness vs renamed
  originals: scan crafted + boundary codepoints
  + 3000 random fragments, sink/flush 30x120
  random columns incl. refusal columns (final
  postings hash equal), encode 200 random,
  lane64 300 random shardings, fails 0.
  ASan+UBSan (-fno-sanitize-recover=all)
  audit + micro clean. DUCK_RATTLE_C=0 sidecar
  payload byte-identical (checksum/trust header
  aside, same as A/A). No key material.
- duck_hot.c expanded-context GCM kernel
  (ctx_init/_encrypt_ctx/_decrypt_ctx):
  caller-owned 8456B state (path tag, expanded
  round keys, hr, NI GHASH powers / portable
  8KiB table). Shared gcm_validate (CTR wrap,
  tag overlap refuse); unknown path tag or NI
  state on non-NI CPU refuses -1 to pure body.
  ASan+UBSan probe NI+portable clean (lengths
  0..65537 equivalence, in-place decrypt,
  tag-mismatch out untouched, null/short state,
  bad tag, len wrap, tag overlap refuse, four
  threads sharing one state == sequential);
  -Wall -Wextra zero warnings both paths;
  undefined symbols still memcpy/__stack_chk_fail.
  Key lifecycle: state block is key material,
  same class as the Rattle ctx raw key/rk/h it
  replaces per-record re-expansion of (caller
  owned, dropped with ctx, not wiped -- same
  documented bound, no new category); stack
  temporaries still volatile-wiped, one-shot
  wipe behavior unchanged, register/spill bound
  unchanged. Envelope bytes identical four
  modes, DUCK_RATTLE_C=0 / GCM_CTX=0 arms equal.
- duck_fold.c stored-hash single load
  (bswap64(load64) replacing 8-byte shift loop):
  chunk_ok already proves stored_len==chunks*8
  and ci<chunks; memcpy load, no alignment
  assumption; value identical to shift loop.
  Corrupt-trailer differential base==final error
  text; rollback DUCK_RATTLE_FOLD_C=off /
  DUCK_RATTLE_C=0 unchanged.

## Appendix: probe sources (pinned for replay)

Build and run (synthetic data only, outputs to
real files):

```
python3 corpus.py gen
cc -O1 -g -fsanitize=address,undefined \
  -fno-sanitize-recover=all -I rattle/c \
  probe.c rattle/c/duck_*.c -o probe_ni
cc -O1 -g -DDUCK_FORCE_PORTABLE \
  -fsanitize=address,undefined \
  -fno-sanitize-recover=all -I rattle/c \
  probe.c rattle/c/duck_*.c -o probe_port
./probe_ni main corpus > ni.txt
./probe_port main corpus > port.txt
diff ni.txt port.txt
python3 corpus.py check ni.txt
./probe_ni crash-sink-slots1   # and the other
                               # crash-* modes
cc -O2 -I rattle/c probe.c rattle/c/duck_*.c \
  -o probe_plain && ./probe_plain residue
```

### probe.c

```c
/* Batch12 C-kernel audit probe (synthetic only).
 * Modes: main | residue | crash-<name>
 * Output is deterministic text for NI/portable diff
 * and python-oracle checks. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "duck_hot.h"
#include "duck_inflate.h"
#include "duck_deflate.h"
#include "duck_scan.h"
#include "duck_sink.h"
#include "duck_fold.h"

static uint64_t rng_state = 0x123456789abcdefULL;
static uint8_t rnd8(void) {
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 7;
    rng_state ^= rng_state << 17;
    return (uint8_t)(rng_state >> 32);
}
static void fill_rnd(uint8_t *p, size_t n) {
    size_t i; for (i = 0; i < n; i++) p[i] = rnd8();
}
static uint64_t fnv(const uint8_t *p, size_t n) {
    uint64_t h = 1469598103934665603ULL; size_t i;
    for (i = 0; i < n; i++) { h ^= p[i]; h *= 1099511628211ULL; }
    return h;
}
static void hex(const uint8_t *p, size_t n) {
    size_t i; for (i = 0; i < n; i++) printf("%02x", p[i]);
}
static int fails = 0;
#define CHECK(cond, ...) do { if (!(cond)) { \
    printf("FAIL %s:%d ", __FILE__, __LINE__); \
    printf(__VA_ARGS__); printf("\n"); fails++; } } while (0)

/* ---------- PBKDF2 / MD5 / GCM ---------- */
static void probe_pbkdf2(void) {
    static const size_t mlens[] = {0,1,32,63,64,65,100,200};
    static const size_t slens[] = {0,1,16,51,52,55,56,63,64,65,119,120,128,200};
    static const uint32_t its[] = {1,2,3,17,100};
    uint8_t mat[256], salt[256], out[32];
    size_t a, b, c;
    for (a = 0; a < sizeof(mlens)/sizeof(*mlens); a++)
    for (b = 0; b < sizeof(slens)/sizeof(*slens); b++)
    for (c = 0; c < sizeof(its)/sizeof(*its); c++) {
        size_t i;
        for (i = 0; i < mlens[a]; i++) mat[i] = (uint8_t)(i * 7 + a);
        for (i = 0; i < slens[b]; i++) salt[i] = (uint8_t)(i * 13 + b);
        memset(out, 0xa5, 32);
        int rc = duck_c_pbkdf2_sha256(mat, mlens[a], salt, slens[b], its[c], out);
        printf("pbkdf2 m=%zu s=%zu it=%u rc=%d ", mlens[a], slens[b], its[c], rc);
        hex(out, 32); printf("\n");
    }
    /* invalid args: out must stay sentinel */
    memset(out, 0xa5, 32);
    printf("pbkdf2-invalid it0=%d nullmat=%d nullsalt=%d nullout=%d out0=%02x\n",
        duck_c_pbkdf2_sha256(mat, 1, salt, 1, 0, out),
        duck_c_pbkdf2_sha256(NULL, 1, salt, 1, 1, out),
        duck_c_pbkdf2_sha256(mat, 1, NULL, 1, 1, out),
        duck_c_pbkdf2_sha256(mat, 1, salt, 1, 1, NULL), out[0]);
    printf("pbkdf2-null0 rc=%d ", duck_c_pbkdf2_sha256(NULL,0,NULL,0,2,out));
    hex(out, 32); printf("\n");
    /* out aliasing material/salt */
    memcpy(mat, "password-material-0123456789abcdef", 34);
    memcpy(salt, "salt0123456789ab", 16);
    uint8_t ref[32];
    duck_c_pbkdf2_sha256(mat, 34, salt, 16, 50, ref);
    duck_c_pbkdf2_sha256(mat, 34, salt, 16, 50, mat);
    printf("pbkdf2-alias-material eq=%d\n", memcmp(mat, ref, 32) == 0);
}

static void probe_md5(void) {
    static const size_t lens[] = {0,64,128,640,64000};
    size_t t, i;
    for (t = 0; t < sizeof(lens)/sizeof(*lens); t++) {
        size_t n = lens[t];
        uint8_t *data = malloc(n ? n : 1);
        for (i = 0; i < n; i++) data[i] = (uint8_t)(i * 31 + (i >> 3));
        uint32_t st[4] = {0x67452301u,0xefcdab89u,0x98badcfeu,0x10325476u};
        int rc = duck_c_md5_blocks(st, data, n);
        printf("md5blocks n=%zu rc=%d %08x %08x %08x %08x\n", n, rc, st[0],st[1],st[2],st[3]);
        free(data);
    }
    /* full MD5 via kernel blocks + probe padding, python oracle */
    {
        const char *msg = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";
        uint8_t block[128]; size_t n = strlen(msg);
        memset(block, 0, sizeof(block)); memcpy(block, msg, n);
        block[n] = 0x80;
        uint64_t bits = n * 8;
        for (i = 0; i < 8; i++) block[120+i] = (uint8_t)(bits >> (8*i));
        uint32_t st[4] = {0x67452301u,0xefcdab89u,0x98badcfeu,0x10325476u};
        duck_c_md5_blocks(st, block, 128);
        printf("md5full ");
        for (i = 0; i < 4; i++) { uint8_t b[4]; memcpy(b,&st[i],4); hex(b,4); }
        printf("\n");
    }
    uint32_t st[4] = {1,2,3,4};
    printf("md5-invalid len63=%d nulldata=%d nullstate=%d st=%u,%u,%u,%u null0=%d\n",
        duck_c_md5_blocks(st, (const uint8_t*)"x", 63),
        duck_c_md5_blocks(st, NULL, 64),
        duck_c_md5_blocks(NULL, (const uint8_t*)"x", 64),
        st[0],st[1],st[2],st[3],
        duck_c_md5_blocks(st, NULL, 0));
}

static void probe_gcm(void) {
    static const size_t lens[] = {0,1,15,16,17,31,32,47,48,63,64,65,80,127,128,255,256,511,512,513,640,1024,4097,65537};
    uint8_t key[32], nonce[12];
    size_t t;
    rng_state = 0xabcdef1234567ULL;
    fill_rnd(key, 32); fill_rnd(nonce, 12);
    for (t = 0; t < sizeof(lens)/sizeof(*lens); t++) {
        size_t n = lens[t];
        uint8_t *plain = malloc(n?n:1), *ct = malloc(n?n:1), *back = malloc(n?n:1);
        uint8_t tag[16];
        fill_rnd(plain, n);
        int rc = duck_c_aes256_gcm_encrypt(key, nonce, plain, n, ct, tag);
        printf("gcm n=%zu rc=%d ctfnv=%016llx tag=", n, rc,
               (unsigned long long)fnv(ct, n));
        hex(tag, 16); printf("\n");
        memset(back, 0xa5, n?n:1);
        int drc = duck_c_aes256_gcm_decrypt(key, nonce, ct, n, tag, back);
        CHECK(drc == 0 && memcmp(back, plain, n) == 0, "gcm roundtrip n=%zu", n);
        /* tamper tag / ct / nonce: rc=1, out untouched */
        uint8_t badtag[16]; memcpy(badtag, tag, 16); badtag[15] ^= 1;
        memset(back, 0xa5, n?n:1);
        int trc = duck_c_aes256_gcm_decrypt(key, nonce, ct, n, badtag, back);
        int untouched = 1; size_t i;
        for (i = 0; i < n; i++) if (back[i] != 0xa5) untouched = 0;
        CHECK(trc == 1 && untouched, "gcm badtag n=%zu rc=%d untouched=%d", n, trc, untouched);
        if (n > 0) {
            ct[0] ^= 1; memset(back, 0xa5, n);
            trc = duck_c_aes256_gcm_decrypt(key, nonce, ct, n, tag, back);
            CHECK(trc == 1, "gcm badct n=%zu rc=%d", n, trc);
            ct[0] ^= 1;
        }
        /* in-place encrypt+decrypt */
        uint8_t *buf = malloc(n?n:1); memcpy(buf, plain, n);
        uint8_t tag2[16];
        duck_c_aes256_gcm_encrypt(key, nonce, buf, n, buf, tag2);
        CHECK(memcmp(tag2, tag, 16) == 0, "gcm inplace tag n=%zu", n);
        int irc = duck_c_aes256_gcm_decrypt(key, nonce, buf, n, tag2, buf);
        CHECK(irc == 0 && memcmp(buf, plain, n) == 0, "gcm inplace rt n=%zu", n);
        free(plain); free(ct); free(back); free(buf);
    }
    /* NIST-style zero vector: key=0 nonce=0 plain=0*16 */
    {
        uint8_t k[32] = {0}, nn[12] = {0}, p[16] = {0}, c[16], tg[16];
        duck_c_aes256_gcm_encrypt(k, nn, p, 16, c, tg);
        printf("gcm-zero ct="); hex(c,16); printf(" tag="); hex(tg,16); printf("\n");
        duck_c_aes256_gcm_encrypt(k, nn, p, 0, c, tg);
        printf("gcm-zero-empty tag="); hex(tg,16); printf("\n");
    }
    uint8_t buf[16], tg[16];
    { int e0 = duck_c_aes256_gcm_encrypt(key, nonce, NULL, 0, NULL, tg);
      int d0 = duck_c_aes256_gcm_decrypt(key, nonce, NULL, 0, tg, NULL);
      printf("gcm-invalid nullkey=%d nullnonce=%d nulltag=%d nullin=%d nullout=%d null0=%d/%d\n",
        duck_c_aes256_gcm_encrypt(NULL, nonce, buf, 1, buf, tg),
        duck_c_aes256_gcm_encrypt(key, NULL, buf, 1, buf, tg),
        duck_c_aes256_gcm_encrypt(key, nonce, buf, 1, buf, NULL),
        duck_c_aes256_gcm_encrypt(key, nonce, NULL, 1, buf, tg),
        duck_c_aes256_gcm_encrypt(key, nonce, buf, 1, NULL, tg),
        e0, d0); }
}

/* ---------- inflate / deflate (corpus files) ---------- */
static uint8_t *readfile(const char *path, size_t *n) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); exit(2); }
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *p = malloc(sz ? sz : 1);
    if (sz && fread(p, 1, sz, f) != (size_t)sz) exit(2);
    fclose(f); *n = (size_t)sz; return p;
}

static void probe_inflate_corpus(const char *dir) {
    char path[512];
    snprintf(path, sizeof(path), "%s/manifest.txt", dir);
    FILE *mf = fopen(path, "r");
    if (!mf) { perror(path); exit(2); }
    char name[128]; long orig;
    while (fscanf(mf, "%127s %ld", name, &orig) == 2) {
        size_t in_len; snprintf(path, sizeof(path), "%s/%s.z", dir, name);
        uint8_t *in = readfile(path, &in_len);
        uint8_t *out = malloc(orig ? orig : 1);
        size_t out_len = 999;
        int rc = duck_c_zlib_inflate(in, in_len, out, (size_t)orig, &out_len);
        printf("inflate %s in=%zu orig=%ld rc=%d outlen=%zu fnv=%016llx\n",
               name, in_len, orig, rc, out_len,
               (unsigned long long)fnv(out, rc == 0 ? out_len : 0));
        /* exact-cap discipline: cap-1 and cap+1 refuse (orig>0) */
        if (orig > 0) {
            size_t ol2 = 999;
            int r1 = duck_c_zlib_inflate(in, in_len, out, (size_t)orig - 1, &ol2);
            uint8_t *big = malloc(orig + 1);
            int r2 = duck_c_zlib_inflate(in, in_len, big, (size_t)orig + 1, &ol2);
            printf("inflate-cap %s capminus=%d capplus=%d\n", name, r1, r2);
            free(big);
        }
        free(in); free(out);
    }
    fclose(mf);
}

static void probe_inflate_mutate(const char *dir) {
    /* seeded mutations of one dynamic + one stored stream */
    const char *names[2] = {"dyn_text", "stored_rand"};
    int accept = 0, refuse = 0, accept_same = 0, t;
    for (t = 0; t < 2; t++) {
        char path[512]; size_t in_len, orig_len;
        snprintf(path, sizeof(path), "%s/%s.z", dir, names[t]);
        uint8_t *orig_in = readfile(path, &in_len);
        snprintf(path, sizeof(path), "%s/%s.raw", dir, names[t]);
        uint8_t *raw = readfile(path, &orig_len);
        int iter;
        rng_state = 0x9999ULL + t;
        for (iter = 0; iter < 20000; iter++) {
            uint8_t *in = malloc(in_len);
            memcpy(in, orig_in, in_len);
            int mode = rnd8() % 3;
            size_t use_len = in_len;
            if (mode == 0) { /* bit flips */
                int flips = 1 + rnd8() % 4, k;
                for (k = 0; k < flips; k++) {
                    size_t at = rnd8() % in_len;
                    in[at] ^= (uint8_t)(1u << (rnd8() % 8));
                }
            } else if (mode == 1) { /* truncate */
                use_len = rnd8() % (in_len + 1);
            } else { /* byte set */
                size_t at = rnd8() % in_len;
                in[at] = rnd8();
            }
            uint8_t *out = malloc(orig_len ? orig_len : 1);
            size_t out_len = 0;
            int rc = duck_c_zlib_inflate(in, use_len, out, orig_len, &out_len);
            if (rc == 0) {
                accept++;
                if (memcmp(out, raw, orig_len) == 0) accept_same++;
                CHECK(out_len == orig_len, "mutate outlen");
            } else refuse++;
            free(in); free(out);
        }
        free(orig_in); free(raw);
    }
    printf("inflate-mutate accept=%d accept-same-output=%d refuse=%d\n", accept, accept_same, refuse);
    /* header/trailing classification */
    {
        size_t in_len, orig_len; char path[512];
        snprintf(path, sizeof(path), "%s/dyn_text.z", dir);
        uint8_t *in = readfile(path, &in_len);
        snprintf(path, sizeof(path), "%s/dyn_text.raw", dir);
        uint8_t *raw = readfile(path, &orig_len);
        uint8_t *out = malloc(orig_len);
        size_t ol;
        /* trailing garbage byte before adler */
        uint8_t *g = malloc(in_len + 1);
        memcpy(g, in, in_len - 4); g[in_len - 4] = 0x77;
        memcpy(g + in_len - 3, in + in_len - 4, 4);
        printf("inflate-trailing rc=%d\n",
               duck_c_zlib_inflate(g, in_len + 1, out, orig_len, &ol));
        /* CINFO>7 header with valid check bits: cmf=0x88 */
        memcpy(g, in, in_len);
        g[0] = 0x88;
        g[1] = (uint8_t)((31 - ((0x88 << 8) % 31)) % 31);
        printf("inflate-cinfo8 rc=%d\n",
               duck_c_zlib_inflate(g, in_len, out, orig_len, &ol));
        /* FDICT set with valid check bits: cmf=0x78 flg fdict */
        memcpy(g, in, in_len); g[0] = 0x78;
        g[1] = 0x20;
        g[1] |= (uint8_t)((31 - (((0x78 << 8) | 0x20) % 31)) % 31);
        printf("inflate-fdict rc=%d\n",
               duck_c_zlib_inflate(g, in_len, out, orig_len, &ol));
        printf("inflate-invalid nullin=%d nullout=%d nulloutlen=%d short=%d\n",
            duck_c_zlib_inflate(NULL, 10, out, orig_len, &ol),
            duck_c_zlib_inflate(in, in_len, NULL, orig_len, &ol),
            duck_c_zlib_inflate(in, in_len, out, orig_len, NULL),
            duck_c_zlib_inflate(in, 5, out, orig_len, &ol));
        free(in); free(raw); free(out); free(g);
    }
}

static void probe_deflate(const char *dir) {
    char path[512];
    snprintf(path, sizeof(path), "%s/raw_manifest.txt", dir);
    FILE *mf = fopen(path, "r");
    if (!mf) { perror(path); exit(2); }
    char name[128];
    uint32_t *scratch = malloc(DUCK_DEFLATE_SCRATCH_U32 * 4);
    while (fscanf(mf, "%127s", name) == 1) {
        size_t n; snprintf(path, sizeof(path), "%s/%s.raw", dir, name);
        uint8_t *in = readfile(path, &n);
        size_t cap = n + n / 2 + 4096;
        uint8_t *out = malloc(cap);
        size_t out_len = 0;
        /* poison scratch to prove no reliance on zeroed prev etc */
        memset(scratch, 0xa5, DUCK_DEFLATE_SCRATCH_U32 * 4);
        int rc = duck_c_zlib_deflate1(in, n, out, cap, &out_len,
                                      scratch, DUCK_DEFLATE_SCRATCH_U32);
        printf("deflate %s n=%zu rc=%d outlen=%zu fnv=%016llx\n",
               name, n, rc, out_len, (unsigned long long)fnv(out, out_len));
        snprintf(path, sizeof(path), "%s/%s.cdef", dir, name);
        FILE *of = fopen(path, "wb");
        if (of) { fwrite(out, 1, out_len, of); fclose(of); }
        /* tiny caps refuse, never overrun (ASan guards) */
        size_t ol2 = 777;
        int r0 = duck_c_zlib_deflate1(in, n, out, 0, &ol2, scratch, DUCK_DEFLATE_SCRATCH_U32);
        int r1 = duck_c_zlib_deflate1(in, n, out, 1, &ol2, scratch, DUCK_DEFLATE_SCRATCH_U32);
        int r2 = out_len ? duck_c_zlib_deflate1(in, n, out, out_len - 1, &ol2, scratch, DUCK_DEFLATE_SCRATCH_U32) : -99;
        printf("deflate-cap %s cap0=%d cap1=%d capminus=%d\n", name, r0, r1, r2);
        free(in); free(out);
    }
    fclose(mf);
    uint8_t buf[64]; size_t ol;
    printf("deflate-invalid nullout=%d nulloutlen=%d nullscratch=%d smallscratch=%d nullin=%d nullin0=%d\n",
        duck_c_zlib_deflate1(buf, 1, NULL, 64, &ol, scratch, DUCK_DEFLATE_SCRATCH_U32),
        duck_c_zlib_deflate1(buf, 1, buf, 64, NULL, scratch, DUCK_DEFLATE_SCRATCH_U32),
        duck_c_zlib_deflate1(buf, 1, buf, 64, &ol, NULL, DUCK_DEFLATE_SCRATCH_U32),
        duck_c_zlib_deflate1(buf, 1, buf, 64, &ol, scratch, DUCK_DEFLATE_SCRATCH_U32 - 1),
        duck_c_zlib_deflate1(NULL, 1, buf, 64, &ol, scratch, DUCK_DEFLATE_SCRATCH_U32),
        duck_c_zlib_deflate1(NULL, 0, buf, 64, &ol, scratch, DUCK_DEFLATE_SCRATCH_U32));
    free(scratch);
}

/* ---------- scan / sink / fold ---------- */
static void scan_case(const char *label, const uint8_t *text, size_t n,
                      int64_t seg_in, size_t rec_cap, size_t arena_cap) {
    uint64_t *recs = malloc((rec_cap ? rec_cap : 1) * 32);
    uint8_t *arena = malloc(arena_cap ? arena_cap : 1);
    size_t count = 999, alen = 999; int64_t units = -999, seg = -999;
    int rc = duck_c_scan_u61_plain(text, n, seg_in, recs, rec_cap,
                                   arena, arena_cap, &count, &alen,
                                   &units, &seg);
    printf("scan %s rc=%d count=%zu arena=%zu units=%lld seg=%lld recfnv=%016llx arenafnv=%016llx\n",
           label, rc, count, alen, (long long)units, (long long)seg,
           (unsigned long long)fnv((const uint8_t*)recs,
               (rc == 0 || rc == -3 || rc == -4
                    ? (count < rec_cap ? count : rec_cap)
                    : 0) * 32),
           (unsigned long long)fnv(arena,
               rc == 0 ? alen : 0));
    free(recs); free(arena);
}
static void probe_scan(void) {
    const char *t1 = "Hello WORLD foo123 bar";
    scan_case("ascii", (const uint8_t*)t1, strlen(t1), 0, 64, 64);
    scan_case("ascii-seg5", (const uint8_t*)t1, strlen(t1), 5, 64, 64);
    /* Han run + ascii tail */
    const uint8_t han[] = {0xe4,0xb8,0xad,0xe6,0x96,0x87,0xe5,0xad,0x97,'A','b','1'};
    scan_case("han", han, sizeof(han), 0, 64, 64);
    scan_case("han-smallcap", han, sizeof(han), 0, 2, 1);
    scan_case("han-nocap", han, sizeof(han), 0, 0, 0);
    /* kana + separator gaps U+30A0, U+30FB, radicals U+2E80 sep, U+3005 token */
    const uint8_t kana[] = {0xe3,0x82,0xa2, 0xe3,0x82,0xa0, 0xe3,0x82,0xa4,
                            0xe2,0xba,0x80, 0xe3,0x80,0x85};
    scan_case("kana-radical", kana, sizeof(kana), 0, 64, 64);
    /* overlong 4-byte encoding of U+4E2D (pure decode accepts too) */
    const uint8_t over[] = {0xf0,0x84,0xb8,0xad};
    scan_case("overlong4-han", over, sizeof(over), 0, 64, 64);
    /* valid 4-byte CJK ext B U+20000 */
    const uint8_t extb[] = {0xf0,0xa0,0x80,0x80};
    scan_case("extb", extb, sizeof(extb), 0, 64, 64);
    /* bails: 2-byte, invalid, truncated, greedy continuation, non-CJK */
    const uint8_t two[] = {'a',0xc3,0xa9,'b'};
    scan_case("twobyte", two, sizeof(two), 0, 64, 64);
    const uint8_t inv[] = {'a',0xff,'b'};
    scan_case("invalid", inv, sizeof(inv), 0, 64, 64);
    const uint8_t trunc[] = {0xe4,0xb8};
    scan_case("trunc", trunc, sizeof(trunc), 0, 64, 64);
    const uint8_t greedy[] = {0xe4,0xb8,0xad,0x80};
    scan_case("greedy", greedy, sizeof(greedy), 0, 64, 64);
    const uint8_t greek[] = {0xce,0xb1};
    scan_case("greek2", greek, sizeof(greek), 0, 64, 64);
    const uint8_t emoji[] = {0xf0,0x9f,0x98,0x80};
    scan_case("emoji", emoji, sizeof(emoji), 0, 64, 64);
    scan_case("empty", (const uint8_t*)"", 0, 3, 4, 4);
    /* random bytes fuzz: any rc, ASan bounds */
    int ok = 0, bail = 0, other = 0, iter;
    rng_state = 0x5555;
    for (iter = 0; iter < 20000; iter++) {
        uint8_t buf[64]; size_t n = rnd8() % 65, i;
        for (i = 0; i < n; i++) {
            uint8_t r = rnd8();
            buf[i] = (r % 3 == 0) ? (uint8_t)(0xe0 + rnd8() % 0x18)
                   : (r % 3 == 1) ? (uint8_t)('a' + rnd8() % 26)
                                  : rnd8();
        }
        uint64_t recs[65 * 4]; uint8_t arena[65];
        size_t count, alen; int64_t units, seg;
        int rc = duck_c_scan_u61_plain(buf, n, 0, recs, 65, arena, 65,
                                       &count, &alen, &units, &seg);
        if (rc == 0) { ok++; CHECK(count <= 65 && alen <= 65, "scan fuzz caps"); }
        else if (rc == -2) bail++; else other++;
    }
    printf("scan-fuzz ok=%d bail=%d other=%d\n", ok, bail, other);
    size_t c, a; int64_t u, s; uint64_t rbuf[4]; uint8_t abuf[4];
    printf("scan-invalid nulltext=%d nullrecs=%d nullarena=%d nullout=%d seghuge=%d\n",
        duck_c_scan_u61_plain(NULL, 1, 0, rbuf, 1, abuf, 1, &c, &a, &u, &s),
        duck_c_scan_u61_plain((const uint8_t*)"a", 1, 0, NULL, 1, abuf, 1, &c, &a, &u, &s),
        duck_c_scan_u61_plain((const uint8_t*)"a", 1, 0, rbuf, 1, NULL, 1, &c, &a, &u, &s),
        duck_c_scan_u61_plain((const uint8_t*)"a", 1, 0, rbuf, 1, abuf, 1, NULL, &a, &u, &s),
        duck_c_scan_u61_plain((const uint8_t*)"\xe4\xb8\xad", 3, INT64_MAX, rbuf, 4, abuf, 4, &c, &a, &u, &s));
}

static void probe_sink(void) {
    /* Build recs via scan of a repetitive column, then sink it. */
    const char *col = "alpha beta alpha gamma beta alpha delta alpha beta epsilon";
    uint64_t recs[64 * 4]; uint8_t arena[128];
    size_t count, alen; int64_t units, seg;
    int rc = duck_c_scan_u61_plain((const uint8_t*)col, strlen(col), 0,
                                   recs, 64, arena, 128, &count, &alen, &units, &seg);
    CHECK(rc == 0, "sink scan rc");
    static uint64_t memo[2 * 16384], l1[2 * 1024], stamp[4096];
    static uint64_t touched[64 * 4], spill[64], misses[64 * 3];
    memset(memo, 0, sizeof(memo)); memset(l1, 0, sizeof(l1));
    memset(stamp, 0, sizeof(stamp));
    size_t nt, ns, nm;
    rc = duck_c_sink_column(recs, count, 100, 1, memo, 16384, l1, 1024,
                            stamp, 4096, touched, 64, spill, 64,
                            misses, 64, &nt, &ns, &nm);
    printf("sink col1 rc=%d touched=%zu spill=%zu misses=%zu touchfnv=%016llx missfnv=%016llx\n",
           rc, nt, ns, nm,
           (unsigned long long)fnv((const uint8_t*)touched, nt * 32),
           (unsigned long long)fnv((const uint8_t*)misses, nm * 24));
    /* caller patches misses to slots 0.. in order, memo+ touched */
    size_t i;
    for (i = 0; i < nm; i++) {
        size_t ti = (size_t)misses[3*i+1], at = (size_t)misses[3*i+2];
        uint32_t field = (uint32_t)(i + 1);
        memo[2*at+1] = (memo[2*at+1] & 0xffffffffULL) | ((uint64_t)field << 32);
        touched[4*ti] = (touched[4*ti] & 0xffffffff00000000ULL) | field;
        stamp[i] = 1 | (ti << 32);
    }
    /* second column same terms: all hits via memo/L1+stamp seq2 */
    rc = duck_c_sink_column(recs, count, 200, 2, memo, 16384, l1, 1024,
                            stamp, 4096, touched, 64, spill, 64,
                            misses, 64, &nt, &ns, &nm);
    printf("sink col2 rc=%d touched=%zu spill=%zu misses=%zu touchfnv=%016llx\n",
           rc, nt, ns, nm,
           (unsigned long long)fnv((const uint8_t*)touched, nt * 32));
    /* spill: one term x10 */
    {
        uint64_t r2[10 * 4];
        for (i = 0; i < 10; i++) memcpy(&r2[4*i], &recs[0], 32);
        rc = duck_c_sink_column(r2, 10, 0, 3, memo, 16384, l1, 1024,
                                stamp, 4096, touched, 64, spill, 64,
                                misses, 64, &nt, &ns, &nm);
        printf("sink spill rc=%d touched=%zu spill=%zu misses=%zu count=%llu spillhead=%llu\n",
               rc, nt, ns, nm,
               (unsigned long long)(touched[0] >> 32),
               (unsigned long long)(uint32_t)touched[3]);
    }
    /* long token refuse before state commit */
    {
        uint64_t r3[4]; memcpy(r3, recs, 32);
        r3[1] = (r3[1] & 0xffffffffULL) | (9ULL << 32);
        uint64_t memo_before = fnv((const uint8_t*)memo, sizeof(memo));
        rc = duck_c_sink_column(r3, 1, 0, 4, memo, 16384, l1, 1024,
                                stamp, 4096, touched, 64, spill, 64,
                                misses, 64, &nt, &ns, &nm);
        printf("sink longtoken rc=%d memo-unchanged=%d\n", rc,
               fnv((const uint8_t*)memo, sizeof(memo)) == memo_before);
    }
    /* small caps */
    {
        static uint64_t memo2[2 * 16384], l12[2 * 1024], stamp2[4096];
        memset(memo2,0,sizeof(memo2)); memset(l12,0,sizeof(l12)); memset(stamp2,0,sizeof(stamp2));
        rc = duck_c_sink_column(recs, count, 0, 1, memo2, 16384, l12, 1024,
                                stamp2, 4096, touched, 1, spill, 64,
                                misses, 64, &nt, &ns, &nm);
        printf("sink smallcap rc=%d touched=%zu misses=%zu\n", rc, nt, nm);
    }
    printf("sink-invalid seq0=%d memo0=%d memo3=%d l10=%d\n",
        duck_c_sink_column(recs, count, 0, 0, memo, 16384, l1, 1024, stamp, 4096, touched, 64, spill, 64, misses, 64, &nt, &ns, &nm),
        duck_c_sink_column(recs, count, 0, 1, memo, 0, l1, 1024, stamp, 4096, touched, 64, spill, 64, misses, 64, &nt, &ns, &nm),
        duck_c_sink_column(recs, count, 0, 1, memo, 3, l1, 1024, stamp, 4096, touched, 64, spill, 64, misses, 64, &nt, &ns, &nm),
        duck_c_sink_column(recs, count, 0, 1, memo, 16384, l1, 0, stamp, 4096, touched, 64, spill, 64, misses, 64, &nt, &ns, &nm));

    /* flush: 3 slots stride48 entries_off24, vec headers */
    {
        static unsigned char slots[3 * 48];
        static uint32_t entries0[64 * 8], entries1[1 * 8];
        memset(slots, 0, sizeof(slots));
        uint64_t hdr[3];
        hdr[0] = (uint64_t)(uintptr_t)entries0; hdr[1] = 64; hdr[2] = 0;
        memcpy(slots + 24, hdr, 24);
        hdr[0] = (uint64_t)(uintptr_t)entries1; hdr[1] = 1; hdr[2] = 1; /* full */
        memcpy(slots + 48 + 24, hdr, 24);
        hdr[0] = (uint64_t)(uintptr_t)entries0; hdr[1] = 64; hdr[2] = 0;
        memcpy(slots + 96 + 24, hdr, 24);
        uint64_t tch[3 * 4] = {0};
        tch[0] = 1 | (2ULL << 32); tch[1] = 10 | (11ULL << 32); /* slot0 count2 */
        tch[4] = 2 | (1ULL << 32); tch[5] = 12;                  /* slot1 full */
        tch[8] = 3 | (5ULL << 32); tch[9] = 1 | (2ULL<<32); tch[10] = 3 | (4ULL<<32); /* many */
        uint64_t pending[3]; size_t np = 999;
        rc = duck_c_sink_flush(tch, 3, spill, 0, slots, 3, 48, 24, 7, 2,
                               pending, 3, &np);
        uint64_t len0; memcpy(&len0, slots + 24 + 16, 8);
        printf("flush rc=%d pending=%zu p0=%016llx p1=%016llx len0=%llu postingfnv=%016llx done=%llu\n",
               rc, np, (unsigned long long)pending[0],
               (unsigned long long)pending[1],
               (unsigned long long)len0,
               (unsigned long long)fnv((const uint8_t*)entries0, 32),
               (unsigned long long)(tch[3] >> 32));
        /* malformed touched */
        uint64_t bad[4] = {0};
        printf("flush-invalid field0=%d tentative=%d count0=%d slotbig=%d pendcap=%d\n",
            duck_c_sink_flush(bad, 1, spill, 0, slots, 3, 48, 24, 7, 2, pending, 3, &np),
            (bad[0] = 0x80000000ULL | (1ULL<<32),
             duck_c_sink_flush(bad, 1, spill, 0, slots, 3, 48, 24, 7, 2, pending, 3, &np)),
            (bad[0] = 1,
             duck_c_sink_flush(bad, 1, spill, 0, slots, 3, 48, 24, 7, 2, pending, 3, &np)),
            (bad[0] = 99 | (1ULL<<32),
             duck_c_sink_flush(bad, 1, spill, 0, slots, 3, 48, 24, 7, 2, pending, 3, &np)),
            (bad[0] = 2 | (1ULL<<32),
             duck_c_sink_flush(bad, 1, spill, 0, slots, 3, 48, 24, 7, 2, pending, 0, &np)));
    }
    /* encode entries: 2 tokens, inline + Many postings */
    {
        static uint32_t post[4 * 8];
        memset(post, 0, sizeof(post));
        /* token A entries: did5 col0 pos[3,9], did5 col1 pos[12], did9 col0 pos[1,2,3,4] */
        uint32_t *p0 = &post[0];  p0[0]=5; p0[1]=0; p0[2]=2; p0[3]=3; p0[4]=9;
        uint32_t *p1 = &post[8];  p1[0]=5; p1[1]=1; p1[2]=1; p1[3]=12;
        uint32_t *p2 = &post[16]; p2[0]=9; p2[1]=0; p2[2]=4; p2[3]=1; p2[4]=2; p2[5]=3; p2[6]=4;
        /* token B: Many box */
        static uint32_t manypos[6] = {0, 5, 5, 100, 1000, 100000};
        static uint64_t manyvec[3];
        manyvec[0] = (uint64_t)(uintptr_t)manypos; manyvec[1] = 6; manyvec[2] = 6;
        uint32_t *p3 = &post[24]; p3[0]=3; p3[1]=0; p3[2]=5;
        uint64_t boxp = (uint64_t)(uintptr_t)manyvec;
        memcpy(&p3[4], &boxp, 8);
        uint64_t dir[12] = {0};
        dir[0] = (uint64_t)(uintptr_t)"alpha"; dir[1] = 5;
        dir[2] = (uint64_t)(uintptr_t)post; dir[3] = 3;
        dir[6] = (uint64_t)(uintptr_t)"beta"; dir[7] = 4;
        dir[8] = (uint64_t)(uintptr_t)&post[24]; dir[9] = 1;
        uint8_t out[512]; size_t out_len = 0;
        memset(out, 0xee, sizeof(out));
        rc = duck_c_encode_entries(dir, 2, out, sizeof(out), 10, &out_len);
        printf("encode rc=%d outlen=%zu bytes=", rc, out_len);
        hex(out + 10, out_len - 10); printf("\n");
        /* small cap -> CAP + grown size; refuse shapes */
        size_t ol2 = 0;
        int crc = duck_c_encode_entries(dir, 2, out, 20, 10, &ol2);
        printf("encode-cap rc=%d need=%zu\n", crc, ol2);
        p2[0] = 4; /* non-monotonic did */
        printf("encode-nonmono rc=%d\n",
               duck_c_encode_entries(dir, 2, out, sizeof(out), 10, &ol2));
        p2[0] = 9; p0[4] = 2; /* negative delta 3->2 */
        printf("encode-negdelta rc=%d\n",
               duck_c_encode_entries(dir, 2, out, sizeof(out), 10, &ol2));
        p0[4] = 9; p0[2] = 9; /* malformed tag */
        printf("encode-badtag rc=%d\n",
               duck_c_encode_entries(dir, 2, out, sizeof(out), 10, &ol2));
        p0[2] = 2;
        { int erc = duck_c_encode_entries(dir, 0, out, sizeof(out), 0, &ol2);
          printf("encode-empty rc=%d outlen=%zu\n", erc, ol2); }
    }
}

static uint64_t lane64_ref(const uint8_t *data, size_t len) {
    /* python oracle reimplements; here just dump kernel values */
    (void)data; (void)len; return 0;
}
static void probe_fold(void) {
    static const size_t lens[] = {0,1,7,8,31,32,33,63,64,65,100,1000,65537};
    static const size_t chunks[] = {0,32,64,1024};
    size_t a, b, i;
    uint8_t *data = malloc(70000);
    rng_state = 0x777;
    fill_rnd(data, 70000);
    for (a = 0; a < sizeof(lens)/sizeof(*lens); a++)
    for (b = 0; b < sizeof(chunks)/sizeof(*chunks); b++) {
        size_t len = lens[a], chunk = chunks[b];
        size_t nch = chunk ? (len + chunk - 1) / chunk : 0;
        uint8_t *stored = malloc(nch * 8 + 8);
        /* first pass: learn chunk hashes via single mode per chunk */
        size_t ci;
        for (ci = 0; ci < nch; ci++) {
            size_t start = ci * chunk;
            size_t clen = len - start < chunk ? len - start : chunk;
            uint64_t h; int32_t ok;
            duck_c_lane64_dual(data + start, clen, 0, NULL, 0, &h, &ok);
            for (i = 0; i < 8; i++) stored[ci*8+i] = (uint8_t)(h >> (56 - 8*i));
        }
        uint64_t fh; int32_t ok;
        int32_t rc = duck_c_lane64_dual(data, len, chunk, stored, nch * 8, &fh, &ok);
        printf("fold len=%zu chunk=%zu rc=%d hash=%016llx ok=%d\n",
               len, chunk, rc, (unsigned long long)fh, ok);
        if (nch > 0) {
            stored[0] ^= 1;
            rc = duck_c_lane64_dual(data, len, chunk, stored, nch * 8, &fh, &ok);
            printf("fold-badstored len=%zu chunk=%zu rc=%d hash=%016llx ok=%d\n",
                   len, chunk, rc, (unsigned long long)fh, ok);
            rc = duck_c_lane64_dual(data, len, chunk, stored, nch * 8 - 1, &fh, &ok);
            printf("fold-shortstored len=%zu chunk=%zu rc=%d ok=%d\n",
                   len, chunk, rc, ok);
        }
        free(stored);
    }
    uint64_t fh; int32_t ok;
    printf("fold-invalid chunk33=%d chunk16=%d\n",
        duck_c_lane64_dual(data, 100, 33, NULL, 0, &fh, &ok),
        duck_c_lane64_dual(data, 100, 16, NULL, 0, &fh, &ok));
    free(data);
    (void)lane64_ref;
}

/* ---------- residue (non-ASan build) ---------- */
static const uint8_t SECRET_MAT[34] = "password-material-0123456789abcdef";
static const uint8_t SECRET_KEY[32] = {
    0x51,0x52,0x53,0x54,0x55,0x56,0x57,0x58,0x59,0x5a,0x5b,0x5c,
    0x5d,0x5e,0x5f,0x60,0x61,0x62,0x63,0x64,0x65,0x66,0x67,0x68,
    0x69,0x6a,0x6b,0x6c,0x6d,0x6e,0x6f,0x70};
static uint8_t residue_out[32], residue_tag[16];
__attribute__((noinline)) static void call_pbkdf2(void) {
    uint8_t salt[16] = "salt0123456789ab";
    duck_c_pbkdf2_sha256(SECRET_MAT, 34, salt, 16, 100, residue_out);
}
__attribute__((noinline)) static void call_gcm(void) {
    uint8_t nonce[12] = {1,2,3,4,5,6,7,8,9,10,11,12};
    uint8_t plain[64], ct[64], tag[16];
    memset(plain, 0x41, sizeof(plain));
    duck_c_aes256_gcm_encrypt(SECRET_KEY, nonce, plain, 64, ct, tag);
    memcpy(residue_tag, tag, 16);
}
__attribute__((noinline)) static int scan_stack(const uint8_t *needle, size_t nlen) {
    volatile uint8_t buf[16384];
    size_t i; int found = 0;
    for (i = 0; i + nlen <= sizeof(buf); i++) {
        size_t j; int eq = 1;
        for (j = 0; j < nlen; j++) if (buf[i+j] != needle[j]) { eq = 0; break; }
        if (eq) found++;
    }
    return found;
}
static void probe_residue(void) {
    /* k buffer = material padded to 64; pad = k^0x36 */
    uint8_t k[64] = {0}, pad[64];
    memcpy(k, SECRET_MAT, 34);
    size_t i; for (i = 0; i < 64; i++) pad[i] = (uint8_t)(k[i] ^ 0x36);
    call_pbkdf2();
    printf("residue-pbkdf2-out "); hex(residue_out, 32); printf("\n");
    printf("residue pbkdf2 k64=%d mat34=%d pad36=%d\n",
           scan_stack(k, 64), scan_stack(SECRET_MAT, 34), scan_stack(pad, 64));
    call_gcm();
    printf("residue-gcm-tag "); hex(residue_tag, 16); printf("\n");
    printf("residue gcm key32=%d\n", scan_stack(SECRET_KEY, 32));
}

int main(int argc, char **argv) {
    const char *mode = argc > 1 ? argv[1] : "main";
    const char *dir = argc > 2 ? argv[2] : "/tmp/caudit/corpus";
    if (strcmp(mode, "residue") == 0) { probe_residue(); return 0; }
    if (strcmp(mode, "crash-sink-slots1") == 0) {
        uint64_t recs[4] = {0x61ULL<<56, 1ULL<<32, 0, 0};
        static uint64_t memo[2], l1[2*1024], stamp[16], touched[4], spill[1], misses[3];
        size_t nt, ns, nm;
        int rc = duck_c_sink_column(recs, 1, 0, 1, memo, 1, l1, 1024,
                                    stamp, 16, touched, 1, spill, 1,
                                    misses, 1, &nt, &ns, &nm);
        printf("sink-slots1 rc=%d touched=%zu misses=%zu\n", rc, nt, nm);
        return 0;
    }
    if (strcmp(mode, "crash-fold-null") == 0) {
        uint64_t fh; int32_t ok;
        int32_t rc = duck_c_lane64_dual(NULL, 100, 0, NULL, 0, &fh, &ok);
        printf("fold-nulldata rc=%d\n", rc);
        rc = duck_c_lane64_dual((const uint8_t*)"x", 1, 0, NULL, 0, NULL, &ok);
        printf("fold-nullout rc=%d\n", rc);
        return 0;
    }
    if (strcmp(mode, "crash-sink-null") == 0) {
        size_t nt, ns, nm;
        int rc = duck_c_sink_column(NULL, 1, 0, 1, NULL, 16384, NULL, 1024,
                                    NULL, 0, NULL, 0, NULL, 0, NULL, 0,
                                    &nt, &ns, &nm);
        printf("sink-null rc=%d\n", rc);
        return 0;
    }
    if (strcmp(mode, "crash-encode-null") == 0) {
        uint8_t out[64]; size_t ol;
        int rc = duck_c_encode_entries(NULL, 1, out, 64, 0, &ol);
        printf("encode-nulldir rc=%d\n", rc);
        rc = duck_c_encode_entries(NULL, 0, out, 64, 1000, &ol);
        printf("encode-outstart rc=%d ol=%zu\n", rc, ol);
        return 0;
    }
    if (strcmp(mode, "crash-flush-null") == 0) {
        size_t np;
        int rc = duck_c_sink_flush(NULL, 1, NULL, 0, NULL, 0, 48, 24,
                                   1, 0, NULL, 0, &np);
        printf("flush-null rc=%d\n", rc);
        return 0;
    }
    probe_pbkdf2();
    probe_md5();
    probe_gcm();
    probe_inflate_corpus(dir);
    probe_inflate_mutate(dir);
    probe_deflate(dir);
    probe_scan();
    probe_sink();
    probe_fold();
    printf("fails=%d\n", fails);
    return fails ? 1 : 0;
}
```

### corpus.py

```python
#!/usr/bin/env python3
"""Synthetic corpus + oracle checks for batch12 C audit probe."""
import hashlib, os, random, sys, zlib

DIR = "/tmp/caudit/corpus"
os.makedirs(DIR, exist_ok=True)
rng = random.Random(20270102)

def raw_cases():
    text = (b"the quick brown fox jumps over the lazy dog. " * 400)
    return {
        "empty": b"",
        "one": b"x",
        "small": b"hello hello hello world",
        "dyn_text": text,
        "zeros_1m": b"\0" * 1000000,
        "rand_64k": bytes(rng.randrange(256) for _ in range(65536)),
        "stored_rand": bytes(rng.randrange(256) for _ in range(70000)),
        "semi": bytes((i * 7 + (i >> 5)) & 0xff for i in range(200000)),
        "runs": b"".join(bytes([65 + (i % 26)]) * (i % 300 + 1) for i in range(500)),
        "exact64k": bytes((i >> 3) & 0xff for i in range(65536)),
        "window_slide": (b"abcdefgh" * 9000) + bytes(rng.randrange(256) for _ in range(9000)) + (b"abcdefgh" * 9000),
    }

def gen():
    cases = raw_cases()
    with open(f"{DIR}/manifest.txt", "w") as mf, \
         open(f"{DIR}/raw_manifest.txt", "w") as rf:
        for name, data in cases.items():
            open(f"{DIR}/{name}.raw", "wb").write(data)
            rf.write(name + "\n")
            # inflate corpus: level1 (product shape) + level9 + stored
            open(f"{DIR}/{name}.z", "wb").write(zlib.compress(data, 1))
            mf.write(f"{name} {len(data)}\n")
            for suffix, level, strategy in (("l9", 9, 0), ("stored", 0, 0),
                                            ("fixed", 1, zlib.Z_FIXED),
                                            ("huffonly", 1, zlib.Z_HUFFMAN_ONLY),
                                            ("rle", 1, zlib.Z_RLE)):
                co = zlib.compressobj(level, zlib.DEFLATED, 15, 8, strategy)
                blob = co.compress(data) + co.flush()
                open(f"{DIR}/{name}_{suffix}.z", "wb").write(blob)
                mf.write(f"{name}_{suffix} {len(data)}\n")
    print("corpus", len(cases), "raw cases")

def fnv(p):
    h = 1469598103934665603
    for b in p:
        h = ((h ^ b) * 1099511628211) & 0xffffffffffffffff
    return h

def check(outfile):
    lines = open(outfile).read().splitlines()
    bad = []
    n_pbk = n_inf = n_def = n_fold = 0
    for ln in lines:
        f = ln.split()
        if not f:
            continue
        if f[0] == "pbkdf2":
            m = int(f[1][2:]); s = int(f[2][2:]); it = int(f[3][3:])
            mat = bytes((i * 7 + [0,1,32,63,64,65,100,200].index(m)) & 0xff for i in range(m))
            salt = bytes((i * 13 + [0,1,16,51,52,55,56,63,64,65,119,120,128,200].index(s)) & 0xff for i in range(s))
            want = hashlib.pbkdf2_hmac("sha256", mat, salt, it, 32).hex()
            n_pbk += 1
            if f[5] != want:
                bad.append(("pbkdf2", ln, want))
        elif f[0] == "md5full":
            want = hashlib.md5(b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq").hexdigest()
            if f[1] != want:
                bad.append(("md5full", ln, want))
        elif f[0] == "gcm-zero":
            # AES-256-GCM zero key/nonce, 16 zero bytes (NIST shape)
            if f[1] != "ct=cea7403d4d606b6e074ec5d3baf39d18" or \
               f[2] != "tag=d0d1c8a799996bf0265b98b5d48ab919":
                bad.append(("gcm-zero", ln, ""))
        elif f[0] == "gcm-zero-empty":
            if f[1] != "tag=530f8afbc74536b9a963b4f1c4cb738b":
                bad.append(("gcm-zero-empty", ln, ""))
        elif f[0] == "inflate" and "rc=0" in ln:
            name = f[1]
            base = name.rsplit("_", 1)[0] if any(
                name.endswith("_" + s) for s in ("l9","stored","fixed","huffonly","rle")) else name
            raw = open(f"{DIR}/{base}.raw", "rb").read()
            got_fnv = int(f[6][4:], 16)
            n_inf += 1
            if got_fnv != fnv(raw):
                bad.append(("inflate-fnv", ln, hex(fnv(raw))))
        elif f[0] == "deflate":
            name = f[1]
            raw = open(f"{DIR}/{name}.raw", "rb").read()
            cdef = open(f"{DIR}/{name}.cdef", "rb").read()
            want = zlib.compress(raw, 1)
            n_def += 1
            if cdef != want:
                bad.append(("deflate-vs-libz1", name, f"c={len(cdef)} libz={len(want)}"))
        elif f[0] == "fold":
            n_fold += 1
    print(f"oracle pbkdf2={n_pbk} inflate-ok={n_inf} deflate-vs-libz={n_def} fold-lines={n_fold} bad={len(bad)}")
    for b in bad[:20]:
        print("BAD", b)
    return 1 if bad else 0

if __name__ == "__main__":
    if sys.argv[1] == "gen":
        gen()
    else:
        sys.exit(check(sys.argv[2]))
```

## Batch 15 additions

Coordinator audit of the finished shard tree
(8 read-only shard audits) plus probes below;
two true holes were found in this pass, one
in the new code and one pre-existing.

- duck_hot.c fused NI GCM encrypt (ctx
  len>=128, one-shot len>=512, encrypt only;
  CTR/GHASH 8-block aggregation identical to
  the two-pass shape, decrypt and portable
  paths untouched, envelope bytes unchanged).
  Audit hole: the tail re-read the caller's
  nonce pointer after group stores had
  overwritten out, so nonce aliasing out gave
  silent wrong ct/tag on the tail (caller
  unreachable: nonce is a separate buffer).
  Fixed by keeping the nb copy until the tail
  and wiping it there. Probe (ASan+UBSan,
  -fno-sanitize-recover=all, NI and
  DUCK_FORCE_PORTABLE): nonce-into-out at
  len 200 (ctx) and 600 (one-shot) now
  byte-identical to the separate-nonce
  reference, tag included. hr2..hr8 and
  state live in registers/spill, the recorded
  bound; c_state not wiped, batch 14 bound.
  Rollback DUCK_RATTLE_C=0 unchanged; sealed
  sub-batch/main-lane scheduling is not
  C-rolled-back (bytes unchanged either arm).
- duck_sink.c encode audit fix (pre-existing
  hole): the roomy-output invariant
  (end-w)/16 >= remaining entries was proven
  only at entry; a generic Many group could
  spend far past 16B/entry and a following
  fast group then wrote past end on a
  tight-but-roomy buffer. roomy is now
  recomputed after every generic group, and
  generic header/segment bounds are exact
  varint lengths (the flat 10B allowance was
  short at extreme varint widths). Probe:
  Many (2000 positions) then 99 fast entries
  in an exact 1600B heap buffer reports CAP
  (needed 3264) with no sanitizer finding,
  big-buffer encode succeeds at 2508B; NI and
  portable identical. CAP-before-REFUSE order
  on tight+bad-delta still ends in the pure
  loop, sidecar bytes unchanged. Header
  corrected: partial bytes may stand past the
  published length on CAP/REFUSE, caller
  discards.
- duck_scan.c Han roomy-cap and sink phase
  A/B constants: equivalence by the shard
  audit (record order/spill/miss order
  unchanged, refusal rollback unchanged);
  rollback DUCK_RATTLE_C=0 is OnceLock
  read-once per process for scan/sink (the
  batch-12 "per call" wording is superseded;
  on/off differentials must run per process).
- Build cache bounds (build.sh, opt-in only,
  acceptance builds do not use it): the
  whole-binary key is computed before the
  compile and not re-checked at store time,
  so editing sources mid-compile can poison
  the entry under the old key; system
  headers/libc/linker and gcc env knobs are
  not bound into the key; the cache directory
  must be dedicated and trusted (eviction
  deletes old .bin files in it, sha sidecar
  guards corruption, not tampering). OUT
  must be a regular file path (no /dev/null
  or device OUT).

## Batch 16 additions

- duck_hot.c wide GCM (VAES+VPCLMULQDQ,
  256B/16-block groups; encrypt fused,
  decrypt GHASH-verifies the whole record
  before writing plaintext, out-untouched
  contract unchanged; tail <256B on the
  128-bit NI shape). Dispatch requires
  CPUID AVX512F/BW/VL + VAES/VPCLMULQDQ +
  AVX/AES/PCLMUL + XCR0 mask 0xe6, any
  missing bit falls back to 128-bit NI,
  then portable -- no fault path. Bounds:
  wide groups pos+256<=len after the
  existing gcm_validate counter-wrap gate;
  ctx powers H^2..H^16 (240B) inside the
  existing state block, memory-only, no
  format change. Key material: nb/nb0/
  derived powers wiped on every return
  path including tag mismatch; register/
  spill residue is the recorded bound.
  Equivalence: ASan+UBSan
  (-fno-sanitize-recover=all) wide/NI128/
  portable differential probe identical
  hash, lengths 0..131072 incl. group
  boundaries, ctx + one-shot, in==out,
  nonce aliasing out, tag mismatch out
  untouched, illegal params. Rollback
  DUCK_RATTLE_C=0 unchanged;
  DUCK_FORCE_NI128 is a test-only knob
  build.sh never defines.
- duck_scan.c/duck_sink.c compact record
  (2-u64 fast non-porter scan records,
  sink rec_stride 2/4, encode directory
  stride 6->4, flush overflow check
  rewritten with identical refusal set).
  Bounds: compact text >2^31-1 refused so
  len never touches the arena bit; bad
  stride returns STATE and the caller
  clears memo/stamp to the pure path;
  long-token refusal rollback (memo/stamp
  clear, L1 full clear) probe-verified.
  ASan+UBSan probe covers compact/full
  equivalence, small caps, both strides,
  bad stride, refusal rollback, crafted
  flush overflow edge, stride-4 directory;
  plain and DUCK_FORCE_PORTABLE shapes
  both clean (kernels are baseline
  x86-64, no ISA fork). Rollback
  DUCK_RATTLE_C=0 disables scan/sink/
  compact/encode C paths; sidecar payload
  identical either arm.
- No other C changes this batch (fold
  fast decode is pure Rattle, unchecked
  loads carry adjacent bounds proofs;
  serve statx narrowing is pure Rattle
  with metadata() fallback on
  EPERM/EINVAL/ENOSYS/NUL/overlong path).
- Build threads default change
  (bodies (nproc+3)/4) leaves frozen-
  snapshot product bytes identical;
  opt-in cache bounds from batch 15
  unchanged, acceptance builds do not
  use the cache.

## Batch 17 additions

- duck_hot.c PBKDF2 SHA-NI schedule rotation
  (seal guard, same kernel file): the twelve
  schedule vectors now rotate in place through
  the four message registers (each group is
  overwritten by the schedule vector four
  groups ahead once its rounds are done)
  instead of twelve fresh variables kept live
  beside the midstates, accumulator and tail
  constants. Schedule placement is unchanged
  (right after the rounds that last read the
  inputs), same compressions in the same
  order, derived key byte-identical. Audit
  re-check: no new named stack buffer and
  nothing new to wipe; the schedule words are
  the same message-derived key material in
  registers/spill slots, the recorded bound.
  Probe (ASan+UBSan, -fno-sanitize-recover=all,
  NI and DUCK_FORCE_PORTABLE, plus a plain
  -O2 build; all three outputs byte-identical,
  499 lines): PBKDF2 material/salt length grid
  (0..200 across the hash-the-key and padding
  boundaries, iters 1..1000 plus the 120,000
  format shape) 451/451 exact against
  hashlib.pbkdf2_hmac, refusal shapes
  unchanged; stack-residue scan after a
  synthetic-material derive finds the material,
  padded key and ipad zero times on both
  paths. Paired CPU ratio ~0.99 against the
  batch-13 shape (480k-iteration reps,
  interleaved). Rollback DUCK_RATTLE_C=0
  unchanged.
- sealed.rt in-place owned record crypt
  (not a C kernel change; the kernels already
  supported in == out): stream records now
  crypt in place in the chunk/stored buffer
  the job already owns instead of allocating
  a fresh zeroed output Vec per record, and
  none mode moves the body instead of copying
  it. The reliance is the kernels' refusal
  contract, re-probed this batch: argument
  validation runs before any write in both
  dispatchers and decrypt tag mismatch
  returns with out untouched, so a refusal
  leaves the owned buffer holding the intact
  input and the pure-Rattle fallback
  re-decides over it, the copy-out shape's
  classification. Probe (same ASan+UBSan
  builds as above): GCM one-shot and ctx,
  lengths 0..70000 incl. record boundaries,
  in-place encrypt/decrypt byte-identical to
  the separate-buffer shape, in-place tag
  mismatch leaves the ciphertext untouched,
  encrypt with the tag aliasing the buffer
  refuses untouched. Envelope bytes, record
  order, nonce assignment and partial bytes
  on refusal are unchanged; the digest-owed
  parallel seal flush keeps the copy-out
  shape because the main thread MD5s the
  plaintext chunks while the workers crypt
  (in-place there would race the digest
  read). Rollback DUCK_RATTLE_SEAL_FAST=0
  restores the copy-out crypt and the reader
  shape below; DUCK_RATTLE_C=0 still selects
  the pure bodies.
- sealed.rt SeqReader adaptive refill (not a
  C kernel): the refill size adapts to how
  much of the previous window window-hits
  consumed (grow toward 256KiB, shrink to
  32KiB) and a large bypass read no longer
  invalidates the window. On the bench shape
  unseal window-refill copies fall from
  ~14.1MiB (52 x 256KiB refills serving
  37-byte headers) to ~1.9MiB by strace read
  sizes. Same bytes and short-read/error
  classification; the window may now serve
  bytes read before a bypass read of a later
  range, the same staleness class any window
  hit already had under concurrent file
  mutation. Rollback DUCK_RATTLE_SEAL_FAST=0
  restores 256KiB refills and
  invalidate-on-bypass.
- Remaining seal profile, priced: PBKDF2
  120k is format-fixed at ~18.3ms CPU per
  derive (SHA-NI rnds2 latency chain; the
  schedule-distance and K-folding variants
  measured no better than the rotation
  above, and K-folding into the schedule
  result is invalid because later schedule
  steps read the raw words). The terminator
  MD5 is ~9.8ms CPU per direction at
  ~375MB/s, a scalar step-latency chain
  (hashlib/OpenSSL measures the same shape
  at ~9.4ms); a km-precompute/reduced-F
  variant paired within noise (0.99-1.005)
  and was not landed. GCM is ~1.5ms CPU per
  direction on the bench record shape. Seal
  wall is PBKDF2-bound with the MD5 hidden
  under the derive overlap; unseal wall is
  PBKDF2 plus the MD5 chain, which cannot
  start before the key exists. No further
  constant win was found that does not
  change the envelope, the iteration count,
  or the digest.
