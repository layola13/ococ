/* duck-rattle C build sink + sidecar entries
 * encode (batch 10 S1). See duck_sink.h for the
 * contract, flat layouts and fallback rules.
 */
#include "duck_sink.h"

#include <string.h>

#define TENTATIVE 0x80000000u

/* The memo hash build_memo_slot uses in fts.rt,
 * so eviction behaviour matches the Rattle sink
 * this replaces: Fibonacci spread of the pack8
 * key, top bits pick the entry. Batch 12 S1:
 * the spread and both table shifts are computed
 * once per token / column -- the per-call form
 * re-derived the shift with a loop over the
 * table size (16 iterations at 65536 memo slots,
 * 10 at 1024 L1 slots) and re-multiplied the
 * spread three times per token (memo, L1, next
 * prefetch), which was most of the sink's cost
 * on the cjk shape (micro sink ~30 -> ~11ms per
 * 20k-doc build). Entries picked, eviction and
 * bytes are unchanged. */
static uint64_t memo_mixed(uint64_t key) {
    return (key ^ (key >> 32)) *
           0x9e3779b97f4a7c15ULL;
}

int duck_c_sink_column(const uint64_t *recs,
                       size_t rec_count,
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
                       size_t *out_misses) {
    size_t n_touched = 0, n_spill = 0, n_misses = 0;
    size_t i;

    /* Batch 12 audit: slots == 1 made memo_at
     * shift by 64 (UB, UBSan-confirmed), and
     * NULL buffers crashed instead of refusing.
     * rec_count / positions are u32-shaped in
     * the flat layouts (tentative field, pos),
     * so refuse counts that would wrap them;
     * the caller clears memo/stamp on -3 and
     * runs the pure sink. */
    if (seq == 0 || memo_slots < 2 ||
        (memo_slots & (memo_slots - 1)) != 0 ||
        l1_slots < 2 ||
        (l1_slots & (l1_slots - 1)) != 0 ||
        memo == NULL || l1 == NULL ||
        (stamp == NULL && stamp_len != 0) ||
        (recs == NULL && rec_count != 0) ||
        (touched == NULL && touched_cap != 0) ||
        (spill == NULL && spill_cap != 0) ||
        (misses == NULL && misses_cap != 0) ||
        out_touched == NULL || out_spill == NULL ||
        out_misses == NULL ||
        rec_count > 0x7fffffffu ||
        (uint64_t)pos_base + rec_count > 0xffffffffULL) {
        return -3;
    }
    /* Refuse a column with a token past eight
     * bytes before touching any state: key +
     * length stops being exact identity there and
     * the Rattle group sink owns those columns. */
    for (i = 0; i < rec_count; i++) {
        if ((recs[4 * i + 1] >> 32) > 8) {
            return DUCK_SINK_REFUSE;
        }
    }
    {
        /* Table sizes are powers of two >= 2
         * (validated above), so the shifts are
         * in 1..63. */
        unsigned memo_shift =
            64 - (63 - __builtin_clzll(memo_slots));
        unsigned l1_shift =
            64 - (63 - __builtin_clzll(l1_slots));
    for (i = 0; i < rec_count; i++) {
        uint64_t key = recs[4 * i];
        uint32_t len = (uint32_t)(recs[4 * i + 1] >> 32);
        uint32_t pos = pos_base + (uint32_t)i;
        uint64_t mixed = memo_mixed(key);
        size_t at = (size_t)(mixed >> memo_shift) &
                    (memo_slots - 1);
        uint64_t *entry = &memo[2 * at];
        uint32_t field;
        size_t l1_at = (size_t)(mixed >> l1_shift) &
                       (l1_slots - 1);
        uint64_t *l1_entry = &l1[2 * l1_at];
        /* No next-token prefetch (batch 13 S1):
         * the batch-12 form prefetched the next
         * token's L1 entry, paying a second
         * memo_mixed multiply and a prefetch
         * issue per token for a 16KiB table that
         * stays cache-resident on the narrow
         * shapes and is direct-mapped thrash on
         * the wide ones. Paired C micro (process
         * CPU, best of 7, interleaved): sink
         * cjk-shape 9.9 -> 8.8ms per 20k docs,
         * wide-vocab sink 6.8-11 -> 6.3-6.5.
         * Entries picked and bytes unchanged. */
        if (l1_entry[0] == key &&
            (uint32_t)l1_entry[1] == len &&
            (uint32_t)(l1_entry[1] >> 32) != 0 &&
            (uint32_t)(l1_entry[1] >> 32) < TENTATIVE) {
            /* L1 hit: the hot vocabulary stays
             * cache-resident instead of probing
             * the 1MiB memo per token -- the memo
             * entry is not even read on this arm
             * (batch 12 S1; it was loaded and
             * discarded). The stamp check below
             * still decides touched reuse; slot
             * identity is the memo's. */
            entry = l1_entry;
            field = (uint32_t)(entry[1] >> 32);
        } else {
            field = (uint32_t)(entry[1] >> 32);
        }
        size_t ti;
        uint64_t *acc;
        uint32_t count;

        if (entry[0] == key &&
            (uint32_t)entry[1] == len && field != 0) {
            if (field >= TENTATIVE) {
                ti = field - TENTATIVE;
                if (ti >= n_touched) {
                    return -3;
                }
            } else {
                size_t slot = field - 1;
                uint64_t st;
                l1_entry[0] = key;
                l1_entry[1] = (uint64_t)len |
                              ((uint64_t)field << 32);
                if (slot >= stamp_len) {
                    return -3;
                }
                st = stamp[slot];
                if ((uint32_t)st == seq) {
                    ti = (size_t)(st >> 32);
                    if (ti >= n_touched) {
                        return -3;
                    }
                } else {
                    if (n_touched >= touched_cap) {
                        goto cap;
                    }
                    ti = n_touched++;
                    acc = &touched[4 * ti];
                    acc[0] = field;
                    acc[1] = 0;
                    acc[2] = 0;
                    acc[3] = 0;
                    stamp[slot] =
                        (uint64_t)seq |
                        ((uint64_t)ti << 32);
                }
            }
        } else {
            /* Miss: tentative touched entry, memo
             * points at it until the caller creates
             * the slot and patches both. */
            if (n_touched >= touched_cap ||
                n_misses >= misses_cap) {
                goto cap;
            }
            ti = n_touched++;
            acc = &touched[4 * ti];
            acc[0] = (uint64_t)(TENTATIVE + (uint32_t)ti);
            acc[1] = 0;
            acc[2] = 0;
            acc[3] = 0;
            entry[0] = key;
            entry[1] = (uint64_t)len |
                       ((uint64_t)(TENTATIVE +
                                   (uint32_t)ti)
                        << 32);
            misses[3 * n_misses] = i;
            misses[3 * n_misses + 1] = ti;
            misses[3 * n_misses + 2] = at;
            n_misses++;
        }
        acc = &touched[4 * ti];
        count = (uint32_t)(acc[0] >> 32);
        if (count < 2) {
            acc[1] |= (uint64_t)pos << (32 * count);
        } else if (count < 4) {
            acc[2] |= (uint64_t)pos << (32 * (count - 2));
        } else {
            if (n_spill >= spill_cap) {
                goto cap;
            }
            spill[n_spill] =
                (uint64_t)pos |
                ((uint64_t)(uint32_t)acc[3] << 32);
            acc[3] = (acc[3] & 0xffffffff00000000ULL) |
                     (uint64_t)(n_spill + 1);
            n_spill++;
        }
        acc[0] += 1ULL << 32;
    }
    }
    *out_touched = n_touched;
    *out_spill = n_spill;
    *out_misses = n_misses;
    return DUCK_SINK_OK;
cap:
    *out_touched = n_touched;
    *out_spill = n_spill;
    *out_misses = n_misses;
    return DUCK_SINK_CAP;
}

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
                      size_t *out_pending) {
    size_t n_pending = 0;
    size_t ti;
    (void)spill;
    (void)spill_len;
    /* Batch 12 audit: NULL / layout-shape
     * validation. entries_off + 24 must fit
     * the slot stride or the Vec header read
     * walks into the next slot; refusal here
     * is the documented layout-bug shape (the
     * caller's layout self-check excludes it). */
    if ((touched == NULL && touched_count != 0) ||
        (slots == NULL && slot_count != 0) ||
        (pending == NULL && pending_cap != 0) ||
        out_pending == NULL ||
        entries_off + 24 > slot_stride ||
        entries_off + 24 < entries_off) {
        return DUCK_SINK_REFUSE;
    }

    for (ti = 0; ti < touched_count; ti++) {
        uint64_t *acc;
        /* No next-term prefetch (batch 13 S1):
         * the old form loaded the next term's
         * Vec header (a dependent load chain)
         * and prefetched its posting tail per
         * posting. On the cjk shape the ~75 hot
         * tails are already cache-resident, and
         * on a cold-tail shape (45 random slots
         * of 20000) the prefetch still lost:
         * paired C micro flush narrow 8.8 ->
         * 7.0ms, wide 9.1 -> 7.5, cold-tail
         * 21-24 -> 19-21 per 20k docs. The
         * out-of-order core overlaps the tail
         * loads without the issue cost. Posting
         * order and bytes unchanged. */
        acc = &touched[4 * ti];
        uint32_t field = (uint32_t)acc[0];
        uint32_t count = (uint32_t)(acc[0] >> 32);
        unsigned char *vec;
        uint64_t ptr, cap, len;
        unsigned char *posting;
        uint32_t tag;

        if ((uint32_t)(acc[3] >> 32) != 0) {
            continue; /* done */
        }
        if (field == 0 || field >= TENTATIVE ||
            count == 0 || field - 1 >= slot_count) {
            return DUCK_SINK_REFUSE;
        }
        if (count > 4) {
            if (n_pending >= pending_cap) {
                return DUCK_SINK_CAP;
            }
            pending[n_pending++] =
                (uint64_t)ti | (2ULL << 32);
            continue;
        }
        vec = slots + (size_t)(field - 1) * slot_stride +
              entries_off;
        memcpy(&ptr, vec, 8);
        memcpy(&cap, vec + 8, 8);
        memcpy(&len, vec + 16, 8);
        if (len >= cap) {
            if (n_pending >= pending_cap) {
                return DUCK_SINK_CAP;
            }
            pending[n_pending++] =
                (uint64_t)ti | (1ULL << 32);
            continue;
        }
        if (ptr == 0 || len > (UINT64_MAX - ptr) / 32)
            return DUCK_SINK_REFUSE;
        posting = (unsigned char *)(uintptr_t)ptr +
                  (size_t)len * 32;
        tag = count;
        memcpy(posting, &did, 4);
        memcpy(posting + 4, &col, 4);
        memcpy(posting + 8, &tag, 4);
        memcpy(posting + 12, &acc[1], 8);
        memcpy(posting + 20, &acc[2], 8);
        memset(posting + 28, 0, 4);
        len++;
        memcpy(vec + 16, &len, 8);
        acc[3] |= 1ULL << 32;
    }
    *out_pending = n_pending;
    return DUCK_SINK_OK;
}

/* ---- sidecar entries encode ---- */

static size_t varint_len(uint64_t n) {
    size_t len = 1;
    while (n >= 128) {
        n >>= 7;
        len++;
    }
    return len;
}

static unsigned char *put_varint(unsigned char *out,
                                 uint64_t n) {
    while (n >= 128) {
        *out++ = (unsigned char)((n & 127) | 128);
        n >>= 7;
    }
    *out++ = (unsigned char)n;
    return out;
}

/* Positions of one Posting: tag at +8, inline
 * positions at +12, Many box pointer at +16
 * (Box<Vec<u32>>: Vec header ptr/cap/len).
 * Returns the count, or -1 on a malformed tag;
 * *pos_out points at the u32 positions. */
static int64_t posting_positions(
    const unsigned char *posting,
    const uint32_t **pos_out) {
    uint32_t tag;
    memcpy(&tag, posting + 8, 4);
    if (tag <= 4) {
        *pos_out = (const uint32_t *)(posting + 12);
        return tag;
    }
    if (tag == 5) {
        uint64_t box, ptr, len;
        memcpy(&box, posting + 16, 8);
        if (box == 0) {
            return -1;
        }
        memcpy(&ptr, (const void *)(uintptr_t)box, 8);
        memcpy(&len,
               (const unsigned char *)(uintptr_t)box + 16,
               8);
        if (ptr == 0 && len != 0)
            return -1;
        *pos_out = (const uint32_t *)(uintptr_t)ptr;
        return (int64_t)len;
    }
    return -1;
}

/* One token's entry body, single pass: groups
 * write behind placeholder body-length and
 * group-count varints sized from the entry
 * count (the pure encode's estimate), patched
 * in place or shifted by the width difference
 * when the estimate was off. Returns the body
 * length, -1 to refuse (non-monotonic did,
 * negative/huge position delta, malformed
 * positions; partial bytes may stand in out --
 * the caller discards the whole encode on
 * refusal), or -2 when the output bound would
 * be crossed (caller grows and retries from
 * the token directory start). */
static int64_t encode_body(const unsigned char *entries,
                           size_t entries_len,
                           unsigned char *out,
                           unsigned char *end) {
    size_t width_len =
        varint_len(entries_len * 8 + 16);
    size_t width_groups = varint_len(entries_len);
    unsigned char *groups_at;
    unsigned char *w;
    size_t i = 0;
    uint64_t n_groups = 0;
    uint32_t prev_did = 0;
    int have_prev = 0;

    if ((size_t)(end - out) < width_len + width_groups)
        return -2;
    groups_at = out + width_len;
    w = groups_at + width_groups;
    while (i < entries_len) {
        uint32_t did;
        size_t j = i;
        memcpy(&did, entries + 32 * i, 4);
        if (have_prev && did < prev_did) {
            return -1;
        }
        have_prev = 1;
        prev_did = did;
        /* Single-segment group fast path (batch
         * 12 S1; the build shape: one indexed
         * column, inline positions, single-byte
         * col/count/deltas -- the pure encode's
         * gbuf shape). Every condition is
         * checked before any write, so a miss
         * falls through to the generic group
         * writer below with w untouched; the
         * accepted subset's bytes and refusals
         * are the generic path's exactly (deltas
         * in 0..127 are inside its valid range,
         * tag 1..4 is the inline positions
         * layout posting_positions reads). */
        if (i + 1 >= entries_len ||
            memcmp(entries + 32 * (i + 1), &did,
                   4) != 0) {
            const unsigned char *posting =
                entries + 32 * i;
            uint32_t col, tag;
            memcpy(&col, posting + 4, 4);
            memcpy(&tag, posting + 8, 4);
            if (col < 128 && tag >= 1 && tag <= 4 &&
                (size_t)(end - w) >= 16) {
                const uint32_t *poss =
                    (const uint32_t *)(posting + 12);
                int ok = poss[0] < 128;
                uint32_t k;
                for (k = 1; ok && k < tag; k++)
                    ok = poss[k] >= poss[k - 1] &&
                         poss[k] - poss[k - 1] < 128;
                if (ok) {
                    n_groups++;
                    w = put_varint(w, did);
                    *w++ = 1;
                    *w++ = (unsigned char)col;
                    *w++ = (unsigned char)tag;
                    *w++ = (unsigned char)poss[0];
                    for (k = 1; k < tag; k++)
                        *w++ = (unsigned char)(
                            poss[k] - poss[k - 1]);
                    i++;
                    continue;
                }
            }
        }
        while (j < entries_len) {
            uint32_t d;
            memcpy(&d, entries + 32 * j, 4);
            if (d != did) {
                break;
            }
            j++;
        }
        n_groups++;
        if (w + 10 > end) {
            return -2;
        }
        w = put_varint(w, did);
        w = put_varint(w, j - i);
        for (; i < j; i++) {
            const unsigned char *posting =
                entries + 32 * i;
            uint32_t col;
            const uint32_t *poss;
            int64_t n_pos =
                posting_positions(posting, &poss);
            int64_t k;
            int64_t prev = 0;
            if (n_pos < 0) {
                return -1;
            }
            if ((uint64_t)n_pos >
                    (uint64_t)(end - w) / 4 ||
                (size_t)(end - w) < 10 + 4 * (size_t)n_pos) {
                return -2;
            }
            memcpy(&col, posting + 4, 4);
            w = put_varint(w, col);
            w = put_varint(w, (uint64_t)n_pos);
            for (k = 0; k < n_pos; k++) {
                int64_t v = k == 0
                                ? (int64_t)poss[k]
                                : (int64_t)poss[k] - prev;
                if (v < 0 || v >= (1 << 28)) {
                    return -1;
                }
                w = put_varint(w, (uint64_t)v);
                prev = poss[k];
            }
        }
    }
    {
        size_t groups_body = (size_t)(w - groups_at) -
                             width_groups;
        size_t actual_width_groups =
            varint_len(n_groups);
        size_t body_len =
            actual_width_groups + groups_body;
        size_t actual_width_len =
            varint_len(body_len);
        int64_t delta =
            (int64_t)(actual_width_len +
                      actual_width_groups) -
            (int64_t)(width_len + width_groups);
        if (delta != 0) {
            unsigned char *src =
                groups_at + width_groups;
            unsigned char *dst =
                out + actual_width_len +
                actual_width_groups;
            if (dst + groups_body > end) {
                return -2;
            }
            memmove(dst, src, groups_body);
            w = dst + groups_body;
        }
        put_varint(out, body_len);
        put_varint(out + actual_width_len, n_groups);
        return (int64_t)(w - out) -
               (int64_t)actual_width_len;
    }
}

int duck_c_encode_entries(uint64_t *directory,
                          size_t token_count,
                          unsigned char *out,
                          size_t out_cap,
                          size_t out_start,
                          size_t *out_len) {
    unsigned char *w;
    unsigned char *end;
    size_t t;

    /* Batch 12 audit: NULL and out_start /
     * length-overflow validation (a huge term
     * length wrapped the bound check into a
     * memcpy overrun shape). */
    if (out == NULL || out_len == NULL ||
        (directory == NULL && token_count != 0) ||
        out_start > out_cap)
        return DUCK_SINK_REFUSE;
    w = out + out_start;
    end = out + out_cap;
    if ((size_t)(end - w) < 10) {
        *out_len = out_cap > (size_t)-1 / 2 - 64
                       ? (size_t)-1
                       : out_cap * 2 + 64;
        return DUCK_SINK_CAP;
    }
    w = put_varint(w, token_count);
    for (t = 0; t < token_count; t++) {
        uint64_t *dir;
        int64_t body;
        if (t + 1 < token_count) {
            __builtin_prefetch(
                (const void *)(uintptr_t)
                    directory[6 * (t + 1) + 2],
                0, 1);
        }
        dir = &directory[6 * t];
        if ((dir[0] == 0 && dir[1] != 0) ||
            (dir[2] == 0 && dir[3] != 0) ||
            dir[3] > (uint64_t)((size_t)-1) / 32)
            return DUCK_SINK_REFUSE;
        if (dir[1] > (uint64_t)(end - w) ||
            (size_t)(end - w) < 10 + (size_t)dir[1]) {
            *out_len = out_cap > (size_t)-1 / 2 - 64
                           ? (size_t)-1
                           : out_cap * 2 + 64;
            return DUCK_SINK_CAP;
        }
        w = put_varint(w, dir[1]);
        memcpy(w, (const void *)(uintptr_t)dir[0],
               (size_t)dir[1]);
        w += dir[1];
        body = encode_body(
            (const unsigned char *)(uintptr_t)dir[2],
            (size_t)dir[3], w, end);
        if (body == -2) {
            *out_len = out_cap > (size_t)-1 / 2 - 64
                           ? (size_t)-1
                           : out_cap * 2 + 64;
            return DUCK_SINK_CAP;
        }
        if (body < 0) {
            return DUCK_SINK_REFUSE;
        }
        w += varint_len((uint64_t)body) +
             (size_t)body;
    }
    *out_len = (size_t)(w - out);
    return DUCK_SINK_OK;
}

/* ---- sidecar checksum lane64 over parts ---- */

/* One 32-byte block of the Lane64 recurrence
 * (fts.rt Lane64::block): four lanes, each
 * xor-then-multiply by the FNV prime. Loads
 * are memcpy so part pointers need no
 * alignment (blob slices start at arbitrary
 * offsets in the caller's buffers). */
static void lane64_block(uint64_t h[4],
                         const unsigned char *p) {
    int lane;
    for (lane = 0; lane < 4; lane++) {
        uint64_t w;
        memcpy(&w, p + 8 * lane, 8);
        h[lane] = (h[lane] ^ w) * 0x100000001b3ULL;
    }
}

int duck_c_lane64_parts(const uint64_t *directory,
                        size_t part_count,
                        uint64_t *out_lane) {
    uint64_t h[4] = {0xcbf29ce484222325ULL,
                     0x9e3779b97f4a7c15ULL,
                     0xc2b2ae3d27d4eb4fULL,
                     0x165667b19e3779f9ULL};
    unsigned char buf[32];
    size_t buf_len = 0;
    uint64_t total = 0;
    size_t part;

    if (out_lane == NULL ||
        (directory == NULL && part_count != 0)) {
        return DUCK_SINK_REFUSE;
    }
    /* Validate every part before folding any:
     * a refusal must leave *out_lane untouched
     * and the caller re-runs the pure stream
     * over the same parts. */
    for (part = 0; part < part_count; part++) {
        uint64_t len = directory[2 * part + 1];
        if (directory[2 * part] == 0 && len != 0) {
            return DUCK_SINK_REFUSE;
        }
        if (len > UINT64_MAX - total) {
            return DUCK_SINK_REFUSE;
        }
        total += len;
    }
    total = 0;
    for (part = 0; part < part_count; part++) {
        const unsigned char *data =
            (const unsigned char *)(uintptr_t)
                directory[2 * part];
        size_t len = (size_t)directory[2 * part + 1];
        total += len;
        if (buf_len > 0) {
            size_t take = 32 - buf_len;
            if (take > len) {
                take = len;
            }
            memcpy(buf + buf_len, data, take);
            buf_len += take;
            data += take;
            len -= take;
            if (buf_len == 32) {
                lane64_block(h, buf);
                buf_len = 0;
            }
        }
        while (len >= 32) {
            lane64_block(h, data);
            data += 32;
            len -= 32;
        }
        if (len > 0) {
            memcpy(buf, data, len);
            buf_len = len;
        }
    }
    {
        /* Lane64::finish: buffered tail folds
         * into lane 0 as 8-byte words then
         * bytes, lanes combine in order, total
         * length xors last. */
        uint64_t h0 = h[0];
        size_t i = 0;
        uint64_t mix;
        while (i + 8 <= buf_len) {
            uint64_t w;
            memcpy(&w, buf + i, 8);
            h0 = (h0 ^ w) * 0x100000001b3ULL;
            i += 8;
        }
        while (i < buf_len) {
            h0 = (h0 ^ buf[i]) * 0x100000001b3ULL;
            i++;
        }
        mix = (h0 ^ h[1]) * 0x100000001b3ULL;
        mix = (mix ^ h[2]) * 0x100000001b3ULL;
        mix = (mix ^ h[3]) * 0x100000001b3ULL;
        *out_lane = mix ^ total;
    }
    return DUCK_SINK_OK;
}
