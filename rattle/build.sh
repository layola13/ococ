#!/bin/bash
# Build duck-rattle against the precompiled Rattle std (.rti).
# Never pass std source roots: that recompiles ~200k lines of std
# on every build (see rattle-tutorial.md section 3/4).
#
# Batch 8 S9: sealed.rt calls C hot kernels
# (c/*.c, first duck_hot.c PBKDF2-HMAC-SHA256)
# through unsafe extern "C". One-shot `rattle
# build` refuses foreign calls ("needs an
# --image"; only `link`/`verdict` take --image),
# so the one-shot build is the multi-step pipeline
# the compiler's help describes, still against the
# precompiled std:
#   bodies -> object (.rts) -> imports (ELF .o
#   naming the foreign + libc symbols) -> system
#   linker: cc -static-pie imports.o c/*.o
#   -> image -> link --unproved --image image.
# The product stays a single static-pie binary.
# DUCK_RATTLE_C=0 is a RUNTIME rollback to the
# pure-Rattle bodies in the same binary; it does
# not change what this script links, because .rt
# files allow only cfg(test), so the extern calls
# cannot be compiled out from here. See c/README.md.
#
# Batch 9 S6: that pipeline measured 3.22-3.27s
# one-shot (batch 8) vs ~1.65s pre-C, and the
# resident leaf loop degraded to full pipeline
# per trigger. Two fixes, neither touches the
# acceptance shape (plain ./build.sh still runs
# every step on the real sources and links the
# real C objects; caches stay opt-in, below):
#   * The C compiles (c/*.c, wildcard -- new
#     kernels need no script edit) have no
#     dependency on bodies/object/imports, and
#     duck_hot.c alone costs ~1.1s of cc time
#     (immintrin.h), so they now run in parallel
#     with the rattle steps and are only joined
#     before the -static-pie image link. A cc
#     failure prints its log and fails the build;
#     a rattle-step failure kills the cc jobs.
#   * Resident --incremental/--watch get the
#     compiler's resident session back via a
#     shadow copy of src/ in a temp dir: each
#     `unsafe extern "C"` block whose fns all
#     return i32 (the kernel refusal convention:
#     nonzero = caller runs the pure-Rattle body,
#     c/README.md) is rewritten to stub fns
#     returning -1, so the dev binary always
#     takes the pure-Rattle fallback -- same
#     results, seal/scan at pure speed -- and
#     the resident session links it like pre-S9
#     (~25ms leaf rebuild, ~24MB dev binary,
#     never ship/accept it). Sync from src/ to
#     the shadow is mtime-based (bash -nt, no
#     per-file forks); an edit that preserves an
#     old mtime needs a touch to be seen, the
#     same bound as the compiler's own watch.
#     If an extern block has any other shape
#     (non-i32 return, non-fn items), the fast
#     path refuses and resident modes fall back
#     to re-running the full pipeline per
#     trigger, saying so on stderr.
#     DUCK_RATTLE_DEV_PIPELINE=1 forces that
#     fallback (real C kernels in the product,
#     full-build latency per trigger).
#
# Batch 10 S6: one-shot composition measured
# (4 vCPU shared box, load noted per run; CPU
# seconds are the stable currency, wall moves
# with load): bodies ~1.6 CPU / 1.29s wall at
# --threads 3, object ~1.35 / 0.93, imports
# 0.10 / 0.14, cc -static-pie image 0.10,
# link 0.13 / 0.18 -- the rattle steps are a
# serial chain (~3.3 CPU) and bodies/object
# parallelize only ~1.3x. The C compiles are
# ~1.8 CPU total (duck_hot.c ~1.0, immintrin
# parse+opt; deflate ~0.46, sink ~0.18, scan
# ~0.14) and overlap that chain, so on a
# CPU-shared box they still add wall: a
# no-cc-compile pipeline measured 3.29s wall
# vs ~5.1-5.6s with cc under load ~5, and
# ~4.7s at load ~0.4. Total ~5.3 CPU; there
# is no free step left, only CPU cuts, and
# the measured ones are either opt-in or
# rejected: DUCK_RATTLE_CC=clang compiles
# duck_hot.c in ~0.94 CPU vs gcc ~1.02-1.28
# (product sha changes, c/README.md pins cc
# as the default, so not auto-selected);
# -fuse-ld=lld halves image-link CPU
# (0.089 -> 0.044, sha changes, not always
# installed); imports with only duck.rts is
# byte-identical today and saves ~0.04 CPU,
# but rattle link does NOT verify the image
# provides foreign symbols (probed: a renamed
# kernel symbol links clean), so dropping the
# std .rts inputs would silently break if std
# ever declares foreign fns -- kept. PCH for
# immintrin.h costs ~1.1 CPU to generate per
# build; --fuel 64/256 and
# --no-debug-assertions are byte-identical
# and CPU-neutral; MALLOC_ARENA_MAX neutral.
# Landed here, all byte-identical product:
#   * -pipe on the C compiles (verified same
#     .o sha for every c/*.c; no temp files).
#   * Default bodies/object --threads is
#     nproc-1 (min 1) instead of nproc: th4
#     was no faster than th3 in either step
#     (bodies 1.58 CPU / 1.42s wall vs th3
#     1.60 / 1.29; object 1.42/0.99 vs
#     1.35/0.93) and the pipeline CPU median
#     fell ~5.99 -> ~5.52 under load, wall
#     equal or better; one core is left for
#     the parallel cc jobs. DUCK_RATTLE_THREADS
#     still overrides exactly.
#   * The parallel cc compiles run under
#     `nice -n 5` when available, so they fill
#     spare CPU instead of competing with the
#     serial bodies/object chain (th3+nice
#     pipeline wall/CPU medians 5.05s/5.30 vs
#     th3 plain 5.23s/5.52 under load ~5;
#     equal at load ~0.4). The image link and
#     rattle steps keep normal priority.
# Remaining gap is structural: ~3.3 CPU of
# serial rattle steps plus ~1.8 CPU of cc on
# a shared-CPU box; resident incremental and
# the opt-in cache remain the fast paths.
#
# Batch 11 S7: re-measured on frozen HEAD
# 851aff6 in a snapshot tree (live src was
# being edited by sibling shards; load 0.6-3.6,
# interleaved rounds, warmup 1 + 4-5, CPU is
# the stable currency). Landed, byte-identical
# product (sha cfd4822c... before and after):
#   * Default bodies/object --threads is now
#     (nproc+1)/2 (4 vCPU -> 2, was nproc-1=3).
#     th2 vs th3 full build: wall median
#     3.67 vs 3.83, CPU 5.22 vs 5.47; per step
#     bodies th2 1.48 CPU/1.06 wall vs th3
#     1.66/1.15, object th2 1.26/0.90 vs th3
#     1.39/0.96. bodies/object parallelize
#     only ~1.3x, so the third thread mostly
#     burns steal/contended CPU on this box.
#     DUCK_RATTLE_THREADS still overrides
#     exactly; resident leaf unchanged (14ms
#     comment-only trigger, th2 resident 15ms,
#     so resident keeps compiler default).
# Ruling items, measured and NOT auto-selected
# (each changes product sha); all three are
# now explicit opt-ins below so a ruling is a
# default flip, not new plumbing:
#   * DUCK_RATTLE_CC=clang: full build wall
#     3.54 vs 3.79, CPU 4.91 vs 5.23 (th2,
#     interleaved), product -288B, sha
#     91b1dcfd...; kernel runtime harness
#     (synthetic): PBKDF2 120k x20 CPU
#     0.52 vs gcc 0.72 (-27%), AES-GCM same,
#     deflate -10%. Compile+runtime both win;
#     the cost is a second toolchain in the
#     acceptance path (c/README.md pins cc).
#   * DUCK_RATTLE_COPT=-O1 (gcc): cc CPU
#     1.83 -> 1.28 serial sum (-0.55; hot
#     1.06->0.88, deflate 0.47->0.26, scan
#     0.15->0.09, sink 0.20->0.12) but
#     deflate runtime 2.4x slower in harness
#     (0.147 vs 0.062 CPU, 50x1MiB); PBKDF2/
#     AES runtime unchanged. A per-file table
#     (deflate -O2, rest -O1) would save
#     ~0.32 CPU; scan/sink -O1 runtime
#     unmeasured. Not landed as default.
#   * DUCK_RATTLE_LD=lld: image link CPU
#     0.08 -> 0.04, product -1360B, sha
#     d728b162...; lld not always installed.
#   * imports with only duck.rts: 0.04 vs
#     0.09 CPU/wall, imports.o byte-identical
#     today, but link does not verify the
#     image provides foreign symbols (batch10
#     probe), so a future std foreign fn would
#     break silently. A sound variant (duck-
#     only imports, full imports verified in
#     parallel with the image link, redo image
#     on mismatch) saves ~0.04 wall at +0.04
#     CPU -- a loss in CPU currency on this
#     shared box, so not landed; priced here
#     for the ruling.
# Also re-probed, no gain: unity TU compile
# (gcc -O2 1.86 CPU vs 1.83 separate, serial
# wall worse), bodies iface subset std+core
# (CPU worse, bodies bytes differ), object
# RTG subset (fails), link RTS subset (fails),
# link --threads 4 (wall -0.02, CPU +0.04),
# LC_ALL=C / --search-depth 64 / --fuel 256 /
# --no-debug-assertions (byte-identical,
# CPU-neutral), parallel cache-hit hashing
# (hit stays ~0.05s, fork-bound).
# Structural floor after this batch: serial
# chain bodies ~1.05 + object ~0.90 + imports
# 0.09 + image 0.08 + link 0.12 wall at load
# ~1 (CPU ~2.9), cc 1.83 CPU in its shadow;
# one-shot ~3.7 wall / ~5.2 CPU th2 median
# under sibling-shard load. No step left that
# is both byte-identical and CPU-negative.
#
# Batch 13 S7: composition re-measured on
# frozen HEAD 8246ebf in a snapshot tree (6 C
# kernels now; sibling-shard load 0.5-14,
# interleaved rounds, CPU seconds are the
# stable currency, wait4 rusage per step):
# bodies 1.53-1.62, object 1.07 (th1) /
# 1.39 (th2) / 1.43 (th3), imports 0.10,
# cc 2.51 total (hot 1.36, deflate 0.46,
# sink 0.23, inflate 0.21, scan 0.14,
# fold 0.11 -- cc is now the largest block),
# image 0.04, link 0.08. Landed, product
# sha byte-identical (63a4ad42... before and
# after, snapshot):
#   * Asymmetric default threads: bodies
#     keeps (nproc+1)/2, object drops to
#     (nproc+1)/4 (4 vCPU: bodies 2, object
#     1). Object threading buys ~6% step wall
#     for +31% step CPU (spin/sync, measured
#     alone and with cc running); bodies
#     threading buys real wall. Full build
#     paired: CPU median 6.18 -> 5.94,
#     wall 5.02 -> 5.29 under load (noise
#     band; ~4.3 both at load ~0.5).
#     DUCK_RATTLE_THREADS still overrides
#     both steps exactly; resident keeps the
#     compiler default unless overridden.
#   * Temp dirs prefer /dev/shm when TMPDIR
#     is unset and >=256MiB is free there
#     (df-guarded, mktemp fallback to the
#     default). Intermediates peak ~32MB
#     (bodies 13.4 + rts 17.7 + image 1.0);
#     on this box /tmp is a 512M tmpfs that
#     sibling shards filled to 100% during
#     this batch and one-shot builds failed
#     ENOSPC rc=1 -- /dev/shm had 741M free.
#     The image is read, never executed, so
#     a noexec /dev/shm is fine. Explicit
#     TMPDIR always wins.
#   * --watch change poll is bash builtins
#     (globstar + -nt, 0.34ms) instead of a
#     find fork (2.06ms), so the poll sleep
#     drops 0.2 -> 0.05 at similar idle cost:
#     mean edit-detection latency ~100ms ->
#     ~25ms. Same mtime bound as before.
#   * Cache-hit path fork reduction (opt-in
#     path only): globstar file list instead
#     of find|sort|xargs, $(<file) instead of
#     cat, herestring instead of printf|pipe,
#     chmod only when the copy lost +x. The
#     hashed file list and order are
#     unchanged (verified SRC_HASH equal);
#     the key's threads component now names
#     both steps, so pre-batch13 entries miss
#     once. Hit 0.048 -> 0.045s median (hashing
#     ~30 files is the rest; fork cut is minor).
# Ruling items re-measured, NOT flipped
# (each changes product sha; opt-ins below
# unchanged): clang 23.1.8 is installed
# (/usr/local/bin/clang) -- cc sum 2.51 ->
# 2.21 (hot 1.36->1.01, deflate 0.46->0.38,
# but inflate 0.21->0.39), full build CPU
# 5.85 -> 5.48, wall 4.45 -> 4.17, product
# +16064B sha dfee97c8...; gcc -O1 cc sum
# 2.51 -> 1.59, full CPU 4.74, wall 3.78,
# product -7792B sha d357d788..., deflate
# runtime 2.4x slower (batch11, not
# re-measured); lld installed, image link
# 0.042 -> 0.029 CPU but full-build CPU
# neutral, product +2752B sha f7dd3fd4...;
# cache stays opt-in (hit ~0.04s class).
# Also priced, not landed: cc launch
# longest-first and nice 10/19 (wall/CPU
# gains at load 3-6 vanished at load ~0.5,
# all ~4.3s/5.7-5.8 CPU), cc concurrency
# cap, per-file mixed toolchain (ruling),
# needed-kernel selection for the main
# crate (src/ references all 12 kernel
# symbols, selects everything -- the win
# is in test/build_foreign.sh, landed
# there), cobj key batching (~30ms,
# cache-mode only).
#
# Batch 14 S5: composition re-measured (host
# steal made wall useless this batch -- 11-20s
# at load <1 -- CPU seconds paired interleaved
# are the readings): bodies th2 1.82, object
# th1 1.11, imports 0.09-0.10, cc 2.71 total
# (hot 1.41, deflate 0.54, sink 0.27, inflate
# 0.23, scan 0.15, fold 0.12 -- still the
# largest block), image 0.10, link 0.13.
# Landed, product sha byte-identical
# (7d552659... before and after):
#   * -fno-semantic-interposition on the C
#     compiles (here and build_foreign.sh).
#     The image is static-pie, so no defined
#     symbol can be interposed; the flag only
#     drops the compiler's interposition
#     bookkeeping. All six .o byte-identical
#     (gcc; clang scan.o too), paired CPU
#     hot 1.421 -> 1.407, deflate 0.528 ->
#     0.500. A future kernel whose codegen
#     the flag does change gets the direct
#     call the static-pie link would have
#     made anyway. gcc/clang both take it;
#     an exotic DUCK_RATTLE_CC that does not
#     will fail the C compile loudly.
#   * C-object cache keys batched, reused,
#     and unified with build_foreign.sh
#     (cache mode only; default path
#     untouched). Was: per file, key =
#     sha256sum(src+all hdrs)|sha256sum|cut
#     serially interleaved with the cc
#     launches (delaying them), recomputed
#     again per file in the store after the
#     join -- 36 forks, 0.064 CPU per key
#     set -- and build_foreign.sh used a
#     different key format, so the two
#     scripts never hit each other's
#     entries. Now one sha256sum over all
#     c/*.c, one over c/*.h, one meta hash
#     (cc+version+flags): key is the
#     composite cobj2-<meta>-<hdr>-<src>
#     filename, hit verification is one
#     sha256sum over the candidate .o set,
#     stores batch likewise, misses launch
#     before hit copies. Same inputs bound
#     as before; pre-batch14 cobj entries
#     miss once. build.sh at default
#     -O2 and build_foreign.sh now share
#     entries; a non-default COPT/CC keys
#     separately, as it must.
#   * Fork cuts: basename/dirname in
#     build_once/sync_shadow are bash
#     expansions; sync_shadow mkdir -p is
#     guarded by a builtin -d test (was a
#     fork per changed file per resident
#     trigger; leaf trigger shape
#     unchanged, no-change trigger ~2ms).
# Priced, not landed: direct ld image link
# (byte-identical image, CPU 0.101 -> 0.092,
# but crt path derivation forks eat it and
# hardcode distro layout); imports/link
# --threads 4 (CPU +0.02/+0.04, wall flat);
# bodies/object thread matrix and cc
# order/nice/cap full-build A/B drowned in
# host steal this batch (batch11/13
# verdicts stand); build --image still
# refused by the compiler, so the five
# process launches and .bodies/.rts
# re-reads stay. Ruling items unchanged
# and not flipped: clang/lld/-O1/cache
# default (batch13 prices stand).
# Structural floor unchanged: ~3.1 CPU
# serial rattle chain + 2.7 CPU cc in its
# shadow on 4 shared vCPU.
#
# Batch 15 S5: composition re-measured on a
# frozen snapshot (sibling shards editing src/
# live; load 3-10, CPU paired are the readings,
# wall is steal): bodies th2 1.77, object th1
# 1.09, imports 0.10, cc 2.68 (hot 1.41,
# deflate 0.47, sink 0.31, inflate 0.21,
# scan 0.18, fold 0.10), image 0.09, link
# 0.16; sequential sum 5.89 CPU, full build
# ~6.3-6.6 CPU. Landed, product sha
# byte-identical on the snapshot:
#   * Preamble fork cuts (they delay the cc
#     launches): dirname is a bash expansion,
#     and the /dev/shm free-space probe is one
#     stat -f instead of df|awk (50-run means
#     under load ~4: df|awk 8.1ms, stat 2.2ms,
#     dirname 1.8ms; df|awk remains the
#     fallback where stat -f is not GNU).
#     Same probe in build_foreign.sh (once)
#     and build-dev.sh (twice).
#   * Resident stub transform: mawk when
#     present (same awk program, output
#     byte-identical on every src file;
#     sealed.rt transform 11.4 -> 5.1ms/op
#     gawk vs mawk+index fast path, 20-run
#     means under load ~4), and the leftover-
#     extern check is an awk rule instead of
#     a second grep scan of the transformed
#     file (~2.2ms/op on sealed.rt). A bad
#     extern shape still refuses the fast
#     path exactly as before.
# Priced, not landed: cc flag bundles that
# keep every .o byte-identical today
# (-fno-ipa-cp-clone/-fno-unswitch-loops/
# -fno-peel-loops/-fno-tree-partial-pre/
# -fno-gcse-after-reload/-fno-ipa-bit-cp/
# -fno-ipa-pta, with or without -fpic/
# -fno-exceptions/-g0/-march=x86-64) --
# paired cc-sum CPU ratios scatter around
# 1.0 (medians 0.98/1.01, rounds 0.94-1.10),
# no positive evidence, and a future kernel
# could want those passes; GLIBC_TUNABLES
# hugetlb and MALLOC_ARENA_MAX=1 on cc
# (ratios ~1.04/1.01); bodies th3/th4
# (isolated CPU equal to th2, wall better
# alone, but full-build paired CPU ratio
# median 1.02 and wall noise -- the extra
# thread competes with the cc jobs);
# object th2 (+26% CPU, confirms th1);
# cc launch longest-first and cc
# concurrency caps 2/3 (full-build paired
# CPU ratios 1.02-1.05, wall noise; product
# sha unchanged in every variant, so these
# stay scheduling-only if a future ruling
# wants them). Ruling items unchanged and
# not flipped: clang/lld/-O1/cache default.
#
# Batch 16 S5: bodies default threads drop
# from (nproc+1)/2 to (nproc+3)/4 (4 vCPU:
# 2 -> 1, same as object since batch13).
# Batch11/13/15 compared bodies th2/th3/th4
# but never th1: isolated paired rounds on a
# frozen HEAD 88534e8 snapshot, bodies th1
# CPU median 1.626 vs th2 1.757 (paired
# ratios 1.066-1.108, bodies bytes
# identical) -- the second bodies thread
# mostly spins, like object's. Isolated step
# wall is ~25% worse, but in the full build
# the parallel cc jobs fill the cores the
# chain leaves, and on this shared-CPU box
# total CPU is the wall currency: 8
# interleaved full-build pairs, CPU ratio
# (th1/th2) 0.891-0.994 in every pair
# (median ~0.94, ~6.64 -> ~6.27 CPU), wall
# better in 6 of 8 pairs (median ratio
# ~0.97 under sibling-shard load), product
# sha byte-identical in all 16 builds. The
# formula still scales (8 vCPU -> 2, 16 ->
# 4); DUCK_RATTLE_THREADS overrides both
# steps exactly as before, resident keeps
# the compiler default, and the cache key
# already names both thread counts, so
# pre-batch16 entries miss once. Mirrored
# in test/build_foreign.sh. Priced, not
# landed: cc flag bundles keeping every .o
# byte-identical (14 more -fno-ipa-*/tree-*
# flags, paired cc-sum ratios 0.951-1.021,
# no positive evidence -- batch15 verdict
# stands); object --fuel 128/256 and
# bodies --no-debug-assertions (byte-
# identical, CPU-neutral paired, and fuel
# is a specialization cap a future crate
# could hit); bodies->object FIFO streaming
# (byte-identical .rts, CPU unchanged --
# object reads to EOF before codegen, so
# no overlap is bought, only pipe copies
# and failure modes); direct cc1+as instead
# of the cc driver (~10ms CPU per kernel,
# ~60ms total, but the cc1 line must be
# derived from `cc -###` specs parsing --
# distro-fragile, same class as batch14's
# rejected direct ld). Ruling items
# unchanged and not flipped:
# clang/lld/-O1/cache default; acceptance
# builds still compile everything, no
# opt-in cache involved.
#
# Batch 17 S4: composition re-measured on frozen
# HEAD 668daed in a snapshot tree (sibling-shard
# load 0.3-5, paired interleaved rounds, CPU+wall):
# bodies th1 1.65 CPU, object th1 1.16, imports
# 0.12, cc 2.98 total (hot 1.66, deflate 0.47,
# sink 0.33, inflate 0.22, scan 0.21, fold 0.10),
# image 0.09, link 0.14; full build wall med
# 4.78-5.12 / CPU ~6.37 in the quiet rounds.
# Landed, product sha byte-identical in every
# paired build (251859da... on the snapshot):
#   * immintrin-subset shadow compile. Parsing
#     <immintrin.h> alone costs ~0.45 CPU and
#     duck_hot.c is the largest cc job; it uses
#     only SSE2/SSSE3/SSE4.1/AES/PCLMUL/SHA-NI/
#     VAES/VPCLMULQDQ/AVX512F+BW+VL intrinsics.
#     A c/*.c file that includes <immintrin.h>
#     is compiled from a shadow copy in the
#     temp dir (same basename, -Ic for its own
#     header, #line back to the original) with
#     that include replaced by the subset
#     headers below. Isolated paired hot.c:
#     CPU med 1.635 -> 1.465 (ratios 0.87-0.96),
#     .o byte-identical; full build paired
#     6 rounds wall med ratio 0.907, CPU 0.935,
#     6/6 wins both. The subset headers guard
#     on _IMMINTRIN_H_INCLUDED (gcc internal);
#     clang rejects them, so a CC whose name
#     contains clang skips the transform, and
#     any subset compile failure (future kernel
#     using an intrinsic outside the subset, a
#     compiler that renames the guard) retries
#     the original source and only fails if
#     that fails -- a miss costs time, never
#     correctness, same shape as build_foreign
#     kernel selection. The cobj cache key meta
#     gains an imm-subset-v1 marker in both
#     scripts (entries miss once) so a future
#     subset-list change cannot serve a stale
#     object under an unchanged key.
#   * cc nice 5 -> 10. With bodies/object both
#     th1 the serial chain is one core and cc
#     is filler on the rest; deeper nice
#     protects the chain. Paired: nice19 vs
#     nice5 wall med 0.971 (CPU 0.982) on the
#     base tree, nice10 vs nice5 wall 0.957 /
#     CPU 0.991 on the subset tree (8 rounds),
#     nice10 vs nice19 wall 0.97. Batch13's
#     nice10/19 verdict was bodies-th2 era;
#     SCHED_IDLE (chrt -i) was re-priced and
#     rejected (wall med 1.09, cc tail starves
#     under sibling load), as were chain/cc
#     CPU affinity (wall med 0.83 but 2/6
#     rounds >1.3 -- pinning to a stolen vCPU
#     is a tail risk), hot-at-nice0/rest-10
#     (wall 0.963, CPU 1.014), bodies th2
#     (CPU med 1.025 -- batch16 verdict
#     stands) and duck-only imports (ceiling
#     ~0.07 wall isolated, full-build noise,
#     sound variant adds CPU -- batch11
#     verdict stands). Ruling items unchanged
#     and not flipped: clang/lld/-O1/cache
#     default; acceptance builds still compile
#     everything, no opt-in cache involved.
#
# Usage:
#   ./build.sh [OUT]                 one-shot build (default OUT=duck-rattle)
#   ./build.sh --incremental [OUT]   resident session: first build, then one
#                                    rebuild per stdin line, printing ok/failed
#   ./build.sh --watch [OUT]         resident session: rebuild on file change
#   ./build-dev.sh [OUT]             shorthand for --watch, OUT in /tmp
#
# A failed rebuild DELETES OUT until the next
# successful rebuild (one-shot failures delete
# OUT too). When stderr is a pipe, resident
# diagnostics may arrive after the `failed` line.
# Parallelism: bodies/object take --threads
# (defaults (nproc+3)/4 and (nproc+1)/4 --
# batch16 S5 / batch13 S7 above; `build`
# defaults to nproc, bodies/object to 1).
# Set
# DUCK_RATTLE_THREADS=N to override both
# exactly; product bytes do not depend on it.
# Temp dirs prefer /dev/shm (batch13 S7)
# unless TMPDIR is set.
#
# Two opt-in levers, both default OFF so plain
# ./build.sh is a full compile (acceptance /
# release evidence must use that, never a cache):
#   * DUCK_RATTLE_CACHE=1: content-hash cache.
#     One-shot: repeated identical builds hit a
#     sha-verified stored binary (~0.04s, batch5)
#     and do NOT compile. On a miss (and in
#     test/build_foreign.sh, and in resident
#     pipeline-fallback mode) the C objects are
#     also cached by content hash (C source +
#     c/*.h + cc version + flags, sha-verified
#     on hit), which is where build_foreign's
#     small test crates win -- cc is most of
#     their wall. Resident fast path compiles
#     no C at all. Cache dir:
#     ${DUCK_RATTLE_CACHE_DIR:-~/.cache/duck-rattle},
#     newest 16 whole-binary entries kept.
#   * DUCK_RATTLE_FUEL=0: dev-only. Skips
#     specialization/inlining: ~26% less compile
#     CPU but a ~2.2x bigger binary of unmeasured
#     runtime speed -- never ship or accept it.
#   * Ruling-item opt-ins (batch11 S7 above;
#     each changes product sha, none is the
#     default): DUCK_RATTLE_CC=clang,
#     DUCK_RATTLE_COPT=-O1 (kernel opt level;
#     deflate runtime 2.4x slower at -O1),
#     DUCK_RATTLE_LD=lld (image linker).
set -eu
# dirname as a bash expansion (batch15 S5
# header): one less fork before the cc launch.
case "$0" in
  */*) _dir="${0%/*}"; cd "${_dir:-/}" ;;
esac
MODE=""
case "${1:-}" in
  --incremental|--watch)
    MODE="$1"; shift
    echo "build.sh: $MODE resident dev session (Ctrl-C to stop);" \
         "product is a dev binary, release/acceptance still needs ./build.sh" >&2
    ;;
  --help|-h)
    echo "usage: $0 [--incremental|--watch] [OUT]" >&2
    exit 0
    ;;
esac
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
CC="${DUCK_RATTLE_CC:-cc}"
# Ruling-item opt-ins (batch11 S7 header):
# kernel opt level and image linker. Defaults
# are the pinned -O2 / cc's default linker;
# anything else changes product sha.
COPT="${DUCK_RATTLE_COPT:--O2}"
case "$COPT" in
  -O0|-O1|-O2|-O3|-Os|-Og) ;;
  *) echo "build.sh: DUCK_RATTLE_COPT must be -O0/-O1/-O2/-O3/-Os/-Og" >&2; exit 2 ;;
esac
# Kernel compile flags (batch14 S5 header for
# -fno-semantic-interposition). build_foreign.sh
# builds the identical array at -O2 so the two
# scripts share cobj cache entries.
CC_FLAGS=("$COPT" -pipe -fPIC -fno-semantic-interposition)
LD_FLAG=()
if [ -n "${DUCK_RATTLE_LD:-}" ]; then
  case "$DUCK_RATTLE_LD" in
    *[!a-zA-Z0-9._-]*) echo "build.sh: bad DUCK_RATTLE_LD" >&2; exit 2 ;;
  esac
  LD_FLAG=(-fuse-ld="$DUCK_RATTLE_LD")
fi
OUT="${1:-duck-rattle}"
# Asymmetric defaults (batch13 S7 / batch16
# S5 headers): bodies (nproc+3)/4, object
# (nproc+1)/4 -- extra bodies/object
# threads mostly spin (+8% / +31% step CPU);
# the parallel cc jobs fill the cores. The
# override sets both.
if [ -n "${DUCK_RATTLE_THREADS:-}" ]; then
  BODIES_TH="$DUCK_RATTLE_THREADS"
  OBJECT_TH="$DUCK_RATTLE_THREADS"
else
  _np="$(nproc 2>/dev/null || echo 2)"
  case "$_np" in *[!0-9]*|"") _np=2 ;; esac
  BODIES_TH=$(((_np + 3) / 4))
  OBJECT_TH=$(((_np + 1) / 4))
  [ "$BODIES_TH" -ge 1 ] || BODIES_TH=1
  [ "$OBJECT_TH" -ge 1 ] || OBJECT_TH=1
fi
# Temp base (batch13 S7 header): prefer
# /dev/shm when TMPDIR is unset and at least
# 256MiB is free there; explicit TMPDIR and
# small/absent /dev/shm keep mktemp's default.
# KiB available on $1, empty on failure. One
# stat -f fork instead of df|awk (batch15 S5
# header); %a is f_bavail, the same number
# df's Available column prints. Non-GNU stat
# falls back to df|awk.
free_kib() {
  local a="" s=""
  read -r a s <<< "$(stat -f -c '%a %S' "$1" 2>/dev/null)" || true
  case "$a:$s" in
    *[!0-9:]*|:*|*:)
      df -Pk "$1" 2>/dev/null | awk 'NR == 2 {print $4}' ;;
    *) echo $((a * s / 1024)) ;;
  esac
  return 0
}
TMP_BASE=""
if [ -z "${TMPDIR:-}" ] && [ -d /dev/shm ] && [ -w /dev/shm ]; then
  _free="$(free_kib /dev/shm)"
  case "$_free" in
    *[!0-9]*|"") ;;
    *) [ "$_free" -ge 262144 ] && TMP_BASE=/dev/shm ;;
  esac
fi
make_tmpdir() {
  local d
  if [ -n "$TMP_BASE" ]; then
    d="$(mktemp -d -p "$TMP_BASE" 2>/dev/null)" && { printf '%s\n' "$d"; return; }
  fi
  mktemp -d
}
make_tmpfile() {
  local f
  if [ -n "$TMP_BASE" ]; then
    f="$(mktemp -p "$TMP_BASE" 2>/dev/null)" && { printf '%s\n' "$f"; return; }
  fi
  mktemp
}
# cc compiles yield to the serial rattle chain
# (batch10 S6 header; nice 10 since batch17 S4);
# image link is not niced.
CC_NICE=()
command -v nice >/dev/null 2>&1 && CC_NICE=(nice -n 10)
# immintrin-subset shadow compile (batch17 S4
# header). Clang rejects the subset headers, so
# a clang-named CC compiles the original source;
# any other compiler that rejects the subset
# falls back per file at join time.
IMM_SUBSET=1
case "$CC" in *clang*) IMM_SUBSET=0 ;; esac
# mawk runs the stub transform ~2x faster than
# gawk on the large src files (batch15 S5
# header); same program, awk is the fallback.
AWK=awk
command -v mawk >/dev/null 2>&1 && AWK=mawk
FUEL=()
[ -n "${DUCK_RATTLE_FUEL:-}" ] && FUEL+=(--fuel "$DUCK_RATTLE_FUEL")
LC=(--library-crates core,os,global,access,alloc,heap,std)
IFACE=()
RTG=()
RTS=()
for n in core os global access alloc heap std; do
  IFACE+=(--interface "$P/$n.rti" --codegen-interface "$P/$n.rtc")
  RTG+=("$P/$n.rtg")
  RTS+=("$P/$n.rts")
done

# --- opt-in content-hash cache dir ---------------------------------------
CACHE_DIR=""
if [ "${DUCK_RATTLE_CACHE:-}" = "1" ]; then
  if command -v sha256sum >/dev/null && command -v stat >/dev/null; then
    CACHE_DIR="${DUCK_RATTLE_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/duck-rattle}"
    mkdir -p "$CACHE_DIR"
  else
    echo "build.sh: DUCK_RATTLE_CACHE=1 but sha256sum/stat missing; building uncached" >&2
  fi
fi
CC_VERSION=""
[ -n "$CACHE_DIR" ] && CC_VERSION="$("$CC" --version 2>/dev/null | head -n 1)"

# C object cache (opt-in only, see header). Key binds the C
# source, every c/*.h (conservative: any header may be
# included), the cc version line and the flags. A hit is
# sha-verified before use; a corrupt entry is a miss.
# Batch14 S5: keys for the whole c/*.c set are computed
# once per build_once (one sha256sum over the sources,
# one over the headers, one meta hash) as composite
# cobj2-<meta>-<hdr>-<src> filenames, hit verification
# and stores batch their sha256sum likewise, and
# build_foreign.sh derives identical keys at -O2.
# Recomputed per build_once, never cached across
# resident triggers, so a header edit rekeys.
declare -A COBJ_KEY=() COBJ_HIT=()
cobj_keys() { # $@ = c srcs; fills COBJ_KEY[src]
  COBJ_KEY=(); COBJ_HIT=()
  [ -n "$CACHE_DIR" ] && [ "$#" -gt 0 ] || return 0
  local hdrs=() meta hdr hash file
  shopt -s nullglob; hdrs=(c/*.h); shopt -u nullglob
  # imm-subset-v1: batch17 S4 header (the shadow
  # transform is part of what a cached .o means).
  meta="$(sha256sum <<< "$CC $CC_VERSION ${CC_FLAGS[*]} imm-subset-v1")"
  if [ "${#hdrs[@]}" -gt 0 ]; then
    hdr="$(sha256sum "${hdrs[@]}" | sha256sum)"
  else
    hdr="$(sha256sum <<< "")"
  fi
  while read -r hash file; do
    COBJ_KEY["$file"]="cobj2-${meta:0:32}-${hdr:0:32}-$hash"
  done < <(sha256sum "$@")
}
cobj_verify() { # $@ = c srcs; fills COBJ_HIT[src]=1 on verified hit
  [ -n "$CACHE_DIR" ] || return 0
  local bins=() owners=() s key bin hash file i
  local -A sums=()
  for s in "$@"; do
    key="${COBJ_KEY[$s]:-}"; [ -n "$key" ] || continue
    bin="$CACHE_DIR/$key.o"
    if [ -f "$bin" ] && [ -f "$CACHE_DIR/$key.sha" ]; then
      bins+=("$bin"); owners+=("$s")
    fi
  done
  [ "${#bins[@]}" -gt 0 ] || return 0
  while read -r hash file; do sums["$file"]="$hash"; done \
    < <(sha256sum "${bins[@]}")
  for i in "${!bins[@]}"; do
    key="${COBJ_KEY[${owners[$i]}]}"
    if [ "${sums[${bins[$i]}]:-}" = "$(<"$CACHE_DIR/$key.sha")" ]; then
      COBJ_HIT["${owners[$i]}"]=1
    fi
  done
}
cobj_fetch() { # $1=c src $2=obj out; 0 on verified hit
  [ -n "${COBJ_HIT[$1]:-}" ] || return 1
  cp --reflink=auto "$CACHE_DIR/${COBJ_KEY[$1]}.o" "$2"
}
cobj_store_all() { # $1.. = src obj pairs just compiled
  [ -n "$CACHE_DIR" ] && [ "$#" -gt 0 ] || return 0
  local srcs=() objs=() i key bin sum hash file
  local -A sums=()
  while [ "$#" -gt 0 ]; do srcs+=("$1"); objs+=("$2"); shift 2; done
  while read -r hash file; do sums["$file"]="$hash"; done \
    < <(sha256sum "${objs[@]}")
  for i in "${!srcs[@]}"; do
    key="${COBJ_KEY[${srcs[$i]}]:-}"
    [ -n "$key" ] && [ -n "${sums[${objs[$i]}]:-}" ] || continue
    bin="$CACHE_DIR/$key.o"; sum="$CACHE_DIR/$key.sha"
    cp --reflink=auto "${objs[$i]}" "$bin.tmp.$$" || continue
    printf '%s\n' "${sums[${objs[$i]}]}" > "$sum.tmp.$$"
    mv -f "$bin.tmp.$$" "$bin"
    mv -f "$sum.tmp.$$" "$sum"
  done
}

# Shadow copy of $1 at $2 with the immintrin
# include replaced by the subset headers the
# kernels actually use (batch17 S4 header);
# #line restores original diagnostics. The
# caller compiles $2 with -Ic (its own header)
# and retries $1 if that compile fails.
imm_subset() { # $1=src $2=shadow dst
  "$AWK" -v src="$1" '
    /^#[ \t]*include[ \t]*<immintrin\.h>[ \t]*$/ {
      print "#define _IMMINTRIN_H_INCLUDED"
      print "#include <x86gprintrin.h>"
      print "#include <xmmintrin.h>"
      print "#include <emmintrin.h>"
      print "#include <pmmintrin.h>"
      print "#include <tmmintrin.h>"
      print "#include <smmintrin.h>"
      print "#include <wmmintrin.h>"
      print "#include <avxintrin.h>"
      print "#include <avx2intrin.h>"
      print "#include <avx512fintrin.h>"
      print "#include <avx512vlintrin.h>"
      print "#include <avx512bwintrin.h>"
      print "#include <avx512vlbwintrin.h>"
      print "#include <shaintrin.h>"
      print "#include <vaesintrin.h>"
      print "#include <vpclmulqdqintrin.h>"
      printf "#line %d \"%s\"\n", NR + 1, src
      next
    }
    { print }
  ' "$1" > "$2"
}

# One full pipeline build into $OUT. The C compiles
# run in parallel with bodies/object/imports (no
# dependency between them) and join before the
# image link. On any failure $OUT is removed (a
# stale binary must not pass as this build's
# product) and the failing step's stderr is shown.
build_once() {
  local tmp rc=0 crc=0 i s obj base crc_i
  local srcs=() objs=() pids=() logs=() store=() xform=()
  tmp="$(make_tmpdir)"
  shopt -s nullglob; srcs=(c/*.c); shopt -u nullglob
  for s in "${srcs[@]}"; do
    base="${s##*/}"; base="${base%.c}"
    objs+=("$tmp/$base.o"); pids+=(""); logs+=("$tmp/cc-$base.log")
    xform+=("")
  done
  # immintrin includers get the subset shadow
  # (batch17 S4 header); one grep for the set.
  if [ "$IMM_SUBSET" = 1 ] && [ "${#srcs[@]}" -gt 0 ]; then
    while IFS= read -r s; do
      for i in "${!srcs[@]}"; do
        [ "${srcs[$i]}" = "$s" ] && xform[$i]=1
      done
    done < <(grep -lE '^#[[:space:]]*include[[:space:]]*<immintrin\.h>' \
               "${srcs[@]}" 2>/dev/null || true)
  fi
  if [ "${#srcs[@]}" -gt 0 ]; then
    cobj_keys "${srcs[@]}"
    cobj_verify "${srcs[@]}"
  fi
  # Launch compiles before copying cache hits, so
  # the longest cc starts as early as possible;
  # objs stay in glob order for the image link.
  for i in "${!srcs[@]}"; do
    [ -n "${COBJ_HIT[${srcs[$i]}]:-}" ] && continue
    if [ -n "${xform[$i]}" ]; then
      base="${srcs[$i]##*/}"
      imm_subset "${srcs[$i]}" "$tmp/$base"
      "${CC_NICE[@]}" "$CC" "${CC_FLAGS[@]}" -Ic -c "$tmp/$base" \
          -o "${objs[$i]}" >"${logs[$i]}" 2>&1 &
    else
      "${CC_NICE[@]}" "$CC" "${CC_FLAGS[@]}" -c "${srcs[$i]}" \
          -o "${objs[$i]}" >"${logs[$i]}" 2>&1 &
    fi
    pids[$i]="$!"
  done
  for i in "${!srcs[@]}"; do
    [ -n "${COBJ_HIT[${srcs[$i]}]:-}" ] || continue
    cobj_fetch "${srcs[$i]}" "${objs[$i]}" || {
      # Copy failed despite a verified hit (cache
      # raced away): compile it like a miss, from
      # the original source (no subset retry owed).
      xform[$i]=""
      "${CC_NICE[@]}" "$CC" "${CC_FLAGS[@]}" -c "${srcs[$i]}" \
          -o "${objs[$i]}" >"${logs[$i]}" 2>&1 &
      pids[$i]="$!"
    }
  done
  "$RATTLE" bodies --crate-name duck_rattle --threads "$BODIES_TH" \
      "${LC[@]}" "${IFACE[@]}" \
      --output "$tmp/duck.bodies" src/main.rt || rc=$?
  if [ "$rc" = 0 ]; then
    "$RATTLE" object --crate-name duck_rattle --threads "$OBJECT_TH" \
        "${FUEL[@]}" --output "$tmp/duck.rts" \
        "$tmp/duck.bodies" "${RTG[@]}" || rc=$?
  fi
  if [ "$rc" = 0 ]; then
    "$RATTLE" imports --crate-name duck_rattle \
        --output "$tmp/imports.o" \
        "$tmp/duck.rts" "${RTS[@]}" || rc=$?
  fi
  # Join the C compiles. On a rattle-step failure
  # kill them instead of waiting out cc; on success
  # collect each rc and show the log of any failure.
  for i in "${!srcs[@]}"; do
    [ -n "${pids[$i]}" ] || continue
    if [ "$rc" != 0 ]; then
      kill "${pids[$i]}" 2>/dev/null || true
      wait "${pids[$i]}" 2>/dev/null || true
    elif wait "${pids[$i]}"; then
      store+=("${srcs[$i]}" "${objs[$i]}")
    else
      crc_i=$?
      if [ -n "${xform[$i]}" ]; then
        # Subset shadow rejected (batch17 S4
        # header): retry the original source;
        # only its failure fails the build.
        echo "build.sh: immintrin-subset compile of ${srcs[$i]}" \
             "failed; retrying original source" >&2
        if "${CC_NICE[@]}" "$CC" "${CC_FLAGS[@]}" -c "${srcs[$i]}" \
             -o "${objs[$i]}" >"${logs[$i]}" 2>&1; then
          store+=("${srcs[$i]}" "${objs[$i]}")
          crc_i=0
        else
          crc_i=$?
          cat "${logs[$i]}" >&2
        fi
      else
        cat "${logs[$i]}" >&2
      fi
      [ "$crc_i" != 0 ] && crc="$crc_i"
    fi
  done
  # Batch-store whatever compiled, even if a
  # sibling cc failed (the old per-file store did
  # the same); a rattle-step failure killed the
  # cc jobs above and stores nothing.
  if [ "${#store[@]}" -gt 0 ]; then
    cobj_store_all "${store[@]}" || true
  fi
  [ "$rc" = 0 ] && rc="$crc"
  if [ "$rc" = 0 ]; then
    "$CC" "${LD_FLAG[@]}" -static-pie "$tmp/imports.o" "${objs[@]}" \
        -o "$tmp/image" || rc=$?
  fi
  if [ "$rc" = 0 ]; then
    "$RATTLE" link --crate-name duck_rattle --output "$OUT" \
        --unproved --image "$tmp/image" \
        "$tmp/duck.rts" "${RTS[@]}" || rc=$?
  fi
  rm -rf "$tmp"
  if [ "$rc" != 0 ]; then
    rm -f "$OUT"
    return "$rc"
  fi
}

# --- resident fast path: shadow src + stub kernels -----------------------
# Rewrite every top-level `unsafe extern "C" { ... }`
# block whose fns all end `-> i32;` into stub fns
# returning -1 (kernel refusal -> pure-Rattle
# fallback at every call site, c/README.md). Any
# other shape exits nonzero: the caller abandons
# the fast path for the full pipeline. Param names
# get a _ prefix so unused-param diagnostics stay
# quiet; a param shape the prefix rule misses is
# only a diagnostic, not a failure. An extern
# line outside a block that the block rule did
# not consume (indented, pub, no brace) is bad
# shape: batch15 S5 folded the old second grep
# of the output into that rule.
stub_transform() {
  "$AWK" '
    BEGIN { inb = 0; insig = 0; bad = 0 }
    !inb && index($0, "unsafe extern") == 0 { print; next }
    !inb && /^unsafe extern "C" \{[ \t]*$/ { inb = 1; next }
    inb && /^[ \t]*$/ { print; next }
    inb && /^[ \t]*\/\// { print; next }
    inb && !insig && /^[ \t]*(pub )?fn [A-Za-z_][A-Za-z0-9_]*\(/ {
      sub(/fn /, "unsafe fn ")
      if ($0 ~ /-> i32;[ \t]*$/) {
        sub(/-> i32;/, "-> i32 { -1 }"); print; next
      }
      if ($0 ~ /;[ \t]*$/) { bad = 1; next }
      insig = 1; print; next
    }
    inb && insig && /-> i32;[ \t]*$/ {
      sub(/-> i32;/, "-> i32 { -1 }"); insig = 0; print; next
    }
    inb && insig && /;[ \t]*$/ { bad = 1; next }
    inb && insig {
      if (match($0, /^[ \t]*[a-z_][a-z0-9_]*[ \t]*:/)) {
        # insert _ before the param name
        n = match($0, /[a-z_]/)
        $0 = substr($0, 1, n - 1) "_" substr($0, n)
      }
      print; next
    }
    inb && /^\}[ \t]*$/ { inb = 0; next }
    inb { bad = 1; next }
    /^[ \t]*(pub )?unsafe extern "C"/ { bad = 1 }
    { print }
    END { if (inb || insig || bad) exit 3 }
  ' "$1"
}

FAST=1
[ "${DUCK_RATTLE_DEV_PIPELINE:-}" = "1" ] && FAST=0
RES_STARTED=0
SHADOW=""; PRISTINE=""; WORK=""; STAMP=""

# Sync src/**/*.rt into the shadow (pristine copy
# for change detection, work copy with stubs).
# mtime-based with bash builtins only: a cmp/sha
# loop over 17 files measured 29-85ms under load,
# which would eat the leaf loop it feeds.
sync_shadow() {
  local f rel dir
  shopt -s globstar nullglob
  for f in src/**/*.rt; do
    rel="${f#src/}"
    if [ ! -e "$PRISTINE/src/$rel" ] || [ "$f" -nt "$PRISTINE/src/$rel" ]; then
      case "$rel" in */*) dir="${rel%/*}" ;; *) dir="." ;; esac
      # Builtin -d guard: mkdir -p was a fork per
      # changed file per trigger (batch14 S5).
      [ -d "$PRISTINE/src/$dir" ] || mkdir -p "$PRISTINE/src/$dir"
      [ -d "$WORK/src/$dir" ] || mkdir -p "$WORK/src/$dir"
      cp "$f" "$PRISTINE/src/$rel" || { shopt -u globstar nullglob; return 1; }
      if grep -qE '^[[:space:]]*(pub )?unsafe extern "C"' "$f"; then
        if ! stub_transform "$PRISTINE/src/$rel" > "$WORK/src/$rel.tmp"; then
          rm -f "$WORK/src/$rel.tmp"
          shopt -u globstar nullglob
          return 1
        fi
        mv "$WORK/src/$rel.tmp" "$WORK/src/$rel"
      else
        cp "$f" "$WORK/src/$rel" || { shopt -u globstar nullglob; return 1; }
      fi
    fi
  done
  for f in "$PRISTINE"/src/**/*.rt; do
    rel="${f#"$PRISTINE"/src/}"
    if [ ! -e "src/$rel" ]; then
      rm -f "$PRISTINE/src/$rel" "$WORK/src/$rel"
    fi
  done
  shopt -u globstar nullglob
}

stop_resident() {
  if [ "$RES_STARTED" = 1 ]; then
    kill "$RES_PID" 2>/dev/null || true
    wait "$RES_PID" 2>/dev/null || true
    RES_STARTED=0
  fi
  [ -n "$SHADOW" ] && rm -rf "$SHADOW"
  SHADOW=""; PRISTINE=""; WORK=""
}
resident_cleanup() {
  stop_resident
  [ -n "$STAMP" ] && rm -f "$STAMP"
  STAMP=""
}

start_resident() {
  local out_abs extra=()
  SHADOW="$(make_tmpdir)"
  PRISTINE="$SHADOW/pristine"; WORK="$SHADOW/work"
  mkdir -p "$PRISTINE/src" "$WORK/src"
  if ! sync_shadow; then
    rm -rf "$SHADOW"; SHADOW=""; PRISTINE=""; WORK=""
    return 1
  fi
  case "$OUT" in
    /*) out_abs="$OUT" ;;
    *) out_abs="$PWD/$OUT" ;;
  esac
  [ -n "${DUCK_RATTLE_THREADS:-}" ] && extra+=(--threads "$DUCK_RATTLE_THREADS")
  [ -n "${DUCK_RATTLE_FUEL:-}" ] && extra+=(--fuel "$DUCK_RATTLE_FUEL")
  coproc RES { "$RATTLE" build --incremental \
      --crate-name duck_rattle --output "$out_abs" --unproved \
      "${extra[@]}" "${LC[@]}" \
      core="$P/core.rti" \
      os="$P/os.rti,core" \
      global="$P/global.rti,core" \
      access="$P/access.rti,core,os" \
      alloc="$P/alloc.rti,core,global" \
      heap="$P/heap.rti,core,access,os" \
      std="$P/std.rti,core,access,alloc,global,heap,os" \
      duck_rattle="$WORK/src/main.rt,core,std"; }
  RES_STARTED=1
}

# One rebuild trigger, printing ok/failed. Fast
# path first; an unsupported extern shape (at
# startup or appearing mid-session) switches this
# and later triggers to the full pipeline. A
# resident compiler that dies reports failed for
# that trigger and pipeline after.
do_trigger() {
  local line
  if [ "$FAST" = 1 ]; then
    if [ "$RES_STARTED" = 0 ]; then
      if start_resident; then
        if IFS= read -r line <&"${RES[0]}"; then echo "$line"; return; fi
        echo failed; FAST=0; stop_resident; return
      fi
      FAST=0
      echo "build.sh: extern \"C\" shape has no i32-refusal stub;" \
           "resident falls back to full pipeline per trigger" >&2
    elif sync_shadow; then
      if printf '\n' >&"${RES[1]}" \
         && IFS= read -r line <&"${RES[0]}"; then
        echo "$line"; return
      fi
      echo failed; FAST=0; stop_resident; return
    else
      FAST=0; stop_resident
      echo "build.sh: extern \"C\" shape has no i32-refusal stub;" \
           "resident falls back to full pipeline per trigger" >&2
    fi
  fi
  if build_once; then echo ok; else echo failed; fi
}

if [ "$MODE" = "--incremental" ] || [ "$MODE" = "--watch" ]; then
  trap resident_cleanup EXIT
  trap 'resident_cleanup; exit 130' INT TERM
  if [ "$MODE" = "--incremental" ]; then
    do_trigger
    while IFS= read -r _line; do
      do_trigger
    done
  else
    STAMP="$(make_tmpfile)"
    while :; do
      touch "$STAMP"
      do_trigger
      # Builtin poll (batch13 S7 header): no
      # find fork, so 0.05s polls cost about
      # what 0.2s find polls did.
      while :; do
        _changed=0
        shopt -s globstar nullglob
        for _f in src/**/*.rt c/*.c c/*.h; do
          if [ "$_f" -nt "$STAMP" ]; then _changed=1; break; fi
        done
        shopt -u globstar nullglob
        [ "$_changed" = 1 ] && break
        sleep 0.05
      done
    done
  fi
  exit 0
fi

# --- one-shot, with opt-in whole-binary cache ----------------------------
if [ -z "$CACHE_DIR" ]; then
  build_once
  exit 0
fi

# S6 (batch4): the hit path is fork-bound on a loaded box, not hash-bound --
# one sha256sum per file set, no `cut` forks in the key path, compiler+std
# in a single memoized toolchain hash, reflink copies where allowed.
# Batch13 S7: builtin file list and reads (header above); the
# hashed set/order is unchanged, so SRC_HASH is unchanged.
memo_hash() {
  local fp memo tmp
  fp="$(stat -c '%n %s %y %i' "$@" | sha256sum)"; fp="${fp%% *}"
  memo="$CACHE_DIR/toolchain2-$fp"
  if [ -f "$memo" ]; then printf '%s\n' "$(<"$memo")"; return; fi
  tmp="$memo.tmp.$$"
  sha256sum "$@" | sha256sum > "$tmp"
  read -r fp _ < "$tmp"; printf '%s\n' "$fp" > "$tmp"
  mv -f "$tmp" "$memo"
  printf '%s\n' "$(<"$memo")"
}
STD_FILES=()
for n in core os global access alloc heap std; do
  for e in rti rtc rtg rts; do STD_FILES+=("$P/$n.$e"); done
done
# Hash this script by basename: we already cd'ed to its directory,
# and "$0" as given may not resolve from here (rattle/build.sh run
# from the repo root), which used to drop the script from the key.
# Script first, then c/ and src/ in glob order -- the same list
# the old find|sort|xargs pipeline produced for this tree.
SRC_FILES=("${0##*/}")
shopt -s globstar nullglob
for _f in c/**/* src/**/*; do
  case "$_f" in
    *.c|*.h|*.rt) [ -f "$_f" ] && SRC_FILES+=("$_f") ;;
  esac
done
shopt -u globstar nullglob
SRC_HASH="$(sha256sum "${SRC_FILES[@]}" | sha256sum)"
SRC_HASH="${SRC_HASH%% *}"
KEY="$(sha256sum <<< "$SRC_HASH
$(memo_hash "$RATTLE" "${STD_FILES[@]}")
threads=$BODIES_TH/$OBJECT_TH fuel=${DUCK_RATTLE_FUEL:-default} cc=$CC $CC_VERSION copt=$COPT ld=${DUCK_RATTLE_LD:-default}")"
KEY="${KEY%% *}"
BIN="$CACHE_DIR/$KEY.bin"
SUM="$CACHE_DIR/$KEY.sha"
if [ -f "$BIN" ] && [ -f "$SUM" ]; then
  STORED="$(sha256sum "$BIN")"; STORED="${STORED%% *}"
  if [ "$STORED" = "$(<"$SUM")" ]; then
    TMP_OUT="$OUT.cachetmp.$$"
    cp --reflink=auto "$BIN" "$TMP_OUT"
    [ -x "$TMP_OUT" ] || chmod +x "$TMP_OUT"
    mv -f "$TMP_OUT" "$OUT"
    echo "build.sh: cache hit $KEY (no compile ran; DUCK_RATTLE_CACHE=1)" >&2
    exit 0
  fi
fi
build_once
# Store atomically; concurrent identical builds store identical bytes
# (output is deterministic, verified S4), last rename wins.
TMP_BIN="$BIN.tmp.$$"
cp --reflink=auto "$OUT" "$TMP_BIN"
STORED="$(sha256sum "$TMP_BIN")"; printf '%s\n' "${STORED%% *}" > "$SUM.tmp.$$"
mv -f "$TMP_BIN" "$BIN"
mv -f "$SUM.tmp.$$" "$SUM"
# Keep the newest 16 entries; races here only drop a cache entry.
ls -t "$CACHE_DIR"/*.bin 2>/dev/null | tail -n +17 | while read -r old; do
  rm -f "$old" "${old%.bin}.sha"
done
