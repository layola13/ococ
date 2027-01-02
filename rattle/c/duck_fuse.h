/* duck-rattle C fused scan+sink column build
 * (batch 17 S1).
 *
 * The cjk/cjkpure build remainder after batch
 * 16: duck_c_scan_u61_plain_compact writes two
 * u64 per token (~15MB of records per 20k-doc
 * build) and duck_c_sink_column then reads
 * every record back to probe the memo/L1 and
 * accumulate the touched table. This kernel
 * fuses the two passes for the fast non-porter
 * plain-unicode61 build arm: the scan's token
 * stream feeds the sink's memo/L1/stamp/
 * touched/spill/misses state directly, in the
 * same emission order, with the same lenq4
 * accounting, so grouping, slot order (misses
 * resolve in first-seen order in the caller),
 * posting order and sidecar bytes are the
 * two-pass form's exactly. The uni+bi CJK
 * semantic superset is untouched.
 *
 * Accepted subset is the scan's (duck_scan.h)
 * intersected with the sink's: plain-u61
 * subset text whose every token is at most
 * eight bytes (key + length is exact term
 * identity there). Anything else -- a scan
 * bail shape (2-byte sequence, non-CJK
 * codepoint, invalid/greedy UTF-8), a token
 * past eight bytes, or scratch the caller's
 * sufficient sizing excludes -- refuses the
 * whole column after rolling its cache writes
 * back (memo entries this column wrote are
 * cleared from the misses list, stamp entries
 * it wrote are cleared from the touched list,
 * the L1 front cache is cleared whole; cache
 * entries evicted by this column's misses are
 * lost, exactly as an eviction loses them --
 * the duck_sink.h phase-A refusal contract).
 * The caller then runs the two-pass scan+sink
 * (or the pure stream) from indistinguishable
 * cache state. Malformed scratch state
 * (DUCK_FUSE_STATE) is the layout-bug shape:
 * the caller clears memo/L1/stamp whole, as
 * for duck_c_sink_column's -3.
 *
 * Flat layouts are duck_sink.h's (memo 2 u64,
 * l1 3 u64 with the seq/ti third word, stamp
 * 1 u64, touched 4 u64, spill 1 u64), except
 * misses: [lo | len << 32 | arena << 63,
 * touched_index, memo_index] -- the token
 * bytes are at text[lo..lo+len], or
 * arena[lo..lo+len] for a folded ASCII word,
 * so the caller resolves the slot without a
 * scan record. Text past 2^31-1 bytes refuses
 * (the arena bit), as compact records do.
 * Sufficient scratch: touched and misses
 * text_len + 1 entries (tokens are at most
 * one per byte in the accepted subset --
 * unigram+bigram is two tokens per 3/4-byte
 * character), spill text_len + 1, arena
 * text_len bytes.
 *
 * No malloc, no libm, no file IO (rattle/c
 * rules). Baseline x86-64, no ISA extensions.
 * Rollback on the Rattle side is
 * OPENCODE_DUCK_FTS_CJK_CONST=off (the batch
 * 15 cjk-constants switch) or the shared
 * DUCK_RATTLE_C=0; any nonzero return also
 * falls back to the two-pass form.
 */
#ifndef DUCK_FUSE_H
#define DUCK_FUSE_H

#include <stddef.h>
#include <stdint.h>

#define DUCK_FUSE_OK 0
#define DUCK_FUSE_REFUSE (-1) /* rolled back; caller
                               * runs two-pass */
#define DUCK_FUSE_CAP (-2)    /* scratch short;
                               * rolled back */
#define DUCK_FUSE_STATE (-3)  /* malformed scratch;
                               * caller clears
                               * memo/l1/stamp */

/* Scan text[0..text_len] as one plain-u61
 * column and sink its tokens in the same pass.
 * cjk_seg_in is the open CJK segment carried
 * across columns; pos_base is the first
 * token's position; seq is this column's stamp
 * sequence (nonzero, advancing per column).
 * memo_slots/l1_slots must be powers of two
 * >= 2; stamp_len covers every slot the memo
 * can name. On DUCK_FUSE_OK the outputs hold
 * the token count, touched/spill/misses
 * counts, arena bytes used, the lenq4 units
 * delta and the outgoing CJK segment. On
 * refusal/cap the cache state is rolled back
 * as above and outputs are not published. */
int duck_c_scan_sink_column(
    const unsigned char *text, size_t text_len,
    int64_t cjk_seg_in, uint32_t pos_base,
    uint32_t seq, uint64_t *memo,
    size_t memo_slots, uint64_t *l1,
    size_t l1_slots, uint64_t *stamp,
    size_t stamp_len, uint64_t *touched,
    size_t touched_cap, uint64_t *spill,
    size_t spill_cap, uint64_t *misses,
    size_t misses_cap, unsigned char *arena,
    size_t arena_cap, size_t *out_count,
    size_t *out_touched, size_t *out_spill,
    size_t *out_misses, size_t *out_arena_len,
    int64_t *out_len_units_delta,
    int64_t *out_cjk_seg);

#endif
