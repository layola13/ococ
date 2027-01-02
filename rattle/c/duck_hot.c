/* duck-rattle C hot kernels (batch 8 S9,
 * batch 9 S1): see duck_hot.h and README.md in
 * this directory.
 *
 * SHA-256 compression has two implementations:
 * SHA-NI intrinsics when CPUID leaf 7 EBX bit 29
 * says the processor has them, portable C
 * otherwise. AES-256-GCM likewise: AES-NI +
 * PCLMULQDQ when CPUID/OS state allow, portable
 * C otherwise (see the AES section below). All
 * are pinned byte-identical to the pure-Rattle
 * bodies by the S6 vectors and the on/off
 * differential; the envelope bytes do not
 * change either way.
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

/* CPU feature dispatch, probed once and cached
 * (batch 9 S1: the AES-GCM kernel is called per
 * sealed record, many of them small, so a CPUID
 * per call would be measurable; PBKDF2 shares the
 * cache). Stored value is features + 1 so 0 means
 * "not probed yet". The atomic builtins are
 * lock-free on x86-64 and pull no new symbols;
 * racing probes compute and store the same value. */
#define DUCK_CPU_SHA_NI 1
#define DUCK_CPU_AES_GCM_NI 2

static int duck_cpu_features_cache;

static int duck_cpu_features(void)
{
    int cached = __atomic_load_n(&duck_cpu_features_cache,
                                 __ATOMIC_RELAXED);
    unsigned int eax, ebx, ecx, edx, max_leaf;
    int features = 0;
    if (cached != 0)
        return cached - 1;
    __asm__ volatile("cpuid"
                     : "=a"(eax), "=b"(ebx), "=c"(ecx), "=d"(edx)
                     : "a"(0), "c"(0));
    max_leaf = eax;
    if (max_leaf >= 1) {
        __asm__ volatile("cpuid"
                         : "=a"(eax), "=b"(ebx), "=c"(ecx),
                           "=d"(edx)
                         : "a"(1), "c"(0));
        /* Leaf 1 ECX: PCLMULQDQ 1, SSSE3 9,
         * SSE4.1 19, AES-NI 25, OSXSAVE 27. The
         * AES-GCM NI path needs all of PCLMULQDQ /
         * SSSE3 / SSE4.1 / AES-NI plus OS XMM state
         * (XCR0 bit 1); no VEX is emitted, so YMM
         * state (bit 2) is not required. */
        if ((ecx & (1u << 1)) && (ecx & (1u << 9)) &&
            (ecx & (1u << 19)) && (ecx & (1u << 25)) &&
            (ecx & (1u << 27))) {
            unsigned int xcr0_lo, xcr0_hi;
            __asm__ volatile("xgetbv"
                             : "=a"(xcr0_lo), "=d"(xcr0_hi)
                             : "c"(0));
            (void)xcr0_hi;
            if (xcr0_lo & 2u)
                features |= DUCK_CPU_AES_GCM_NI;
        }
    }
    if (max_leaf >= 7) {
        /* Leaf 7 subleaf 0, EBX bit 29 = SHA. */
        __asm__ volatile("cpuid"
                         : "=a"(eax), "=b"(ebx), "=c"(ecx),
                           "=d"(edx)
                         : "a"(7), "c"(0));
        if (ebx & (1u << 29))
            features |= DUCK_CPU_SHA_NI;
    }
    __atomic_store_n(&duck_cpu_features_cache, features + 1,
                     __ATOMIC_RELAXED);
    return features;
}

static int cpu_has_sha_ni(void)
{
    return duck_cpu_features() & DUCK_CPU_SHA_NI;
}

static int cpu_has_aes_gcm_ni(void)
{
#ifdef DUCK_FORCE_PORTABLE
    /* Test-only build knob (never defined by
     * build.sh): forces the portable AES-GCM path
     * so it can be differentially tested on an
     * AES-NI machine. */
    return 0;
#else
    return duck_cpu_features() & DUCK_CPU_AES_GCM_NI;
#endif
}
#define DUCK_HAVE_AES_NI_PATH 1
#endif /* x86-64 gcc/clang */

#if !defined(DUCK_HAVE_AES_NI_PATH)
static int cpu_has_aes_gcm_ni(void)
{
    return 0;
}
#endif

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

/* ---- AES-256-GCM (batch 9 S1) ----
 *
 * Second C kernel family: AES-256-GCM encrypt /
 * decrypt, 32-byte key, 12-byte nonce, 16-byte
 * tag, no AAD -- exactly the sealed envelope's
 * shape (sealed_aes_gcm_encrypt / _decrypt and the
 * SealedGcmCtx record path in src/sealed.rt).
 * AES-NI + PCLMULQDQ when CPUID/OS state allow
 * (cpu_has_aes_gcm_ni above), portable C
 * otherwise. Both are pinned byte-identical to
 * the pure-Rattle body, which stays as the
 * DUCK_RATTLE_C=0 rollback and the fallback on
 * any nonzero return here; envelope bytes do not
 * change. No malloc, no IO, no new undefined
 * symbols; all state is stack.
 *
 * GHASH domain: with rev128 the full bit
 * reversal, rev128(GHASH-mul(x, H)) is the
 * ordinary carryless product rev128(x) *
 * rev128(H) mod x^128 + x^7 + x^2 + x + 1 (the
 * Rattle sealed_ghash_mul shift S(v) reverses to
 * multiply-by-x mod that polynomial, R = 0xe1 <<
 * 120 reversing to 0x87). And rev128 of a
 * 16-byte block, read as little-endian u64
 * lanes, is just the per-byte bit reversal of
 * the block bytes in order -- so each block
 * needs a byte-wise bit reverse, no byte shuffle.
 * The tag's GHASH half converts back with the
 * same transform. */

static uint32_t load_be32(const unsigned char *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static void store_be32(unsigned char *p, uint32_t v)
{
    p[0] = (unsigned char)(v >> 24);
    p[1] = (unsigned char)(v >> 16);
    p[2] = (unsigned char)(v >> 8);
    p[3] = (unsigned char)v;
}

static uint64_t load_le64(const unsigned char *p)
{
    uint64_t v = 0;
    int i;
    for (i = 7; i >= 0; i--)
        v = (v << 8) | p[i];
    return v;
}

static void store_le64(unsigned char *p, uint64_t v)
{
    int i;
    for (i = 0; i < 8; i++) {
        p[i] = (unsigned char)v;
        v >>= 8;
    }
}

/* Bit-reverse each byte of a 64-bit word. */
static uint64_t bitrev_bytes64(uint64_t x)
{
    x = ((x & 0x5555555555555555ULL) << 1) |
        ((x >> 1) & 0x5555555555555555ULL);
    x = ((x & 0x3333333333333333ULL) << 2) |
        ((x >> 2) & 0x3333333333333333ULL);
    x = ((x & 0x0f0f0f0f0f0f0f0fULL) << 4) |
        ((x >> 4) & 0x0f0f0f0f0f0f0f0fULL);
    return x;
}

/* ---- portable AES-256 (encrypt block only) ---- */
/* Te0[x] = (2,1,1,3) MixColumns column of S(x),
 * top row in the top byte -- the same table as
 * SEALED_AES_TE0 in sealed.rt. Te1/Te2/Te3 are
 * its 8/16/24-bit right rotations, and S(x) is
 * its second byte, so one table serves the
 * rounds and the key expansion. Table lookups
 * are data-dependent, as in the Rattle body; no
 * constant-time claim beyond the NI path. */
static const uint32_t AES_TE0[256] = {
    0xc66363a5u, 0xf87c7c84u, 0xee777799u, 0xf67b7b8du, 0xfff2f20du, 0xd66b6bbdu,
    0xde6f6fb1u, 0x91c5c554u, 0x60303050u, 0x02010103u, 0xce6767a9u, 0x562b2b7du,
    0xe7fefe19u, 0xb5d7d762u, 0x4dababe6u, 0xec76769au, 0x8fcaca45u, 0x1f82829du,
    0x89c9c940u, 0xfa7d7d87u, 0xeffafa15u, 0xb25959ebu, 0x8e4747c9u, 0xfbf0f00bu,
    0x41adadecu, 0xb3d4d467u, 0x5fa2a2fdu, 0x45afafeau, 0x239c9cbfu, 0x53a4a4f7u,
    0xe4727296u, 0x9bc0c05bu, 0x75b7b7c2u, 0xe1fdfd1cu, 0x3d9393aeu, 0x4c26266au,
    0x6c36365au, 0x7e3f3f41u, 0xf5f7f702u, 0x83cccc4fu, 0x6834345cu, 0x51a5a5f4u,
    0xd1e5e534u, 0xf9f1f108u, 0xe2717193u, 0xabd8d873u, 0x62313153u, 0x2a15153fu,
    0x0804040cu, 0x95c7c752u, 0x46232365u, 0x9dc3c35eu, 0x30181828u, 0x379696a1u,
    0x0a05050fu, 0x2f9a9ab5u, 0x0e070709u, 0x24121236u, 0x1b80809bu, 0xdfe2e23du,
    0xcdebeb26u, 0x4e272769u, 0x7fb2b2cdu, 0xea75759fu, 0x1209091bu, 0x1d83839eu,
    0x582c2c74u, 0x341a1a2eu, 0x361b1b2du, 0xdc6e6eb2u, 0xb45a5aeeu, 0x5ba0a0fbu,
    0xa45252f6u, 0x763b3b4du, 0xb7d6d661u, 0x7db3b3ceu, 0x5229297bu, 0xdde3e33eu,
    0x5e2f2f71u, 0x13848497u, 0xa65353f5u, 0xb9d1d168u, 0x00000000u, 0xc1eded2cu,
    0x40202060u, 0xe3fcfc1fu, 0x79b1b1c8u, 0xb65b5bedu, 0xd46a6abeu, 0x8dcbcb46u,
    0x67bebed9u, 0x7239394bu, 0x944a4adeu, 0x984c4cd4u, 0xb05858e8u, 0x85cfcf4au,
    0xbbd0d06bu, 0xc5efef2au, 0x4faaaae5u, 0xedfbfb16u, 0x864343c5u, 0x9a4d4dd7u,
    0x66333355u, 0x11858594u, 0x8a4545cfu, 0xe9f9f910u, 0x04020206u, 0xfe7f7f81u,
    0xa05050f0u, 0x783c3c44u, 0x259f9fbau, 0x4ba8a8e3u, 0xa25151f3u, 0x5da3a3feu,
    0x804040c0u, 0x058f8f8au, 0x3f9292adu, 0x219d9dbcu, 0x70383848u, 0xf1f5f504u,
    0x63bcbcdfu, 0x77b6b6c1u, 0xafdada75u, 0x42212163u, 0x20101030u, 0xe5ffff1au,
    0xfdf3f30eu, 0xbfd2d26du, 0x81cdcd4cu, 0x180c0c14u, 0x26131335u, 0xc3ecec2fu,
    0xbe5f5fe1u, 0x359797a2u, 0x884444ccu, 0x2e171739u, 0x93c4c457u, 0x55a7a7f2u,
    0xfc7e7e82u, 0x7a3d3d47u, 0xc86464acu, 0xba5d5de7u, 0x3219192bu, 0xe6737395u,
    0xc06060a0u, 0x19818198u, 0x9e4f4fd1u, 0xa3dcdc7fu, 0x44222266u, 0x542a2a7eu,
    0x3b9090abu, 0x0b888883u, 0x8c4646cau, 0xc7eeee29u, 0x6bb8b8d3u, 0x2814143cu,
    0xa7dede79u, 0xbc5e5ee2u, 0x160b0b1du, 0xaddbdb76u, 0xdbe0e03bu, 0x64323256u,
    0x743a3a4eu, 0x140a0a1eu, 0x924949dbu, 0x0c06060au, 0x4824246cu, 0xb85c5ce4u,
    0x9fc2c25du, 0xbdd3d36eu, 0x43acacefu, 0xc46262a6u, 0x399191a8u, 0x319595a4u,
    0xd3e4e437u, 0xf279798bu, 0xd5e7e732u, 0x8bc8c843u, 0x6e373759u, 0xda6d6db7u,
    0x018d8d8cu, 0xb1d5d564u, 0x9c4e4ed2u, 0x49a9a9e0u, 0xd86c6cb4u, 0xac5656fau,
    0xf3f4f407u, 0xcfeaea25u, 0xca6565afu, 0xf47a7a8eu, 0x47aeaee9u, 0x10080818u,
    0x6fbabad5u, 0xf0787888u, 0x4a25256fu, 0x5c2e2e72u, 0x381c1c24u, 0x57a6a6f1u,
    0x73b4b4c7u, 0x97c6c651u, 0xcbe8e823u, 0xa1dddd7cu, 0xe874749cu, 0x3e1f1f21u,
    0x964b4bddu, 0x61bdbddcu, 0x0d8b8b86u, 0x0f8a8a85u, 0xe0707090u, 0x7c3e3e42u,
    0x71b5b5c4u, 0xcc6666aau, 0x904848d8u, 0x06030305u, 0xf7f6f601u, 0x1c0e0e12u,
    0xc26161a3u, 0x6a35355fu, 0xae5757f9u, 0x69b9b9d0u, 0x17868691u, 0x99c1c158u,
    0x3a1d1d27u, 0x279e9eb9u, 0xd9e1e138u, 0xebf8f813u, 0x2b9898b3u, 0x22111133u,
    0xd26969bbu, 0xa9d9d970u, 0x078e8e89u, 0x339494a7u, 0x2d9b9bb6u, 0x3c1e1e22u,
    0x15878792u, 0xc9e9e920u, 0x87cece49u, 0xaa5555ffu, 0x50282878u, 0xa5dfdf7au,
    0x038c8c8fu, 0x59a1a1f8u, 0x09898980u, 0x1a0d0d17u, 0x65bfbfdau, 0xd7e6e631u,
    0x844242c6u, 0xd06868b8u, 0x824141c3u, 0x299999b0u, 0x5a2d2d77u, 0x1e0f0f11u,
    0x7bb0b0cbu, 0xa85454fcu, 0x6dbbbbd6u, 0x2c16163au,
};

#define ROTR32(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
#define AES_SBOX(x) ((AES_TE0[(x)] >> 16) & 0xffu)

static uint32_t aes_sub_word(uint32_t t)
{
    return (AES_SBOX(t >> 24) << 24) |
           (AES_SBOX((t >> 16) & 0xffu) << 16) |
           (AES_SBOX((t >> 8) & 0xffu) << 8) |
           AES_SBOX(t & 0xffu);
}

static void aes256_expand_portable(const unsigned char *key,
                                   uint32_t rk[60])
{
    static const uint32_t rcon[7] = {
        0x01000000u, 0x02000000u, 0x04000000u, 0x08000000u,
        0x10000000u, 0x20000000u, 0x40000000u,
    };
    int i;
    for (i = 0; i < 8; i++)
        rk[i] = load_be32(key + 4 * i);
    for (i = 8; i < 60; i++) {
        uint32_t t = rk[i - 1];
        if (i % 8 == 0)
            t = aes_sub_word((t << 8) | (t >> 24)) ^
                rcon[i / 8 - 1];
        else if (i % 8 == 4)
            t = aes_sub_word(t);
        rk[i] = rk[i - 8] ^ t;
    }
}

static void aes256_block_portable(
    const uint32_t *__restrict__ rk,
    const unsigned char *__restrict__ in,
    unsigned char *__restrict__ out)
{
    uint32_t s0 = load_be32(in) ^ rk[0];
    uint32_t s1 = load_be32(in + 4) ^ rk[1];
    uint32_t s2 = load_be32(in + 8) ^ rk[2];
    uint32_t s3 = load_be32(in + 12) ^ rk[3];
    int r;
    for (r = 1; r <= 13; r++) {
        uint32_t t0 = AES_TE0[s0 >> 24] ^
                      ROTR32(AES_TE0[(s1 >> 16) & 0xffu], 8) ^
                      ROTR32(AES_TE0[(s2 >> 8) & 0xffu], 16) ^
                      ROTR32(AES_TE0[s3 & 0xffu], 24) ^
                      rk[4 * r];
        uint32_t t1 = AES_TE0[s1 >> 24] ^
                      ROTR32(AES_TE0[(s2 >> 16) & 0xffu], 8) ^
                      ROTR32(AES_TE0[(s3 >> 8) & 0xffu], 16) ^
                      ROTR32(AES_TE0[s0 & 0xffu], 24) ^
                      rk[4 * r + 1];
        uint32_t t2 = AES_TE0[s2 >> 24] ^
                      ROTR32(AES_TE0[(s3 >> 16) & 0xffu], 8) ^
                      ROTR32(AES_TE0[(s0 >> 8) & 0xffu], 16) ^
                      ROTR32(AES_TE0[s1 & 0xffu], 24) ^
                      rk[4 * r + 2];
        uint32_t t3 = AES_TE0[s3 >> 24] ^
                      ROTR32(AES_TE0[(s0 >> 16) & 0xffu], 8) ^
                      ROTR32(AES_TE0[(s1 >> 8) & 0xffu], 16) ^
                      ROTR32(AES_TE0[s2 & 0xffu], 24) ^
                      rk[4 * r + 3];
        s0 = t0; s1 = t1; s2 = t2; s3 = t3;
    }
    store_be32(out,
               ((AES_SBOX(s0 >> 24) << 24) |
                (AES_SBOX((s1 >> 16) & 0xffu) << 16) |
                (AES_SBOX((s2 >> 8) & 0xffu) << 8) |
                AES_SBOX(s3 & 0xffu)) ^ rk[56]);
    store_be32(out + 4,
               ((AES_SBOX(s1 >> 24) << 24) |
                (AES_SBOX((s2 >> 16) & 0xffu) << 16) |
                (AES_SBOX((s3 >> 8) & 0xffu) << 8) |
                AES_SBOX(s0 & 0xffu)) ^ rk[57]);
    store_be32(out + 8,
               ((AES_SBOX(s2 >> 24) << 24) |
                (AES_SBOX((s3 >> 16) & 0xffu) << 16) |
                (AES_SBOX((s0 >> 8) & 0xffu) << 8) |
                AES_SBOX(s1 & 0xffu)) ^ rk[58]);
    store_be32(out + 12,
               ((AES_SBOX(s3 >> 24) << 24) |
                (AES_SBOX((s0 >> 16) & 0xffu) << 16) |
                (AES_SBOX((s1 >> 8) & 0xffu) << 8) |
                AES_SBOX(s2 & 0xffu)) ^ rk[59]);
}

/* ---- portable GHASH (reflected domain) ---- */
typedef struct {
    uint64_t lo, hi;
} gf128;

static gf128 gf_rev_block(const unsigned char block[16])
{
    gf128 v;
    v.lo = bitrev_bytes64(load_le64(block));
    v.hi = bitrev_bytes64(load_le64(block + 8));
    return v;
}

static void gf_store_rev(gf128 v, unsigned char block[16])
{
    store_le64(block, bitrev_bytes64(v.lo));
    store_le64(block + 8, bitrev_bytes64(v.hi));
}

static gf128 gf_xor(gf128 a, gf128 b)
{
    gf128 v;
    v.lo = a.lo ^ b.lo;
    v.hi = a.hi ^ b.hi;
    return v;
}

/* Multiply by x mod x^128 + x^7 + x^2 + x + 1. */
static gf128 gf_mulx(gf128 a)
{
    uint64_t carry = a.hi >> 63;
    gf128 v;
    v.hi = (a.hi << 1) | (a.lo >> 63);
    v.lo = (a.lo << 1) ^ (carry ? 0x87u : 0u);
    return v;
}

static gf128 gf_mul_bitwise(gf128 a, gf128 b)
{
    gf128 z;
    gf128 v = b;
    int i;
    z.lo = 0; z.hi = 0;
    for (i = 0; i < 128; i++) {
        uint64_t bit = (i < 64) ? (a.lo >> i) & 1u
                                : (a.hi >> (i - 64)) & 1u;
        if (bit)
            z = gf_xor(z, v);
        v = gf_mulx(v);
    }
    return z;
}

/* 4-bit Shoup table: tab[j][n] = n(x) * x^(4j) *
 * H mod P, so one multiply is 32 lookups. Built
 * per call on the stack (8KiB); only for inputs
 * large enough to amortize it. */
typedef gf128 gf_table[32][16];

static void gf_table_build(gf_table tab, gf128 h)
{
    gf128 base = h;
    int j;
    for (j = 0; j < 32; j++) {
        tab[j][0].lo = 0; tab[j][0].hi = 0;
        tab[j][1] = base;
        tab[j][2] = gf_mulx(base);
        tab[j][3] = gf_xor(tab[j][2], base);
        tab[j][4] = gf_mulx(tab[j][2]);
        tab[j][5] = gf_xor(tab[j][4], base);
        tab[j][6] = gf_xor(tab[j][4], tab[j][2]);
        tab[j][7] = gf_xor(tab[j][6], base);
        tab[j][8] = gf_mulx(tab[j][4]);
        tab[j][9] = gf_xor(tab[j][8], base);
        tab[j][10] = gf_xor(tab[j][8], tab[j][2]);
        tab[j][11] = gf_xor(tab[j][10], base);
        tab[j][12] = gf_xor(tab[j][8], tab[j][4]);
        tab[j][13] = gf_xor(tab[j][12], base);
        tab[j][14] = gf_xor(tab[j][12], tab[j][2]);
        tab[j][15] = gf_xor(tab[j][14], base);
        base = gf_mulx(gf_mulx(gf_mulx(gf_mulx(base))));
    }
}

static gf128 gf_mul_table(const gf_table tab, gf128 a)
{
    gf128 z;
    int j;
    z.lo = 0; z.hi = 0;
    for (j = 0; j < 16; j++)
        z = gf_xor(z, tab[j][(a.lo >> (4 * j)) & 0xfu]);
    for (j = 0; j < 16; j++)
        z = gf_xor(z, tab[16 + j][(a.hi >> (4 * j)) & 0xfu]);
    return z;
}

static gf128 ghash_portable(gf128 hr, const unsigned char *ct,
                            size_t len)
{
    gf128 y;
    size_t pos = 0;
    int use_table = len >= 64;
    gf_table tab;
    y.lo = 0; y.hi = 0;
    if (use_table)
        gf_table_build(tab, hr);
    while (pos + 16 <= len) {
        gf128 a = gf_xor(y, gf_rev_block(ct + pos));
        y = use_table ? gf_mul_table(tab, a)
                      : gf_mul_bitwise(a, hr);
        pos += 16;
    }
    if (pos < len) {
        unsigned char block[16];
        size_t j;
        gf128 a;
        for (j = 0; j < 16; j++)
            block[j] = 0;
        for (j = 0; pos + j < len; j++)
            block[j] = ct[pos + j];
        a = gf_xor(y, gf_rev_block(block));
        y = use_table ? gf_mul_table(tab, a)
                      : gf_mul_bitwise(a, hr);
    }
    {
        unsigned char block[16];
        uint64_t bits = (uint64_t)len * 8u;
        int j;
        gf128 a;
        for (j = 0; j < 8; j++)
            block[j] = 0;
        for (j = 0; j < 8; j++)
            block[8 + j] =
                (unsigned char)(bits >> (56 - 8 * j));
        a = gf_xor(y, gf_rev_block(block));
        y = use_table ? gf_mul_table(tab, a)
                      : gf_mul_bitwise(a, hr);
    }
    return y;
}

static void gcm_ctr_portable(const uint32_t rk[60],
                             const unsigned char *nonce,
                             const unsigned char *in,
                             size_t len, unsigned char *out)
{
    unsigned char counter[16];
    unsigned char ks[16];
    uint32_t ctr = 1;
    size_t pos = 0;
    int j;
    for (j = 0; j < 12; j++)
        counter[j] = nonce[j];
    while (pos < len) {
        size_t take = len - pos < 16 ? len - pos : 16;
        ctr += 1;
        store_be32(counter + 12, ctr);
        aes256_block_portable(rk, counter, ks);
        if (take == 16) {
            store_le64(out + pos,
                       load_le64(in + pos) ^ load_le64(ks));
            store_le64(out + pos + 8,
                       load_le64(in + pos + 8) ^
                           load_le64(ks + 8));
        } else {
            size_t k;
            for (k = 0; k < take; k++)
                out[pos + k] = in[pos + k] ^ ks[k];
        }
        pos += take;
    }
}

/* Shared portable GCM: decrypt != 0 verifies tag
 * (16 bytes at tag) before writing any plaintext
 * and returns 1 on mismatch; encrypt writes the
 * tag. Returns 0 on success. */
static int gcm_portable(const unsigned char *key,
                        const unsigned char *nonce,
                        const unsigned char *in, size_t len,
                        unsigned char *out, unsigned char *tag,
                        int decrypt)
{
    uint32_t rk[60];
    unsigned char zero[16];
    unsigned char h[16];
    unsigned char j0[16];
    unsigned char mask[16];
    gf128 hr;
    int j;
    aes256_expand_portable(key, rk);
    for (j = 0; j < 16; j++)
        zero[j] = 0;
    aes256_block_portable(rk, zero, h);
    hr = gf_rev_block(h);
    for (j = 0; j < 12; j++)
        j0[j] = nonce[j];
    store_be32(j0 + 12, 1);
    aes256_block_portable(rk, j0, mask);
    if (decrypt) {
        unsigned char s[16];
        unsigned char diff = 0;
        gf_store_rev(ghash_portable(hr, in, len), s);
        for (j = 0; j < 16; j++)
            diff |= (unsigned char)(s[j] ^ mask[j] ^ tag[j]);
        if (diff != 0)
            return 1;
        gcm_ctr_portable(rk, nonce, in, len, out);
        return 0;
    }
    gcm_ctr_portable(rk, nonce, in, len, out);
    {
        unsigned char s[16];
        gf_store_rev(ghash_portable(hr, out, len), s);
        for (j = 0; j < 16; j++)
            tag[j] = (unsigned char)(s[j] ^ mask[j]);
    }
    return 0;
}

#if defined(DUCK_HAVE_AES_NI_PATH)
/* ---- AES-NI + PCLMULQDQ path ---- */
#define DUCK_NI_TARGET \
    __attribute__((target("aes,pclmul,ssse3,sse4.1")))

DUCK_NI_TARGET
static void aes256_expand_ni(const unsigned char *key,
                             __m128i rk[15])
{
    __m128i t;
    rk[0] = _mm_loadu_si128((const __m128i *)key);
    rk[1] = _mm_loadu_si128((const __m128i *)(key + 16));
#define EXPAND_PAIR(i, rcon)                                     \
    do {                                                         \
        t = _mm_aeskeygenassist_si128(rk[i - 1], rcon);          \
        t = _mm_shuffle_epi32(t, 0xff);                          \
        rk[i] = _mm_xor_si128(rk[i - 2],                         \
                              _mm_slli_si128(rk[i - 2], 4));     \
        rk[i] = _mm_xor_si128(rk[i], _mm_slli_si128(rk[i], 4));  \
        rk[i] = _mm_xor_si128(rk[i], _mm_slli_si128(rk[i], 4));  \
        rk[i] = _mm_xor_si128(rk[i], t);                         \
        t = _mm_aeskeygenassist_si128(rk[i], 0);                 \
        t = _mm_shuffle_epi32(t, 0xaa);                          \
        rk[i + 1] = _mm_xor_si128(                               \
            rk[i - 1], _mm_slli_si128(rk[i - 1], 4));            \
        rk[i + 1] = _mm_xor_si128(rk[i + 1],                     \
                                  _mm_slli_si128(rk[i + 1], 4)); \
        rk[i + 1] = _mm_xor_si128(rk[i + 1],                     \
                                  _mm_slli_si128(rk[i + 1], 4)); \
        rk[i + 1] = _mm_xor_si128(rk[i + 1], t);                 \
    } while (0)
    EXPAND_PAIR(2, 0x01);
    EXPAND_PAIR(4, 0x02);
    EXPAND_PAIR(6, 0x04);
    EXPAND_PAIR(8, 0x08);
    EXPAND_PAIR(10, 0x10);
    EXPAND_PAIR(12, 0x20);
#undef EXPAND_PAIR
    t = _mm_aeskeygenassist_si128(rk[13], 0x40);
    t = _mm_shuffle_epi32(t, 0xff);
    rk[14] = _mm_xor_si128(rk[12], _mm_slli_si128(rk[12], 4));
    rk[14] = _mm_xor_si128(rk[14], _mm_slli_si128(rk[14], 4));
    rk[14] = _mm_xor_si128(rk[14], _mm_slli_si128(rk[14], 4));
    rk[14] = _mm_xor_si128(rk[14], t);
}

DUCK_NI_TARGET
static __inline__ __attribute__((always_inline)) __m128i
aes256_block_ni(const __m128i rk[15], __m128i s)
{
    int r;
    s = _mm_xor_si128(s, rk[0]);
    for (r = 1; r <= 13; r++)
        s = _mm_aesenc_si128(s, rk[r]);
    return _mm_aesenclast_si128(s, rk[14]);
}

/* Per-byte bit reversal (the rev128 transform on
 * a loaded block, see the domain note above):
 * rev byte = rev_nib[lo] << 4 | rev_nib[hi]. */
DUCK_NI_TARGET
static __inline__ __attribute__((always_inline)) __m128i
bitrev_bytes_ni(__m128i x)
{
    const __m128i rev_nib = _mm_set_epi8(
        15, 7, 11, 3, 13, 5, 9, 1, 14, 6, 10, 2, 12, 4, 8, 0);
    const __m128i mask0f = _mm_set1_epi8(0x0f);
    __m128i lo = _mm_and_si128(x, mask0f);
    __m128i hi = _mm_and_si128(_mm_srli_epi16(x, 4), mask0f);
    __m128i a = _mm_shuffle_epi8(rev_nib, lo);
    __m128i b = _mm_shuffle_epi8(rev_nib, hi);
    a = _mm_and_si128(_mm_slli_epi16(a, 4),
                      _mm_set1_epi8((char)0xf0));
    return _mm_or_si128(a, b);
}

/* Carryless a * b mod x^128 + x^7 + x^2 + x + 1.
 * Karatsuba product (3 PCLMULQDQ), then fold the
 * high half: x^128 == 0x87, so hi * 0x87 (two
 * more PCLMULQDQ) xors into the low half, and
 * its < 2^7 overflow folds once more. */
DUCK_NI_TARGET
static __inline__ __attribute__((always_inline)) __m128i
gf_mul_ni(__m128i a, __m128i b)
{
    /* Schoolbook, not Karatsuba: four parallel
     * PCLMULQDQ and a shorter dependency chain
     * into the fold (the GHASH accumulator chain
     * is latency-bound; Karatsuba's pre-xors and
     * double post-xor measured slower). */
    __m128i p0 = _mm_clmulepi64_si128(a, b, 0x00);
    __m128i p1 = _mm_clmulepi64_si128(a, b, 0x11);
    __m128i mid = _mm_xor_si128(
        _mm_clmulepi64_si128(a, b, 0x01),
        _mm_clmulepi64_si128(a, b, 0x10));
    __m128i lo = _mm_xor_si128(p0, _mm_slli_si128(mid, 8));
    __m128i hi = _mm_xor_si128(p1, _mm_srli_si128(mid, 8));
    /* Fold hi: hi * 0x87, low 128 bits plus a
     * < 2^7 overflow that folds once more. */
    const __m128i poly = _mm_set_epi64x(0, 0x87);
    __m128i c = _mm_clmulepi64_si128(hi, poly, 0x00);
    /* imm bit 0 picks hi's high qword, bit 4
     * would pick poly's (zero) high qword. */
    __m128i d = _mm_clmulepi64_si128(hi, poly, 0x01);
    __m128i t = _mm_xor_si128(c, _mm_slli_si128(d, 8));
    /* Overflow bits 128..134 sit in d's high
     * qword; fold them with one more PCLMULQDQ
     * instead of extracting to scalar (the
     * extract + branchy scalar loop serialized
     * every multiply). */
    __m128i ov_red = _mm_clmulepi64_si128(
        _mm_srli_si128(d, 8), poly, 0x00);
    return _mm_xor_si128(_mm_xor_si128(lo, t), ov_red);
}

DUCK_NI_TARGET
static __m128i ghash_ni(__m128i hr, const unsigned char *ct,
                        size_t len)
{
    __m128i y = _mm_setzero_si128();
    size_t pos = 0;
    if (len >= 512) {
        /* Eight blocks at a time: the accumulator
         * dependency runs through one of eight
         * independent multiplies instead of one of
         * four. Power precompute (7 multiplies)
         * amortizes from ~512 bytes up. */
        __m128i hr2 = gf_mul_ni(hr, hr);
        __m128i hr3 = gf_mul_ni(hr2, hr);
        __m128i hr4 = gf_mul_ni(hr2, hr2);
        __m128i hr5 = gf_mul_ni(hr4, hr);
        __m128i hr6 = gf_mul_ni(hr3, hr3);
        __m128i hr7 = gf_mul_ni(hr6, hr);
        __m128i hr8 = gf_mul_ni(hr4, hr4);
#define GHASH_BLOCK(off)                                        \
    bitrev_bytes_ni(                                            \
        _mm_loadu_si128((const __m128i *)(ct + pos + (off))))
        while (pos + 128 <= len) {
            __m128i b1 = GHASH_BLOCK(0);
            __m128i b2 = GHASH_BLOCK(16);
            __m128i b3 = GHASH_BLOCK(32);
            __m128i b4 = GHASH_BLOCK(48);
            __m128i b5 = GHASH_BLOCK(64);
            __m128i b6 = GHASH_BLOCK(80);
            __m128i b7 = GHASH_BLOCK(96);
            __m128i b8 = GHASH_BLOCK(112);
            y = _mm_xor_si128(
                _mm_xor_si128(
                    _mm_xor_si128(
                        gf_mul_ni(_mm_xor_si128(y, b1), hr8),
                        gf_mul_ni(b2, hr7)),
                    _mm_xor_si128(gf_mul_ni(b3, hr6),
                                  gf_mul_ni(b4, hr5))),
                _mm_xor_si128(
                    _mm_xor_si128(gf_mul_ni(b5, hr4),
                                  gf_mul_ni(b6, hr3)),
                    _mm_xor_si128(gf_mul_ni(b7, hr2),
                                  gf_mul_ni(b8, hr))));
            pos += 128;
        }
#undef GHASH_BLOCK
    }
    if (len - pos >= 64) {
        /* Four blocks at a time (Horner expanded):
         * y' = (y ^ B1).H^4 ^ B2.H^3 ^ B3.H^2 ^
         * B4.H, four independent multiplies. */
        __m128i hr2 = gf_mul_ni(hr, hr);
        __m128i hr3 = gf_mul_ni(hr2, hr);
        __m128i hr4 = gf_mul_ni(hr2, hr2);
        while (pos + 64 <= len) {
            __m128i b1 = bitrev_bytes_ni(_mm_loadu_si128(
                (const __m128i *)(ct + pos)));
            __m128i b2 = bitrev_bytes_ni(_mm_loadu_si128(
                (const __m128i *)(ct + pos + 16)));
            __m128i b3 = bitrev_bytes_ni(_mm_loadu_si128(
                (const __m128i *)(ct + pos + 32)));
            __m128i b4 = bitrev_bytes_ni(_mm_loadu_si128(
                (const __m128i *)(ct + pos + 48)));
            y = _mm_xor_si128(
                _mm_xor_si128(gf_mul_ni(_mm_xor_si128(y, b1), hr4),
                              gf_mul_ni(b2, hr3)),
                _mm_xor_si128(gf_mul_ni(b3, hr2),
                              gf_mul_ni(b4, hr)));
            pos += 64;
        }
    }
    while (pos + 16 <= len) {
        __m128i b = bitrev_bytes_ni(
            _mm_loadu_si128((const __m128i *)(ct + pos)));
        y = gf_mul_ni(_mm_xor_si128(y, b), hr);
        pos += 16;
    }
    if (pos < len) {
        unsigned char block[16];
        size_t j;
        for (j = 0; j < 16; j++)
            block[j] = 0;
        for (j = 0; pos + j < len; j++)
            block[j] = ct[pos + j];
        y = gf_mul_ni(
            _mm_xor_si128(
                y, bitrev_bytes_ni(_mm_loadu_si128(
                       (const __m128i *)block))),
            hr);
    }
    {
        unsigned char block[16];
        uint64_t bits = (uint64_t)len * 8u;
        int j;
        for (j = 0; j < 8; j++)
            block[j] = 0;
        for (j = 0; j < 8; j++)
            block[8 + j] =
                (unsigned char)(bits >> (56 - 8 * j));
        y = gf_mul_ni(
            _mm_xor_si128(
                y, bitrev_bytes_ni(_mm_loadu_si128(
                       (const __m128i *)block))),
            hr);
    }
    return y;
}

DUCK_NI_TARGET
static void gcm_ctr_ni(const __m128i rk[15],
                       const unsigned char *nonce,
                       const unsigned char *in, size_t len,
                       unsigned char *out)
{
    unsigned char nb[16];
    __m128i base;
    uint32_t ctr = 1;
    size_t pos = 0;
    int j;
    for (j = 0; j < 12; j++)
        nb[j] = nonce[j];
    for (j = 12; j < 16; j++)
        nb[j] = 0;
    base = _mm_loadu_si128((const __m128i *)nb);
    /* Four counter blocks interleaved: AESENC
     * latency chains overlap instead of serializing
     * per block. Counter lane is the big-endian
     * u32 in bytes 12..15, i.e. the byte-swapped
     * value in the top 32-bit lane. */
    while (pos + 64 <= len) {
        /* Explicit state variables, not an array:
         * the indexed-array shape kept the states
         * in stack slots and serialized every round
         * through memory (measured ~0.8 GB/s CTR
         * alone instead of multiple GB/s). */
        __m128i s0, s1, s2, s3;
        int r;
#define CTR_BLOCK(c)                                             \
    _mm_xor_si128(                                               \
        _mm_or_si128(                                            \
            base,                                                \
            _mm_set_epi32(                                       \
                (int)((((c) & 0xffu) << 24) |                    \
                      (((c) & 0xff00u) << 8) |                   \
                      (((c) >> 8) & 0xff00u) | ((c) >> 24)),     \
                0, 0, 0)),                                       \
        rk[0])
        s0 = CTR_BLOCK(ctr + 1u);
        s1 = CTR_BLOCK(ctr + 2u);
        s2 = CTR_BLOCK(ctr + 3u);
        s3 = CTR_BLOCK(ctr + 4u);
#undef CTR_BLOCK
        for (r = 1; r <= 13; r++) {
            s0 = _mm_aesenc_si128(s0, rk[r]);
            s1 = _mm_aesenc_si128(s1, rk[r]);
            s2 = _mm_aesenc_si128(s2, rk[r]);
            s3 = _mm_aesenc_si128(s3, rk[r]);
        }
        s0 = _mm_aesenclast_si128(s0, rk[14]);
        s1 = _mm_aesenclast_si128(s1, rk[14]);
        s2 = _mm_aesenclast_si128(s2, rk[14]);
        s3 = _mm_aesenclast_si128(s3, rk[14]);
        _mm_storeu_si128(
            (__m128i *)(out + pos),
            _mm_xor_si128(s0, _mm_loadu_si128(
                                  (const __m128i *)(in + pos))));
        _mm_storeu_si128(
            (__m128i *)(out + pos + 16),
            _mm_xor_si128(
                s1, _mm_loadu_si128(
                        (const __m128i *)(in + pos + 16))));
        _mm_storeu_si128(
            (__m128i *)(out + pos + 32),
            _mm_xor_si128(
                s2, _mm_loadu_si128(
                        (const __m128i *)(in + pos + 32))));
        _mm_storeu_si128(
            (__m128i *)(out + pos + 48),
            _mm_xor_si128(
                s3, _mm_loadu_si128(
                        (const __m128i *)(in + pos + 48))));
        ctr += 4;
        pos += 64;
    }
    while (pos < len) {
        unsigned char ks[16];
        size_t take = len - pos < 16 ? len - pos : 16;
        uint32_t be;
        __m128i s;
        ctr += 1;
        be = ((ctr & 0xffu) << 24) | ((ctr & 0xff00u) << 8) |
             ((ctr >> 8) & 0xff00u) | (ctr >> 24);
        s = aes256_block_ni(
            rk, _mm_or_si128(base, _mm_set_epi32((int)be, 0, 0, 0)));
        if (take == 16) {
            _mm_storeu_si128(
                (__m128i *)(out + pos),
                _mm_xor_si128(
                    s, _mm_loadu_si128(
                           (const __m128i *)(in + pos))));
        } else {
            size_t k;
            _mm_storeu_si128((__m128i *)ks, s);
            for (k = 0; k < take; k++)
                out[pos + k] = in[pos + k] ^ ks[k];
        }
        pos += take;
    }
}

DUCK_NI_TARGET
static int gcm_ni(const unsigned char *key,
                  const unsigned char *nonce,
                  const unsigned char *in, size_t len,
                  unsigned char *out, unsigned char *tag,
                  int decrypt)
{
    __m128i rk[15];
    __m128i hr;
    __m128i mask;
    unsigned char nb[16];
    int j;
    aes256_expand_ni(key, rk);
    hr = bitrev_bytes_ni(
        aes256_block_ni(rk, _mm_setzero_si128()));
    for (j = 0; j < 12; j++)
        nb[j] = nonce[j];
    store_be32(nb + 12, 1);
    mask = aes256_block_ni(
        rk, _mm_loadu_si128((const __m128i *)nb));
    if (decrypt) {
        __m128i s = bitrev_bytes_ni(ghash_ni(hr, in, len));
        __m128i want = _mm_loadu_si128((const __m128i *)tag);
        __m128i diff = _mm_xor_si128(_mm_xor_si128(s, mask), want);
        /* Fold all 16 bytes; no early exit. */
        if (_mm_movemask_epi8(
                _mm_cmpeq_epi8(diff, _mm_setzero_si128())) !=
            0xffff)
            return 1;
        gcm_ctr_ni(rk, nonce, in, len, out);
        return 0;
    }
    gcm_ctr_ni(rk, nonce, in, len, out);
    {
        __m128i s = bitrev_bytes_ni(ghash_ni(hr, out, len));
        _mm_storeu_si128((__m128i *)tag,
                         _mm_xor_si128(s, mask));
    }
    return 0;
}
#endif /* DUCK_HAVE_AES_NI_PATH */

static int gcm_dispatch(const unsigned char *key,
                        const unsigned char *nonce,
                        const unsigned char *in, size_t len,
                        unsigned char *out, unsigned char *tag,
                        int decrypt)
{
    if (key == NULL || nonce == NULL || tag == NULL)
        return -1;
    if (len != 0 && (in == NULL || out == NULL))
        return -1;
#if defined(DUCK_HAVE_AES_NI_PATH)
    if (cpu_has_aes_gcm_ni())
        return gcm_ni(key, nonce, in, len, out, tag, decrypt);
#endif
    return gcm_portable(key, nonce, in, len, out, tag, decrypt);
}

int duck_c_aes256_gcm_encrypt(const unsigned char *key,
                              const unsigned char *nonce,
                              const unsigned char *in, size_t len,
                              unsigned char *out,
                              unsigned char *tag)
{
    return gcm_dispatch(key, nonce, in, len, out, tag, 0);
}

int duck_c_aes256_gcm_decrypt(const unsigned char *key,
                              const unsigned char *nonce,
                              const unsigned char *in, size_t len,
                              const unsigned char *tag,
                              unsigned char *out)
{
    /* tag is only read on the decrypt path; the
     * shared body takes it non-const for encrypt. */
    return gcm_dispatch(key, nonce, in, len, out,
                        (unsigned char *)tag, 1);
}
