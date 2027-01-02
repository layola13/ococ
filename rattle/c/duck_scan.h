/* duck-rattle C fused column scan (batch 9 S2).
 *
 * One FFI call scans a whole FTS column under the
 * plain unicode61 options (no categories, no
 * tokenchars/separators overrides; any
 * remove_diacritics -- the accepted subset is
 * rd-invariant, see below) and writes flat sink
 * records the build sink can consume without a
 * per-character / per-token Rattle call chain:
 * decode + dropped-mark + is_token + fold +
 * is_cjk + flush + key_at per character/token in
 * fts.rt's stream_u61_plain / tokenizer.rt's
 * tok_tokenize_spans_u61 general body.
 *
 * Emission is exactly the pure-Rattle plain path:
 * a non-CJK word run is one token, a CJK run emits
 * interleaved unigrams/bigrams
 * [c1, c1c2, c2, c2c3, ..., cn] (the documented
 * uni+bi superset vs sqlite, unchanged), positions
 * are record order, and the lenq4 accounting
 * (word = 4 units, a maximal CJK segment = 4 units
 * however long, bigrams uncounted) is folded into
 * the returned len_units_delta / cjk_seg_out so a
 * column sink does not re-derive it per token.
 * Sidecar bytes are unchanged: token bytes, order,
 * classes and positions are the pure path's.
 *
 * Accepted subset (anything else returns
 * DUCK_SCAN_BAIL and the caller runs the pure
 * Rattle body for the whole column -- never a
 * partial result):
 *   - ASCII bytes: alnum word characters (A-Z fold
 *     to a-z, the head of every rd fold table),
 *     everything else a separator.
 *   - Exact-length 3/4-byte sequences
 *     (no extra continuation byte, no truncation,
 *     no surrogate/0xFFFE/0xFFFF value -- the
 *     tok_utf8_decode fast-path shapes, which
 *     are lenient exactly as the pure decoder
 *     is: overlong forms whose codepoint lands
 *     in a CJK range tokenize identically on
 *     both paths, batch 12 audit) whose
 *     codepoint is in the is_cjk ranges. Every
 *     is_cjk codepoint folds to itself at rd 0/1/2
 *     (verified codepoint-by-codepoint against
 *     TOK_FOLD_RD0/1/2 in tokenizer.rt) and is a
 *     token character except the 0x2e80..0x303e
 *     radicals block (mostly separators; the token
 *     subranges are coded below) and the kana gaps
 *     0x3099..0x309c / 0x30a0 / 0x30fb (verified
 *     against TOK_TOKEN_RANGES the same way), so
 *     classification and folding need no tables.
 *   - Everything else bails: 2-byte sequences
 *     (Latin/Greek/marks -- a dropped mark's
 *     attach/mark_in_token semantics stay in the
 *     pure body), non-CJK codepoints above ASCII,
 *     invalid or greedy-continuation UTF-8 forms.
 * The cjk/cjkpure build shapes (Han runs plus an
 * ASCII row tail) are inside the subset; mixed
 * European text simply keeps the pure path.
 *
 * Porter is the sink's business, as in fts.rt:
 * word records here are pure-ASCII folded words
 * (has_cjk is false by construction), so a porter
 * sink stems word records through its stem memo
 * and passes uni/bi records through, exactly
 * stem_token's rule.
 *
 * Records are flat, four u64 per record, so the
 * Rattle side needs no repr(C) struct:
 *   [0] key      pack8 of the token bytes
 *                (first eight bytes big-endian,
 *                zero padded -- fts.rt pack8)
 *   [1] lo | len << 32
 *                token bytes at text[lo..lo+len],
 *                or arena[lo..lo+len] when the
 *                arena flag is set (an ASCII word
 *                that contained A-Z, folded copy)
 *   [2] span_lo | span_hi << 32
 *                byte span in the original text
 *                (word bounds; unigram = its
 *                character, bigram = both)
 *   [3] cls | flags << 32
 *                cls 0 word, 1 CJK unigram,
 *                2 CJK bigram; flags bit 0 arena
 *
 * No malloc, no libm, no file IO (rattle/c rules).
 * Rollback is DUCK_RATTLE_C=0 on the Rattle side;
 * any nonzero return also falls back to pure.
 */
#ifndef DUCK_SCAN_H
#define DUCK_SCAN_H

#include <stddef.h>
#include <stdint.h>

#define DUCK_SCAN_OK 0
#define DUCK_SCAN_INVALID (-1)
#define DUCK_SCAN_BAIL (-2) /* unsupported input: pure path */
#define DUCK_SCAN_REC_CAP (-3)
#define DUCK_SCAN_ARENA_CAP (-4)

#define DUCK_SCAN_CLS_WORD 0u
#define DUCK_SCAN_CLS_CJK_UNI 1u
#define DUCK_SCAN_CLS_CJK_BI 2u
#define DUCK_SCAN_FLAG_ARENA 1u

/* Scan text[0..text_len] as one plain-u61 column.
 * cjk_seg_in is the open CJK segment length
 * carried across columns (only > 0 matters, as in
 * emit_build). recs holds rec_cap records of four
 * u64; arena holds arena_cap bytes of folded word
 * copies. Sufficient capacities are rec_cap >=
 * text_len + 1 and arena_cap >= text_len (tokens
 * are at most one per byte in the accepted subset
 * -- unigram+bigram is two tokens per 3/4-byte
 * character -- and folded copies are a subset of
 * the text bytes); smaller buffers are reported,
 * not overrun: on DUCK_SCAN_REC_CAP /
 * DUCK_SCAN_ARENA_CAP, *out_count / *out_arena_len
 * hold the needed sizes and the scan still ran to
 * completion counting. On DUCK_SCAN_OK all four
 * outputs are written. Outputs may be NULL only
 * when the matching capacity is also given as the
 * sufficient bound above -- in practice pass all.
 */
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
                          int64_t *out_cjk_seg);

/* Compact-record form (batch 16 S1): same
 * accepted subset, emission order and lenq4
 * accounting, but records are two u64 --
 * [key, lo | len << 32 | arena_flag << 63] --
 * with no span/cls words. The fast non-porter
 * build sink (duck_sink.h, rec_stride 2) reads
 * only those fields; span/cls consumers keep
 * the four-u64 form above. Text past 2^31-1
 * bytes returns DUCK_SCAN_INVALID so len can
 * never reach the arena bit. rec_cap counts
 * compact records; sufficient capacities are
 * the same counts as above. */
int duck_c_scan_u61_plain_compact(
    const unsigned char *text, size_t text_len,
    int64_t cjk_seg_in, uint64_t *recs,
    size_t rec_cap, unsigned char *arena,
    size_t arena_cap, size_t *out_count,
    size_t *out_arena_len,
    int64_t *out_len_units_delta,
    int64_t *out_cjk_seg);

#endif
