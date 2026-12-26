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

/* Phase 224 memory: return free malloc-arena pages to
   the OS at checkpoint boundaries (after Gc.compact in
   the daemon commit path, never per batch).  Bulk
   import churn leaves several MiB of dirty anonymous
   pages in the arena long after the live heap has
   shrunk back to about 1 MiB; sqlite's allocator
   returns its cache pages the same way.  glibc only;
   elsewhere a no-op and residency is whatever the
   platform allocator does. */
#if defined(__GLIBC__)
#include <malloc.h>
#endif

CAMLprim value ocaml_duck_malloc_trim(value unit) {
  CAMLparam1(unit);
#if defined(__GLIBC__)
  CAMLreturn(Val_bool(malloc_trim(0) != 0));
#else
  (void)unit;
  CAMLreturn(Val_bool(0));
#endif
}

/* Phase 226 memory: drop the main program's cold
   loader pages after startup.  A PIE OCaml binary
   carries one R_X86_64_RELATIVE relocation per data
   pointer (about 31k entries, 724 KiB of .rela.dyn in
   the duck binary); the loader faults the whole table
   in to apply it, and nothing reads it again -- lazy
   PLT binding uses .rela.plt, and the version script
   localises every symbol so dlopen'ed libraries never
   resolve against the main program.  .eh_frame is the
   same shape (C unwinding only; OCaml exceptions walk
   frametables).  MADV_DONTNEED on the page-aligned
   interior evicts those pages; the mapping stays, so
   any later touch simply refaults from the file --
   this can cost a page fault, never correctness.
   Returns bytes dropped; 0 on non-Linux or when the
   ranges are not found.  Measured on the reader
   prototype: point-query VmHWM -508 KiB, idle RSS
   -568 KiB.  RELR encoding would shrink the table
   itself but needs a glibc >= 2.36 floor (pending
   ruling); eviction needs no floor change. */
#if defined(__linux__)
#include <elf.h>
#include <link.h>
#include <sys/mman.h>
#endif

#if defined(__linux__)
static long duck_drop_range(uintptr_t start, uintptr_t end,
                            long page_sz) {
  uintptr_t lo =
      (start + (uintptr_t)page_sz - 1) & ~(uintptr_t)(page_sz - 1);
  uintptr_t hi = end & ~(uintptr_t)(page_sz - 1);
  if (hi <= lo) return 0;
  if (madvise((void *)lo, (size_t)(hi - lo), MADV_DONTNEED) != 0)
    return 0;
  return (long)(hi - lo);
}

static int duck_drop_cold_cb(struct dl_phdr_info *info, size_t size,
                             void *data) {
  (void)size;
  long *total = (long *)data;
  /* main program only: its name is empty */
  if (info->dlpi_name && info->dlpi_name[0]) return 0;
  long page_sz = sysconf(_SC_PAGESIZE);
  if (page_sz <= 0) return 0;
  for (int i = 0; i < info->dlpi_phnum; i++) {
    const ElfW(Phdr) *ph = &info->dlpi_phdr[i];
    if (ph->p_type == PT_DYNAMIC) {
      const ElfW(Dyn) *dyn =
          (const ElfW(Dyn) *)(info->dlpi_addr + ph->p_vaddr);
      uintptr_t rela = 0;
      size_t relasz = 0;
      for (; dyn->d_tag != DT_NULL; dyn++) {
        if (dyn->d_tag == DT_RELA) {
          /* glibc rewrites DT_RELA in memory to include
             the load bias; accept either form */
          rela = dyn->d_un.d_ptr >= info->dlpi_addr
                     ? dyn->d_un.d_ptr
                     : info->dlpi_addr + dyn->d_un.d_ptr;
        }
        if (dyn->d_tag == DT_RELASZ) relasz = dyn->d_un.d_val;
      }
      if (rela && relasz)
        *total += duck_drop_range(rela, rela + relasz, page_sz);
    }
    if (ph->p_type == PT_GNU_EH_FRAME) {
      uintptr_t s = info->dlpi_addr + ph->p_vaddr;
      *total += duck_drop_range(s, s + ph->p_memsz, page_sz);
    }
  }
  return 0;
}
#endif

CAMLprim value ocaml_duck_drop_cold_pages(value unit) {
  CAMLparam1(unit);
#if defined(__linux__)
  long total = 0;
  dl_iterate_phdr(duck_drop_cold_cb, &total);
  CAMLreturn(Val_long(total));
#else
  (void)unit;
  CAMLreturn(Val_long(0));
#endif
}

/* Phase 224 memory: FNV-1a over a byte range, the
   journal-ref checksum.  Semantics are exactly the
   OCaml native-int form it replaces: h = (h xor b) *
   0x100000001b3 with 63-bit wraparound, returned as a
   signed OCaml int.  The OCaml byte loop cost about
   200 iterations per row on every flush, fetch and
   compaction slice pass. */
#include <stdint.h>
CAMLprim value ocaml_duck_ov_checksum(value buf, value pos,
                                      value len, value init) {
  CAMLparam4(buf, pos, len, init);
  const unsigned char *p =
      (const unsigned char *)Bytes_val(buf) + Long_val(pos);
  long n = Long_val(len);
  uint64_t h = (uint64_t)(Long_val(init)) & 0x7fffffffffffffffULL;
  for (long i = 0; i < n; i++) {
    h = ((h ^ p[i]) * 0x100000001b3ULL) & 0x7fffffffffffffffULL;
  }
  int64_t signed_h =
      h >= (1ULL << 62) ? (int64_t)(h - (1ULL << 63)) : (int64_t)h;
  CAMLreturn(Val_long((long)signed_h));
}

/* Phase 197: sealed-envelope crypto for Duck_sealed.
   zlib deflate level 1 / inflate, AES-256-GCM,
   PBKDF2-HMAC-SHA256, RAND_bytes -- all through
   libz / libcrypto (OpenSSL EVP), no home-grown
   algorithms, mirroring the standalone prototype's
   crypto_stubs.c.  On platforms without those
   libraries the stubs report failure and sealed
   mode is refused classified [unsupported] by the
   OCaml side; plaintext paths never call them.

   Phase 220 memory: libcrypto/libz are dlopen'ed on
   first sealed use instead of linked.  Merely linking
   libcrypto cost about 1.35 MiB of resident pages in
   every duck daemon (loader relocations plus init
   text) even for plaintext databases that never seal
   anything; sqlite pays no such tax.  Lazy loading
   also means a machine without libcrypto can still
   run plaintext duck -- sealed mode alone refuses
   classified [unsupported], as before.  No OpenSSL
   or zlib headers are needed at build time: the
   handful of entry points are resolved by name with
   opaque types.  The load runs under the OCaml
   runtime lock (these stubs never enter a blocking
   section before it), so the plain static state
   cannot race another OCaml thread. */
#if defined(__linux__) || defined(__APPLE__) || defined(_WIN32)
#define DUCK_HAVE_CRYPTO 1
#include <string.h>
#include <caml/alloc.h>
#include <caml/fail.h>
#if defined(_WIN32)
#include <windows.h>
#else
#include <dlfcn.h>
#endif

typedef unsigned long duck_uLong;
typedef unsigned char duck_Bytef;
typedef struct evp_cipher_ctx_st EVP_CIPHER_CTX;
typedef struct evp_cipher_st EVP_CIPHER;
typedef struct evp_md_ctx_st EVP_MD_CTX;
typedef struct evp_md_st EVP_MD;
#define EVP_CTRL_GCM_SET_IVLEN 0x9
#define EVP_CTRL_GCM_GET_TAG 0x10
#define EVP_CTRL_GCM_SET_TAG 0x11

static duck_uLong (*p_compressBound)(duck_uLong);
static int (*p_compress2)(duck_Bytef *, duck_uLong *,
                          const duck_Bytef *, duck_uLong, int);
static int (*p_uncompress)(duck_Bytef *, duck_uLong *,
                           const duck_Bytef *, duck_uLong);
static int (*p_RAND_bytes)(unsigned char *, int);
static int (*p_PKCS5_PBKDF2_HMAC)(const char *, int,
                                  const unsigned char *, int,
                                  int, const EVP_MD *, int,
                                  unsigned char *);
static const EVP_MD *(*p_EVP_sha256)(void);
static const EVP_MD *(*p_EVP_md5)(void);
static const EVP_CIPHER *(*p_EVP_aes_256_gcm)(void);
static EVP_CIPHER_CTX *(*p_EVP_CIPHER_CTX_new)(void);
static void (*p_EVP_CIPHER_CTX_free)(EVP_CIPHER_CTX *);
static int (*p_EVP_EncryptInit_ex)(EVP_CIPHER_CTX *,
                                   const EVP_CIPHER *, void *,
                                   const unsigned char *,
                                   const unsigned char *);
static int (*p_EVP_DecryptInit_ex)(EVP_CIPHER_CTX *,
                                   const EVP_CIPHER *, void *,
                                   const unsigned char *,
                                   const unsigned char *);
static int (*p_EVP_CIPHER_CTX_ctrl)(EVP_CIPHER_CTX *, int, int,
                                    void *);
static int (*p_EVP_EncryptUpdate)(EVP_CIPHER_CTX *,
                                  unsigned char *, int *,
                                  const unsigned char *, int);
static int (*p_EVP_DecryptUpdate)(EVP_CIPHER_CTX *,
                                  unsigned char *, int *,
                                  const unsigned char *, int);
static int (*p_EVP_EncryptFinal_ex)(EVP_CIPHER_CTX *,
                                    unsigned char *, int *);
static int (*p_EVP_DecryptFinal_ex)(EVP_CIPHER_CTX *,
                                    unsigned char *, int *);
static EVP_MD_CTX *(*p_EVP_MD_CTX_new)(void);
static void (*p_EVP_MD_CTX_free)(EVP_MD_CTX *);
static int (*p_EVP_DigestInit_ex)(EVP_MD_CTX *, const EVP_MD *,
                                  void *);
static int (*p_EVP_DigestUpdate)(EVP_MD_CTX *, const void *,
                                 size_t);
static int (*p_EVP_DigestFinal_ex)(EVP_MD_CTX *, unsigned char *,
                                   unsigned int *);

static void *duck_dlopen_any(const char *const *names) {
  for (int i = 0; names[i]; i++) {
#if defined(_WIN32)
    HMODULE h = LoadLibraryA(names[i]);
    if (h) return (void *)h;
#else
    void *h = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
    if (h) return h;
#endif
  }
  return NULL;
}

static void *duck_dlsym(void *handle, const char *name) {
#if defined(_WIN32)
  return (void *)GetProcAddress((HMODULE)handle, name);
#else
  return dlsym(handle, name);
#endif
}

/* 0 = not tried, 1 = ready, -1 = unavailable */
static int duck_crypto_state = 0;

static int duck_crypto_load(void) {
  if (duck_crypto_state != 0) return duck_crypto_state > 0;
  duck_crypto_state = -1;
#if defined(__APPLE__)
  static const char *const crypto_names[] = {
      "libcrypto.3.dylib", "libcrypto.dylib",
      "/opt/homebrew/lib/libcrypto.3.dylib",
      "/usr/local/lib/libcrypto.3.dylib", NULL};
  static const char *const z_names[] = {"libz.1.dylib",
                                        "libz.dylib", NULL};
#elif defined(_WIN32)
  static const char *const crypto_names[] = {
      "libcrypto-3-x64.dll", "libcrypto-3.dll",
      "libcrypto-1_1-x64.dll", NULL};
  static const char *const z_names[] = {"zlib1.dll", "libz.dll",
                                        NULL};
#else
  static const char *const crypto_names[] = {
      "libcrypto.so.3", "libcrypto.so", NULL};
  static const char *const z_names[] = {"libz.so.1", "libz.so",
                                        NULL};
#endif
  void *crypto = duck_dlopen_any(crypto_names);
  void *z = duck_dlopen_any(z_names);
  if (!crypto || !z) return 0;
#define DUCK_SYM(handle, var, name)                                     \
  do {                                                                  \
    *(void **)(&var) = duck_dlsym(handle, name);                        \
    if (!var) return 0;                                                 \
  } while (0)
  DUCK_SYM(z, p_compressBound, "compressBound");
  DUCK_SYM(z, p_compress2, "compress2");
  DUCK_SYM(z, p_uncompress, "uncompress");
  DUCK_SYM(crypto, p_RAND_bytes, "RAND_bytes");
  DUCK_SYM(crypto, p_PKCS5_PBKDF2_HMAC, "PKCS5_PBKDF2_HMAC");
  DUCK_SYM(crypto, p_EVP_sha256, "EVP_sha256");
  DUCK_SYM(crypto, p_EVP_md5, "EVP_md5");
  DUCK_SYM(crypto, p_EVP_aes_256_gcm, "EVP_aes_256_gcm");
  DUCK_SYM(crypto, p_EVP_CIPHER_CTX_new, "EVP_CIPHER_CTX_new");
  DUCK_SYM(crypto, p_EVP_CIPHER_CTX_free, "EVP_CIPHER_CTX_free");
  DUCK_SYM(crypto, p_EVP_EncryptInit_ex, "EVP_EncryptInit_ex");
  DUCK_SYM(crypto, p_EVP_DecryptInit_ex, "EVP_DecryptInit_ex");
  DUCK_SYM(crypto, p_EVP_CIPHER_CTX_ctrl, "EVP_CIPHER_CTX_ctrl");
  DUCK_SYM(crypto, p_EVP_EncryptUpdate, "EVP_EncryptUpdate");
  DUCK_SYM(crypto, p_EVP_DecryptUpdate, "EVP_DecryptUpdate");
  DUCK_SYM(crypto, p_EVP_EncryptFinal_ex, "EVP_EncryptFinal_ex");
  DUCK_SYM(crypto, p_EVP_DecryptFinal_ex, "EVP_DecryptFinal_ex");
  DUCK_SYM(crypto, p_EVP_MD_CTX_new, "EVP_MD_CTX_new");
  DUCK_SYM(crypto, p_EVP_MD_CTX_free, "EVP_MD_CTX_free");
  DUCK_SYM(crypto, p_EVP_DigestInit_ex, "EVP_DigestInit_ex");
  DUCK_SYM(crypto, p_EVP_DigestUpdate, "EVP_DigestUpdate");
  DUCK_SYM(crypto, p_EVP_DigestFinal_ex, "EVP_DigestFinal_ex");
#undef DUCK_SYM
  duck_crypto_state = 1;
  return 1;
}

/* Call sites below keep their historical spelling. */
#define compressBound p_compressBound
#define compress2 p_compress2
#define uncompress p_uncompress
#define RAND_bytes p_RAND_bytes
#define PKCS5_PBKDF2_HMAC p_PKCS5_PBKDF2_HMAC
#define EVP_sha256 p_EVP_sha256
#define EVP_md5 p_EVP_md5
#define EVP_aes_256_gcm p_EVP_aes_256_gcm
#define EVP_CIPHER_CTX_new p_EVP_CIPHER_CTX_new
#define EVP_CIPHER_CTX_free p_EVP_CIPHER_CTX_free
#define EVP_EncryptInit_ex p_EVP_EncryptInit_ex
#define EVP_DecryptInit_ex p_EVP_DecryptInit_ex
#define EVP_CIPHER_CTX_ctrl p_EVP_CIPHER_CTX_ctrl
#define EVP_EncryptUpdate p_EVP_EncryptUpdate
#define EVP_DecryptUpdate p_EVP_DecryptUpdate
#define EVP_EncryptFinal_ex p_EVP_EncryptFinal_ex
#define EVP_DecryptFinal_ex p_EVP_DecryptFinal_ex
#define EVP_MD_CTX_new p_EVP_MD_CTX_new
#define EVP_MD_CTX_free p_EVP_MD_CTX_free
#define EVP_DigestInit_ex p_EVP_DigestInit_ex
#define EVP_DigestUpdate p_EVP_DigestUpdate
#define EVP_DigestFinal_ex p_EVP_DigestFinal_ex
typedef duck_uLong uLong;
typedef duck_Bytef Bytef;
#define Z_OK 0
#endif

/* duck_zlib_compress : string -> string option */
CAMLprim value ocaml_duck_zlib_compress(value src) {
  CAMLparam1(src);
#if DUCK_HAVE_CRYPTO
  if (!duck_crypto_load()) CAMLreturn(Val_none);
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
  if (!duck_crypto_load()) CAMLreturn(Val_none);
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
  if (!duck_crypto_load()) CAMLreturn(Val_none);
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
  if (!duck_crypto_load()) CAMLreturn(Val_none);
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
  if (!duck_crypto_load()) CAMLreturn(Val_none);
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
  if (!duck_crypto_load()) CAMLreturn(Val_none);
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

/* Phase 220: incremental MD5 for streaming sealed
   unseal/seal.  The DUCKDB8 completeness terminator
   carries MD5(plaintext); checking it used to copy
   the whole plaintext buffer for Digest.string, and
   whole-file unseal peaked at many times the file
   size.  The context lives in a custom block with a
   finaliser; [final] frees it eagerly and nulls the
   pointer so double-final is a clean None.  MD5 here
   is the format's existing checksum, not a security
   primitive (AES-GCM tags carry integrity). */
#if DUCK_HAVE_CRYPTO
#include <caml/custom.h>
struct duck_md5 {
  EVP_MD_CTX *ctx;
};
static void duck_md5_finalize(value v) {
  struct duck_md5 *m = (struct duck_md5 *)Data_custom_val(v);
  if (m->ctx) {
    EVP_MD_CTX_free(m->ctx);
    m->ctx = NULL;
  }
}
static struct custom_operations duck_md5_ops = {
    "duck.md5_ctx", duck_md5_finalize,
    custom_compare_default, custom_hash_default,
    custom_serialize_default, custom_deserialize_default,
    custom_compare_ext_default, custom_fixed_length_default};
#endif

/* duck_md5_init : unit -> md5_ctx option */
CAMLprim value ocaml_duck_md5_init(value unit) {
  CAMLparam1(unit);
#if DUCK_HAVE_CRYPTO
  if (!duck_crypto_load()) CAMLreturn(Val_none);
  CAMLlocal1(v);
  EVP_MD_CTX *ctx = EVP_MD_CTX_new();
  if (!ctx || EVP_DigestInit_ex(ctx, EVP_md5(), NULL) != 1) {
    if (ctx) EVP_MD_CTX_free(ctx);
    CAMLreturn(Val_none);
  }
  v = caml_alloc_custom(&duck_md5_ops, sizeof(struct duck_md5), 0, 1);
  ((struct duck_md5 *)Data_custom_val(v))->ctx = ctx;
  CAMLreturn(caml_alloc_some(v));
#else
  (void)unit;
  CAMLreturn(Val_none);
#endif
}

/* duck_md5_update : md5_ctx -> string -> bool */
CAMLprim value ocaml_duck_md5_update(value v, value data) {
  CAMLparam2(v, data);
#if DUCK_HAVE_CRYPTO
  struct duck_md5 *m = (struct duck_md5 *)Data_custom_val(v);
  if (!m->ctx) CAMLreturn(Val_bool(0));
  int rc = EVP_DigestUpdate(m->ctx, String_val(data),
                            caml_string_length(data));
  CAMLreturn(Val_bool(rc == 1));
#else
  (void)v;
  (void)data;
  CAMLreturn(Val_bool(0));
#endif
}

/* duck_md5_final : md5_ctx -> string option (16 bytes) */
CAMLprim value ocaml_duck_md5_final(value v) {
  CAMLparam1(v);
#if DUCK_HAVE_CRYPTO
  CAMLlocal1(out);
  struct duck_md5 *m = (struct duck_md5 *)Data_custom_val(v);
  if (!m->ctx) CAMLreturn(Val_none);
  out = caml_alloc_string(16);
  unsigned int len = 0;
  int rc = EVP_DigestFinal_ex(
      m->ctx, (unsigned char *)String_val(out), &len);
  EVP_MD_CTX_free(m->ctx);
  m->ctx = NULL;
  if (rc != 1 || len != 16) CAMLreturn(Val_none);
  CAMLreturn(caml_alloc_some(out));
#else
  (void)v;
  CAMLreturn(Val_none);
#endif
}
