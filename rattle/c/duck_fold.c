/* duck-rattle C reload-fold kernel (batch 11 S8).
 * See duck_fold.h for the contract. The kernel is
 * a line-for-line translation of the pure bodies
 * in db_persist.rt (lane64_fold /
 * lane64_frame_chunks), kept as the
 * DUCK_RATTLE_C=0 fallback; hash values and the
 * chunk verdict are identical.
 */
#include "duck_fold.h"

#include <string.h>

#define LANE_PRIME 0x100000001b3ULL
#define SEED0 0xcbf29ce484222325ULL
#define SEED1 0x9e3779b97f4a7c15ULL
#define SEED2 0xc2b2ae3d27d4eb4fULL
#define SEED3 0x165667b19e3779f9ULL

static uint64_t load64(const uint8_t *p) {
    uint64_t v;
    memcpy(&v, p, 8);
    return v;
}

static uint64_t lane_combine(uint64_t h0, uint64_t h1,
                             uint64_t h2, uint64_t h3,
                             size_t len) {
    uint64_t h = (h0 ^ h1) * LANE_PRIME;
    h = (h ^ h2) * LANE_PRIME;
    h = (h ^ h3) * LANE_PRIME;
    return h ^ (uint64_t)len;
}

/* Single whole-payload lane64 (lane64_fold). */
static uint64_t lane64_single(const uint8_t *data,
                              size_t len) {
    uint64_t h0 = SEED0, h1 = SEED1, h2 = SEED2,
             h3 = SEED3;
    size_t i = 0;
    while (i + 64 <= len) {
        h0 = (h0 ^ load64(data + i)) * LANE_PRIME;
        h1 = (h1 ^ load64(data + i + 8)) * LANE_PRIME;
        h2 = (h2 ^ load64(data + i + 16)) * LANE_PRIME;
        h3 = (h3 ^ load64(data + i + 24)) * LANE_PRIME;
        h0 = (h0 ^ load64(data + i + 32)) * LANE_PRIME;
        h1 = (h1 ^ load64(data + i + 40)) * LANE_PRIME;
        h2 = (h2 ^ load64(data + i + 48)) * LANE_PRIME;
        h3 = (h3 ^ load64(data + i + 56)) * LANE_PRIME;
        i += 64;
    }
    while (i + 32 <= len) {
        h0 = (h0 ^ load64(data + i)) * LANE_PRIME;
        h1 = (h1 ^ load64(data + i + 8)) * LANE_PRIME;
        h2 = (h2 ^ load64(data + i + 16)) * LANE_PRIME;
        h3 = (h3 ^ load64(data + i + 24)) * LANE_PRIME;
        i += 32;
    }
    while (i + 8 <= len) {
        h0 = (h0 ^ load64(data + i)) * LANE_PRIME;
        i += 8;
    }
    while (i < len) {
        h0 = (h0 ^ (uint64_t)data[i]) * LANE_PRIME;
        i += 1;
    }
    return lane_combine(h0, h1, h2, h3, len);
}

int32_t duck_c_lane64_dual(const uint8_t *data,
                           size_t len,
                           size_t chunk_bytes,
                           const uint8_t *stored,
                           size_t stored_len,
                           uint64_t *out_frame_hash,
                           int32_t *out_chunk_ok) {
    /* Batch 12 audit: this kernel had no
     * argument validation at all -- NULL data
     * or out pointers crashed instead of
     * refusing to the pure pass. */
    if (out_frame_hash == NULL ||
        out_chunk_ok == NULL ||
        (data == NULL && len != 0))
        return -1;
    if (chunk_bytes == 0) {
        *out_frame_hash = lane64_single(data, len);
        *out_chunk_ok = 1;
        return 0;
    }
    if (chunk_bytes % 32 != 0) {
        return -1;
    }
    if (len > (size_t)-1 - chunk_bytes + 1 ||
        (stored == NULL && stored_len != 0))
        return -1;
    /* Fused frame+chunk pass (lane64_frame_chunks):
     * chunk_bytes is a multiple of 32, so chunk
     * starts are frame-lane aligned and every
     * complete 32-byte block feeds lanes 0-3 of
     * both hashes; the final chunk's remainder
     * words/bytes feed lane 0 of both, exactly as
     * the separate passes do. */
    size_t chunks =
        (len + chunk_bytes - 1) / chunk_bytes;
    if (chunks > (size_t)-1 / 8)
        return -1;
    int chunk_ok = stored_len == chunks * 8 &&
                   (chunks == 0 || stored != NULL);
    uint64_t fh0 = SEED0, fh1 = SEED1, fh2 = SEED2,
             fh3 = SEED3;
    for (size_t ci = 0; ci < chunks; ci++) {
        size_t start = ci * chunk_bytes;
        size_t clen = len - start < chunk_bytes
                          ? len - start
                          : chunk_bytes;
        const uint8_t *p = data + start;
        uint64_t ch0 = SEED0, ch1 = SEED1,
                 ch2 = SEED2, ch3 = SEED3;
        size_t i = 0;
        while (i + 64 <= clen) {
            uint64_t w0 = load64(p + i);
            uint64_t w1 = load64(p + i + 8);
            uint64_t w2 = load64(p + i + 16);
            uint64_t w3 = load64(p + i + 24);
            uint64_t w4 = load64(p + i + 32);
            uint64_t w5 = load64(p + i + 40);
            uint64_t w6 = load64(p + i + 48);
            uint64_t w7 = load64(p + i + 56);
            fh0 = (fh0 ^ w0) * LANE_PRIME;
            fh1 = (fh1 ^ w1) * LANE_PRIME;
            fh2 = (fh2 ^ w2) * LANE_PRIME;
            fh3 = (fh3 ^ w3) * LANE_PRIME;
            ch0 = (ch0 ^ w0) * LANE_PRIME;
            ch1 = (ch1 ^ w1) * LANE_PRIME;
            ch2 = (ch2 ^ w2) * LANE_PRIME;
            ch3 = (ch3 ^ w3) * LANE_PRIME;
            fh0 = (fh0 ^ w4) * LANE_PRIME;
            fh1 = (fh1 ^ w5) * LANE_PRIME;
            fh2 = (fh2 ^ w6) * LANE_PRIME;
            fh3 = (fh3 ^ w7) * LANE_PRIME;
            ch0 = (ch0 ^ w4) * LANE_PRIME;
            ch1 = (ch1 ^ w5) * LANE_PRIME;
            ch2 = (ch2 ^ w6) * LANE_PRIME;
            ch3 = (ch3 ^ w7) * LANE_PRIME;
            i += 64;
        }
        while (i + 32 <= clen) {
            uint64_t w0 = load64(p + i);
            uint64_t w1 = load64(p + i + 8);
            uint64_t w2 = load64(p + i + 16);
            uint64_t w3 = load64(p + i + 24);
            fh0 = (fh0 ^ w0) * LANE_PRIME;
            fh1 = (fh1 ^ w1) * LANE_PRIME;
            fh2 = (fh2 ^ w2) * LANE_PRIME;
            fh3 = (fh3 ^ w3) * LANE_PRIME;
            ch0 = (ch0 ^ w0) * LANE_PRIME;
            ch1 = (ch1 ^ w1) * LANE_PRIME;
            ch2 = (ch2 ^ w2) * LANE_PRIME;
            ch3 = (ch3 ^ w3) * LANE_PRIME;
            i += 32;
        }
        while (i + 8 <= clen) {
            uint64_t w = load64(p + i);
            fh0 = (fh0 ^ w) * LANE_PRIME;
            ch0 = (ch0 ^ w) * LANE_PRIME;
            i += 8;
        }
        while (i < clen) {
            uint64_t b = (uint64_t)p[i];
            fh0 = (fh0 ^ b) * LANE_PRIME;
            ch0 = (ch0 ^ b) * LANE_PRIME;
            i += 1;
        }
        if (chunk_ok) {
            uint64_t h =
                lane_combine(ch0, ch1, ch2, ch3, clen);
            /* Batch 14 S2 audit: one unaligned load
             * + bswap instead of the 8-byte shift
             * loop. chunk_ok still set here proves
             * stored_len == chunks * 8 and ci <
             * chunks, so stored + ci * 8 holds 8
             * readable bytes; load64 is a memcpy
             * (no alignment/aliasing assumption)
             * and bswap64 of the little-endian load
             * is exactly the big-endian value the
             * shift loop built. No other change:
             * same hashes, same verdict, same
             * refusal shapes. Rollback stays
             * DUCK_RATTLE_FOLD_C=off /
             * DUCK_RATTLE_C=0 (pure pass). */
            uint64_t got = __builtin_bswap64(
                load64(stored + ci * 8));
            if (h != got) {
                chunk_ok = 0;
            }
        }
    }
    *out_frame_hash =
        lane_combine(fh0, fh1, fh2, fh3, len);
    *out_chunk_ok = chunk_ok;
    return 0;
}
