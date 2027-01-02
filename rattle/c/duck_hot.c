/* duck-rattle C hot kernels (batch 8 S9): see
 * duck_hot.h and README.md in this directory.
 *
 * SHA-256 compression has two implementations:
 * SHA-NI intrinsics when CPUID leaf 7 EBX bit 29
 * says the processor has them, portable C
 * otherwise. Both are pinned byte-identical to
 * the pure-Rattle sealed_pbkdf2 by the S6 vectors
 * and the on/off differential; the envelope bytes
 * do not change either way.
 *
 * No libc calls: this file must link into the
 * static-pie image without pulling new undefined
 * symbols beyond what imports.o already names
 * (exit/mprotect/pthread_*). Keep it that way --
 * no malloc, no memcpy calls the compiler cannot
 * inline (small fixed copies only), no libm.
 */
#include "duck_hot.h"

static const uint32_t K256[64] = {
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
    0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
    0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
    0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
    0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
    0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
    0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
    0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
    0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u,
};

static const uint32_t H256_INIT[8] = {
    0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
    0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u,
};

#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))

static void compress_portable(uint32_t h[8],
                              const unsigned char *block)
{
    uint32_t w[64];
    int i;
    for (i = 0; i < 16; i++)
        w[i] = ((uint32_t)block[4 * i] << 24) |
               ((uint32_t)block[4 * i + 1] << 16) |
               ((uint32_t)block[4 * i + 2] << 8) |
               (uint32_t)block[4 * i + 3];
    for (i = 16; i < 64; i++) {
        uint32_t s0 = ROR(w[i - 15], 7) ^ ROR(w[i - 15], 18) ^
                      (w[i - 15] >> 3);
        uint32_t s1 = ROR(w[i - 2], 17) ^ ROR(w[i - 2], 19) ^
                      (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    {
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
        uint32_t e = h[4], f = h[5], g = h[6], hh = h[7];
        for (i = 0; i < 64; i++) {
            uint32_t s1 = ROR(e, 6) ^ ROR(e, 11) ^ ROR(e, 25);
            uint32_t ch = (e & f) ^ (~e & g);
            uint32_t t1 = hh + s1 + ch + K256[i] + w[i];
            uint32_t s0 = ROR(a, 2) ^ ROR(a, 13) ^ ROR(a, 22);
            uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            uint32_t t2 = s0 + maj;
            hh = g; g = f; f = e; e = d + t1;
            d = c; c = b; b = a; a = t1 + t2;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d;
        h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }
}

#if defined(__x86_64__) && (defined(__GNUC__) || defined(__clang__))
#define DUCK_HAVE_SHA_NI_PATH 1
#include <immintrin.h>

/* SHA-NI compression (Intel SHA extensions sample
 * shape). Compiled with a target attribute so the
 * rest of the file stays baseline x86-64; only
 * called after the CPUID check below. */
__attribute__((target("sha,sse4.1,ssse3")))
static void compress_sha_ni(uint32_t h[8],
                            const unsigned char *block)
{
    __m128i state0, state1, tmp, msg, abcd_save, efgh_save;
    __m128i msg0, msg1, msg2, msg3;
    const __m128i mask = _mm_set_epi64x(
        0x0c0d0e0f08090a0bLL, 0x0405060700010203LL);

    tmp = _mm_loadu_si128((const __m128i *)h);
    state1 = _mm_loadu_si128((const __m128i *)(h + 4));
    tmp = _mm_shuffle_epi32(tmp, 0xB1);
    state1 = _mm_shuffle_epi32(state1, 0x1B);
    state0 = _mm_alignr_epi8(tmp, state1, 8);
    state1 = _mm_blend_epi16(state1, tmp, 0xF0);
    abcd_save = state0;
    efgh_save = state1;

#define RND4(i, m)                                                     \
    do {                                                               \
        msg = _mm_add_epi32(                                           \
            (m),                                                       \
            _mm_set_epi32((int)K256[i + 3], (int)K256[i + 2],          \
                          (int)K256[i + 1], (int)K256[i]));            \
        state1 = _mm_sha256rnds2_epu32(state1, state0, msg);           \
        msg = _mm_shuffle_epi32(msg, 0x0E);                            \
        state0 = _mm_sha256rnds2_epu32(state0, state1, msg);           \
    } while (0)
#define SCHED(m0, m1, m2, m3)                                         \
    do {                                                               \
        (m0) = _mm_sha256msg1_epu32((m0), (m1));                       \
        (m0) = _mm_add_epi32((m0), _mm_alignr_epi8((m3), (m2), 4));    \
        (m0) = _mm_sha256msg2_epu32((m0), (m3));                       \
    } while (0)

    msg0 = _mm_shuffle_epi8(
        _mm_loadu_si128((const __m128i *)(block + 0)), mask);
    RND4(0, msg0);
    msg1 = _mm_shuffle_epi8(
        _mm_loadu_si128((const __m128i *)(block + 16)), mask);
    RND4(4, msg1);
    msg2 = _mm_shuffle_epi8(
        _mm_loadu_si128((const __m128i *)(block + 32)), mask);
    RND4(8, msg2);
    msg3 = _mm_shuffle_epi8(
        _mm_loadu_si128((const __m128i *)(block + 48)), mask);
    RND4(12, msg3);
    SCHED(msg0, msg1, msg2, msg3); RND4(16, msg0);
    SCHED(msg1, msg2, msg3, msg0); RND4(20, msg1);
    SCHED(msg2, msg3, msg0, msg1); RND4(24, msg2);
    SCHED(msg3, msg0, msg1, msg2); RND4(28, msg3);
    SCHED(msg0, msg1, msg2, msg3); RND4(32, msg0);
    SCHED(msg1, msg2, msg3, msg0); RND4(36, msg1);
    SCHED(msg2, msg3, msg0, msg1); RND4(40, msg2);
    SCHED(msg3, msg0, msg1, msg2); RND4(44, msg3);
    SCHED(msg0, msg1, msg2, msg3); RND4(48, msg0);
    SCHED(msg1, msg2, msg3, msg0); RND4(52, msg1);
    SCHED(msg2, msg3, msg0, msg1); RND4(56, msg2);
    SCHED(msg3, msg0, msg1, msg2); RND4(60, msg3);
#undef RND4
#undef SCHED

    state0 = _mm_add_epi32(state0, abcd_save);
    state1 = _mm_add_epi32(state1, efgh_save);
    tmp = _mm_shuffle_epi32(state0, 0x1B);
    state1 = _mm_shuffle_epi32(state1, 0xB1);
    msg = _mm_alignr_epi8(state1, tmp, 8);
    state1 = _mm_blend_epi16(tmp, state1, 0xF0);
    _mm_storeu_si128((__m128i *)h, state1);
    _mm_storeu_si128((__m128i *)(h + 4), msg);
}

static int cpu_has_sha_ni(void)
{
    unsigned int eax, ebx, ecx, edx;
    /* Leaf 7 subleaf 0, EBX bit 29 = SHA. */
    __asm__ volatile("cpuid"
                     : "=a"(eax), "=b"(ebx), "=c"(ecx), "=d"(edx)
                     : "a"(7), "c"(0));
    (void)eax; (void)ecx; (void)edx;
    return (ebx >> 29) & 1u;
}
#endif /* x86-64 gcc/clang */

typedef void (*compress_fn)(uint32_t h[8],
                            const unsigned char *block);

static compress_fn pick_compress(void)
{
#if defined(DUCK_HAVE_SHA_NI_PATH)
    if (cpu_has_sha_ni())
        return compress_sha_ni;
#endif
    return compress_portable;
}

/* Digest of (64-byte prefix already compressed into
 * h_in) || data, written as 32 big-endian bytes.
 * Same shape as sealed_sha256_digest_from(mid, 64,
 * data) in sealed.rt. */
static void digest_from_midstate(compress_fn compress,
                                 const uint32_t h_in[8],
                                 const unsigned char *data,
                                 size_t len,
                                 unsigned char out[32])
{
    uint32_t h[8];
    size_t off = 0;
    int i;
    for (i = 0; i < 8; i++)
        h[i] = h_in[i];
    while (len - off >= 64) {
        compress(h, data + off);
        off += 64;
    }
    {
        unsigned char tail[128];
        size_t rem = len - off;
        size_t tail_len = rem < 56 ? 64 : 128;
        uint64_t bits = (uint64_t)(64 + len) * 8u;
        size_t j;
        for (j = 0; j < rem; j++)
            tail[j] = data[off + j];
        tail[rem] = 0x80;
        for (j = rem + 1; j < tail_len; j++)
            tail[j] = 0;
        for (j = 0; j < 8; j++)
            tail[tail_len - 8 + j] =
                (unsigned char)(bits >> (56 - 8 * j));
        compress(h, tail);
        if (tail_len == 128)
            compress(h, tail + 64);
    }
    for (i = 0; i < 8; i++) {
        out[4 * i] = (unsigned char)(h[i] >> 24);
        out[4 * i + 1] = (unsigned char)(h[i] >> 16);
        out[4 * i + 2] = (unsigned char)(h[i] >> 8);
        out[4 * i + 3] = (unsigned char)h[i];
    }
}

/* Plain SHA-256 of data (for hashing an over-long
 * HMAC key), 32 big-endian bytes. */
static void sha256_whole(compress_fn compress,
                         const unsigned char *data, size_t len,
                         unsigned char out[32])
{
    /* Reuse the midstate form with a zero-length
     * prefix trick: compress nothing first, so run
     * the same padding with total = len. */
    uint32_t h[8];
    size_t off = 0;
    int i;
    for (i = 0; i < 8; i++)
        h[i] = H256_INIT[i];
    while (len - off >= 64) {
        compress(h, data + off);
        off += 64;
    }
    {
        unsigned char tail[128];
        size_t rem = len - off;
        size_t tail_len = rem < 56 ? 64 : 128;
        uint64_t bits = (uint64_t)len * 8u;
        size_t j;
        for (j = 0; j < rem; j++)
            tail[j] = data[off + j];
        tail[rem] = 0x80;
        for (j = rem + 1; j < tail_len; j++)
            tail[j] = 0;
        for (j = 0; j < 8; j++)
            tail[tail_len - 8 + j] =
                (unsigned char)(bits >> (56 - 8 * j));
        compress(h, tail);
        if (tail_len == 128)
            compress(h, tail + 64);
    }
    for (i = 0; i < 8; i++) {
        out[4 * i] = (unsigned char)(h[i] >> 24);
        out[4 * i + 1] = (unsigned char)(h[i] >> 16);
        out[4 * i + 2] = (unsigned char)(h[i] >> 8);
        out[4 * i + 3] = (unsigned char)h[i];
    }
}

int duck_c_pbkdf2_sha256(const unsigned char *material,
                         size_t material_len,
                         const unsigned char *salt,
                         size_t salt_len,
                         uint32_t iters,
                         unsigned char *out)
{
    compress_fn compress;
    unsigned char k[64];
    unsigned char pad[64];
    uint32_t inner[8], outer[8];
    unsigned char u[32], acc[32];
    uint32_t i;
    int j;

    if (iters == 0 || out == NULL)
        return -1;
    if ((material == NULL && material_len != 0) ||
        (salt == NULL && salt_len != 0))
        return -1;

    compress = pick_compress();

    for (j = 0; j < 64; j++)
        k[j] = 0;
    if (material_len > 64) {
        unsigned char hashed[32];
        sha256_whole(compress, material, material_len, hashed);
        for (j = 0; j < 32; j++)
            k[j] = hashed[j];
    } else {
        size_t t;
        for (t = 0; t < material_len; t++)
            k[t] = material[t];
    }
    for (j = 0; j < 64; j++)
        pad[j] = (unsigned char)(k[j] ^ 0x36);
    for (j = 0; j < 8; j++)
        inner[j] = H256_INIT[j];
    compress(inner, pad);
    for (j = 0; j < 64; j++)
        pad[j] = (unsigned char)(k[j] ^ 0x5c);
    for (j = 0; j < 8; j++)
        outer[j] = H256_INIT[j];
    compress(outer, pad);

    /* U1 = HMAC(material, salt || INT32_BE(1)). The
     * salt is streamed through the midstate digest
     * in two pieces only when it fits one tail;
     * longer salts go block by block. Simpler and
     * still exact: digest salt||counter by feeding
     * salt blocks, then a final tail carrying the
     * counter. digest_from_midstate takes one
     * contiguous span, so handle the general case
     * by a small state machine here. */
    {
        uint32_t h[8];
        size_t off = 0;
        size_t total = salt_len + 4;
        unsigned char ih[32];
        for (j = 0; j < 8; j++)
            h[j] = inner[j];
        while (salt_len - off >= 64) {
            compress(h, salt + off);
            off += 64;
        }
        {
            unsigned char tail[128];
            size_t rem = salt_len - off;
            size_t tail_len = rem + 4 < 56 ? 64 : 128;
            uint64_t bits = (uint64_t)(64 + total) * 8u;
            size_t t;
            for (t = 0; t < rem; t++)
                tail[t] = salt[off + t];
            tail[rem] = 0;
            tail[rem + 1] = 0;
            tail[rem + 2] = 0;
            tail[rem + 3] = 1;
            tail[rem + 4] = 0x80;
            for (t = rem + 5; t < tail_len; t++)
                tail[t] = 0;
            for (t = 0; t < 8; t++)
                tail[tail_len - 8 + t] =
                    (unsigned char)(bits >> (56 - 8 * t));
            compress(h, tail);
            if (tail_len == 128)
                compress(h, tail + 64);
        }
        for (j = 0; j < 8; j++) {
            ih[4 * j] = (unsigned char)(h[j] >> 24);
            ih[4 * j + 1] = (unsigned char)(h[j] >> 16);
            ih[4 * j + 2] = (unsigned char)(h[j] >> 8);
            ih[4 * j + 3] = (unsigned char)h[j];
        }
        digest_from_midstate(compress, outer, ih, 32, u);
    }
    for (j = 0; j < 32; j++)
        acc[j] = u[j];

    /* Rounds 2..iters: U = HMAC(material, U). Each
     * side is one compression of a fixed-shape
     * final block (32 data bytes after the 64-byte
     * pad prefix); digest_from_midstate builds it. */
    for (i = 1; i < iters; i++) {
        unsigned char ih[32];
        digest_from_midstate(compress, inner, u, 32, ih);
        digest_from_midstate(compress, outer, ih, 32, u);
        for (j = 0; j < 32; j++)
            acc[j] ^= u[j];
    }
    for (j = 0; j < 32; j++)
        out[j] = acc[j];
    return 0;
}
