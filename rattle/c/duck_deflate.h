/* duck-rattle C hot kernel: zlib deflate level 1
 * (batch 10 S5).
 *
 * Byte-identical to the pure-Rattle
 * sealed_zlib_compress_pure in src/sealed.rt, which
 * itself reproduces libz compress2 level 1
 * byte-for-byte (deflate_fast match search +
 * trees.c block choice): same hash/chain/nice
 * parameters, same window slide, same Huffman tree
 * build with heap tie-breaking by depth, same
 * stored/static/dynamic choice. This file is a
 * line-by-line transliteration of that body with
 * the same integer arithmetic in the same order,
 * so the compressed bytes -- and therefore the
 * sealed envelope bytes -- do not change.
 *
 * No malloc/libm/IO: all state lives in a
 * caller-supplied scratch buffer (the seal path
 * calls this from parallel workers, so the kernel
 * is reentrant and keeps no static state).
 * Rollback is DUCK_RATTLE_C=0 at runtime in
 * sealed.rt; any nonzero return here also falls
 * back to the pure-Rattle body.
 */
#ifndef DUCK_DEFLATE_H
#define DUCK_DEFLATE_H

#include <stddef.h>
#include <stdint.h>

/* Scratch size in uint32_t units. The layout is
 * carved inside duck_deflate.c; sealed.rt passes
 * a Vec<u32> of at least this capacity (4-byte
 * alignment) and the kernel refuses a smaller
 * scratch rather than overrunning it. */
#define DUCK_DEFLATE_SCRATCH_U32 53248

/* zlib (RFC 1950) stream: header 0x78 0x01,
 * DEFLATE level-1 body, adler32 trailer -- the
 * exact bytes sealed_zlib_compress_pure returns.
 * Returns 0 on success and stores the stream
 * length in *out_len (<= out_cap). Returns -1 on
 * invalid arguments (NULL out/out_len/scratch,
 * NULL in with nonzero in_len, scratch too
 * small) or when out_cap cannot hold the stream;
 * the caller then falls back to the pure body.
 * in may be NULL only when in_len is 0, and is
 * never dereferenced then. in and out must not
 * overlap. */
int duck_c_zlib_deflate1(const unsigned char *in,
                         size_t in_len,
                         unsigned char *out,
                         size_t out_cap,
                         size_t *out_len,
                         uint32_t *scratch,
                         size_t scratch_len);

#endif
