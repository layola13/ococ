/* duck-rattle C hot kernel: zlib inflate
 * (batch 11 S4).
 *
 * Accelerates sealed_zlib_uncompress_pure in
 * src/sealed.rt (stored / fixed-Huffman /
 * dynamic-Huffman blocks, adler32 verified,
 * exact-length output). Acceptance is a subset
 * of the pure body's: every check the pure body
 * makes is made here (header, FDICT refusal,
 * block type, stored LEN/NLEN, oversubscribed
 * Huffman tables, end-of-block code present,
 * repeat overshoot, symbol/distance ranges,
 * distance within produced output, output cap,
 * exact final length, adler32), and any refusal
 * -- including incomplete-code gaps the pure
 * puff decoder would walk to failure -- returns
 * nonzero so sealed.rt falls back to the pure
 * body, which re-decides. On success the output
 * bytes are exactly the pure body's, so envelope
 * bytes do not change.
 *
 * Table-driven canonical Huffman decode: 10-bit
 * primary tables (lit/dist; 7-bit for the
 * code-length alphabet), longer codes via the
 * same puff walk as the pure body. No
 * malloc/libm/IO and no static state (tables on
 * the stack), so parallel unseal workers may
 * call concurrently. Rollback is
 * DUCK_RATTLE_C=0 at runtime in sealed.rt.
 */
#ifndef DUCK_INFLATE_H
#define DUCK_INFLATE_H

#include <stddef.h>
#include <stdint.h>

/* zlib (RFC 1950) stream in[0..in_len), exact
 * output length out_cap (the stub's uncompress
 * exact-length shape): on success returns 0,
 * writes out_cap bytes to out and stores out_cap
 * in *out_len. Returns -1 on any refusal or
 * invalid argument (NULL out/out_len, NULL in,
 * in_len < 6, in/out overlap); out contents
 * are then unspecified and the caller falls
 * back to the pure body. Fixed-Huffman tables
 * are built once per call and reused across
 * fixed blocks (batch 12 audit). */
int duck_c_zlib_inflate(const unsigned char *in,
                        size_t in_len,
                        unsigned char *out,
                        size_t out_cap,
                        size_t *out_len);

#endif
