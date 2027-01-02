/* duck-rattle C fused column scan (batch 9 S2).
 * See duck_scan.h for the contract, the accepted
 * subset and why it needs no classification/fold
 * tables. Streaming state is O(1): the previous
 * CJK chunk (unigram c_i is emitted when c_i
 * arrives, bigram c_{i-1}c_i just before it, which
 * is the interleaved order) and the open ASCII
 * word's bounds. No malloc/libm/IO. */
#include "duck_scan.h"

#include <string.h>

typedef struct {
    const unsigned char *text;
    size_t text_len;
    uint64_t *recs;
    size_t rec_cap;
    unsigned char *arena;
    size_t arena_cap;
    size_t count;     /* records emitted (needed) */
    size_t arena_len; /* arena bytes used (needed) */
    int64_t units;    /* lenq4 delta so far */
    int64_t seg;      /* open CJK segment length */
    int compact;      /* batch 16 S1: 2-u64 records */
} Scan;

/* pack8 of bytes[0..len]: first eight bytes
 * big-endian, zero padded (fts.rt pack8). avail
 * is the readable byte count from bytes (the
 * rest of the column); with eight readable bytes
 * one load + byte swap replaces the byte loop
 * (the unigram/bigram key shape), masked to len. */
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

/* pack8 of an ASCII word with A-Z folded, without
 * materializing the folded copy first. */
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

static void emit(Scan *s, uint64_t key, uint32_t lo,
                 uint32_t len, uint32_t span_lo,
                 uint32_t span_hi, uint32_t cls,
                 uint32_t flags) {
    /* lenq4 accounting, emit_build's rule. */
    if (cls == DUCK_SCAN_CLS_WORD) {
        if (s->seg > 0) {
            s->units += 4;
            s->seg = 0;
        }
        s->units += 4;
    } else if (cls == DUCK_SCAN_CLS_CJK_UNI) {
        s->seg += 1;
    }
    if (s->count < s->rec_cap) {
        if (s->compact) {
            /* Compact record (batch 16 S1): the
             * fast non-porter sink reads only key
             * and lo/len/arena, so span and cls
             * are not written at all -- half the
             * record traffic per token (the cjk
             * shape writes ~33MB of records per
             * 20k-doc build at four u64). The
             * arena flag rides the len word's top
             * bit; compact scans refuse text past
             * 2^31-1 bytes so len cannot reach
             * that bit (see scan_impl). Token
             * stream, order and accounting are
             * the full record's exactly. */
            uint64_t *r = s->recs + 2 * s->count;
            r[0] = key;
            r[1] = (uint64_t)lo |
                   ((uint64_t)len << 32) |
                   ((uint64_t)(flags & 1) << 63);
        } else {
            uint64_t *r = s->recs + 4 * s->count;
            r[0] = key;
            r[1] = (uint64_t)lo |
                   ((uint64_t)len << 32);
            r[2] = (uint64_t)span_lo |
                   ((uint64_t)span_hi << 32);
            r[3] = (uint64_t)cls |
                   ((uint64_t)flags << 32);
        }
    }
    s->count += 1;
}

/* Flush the open ASCII word text[lo..hi]; upper
 * says it contains A-Z (folded copy in arena). */
static void flush_word(Scan *s, size_t lo, size_t hi,
                       int upper) {
    size_t len = hi - lo;
    if (!upper) {
        emit(s, pack8(s->text + lo, len,
                           s->text_len - lo),
             (uint32_t)lo,
             (uint32_t)len, (uint32_t)lo, (uint32_t)hi,
             DUCK_SCAN_CLS_WORD, 0);
        return;
    }
    {
        size_t off = s->arena_len;
        size_t i;
        if (off + len <= s->arena_cap) {
            for (i = 0; i < len; i++) {
                unsigned char b = s->text[lo + i];
                if (b >= 'A' && b <= 'Z')
                    b = (unsigned char)(b + 32);
                s->arena[off + i] = b;
            }
        }
        s->arena_len += len;
        emit(s, pack8_folded_ascii(s->text + lo, len),
             (uint32_t)off, (uint32_t)len,
             (uint32_t)lo, (uint32_t)hi,
             DUCK_SCAN_CLS_WORD, DUCK_SCAN_FLAG_ARENA);
    }
}

/* is_cjk ranges (tokenizer.rt tok_is_cjk), split
 * by the token-table verdict verified in the
 * header: 1 = CJK token chunk, 0 = CJK separator
 * (flushes word and run, emits nothing),
 * -1 = not CJK (bail to the pure body). */
static int cjk_class(uint32_t cp) {
    /* Han first: the build shape's common case. */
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
        /* Radicals/ideographic block: token only
         * in these subranges (TOK_TOKEN_RANGES). */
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

static int scan_impl(const unsigned char *text,
                     size_t text_len,
                     int64_t cjk_seg_in,
                     uint64_t *recs,
                     size_t rec_cap,
                     unsigned char *arena,
                     size_t arena_cap,
                     size_t *out_count,
                     size_t *out_arena_len,
                     int64_t *out_len_units_delta,
                     int64_t *out_cjk_seg,
                     int compact) {
    Scan s;
    size_t i = 0;
    /* Open ASCII word; word_lo == SIZE_MAX = none. */
    size_t word_lo = (size_t)-1;
    int word_upper = 0;
    /* Previous CJK chunk of the open run. Its
     * pack8 key is kept so the bigram key is
     * derived (prev_key | uni_key >> 8*prev_len:
     * both keys are zero-padded big-endian, so
     * the shift lands the current chunk's bytes
     * right after the previous chunk's) instead
     * of a second pack8 load/swap/mask per
     * character (batch 14 S1). */
    size_t prev_lo = 0;
    size_t prev_len = 0;
    uint64_t prev_key = 0;
    int have_prev = 0;

    if ((text == NULL && text_len != 0) ||
        (recs == NULL && rec_cap != 0) ||
        (arena == NULL && arena_cap != 0) ||
        out_count == NULL || out_arena_len == NULL ||
        out_len_units_delta == NULL ||
        out_cjk_seg == NULL || text_len > 0xffffffffu ||
        /* Compact records pack the arena flag
         * into the len word's top bit, so a
         * token length must stay below 2^31;
         * refusing longer text keeps that exact
         * (the caller falls back to the full
         * record scan / pure body). */
        (compact && text_len > 0x7fffffffu))
        return DUCK_SCAN_INVALID;
    /* Batch 12 audit: seg accumulates one per
     * CJK unigram; a carried segment near
     * INT64_MAX would signed-overflow in emit.
     * Refuse (caller runs the pure body) rather
     * than wrap. Real segments are bounded by
     * column text lengths. */
    if (cjk_seg_in >
        INT64_MAX - (int64_t)text_len - 16)
        return DUCK_SCAN_INVALID;

    s.text = text;
    s.text_len = text_len;
    s.recs = recs;
    s.rec_cap = rec_cap;
    s.arena = arena;
    s.arena_cap = arena_cap;
    s.count = 0;
    s.arena_len = 0;
    s.units = 0;
    s.seg = cjk_seg_in;
    s.compact = compact;

    while (i < text_len) {
        unsigned char b0 = text[i];
        if (b0 < 0x80) {
            if ((unsigned)((b0 | 32) - 'a') <= 25u ||
                (unsigned)(b0 - '0') <= 9u) {
                /* ASCII word run: scan it whole.
                 * A CJK run cannot be open here --
                 * it flushes on the first word
                 * character, and its unigrams are
                 * already emitted. */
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
                    /* Unreachable in this loop shape
                     * (the run scan consumes the
                     * whole word), kept so the state
                     * machine stays total. */
                    word_upper |= upper;
                }
                continue;
            }
            /* ASCII separator. */
            if (word_lo != (size_t)-1) {
                flush_word(&s, word_lo, i, word_upper);
                word_lo = (size_t)-1;
            }
            have_prev = 0;
            i++;
            continue;
        }
        /* Han fast run (batch 14 S1): a 3-byte
         * sequence is a Han token chunk exactly
         * when b0 is 0xe4..0xe9 (cp 0x4e00..0x9fff:
         * b0 carries cp>>12 = 4..9, and b0 == 0xe4
         * needs b1 >= 0xb8 for cp >= 0x4e00; b0 ==
         * 0xe9 tops out at 0x9fff), both
         * continuations are well-formed, and the
         * next byte is not a continuation (the
         * greedy form the generic arm bails on).
         * The run writes bigram/unigram records
         * directly -- derived bigram key, seg
         * accounting once per character, no
         * decode/classify/emit call chain -- and
         * stops at the first character outside
         * the shape, which the generic arm below
         * then decides exactly as before (other
         * CJK ranges, separators, bails). Records,
         * order and accounting are the generic
         * arm's for every character consumed.
         * Batch 15 S8 constants: count/seg/recs
         * are locals for the run (the struct form
         * reloaded them through &s escapes), the
         * first character is peeled so the steady
         * loop's previous chunk is the Han chunk
         * at i-3 (bigram length 6, key shift 24,
         * no prev_lo/prev_len loads), and a
         * roomy record buffer (the caller's
         * sufficient sizing) drops the per-record
         * capacity compare to a SIZE_MAX bound:
         * the roomy test proves the run's at
         * most two records per remaining Han
         * character fit the real capacity, so
         * every write index is below it while
         * the compare itself never fires. */
        if (b0 >= 0xe4 && b0 <= 0xe9 &&
            i + 2 < text_len) {
            unsigned char b1 = text[i + 1];
            unsigned char b2 = text[i + 2];
            if ((b1 & 0xc0) == 0x80 &&
                (b2 & 0xc0) == 0x80 &&
                !(b0 == 0xe4 && b1 < 0xb8) &&
                (i + 3 >= text_len ||
                 (text[i + 3] & 0xc0) != 0x80)) {
                size_t count;
                size_t cap;
                int64_t seg;
                uint64_t *recs;
                uint64_t uni_key;
                /* Compact records are two u64
                 * (batch 16 S1, see emit): the
                 * record stride is a shift and
                 * the span/cls stores are skipped;
                 * the branch is loop-invariant. */
                unsigned rshift = compact ? 1 : 2;
                if (word_lo != (size_t)-1) {
                    flush_word(&s, word_lo, i,
                               word_upper);
                    word_lo = (size_t)-1;
                }
                count = s.count;
                seg = s.seg;
                recs = s.recs;
                cap = s.rec_cap;
                if (count + 2 * ((text_len - i + 2) / 3) <=
                    cap)
                    cap = (size_t)-1;
                /* Peeled first character: the
                 * previous chunk may be a generic
                 * CJK chunk of length 3 or 4. */
                uni_key = ((uint64_t)b0 << 56) |
                          ((uint64_t)b1 << 48) |
                          ((uint64_t)b2 << 40);
                if (have_prev) {
                    if (count < cap) {
                        uint64_t *r = recs + (count << rshift);
                        r[0] = prev_key |
                               (uni_key >>
                                (8 * prev_len));
                        r[1] = (uint64_t)prev_lo |
                               ((uint64_t)(i + 3 -
                                           prev_lo)
                                << 32);
                        if (!compact) {
                            r[2] = (uint64_t)prev_lo |
                                   ((uint64_t)(i + 3)
                                    << 32);
                            r[3] = (uint64_t)
                                DUCK_SCAN_CLS_CJK_BI;
                        }
                    }
                    count += 1;
                }
                if (count < cap) {
                    uint64_t *r = recs + (count << rshift);
                    r[0] = uni_key;
                    r[1] = (uint64_t)i | (3ULL << 32);
                    if (!compact) {
                        r[2] = (uint64_t)i |
                               ((uint64_t)(i + 3)
                                << 32);
                        r[3] = (uint64_t)
                            DUCK_SCAN_CLS_CJK_UNI;
                    }
                }
                count += 1;
                seg += 1;
                prev_lo = i;
                prev_len = 3;
                prev_key = uni_key;
                have_prev = 1;
                i += 3;
                /* Steady loop: previous chunk is
                 * the Han chunk at i-3. */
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
                    uni_key = ((uint64_t)b0 << 56) |
                              ((uint64_t)b1 << 48) |
                              ((uint64_t)b2 << 40);
                    if (count < cap) {
                        uint64_t *r = recs + (count << rshift);
                        r[0] = prev_key |
                               (uni_key >> 24);
                        r[1] = (uint64_t)(i - 3) |
                               (6ULL << 32);
                        if (!compact) {
                            r[2] = (uint64_t)(i - 3) |
                                   ((uint64_t)(i + 3)
                                    << 32);
                            r[3] = (uint64_t)
                                DUCK_SCAN_CLS_CJK_BI;
                        }
                    }
                    count += 1;
                    if (count < cap) {
                        uint64_t *r = recs + (count << rshift);
                        r[0] = uni_key;
                        r[1] = (uint64_t)i |
                               (3ULL << 32);
                        if (!compact) {
                            r[2] = (uint64_t)i |
                                   ((uint64_t)(i + 3)
                                    << 32);
                            r[3] = (uint64_t)
                                DUCK_SCAN_CLS_CJK_UNI;
                        }
                    }
                    count += 1;
                    seg += 1;
                    prev_lo = i;
                    prev_key = uni_key;
                    i += 3;
                }
                s.count = count;
                s.seg = seg;
                continue;
            }
        }
        /* Non-ASCII: exact-length 3/4-byte forms
         * only; 2-byte, truncated, overlong and
         * greedy-continuation shapes bail. */
        {
            uint32_t cp;
            size_t len;
            int cls;
            if (b0 >= 0xe0 && b0 < 0xf0) {
                unsigned char b1, b2;
                if (i + 2 >= text_len)
                    return DUCK_SCAN_BAIL;
                b1 = text[i + 1];
                b2 = text[i + 2];
                if ((b1 & 0xc0) != 0x80 ||
                    (b2 & 0xc0) != 0x80 ||
                    (i + 3 < text_len &&
                     (text[i + 3] & 0xc0) == 0x80))
                    return DUCK_SCAN_BAIL;
                cp = ((uint32_t)(b0 & 0x0f) << 12) |
                     ((uint32_t)(b1 & 0x3f) << 6) |
                     (uint32_t)(b2 & 0x3f);
                len = 3;
            } else if (b0 >= 0xf0 && b0 < 0xf8) {
                unsigned char b1, b2, b3;
                if (i + 3 >= text_len)
                    return DUCK_SCAN_BAIL;
                b1 = text[i + 1];
                b2 = text[i + 2];
                b3 = text[i + 3];
                if ((b1 & 0xc0) != 0x80 ||
                    (b2 & 0xc0) != 0x80 ||
                    (b3 & 0xc0) != 0x80 ||
                    (i + 4 < text_len &&
                     (text[i + 4] & 0xc0) == 0x80))
                    return DUCK_SCAN_BAIL;
                cp = ((uint32_t)(b0 & 0x07) << 18) |
                     ((uint32_t)(b1 & 0x3f) << 12) |
                     ((uint32_t)(b2 & 0x3f) << 6) |
                     (uint32_t)(b3 & 0x3f);
                len = 4;
            } else {
                return DUCK_SCAN_BAIL;
            }
            if (cp < 0x80 ||
                (cp >= 0xd800 && cp <= 0xdfff) ||
                cp == 0xfffe || cp == 0xffff)
                return DUCK_SCAN_BAIL;
            cls = cjk_class(cp);
            if (cls < 0)
                return DUCK_SCAN_BAIL;
            if (word_lo != (size_t)-1) {
                flush_word(&s, word_lo, i, word_upper);
                word_lo = (size_t)-1;
            }
            if (cls == 0) {
                /* CJK separator: run ends. */
                have_prev = 0;
                i += len;
                continue;
            }
            /* CJK chunk: bigram with the previous
             * chunk first, then this unigram --
             * the interleaved order. Chunks of a
             * run are contiguous in the text (any
             * separator or word ends the run), so
             * both tokens borrow text slices. */
            {
                uint64_t uni_key =
                    pack8(text + i, len, text_len - i);
                if (have_prev) {
                    emit(&s,
                         prev_key |
                             (uni_key >> (8 * prev_len)),
                         (uint32_t)prev_lo,
                         (uint32_t)((i + len) - prev_lo),
                         (uint32_t)prev_lo,
                         (uint32_t)(i + len),
                         DUCK_SCAN_CLS_CJK_BI, 0);
                }
                emit(&s, uni_key,
                     (uint32_t)i,
                     (uint32_t)len, (uint32_t)i,
                     (uint32_t)(i + len),
                     DUCK_SCAN_CLS_CJK_UNI, 0);
                prev_lo = i;
                prev_len = len;
                prev_key = uni_key;
                have_prev = 1;
                i += len;
            }
        }
    }
    if (word_lo != (size_t)-1)
        flush_word(&s, word_lo, text_len, word_upper);

    *out_count = s.count;
    *out_arena_len = s.arena_len;
    *out_len_units_delta = s.units;
    *out_cjk_seg = s.seg;
    if (s.count > rec_cap)
        return DUCK_SCAN_REC_CAP;
    if (s.arena_len > arena_cap)
        return DUCK_SCAN_ARENA_CAP;
    return DUCK_SCAN_OK;
}

int duck_c_scan_u61_plain(const unsigned char *text,
                          size_t text_len,
                          int64_t cjk_seg_in,
                          uint64_t *recs,
                          size_t rec_cap,
                          unsigned char *arena,
                          size_t arena_cap,
                          size_t *out_count,
                          size_t *out_arena_len,
                          int64_t *out_len_units_delta,
                          int64_t *out_cjk_seg) {
    return scan_impl(text, text_len, cjk_seg_in, recs,
                     rec_cap, arena, arena_cap,
                     out_count, out_arena_len,
                     out_len_units_delta, out_cjk_seg,
                     0);
}

/* Compact-record form (batch 16 S1): two u64 per
 * record, [key, lo | len << 32 | arena << 63];
 * span and cls are not written. Same accepted
 * subset, emission order and accounting; text
 * past 2^31-1 bytes refuses (the arena bit).
 * rec_cap counts compact records. */
int duck_c_scan_u61_plain_compact(
    const unsigned char *text, size_t text_len,
    int64_t cjk_seg_in, uint64_t *recs,
    size_t rec_cap, unsigned char *arena,
    size_t arena_cap, size_t *out_count,
    size_t *out_arena_len,
    int64_t *out_len_units_delta,
    int64_t *out_cjk_seg) {
    return scan_impl(text, text_len, cjk_seg_in, recs,
                     rec_cap, arena, arena_cap,
                     out_count, out_arena_len,
                     out_len_units_delta, out_cjk_seg,
                     1);
}
