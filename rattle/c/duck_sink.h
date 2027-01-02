/* duck-rattle C build sink + sidecar entries
 * encode (batch 10 S1).
 *
 * The batch 9 C column scan (duck_scan.c) left
 * the per-token Rattle sink loop, the per-doc
 * posting flush and the sidecar entry encode as
 * the cjk/cjkpure build remainder. These kernels
 * take those three loops whole:
 *
 * duck_c_sink_column phase A consumes one scanned
 * column's flat records (duck_scan.h layout)
 * through a direct-mapped memo (key + length is
 * exact term identity up to eight bytes; a column
 * containing a longer token is refused whole,
 * before any state changes, and the Rattle sink
 * runs it exactly as before). Hits accumulate
 * positions in a flat touched table (first-seen
 * order, four inline positions plus a spill list
 * past four); misses are reported in first-seen
 * order for the caller to create/find the
 * postings slot (slot order stays first-seen),
 * patch the memo and the touched entry, and grow
 * the stamp array. Phase B (duck_c_sink_flush)
 * appends one Posting per touched term straight
 * into that term's entries Vec buffer when its
 * capacity allows and the position count is at
 * most four; terms needing growth or a Many
 * positions box are reported back (marked done
 * only once appended) for the caller to grow /
 * materialize in Rattle, then phase B runs again
 * for the remainder. Posting bytes written are
 * the Rattle struct's: the caller verifies the
 * Posting/Positions/slot/Vec layout once per
 * process before enabling either kernel and
 * falls back to the pure bodies on any mismatch,
 * on DUCK_RATTLE_C=0, or on any nonzero return.
 * Token stream, grouping, slot order, posting
 * order and sidecar bytes are unchanged; the
 * uni+bi semantic superset is untouched.
 *
 * duck_c_encode_entries writes the token
 * directory tail of the DUCKFTS6 blob (token
 * count, then per token: token bytes, entry
 * body length, group count, did-run groups with
 * position deltas) for a materialized-only index
 * whose tokens the caller has sorted, in one
 * pass behind placeholder length varints (the
 * pure encode's shape). Non-monotonic dids or
 * a negative/huge position delta refuse the
 * whole encode -- partial bytes may stand in
 * the output, which the caller discards before
 * running the crafted-entry grouping path in
 * fts.rt, keeping its exact bytes. A short
 * output buffer reports a grown capacity; the
 * caller reserves and retries from the start
 * (batch 15 S8: the roomy-output bound is
 * recomputed after generic Many/wide groups,
 * so a tight buffer that a generic group
 * over-consumed reports CAP instead of
 * letting later fast groups overrun it).
 *
 * Flat layouts (all caller-owned scratch, kept at
 * high-water capacity across columns; not
 * encoded, not observable):
 *   memo:    2 u64 per entry, MEMO_SLOTS entries
 *   l1:      3 u64 per entry, a small direct-
 *            mapped front cache (1024 entries in
 *            fts.rt) holding real-slot entries
 *            only, so the hot vocabulary probes
 *            cache-resident lines instead of the
 *            full memo; a miss falls through to
 *            the memo, whose answer fills it.
 *            The third word caches this column's
 *            stamp verdict (seq | touched_index
 *            << 32, batch 14 S1) so a repeat token
 *            skips the dependent stamp load; it is
 *            validated against the touched entry
 *            before use
 *            [key, len | slot_field << 32,
 *             seq | touched_index << 32]
 *            slot_field 0 = vacant,
 *            1..0x7fffffff = slot + 1,
 *            >= 0x80000000 = tentative touched
 *            index + 0x80000000 (this column's
 *            miss, patched by the caller)
 *   stamp:   1 u64 per postings slot
 *            [seq | touched_index << 32]
 *   touched: 4 u64 per distinct term this column
 *            [slot_field | count << 32,
 *             pos0 | pos1 << 32,
 *             pos2 | pos3 << 32,
 *             spill_head_plus1 | done << 32]
 *            slot_field is slot + 1 once patched
 *            (tentative form before), done is
 *            phase B's appended mark
 *   spill:   1 u64 per position past four
 *            [pos | next_plus1 << 32], a
 *            per-touched linked list, head is
 *            the latest position
 *   misses:  3 u64 per miss
 *            [rec_index, touched_index,
 *             memo_index]
 *   pending: 1 u64 per phase-B report
 *            [touched_index | reason << 32],
 *            reason 1 = entries Vec full,
 *            2 = positions count > 4 (Many)
 *
 * No malloc, no libm, no file IO (rattle/c
 * rules). Baseline x86-64, no ISA extensions:
 * these loops are hash probes and varint writes.
 */
#ifndef DUCK_SINK_H
#define DUCK_SINK_H

#include <stddef.h>
#include <stdint.h>

#define DUCK_SINK_OK 0
#define DUCK_SINK_REFUSE (-1) /* caller runs pure body;
                               * phase A long-token
                               * refusal rolls its
                               * cache writes back
                               * (batch 14 S1), so
                               * memo/stamp/l1 stay
                               * usable as before */
#define DUCK_SINK_CAP (-2)    /* scratch/output short */
#define DUCK_SINK_STATE (-3)  /* malformed scratch
                               * state; caller clears
                               * memo/stamp, then runs
                               * the pure body */

/* Phase A. recs holds rec_count scan records of
 * rec_stride u64 -- four (duck_scan.h full
 * record) or two (batch 16 S1 compact record:
 * [key, lo | len << 32 | arena << 63]; the sink
 * reads only key and len, masking the arena
 * bit, so both strides run the same loop; any
 * other stride returns DUCK_SINK_STATE).
 * pos_base is added to
 * the record index for positions. memo/stamp are
 * the persistent scratch above (stamp_len covers
 * every slot the memo can name; the caller grows
 * it after creating miss slots). touched/spill/
 * misses are this column's output scratch with
 * the given capacities (sufficient: touched and
 * misses rec_count entries, spill rec_count);
 * on DUCK_SINK_CAP the needed counts are in the
 * out parameters and no memo/stamp state has
 * been committed for the overflowing term -- in
 * practice the caller pre-sizes to rec_count and
 * this never fires. A token past eight bytes
 * returns DUCK_SINK_REFUSE after rolling back
 * this column's memo/stamp/l1 cache writes
 * (evicted cache entries are lost, as with any
 * eviction; touched/spill/misses are scratch
 * the caller discards). seq is this column's stamp
 * sequence (nonzero, advancing per column).
 * memo_slots/l1_slots must be powers of two
 * >= 2; NULL buffers, rec_count over
 * 0x7fffffff, or pos_base + rec_count wrapping
 * u32 return DUCK_SINK_STATE (batch 12 audit).
 */
int duck_c_sink_column(const uint64_t *recs,
                       size_t rec_count,
                       size_t rec_stride,
                       uint32_t pos_base,
                       uint32_t seq,
                       uint64_t *memo,
                       size_t memo_slots,
                       uint64_t *l1,
                       size_t l1_slots,
                       uint64_t *stamp,
                       size_t stamp_len,
                       uint64_t *touched,
                       size_t touched_cap,
                       uint64_t *spill,
                       size_t spill_cap,
                       uint64_t *misses,
                       size_t misses_cap,
                       size_t *out_touched,
                       size_t *out_spill,
                       size_t *out_misses);

/* Phase B. slots is the postings slot array:
 * slot_stride bytes per slot, the entries Vec
 * header (ptr, cap, len as u64s) at
 * entries_off within it; a Posting is 32 bytes
 * [did u32, col u32, positions tag u32,
 * pos[4] u32, pad u32]. Appends every touched
 * term not yet marked done whose entries Vec has
 * room and whose count is at most four, marking
 * it done; the rest are listed in pending
 * (pending_cap >= touched_count). Returns
 * DUCK_SINK_OK with *out_pending reports (0 =
 * column fully flushed), DUCK_SINK_REFUSE on a
 * malformed touched entry (nothing appended for
 * that entry; earlier appends stand, so the
 * caller must not re-run the pure sink for the
 * column -- refusal here is a layout/state bug
 * the caller's pre-checks exclude, see fts.rt).
 * NULL buffers and entries_off + 24 past
 * slot_stride also refuse (batch 12 audit).
 */
int duck_c_sink_flush(uint64_t *touched,
                      size_t touched_count,
                      const uint64_t *spill,
                      size_t spill_len,
                      unsigned char *slots,
                      size_t slot_count,
                      size_t slot_stride,
                      size_t entries_off,
                      uint32_t did,
                      uint32_t col,
                      uint64_t *pending,
                      size_t pending_cap,
                      size_t *out_pending);

/* Sidecar entries encode. directory holds
 * token_count entries of four u64
 * [term_ptr, term_len, entries_ptr,
 * entries_len] (batch 16 S1: the old six-word
 * entry's two unused scratch words are gone);
 * entries
 * are Posting structs as
 * above, with positions tag 5 (Many) holding a
 * Box<Vec<u32>> pointer at offset 16 whose Vec
 * header is (ptr, cap, len). out[0..out_cap] is
 * the blob buffer; writing starts at out_start
 * (the token-count varint). On DUCK_SINK_OK
 * *out_len is the new blob length. On
 * DUCK_SINK_CAP *out_len is the needed capacity;
 * partial bytes may stand in out past the
 * published length and are discarded by the
 * caller. On DUCK_SINK_REFUSE
 * (non-monotonic dids, negative/huge delta,
 * malformed positions tag, NULL buffers,
 * out_start past out_cap, term/entries length
 * overflow shapes) no length is published
 * and the caller runs the pure encode loop.
 */
int duck_c_encode_entries(uint64_t *directory,
                          size_t token_count,
                          unsigned char *out,
                          size_t out_cap,
                          size_t out_start,
                          size_t *out_len);

/* Sidecar checksum lane64 over payload parts
 * (batch 13 S1). The persist path checksums
 * count + head + blob pieces (~6MB on the cjk
 * build shape) with the pure Rattle Lane64
 * stream; ablation priced that at ~6% of the
 * cjkpure build CPU. This kernel is the same
 * four-lane recurrence, seeds, 32-byte block
 * fold, buffered-tail remainder and total-
 * length final mix as fts.rt Lane64/lane64_sub,
 * fed the parts in order, so the checksum
 * field and sidecar bytes are identical.
 * directory holds part_count entries of two
 * u64 [ptr, len]; the parts are read-only and
 * never retained. On DUCK_SINK_OK *out_lane
 * is the lane value. NULL directory/out_lane,
 * a NULL part pointer with nonzero length, or
 * a total length overflowing u64 refuse
 * (DUCK_SINK_REFUSE, nothing written) and the
 * caller runs the pure stream; rollback is
 * the shared DUCK_RATTLE_C=0. No malloc, no
 * IO, no layout reading, baseline x86-64. */
int duck_c_lane64_parts(const uint64_t *directory,
                        size_t part_count,
                        uint64_t *out_lane);

#endif
