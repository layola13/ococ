/* Phase 139: kernel-side copy of a file range for
   incremental compaction.  The preserving snapshot
   rewrite keeps reused frames at their old offsets, so
   copying the whole snapshot range [0, snapshot_len)
   from the base file into the temp file with
   copy_file_range(2) carries every reused frame at its
   offset; on reflink filesystems (btrfs, xfs, overlayfs
   over either) the aligned range shares extents with
   the base instead of being physically rewritten, and
   the caller's copy-on-write overwrites of the header,
   directory and changed frames leave the base inode
   untouched.  Elsewhere the kernel still copies without
   a userspace round-trip.  Returns the bytes copied
   (possibly short; the caller loops), or -1 on any
   error -- unsupported filesystem, cross-device,
   non-Linux -- and the caller truncates the temp and
   falls back to the phase-136 verbatim frame copy, so
   no error is ever masked: reused frames are re-read
   and checksum-verified either way. */
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#if defined(__linux__)
#include <sys/types.h>
#include <unistd.h>
#endif

CAMLprim value ocaml_duck_copy_range(value src, value dst,
                                     value offset, value len) {
  CAMLparam4(src, dst, offset, len);
#if defined(__linux__)
  int s = Int_val(src);
  int d = Int_val(dst);
  loff_t in = (loff_t)Long_val(offset);
  loff_t out = (loff_t)Long_val(offset);
  size_t n = (size_t)Long_val(len);
  caml_enter_blocking_section();
  ssize_t rc = copy_file_range(s, &in, d, &out, n, 0);
  caml_leave_blocking_section();
  CAMLreturn(Val_long((long)rc));
#else
  (void)src;
  (void)dst;
  (void)offset;
  (void)len;
  CAMLreturn(Val_long(-1));
#endif
}

/* Phase 141: punch a hole over a dead range of the
   preserving-compaction temp file.  The phase-139
   kernel copy carried the whole snapshot range, dead
   frames included: on reflink filesystems their
   extents are shared with the base and the physical
   space comes back only at the next full rebuild,
   and where there is no reflink the dead bytes were
   physically written where the phase-136 frame copy
   left sparse holes.  fallocate(PUNCH_HOLE|KEEP_SIZE)
   deallocates the full blocks inside the range and
   zeroes the partial edge blocks, in this file only:
   shared extents are copy-on-write, so the base inode
   is untouched.  The caller punches only ranges the
   new directory does not point into, after every
   frame is written and verified and before the
   fsync+rename.  Returns 1 on success, 0 on any
   failure -- unsupported filesystem, non-Linux -- and
   the caller keeps the dead bytes exactly as phase
   139, so no error is ever masked. */
#if defined(__linux__)
#include <fcntl.h>
#include <linux/falloc.h>
#endif

CAMLprim value ocaml_duck_punch_hole(value fd, value offset,
                                     value len) {
  CAMLparam3(fd, offset, len);
#if defined(__linux__)
  int d = Int_val(fd);
  loff_t off = (loff_t)Long_val(offset);
  loff_t n = (loff_t)Long_val(len);
  caml_enter_blocking_section();
  int rc = fallocate(d, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE,
                     off, n);
  caml_leave_blocking_section();
  CAMLreturn(Val_bool(rc == 0));
#else
  (void)fd;
  (void)offset;
  (void)len;
  CAMLreturn(Val_bool(0));
#endif
}

/* Phase 197: sealed-envelope crypto for Duck_sealed.
   zlib deflate level 1 / inflate, AES-256-GCM,
   PBKDF2-HMAC-SHA256, RAND_bytes -- all through
   libz / libcrypto (OpenSSL EVP), no home-grown
   algorithms, mirroring the standalone prototype's
   crypto_stubs.c.  On platforms without those
   libraries the stubs report failure and sealed
   mode is refused classified [unsupported] by the
   OCaml side; plaintext paths never call them. */
#if defined(__linux__) || defined(__APPLE__)
#define DUCK_HAVE_CRYPTO 1
#include <string.h>
#include <zlib.h>
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <caml/alloc.h>
#include <caml/fail.h>
#endif

/* duck_zlib_compress : string -> string option */
CAMLprim value ocaml_duck_zlib_compress(value src) {
  CAMLparam1(src);
#if DUCK_HAVE_CRYPTO
  uLong src_len = caml_string_length(src);
  uLong bound = compressBound(src_len);
  value dst = caml_alloc_string(bound);
  uLong dst_len = bound;
  int rc = compress2((Bytef *)String_val(dst), &dst_len,
                     (const Bytef *)String_val(src), src_len, 1);
  if (rc != Z_OK) CAMLreturn(Val_none);
  value out = caml_alloc_string(dst_len);
  memcpy((char *)String_val(out), String_val(dst), dst_len);
  CAMLreturn(caml_alloc_some(out));
#else
  (void)src;
  CAMLreturn(Val_none);
#endif
}

/* duck_zlib_uncompress : string -> int -> string option */
CAMLprim value ocaml_duck_zlib_uncompress(value src, value orig_len) {
  CAMLparam2(src, orig_len);
#if DUCK_HAVE_CRYPTO
  uLong dst_len = (uLong)Long_val(orig_len);
  value dst = caml_alloc_string(dst_len);
  uLong out_len = dst_len;
  int rc = uncompress((Bytef *)String_val(dst), &out_len,
                      (const Bytef *)String_val(src),
                      caml_string_length(src));
  if (rc != Z_OK || out_len != dst_len) CAMLreturn(Val_none);
  CAMLreturn(caml_alloc_some(dst));
#else
  (void)src;
  (void)orig_len;
  CAMLreturn(Val_none);
#endif
}

/* duck_random_bytes : int -> string option */
CAMLprim value ocaml_duck_random_bytes(value n) {
  CAMLparam1(n);
#if DUCK_HAVE_CRYPTO
  long len = Long_val(n);
  value out = caml_alloc_string(len);
  if (RAND_bytes((unsigned char *)String_val(out), (int)len) != 1)
    CAMLreturn(Val_none);
  CAMLreturn(caml_alloc_some(out));
#else
  (void)n;
  CAMLreturn(Val_none);
#endif
}

/* duck_pbkdf2 : string -> string -> int -> string option
   (32-byte key) */
CAMLprim value ocaml_duck_pbkdf2(value password, value salt,
                                 value iters) {
  CAMLparam3(password, salt, iters);
#if DUCK_HAVE_CRYPTO
  value out = caml_alloc_string(32);
  int rc = PKCS5_PBKDF2_HMAC(
      String_val(password), (int)caml_string_length(password),
      (const unsigned char *)String_val(salt),
      (int)caml_string_length(salt), (int)Long_val(iters),
      EVP_sha256(), 32, (unsigned char *)String_val(out));
  if (rc != 1) CAMLreturn(Val_none);
  CAMLreturn(caml_alloc_some(out));
#else
  (void)password;
  (void)salt;
  (void)iters;
  CAMLreturn(Val_none);
#endif
}

/* duck_aes_gcm_encrypt : key(32) -> nonce(12) -> plaintext ->
   (ciphertext * tag(16)) option */
CAMLprim value ocaml_duck_aes_gcm_encrypt(value key, value nonce,
                                          value pt) {
  CAMLparam3(key, nonce, pt);
#if DUCK_HAVE_CRYPTO
  CAMLlocal3(ct, tag, pair);
  int pt_len = (int)caml_string_length(pt);
  ct = caml_alloc_string(pt_len);
  tag = caml_alloc_string(16);
  EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
  int len = 0, ok = 0;
  if (ctx &&
      EVP_EncryptInit_ex(ctx, EVP_aes_256_gcm(), NULL, NULL, NULL) == 1 &&
      EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, 12, NULL) == 1 &&
      EVP_EncryptInit_ex(ctx, NULL, NULL,
                         (const unsigned char *)String_val(key),
                         (const unsigned char *)String_val(nonce)) == 1 &&
      EVP_EncryptUpdate(ctx, (unsigned char *)String_val(ct), &len,
                        (const unsigned char *)String_val(pt), pt_len) == 1 &&
      len == pt_len &&
      EVP_EncryptFinal_ex(ctx, (unsigned char *)String_val(ct) + len,
                          &len) == 1 &&
      EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_GET_TAG, 16,
                          (char *)String_val(tag)) == 1)
    ok = 1;
  if (ctx) EVP_CIPHER_CTX_free(ctx);
  if (!ok) CAMLreturn(Val_none);
  pair = caml_alloc_tuple(2);
  Store_field(pair, 0, ct);
  Store_field(pair, 1, tag);
  CAMLreturn(caml_alloc_some(pair));
#else
  (void)key;
  (void)nonce;
  (void)pt;
  CAMLreturn(Val_none);
#endif
}

/* duck_aes_gcm_decrypt : key -> nonce -> ciphertext -> tag ->
   string option (None on tag mismatch = wrong key/corruption) */
CAMLprim value ocaml_duck_aes_gcm_decrypt(value key, value nonce,
                                          value ct, value tag) {
  CAMLparam4(key, nonce, ct, tag);
#if DUCK_HAVE_CRYPTO
  CAMLlocal1(pt);
  int ct_len = (int)caml_string_length(ct);
  pt = caml_alloc_string(ct_len);
  EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
  int len = 0, ok = 0;
  if (ctx &&
      EVP_DecryptInit_ex(ctx, EVP_aes_256_gcm(), NULL, NULL, NULL) == 1 &&
      EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, 12, NULL) == 1 &&
      EVP_DecryptInit_ex(ctx, NULL, NULL,
                         (const unsigned char *)String_val(key),
                         (const unsigned char *)String_val(nonce)) == 1 &&
      EVP_DecryptUpdate(ctx, (unsigned char *)String_val(pt), &len,
                        (const unsigned char *)String_val(ct), ct_len) == 1 &&
      len == ct_len &&
      EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_TAG, 16,
                          (char *)String_val(tag)) == 1 &&
      EVP_DecryptFinal_ex(ctx, (unsigned char *)String_val(pt) + len,
                          &len) == 1)
    ok = 1;
  if (ctx) EVP_CIPHER_CTX_free(ctx);
  if (!ok) CAMLreturn(Val_none);
  CAMLreturn(caml_alloc_some(pt));
#else
  (void)key;
  (void)nonce;
  (void)ct;
  (void)tag;
  CAMLreturn(Val_none);
#endif
}
