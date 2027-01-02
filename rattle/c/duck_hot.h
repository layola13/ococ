/* duck-rattle C hot kernels (batch 8 S9).
 *
 * One kernel for now: PBKDF2-HMAC-SHA256 with a
 * 32-byte output, the sealed envelope's key
 * derivation. Iteration count is format-fixed
 * (120000 default) and is passed through unchanged;
 * this code only makes each iteration cheaper.
 * Byte-identical to sealed_pbkdf2 in src/sealed.rt,
 * which remains the pure-Rattle fallback
 * (DUCK_RATTLE_C=0 at runtime).
 */
#ifndef DUCK_HOT_H
#define DUCK_HOT_H

#include <stddef.h>
#include <stdint.h>

/* PBKDF2-HMAC-SHA256, dkLen 32 (single block,
 * index 1). Returns 0 on success, -1 on invalid
 * arguments (NULL with nonzero length, iters == 0,
 * NULL out). Writes exactly 32 bytes to out. */
int duck_c_pbkdf2_sha256(const unsigned char *material,
                         size_t material_len,
                         const unsigned char *salt,
                         size_t salt_len,
                         uint32_t iters,
                         unsigned char *out);

#endif
