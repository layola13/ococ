/* duck-rattle C hot kernel: zlib deflate level 1
 * (batch 10 S5). Line-by-line transliteration of
 * sealed_zlib_compress_pure and its helpers in
 * src/sealed.rt (which reproduces libz compress2
 * level 1 byte-for-byte); see duck_deflate.h for
 * the contract. Positions in head/prev are
 * uint16_t: the window invariant
 * strstart + lookahead <= 65536 with lookahead
 * >= 3 at every insert keeps inserted positions
 * <= 65533, and the slide renormalizes by 32768
 * exactly as the Rattle i64 version does.
 * l_buf holds a literal byte or length-3 (both
 * <= 255); d_buf holds the distance (<= 32506),
 * 0 for a literal. No malloc/libm/IO, no static
 * state: everything lives in caller scratch, so
 * parallel seal workers may call concurrently. */
#include "duck_deflate.h"

#include <string.h>

#define L_CODES 286
#define D_CODES 30
#define BL_CODES 19
#define HEAP_SIZE 573
#define LIT_BUFSIZE 16384

static const uint32_t EXTRA_LBITS[29] = {
    0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
    3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
};
static const uint32_t BASE_LENGTH[29] = {
    0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20,
    24, 28, 32, 40, 48, 56, 64, 80, 96, 112, 128,
    160, 192, 224, 255,
};
static const uint32_t EXTRA_DBITS[30] = {
    0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
    7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
};
static const uint32_t BASE_DIST[30] = {
    0, 1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64, 96,
    128, 192, 256, 384, 512, 768, 1024, 1536, 2048,
    3072, 4096, 6144, 8192, 12288, 16384, 24576,
};
static const uint32_t EXTRA_BLBITS[19] = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    2, 3, 7,
};
static const int BL_ORDER[19] = {
    16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3,
    13, 2, 14, 1, 15,
};

/* Caller scratch layout. Max alignment 4, matching
 * the Vec<u32> sealed.rt passes. */
struct Scratch {
    uint16_t head[32768];
    uint16_t prev[32768];
    uint8_t l_buf[LIT_BUFSIZE];
    uint16_t d_buf[LIT_BUFSIZE];
    uint32_t dyn_l_freq[L_CODES];
    uint32_t dyn_d_freq[D_CODES];
    uint32_t bl_freq[BL_CODES];
    uint32_t f[HEAP_SIZE];
    uint16_t dad[HEAP_SIZE];
    uint16_t depth[HEAP_SIZE];
    uint16_t heap[HEAP_SIZE + 2];
    uint16_t l_lens[HEAP_SIZE];
    uint16_t d_lens[HEAP_SIZE];
    uint16_t bl_lens[HEAP_SIZE];
    uint32_t l_codes[HEAP_SIZE];
    uint32_t d_codes[HEAP_SIZE];
    uint32_t bl_codes[HEAP_SIZE];
    uint16_t static_l_lens[288];
    uint16_t static_d_lens[D_CODES];
    uint32_t static_l_codes[288];
    uint32_t static_d_codes[D_CODES];
};
_Static_assert(sizeof(struct Scratch) <=
                   DUCK_DEFLATE_SCRATCH_U32 * sizeof(uint32_t),
               "scratch layout exceeds advertised size");

struct Deflate {
    struct Scratch *sc;
    const unsigned char *data;
    size_t data_len;
    unsigned char *out;
    size_t out_cap;
    size_t out_pos;
    uint64_t acc;
    uint32_t nbits;
    int err;
    size_t l_len;
    int64_t opt_len;
    int64_t static_len;
    size_t win_off;
    size_t strstart;
    int64_t block_start;
};

/* Closed forms of sealed_length_code /
 * sealed_dist_code's linear scans over
 * BASE_LENGTH / BASE_DIST (the bases are
 * power-of-two ladders); verified equal to the
 * scans over the full domains (len-3 0..255,
 * dist-1 0..32505). */
static int length_code(uint32_t len_minus3)
{
    uint32_t b;
    if (len_minus3 >= 255)
        return 28;
    if (len_minus3 < 8)
        return (int)len_minus3;
    b = 31 - (uint32_t)__builtin_clz(len_minus3);
    return (int)(4 * b + ((len_minus3 >> (b - 2)) & 3) - 4);
}

static int dist_code(uint32_t dist_minus1)
{
    uint32_t b;
    if (dist_minus1 < 4)
        return (int)dist_minus1;
    b = 31 - (uint32_t)__builtin_clz(dist_minus1);
    return (int)(2 * b + ((dist_minus1 >> (b - 1)) & 1));
}

static uint32_t reverse_code(uint32_t code, uint32_t n)
{
    uint32_t rev = 0;
    uint32_t i;
    for (i = 0; i < n; i++)
        rev = (rev << 1) | ((code >> i) & 1);
    return rev;
}

static void put_byte(struct Deflate *s, unsigned char b)
{
    if (s->out_pos < s->out_cap)
        s->out[s->out_pos++] = b;
    else
        s->err = 1;
}

/* sealed_put_bits / sealed_put_code (codes are
 * stored pre-reversed, so both are this). The
 * Rattle writer keeps nbits <= 7 with a u32
 * accumulator; this keeps nbits < 32 in a u64
 * and stores 4 bytes at a time. Same bit stream:
 * bits above nbits in acc are always zero (every
 * value fits its n), and flush_partial emits the
 * same zero-padded final byte(s) the Rattle
 * stored/last flush emits. */
static inline void put_bits(struct Deflate *s,
                            uint32_t value, uint32_t n)
{
    s->acc |= (uint64_t)value << s->nbits;
    s->nbits += n;
    if (s->nbits >= 32) {
        uint32_t w = (uint32_t)s->acc;
        if (s->out_cap - s->out_pos >= 4) {
            memcpy(s->out + s->out_pos, &w, 4);
            s->out_pos += 4;
        } else {
            int i;
            for (i = 0; i < 4; i++)
                put_byte(s,
                         (unsigned char)(w >> (8 * i)));
        }
        s->acc >>= 32;
        s->nbits -= 32;
    }
}

/* Emit the pending partial byte(s), zero-padded,
 * and reset the accumulator (stored-block
 * alignment and final flush). */
static void flush_partial(struct Deflate *s)
{
    while (s->nbits > 0) {
        put_byte(s, (unsigned char)(s->acc & 0xff));
        s->acc >>= 8;
        s->nbits = s->nbits > 8 ? s->nbits - 8 : 0;
    }
    s->acc = 0;
}

static void canonical_codes(const uint16_t *lens, size_t n,
                            uint32_t *codes)
{
    uint32_t bl_count[16];
    uint32_t next_code[16];
    uint32_t code = 0;
    size_t i;
    int bits;
    memset(bl_count, 0, sizeof(bl_count));
    for (i = 0; i < n; i++) {
        if (lens[i] > 0)
            bl_count[lens[i]]++;
    }
    for (bits = 1; bits < 16; bits++) {
        code = (code + bl_count[bits - 1]) << 1;
        next_code[bits] = code;
    }
    memset(codes, 0, n * sizeof(uint32_t));
    for (i = 0; i < n; i++) {
        if (lens[i] > 0) {
            codes[i] =
                reverse_code(next_code[lens[i]], lens[i]);
            next_code[lens[i]]++;
        }
    }
}

static void init_block(struct Deflate *s)
{
    s->l_len = 0;
    memset(s->sc->dyn_l_freq, 0,
           sizeof(s->sc->dyn_l_freq));
    memset(s->sc->dyn_d_freq, 0,
           sizeof(s->sc->dyn_d_freq));
    memset(s->sc->bl_freq, 0, sizeof(s->sc->bl_freq));
    s->sc->dyn_l_freq[256] = 1;
    s->opt_len = 0;
    s->static_len = 0;
}

static void pqdown(uint16_t *heap, size_t heap_len,
                   const uint32_t *f,
                   const uint16_t *depth, size_t start)
{
    /* smaller(n, m): freq, then depth. */
    uint16_t v = heap[start];
    size_t k = start;
    size_t j = k << 1;
    while (j <= heap_len) {
        if (j < heap_len) {
            uint16_t a = heap[j + 1];
            uint16_t b = heap[j];
            if (f[a] < f[b] ||
                (f[a] == f[b] && depth[a] <= depth[b]))
                j++;
        }
        if (f[v] < f[heap[j]] ||
            (f[v] == f[heap[j]] &&
             depth[v] <= depth[heap[j]]))
            break;
        heap[k] = heap[j];
        k = j;
        j <<= 1;
    }
    heap[k] = v;
}

/* trees.c build_tree + gen_bitlen + gen_codes.
 * static_lens NULL means no static tree (bl tree).
 * lens/codes are HEAP_SIZE-sized so
 * lens[max_code + 1] reads the first internal
 * node's length, the scan/send-tree shape. */
static int build_tree(struct Deflate *s,
                      const uint32_t *freq, int elems,
                      const uint16_t *static_lens,
                      const uint32_t *extra, int base,
                      uint32_t max_length, uint16_t *len,
                      uint32_t *codes)
{
    struct Scratch *sc = s->sc;
    uint32_t *f = sc->f;
    uint16_t *dad = sc->dad;
    uint16_t *depth = sc->depth;
    uint16_t *heap = sc->heap;
    size_t heap_len = 0;
    size_t heap_max = HEAP_SIZE;
    int max_code = -1;
    int n;
    size_t k;
    int node;

    memset(f, 0, HEAP_SIZE * sizeof(uint32_t));
    memset(dad, 0, HEAP_SIZE * sizeof(uint16_t));
    memset(len, 0, HEAP_SIZE * sizeof(uint16_t));
    memset(depth, 0, HEAP_SIZE * sizeof(uint16_t));
    for (n = 0; n < elems; n++)
        f[n] = freq[n];
    for (n = 0; n < elems; n++) {
        if (f[n] != 0) {
            heap_len++;
            heap[heap_len] = (uint16_t)n;
            max_code = n;
            depth[n] = 0;
        } else {
            len[n] = 0;
        }
    }
    while (heap_len < 2) {
        int nd;
        if (max_code < 2) {
            max_code++;
            nd = max_code;
        } else {
            nd = 0;
        }
        heap_len++;
        heap[heap_len] = (uint16_t)nd;
        f[nd] = 1;
        depth[nd] = 0;
        s->opt_len -= 1;
        if (static_lens != NULL)
            s->static_len -= static_lens[nd];
    }
    for (k = heap_len / 2; k >= 1; k--) {
        pqdown(heap, heap_len, f, depth, k);
        if (k == 1)
            break;
    }
    node = elems;
    for (;;) {
        uint16_t n1 = heap[1];
        uint16_t m1;
        heap[1] = heap[heap_len];
        heap_len--;
        pqdown(heap, heap_len, f, depth, 1);
        m1 = heap[1];
        heap_max--;
        heap[heap_max] = n1;
        heap_max--;
        heap[heap_max] = m1;
        f[node] = f[n1] + f[m1];
        depth[node] =
            (depth[n1] >= depth[m1] ? depth[n1]
                                     : depth[m1]) +
            1;
        dad[n1] = (uint16_t)node;
        dad[m1] = (uint16_t)node;
        heap[1] = (uint16_t)node;
        node++;
        pqdown(heap, heap_len, f, depth, 1);
        if (heap_len < 2)
            break;
    }
    heap_max--;
    heap[heap_max] = heap[1];
    /* gen_bitlen */
    {
        uint32_t bl_count[16];
        uint32_t next_code[16];
        uint32_t code = 0;
        int64_t overflow = 0;
        size_t h;
        int bits;
        int nd;
        memset(bl_count, 0, sizeof(bl_count));
        len[heap[heap_max]] = 0;
        for (h = heap_max + 1; h < HEAP_SIZE; h++) {
            uint16_t cur = heap[h];
            uint32_t b = (uint32_t)len[dad[cur]] + 1;
            if (b > max_length) {
                b = max_length;
                overflow++;
            }
            len[cur] = (uint16_t)b;
            if ((int)cur <= max_code) {
                uint32_t xbits =
                    (int)cur >= base
                        ? extra[cur - base]
                        : 0;
                bl_count[b]++;
                s->opt_len +=
                    (int64_t)f[cur] * (b + xbits);
                if (static_lens != NULL)
                    s->static_len +=
                        (int64_t)f[cur] *
                        (static_lens[cur] + xbits);
            }
        }
        if (overflow > 0) {
            for (;;) {
                int b = (int)max_length - 1;
                while (bl_count[b] == 0)
                    b--;
                bl_count[b]--;
                bl_count[b + 1] += 2;
                bl_count[max_length]--;
                overflow -= 2;
                if (overflow <= 0)
                    break;
            }
            {
                size_t hh = HEAP_SIZE;
                int b;
                for (b = (int)max_length; b >= 1; b--) {
                    uint32_t nn = bl_count[b];
                    while (nn != 0) {
                        uint16_t m;
                        hh--;
                        m = heap[hh];
                        if ((int)m > max_code)
                            continue;
                        if (len[m] != b) {
                            s->opt_len +=
                                (int64_t)(b - len[m]) *
                                f[m];
                            len[m] = (uint16_t)b;
                        }
                        nn--;
                    }
                }
            }
        }
        /* gen_codes */
        for (bits = 1; bits < 16; bits++) {
            code = (code + bl_count[bits - 1]) << 1;
            next_code[bits] = code;
        }
        memset(codes, 0, HEAP_SIZE * sizeof(uint32_t));
        for (nd = 0; nd <= max_code; nd++) {
            if (len[nd] > 0) {
                codes[nd] = reverse_code(
                    next_code[len[nd]], len[nd]);
                next_code[len[nd]]++;
            }
        }
    }
    return max_code;
}

/* trees.c scan_tree: tally code-length runs into
 * bl_freq. */
static void scan_tree(struct Deflate *s,
                      const uint16_t *lens, int max_code)
{
    int prevlen = -1;
    uint32_t nextlen = lens[0];
    size_t count = 0;
    size_t max_count = 7;
    size_t min_count = 4;
    int n;
    if (nextlen == 0) {
        max_count = 138;
        min_count = 3;
    }
    for (n = 0; n <= max_code; n++) {
        uint32_t curlen = nextlen;
        nextlen = lens[n + 1];
        count++;
        /* The final run flushes at max_code even
         * when lens[max_code + 1] (the first
         * internal node's length) equals it. */
        if (count < max_count && curlen == nextlen &&
            n < max_code)
            continue;
        if (count < min_count) {
            s->sc->bl_freq[curlen] += (uint32_t)count;
        } else if (curlen != 0) {
            if ((int)curlen != prevlen) {
                s->sc->bl_freq[curlen] += 1;
                count--;
            }
            s->sc->bl_freq[16] += 1;
        } else if (count <= 10) {
            s->sc->bl_freq[17] += 1;
        } else {
            s->sc->bl_freq[18] += 1;
        }
        count = 0;
        prevlen = (int)curlen;
        if (nextlen == 0) {
            max_count = 138;
            min_count = 3;
        } else if (curlen == nextlen) {
            max_count = 6;
            min_count = 3;
        } else {
            max_count = 7;
            min_count = 4;
        }
    }
}

/* trees.c send_tree: emit code-length runs. */
static void send_tree(struct Deflate *s,
                      const uint16_t *lens, int max_code,
                      const uint16_t *bl_lens,
                      const uint32_t *bl_codes)
{
    int prevlen = -1;
    uint32_t nextlen = lens[0];
    size_t count = 0;
    size_t max_count = 7;
    size_t min_count = 4;
    int n;
    if (nextlen == 0) {
        max_count = 138;
        min_count = 3;
    }
    for (n = 0; n <= max_code; n++) {
        uint32_t curlen = nextlen;
        nextlen = lens[n + 1];
        count++;
        if (count < max_count && curlen == nextlen &&
            n < max_code)
            continue;
        if (count < min_count) {
            size_t j;
            for (j = 0; j < count; j++)
                put_bits(s, bl_codes[curlen],
                         bl_lens[curlen]);
        } else if (curlen != 0) {
            if ((int)curlen != prevlen) {
                put_bits(s, bl_codes[curlen],
                         bl_lens[curlen]);
                count--;
            }
            put_bits(s, bl_codes[16], bl_lens[16]);
            put_bits(s, (uint32_t)(count - 3), 2);
        } else if (count <= 10) {
            put_bits(s, bl_codes[17], bl_lens[17]);
            put_bits(s, (uint32_t)(count - 3), 3);
        } else {
            put_bits(s, bl_codes[18], bl_lens[18]);
            put_bits(s, (uint32_t)(count - 11), 7);
        }
        count = 0;
        prevlen = (int)curlen;
        if (nextlen == 0) {
            max_count = 138;
            min_count = 3;
        } else if (curlen == nextlen) {
            max_count = 6;
            min_count = 3;
        } else {
            max_count = 7;
            min_count = 4;
        }
    }
}

static void compress_block(struct Deflate *s,
                           const uint16_t *l_lens,
                           const uint32_t *l_codes,
                           const uint16_t *d_lens,
                           const uint32_t *d_codes)
{
    size_t lx;
    for (lx = 0; lx < s->l_len; lx++) {
        uint32_t lc = s->sc->l_buf[lx];
        uint32_t dist = s->sc->d_buf[lx];
        if (dist == 0) {
            put_bits(s, l_codes[lc], l_lens[lc]);
        } else {
            int code = length_code(lc);
            uint32_t extra;
            uint32_t dm1;
            int dcode;
            uint32_t dextra;
            put_bits(s, l_codes[code + 257],
                     l_lens[code + 257]);
            extra = EXTRA_LBITS[code];
            if (extra > 0)
                put_bits(s, lc - BASE_LENGTH[code],
                         extra);
            dm1 = dist - 1;
            dcode = dist_code(dm1);
            put_bits(s, d_codes[dcode], d_lens[dcode]);
            dextra = EXTRA_DBITS[dcode];
            if (dextra > 0)
                put_bits(s, dm1 - BASE_DIST[dcode],
                         dextra);
        }
    }
    put_bits(s, l_codes[256], l_lens[256]);
}

/* trees.c _tr_flush_block: build trees, choose
 * stored / static / dynamic by bit length. */
static void flush_block(struct Deflate *s, int last)
{
    struct Scratch *sc = s->sc;
    int64_t stored_len =
        (int64_t)s->strstart - s->block_start;
    int stored_ok = s->block_start >= 0;
    int l_max;
    int d_max;
    int max_blindex;
    int64_t opt_lenb;
    int64_t static_lenb;
    uint32_t last_bit = last ? 1 : 0;
    int i;

    for (i = 0; i < 288; i++)
        sc->static_l_lens[i] =
            i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8;
    for (i = 0; i < D_CODES; i++)
        sc->static_d_lens[i] = 5;
    l_max = build_tree(s, sc->dyn_l_freq, L_CODES,
                       sc->static_l_lens, EXTRA_LBITS,
                       257, 15, sc->l_lens, sc->l_codes);
    d_max = build_tree(s, sc->dyn_d_freq, D_CODES,
                       sc->static_d_lens, EXTRA_DBITS, 0,
                       15, sc->d_lens, sc->d_codes);
    memset(sc->bl_freq, 0, sizeof(sc->bl_freq));
    scan_tree(s, sc->l_lens, l_max);
    scan_tree(s, sc->d_lens, d_max);
    build_tree(s, sc->bl_freq, BL_CODES, NULL,
               EXTRA_BLBITS, 0, 7, sc->bl_lens,
               sc->bl_codes);
    max_blindex = BL_CODES - 1;
    while (max_blindex >= 3) {
        if (sc->bl_freq[BL_ORDER[max_blindex]] != 0)
            break;
        max_blindex--;
    }
    s->opt_len += 3 * (max_blindex + 1) + 5 + 5 + 4;
    opt_lenb = (s->opt_len + 3 + 7) >> 3;
    static_lenb = (s->static_len + 3 + 7) >> 3;
    if (static_lenb <= opt_lenb)
        opt_lenb = static_lenb;
    if (stored_ok && stored_len >= 0 &&
        stored_len <= 65535 &&
        stored_len + 4 <= opt_lenb) {
        size_t sl = (size_t)stored_len;
        size_t start =
            s->win_off + (size_t)s->block_start;
        put_bits(s, last_bit, 3);
        flush_partial(s);
        put_byte(s, (unsigned char)(sl & 0xff));
        put_byte(s, (unsigned char)((sl >> 8) & 0xff));
        put_byte(s, (unsigned char)(~sl & 0xff));
        put_byte(s,
                 (unsigned char)((~sl >> 8) & 0xff));
        if (sl <= s->out_cap - s->out_pos) {
            if (sl != 0)
                memcpy(s->out + s->out_pos,
                       s->data + start, sl);
            s->out_pos += sl;
        } else {
            s->err = 1;
        }
    } else if (static_lenb == opt_lenb) {
        put_bits(s, (1 << 1) | last_bit, 3);
        canonical_codes(sc->static_l_lens, 288,
                        sc->static_l_codes);
        canonical_codes(sc->static_d_lens, D_CODES,
                        sc->static_d_codes);
        compress_block(s, sc->static_l_lens,
                       sc->static_l_codes,
                       sc->static_d_lens,
                       sc->static_d_codes);
    } else {
        int rank;
        put_bits(s, (2 << 1) | last_bit, 3);
        put_bits(s, (uint32_t)(l_max + 1 - 257), 5);
        put_bits(s, (uint32_t)(d_max + 1 - 1), 5);
        put_bits(s, (uint32_t)(max_blindex + 1 - 4), 4);
        for (rank = 0; rank <= max_blindex; rank++)
            put_bits(s, sc->bl_lens[BL_ORDER[rank]], 3);
        send_tree(s, sc->l_lens, l_max, sc->bl_lens,
                  sc->bl_codes);
        send_tree(s, sc->d_lens, d_max, sc->bl_lens,
                  sc->bl_codes);
        compress_block(s, sc->l_lens, sc->l_codes,
                       sc->d_lens, sc->d_codes);
    }
    init_block(s);
    s->block_start = (int64_t)s->strstart;
    if (last)
        flush_partial(s);
}

static uint32_t adler32_of(const unsigned char *data,
                           size_t len)
{
    /* Deferred modulo in batches of NMAX = 5552,
     * as sealed_adler32. */
    uint32_t a = 1;
    uint32_t b = 0;
    size_t pos = 0;
    while (pos < len) {
        size_t take =
            len - pos > 5552 ? 5552 : len - pos;
        size_t end = pos + take;
        while (pos < end) {
            a += data[pos];
            b += a;
            pos++;
        }
        a %= 65521;
        b %= 65521;
    }
    return (b << 16) | a;
}

int duck_c_zlib_deflate1(const unsigned char *in,
                         size_t in_len,
                         unsigned char *out,
                         size_t out_cap, size_t *out_len,
                         uint32_t *scratch,
                         size_t scratch_len)
{
    struct Deflate s;
    struct Scratch *sc;
    size_t lookahead = 0;
    size_t avail;
    uint32_t adler;

    if (out == NULL || out_len == NULL ||
        scratch == NULL)
        return -1;
    if (in == NULL && in_len != 0)
        return -1;
    if (scratch_len < DUCK_DEFLATE_SCRATCH_U32)
        return -1;
    sc = (struct Scratch *)scratch;
    s.sc = sc;
    s.data = in;
    s.data_len = in_len;
    s.out = out;
    s.out_cap = out_cap;
    s.out_pos = 0;
    s.acc = 0;
    s.nbits = 0;
    s.err = 0;
    s.win_off = 0;
    s.strstart = 0;
    s.block_start = 0;
    init_block(&s);
    /* Header 0x78 0x01: 32K window, fastest
     * (level 1 FLEVEL), check bits valid. */
    put_byte(&s, 0x78);
    put_byte(&s, 0x01);
    memset(sc->head, 0, sizeof(sc->head));
    /* Batch 12 audit: prev is cleared too. The
     * caller passes uninitialized scratch
     * capacity, and the window slide reads and
     * transforms every prev slot, including
     * never-inserted ones -- an indeterminate
     * read (the transformed values are never
     * observed via the chain, but the read
     * itself is the defect). Output bytes are
     * unchanged: chain-observed slots were
     * always written at insert. */
    memset(sc->prev, 0, sizeof(sc->prev));
    avail = in_len;
    for (;;) {
        size_t abs_pos;
        uint32_t hash_head = 0;
        size_t match_len = 0;
        size_t match_start = 0;
        int bflush;

        if (lookahead < 262) {
            /* fill_window: slide, then top up. */
            if (s.strstart >= 32768 + 32506) {
                size_t i;
                s.win_off += 32768;
                s.strstart -= 32768;
                s.block_start -= 32768;
                for (i = 0; i < 32768; i++) {
                    sc->head[i] =
                        sc->head[i] >= 32768
                            ? (uint16_t)(sc->head[i] -
                                         32768)
                            : 0;
                    sc->prev[i] =
                        sc->prev[i] >= 32768
                            ? (uint16_t)(sc->prev[i] -
                                         32768)
                            : 0;
                }
            }
            {
                size_t more =
                    65536 - lookahead - s.strstart;
                if (more > 0 && avail > 0) {
                    size_t take =
                        more < avail ? more : avail;
                    lookahead += take;
                    avail -= take;
                }
            }
            if (lookahead == 0)
                break;
        }
        abs_pos = s.win_off + s.strstart;
        if (lookahead >= 3) {
            size_t h =
                (((size_t)in[abs_pos] << 10) ^
                 ((size_t)in[abs_pos + 1] << 5) ^
                 (size_t)in[abs_pos + 2]) &
                0x7fff;
            hash_head = sc->head[h];
            sc->prev[s.strstart & 32767] =
                (uint16_t)hash_head;
            sc->head[h] = (uint16_t)s.strstart;
        }
        if (hash_head != 0 &&
            (int64_t)s.strstart - (int64_t)hash_head <=
                32506) {
            /* longest_match, level-1 parameters. */
            size_t cap =
                lookahead < 258 ? lookahead : 258;
            size_t max_len = cap > 8 ? 8 : cap;
            size_t best_len = 2;
            size_t chain = 4;
            int64_t limit = s.strstart > 32506
                                ? (int64_t)s.strstart -
                                      32506
                                : 0;
            int64_t cur = hash_head;
            for (;;) {
                size_t c = (size_t)cur;
                size_t abs_c = s.win_off + c;
                if (in[abs_c + best_len] ==
                        in[abs_pos + best_len] &&
                    in[abs_c + best_len - 1] ==
                        in[abs_pos + best_len - 1] &&
                    in[abs_c] == in[abs_pos] &&
                    in[abs_c + 1] == in[abs_pos + 1]) {
                    size_t len = 2;
                    while (len < cap) {
                        if (len + 8 <= cap &&
                            abs_c + len + 8 <= in_len &&
                            abs_pos + len + 8 <=
                                in_len) {
                            uint64_t a;
                            uint64_t b;
                            uint64_t x;
                            memcpy(&a,
                                   in + abs_c + len, 8);
                            memcpy(&b,
                                   in + abs_pos + len,
                                   8);
                            x = a ^ b;
                            if (x == 0) {
                                len += 8;
                                continue;
                            }
                            len += (size_t)(
                                __builtin_ctzll(x) / 8);
                            break;
                        }
                        if (in[abs_c + len] !=
                            in[abs_pos + len])
                            break;
                        len++;
                    }
                    if (len > best_len) {
                        match_start = c;
                        best_len = len;
                        if (len >= max_len)
                            break;
                    }
                }
                cur = sc->prev[c & 32767];
                chain--;
                if (!(cur > limit && chain != 0))
                    break;
            }
            if (best_len >= 3)
                match_len = best_len;
        }
        if (match_len >= 3) {
            uint32_t dist;
            if (match_len > lookahead)
                match_len = lookahead;
            dist = (uint32_t)(s.strstart - match_start);
            sc->l_buf[s.l_len] =
                (uint8_t)(match_len - 3);
            sc->d_buf[s.l_len] = (uint16_t)dist;
            s.l_len++;
            sc->dyn_l_freq[length_code(
                               (uint32_t)(match_len -
                                          3)) +
                           257]++;
            sc->dyn_d_freq[dist_code(dist - 1)]++;
            bflush = s.l_len == LIT_BUFSIZE - 1;
            lookahead -= match_len - 1;
            if (match_len <= 4 && lookahead >= 3) {
                /* Insert every covered position
                 * after the match start. */
                size_t m = match_len - 1;
                while (m != 0) {
                    size_t ap;
                    size_t h;
                    s.strstart++;
                    ap = s.win_off + s.strstart;
                    h = (((size_t)in[ap] << 10) ^
                         ((size_t)in[ap + 1] << 5) ^
                         (size_t)in[ap + 2]) &
                        0x7fff;
                    sc->prev[s.strstart & 32767] =
                        sc->head[h];
                    sc->head[h] =
                        (uint16_t)s.strstart;
                    m--;
                }
                s.strstart++;
            } else {
                s.strstart += match_len;
            }
            lookahead -= 1;
        } else {
            unsigned char lit = in[abs_pos];
            sc->l_buf[s.l_len] = lit;
            sc->d_buf[s.l_len] = 0;
            s.l_len++;
            sc->dyn_l_freq[lit]++;
            bflush = s.l_len == LIT_BUFSIZE - 1;
            lookahead -= 1;
            s.strstart += 1;
        }
        if (bflush)
            flush_block(&s, 0);
    }
    flush_block(&s, 1);
    adler = adler32_of(in, in_len);
    put_byte(&s, (unsigned char)(adler >> 24));
    put_byte(&s, (unsigned char)(adler >> 16));
    put_byte(&s, (unsigned char)(adler >> 8));
    put_byte(&s, (unsigned char)adler);
    if (s.err)
        return -1;
    *out_len = s.out_pos;
    return 0;
}
