/* duck-rattle C hot kernel: zlib inflate
 * (batch 11 S4). See duck_inflate.h for the
 * contract: acceptance is a subset of
 * sealed_zlib_uncompress_pure in src/sealed.rt,
 * any refusal returns -1 and the caller falls
 * back to the pure body to re-decide, so the
 * observable semantics are the pure body's
 * exactly. No malloc/libm/IO, no static state. */
#include "duck_inflate.h"

#include <string.h>

#define TABLE_BITS 10
#define TABLE_SIZE (1u << TABLE_BITS)
#define LONG_MARK 0xffu

static const uint32_t LEN_BASE[29] = {
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19,
    23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
    131, 163, 195, 227, 258,
};
static const uint32_t LEN_EXTRA[29] = {
    0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
    3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
};
static const uint32_t DIST_BASE[30] = {
    1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97,
    129, 193, 257, 385, 513, 769, 1025, 1537, 2049,
    3073, 4097, 6145, 8193, 12289, 16385, 24577,
};
static const uint32_t DIST_EXTRA[30] = {
    0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
    7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
};
static const uint8_t CLEN_ORDER[19] = {
    16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3,
    13, 2, 14, 1, 15,
};

/* Bit reader, LSB-first: next bit is acc's LSB,
 * nbits bits are real (bits above nbits in acc
 * are zero, so a table peek past the input end
 * reads zero padding and the entry length check
 * against nbits refuses). */
struct Bits {
    const unsigned char *next;
    const unsigned char *end;
    uint64_t acc;
    unsigned nbits;
};

static void bits_refill(struct Bits *b)
{
    while (b->nbits <= 56 && b->next < b->end) {
        b->acc |= (uint64_t)*b->next++ << b->nbits;
        b->nbits += 8;
    }
}

/* Read n (<= 13) bits; -1 when input ends first
 * (the pure sealed_bits None shape). */
static int bits_read(struct Bits *b, unsigned n,
                     uint32_t *v)
{
    if (b->nbits < n)
        bits_refill(b);
    if (b->nbits < n)
        return -1;
    *v = n == 0 ? 0
                : (uint32_t)(b->acc & ((1u << n) - 1u));
    b->acc >>= n;
    b->nbits -= n;
    return 0;
}

struct Huff {
    uint32_t counts[16];
    uint16_t symbols[288];
    /* Entry: symbol | length << 16. Length 0 is
     * an uncovered prefix (incomplete code gap or
     * empty table): refuse, pure body re-decides.
     * Length LONG_MARK: a code longer than
     * TABLE_BITS starts with this prefix; decode
     * by the puff walk. */
    uint32_t table[TABLE_SIZE];
};

static uint32_t rev_bits(uint32_t code, unsigned len)
{
    uint32_t rev = 0;
    unsigned i;
    for (i = 0; i < len; i++)
        rev = (rev << 1) | ((code >> i) & 1u);
    return rev;
}

/* Mirror sealed_huffman_build: lengths > 15 and
 * oversubscribed tables refuse; incomplete
 * tables and the all-zero (empty) table build,
 * with uncovered prefixes refusing at decode. */
static int huff_build(struct Huff *h,
                      const uint8_t *lengths, size_t n)
{
    uint32_t offs[16];
    uint32_t next_code[16];
    uint32_t code = 0;
    size_t i;
    unsigned len;
    int64_t left = 1;

    memset(h->counts, 0, sizeof(h->counts));
    memset(h->table, 0, sizeof(h->table));
    for (i = 0; i < n; i++) {
        if (lengths[i] > 15)
            return -1;
        h->counts[lengths[i]]++;
    }
    if (h->counts[0] == n)
        return 0; /* empty: decode refuses */
    for (len = 1; len <= 15; len++) {
        left = (left << 1) - (int64_t)h->counts[len];
        if (left < 0)
            return -1;
    }
    offs[1] = 0;
    for (len = 1; len < 15; len++)
        offs[len + 1] = offs[len] + h->counts[len];
    for (i = 0; i < n; i++) {
        if (lengths[i] != 0)
            h->symbols[offs[lengths[i]]++] = (uint16_t)i;
    }
    for (len = 1; len <= 15; len++) {
        code = (code + h->counts[len - 1]) << 1;
        next_code[len] = code;
    }
    for (i = 0; i < n; i++) {
        uint32_t c, entry, idx, step;
        len = lengths[i];
        if (len == 0)
            continue;
        c = next_code[len]++;
        if (len > TABLE_BITS) {
            idx = rev_bits(c >> (len - TABLE_BITS),
                           TABLE_BITS);
            h->table[idx] = LONG_MARK << 16;
            continue;
        }
        entry = (uint32_t)i | (len << 16);
        step = 1u << len;
        for (idx = rev_bits(c, len); idx < TABLE_SIZE;
             idx += step)
            h->table[idx] = entry;
    }
    return 0;
}

/* Decode one symbol; -1 on refusal (input end,
 * uncovered prefix, or no code within 15 bits --
 * the pure sealed_huffman_decode None shapes). */
static int huff_decode(struct Bits *b,
                       const struct Huff *h,
                       uint32_t *sym)
{
    uint32_t entry, len;

    if (b->nbits < TABLE_BITS)
        bits_refill(b);
    entry = h->table[b->acc & (TABLE_SIZE - 1u)];
    len = entry >> 16;
    if (len == LONG_MARK) {
        /* Puff walk, as sealed_huffman_decode. */
        int64_t code = 0, first = 0, index = 0;
        unsigned l;
        for (l = 1; l <= 15; l++) {
            uint32_t bit;
            int64_t count;
            if (bits_read(b, 1, &bit) != 0)
                return -1;
            code = (code << 1) | (int64_t)bit;
            count = (int64_t)h->counts[l];
            if (code - first < count) {
                *sym = h->symbols[index + (code - first)];
                return 0;
            }
            index += count;
            first = (first + count) << 1;
        }
        return -1;
    }
    if (len == 0 || len > b->nbits)
        return -1;
    b->acc >>= len;
    b->nbits -= len;
    *sym = entry & 0xffffu;
    return 0;
}

static uint32_t adler32(const unsigned char *data,
                        size_t len)
{
    uint64_t a = 1, b = 0;
    size_t pos = 0;
    while (pos < len) {
        size_t take = len - pos > 4096 ? 4096 : len - pos;
        size_t end = pos + take;
        /* 16-byte step: b += 16*a + weighted sum,
         * a += sum (weights 16..1); exact in u64
         * within a 4096-byte batch between mods. */
        while (pos + 16 <= end) {
            const unsigned char *p = data + pos;
            uint64_t sum = 0, wsum = 0;
            unsigned i;
            for (i = 0; i < 16; i++) {
                sum += p[i];
                wsum += (uint64_t)(16 - i) * p[i];
            }
            b += 16 * a + wsum;
            a += sum;
            pos += 16;
        }
        while (pos < end) {
            a += data[pos];
            b += a;
            pos++;
        }
        a %= 65521;
        b %= 65521;
    }
    return (uint32_t)((b << 16) | a);
}

int duck_c_zlib_inflate(const unsigned char *in,
                        size_t in_len,
                        unsigned char *out,
                        size_t out_cap,
                        size_t *out_len)
{
    struct Bits b;
    struct Huff lit, dist;
    /* Batch 12 audit: fixed-Huffman tables are
     * built once per call and reused across
     * fixed blocks. Rebuilding per block made a
     * stream of empty fixed blocks cost ~1.38s
     * per 250KB (200k blocks, table memset+fill
     * each) vs zlib's ~3ms -- a CPU-amplification
     * shape inside one authenticated chunk.
     * Stack-resident, no static state. */
    struct Huff fixed_lit, fixed_dist;
    int fixed_ready = 0;
    size_t produced = 0;
    uint32_t cmf, flg, want_adler;

    if (in == NULL || out == NULL || out_len == NULL
        || in_len < 2 + 4)
        return -1;
    /* Batch 12 audit: in/out overlap was a
     * documented must-not; refuse it instead of
     * relying on the caller (stored-block memcpy
     * and match copies would corrupt the input
     * mid-stream). Refusal falls back to pure. */
    if (out_cap != 0) {
        uintptr_t i0 = (uintptr_t)in;
        uintptr_t o0 = (uintptr_t)out;
        if (o0 < i0 + in_len && i0 < o0 + out_cap)
            return -1;
    }
    cmf = in[0];
    flg = in[1];
    if ((cmf & 0x0f) != 8 || ((cmf << 8) | flg) % 31 != 0
        || (flg & 0x20) != 0)
        return -1;
    b.next = in + 2;
    b.end = in + in_len - 4;
    b.acc = 0;
    b.nbits = 0;

    for (;;) {
        uint32_t bfinal, btype;
        if (bits_read(&b, 1, &bfinal) != 0
            || bits_read(&b, 2, &btype) != 0)
            return -1;
        if (btype == 0) {
            const unsigned char *src;
            size_t len, nlen, drop;
            /* Align to byte: discard the partial
             * byte's bits, whole buffered bytes go
             * back (sealed_bits_align_byte). */
            drop = b.nbits % 8;
            b.acc >>= drop;
            b.nbits -= (unsigned)drop;
            src = b.next - (b.nbits / 8);
            if ((size_t)(b.end - src) < 4)
                return -1;
            len = src[0] | ((size_t)src[1] << 8);
            nlen = src[2] | ((size_t)src[3] << 8);
            if (len != (~nlen & 0xffff)
                || (size_t)(b.end - src) < 4 + len
                || produced + len > out_cap)
                return -1;
            memcpy(out + produced, src + 4, len);
            produced += len;
            b.next = src + 4 + len;
            b.acc = 0;
            b.nbits = 0;
        } else if (btype == 1 || btype == 2) {
            const struct Huff *lit_p = &lit;
            const struct Huff *dist_p = &dist;
            if (btype == 1) {
                if (!fixed_ready) {
                    uint8_t lit_len[288];
                    uint8_t dist_len[30];
                    size_t i;
                    for (i = 0; i < 288; i++)
                        lit_len[i] = i < 144 ? 8
                                     : i < 256 ? 9
                                     : i < 280 ? 7
                                               : 8;
                    memset(dist_len, 5,
                           sizeof(dist_len));
                    if (huff_build(&fixed_lit, lit_len,
                                   288) != 0
                        || huff_build(&fixed_dist,
                                      dist_len, 30)
                               != 0)
                        return -1;
                    fixed_ready = 1;
                }
                lit_p = &fixed_lit;
                dist_p = &fixed_dist;
            } else {
                uint32_t hlit, hdist, hclen, v;
                uint8_t code_len[19];
                uint8_t lengths[288 + 32];
                size_t total, have = 0, i;
                struct Huff code_huff;
                if (bits_read(&b, 5, &v) != 0)
                    return -1;
                hlit = v + 257;
                if (bits_read(&b, 5, &v) != 0)
                    return -1;
                hdist = v + 1;
                if (bits_read(&b, 4, &v) != 0)
                    return -1;
                hclen = v + 4;
                if (hlit > 288 || hdist > 32)
                    return -1;
                memset(code_len, 0, sizeof(code_len));
                for (i = 0; i < hclen; i++) {
                    if (bits_read(&b, 3, &v) != 0)
                        return -1;
                    code_len[CLEN_ORDER[i]] = (uint8_t)v;
                }
                if (huff_build(&code_huff, code_len, 19)
                    != 0)
                    return -1;
                total = hlit + hdist;
                while (have < total) {
                    uint32_t sym, repeat, fill;
                    if (huff_decode(&b, &code_huff, &sym)
                        != 0)
                        return -1;
                    if (sym < 16) {
                        lengths[have++] = (uint8_t)sym;
                        continue;
                    }
                    if (sym == 16) {
                        if (have == 0)
                            return -1;
                        fill = lengths[have - 1];
                        if (bits_read(&b, 2, &v) != 0)
                            return -1;
                        repeat = 3 + v;
                    } else if (sym == 17) {
                        fill = 0;
                        if (bits_read(&b, 3, &v) != 0)
                            return -1;
                        repeat = 3 + v;
                    } else if (sym == 18) {
                        fill = 0;
                        if (bits_read(&b, 7, &v) != 0)
                            return -1;
                        repeat = 11 + v;
                    } else {
                        return -1;
                    }
                    /* Overshoot refuses, as the pure
                     * lengths.len() != hlit + hdist. */
                    if (have + repeat > total)
                        return -1;
                    while (repeat-- > 0)
                        lengths[have++] = (uint8_t)fill;
                }
                if (lengths[256] == 0)
                    return -1;
                if (huff_build(&lit, lengths, hlit) != 0
                    || huff_build(&dist, lengths + hlit,
                                  hdist)
                           != 0)
                    return -1;
            }
            for (;;) {
                uint32_t sym, dsym, length, distance, v;
                size_t start;
                if (huff_decode(&b, lit_p, &sym) != 0)
                    return -1;
                if (sym < 256) {
                    if (produced >= out_cap)
                        return -1;
                    out[produced++] = (unsigned char)sym;
                    continue;
                }
                if (sym == 256)
                    break;
                if (sym > 285)
                    return -1;
                if (bits_read(&b, LEN_EXTRA[sym - 257],
                              &v)
                    != 0)
                    return -1;
                length = LEN_BASE[sym - 257] + v;
                if (huff_decode(&b, dist_p, &dsym) != 0
                    || dsym > 29)
                    return -1;
                if (bits_read(&b, DIST_EXTRA[dsym], &v)
                    != 0)
                    return -1;
                distance = DIST_BASE[dsym] + v;
                if (distance > produced
                    || produced + length > out_cap)
                    return -1;
                start = produced - distance;
                if (distance == 1) {
                    memset(out + produced, out[start],
                           length);
                    produced += length;
                } else if (distance >= 8) {
                    size_t j = 0;
                    while (length - j >= 8) {
                        memcpy(out + produced + j,
                               out + start + j, 8);
                        j += 8;
                    }
                    while (j < length) {
                        out[produced + j] = out[start + j];
                        j++;
                    }
                    produced += length;
                } else {
                    size_t j;
                    for (j = 0; j < length; j++)
                        out[produced + j] = out[start + j];
                    produced += length;
                }
            }
        } else {
            return -1;
        }
        if (bfinal == 1)
            break;
    }
    if (produced != out_cap)
        return -1;
    want_adler = ((uint32_t)in[in_len - 4] << 24)
        | ((uint32_t)in[in_len - 3] << 16)
        | ((uint32_t)in[in_len - 2] << 8)
        | (uint32_t)in[in_len - 1];
    if (want_adler != adler32(out, produced))
        return -1;
    *out_len = produced;
    return 0;
}
