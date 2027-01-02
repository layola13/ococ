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
 * before return (batch 12 audit). */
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
