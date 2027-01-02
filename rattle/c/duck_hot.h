/* duck-rattle C hot kernels (batch 8 S9,
 * batch 9 S1, batch 12 S7).
 *
 * Two kernel families for the sealed envelope:
 * PBKDF2-HMAC-SHA256 key derivation and
 * AES-256-GCM record encryption. Iteration count
 * is format-fixed (120000 default) and is passed
 * through unchanged; this code only makes each
 * operation cheaper. Byte-identical to the
 * pure-Rattle bodies in src/sealed.rt, which
 * remain the fallback (DUCK_RATTLE_C=0 at
 * runtime, and any nonzero return here).
 */
#ifndef DUCK_HOT_H
#define DUCK_HOT_H

#include <stddef.h>
#include <stdint.h>

/* PBKDF2-HMAC-SHA256, dkLen 32 (single block,
 * index 1). Returns 0 on success, -1 on invalid
 * arguments (NULL with nonzero length, iters == 0,
 * NULL out, material/salt length over 2^61).
 * Writes exactly 32 bytes to out. Key-material
 * stack buffers are wiped before return (batch
 * 12 audit; registers/spills are the bound). */
int duck_c_pbkdf2_sha256(const unsigned char *material,
                         size_t material_len,
                         const unsigned char *salt,
                         size_t salt_len,
                         uint32_t iters,
                         unsigned char *out);

/* AES-256-GCM, 32-byte key, 12-byte nonce,
 * 16-byte tag, no AAD (the sealed envelope's
 * shape). AES-NI + PCLMULQDQ when CPUID and OS
 * XMM state allow, portable C otherwise; both
 * byte-identical to sealed_aes_gcm_encrypt /
 * _decrypt in src/sealed.rt. in and out may be
 * the same buffer. Encrypt returns 0 and writes
 * len ciphertext bytes plus the tag. Decrypt
 * returns 0 and writes len plaintext bytes, 1 on
 * tag mismatch (out untouched), -1 on invalid
 * arguments (NULL key/nonce/tag, NULL in/out
 * with nonzero len, len over 0xfffffffe blocks
 * -- the CTR counter wrap bound -- or an
 * encrypt tag buffer overlapping in/out).
 * Round-key/H/mask stack buffers are wiped
 * before return (batch 12 audit). Batch 15 S6:
 * NI encrypt of >=128 bytes (ctx state, or
 * >=512 one-shot) fuses CTR+GHASH in one pass
 * over 128-byte groups; ciphertext/tag are
 * byte-identical, decrypt keeps two passes so
 * the tag verifies before any plaintext write,
 * and the portable path is unchanged.
 * Batch 16 S8: when CPUID/OS state allow
 * (AVX512F/BW/VL + VAES + VPCLMULQDQ + XCR0
 * zmm bits, probed with the other features),
 * records >=512 bytes (ctx) / >=4096
 * (one-shot, powers derived per call and
 * wiped) run 256-byte wide groups instead --
 * fused encrypt, GHASH-then-CTR decrypt with
 * the same verify-before-write contract.
 * Byte-identical to the 128-bit and portable
 * paths; DUCK_FORCE_NI128 (test-only) pins
 * the 128-bit path for differentials. */
int duck_c_aes256_gcm_encrypt(const unsigned char *key,
                              const unsigned char *nonce,
                              const unsigned char *in,
                              size_t len,
                              unsigned char *out,
                              unsigned char *tag);
int duck_c_aes256_gcm_decrypt(const unsigned char *key,
                              const unsigned char *nonce,
                              const unsigned char *in,
                              size_t len,
                              const unsigned char *tag,
                              unsigned char *out);

/* Batch 14 S6: expanded-context GCM. The record
 * path calls the one-shot kernels per sealed
 * record (1419 records on the bench shape, most
 * of them 12 bytes), so every record re-expanded
 * the AES key, re-derived H and -- on the
 * portable path -- rebuilt and wiped the 8KiB
 * GHASH table. ctx_init expands once into a
 * caller-owned state block (round keys, H, and
 * the GHASH powers/table for whichever path
 * dispatch selects); the ctx kernels then run
 * the same CTR/GHASH cores over it. Same
 * contract as the one-shot pair: 0 on success,
 * 1 on decrypt tag mismatch (out untouched), -1
 * on invalid arguments (including a state block
 * whose path tag is unknown or whose NI path
 * this CPU cannot run), and the caller falls
 * back to the pure-Rattle body on any nonzero
 * return. Batch 16 S8: the NI aux area now
 * carries GHASH powers H^2..H^16 (240 bytes,
 * was H^2..H^8) for the wide path, inside the
 * same 8456-byte block; in-memory only.
 * The state block is key material with
 * the same lifecycle as the raw key the Rattle
 * context already holds (caller-owned, dropped
 * with the context; C wipes only its own stack
 * temporaries during init and per call, exactly
 * as the one-shot kernels do). The block must
 * be at least DUCK_GCM_CTX_STATE_LEN bytes and
 * 8-byte aligned; it may be read concurrently
 * by worker threads (the kernels keep no state
 * of their own in it). */
#define DUCK_GCM_CTX_STATE_LEN 8456
int duck_c_aes256_gcm_ctx_init(
    const unsigned char *key,
    unsigned char *state,
    size_t state_len);
int duck_c_aes256_gcm_encrypt_ctx(
    const unsigned char *state,
    const unsigned char *nonce,
    const unsigned char *in,
    size_t len,
    unsigned char *out,
    unsigned char *tag);
int duck_c_aes256_gcm_decrypt_ctx(
    const unsigned char *state,
    const unsigned char *nonce,
    const unsigned char *in,
    size_t len,
    const unsigned char *tag,
    unsigned char *out);

/* MD5 block compression (batch 12 S7): state is
 * the four chaining words (a, b, c, d) as in
 * SealedMd5 in src/sealed.rt, updated in place
 * over len bytes of whole 64-byte blocks.
 * Buffering, padding and length accounting stay
 * in sealed.rt. Returns 0 on success, -1 on
 * invalid arguments (NULL state, NULL data with
 * nonzero len, len not a multiple of 64); on
 * refusal the state is untouched. Byte-identical
 * to sealed_md5_block applied block by block. */
int duck_c_md5_blocks(uint32_t state[4],
                      const unsigned char *data,
                      size_t len);

#endif
