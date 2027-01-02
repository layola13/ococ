/* duck-rattle C reload-fold kernel (batch 11 S8).
 *
 * The reload fold (first full op after daemon
 * start) materializes a lazy table: per segment it
 * ranged-reads the frame, verifies the frame
 * trailer lane64 plus the per-chunk lane64 table,
 * then decodes the 'S' compact segment into
 * Vec<Vec<Cell>>. Batch 10 left it at ~5.92ms on
 * the 20k corpus. Batch 11 priced the pieces
 * (warm, in-process, 20k rows / 3.7MB segment):
 * lane64 dual verify 0.63ms pure, parse+construct
 * 1.09ms pure of which construction (60k
 * allocations + text copies) is ~0.59ms warm and
 * ~4.9ms of the cold first fold (page faults +
 * allocator metadata; only ~6 mmaps, the arenas
 * are pre-mapped). That cold representation floor
 * cannot move inside this shard's scope: the
 * Rattle heap is not glibc malloc (probed
 * 2027-01-02: a C malloc'd buffer dropped as a
 * Rattle Vec segfaults, free() on a Rattle
 * allocation is an invalid pointer, and splitting
 * one big Rattle allocation into per-cell Vecs
 * segfaults on drop), so C cannot construct
 * Cell/text buffers the Rattle side could own and
 * allocation count cannot be split down. A C
 * compact-parse-to-descriptors kernel was built
 * and priced slower than the interleaved pure
 * decode (1.21 vs 1.09ms warm; descriptor
 * write+read traffic eats the parse walk), so it
 * was not landed.
 *
 * What lands is duck_c_lane64_dual: the fused
 * frame+chunk lane64 verification (db_persist.rt
 * lane64_frame_chunks / lane64_fold), same seeds,
 * lanes, combine and remainder assignment, so
 * both hash values and the chunk verdict are
 * identical (0.32 vs 0.63ms warm). chunk_bytes
 * == 0 selects the single whole-payload lane64
 * (chunk verdict 1). The caller only passes
 * chunk_bytes that are a multiple of 32 (its
 * existing fused-pass guard), which is what makes
 * chunk starts frame-lane aligned; anything else
 * is refused (-1) and the pure pass runs. A chunk
 * mismatch does not stop the pass: the frame hash
 * completes, because the caller reports the frame
 * checksum first.
 *
 * Invalid arguments (NULL out pointers, NULL
 * data with nonzero len, NULL stored with a
 * matching nonzero stored_len, chunk_bytes
 * not a multiple of 32, length overflow
 * shapes) return -1 and the pure pass runs
 * (batch 12 audit).
 *
 * Rollback is the shared DUCK_RATTLE_C=0, or
 * DUCK_RATTLE_FOLD_C=off for this kernel alone
 * (paired A/B pricing); the pure bodies stay in
 * db_persist.rt. No malloc, no IO, no layout
 * reading, so no layout self-check is needed.
 * File bytes never change: read-path only.
 */
#ifndef DUCK_FOLD_H
#define DUCK_FOLD_H

#include <stddef.h>
#include <stdint.h>

int32_t duck_c_lane64_dual(const uint8_t *data,
                           size_t len,
                           size_t chunk_bytes,
                           const uint8_t *stored,
                           size_t stored_len,
                           uint64_t *out_frame_hash,
                           int32_t *out_chunk_ok);

#endif
