/* duck-rattle C fused scan+sink column build
 * (batch 17 S1). See duck_fuse.h for the
 * contract. The scan half is duck_scan.c's
 * accepted subset and emission order; the sink
 * half is duck_sink.c phase A's memo/L1/stamp/
 * touched/spill/misses state machine; fusing
 * them removes the compact-record write+read
 * between the two passes and nothing else.
 * No malloc/libm/IO. */
#include "duck_fuse.h"

#include <string.h>

#define TENTATIVE 0x80000000u

typedef struct {
    /* sink state (duck_sink.h layouts) */
    uint64_t *memo;
    size_t memo_slots;
    unsigned memo_shift;
    uint64_t *l1;
    size_t l1_slots;
    unsigned l1_shift;
    uint64_t *stamp;
    size_t stamp_len;
    uint64_t *touched;
    size_t touched_cap;
    uint64_t *spill;
    size_t spill_cap;
    uint64_t *misses;
    size_t misses_cap;
    size_t n_touched;
    size_t n_spill;
    size_t n_misses;
    uint32_t seq;
    uint32_t pos;
    size_t count;
    /* scan state */
    const unsigned char *text;
    size_t text_len;
    unsigned char *arena;
    size_t arena_cap;
    size_t arena_len;
    int64_t units;
    int64_t seg;
} Fuse;

static uint64_t memo_mixed(uint64_t key) {
    return (key ^ (key >> 32)) *
           0x9e3779b97f4a7c15ULL;
}

/* One token into the sink state: duck_sink.c
 * phase A's per-record body with the record
 * fields (key, len, lo, arena) in hand instead
 * of loaded from a scan record. Returns
 * DUCK_FUSE_OK, DUCK_FUSE_REFUSE (token past
 * eight bytes), DUCK_FUSE_CAP (scratch short)
 * or DUCK_FUSE_STATE (malformed cache state);
 * refusal/cap leave the partial state for the
 * caller's rollback, state leaves it for the
 * caller's whole-cache clear -- the phase-A
 * contract either way. always_inline is
 * load-bearing, priced in the batch 17 micro:
 * left to the compiler's discretion the call
 * per token made the fused pass slower than
 * the two-pass form it replaces (the record
 * traffic it saves is L1-resident per column);
 * inlined, scan+sink per 20k-doc cjkpure
 * column set is ~7.2ms against ~7.9ms
 * two-pass. */
static __attribute__((always_inline)) inline int
sink_token(Fuse *f, uint64_t key,
                      uint32_t len, uint32_t lo,
                      uint32_t arena_flag) {
    uint32_t pos;
    uint64_t mixed;
    size_t l1_at;
    uint64_t *l1_entry;
    uint64_t l1_w1;
    uint32_t field;
    size_t ti;
    uint64_t *acc;

    if (len > 8)
        return DUCK_FUSE_REFUSE;
    pos = f->pos++;
    f->count += 1;
    mixed = memo_mixed(key);
    l1_at = (size_t)(mixed >> f->l1_shift) &
            (f->l1_slots - 1);
    l1_entry = &f->l1[3 * l1_at];
    l1_w1 = l1_entry[1];
    field = (uint32_t)(l1_w1 >> 32);
    if (l1_entry[0] == key &&
        (uint32_t)l1_w1 == len &&
        field - 1 < TENTATIVE - 1) {
        uint64_t seq_w = l1_entry[2];
        if ((uint32_t)seq_w == f->seq) {
            ti = (size_t)(seq_w >> 32);
            if (ti >= f->n_touched ||
                field - 1 >= f->stamp_len ||
                (uint32_t)f->touched[4 * ti] != field)
                return DUCK_FUSE_STATE;
        } else {
            size_t slot = field - 1;
            uint64_t st;
            if (slot >= f->stamp_len)
                return DUCK_FUSE_STATE;
            st = f->stamp[slot];
            if ((uint32_t)st == f->seq) {
                ti = (size_t)(st >> 32);
                if (ti >= f->n_touched)
                    return DUCK_FUSE_STATE;
                l1_entry[2] = (uint64_t)f->seq |
                              ((uint64_t)ti << 32);
            } else {
                if (f->n_touched >= f->touched_cap)
                    return DUCK_FUSE_CAP;
                ti = f->n_touched++;
                acc = &f->touched[4 * ti];
                acc[0] = (uint64_t)field |
                         (1ULL << 32);
                acc[1] = pos;
                acc[2] = 0;
                acc[3] = 0;
                f->stamp[slot] =
                    (uint64_t)f->seq |
                    ((uint64_t)ti << 32);
                l1_entry[2] = (uint64_t)f->seq |
                              ((uint64_t)ti << 32);
                return DUCK_FUSE_OK;
            }
        }
    } else {
        size_t at = (size_t)(mixed >> f->memo_shift) &
                    (f->memo_slots - 1);
        uint64_t *entry = &f->memo[2 * at];
        uint64_t e_w1 = entry[1];
        field = (uint32_t)(e_w1 >> 32);
        if (entry[0] == key &&
            (uint32_t)e_w1 == len && field != 0) {
            if (field >= TENTATIVE) {
                ti = field - TENTATIVE;
                if (ti >= f->n_touched)
                    return DUCK_FUSE_STATE;
            } else {
                size_t slot = field - 1;
                uint64_t st;
                l1_entry[0] = key;
                l1_entry[1] = (uint64_t)len |
                              ((uint64_t)field << 32);
                if (slot >= f->stamp_len)
                    return DUCK_FUSE_STATE;
                st = f->stamp[slot];
                if ((uint32_t)st == f->seq) {
                    ti = (size_t)(st >> 32);
                    if (ti >= f->n_touched)
                        return DUCK_FUSE_STATE;
                    l1_entry[2] =
                        (uint64_t)f->seq |
                        ((uint64_t)ti << 32);
                } else {
                    if (f->n_touched >=
                        f->touched_cap)
                        return DUCK_FUSE_CAP;
                    ti = f->n_touched++;
                    acc = &f->touched[4 * ti];
                    acc[0] = (uint64_t)field |
                             (1ULL << 32);
                    acc[1] = pos;
                    acc[2] = 0;
                    acc[3] = 0;
                    f->stamp[slot] =
                        (uint64_t)f->seq |
                        ((uint64_t)ti << 32);
                    l1_entry[2] =
                        (uint64_t)f->seq |
                        ((uint64_t)ti << 32);
                    return DUCK_FUSE_OK;
                }
            }
        } else {
            if (f->n_touched >= f->touched_cap ||
                f->n_misses >= f->misses_cap)
                return DUCK_FUSE_CAP;
            ti = f->n_touched++;
            acc = &f->touched[4 * ti];
            acc[0] = (uint64_t)(TENTATIVE +
                                (uint32_t)ti) |
                     (1ULL << 32);
            acc[1] = pos;
            acc[2] = 0;
            acc[3] = 0;
            entry[0] = key;
            entry[1] = (uint64_t)len |
                       ((uint64_t)(TENTATIVE +
                                   (uint32_t)ti)
                        << 32);
            f->misses[3 * f->n_misses] =
                (uint64_t)lo |
                ((uint64_t)len << 32) |
                ((uint64_t)arena_flag << 63);
            f->misses[3 * f->n_misses + 1] = ti;
            f->misses[3 * f->n_misses + 2] = at;
            f->n_misses++;
            return DUCK_FUSE_OK;
        }
    }
    /* Repeat occurrence: append the position. */
    acc = &f->touched[4 * ti];
    {
        uint64_t a0 = acc[0];
        uint32_t count = (uint32_t)(a0 >> 32);
        if (count < 4) {
            acc[1 + (count >> 1)] |=
                (uint64_t)pos << ((count & 1) * 32);
        } else {
            if (f->n_spill >= f->spill_cap)
                return DUCK_FUSE_CAP;
            f->spill[f->n_spill] =
                (uint64_t)pos |
                ((uint64_t)(uint32_t)acc[3] << 32);
            acc[3] = (acc[3] &
                      0xffffffff00000000ULL) |
                     (uint64_t)(f->n_spill + 1);
            f->n_spill++;
        }
        acc[0] = a0 + (1ULL << 32);
    }
    return DUCK_FUSE_OK;
}

/* Roll the column's cache writes back: memo
 * entries it wrote (the misses list names
 * them) and stamp entries it wrote (the
 * touched list names their slots, seq-tagged)
 * are cleared, the L1 is cleared whole.
 * Identical to duck_sink.c's long-token
 * refusal rollback. */
static void rollback(Fuse *f) {
    size_t mi, ti;
    for (mi = 0; mi < f->n_misses; mi++) {
        size_t at = (size_t)f->misses[3 * mi + 2];
        if (at < f->memo_slots) {
            f->memo[2 * at] = 0;
            f->memo[2 * at + 1] = 0;
        }
    }
    for (ti = 0; ti < f->n_touched; ti++) {
        uint32_t field =
            (uint32_t)f->touched[4 * ti];
        if (field != 0 && field < TENTATIVE &&
            field - 1 < f->stamp_len &&
            (uint32_t)f->stamp[field - 1] == f->seq)
            f->stamp[field - 1] = 0;
    }
    memset(f->l1, 0,
           f->l1_slots * 3 * sizeof(uint64_t));
}

/* pack8 helpers, duck_scan.c's forms. */
static uint64_t pack8(const unsigned char *bytes,
                      size_t len, size_t avail) {
    uint64_t key = 0;
    size_t n = len < 8 ? len : 8;
    size_t i;
    if (avail >= 8) {
        uint64_t w;
        memcpy(&w, bytes, 8);
        w = __builtin_bswap64(w);
        if (n < 8)
            w &= (~(uint64_t)0) << (8 * (8 - n));
        return w;
    }
    for (i = 0; i < n; i++)
        key = (key << 8) | (uint64_t)bytes[i];
    return key << (8 * (8 - n));
}

static uint64_t pack8_folded_ascii(
    const unsigned char *bytes, size_t len) {
    uint64_t key = 0;
    size_t n = len < 8 ? len : 8;
    size_t i;
    for (i = 0; i < n; i++) {
        unsigned char b = bytes[i];
        if (b >= 'A' && b <= 'Z')
            b = (unsigned char)(b + 32);
        key = (key << 8) | (uint64_t)b;
    }
    return key << (8 * (8 - n));
}

/* Flush the open ASCII word text[lo..hi] into
 * the sink, with emit_build's lenq4 word
 * accounting (a pending CJK segment closes,
 * then four units). A word past eight bytes
 * refuses before any arena copy; arena short
 * of the folded copy is CAP. */
static int flush_word(Fuse *f, size_t lo,
                      size_t hi, int upper) {
    size_t len = hi - lo;
    if (len > 8)
        return DUCK_FUSE_REFUSE;
    if (f->seg > 0) {
        f->units += 4;
        f->seg = 0;
    }
    f->units += 4;
    if (!upper)
        return sink_token(
            f, pack8(f->text + lo, len,
                     f->text_len - lo),
            (uint32_t)len, (uint32_t)lo, 0);
    {
        size_t off = f->arena_len;
        size_t i;
        if (off + len > f->arena_cap)
            return DUCK_FUSE_CAP;
        for (i = 0; i < len; i++) {
            unsigned char b = f->text[lo + i];
            if (b >= 'A' && b <= 'Z')
                b = (unsigned char)(b + 32);
            f->arena[off + i] = b;
        }
        f->arena_len += len;
        return sink_token(
            f, pack8_folded_ascii(f->text + lo, len),
            (uint32_t)len, (uint32_t)off, 1);
    }
}

/* is_cjk classification, duck_scan.c's
 * cjk_class exactly: 1 token chunk,
 * 0 separator, -1 not CJK (refuse). */
static int cjk_class(uint32_t cp) {
    if (cp >= 0x4e00 && cp <= 0x9fff)
        return 1;
    if (cp >= 0x3400 && cp <= 0x4dbf)
        return 1;
    if (cp >= 0x3040 && cp <= 0x30ff) {
        if ((cp >= 0x3099 && cp <= 0x309c) ||
            cp == 0x30a0 || cp == 0x30fb)
            return 0;
        return 1;
    }
    if (cp >= 0xac00 && cp <= 0xd7a3)
        return 1;
    if (cp >= 0x1100 && cp <= 0x11ff)
        return 1;
    if (cp >= 0x2e80 && cp <= 0x303e) {
        if (cp == 0x2e9a ||
            (cp >= 0x2ef4 && cp <= 0x2eff) ||
            (cp >= 0x2fd6 && cp <= 0x2fef) ||
            (cp >= 0x2ffc && cp <= 0x2fff) ||
            (cp >= 0x3005 && cp <= 0x3007) ||
            (cp >= 0x3021 && cp <= 0x3029) ||
            (cp >= 0x3031 && cp <= 0x3035) ||
            (cp >= 0x3038 && cp <= 0x303c))
            return 1;
        return 0;
    }
    if ((cp >= 0x3105 && cp <= 0x312f) ||
        (cp >= 0x3130 && cp <= 0x318f) ||
        (cp >= 0x31a0 && cp <= 0x31bf) ||
        (cp >= 0x31f0 && cp <= 0x31ff) ||
        (cp >= 0xa960 && cp <= 0xa97f) ||
        (cp >= 0xd7b0 && cp <= 0xd7fb) ||
        (cp >= 0xf900 && cp <= 0xfaff) ||
        (cp >= 0xff66 && cp <= 0xff9d) ||
        (cp >= 0x20000 && cp <= 0x2a6df) ||
        (cp >= 0x2a700 && cp <= 0x2ceaf) ||
        (cp >= 0x2f800 && cp <= 0x2fa1f))
        return 1;
    return -1;
}

static int scan_sink(Fuse *f) {
    const unsigned char *text = f->text;
    size_t text_len = f->text_len;
    size_t i = 0;
    size_t word_lo = (size_t)-1;
    int word_upper = 0;
    size_t prev_lo = 0;
    size_t prev_len = 0;
    uint64_t prev_key = 0;
    int have_prev = 0;
    int rc;

    while (i < text_len) {
        unsigned char b0 = text[i];
        if (b0 < 0x80) {
            if ((unsigned)((b0 | 32) - 'a') <= 25u ||
                (unsigned)(b0 - '0') <= 9u) {
                size_t lo = i;
                int upper = 0;
                have_prev = 0;
                while (i < text_len) {
                    unsigned char b = text[i];
                    if (b >= 'A' && b <= 'Z')
                        upper = 1;
                    else if (!((b >= 'a' && b <= 'z') ||
                               (b >= '0' && b <= '9')))
                        break;
                    i++;
                }
                if (word_lo == (size_t)-1) {
                    word_lo = lo;
                    word_upper = upper;
                } else {
                    word_upper |= upper;
                }
                continue;
            }
            if (word_lo != (size_t)-1) {
                rc = flush_word(f, word_lo, i,
                                word_upper);
                if (rc != DUCK_FUSE_OK)
                    return rc;
                word_lo = (size_t)-1;
            }
            have_prev = 0;
            i++;
            continue;
        }
        /* Han fast run, duck_scan.c's shape:
         * peeled first character (the previous
         * chunk may be a generic CJK chunk of
         * length 3 or 4), then the steady loop
         * whose previous chunk is the Han chunk
         * at i-3. Each character sinks its
         * bigram then its unigram; seg counts
         * unigrams. */
        if (b0 >= 0xe4 && b0 <= 0xe9 &&
            i + 2 < text_len) {
            unsigned char b1 = text[i + 1];
            unsigned char b2 = text[i + 2];
            if ((b1 & 0xc0) == 0x80 &&
                (b2 & 0xc0) == 0x80 &&
                !(b0 == 0xe4 && b1 < 0xb8) &&
                (i + 3 >= text_len ||
                 (text[i + 3] & 0xc0) != 0x80)) {
                uint64_t uni_key;
                if (word_lo != (size_t)-1) {
                    rc = flush_word(f, word_lo, i,
                                    word_upper);
                    if (rc != DUCK_FUSE_OK)
                        return rc;
                    word_lo = (size_t)-1;
                }
                uni_key = ((uint64_t)b0 << 56) |
                          ((uint64_t)b1 << 48) |
                          ((uint64_t)b2 << 40);
                if (have_prev) {
                    rc = sink_token(
                        f,
                        prev_key |
                            (uni_key >>
                             (8 * prev_len)),
                        (uint32_t)(i + 3 - prev_lo),
                        (uint32_t)prev_lo, 0);
                    if (rc != DUCK_FUSE_OK)
                        return rc;
                }
                rc = sink_token(f, uni_key, 3,
                                (uint32_t)i, 0);
                if (rc != DUCK_FUSE_OK)
                    return rc;
                f->seg += 1;
                prev_lo = i;
                prev_len = 3;
                prev_key = uni_key;
                have_prev = 1;
                i += 3;
                while (i + 2 < text_len) {
                    b0 = text[i];
                    if (b0 < 0xe4 || b0 > 0xe9)
                        break;
                    b1 = text[i + 1];
                    b2 = text[i + 2];
                    if ((b1 & 0xc0) != 0x80 ||
                        (b2 & 0xc0) != 0x80 ||
                        (b0 == 0xe4 && b1 < 0xb8) ||
                        (i + 3 < text_len &&
                         (text[i + 3] & 0xc0) == 0x80))
                        break;
                    uni_key =
                        ((uint64_t)b0 << 56) |
                        ((uint64_t)b1 << 48) |
                        ((uint64_t)b2 << 40);
                    rc = sink_token(
                        f, prev_key | (uni_key >> 24),
                        6, (uint32_t)(i - 3), 0);
                    if (rc != DUCK_FUSE_OK)
                        return rc;
                    rc = sink_token(f, uni_key, 3,
                                    (uint32_t)i, 0);
                    if (rc != DUCK_FUSE_OK)
                        return rc;
                    f->seg += 1;
                    prev_lo = i;
                    prev_key = uni_key;
                    i += 3;
                }
                continue;
            }
        }
        /* Generic non-ASCII: exact-length 3/4
         * forms in the is_cjk ranges only;
         * anything else refuses the column. */
        {
            uint32_t cp;
            size_t len;
            int cls;
            if (b0 >= 0xe0 && b0 < 0xf0) {
                unsigned char b1, b2;
                if (i + 2 >= text_len)
                    return DUCK_FUSE_REFUSE;
                b1 = text[i + 1];
                b2 = text[i + 2];
                if ((b1 & 0xc0) != 0x80 ||
                    (b2 & 0xc0) != 0x80 ||
                    (i + 3 < text_len &&
                     (text[i + 3] & 0xc0) == 0x80))
                    return DUCK_FUSE_REFUSE;
                cp = ((uint32_t)(b0 & 0x0f) << 12) |
                     ((uint32_t)(b1 & 0x3f) << 6) |
                     (uint32_t)(b2 & 0x3f);
                len = 3;
            } else if (b0 >= 0xf0 && b0 < 0xf8) {
                unsigned char b1, b2, b3;
                if (i + 3 >= text_len)
                    return DUCK_FUSE_REFUSE;
                b1 = text[i + 1];
                b2 = text[i + 2];
                b3 = text[i + 3];
                if ((b1 & 0xc0) != 0x80 ||
                    (b2 & 0xc0) != 0x80 ||
                    (b3 & 0xc0) != 0x80 ||
                    (i + 4 < text_len &&
                     (text[i + 4] & 0xc0) == 0x80))
                    return DUCK_FUSE_REFUSE;
                cp = ((uint32_t)(b0 & 0x07) << 18) |
                     ((uint32_t)(b1 & 0x3f) << 12) |
                     ((uint32_t)(b2 & 0x3f) << 6) |
                     (uint32_t)(b3 & 0x3f);
                len = 4;
            } else {
                return DUCK_FUSE_REFUSE;
            }
            if (cp < 0x80 ||
                (cp >= 0xd800 && cp <= 0xdfff) ||
                cp == 0xfffe || cp == 0xffff)
                return DUCK_FUSE_REFUSE;
            cls = cjk_class(cp);
            if (cls < 0)
                return DUCK_FUSE_REFUSE;
            if (word_lo != (size_t)-1) {
                rc = flush_word(f, word_lo, i,
                                word_upper);
                if (rc != DUCK_FUSE_OK)
                    return rc;
                word_lo = (size_t)-1;
            }
            if (cls == 0) {
                have_prev = 0;
                i += len;
                continue;
            }
            {
                uint64_t uni_key =
                    pack8(text + i, len,
                          text_len - i);
                if (have_prev) {
                    rc = sink_token(
                        f,
                        prev_key |
                            (uni_key >>
                             (8 * prev_len)),
                        (uint32_t)((i + len) -
                                   prev_lo),
                        (uint32_t)prev_lo, 0);
                    if (rc != DUCK_FUSE_OK)
                        return rc;
                }
                rc = sink_token(f, uni_key,
                                (uint32_t)len,
                                (uint32_t)i, 0);
                if (rc != DUCK_FUSE_OK)
                    return rc;
                f->seg += 1;
                prev_lo = i;
                prev_len = len;
                prev_key = uni_key;
                have_prev = 1;
                i += len;
            }
        }
    }
    if (word_lo != (size_t)-1) {
        rc = flush_word(f, word_lo, text_len,
                        word_upper);
        if (rc != DUCK_FUSE_OK)
            return rc;
    }
    return DUCK_FUSE_OK;
}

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
    int64_t *out_cjk_seg) {
    Fuse f;
    int rc;

    /* Validation mirrors the two kernels this
     * fuses (duck_scan.c scan_impl +
     * duck_sink.c phase A): NULL buffers with
     * nonzero length/capacity, table shapes,
     * seq, and the u32 position bound refuse
     * before any write. Text past 2^31-1 bytes
     * refuses (the miss word's arena bit, as
     * compact records); a carried segment near
     * INT64_MAX refuses rather than overflowing
     * seg. Position bound: at most text_len + 1
     * tokens in the accepted subset, so
     * pos_base past u32 minus that bound
     * refuses up front (the two-pass form,
     * which knows the exact count, decides
     * those crafted columns). */
    if (seq == 0 || memo_slots < 2 ||
        (memo_slots & (memo_slots - 1)) != 0 ||
        l1_slots < 2 ||
        (l1_slots & (l1_slots - 1)) != 0 ||
        memo == NULL || l1 == NULL ||
        (stamp == NULL && stamp_len != 0) ||
        (text == NULL && text_len != 0) ||
        (touched == NULL && touched_cap != 0) ||
        (spill == NULL && spill_cap != 0) ||
        (misses == NULL && misses_cap != 0) ||
        (arena == NULL && arena_cap != 0) ||
        out_count == NULL || out_touched == NULL ||
        out_spill == NULL || out_misses == NULL ||
        out_arena_len == NULL ||
        out_len_units_delta == NULL ||
        out_cjk_seg == NULL ||
        text_len > 0x7fffffffu ||
        (uint64_t)pos_base + text_len + 1 >
            0xffffffffULL)
        return DUCK_FUSE_STATE;
    if (cjk_seg_in >
        INT64_MAX - (int64_t)text_len - 16)
        return DUCK_FUSE_REFUSE;

    memset(&f, 0, sizeof f);
    f.memo = memo;
    f.memo_slots = memo_slots;
    f.memo_shift =
        64 - (63 - __builtin_clzll(memo_slots));
    f.l1 = l1;
    f.l1_slots = l1_slots;
    f.l1_shift =
        64 - (63 - __builtin_clzll(l1_slots));
    f.stamp = stamp;
    f.stamp_len = stamp_len;
    f.touched = touched;
    f.touched_cap = touched_cap;
    f.spill = spill;
    f.spill_cap = spill_cap;
    f.misses = misses;
    f.misses_cap = misses_cap;
    f.seq = seq;
    f.pos = pos_base;
    f.text = text;
    f.text_len = text_len;
    f.arena = arena;
    f.arena_cap = arena_cap;
    f.seg = cjk_seg_in;

    rc = scan_sink(&f);
    if (rc != DUCK_FUSE_OK) {
        if (rc != DUCK_FUSE_STATE)
            rollback(&f);
        return rc;
    }
    *out_count = f.count;
    *out_touched = f.n_touched;
    *out_spill = f.n_spill;
    *out_misses = f.n_misses;
    *out_arena_len = f.arena_len;
    *out_len_units_delta = f.units;
    *out_cjk_seg = f.seg;
    return DUCK_FUSE_OK;
}
