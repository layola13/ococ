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
#include <caml/alloc.h>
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

/* Phase 226/227 memory: drop the main program's cold
   loader pages.  A PIE OCaml binary carries one
   R_X86_64_RELATIVE relocation per data pointer (about
   31k entries, 728 KiB of .rela.dyn in the duck
   binary); the loader faults the whole table in to
   apply it, and nothing reads it again.  Phase 227
   widens the eviction surface section by section,
   each behind a mask bit so the contribution of every
   section is measurable (OPENCODE_DUCK_DROP_MASK in
   the standalone binaries; the embedded library never
   evicts on its own):

     1  .rela.dyn        (DT_RELA/DT_RELASZ)
     2  .eh_frame_hdr    (PT_GNU_EH_FRAME)
     4  .gnu.hash/.dynsym/.dynstr/.gnu.version
        and .gnu.version_r   (DT_GNU_HASH..DT_STRTAB+DT_STRSZ,
                          one contiguous range; with
                          BIND_NOW and the version script
                          localising every symbol, nothing
                          resolves against the main program
                          again -- a later dlopen (libcrypto/
                          libz, sealed mode) at worst refaults
                          these pages from the file)
     8  .rela.plt        (DT_JMPREL/DT_PLTRELSZ; BIND_NOW
                          applied it at startup)
    16  .eh_frame        (the bytes after .eh_frame_hdr
                          to the end of its R PT_LOAD; C
                          unwinding only, OCaml exceptions
                          walk frametables)
    32  .rodata range    (start of the R PT_LOAD that
                          holds .eh_frame_hdr, up to it;
                          module constants -- hot pages
                          refault during init, cold ones
                          stay out)
    64  MADV_RANDOM on the RX PT_LOAD (no eviction;
                          suppresses fault-around/readahead
                          while module initialisers touch
                          scattered text pages)

   .init shares its page with .plt and .note.* share
   the first page with the ELF header, so neither has
   a page-aligned interior to drop.  MADV_DONTNEED on
   the page-aligned interior evicts those pages; the
   mapping stays, so any later touch simply refaults
   from the file -- this can cost a page fault, never
   correctness.  Returns bytes dropped; 0 on non-Linux
   or when the ranges are not found.  RELR encoding
   would shrink the relocation table itself but needs
   a glibc >= 2.36 floor (pending ruling); eviction
   needs no floor change, and phase 227 re-measured
   the RELR remainder on the current binary (see
   docs/DUCK-DB.md).  The standalone duck/duck-reader
   binaries also call this from a pre-main constructor
   (bin/duck_cold_ctor.c) so the pages are gone before
   OCaml module initialisers fault text/data in; the
   main-time call is the second pass for anything init
   refaulted.  VmHWM is a historical peak, so the
   reported peak always includes whatever the loader
   faulted in before the constructor ran -- eviction
   cannot hide a peak, it can only stop later phases
   from adding to it. */
#define DUCK_DROP_RELA 1
#define DUCK_DROP_EH_HDR 2
#define DUCK_DROP_DYNSYM 4
#define DUCK_DROP_RELA_PLT 8
#define DUCK_DROP_EH_FRAME 16
#define DUCK_DROP_RODATA 32
#define DUCK_DROP_RANDOM_TEXT 64
/* Default mask, phase 227 measurement (9 interleaved
   reps, duck daemon empty/point KiB): mask 0
   5192/5516, 31 (rela+eh_hdr+dynsym+rela.plt+
   eh_frame) 4420/4776, +rodata (63) 4416/4844,
   +MADV_RANDOM text (127) 4564/4828 -- rodata
   eviction and MADV_RANDOM measured no gain (empty
   worse under RANDOM), so both stay opt-in bits for
   re-measurement, not defaults. */
#define DUCK_DROP_DEFAULT_MASK                                     \
  (DUCK_DROP_RELA | DUCK_DROP_EH_HDR | DUCK_DROP_DYNSYM |          \
   DUCK_DROP_RELA_PLT | DUCK_DROP_EH_FRAME)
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

struct duck_drop_ctx {
  long total;
  long mask;
};

static uintptr_t duck_dyn_ptr(const struct dl_phdr_info *info,
                              uintptr_t p) {
  /* glibc rewrites some DT_* pointers in memory to
     include the load bias; accept either form */
  return p >= info->dlpi_addr ? p : info->dlpi_addr + p;
}

static int duck_drop_cold_cb(struct dl_phdr_info *info, size_t size,
                             void *data) {
  (void)size;
  struct duck_drop_ctx *ctx = (struct duck_drop_ctx *)data;
  long mask = ctx->mask;
  /* main program only: its name is empty */
  if (info->dlpi_name && info->dlpi_name[0]) return 0;
  long page_sz = sysconf(_SC_PAGESIZE);
  if (page_sz <= 0) return 0;
  uintptr_t eh_hdr = 0, eh_hdr_end = 0;
  for (int i = 0; i < info->dlpi_phnum; i++) {
    const ElfW(Phdr) *ph = &info->dlpi_phdr[i];
    if (ph->p_type == PT_GNU_EH_FRAME) {
      eh_hdr = info->dlpi_addr + ph->p_vaddr;
      eh_hdr_end = eh_hdr + ph->p_memsz;
      if (mask & DUCK_DROP_EH_HDR)
        ctx->total += duck_drop_range(eh_hdr, eh_hdr_end, page_sz);
    }
  }
  for (int i = 0; i < info->dlpi_phnum; i++) {
    const ElfW(Phdr) *ph = &info->dlpi_phdr[i];
    if (ph->p_type == PT_DYNAMIC) {
      const ElfW(Dyn) *dyn =
          (const ElfW(Dyn) *)(info->dlpi_addr + ph->p_vaddr);
      uintptr_t rela = 0, jmprel = 0, gnu_hash = 0, strtab = 0;
      size_t relasz = 0, pltrelsz = 0, strsz = 0;
      for (; dyn->d_tag != DT_NULL; dyn++) {
        switch (dyn->d_tag) {
        case DT_RELA: rela = duck_dyn_ptr(info, dyn->d_un.d_ptr); break;
        case DT_RELASZ: relasz = dyn->d_un.d_val; break;
        case DT_JMPREL:
          jmprel = duck_dyn_ptr(info, dyn->d_un.d_ptr);
          break;
        case DT_PLTRELSZ: pltrelsz = dyn->d_un.d_val; break;
        case DT_GNU_HASH:
          gnu_hash = duck_dyn_ptr(info, dyn->d_un.d_ptr);
          break;
        case DT_STRTAB:
          strtab = duck_dyn_ptr(info, dyn->d_un.d_ptr);
          break;
        case DT_STRSZ: strsz = dyn->d_un.d_val; break;
        default: break;
        }
      }
      if ((mask & DUCK_DROP_RELA) && rela && relasz)
        ctx->total += duck_drop_range(rela, rela + relasz, page_sz);
      if ((mask & DUCK_DROP_RELA_PLT) && jmprel && pltrelsz)
        ctx->total +=
            duck_drop_range(jmprel, jmprel + pltrelsz, page_sz);
      /* .gnu.hash .. end of .dynstr also covers .dynsym;
         .gnu.version/_r sit between .dynstr and
         .rela.dyn, so extend to the relocation table
         when it directly follows. */
      if ((mask & DUCK_DROP_DYNSYM) && gnu_hash && strtab && strsz) {
        uintptr_t end = strtab + strsz;
        if (rela > end && rela - end < 0x10000) end = rela;
        ctx->total += duck_drop_range(gnu_hash, end, page_sz);
      }
    }
    if (ph->p_type == PT_LOAD && eh_hdr &&
        (ph->p_flags & PF_W) == 0 && (ph->p_flags & PF_X) == 0) {
      uintptr_t seg = info->dlpi_addr + ph->p_vaddr;
      uintptr_t seg_end = seg + ph->p_filesz;
      if (eh_hdr >= seg && eh_hdr < seg_end) {
        if (mask & DUCK_DROP_RODATA)
          ctx->total += duck_drop_range(seg, eh_hdr, page_sz);
        if (mask & DUCK_DROP_EH_FRAME)
          ctx->total +=
              duck_drop_range(eh_hdr_end, seg_end, page_sz);
      }
    }
    if ((mask & DUCK_DROP_RANDOM_TEXT) && ph->p_type == PT_LOAD &&
        (ph->p_flags & PF_X)) {
      uintptr_t seg = info->dlpi_addr + ph->p_vaddr;
      uintptr_t lo = seg & ~(uintptr_t)(page_sz - 1);
      uintptr_t hi =
          (seg + ph->p_filesz + (uintptr_t)page_sz - 1) &
          ~(uintptr_t)(page_sz - 1);
      if (hi > lo)
        (void)madvise((void *)lo, (size_t)(hi - lo), MADV_RANDOM);
    }
  }
  return 0;
}
#endif

/* Plain-C entry for the standalone binaries'
   pre-main constructor (bin/duck_cold_ctor.c); mask
   < 0 means the default mask. */
long duck_drop_cold_pages_mask(long mask) {
#if defined(__linux__)
  struct duck_drop_ctx ctx;
  ctx.total = 0;
  ctx.mask = mask < 0 ? DUCK_DROP_DEFAULT_MASK : mask;
  dl_iterate_phdr(duck_drop_cold_cb, &ctx);
  return ctx.total;
#else
  (void)mask;
  return 0;
#endif
}

CAMLprim value ocaml_duck_drop_cold_pages(value unit) {
  CAMLparam1(unit);
  CAMLreturn(Val_long(duck_drop_cold_pages_mask(-1)));
}

CAMLprim value ocaml_duck_drop_cold_pages_mask(value mask) {
  CAMLparam1(mask);
  CAMLreturn(Val_long(duck_drop_cold_pages_mask(Long_val(mask))));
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

/* Phase 255: lane64 frame checksum in C, byte-
   identical to the OCaml [lane64_sub] it replaces:
   four FNV-1a lanes over strided 8-byte little-
   endian words inside the leading whole 32-byte
   blocks, remaining words/bytes into lane 0, then
   the same combine.  The OCaml form boxed an int64
   per word step; segment verification on the 20k
   shape (4.6MB) and journal replay checksums paid
   it on every load. */
static uint64_t duck_load_le64(const unsigned char *p) {
  uint64_t w;
  __builtin_memcpy(&w, p, 8);
#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
  w = __builtin_bswap64(w);
#endif
  return w;
}

CAMLprim value ocaml_duck_lane64(value buf, value pos,
                                 value len) {
  CAMLparam3(buf, pos, len);
  const unsigned char *p =
      (const unsigned char *)Bytes_val(buf) + Long_val(pos);
  long n = Long_val(len);
  const uint64_t prime = 0x100000001b3ULL;
  uint64_t h0 = 0xcbf29ce484222325ULL;
  uint64_t h1 = 0x9e3779b97f4a7c15ULL;
  uint64_t h2 = 0xc2b2ae3d27d4eb4fULL;
  uint64_t h3 = 0x165667b19e3779f9ULL;
  long i = 0;
  while (i + 32 <= n) {
    h0 = (h0 ^ duck_load_le64(p + i)) * prime;
    h1 = (h1 ^ duck_load_le64(p + i + 8)) * prime;
    h2 = (h2 ^ duck_load_le64(p + i + 16)) * prime;
    h3 = (h3 ^ duck_load_le64(p + i + 24)) * prime;
    i += 32;
  }
  while (i + 8 <= n) {
    h0 = (h0 ^ duck_load_le64(p + i)) * prime;
    i += 8;
  }
  while (i < n) {
    h0 = (h0 ^ p[i]) * prime;
    i++;
  }
  uint64_t h = (h0 ^ h1) * prime;
  h = (h ^ h2) * prime;
  h = (h ^ h3) * prime;
  h = h ^ (uint64_t)n;
  CAMLreturn(caml_copy_int64((int64_t)h));
}

/* Phase 264: 128-bit lane digest for FTS doc
   keys.  MD5 over each row's framing cost about
   14ms of a 20k-doc build (the digest slice was
   mostly MD5, framing about 3ms); doc keys are a
   cache-internal identity over a trusted local
   file, not a MAC, and 128 bits keeps accidental
   collision at the MD5 level.  Two lane64-shaped
   halves with independent seeds and primes run
   over the same strided words in one pass; tail
   words/bytes feed lanes 0 and 4.  Output is 16
   bytes, big-endian per half, so the hex key and
   compact sidecar key shapes are unchanged.
   Portable C99, endian-explicit loads. */
static void duck_lane128(const unsigned char *p, long n,
                         unsigned char *o) {
  const uint64_t prime = 0x100000001b3ULL;
  const uint64_t prime2 = 0xff51afd7ed558ccdULL;
  uint64_t h0 = 0xcbf29ce484222325ULL;
  uint64_t h1 = 0x9e3779b97f4a7c15ULL;
  uint64_t h2 = 0xc2b2ae3d27d4eb4fULL;
  uint64_t h3 = 0x165667b19e3779f9ULL;
  uint64_t g0 = 0x84222325cbf29ce4ULL;
  uint64_t g1 = 0x9fb21c651e98df25ULL;
  uint64_t g2 = 0x9e3779b185ebca87ULL;
  uint64_t g3 = 0xc2b2ae3d27d4eb4fULL;
  long i = 0;
  while (i + 32 <= n) {
    uint64_t w0 = duck_load_le64(p + i);
    uint64_t w1 = duck_load_le64(p + i + 8);
    uint64_t w2 = duck_load_le64(p + i + 16);
    uint64_t w3 = duck_load_le64(p + i + 24);
    h0 = (h0 ^ w0) * prime;
    h1 = (h1 ^ w1) * prime;
    h2 = (h2 ^ w2) * prime;
    h3 = (h3 ^ w3) * prime;
    g0 = (g0 ^ w0) * prime2;
    g1 = (g1 ^ w1) * prime2;
    g2 = (g2 ^ w2) * prime2;
    g3 = (g3 ^ w3) * prime2;
    i += 32;
  }
  while (i + 8 <= n) {
    uint64_t w = duck_load_le64(p + i);
    h0 = (h0 ^ w) * prime;
    g0 = (g0 ^ w) * prime2;
    i += 8;
  }
  while (i < n) {
    h0 = (h0 ^ p[i]) * prime;
    g0 = (g0 ^ p[i]) * prime2;
    i++;
  }
  uint64_t h = (h0 ^ h1) * prime;
  h = (h ^ h2) * prime;
  h = (h ^ h3) * prime;
  h = h ^ (uint64_t)n;
  uint64_t g = (g0 ^ g1) * prime2;
  g = (g ^ g2) * prime2;
  g = (g ^ g3) * prime2;
  g = g ^ ((uint64_t)n * prime);
  for (int k = 0; k < 8; k++) {
    o[k] = (unsigned char)(h >> (56 - 8 * k));
    o[8 + k] = (unsigned char)(g >> (56 - 8 * k));
  }
}

CAMLprim value ocaml_duck_lane128(value buf, value pos,
                                  value len) {
  CAMLparam3(buf, pos, len);
  /* Phase 274: root [out] (audit of the phase-273
     stale-pointer class; no allocation followed,
     but the unrooted form is one edit away from
     the bug) */
  CAMLlocal1(out);
  out = caml_alloc_string(16);
  duck_lane128(
      (const unsigned char *)Bytes_val(buf) + Long_val(pos),
      Long_val(len), (unsigned char *)Bytes_val(out));
  CAMLreturn(out);
}

/* Phase 282: lane128 written into an existing bytes
   block at [out_pos], no allocation -- the full-region
   base digest frames one digest per 8KiB chunk into a
   reusable accumulator on save/compaction paths whose
   allocation budgets phase147-149/157 pin.  Callers
   bounds-check both slices. */
CAMLprim value ocaml_duck_lane128_into(value buf, value pos,
                                       value len, value out,
                                       value out_pos) {
  CAMLparam5(buf, pos, len, out, out_pos);
  duck_lane128(
      (const unsigned char *)Bytes_val(buf) + Long_val(pos),
      Long_val(len),
      (unsigned char *)Bytes_val(out) + Long_val(out_pos));
  CAMLreturn(Val_unit);
}


/* Phase 345: whole-region base digest in C (user
   direction 2027-01-01: duck performance hotspots
   go FFI+C; the independent-binary / daemon shape
   is unchanged).  The OCaml loop in
   [base_region_digest_fd_locked] drove one
   [Unix.read] + [lane128_into] per 64KiB chunk and
   framed/hexed per 1MiB segment in OCaml; this
   stub performs the identical framing in one call:
   segments of 1MiB from [first_seg], each chunk
   read with pread (64KiB buffer, short reads
   looped, EINTR retried), framed 64KiB chunk
   digests (BE32 relative offset + lane128) combined
   by a final lane128, hex-encoded.  Returns the
   concatenated segment hex, or the empty string on
   any failure (bad bounds, short read, IO error,
   malloc failure, non-POSIX platform); the caller
   then falls back to the OCaml loop exactly, so a
   failure here can never change the digest value
   or weaken the same-size / stale-base guards that
   consume it.  GC audit (phase-274 class): the
   only OCaml allocation is the result string at
   the very end, rooted with CAMLlocal1; every
   pointer held across it is malloc'ed C memory,
   never a heap block; fd/len/first_seg are plain
   ints extracted before any allocation.  Lengths
   stay in int64/off_t end to end (no (int) casts),
   so >2GiB regions hash exactly as the OCaml loop
   did.  No blocking section: the OCaml loop it
   replaces also held the runtime lock, and the
   caller serializes on [digest_scratch_lock]. */
#if defined(__unix__) || defined(__APPLE__)
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#endif

CAMLprim value ocaml_duck_base_digest_fd(value fd_v,
                                         value len_v,
                                         value first_seg_v) {
  CAMLparam3(fd_v, len_v, first_seg_v);
  CAMLlocal1(out);
#if defined(__unix__) || defined(__APPLE__)
  static const char hexd[] = "0123456789abcdef";
  const long segment = 1024 * 1024;
  const long chunk = 64 * 1024;
  int fd = Int_val(fd_v);
  int64_t len = (int64_t)Long_val(len_v);
  int64_t first_seg = (int64_t)Long_val(first_seg_v);
  /* phase 350 audit: overflow-safe segment count
     and a hex cap (64MiB of hex = a 2TiB region);
     past it the empty return takes the exact
     OCaml fallback, so no length arithmetic here
     can wrap and no unbounded malloc/alloc is
     attempted on a corrupt length. */
  int64_t nsegs =
      len > 0 ? len / segment + (len % segment != 0) : 0;
  if (len <= 0 || first_seg < 0 || first_seg >= nsegs ||
      nsegs - first_seg > (int64_t)2 * 1024 * 1024)
    CAMLreturn(caml_alloc_string(0));
  int64_t hex_len = 32 * (nsegs - first_seg);
  /* phase 350 audit: allocate the result before
     any malloc, so an allocation exception
     (Out_of_memory) leaks no C buffer; [out] is
     rooted and its base is taken after the
     mallocs, which cannot move it. */
  out = caml_alloc_string((mlsize_t)hex_len);
  /* 64KiB read buffer, not a whole segment: the
     slim reader's RSS budget (phase249, <4608KiB)
     cannot carry a touched 1MiB malloc */
  unsigned char *seg_buf =
      (unsigned char *)malloc((size_t)chunk);
  char *hex_buf = (char *)malloc((size_t)hex_len);
  if (seg_buf == NULL || hex_buf == NULL) {
    free(seg_buf);
    free(hex_buf);
    CAMLreturn(caml_alloc_string(0));
  }
  int ok = 1;
  for (int64_t seg = first_seg; ok && seg < nsegs; seg++) {
    int64_t seg_start = seg * segment;
    int64_t seg_len =
        len - seg_start < segment ? len - seg_start : segment;
    unsigned char acc[20 * 16];
    int64_t nchunks = (seg_len + chunk - 1) / chunk;
    for (int64_t c = 0; ok && c < nchunks; c++) {
      int64_t rel = c * chunk;
      int64_t want =
          seg_len - rel < chunk ? seg_len - rel : chunk;
      int64_t got = 0;
      while (got < want) {
        ssize_t r = pread(fd, seg_buf + got,
                          (size_t)(want - got),
                          (off_t)(seg_start + rel + got));
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) {
          ok = 0;
          break;
        }
        got += r;
      }
      if (!ok) break;
      unsigned char *at = acc + 20 * c;
      at[0] = (unsigned char)((rel >> 24) & 255);
      at[1] = (unsigned char)((rel >> 16) & 255);
      at[2] = (unsigned char)((rel >> 8) & 255);
      at[3] = (unsigned char)(rel & 255);
      duck_lane128(seg_buf, (long)want, at + 4);
    }
    if (!ok) break;
    unsigned char digest[16];
    duck_lane128(acc, (long)(20 * nchunks), digest);
    char *hp = hex_buf + 32 * (seg - first_seg);
    for (int k = 0; k < 16; k++) {
      hp[2 * k] = hexd[digest[k] >> 4];
      hp[2 * k + 1] = hexd[digest[k] & 15];
    }
  }
  if (!ok) {
    free(seg_buf);
    free(hex_buf);
    CAMLreturn(caml_alloc_string(0));
  }
  memcpy(Bytes_val(out), hex_buf, (size_t)hex_len);
  free(seg_buf);
  free(hex_buf);
  CAMLreturn(out);
#else
  (void)fd_v;
  (void)len_v;
  (void)first_seg_v;
  out = caml_alloc_string(0);
  CAMLreturn(out);
#endif
}

/* Phase 255: incremental lane64 word feed in C.
   [state] is a 48-byte in-memory block (native
   endian uint64s): h0 h1 h2 h3 pos full_end.
   Feeds whole 8-byte words from [buf+off] for
   [len] bytes (a multiple of 8); lane assignment
   mirrors [lane64_stream_feed]: words starting
   before [full_end] go to lane (pos/8)%4, later
   words to lane 0.  Pending partial words stay
   on the OCaml side. */
CAMLprim value ocaml_duck_lane64_feed(value buf, value off,
                                      value len, value state) {
  CAMLparam4(buf, off, len, state);
  const unsigned char *p =
      (const unsigned char *)Bytes_val(buf) + Long_val(off);
  long n = Long_val(len);
  uint64_t *st = (uint64_t *)Bytes_val(state);
  const uint64_t prime = 0x100000001b3ULL;
  uint64_t h0 = st[0], h1 = st[1], h2 = st[2], h3 = st[3];
  uint64_t pos = st[4];
  uint64_t full_end = st[5];
  /* Phase 349: four-lane unroll.  The per-word form
     divided by 8 and indexed h[lane] on every word,
     serializing the four independent multiply chains
     through memory; on the 20k shape frame verify
     paid about 1.0ms of feed for 4.6MB where the
     resident lane64 form pays about 0.3ms.  Lane
     assignment is unchanged: align to a 32-byte
     boundary with single steps, run whole 32-byte
     blocks strided, tail words (at or past full_end)
     into lane 0. */
  long i = 0;
  long words = n & ~7L;
  while (i < words && pos < full_end && (pos & 31) != 0) {
    uint64_t w = duck_load_le64(p + i);
    switch ((pos >> 3) & 3) {
      case 0: h0 = (h0 ^ w) * prime; break;
      case 1: h1 = (h1 ^ w) * prime; break;
      case 2: h2 = (h2 ^ w) * prime; break;
      default: h3 = (h3 ^ w) * prime; break;
    }
    pos += 8;
    i += 8;
  }
  while (i + 32 <= words && pos + 32 <= full_end) {
    h0 = (h0 ^ duck_load_le64(p + i)) * prime;
    h1 = (h1 ^ duck_load_le64(p + i + 8)) * prime;
    h2 = (h2 ^ duck_load_le64(p + i + 16)) * prime;
    h3 = (h3 ^ duck_load_le64(p + i + 24)) * prime;
    pos += 32;
    i += 32;
  }
  while (i < words) {
    uint64_t w = duck_load_le64(p + i);
    if (pos < full_end) {
      switch ((pos >> 3) & 3) {
        case 0: h0 = (h0 ^ w) * prime; break;
        case 1: h1 = (h1 ^ w) * prime; break;
        case 2: h2 = (h2 ^ w) * prime; break;
        default: h3 = (h3 ^ w) * prime; break;
      }
    } else {
      h0 = (h0 ^ w) * prime;
    }
    pos += 8;
    i += 8;
  }
  st[0] = h0; st[1] = h1; st[2] = h2; st[3] = h3;
  st[4] = pos;
  CAMLreturn(Val_unit);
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
  /* Phase 273: root [dst]/[out] -- the second
     allocation can move the first (same stale-
     pointer class as row_digest/key_of_digest) */
  CAMLlocal2(dst, out);
  if (!duck_crypto_load()) CAMLreturn(Val_none);
  uLong src_len = caml_string_length(src);
  uLong bound = compressBound(src_len);
  dst = caml_alloc_string(bound);
  uLong dst_len = bound;
  int rc = compress2((Bytef *)String_val(dst), &dst_len,
                     (const Bytef *)String_val(src), src_len, 1);
  if (rc != Z_OK) CAMLreturn(Val_none);
  out = caml_alloc_string(dst_len);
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
  /* Phase 274: root [dst] -- [caml_alloc_some]
     allocates and can move it (phase-273 class) */
  CAMLlocal1(dst);
  /* phase 305: (int) casts below must not truncate
     a >2GiB length into a small/negative count */
  if (Long_val(orig_len) < 0) CAMLreturn(Val_none);
  uLong dst_len = (uLong)Long_val(orig_len);
  dst = caml_alloc_string(dst_len);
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
  if (len < 0 || len > 0x7fffffffL) CAMLreturn(Val_none);
  /* Phase 274: root [out] across [caml_alloc_some] */
  CAMLlocal1(out);
  out = caml_alloc_string(len);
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
  /* Phase 274: root [out] across [caml_alloc_some] */
  CAMLlocal1(out);
  out = caml_alloc_string(32);
  if (caml_string_length(password) > 0x7fffffff ||
      caml_string_length(salt) > 0x7fffffff ||
      Long_val(iters) < 0 || Long_val(iters) > 0x7fffffffL)
    CAMLreturn(Val_none);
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
  if (caml_string_length(pt) > 0x7fffffff) CAMLreturn(Val_none);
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
  if (caml_string_length(ct) > 0x7fffffff) CAMLreturn(Val_none);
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
  /* Phase 274: re-derive [m] after the allocation
     -- a minor GC can move the custom block, and
     the cached pointer then reads [ctx] from stale
     bytes and nulls the stale copy, leaving the
     moved block's [ctx] dangling for the finaliser
     (double-free).  Phase-273 stale-pointer class. */
  m = (struct duck_md5 *)Data_custom_val(v);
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

/* Phase 256: memcmp over two slices of one string,
   for the FTS sidecar directory sortedness check
   (20k token slices on the bench shape; the OCaml
   char loop paid a closure step per byte).
   Returns negative/zero/positive exactly as
   [String.compare] on the two slices: memcmp over
   the common prefix, then the length order.
   Callers bounds-check offsets/lengths first, as
   with the lane64 stub.  Portable C99. */
CAMLprim value ocaml_duck_slice_compare(value buf, value off1,
                                        value len1, value off2,
                                        value len2) {
  CAMLparam5(buf, off1, len1, off2, len2);
  const unsigned char *p = (const unsigned char *)Bytes_val(buf);
  long n1 = Long_val(len1);
  long n2 = Long_val(len2);
  long m = n1 < n2 ? n1 : n2;
  int c = m > 0 ? memcmp(p + Long_val(off1), p + Long_val(off2),
                         (size_t)m)
                : 0;
  long r = c != 0 ? (c < 0 ? -1 : 1)
                  : (n1 < n2 ? -1 : (n1 > n2 ? 1 : 0));
  CAMLreturn(Val_long(r));
}

/* Phase 256: memcmp of a whole string against a
   slice of another (FTS directory binary search:
   query token vs blob slice).  Same ordering as
   [String.compare token slice]. */
CAMLprim value ocaml_duck_token_slice_compare(value token,
                                              value buf,
                                              value off,
                                              value len) {
  CAMLparam4(token, buf, off, len);
  const unsigned char *t =
      (const unsigned char *)Bytes_val(token);
  const unsigned char *p =
      (const unsigned char *)Bytes_val(buf) + Long_val(off);
  long n1 = caml_string_length(token);
  long n2 = Long_val(len);
  long m = n1 < n2 ? n1 : n2;
  int c = m > 0 ? memcmp(t, p, (size_t)m) : 0;
  long r = c != 0 ? (c < 0 ? -1 : 1)
                  : (n1 < n2 ? -1 : (n1 > n2 ? 1 : 0));
  CAMLreturn(Val_long(r));
}

/* Phase 265: ASCII scan + distinct grouping for
   the FTS build.  Emission is
   [tokenize_ascii_span_fast]'s exactly
   (standalone [0-9A-Za-z] runs, folded identity);
   spans are grouped by folded bytes in first-
   occurrence order instead of returning every
   span for the OCaml slot-table probe (a closure
   call plus probe per token was the sync's main
   slice).  [scratch] layout: [nt; fallback; nd;
   then per distinct lo, len, hash, has_upper,
   count]; [tok_d] receives the distinct index
   per token position.  [hash] is the same folded
   FNV as [token_hash_of_string] (63-bit
   wraparound), computed once per distinct.
   [fallback] is -1 for a whole-text scan, the
   non-ASCII hand-over point of the OCaml form
   otherwise (that run is not grouped), or -2
   when distincts pass 1024 (the caller redoes
   the doc through the streaming scan; nothing
   is committed).  The caller sizes [scratch]
   and [tok_d] for the worst span count.
   Portable C99. */
static unsigned char duck_ascii_class[256];
static int duck_ascii_class_ready = 0;

/* Phase 273: the scan/group core shared by
   [ocaml_duck_ascii_group] and the fused
   group+resolve below, so the two shapes cannot
   diverge.  Distincts live in caller locals
   (phase 266); [tok_d] receives the distinct
   index per token position. */
static unsigned char duck_ascii_fold[256];

/* Phase 347: the scan also packs the first eight
   folded bytes big-endian ([d_pack]) while it
   walks the run: distinct equality for tokens up
   to eight bytes is then one integer compare
   (the old form re-compared folded bytes per
   candidate), longer tokens compare the pack
   plus the tail, and the grouping hash derives
   from the pack by shift instead of a second
   pass over the head bytes ([duck_token_hash]'s
   exact value: head bytes big-endian, last byte
   shifted, length mixed).  [tok_off] lets the
   phase-347 batch build write token->distinct
   into a shared arena slice. */
static void duck_ascii_scan(const unsigned char *p, long n,
                            value tok_d, long tok_off,
                            long *d_lo, long *d_len,
                            long *d_hash, long *d_upper,
                            long *d_count, uint64_t *d_pack,
                            long *nt_out, long *nd_out,
                            long *fallback_out) {
  if (!duck_ascii_class_ready) {
    for (int i = 0; i < 256; i++) {
      duck_ascii_class[i] = 0;
      duck_ascii_fold[i] = (unsigned char)i;
    }
    for (int i = 0x30; i <= 0x39; i++)
      duck_ascii_class[i] = 1;
    for (int i = 0x41; i <= 0x5a; i++) {
      duck_ascii_class[i] = 3;
      duck_ascii_fold[i] = (unsigned char)(i + 32);
    }
    for (int i = 0x61; i <= 0x7a; i++)
      duck_ascii_class[i] = 1;
    duck_ascii_class_ready = 1;
  }
  long nt = 0;
  long nd = 0;
  long fallback = -1;
  long i = 0;
  while (i < n) {
    unsigned char b = p[i];
    if (b >= 128) {
      fallback = i;
      break;
    }
    if (!duck_ascii_class[b]) {
      i++;
      continue;
    }
    long lo = i;
    int has_upper = 0;
    uint64_t pack = 0;
    unsigned char last = 0;
    while (i < n && duck_ascii_class[p[i]]) {
      has_upper |= duck_ascii_class[p[i]] & 2;
      last = duck_ascii_fold[p[i]];
      if (i - lo < 8)
        pack |= (uint64_t)last << (56 - 8 * (i - lo));
      i++;
    }
    if (i < n && p[i] >= 128) {
      /* a non-ASCII byte ending the run hands the
         remainder over from the run start */
      fallback = lo;
      break;
    }
    long len = i - lo;
    long head = len < 4 ? len : 4;
    uint64_t h =
        (((uint64_t)len * 2654435761ULL) ^
         (pack >> (64 - 8 * head)) ^
         ((uint64_t)last << 16)) &
        0x7fffffffffffffffULL;
    int64_t signed_h =
        h >= (1ULL << 62) ? (int64_t)(h - (1ULL << 63))
                          : (int64_t)h;
    long hash = (long)signed_h;
    long d = -1;
    for (long k = 0; k < nd; k++) {
      if (d_len[k] != len || d_pack[k] != pack)
        continue;
      if (len <= 8) {
        d = k;
        break;
      }
      if (d_hash[k] != hash) continue;
      long dlo = d_lo[k];
      long j = 8;
      while (j < len &&
             duck_ascii_fold[p[lo + j]] ==
                 duck_ascii_fold[p[dlo + j]])
        j++;
      if (j == len) {
        d = k;
        break;
      }
    }
    if (d < 0) {
      if (nd >= 1024) {
        fallback = -2;
        break;
      }
      d = nd++;
      d_lo[d] = lo;
      d_len[d] = len;
      d_hash[d] = hash;
      d_upper[d] = has_upper ? 1 : 0;
      d_count[d] = 0;
      d_pack[d] = pack;
    }
    d_count[d]++;
    Field(tok_d, tok_off + nt) = Val_long(d);
    nt++;
  }
  *nt_out = nt;
  *nd_out = nd;
  *fallback_out = fallback;
}

CAMLprim value ocaml_duck_ascii_group(value text,
                                      value scratch,
                                      value tok_d) {
  CAMLparam3(text, scratch, tok_d);
  long d_lo[1024];
  long d_len[1024];
  long d_hash[1024];
  long d_upper[1024];
  long d_count[1024];
  uint64_t d_pack[1024];
  long nt, nd, fallback;
  duck_ascii_scan((const unsigned char *)Bytes_val(text),
                  caml_string_length(text), tok_d, 0, d_lo,
                  d_len, d_hash, d_upper, d_count, d_pack,
                  &nt, &nd, &fallback);
  Field(scratch, 0) = Val_long(nt);
  Field(scratch, 1) = Val_long(fallback);
  Field(scratch, 2) = Val_long(nd);
  for (long k = 0; k < nd; k++) {
    long at = 3 + 5 * k;
    Field(scratch, at) = Val_long(d_lo[k]);
    Field(scratch, at + 1) = Val_long(d_len[k]);
    Field(scratch, at + 2) = Val_long(d_hash[k]);
    Field(scratch, at + 3) = Val_long(d_upper[k]);
    Field(scratch, at + 4) = Val_long(d_count[k]);
  }
  CAMLreturn(Val_unit);
}

/* Phase 265: single-column posting-entry encode
   for the sidecar blob.  Writes the entry count
   varint then every entry of [buf[0..p_len)] in
   the exact byte form of the OCaml encode loop
   (did varint, 1, 0, n_pos varint, position
   deltas) when every entry has the single-column
   shape [did; 0/n_pos; positions].  Returns the
   new position, -1 on a shape mismatch (the
   caller re-encodes through the general loop
   from the original position; partial bytes are
   overwritten), or -2 when the next entry's
   worst-case bytes would pass [limit] (the
   caller grows the writer and retries).  Packed
   headers: lo = w & 0x7fffffff, hi = w >> 31,
   the OCaml [pack_header] form.  Portable C99. */
static long duck_put_varint(unsigned char *out, long pos,
                            long v) {
  while (v >= 128) {
    out[pos++] = (unsigned char)((v & 127) | 128);
    v >>= 7;
  }
  out[pos++] = (unsigned char)v;
  return pos;
}

CAMLprim value ocaml_duck_encode_entries(value buf,
                                         value p_len_v,
                                         value p_count_v,
                                         value out_v,
                                         value pos_v,
                                         value limit_v) {
  CAMLparam5(buf, p_len_v, p_count_v, out_v, pos_v);
  CAMLxparam1(limit_v);
  long p_len = Long_val(p_len_v);
  long p_count = Long_val(p_count_v);
  unsigned char *out = (unsigned char *)Bytes_val(out_v);
  long pos = Long_val(pos_v);
  long limit = Long_val(limit_v);
  if (pos + 8 > limit) CAMLreturn(Val_long(-2));
  pos = duck_put_varint(out, pos, p_count);
  long at = 0;
  while (at < p_len) {
    long header = Long_val(Field(buf, at));
    long entry_len = header >> 31;
    if (entry_len < 2 || at + entry_len > p_len)
      CAMLreturn(Val_long(-1));
    long seg = Long_val(Field(buf, at + 1));
    long n_pos = seg >> 31;
    if ((seg & 0x7fffffffL) != 0 || entry_len != 2 + n_pos)
      CAMLreturn(Val_long(-1));
    if (pos + 16 + 5 * entry_len > limit)
      CAMLreturn(Val_long(-2));
    pos = duck_put_varint(out, pos, header & 0x7fffffffL);
    out[pos++] = 1;
    out[pos++] = 0;
    pos = duck_put_varint(out, pos, n_pos);
    long prev = 0;
    for (long i = 0; i < n_pos; i++) {
      long p = Long_val(Field(buf, at + 2 + i));
      long v = i == 0 ? p : p - prev;
      if (v < 0) CAMLreturn(Val_long(-1));
      pos = duck_put_varint(out, pos, v);
      prev = p;
    }
    at += entry_len;
  }
  CAMLreturn(Val_long(pos));
}

CAMLprim value ocaml_duck_encode_entries_bc(value *argv,
                                            int argc) {
  (void)argc;
  return ocaml_duck_encode_entries(argv[0], argv[1], argv[2],
                                   argv[3], argv[4], argv[5]);
}

/* Phase 274: fused token-section encode for the
   sidecar blob.  The OCaml loop paid, per token
   (20k on the bench shape, mostly singletons):
   trim check, bound arithmetic, an [ensure]
   closure call, two [put_varint] closure calls,
   a token blit, an [encode_entries] C call, a
   backpatch shift blit and a length-varint
   rewrite -- about 2.9ms of the ~8ms encode on
   top of the entry bytes themselves.  This walks
   the sorted [order] over [tok_str]/[tok_cell]
   in one call, writing token frame + reserved
   length slot + entries + backpatch exactly as
   the OCaml loop (reserve is [varint_len] of the
   same [10 * p_len + 16] bound; the shift when
   the true length varint is shorter is the same
   memmove).  [posting_trim] stays on the OCaml
   side (it allocates); the caller trims first.
   Lazy tokens never reach here (the caller keeps
   the OCaml loop when any lazy entry exists).
   Returns the new position when every token is
   written; -1 on a shape the OCaml loop must
   handle (multi-column entry, negative delta,
   malformed header -- the same checks as
   [ocaml_duck_encode_entries]) and -2 when the
   next token's bound would pass [limit]; both
   leave [scratch] = [resume_oi; token_start;
   need] and the caller resumes the OCaml loop
   (for -1) or grows and retries this call from
   [resume_oi] at [token_start] (for -2; the
   token frame is rewritten from its start, so
   partial bytes never survive).  No OCaml
   allocation, so no rooting hazard beyond the
   parameters.  Cell layout: p_token, p_buf,
   p_len, p_count.  Portable C99. */
static long duck_varint_len(long n) {
  if (n < 128) return 1;
  if (n < 16384) return 2;
  if (n < 2097152) return 3;
  if (n < 268435456) return 4;
  return 5;
}

CAMLprim value ocaml_duck_encode_tokens(
    value tok_str, value tok_cell, value order_v,
    value start_oi_v, value out_v, value pos_v,
    value limit_v, value scratch) {
  CAMLparam5(tok_str, tok_cell, order_v, start_oi_v,
             out_v);
  CAMLxparam3(pos_v, limit_v, scratch);
  long n = Wosize_val(order_v);
  long pos = Long_val(pos_v);
  long limit = Long_val(limit_v);
  unsigned char *out = (unsigned char *)Bytes_val(out_v);
  for (long oi = Long_val(start_oi_v); oi < n; oi++) {
    long ti = Long_val(Field(order_v, oi));
    value token = Field(tok_str, ti);
    value cell = Field(tok_cell, ti);
    long tlen = caml_string_length(token);
    value buf = Field(cell, 1);
    long p_len = Long_val(Field(cell, 2));
    long p_count = Long_val(Field(cell, 3));
    long token_start = pos;
    /* Bound the token frame the way the OCaml
       loop's estimate does (token + entry bytes
       about [p_len + 4 * p_count]); the entry
       loop below re-checks per entry against
       [limit] with the widest varints, so a
       bound underestimate resumes instead of
       overflowing. */
    long need = tlen + 24 + p_len + 4 * p_count;
    if (pos + need > limit) {
      Field(scratch, 0) = Val_long(oi);
      Field(scratch, 1) = Val_long(token_start);
      Field(scratch, 2) = Val_long(need);
      CAMLreturn(Val_long(-2));
    }
    pos = duck_put_varint(out, pos, tlen);
    memcpy(out + pos, Bytes_val(token), (size_t)tlen);
    pos += tlen;
    long reserve = duck_varint_len(10 * p_len + 16);
    long len_at = pos;
    pos += reserve;
    long entries_at = pos;
    if (pos + 8 > limit) {
      Field(scratch, 0) = Val_long(oi);
      Field(scratch, 1) = Val_long(token_start);
      Field(scratch, 2) = Val_long(need + 64);
      CAMLreturn(Val_long(-2));
    }
    pos = duck_put_varint(out, pos, p_count);
    long at = 0;
    int bad = 0;
    while (at < p_len && !bad) {
      long header = Long_val(Field(buf, at));
      long entry_len = header >> 31;
      if (entry_len < 2 || at + entry_len > p_len) {
        bad = 1;
        break;
      }
      long seg = Long_val(Field(buf, at + 1));
      long n_pos = seg >> 31;
      if ((seg & 0x7fffffffL) != 0 ||
          entry_len != 2 + n_pos) {
        bad = 1;
        break;
      }
      if (pos + 16 + 5 * entry_len > limit) {
        Field(scratch, 0) = Val_long(oi);
        Field(scratch, 1) = Val_long(token_start);
        Field(scratch, 2) =
            Val_long(need + 16 + 5 * entry_len);
        CAMLreturn(Val_long(-2));
      }
      pos = duck_put_varint(out, pos,
                            header & 0x7fffffffL);
      out[pos++] = 1;
      out[pos++] = 0;
      pos = duck_put_varint(out, pos, n_pos);
      long prev = 0;
      for (long i = 0; i < n_pos; i++) {
        long p = Long_val(Field(buf, at + 2 + i));
        long v = i == 0 ? p : p - prev;
        if (v < 0) {
          bad = 1;
          break;
        }
        pos = duck_put_varint(out, pos, v);
        prev = p;
      }
      at += entry_len;
    }
    if (bad) {
      Field(scratch, 0) = Val_long(oi);
      Field(scratch, 1) = Val_long(token_start);
      Field(scratch, 2) = Val_long(0);
      CAMLreturn(Val_long(-1));
    }
    long entries_len = pos - entries_at;
    long len_size = duck_varint_len(entries_len);
    if (len_size < reserve) {
      memmove(out + len_at + len_size, out + entries_at,
              (size_t)entries_len);
      pos = len_at + len_size + entries_len;
    }
    duck_put_varint(out, len_at, entries_len);
  }
  CAMLreturn(Val_long(pos));
}

CAMLprim value ocaml_duck_encode_tokens_bc(value *argv,
                                           int argc) {
  (void)argc;
  return ocaml_duck_encode_tokens(
      argv[0], argv[1], argv[2], argv[3], argv[4],
      argv[5], argv[6], argv[7]);
}

/* Phase 267: doc-section encode for the sidecar
   blob.  Writes the per-slot doc frames of
   [encode_index_blob] (present byte, compact key
   frame, len/ord varints) for compact-form keys
   in C; the OCaml loop paid a hex-table decode
   plus three varint closures per doc over 20k
   docs.  Returns the new position, -1 on any
   shape the OCaml loop must handle itself (raw
   keys, invalid compact form, negative len/ord;
   partial bytes are overwritten by the fallback
   from the original position), or -2 when the
   next doc's worst-case frame would pass
   [limit] (the caller grows and retries).
   [docs] entries are [doc option]: None is the
   immediate 0, Some is a block whose field 0 is
   the doc record (key, key_compact, did, row,
   ord, len, terms).  Byte-identical to the
   OCaml loop, validation included.  Portable
   C99. */
/* The stubs compile without -O, so the per-doc
   helpers are inlined by hand: a hex table and
   open-coded varint writes below instead of 35
   function calls per doc. */
static const signed char duck_hex_table[256] = {
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  0,1,2,3,4,5,6,7,8,9,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,10,11,12,13,14,15,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1
};

CAMLprim value ocaml_duck_encode_docs(value docs_v,
                                      value next_did_v,
                                      value out_v,
                                      value pos_v,
                                      value limit_v) {
  CAMLparam5(docs_v, next_did_v, out_v, pos_v, limit_v);
  long next_did = Long_val(next_did_v);
  long n_slots = Wosize_val(docs_v);
  unsigned char *out = (unsigned char *)Bytes_val(out_v);
  long pos = Long_val(pos_v);
  long limit = Long_val(limit_v);
  for (long did = 0; did < next_did; did++) {
    if (pos + 48 > limit) CAMLreturn(Val_long(-2));
    value entry =
        did < n_slots ? Field(docs_v, did) : Val_long(0);
    if (entry == Val_long(0)) {
      out[pos++] = 0;
      continue;
    }
    if (Is_long(entry)) CAMLreturn(Val_long(-1));
    value doc = Field(entry, 0);
    if (Is_long(doc) || Wosize_val(doc) < 7)
      CAMLreturn(Val_long(-1));
    value key_v = Field(doc, 0);
    long ord = Long_val(Field(doc, 4));
    long len = Long_val(Field(doc, 5));
    if (ord < 0 || len < 0) CAMLreturn(Val_long(-1));
    const unsigned char *key =
        (const unsigned char *)Bytes_val(key_v);
    long kn = caml_string_length(key_v);
    if (kn < 34 || key[32] != '#')
      CAMLreturn(Val_long(-1));
    if (kn > 34 && key[33] == '0')
      CAMLreturn(Val_long(-1));
    if (kn - 33 > 18) CAMLreturn(Val_long(-1));
    unsigned long long occ = 0;
    for (long i = 33; i < kn; i++) {
      if (key[i] < '0' || key[i] > '9')
        CAMLreturn(Val_long(-1));
      occ = occ * 10 + (unsigned long long)(key[i] - '0');
    }
    out[pos++] = 1;
    out[pos++] = 1;
    for (long i = 0; i < 16; i++) {
      int hi = duck_hex_table[key[2 * i]];
      int lo = duck_hex_table[key[2 * i + 1]];
      if (hi < 0 || lo < 0) CAMLreturn(Val_long(-1));
      out[pos++] = (unsigned char)((hi << 4) | lo);
    }
    {
      unsigned long long v = occ;
      while (v >= 128) {
        out[pos++] = (unsigned char)((v & 127) | 128);
        v >>= 7;
      }
      out[pos++] = (unsigned char)v;
      v = (unsigned long long)len;
      while (v >= 128) {
        out[pos++] = (unsigned char)((v & 127) | 128);
        v >>= 7;
      }
      out[pos++] = (unsigned char)v;
      v = (unsigned long long)ord;
      while (v >= 128) {
        out[pos++] = (unsigned char)((v & 127) | 128);
        v >>= 7;
      }
      out[pos++] = (unsigned char)v;
    }
  }
  CAMLreturn(Val_long(pos));
}

CAMLprim value ocaml_duck_encode_docs_bc(value *argv,
                                         int argc) {
  (void)argc;
  return ocaml_duck_encode_docs(argv[0], argv[1], argv[2],
                                argv[3], argv[4]);
}

/* Phase 265: radix token sort for the sidecar
   encode, the C form of [sort_token_array]'s
   counting-sort passes (bucket 0 = past end of
   token, else byte + 1; least significant depth
   first, stable).  Entries are (token, _) tuples;
   only field 0 is read, entries move whole.
   [dst] is caller-allocated scratch of the same
   length; returns 0 when the sorted array is
   [src], 1 when it is [dst] (pass parity).
   Order is [String.compare]'s exactly, as the
   OCaml form.  Portable C99. */
CAMLprim value ocaml_duck_sort_token_radix(value src_v,
                                           value dst_v,
                                           value max_len_v) {
  CAMLparam3(src_v, dst_v, max_len_v);
  long n = Wosize_val(src_v);
  long max_len = Long_val(max_len_v);
  value src = src_v;
  value dst = dst_v;
  long counts[257];
  for (long depth = max_len - 1; depth >= 0; depth--) {
    for (int b = 0; b < 257; b++) counts[b] = 0;
    for (long i = 0; i < n; i++) {
      value token = Field(Field(src, i), 0);
      long bucket =
          depth < (long)caml_string_length(token)
              ? (long)((const unsigned char *)Bytes_val(
                    token))[depth] +
                    1
              : 0;
      counts[bucket]++;
    }
    long offset = 0;
    for (int b = 0; b < 257; b++) {
      long c = counts[b];
      counts[b] = offset;
      offset += c;
    }
    for (long i = 0; i < n; i++) {
      value entry = Field(src, i);
      value token = Field(entry, 0);
      long bucket =
          depth < (long)caml_string_length(token)
              ? (long)((const unsigned char *)Bytes_val(
                    token))[depth] +
                    1
              : 0;
      /* entries are existing heap values moving
         between two live arrays; the write barrier
         is required when [dst] is in the major
         heap and an entry is young */
      caml_modify(&Field(dst, counts[bucket]), entry);
      counts[bucket]++;
    }
    value tmp = src;
    src = dst;
    dst = tmp;
  }
  CAMLreturn(Val_long(src == dst_v ? 1 : 0));
}

/* Phase 268: index form of the radix token sort.
   The tuple form above moves heap entries between
   two arrays on every pass, paying [caml_modify]
   (write barrier + remembered-set insert for young
   entries) n * max_len times -- about 11ms of the
   ~22ms helper encode on the 20k-token shape.
   Here only int indices move: an OCaml int array
   is a flat block of immediates, so a direct field
   store needs no barrier.  [src_idx] is filled
   with 0..n-1, passes ping-pong between the two
   index arrays reading token bytes through
   [tokens], and the return says which array holds
   the sorted order (0 = src_idx, 1 = dst_idx).
   Bucket/order/stability are the tuple form's
   exactly.  Portable C99. */
CAMLprim value ocaml_duck_sort_token_index(value tokens_v,
                                           value src_v,
                                           value dst_v,
                                           value max_len_v) {
  CAMLparam4(tokens_v, src_v, dst_v, max_len_v);
  long n = Wosize_val(tokens_v);
  long max_len = Long_val(max_len_v);
  value src = src_v;
  value dst = dst_v;
  long counts[257];
  for (long i = 0; i < n; i++) Field(src, i) = Val_long(i);
  for (long depth = max_len - 1; depth >= 0; depth--) {
    for (int b = 0; b < 257; b++) counts[b] = 0;
    for (long i = 0; i < n; i++) {
      long idx = Long_val(Field(src, i));
      value token = Field(Field(tokens_v, idx), 0);
      long bucket =
          depth < (long)caml_string_length(token)
              ? (long)((const unsigned char *)Bytes_val(
                    token))[depth] +
                    1
              : 0;
      counts[bucket]++;
    }
    long offset = 0;
    for (int b = 0; b < 257; b++) {
      long c = counts[b];
      counts[b] = offset;
      offset += c;
    }
    for (long i = 0; i < n; i++) {
      long idx = Long_val(Field(src, i));
      value token = Field(Field(tokens_v, idx), 0);
      long bucket =
          depth < (long)caml_string_length(token)
              ? (long)((const unsigned char *)Bytes_val(
                    token))[depth] +
                    1
              : 0;
      Field(dst, counts[bucket]) = Val_long(idx);
      counts[bucket]++;
    }
    value tmp = src;
    src = dst;
    dst = tmp;
  }
  CAMLreturn(Val_long(src == dst_v ? 1 : 0));
}

/* Phase 269: token sort for the sidecar encode
   over a plain string array (the encode no
   longer builds a (token, cell) tuple array).
   [ocaml_duck_sort_token_index_str] is the
   phase-268 index radix reading [tokens[idx]]
   directly instead of through a tuple.
   [ocaml_duck_sort_token_pack] packs each
   token's first eight bytes big-endian (zero
   padded) into a uint64 and radix-sorts
   (pack, idx) pairs in malloc'd arrays -- eight
   passes over flat pairs instead of max_len
   passes chasing scattered token strings
   (about 5ms of the ~11ms encode on the
   20k-token shape).  Pack order is string order
   except for tokens sharing an 8-byte prefix or
   containing NUL bytes in the padded region, so
   the result is verified by an adjacent
   full-compare scan: return 1 when [order] is
   exactly string-sorted, 0 when the caller must
   fall back to the radix form (order contents
   then unspecified).  Portable C99. */
CAMLprim value ocaml_duck_sort_token_index_str(
    value tokens_v, value src_v, value dst_v,
    value max_len_v) {
  CAMLparam4(tokens_v, src_v, dst_v, max_len_v);
  long n = Wosize_val(tokens_v);
  long max_len = Long_val(max_len_v);
  value src = src_v;
  value dst = dst_v;
  long counts[257];
  for (long i = 0; i < n; i++) Field(src, i) = Val_long(i);
  for (long depth = max_len - 1; depth >= 0; depth--) {
    for (int b = 0; b < 257; b++) counts[b] = 0;
    for (long i = 0; i < n; i++) {
      long idx = Long_val(Field(src, i));
      value token = Field(tokens_v, idx);
      long bucket =
          depth < (long)caml_string_length(token)
              ? (long)((const unsigned char *)Bytes_val(
                    token))[depth] +
                    1
              : 0;
      counts[bucket]++;
    }
    long offset = 0;
    for (int b = 0; b < 257; b++) {
      long c = counts[b];
      counts[b] = offset;
      offset += c;
    }
    for (long i = 0; i < n; i++) {
      long idx = Long_val(Field(src, i));
      value token = Field(tokens_v, idx);
      long bucket =
          depth < (long)caml_string_length(token)
              ? (long)((const unsigned char *)Bytes_val(
                    token))[depth] +
                    1
              : 0;
      Field(dst, counts[bucket]) = Val_long(idx);
      counts[bucket]++;
    }
    value tmp = src;
    src = dst;
    dst = tmp;
  }
  CAMLreturn(Val_long(src == dst_v ? 1 : 0));
}

struct duck_pack_pair {
  uint64_t pack;
  long idx;
};

CAMLprim value ocaml_duck_sort_token_pack(value tokens_v,
                                          value order_v,
                                          value mode_v) {
  CAMLparam3(tokens_v, order_v, mode_v);
  long mode = Long_val(mode_v);
  long n = Wosize_val(tokens_v);
  if (n == 0) CAMLreturn(Val_long(1));
  struct duck_pack_pair *src =
      (struct duck_pack_pair *)malloc(
          sizeof(struct duck_pack_pair) * (size_t)n);
  struct duck_pack_pair *dst =
      (struct duck_pack_pair *)malloc(
          sizeof(struct duck_pack_pair) * (size_t)n);
  if (src == NULL || dst == NULL) {
    free(src);
    free(dst);
    CAMLreturn(Val_long(0));
  }
  for (long i = 0; i < n; i++) {
    value token = Field(tokens_v, i);
    const unsigned char *p =
        (const unsigned char *)Bytes_val(token);
    long len = caml_string_length(token);
    long head = len < 8 ? len : 8;
    uint64_t pack = 0;
    for (long k = 0; k < head; k++)
      pack = (pack << 8) | (uint64_t)p[k];
    pack <<= 8 * (8 - head);
    src[i].pack = pack;
    src[i].idx = i;
  }
  /* Phase 274: mode 1 is 11-bit digits (6 passes
     over the 64-bit pack instead of 8 byte
     passes; counts stay cache-resident).  Order
     and stability are the byte form's exactly
     (LSD radix, same pack).  Mode 0 keeps the
     phase-269 byte passes for A/B / rollback. */
  if (mode == 1) {
    long counts[2048];
    for (int pass = 0; pass < 6; pass++) {
      int shift = 11 * pass;
      for (int b = 0; b < 2048; b++) counts[b] = 0;
      for (long i = 0; i < n; i++)
        counts[(src[i].pack >> shift) & 2047]++;
      long offset = 0;
      for (int b = 0; b < 2048; b++) {
        long c = counts[b];
        counts[b] = offset;
        offset += c;
      }
      for (long i = 0; i < n; i++) {
        long bucket = (src[i].pack >> shift) & 2047;
        dst[counts[bucket]++] = src[i];
      }
      struct duck_pack_pair *tmp = src;
      src = dst;
      dst = tmp;
    }
  } else {
  long counts[256];
  for (int pass = 0; pass < 8; pass++) {
    for (int b = 0; b < 256; b++) counts[b] = 0;
    for (long i = 0; i < n; i++)
      counts[(src[i].pack >> (8 * pass)) & 255]++;
    long offset = 0;
    for (int b = 0; b < 256; b++) {
      long c = counts[b];
      counts[b] = offset;
      offset += c;
    }
    for (long i = 0; i < n; i++) {
      long bucket = (src[i].pack >> (8 * pass)) & 255;
      dst[counts[bucket]++] = src[i];
    }
    struct duck_pack_pair *tmp = src;
    src = dst;
    dst = tmp;
  }
  }
  for (long i = 0; i < n; i++)
    Field(order_v, i) = Val_long(src[i].idx);
  int exact = 1;
  for (long i = 1; i < n && exact; i++) {
    value a = Field(tokens_v, src[i - 1].idx);
    value b = Field(tokens_v, src[i].idx);
    long la = caml_string_length(a);
    long lb = caml_string_length(b);
    long m = la < lb ? la : lb;
    int cmp = m > 0 ? memcmp(Bytes_val(a), Bytes_val(b),
                             (size_t)m)
                    : 0;
    if (cmp > 0 || (cmp == 0 && la > lb)) exact = 0;
  }
  free(src);
  free(dst);
  CAMLreturn(Val_long(exact));
}

/* Phase 268: FTS row-key digest in C.  The OCaml
   form framed each row into a scratch (recursive
   list walk, decimal writers, body blit) and then
   called lane128 -- about 5ms of the 20k-doc sync
   on top of the fold.  This walks the cell list
   once in C, writes the identical framing bytes
   (Null "N;", Int "I<decimal>;", Text
   "T<len>:<bytes>;") into the caller scratch and
   digests in place.  Returns the 16-byte digest,
   or the empty string when the scratch is too
   small (caller grows it and retries through the
   OCaml form, so framing bytes and keys are
   unchanged either way).  Cell variant layout:
   Null is a constant, Int (tag 0) holds an int64,
   Text (tag 1) holds a string.  Portable C99. */
CAMLprim value ocaml_duck_row_digest(value row_v,
                                     value scratch_v) {
  CAMLparam2(row_v, scratch_v);
  unsigned char *buf = (unsigned char *)Bytes_val(scratch_v);
  long cap = caml_string_length(scratch_v);
  long pos = 0;
  value cell_list = row_v;
  while (Is_block(cell_list)) {
    value cell = Field(cell_list, 0);
    cell_list = Field(cell_list, 1);
    if (!Is_block(cell)) {
      /* Null */
      if (pos + 2 > cap) CAMLreturn(caml_alloc_string(0));
      buf[pos++] = 'N';
      buf[pos++] = ';';
    } else if (Tag_val(cell) == 0) {
      /* Int of int64 */
      int64_t v = Int64_val(Field(cell, 0));
      char digits[24];
      int nd = 0;
      uint64_t u =
          v < 0 ? (uint64_t)(-(v + 1)) + 1 : (uint64_t)v;
      do {
        digits[nd++] = (char)('0' + (u % 10));
        u /= 10;
      } while (u > 0);
      long need = 2 + nd + (v < 0 ? 1 : 0);
      if (pos + need > cap) CAMLreturn(caml_alloc_string(0));
      buf[pos++] = 'I';
      if (v < 0) buf[pos++] = '-';
      while (nd > 0) buf[pos++] = (unsigned char)digits[--nd];
      buf[pos++] = ';';
    } else {
      /* Text of string */
      value s = Field(cell, 0);
      long len = caml_string_length(s);
      char digits[24];
      int nd = 0;
      long u = len;
      do {
        digits[nd++] = (char)('0' + (u % 10));
        u /= 10;
      } while (u > 0);
      long need = 3 + nd + len;
      if (pos + need > cap) CAMLreturn(caml_alloc_string(0));
      buf[pos++] = 'T';
      while (nd > 0) buf[pos++] = (unsigned char)digits[--nd];
      buf[pos++] = ':';
      memcpy(buf + pos, Bytes_val(s), (size_t)len);
      pos += len;
      buf[pos++] = ';';
    }
  }
  value out = caml_alloc_string(16);
  /* Phase 273: [buf] must be re-derived after
     the allocation -- a minor GC can promote
     (move) the scratch, and the cached pointer
     then digests stale minor-heap bytes.  The
     fold fast decode changed the allocation
     rhythm enough to expose this as
     nondeterministic doc keys/fingerprints. */
  buf = (unsigned char *)Bytes_val(scratch_v);
  duck_lane128(buf, pos, (unsigned char *)Bytes_val(out));
  CAMLreturn(out);
}

/* Phase 268: doc key hex form in C (the OCaml
   16-iteration hex loop ran per row per sync).
   Bytes are [key_of_digest]'s exactly:
   hex(digest) ^ "#" ^ decimal(occ). */
CAMLprim value ocaml_duck_key_of_digest(value digest_v,
                                        value occ_v) {
  CAMLparam2(digest_v, occ_v);
  static const char hex[] = "0123456789abcdef";
  const unsigned char *d =
      (const unsigned char *)Bytes_val(digest_v);
  long occ = Long_val(occ_v);
  char digits[24];
  int nd = 0;
  long u = occ;
  do {
    digits[nd++] = (char)('0' + (u % 10));
    u /= 10;
  } while (u > 0);
  value out = caml_alloc_string(33 + nd);
  /* Phase 273: re-derive [d] after allocation
     (see row_digest above) */
  d = (const unsigned char *)Bytes_val(digest_v);
  unsigned char *o = (unsigned char *)Bytes_val(out);
  for (int i = 0; i < 16; i++) {
    o[2 * i] = (unsigned char)hex[d[i] >> 4];
    o[2 * i + 1] = (unsigned char)hex[d[i] & 15];
  }
  o[32] = '#';
  int at = 33;
  while (nd > 0) o[at++] = (unsigned char)digits[--nd];
  CAMLreturn(out);
}

#include <stdlib.h>

/* Phase 268: batch form of the replay overlay
   delete verification.  The OCaml merge walk in
   [ov_batch_delete_refs_sorted] verified each
   targeted row's FNV checksum serially -- the
   byte chain is latency-bound (about 2ms of the
   churn reload for 4000 deletes).  This stub
   performs the identical merge walk over the
   sorted actions and the ref chunks (20-byte
   big-endian offset/len/checksum records, 8192
   per chunk; both constants passed in), encoding
   each matched row's cells into a scratch buffer
   and running four rows' FNV chains interleaved
   for instruction-level parallelism.  Return
   [false] on exactly the OCaml walk's failure
   shapes (action offset with no matching ref,
   duplicate targeted offset, length or checksum
   mismatch, unmatched actions left over); the
   caller then takes the sequential path with
   nothing mutated.  Portable C99. */
static long duck_be63(const unsigned char *p, int nbytes) {
  uint64_t v = 0;
  for (int k = 0; k < nbytes; k++) v = (v << 8) | p[k];
  /* OCaml int is 63-bit; the OCaml assembly wraps
     the same way */
  v &= 0x7fffffffffffffffULL;
  return (long)v;
}

CAMLprim value ocaml_duck_ov_verify_batch(value h_v,
                                          value actions_v,
                                          value chunks_v,
                                          value ref_count_v,
                                          value per_chunk_v,
                                          value ref_bytes_v,
                                          value name_len_v) {
  CAMLparam5(h_v, actions_v, chunks_v, ref_count_v,
             per_chunk_v);
  CAMLxparam2(ref_bytes_v, name_len_v);
  const uint64_t mask = 0x7fffffffffffffffULL;
  const uint64_t prime = 0x100000001b3ULL;
  uint64_t h_header = (uint64_t)Long_val(h_v) & mask;
  long n = Wosize_val(actions_v);
  long ref_count = Long_val(ref_count_v);
  long per_chunk = Long_val(per_chunk_v);
  long ref_bytes = Long_val(ref_bytes_v);
  long name_len = Long_val(name_len_v);
  /* phase 350 audit: same shape guards as the
     phase-346 form (this stub previously divided
     by [per_chunk] and read records unchecked);
     a shape mismatch is a verification failure,
     the safe direction. */
  if (per_chunk <= 0 || per_chunk > 65536 ||
      ref_bytes < 20 || ref_bytes > 1024 ||
      ref_count < 0 || name_len < 0 ||
      (ref_count > 0 &&
       (ref_count - 1) / per_chunk >=
           (long)Wosize_val(chunks_v)))
    CAMLreturn(Val_bool(0));
  /* matched rows pending verification, in groups
     of eight for the interleaved FNV (phase 345:
     widened from four, typical rows encode into
     stack buffers instead of malloc) */
  value rows[8];
  long lens[8];
  uint64_t checksums[8];
  int group = 0;
  unsigned char stack_bufs[8][1024];
  unsigned char *bufs[8];
  long buf_caps[8];
  for (int g = 0; g < 8; g++) {
    bufs[g] = stack_bufs[g];
    buf_caps[g] = 1024;
  }
  int ok = 1;
  long p = 0;
  long prev_targeted = -1;
  for (long i = 0; ok && i < ref_count; i++) {
    value chunk = Field(chunks_v, i / per_chunk);
    long rec_off = (i % per_chunk) * ref_bytes;
    if (!Is_block(chunk) || Tag_val(chunk) != String_tag ||
        rec_off + 20 > (long)caml_string_length(chunk)) {
      ok = 0;
      break;
    }
    const unsigned char *rec =
        (const unsigned char *)Bytes_val(chunk) + rec_off;
    long offset = duck_be63(rec, 8);
    if (p < n && Long_val(Field(Field(actions_v, p), 0)) < offset) {
      ok = 0;
      break;
    }
    if (p < n && Long_val(Field(Field(actions_v, p), 0)) == offset) {
      if (offset == prev_targeted) {
        ok = 0;
        break;
      }
      prev_targeted = offset;
      rows[group] = Field(Field(actions_v, p), 1);
      lens[group] = duck_be63(rec + 8, 4);
      checksums[group] =
          (uint64_t)duck_be63(rec + 12, 8) & mask;
      group++;
      p++;
      if (group == 8 || p == n) {
        /* encode each row's cells and verify */
        long cells_len[8];
        for (int g = 0; g < group && ok; g++) {
          long need = 0;
          value cl = rows[g];
          while (Is_block(cl)) {
            value cell = Field(cl, 0);
            cl = Field(cl, 1);
            if (!Is_block(cell))
              need += 1;
            else if (Tag_val(cell) == 0)
              need += 9;
            else
              need += 5 + caml_string_length(Field(cell, 0));
          }
          /* phase 350 audit: cap before the length
             compare / malloc sizing arithmetic */
          if (need > ((long)1 << 30)) {
            ok = 0;
            break;
          }
          cells_len[g] = need;
          if (lens[g] != 9 + name_len + need) {
            ok = 0;
            break;
          }
          if (buf_caps[g] < need) {
            if (bufs[g] != stack_bufs[g]) free(bufs[g]);
            bufs[g] = (unsigned char *)malloc(
                need > 0 ? (size_t)need : 1);
            if (bufs[g] == NULL) {
              buf_caps[g] = 0;
              ok = 0;
              break;
            }
            buf_caps[g] = need;
          }
          long pos = 0;
          cl = rows[g];
          while (Is_block(cl)) {
            value cell = Field(cl, 0);
            cl = Field(cl, 1);
            if (!Is_block(cell)) {
              bufs[g][pos++] = 0;
            } else if (Tag_val(cell) == 0) {
              int64_t v = Int64_val(Field(cell, 0));
              bufs[g][pos++] = 1;
              for (int k = 7; k >= 0; k--)
                bufs[g][pos++] =
                    (unsigned char)((v >> (8 * k)) & 255);
            } else {
              value s = Field(cell, 0);
              long len = caml_string_length(s);
              bufs[g][pos++] = 2;
              for (int k = 3; k >= 0; k--)
                bufs[g][pos++] =
                    (unsigned char)((len >> (8 * k)) & 255);
              memcpy(bufs[g] + pos, Bytes_val(s),
                     (size_t)len);
              pos += len;
            }
          }
        }
        if (ok) {
          uint64_t hs[8];
          long max_len = 0;
          for (int g = 0; g < group; g++) {
            hs[g] = h_header;
            if (cells_len[g] > max_len) max_len = cells_len[g];
          }
          for (long j = 0; j < max_len; j++) {
            for (int g = 0; g < group; g++) {
              if (j < cells_len[g])
                hs[g] = ((hs[g] ^ bufs[g][j]) * prime) & mask;
            }
          }
          for (int g = 0; g < group; g++) {
            if (hs[g] != checksums[g]) ok = 0;
          }
        }
        group = 0;
      }
    }
  }
  for (int g = 0; g < 8; g++)
    if (bufs[g] != stack_bufs[g]) free(bufs[g]);
  if (p != n) ok = 0;
  CAMLreturn(Val_bool(ok));
}

CAMLprim value ocaml_duck_ov_verify_batch_bc(value *argv,
                                             int argc) {
  (void)argc;
  return ocaml_duck_ov_verify_batch(argv[0], argv[1], argv[2],
                                    argv[3], argv[4], argv[5],
                                    argv[6]);
}

/* Phase 346 (FFI+C second knife): sixteen-wide
   form of the replay overlay-delete verification
   above.  The phase-268/345 stub interleaved
   eight rows; this form encodes sixteen rows
   into stride stack buffers and runs sixteen
   FNV chains with the inner loop manually
   unrolled (a segment-pointer state machine was
   measured slower: per-byte segment/remaining
   branches cost more than the encode memcpy it
   saved).  Same merge walk, same failure
   shapes, same checksum bytes.  Returns 1
   verified, 0 on exactly the OCaml walk's
   failure shapes, -1 when a row shape is outside
   this form (encoded row over 1024 bytes); the
   caller then runs the phase-268 stub, so
   nothing is weakened.  No OCaml allocation;
   the only retained state is the 16KiB stack
   buffers. */
#define DUCK_FNV_STEP(g)                                     \
  hs[g] = ((hs[g] ^ bufs[g][j]) * prime) & mask
CAMLprim value ocaml_duck_ov_verify_batch2(value h_v,
                                           value actions_v,
                                           value chunks_v,
                                           value ref_count_v,
                                           value per_chunk_v,
                                           value ref_bytes_v,
                                           value name_len_v) {
  CAMLparam5(h_v, actions_v, chunks_v, ref_count_v,
             per_chunk_v);
  CAMLxparam2(ref_bytes_v, name_len_v);
  const uint64_t mask = 0x7fffffffffffffffULL;
  const uint64_t prime = 0x100000001b3ULL;
  uint64_t h_header = (uint64_t)Long_val(h_v) & mask;
  long n = Wosize_val(actions_v);
  long ref_count = Long_val(ref_count_v);
  long per_chunk = Long_val(per_chunk_v);
  long ref_bytes = Long_val(ref_bytes_v);
  long name_len = Long_val(name_len_v);
  /* phase 350 audit: record/chunk bounds checked
     before any record read (see the phase-268
     form); -1 takes the exact fallback. */
  if (per_chunk <= 0 || per_chunk > 65536 ||
      ref_bytes < 20 || ref_bytes > 1024 ||
      ref_count < 0 || name_len < 0 ||
      (ref_count > 0 &&
       (ref_count - 1) / per_chunk >=
           (long)Wosize_val(chunks_v)))
    CAMLreturn(Val_long(-1));
  value rows[16];
  long lens[16];
  uint64_t checksums[16];
  int group = 0;
  int ok = 1;
  long p = 0;
  long prev_targeted = -1;
  unsigned char bufs[16][1024];
  for (long i = 0; ok && i < ref_count; i++) {
    value chunk = Field(chunks_v, i / per_chunk);
    long rec_off = (i % per_chunk) * ref_bytes;
    if (!Is_block(chunk) || Tag_val(chunk) != String_tag ||
        rec_off + 20 > (long)caml_string_length(chunk))
      CAMLreturn(Val_long(-1));
    const unsigned char *rec =
        (const unsigned char *)Bytes_val(chunk) + rec_off;
    long offset = duck_be63(rec, 8);
    if (p < n && Long_val(Field(Field(actions_v, p), 0)) < offset) {
      ok = 0;
      break;
    }
    if (p < n && Long_val(Field(Field(actions_v, p), 0)) == offset) {
      if (offset == prev_targeted) {
        ok = 0;
        break;
      }
      prev_targeted = offset;
      rows[group] = Field(Field(actions_v, p), 1);
      lens[group] = duck_be63(rec + 8, 4);
      checksums[group] =
          (uint64_t)duck_be63(rec + 12, 8) & mask;
      group++;
      p++;
      if (group == 16 || p == n) {
        long cells_len[16];
        for (int g = 0; g < group && ok; g++) {
          long need = 0;
          value cl = rows[g];
          while (Is_block(cl)) {
            value cell = Field(cl, 0);
            cl = Field(cl, 1);
            if (!Is_block(cell))
              need += 1;
            else if (Tag_val(cell) == 0)
              need += 9;
            else
              need += 5 + (long)caml_string_length(Field(cell, 0));
            /* phase 350 audit: stop summing past the
               stack-buffer cap so [need] cannot wrap
               on a pathological row; -1 falls back
               to the phase-268 form exactly */
            if (need > 1024) CAMLreturn(Val_long(-1));
          }
          cells_len[g] = need;
          if (need > 1024) CAMLreturn(Val_long(-1));
          if (lens[g] != 9 + name_len + need) {
            ok = 0;
            break;
          }
          long pos = 0;
          cl = rows[g];
          while (Is_block(cl)) {
            value cell = Field(cl, 0);
            cl = Field(cl, 1);
            if (!Is_block(cell)) {
              bufs[g][pos++] = 0;
            } else if (Tag_val(cell) == 0) {
              int64_t v = Int64_val(Field(cell, 0));
              bufs[g][pos++] = 1;
              for (int k = 7; k >= 0; k--)
                bufs[g][pos++] =
                    (unsigned char)((v >> (8 * k)) & 255);
            } else {
              value str = Field(cell, 0);
              long len = (long)caml_string_length(str);
              bufs[g][pos++] = 2;
              for (int k = 3; k >= 0; k--)
                bufs[g][pos++] =
                    (unsigned char)(((uint64_t)len >> (8 * k)) & 255);
              memcpy(bufs[g] + pos, Bytes_val(str),
                     (size_t)len);
              pos += len;
            }
          }
        }
        if (ok) {
          uint64_t hs[16];
          long min_len = cells_len[0];
          long max_len = cells_len[0];
          for (int g = 0; g < group; g++) {
            hs[g] = h_header;
            if (cells_len[g] < min_len) min_len = cells_len[g];
            if (cells_len[g] > max_len) max_len = cells_len[g];
          }
          if (group == 16) {
            for (long j = 0; j < min_len; j++) {
              DUCK_FNV_STEP(0); DUCK_FNV_STEP(1);
              DUCK_FNV_STEP(2); DUCK_FNV_STEP(3);
              DUCK_FNV_STEP(4); DUCK_FNV_STEP(5);
              DUCK_FNV_STEP(6); DUCK_FNV_STEP(7);
              DUCK_FNV_STEP(8); DUCK_FNV_STEP(9);
              DUCK_FNV_STEP(10); DUCK_FNV_STEP(11);
              DUCK_FNV_STEP(12); DUCK_FNV_STEP(13);
              DUCK_FNV_STEP(14); DUCK_FNV_STEP(15);
            }
          } else {
            for (long j = 0; j < min_len; j++)
              for (int g = 0; g < group; g++) DUCK_FNV_STEP(g);
          }
          for (long j = min_len; j < max_len; j++)
            for (int g = 0; g < group; g++)
              if (j < cells_len[g]) DUCK_FNV_STEP(g);
          for (int g = 0; g < group; g++) {
            if (hs[g] != checksums[g]) ok = 0;
          }
        }
        group = 0;
      }
    }
  }
  if (p != n) ok = 0;
  CAMLreturn(Val_long(ok ? 1 : 0));
}
#undef DUCK_FNV_STEP

CAMLprim value ocaml_duck_ov_verify_batch2_bc(value *argv,
                                              int argc) {
  (void)argc;
  return ocaml_duck_ov_verify_batch2(argv[0], argv[1], argv[2],
                                     argv[3], argv[4], argv[5],
                                     argv[6]);
}

/* Phase 346: batch journal-ref checksums for a
   replay insert run.  Feed used to run the
   serial FNV (ocaml_duck_ov_checksum) per insert
   payload as it decoded -- one latency-bound
   chain per row, about 2.2ms per 4000 churn
   inserts.  The run now copies payload slices
   into a bounded arena (journal payloads are
   slices of a reused streaming window and cannot
   be retained by reference; feed flushes past
   256KiB) and this stub checksums sixteen slices
   interleaved, inner loop manually unrolled, at
   flush.  Input is the run's entry array and its
   arena; each entry is the OCaml tuple
   (row, offset, len, arena_off) and only
   len/arena_off are read.  Returns an int array
   of checksums in entry order, or an empty array
   on any out-of-bounds slice (the caller falls
   back to the serial form exactly).  The result
   array is the only allocation and is rooted
   with CAMLlocal1 before any slice pointer is
   derived; slice pointers are re-derived per
   group with no allocation in between.  Lengths
   stay in long/int64 throughout, no (int) cast. */
#define DUCK_CK_STEP(g)                                      \
  hs[g] = ((hs[g] ^ ptr[g][j]) * prime) & mask
CAMLprim value ocaml_duck_ov_checksum_batch(value entries_v,
                                            value arena_v,
                                            value init_v) {
  CAMLparam3(entries_v, arena_v, init_v);
  CAMLlocal1(out);
  const uint64_t mask = 0x7fffffffffffffffULL;
  const uint64_t prime = 0x100000001b3ULL;
  uint64_t init = (uint64_t)Long_val(init_v) & mask;
  long n = Wosize_val(entries_v);
  long plen = (long)caml_string_length(arena_v);
  for (long i = 0; i < n; i++) {
    value e = Field(entries_v, i);
    long len = Long_val(Field(e, 2));
    long base = Long_val(Field(e, 3));
    if (len < 0 || base < 0 || base > plen || len > plen - base)
      CAMLreturn(caml_alloc(0, 0));
  }
  out = caml_alloc(n, 0);
  /* phase 350 audit: no uninitialized-field window
     (no allocation runs before the stores below,
     but keep the block GC-scannable throughout) */
  for (long i = 0; i < n; i++) Field(out, i) = Val_long(0);
  const unsigned char *arena =
      (const unsigned char *)Bytes_val(arena_v);
  for (long start = 0; start < n; start += 16) {
    long group = n - start < 16 ? n - start : 16;
    const unsigned char *ptr[16];
    long lens[16];
    uint64_t hs[16];
    long min_len = 0;
    long max_len = 0;
    for (long g = 0; g < group; g++) {
      value e = Field(entries_v, start + g);
      lens[g] = Long_val(Field(e, 2));
      ptr[g] = arena + Long_val(Field(e, 3));
      hs[g] = init;
      if (g == 0 || lens[g] < min_len) min_len = lens[g];
      if (lens[g] > max_len) max_len = lens[g];
    }
    if (group == 16) {
      for (long j = 0; j < min_len; j++) {
        DUCK_CK_STEP(0); DUCK_CK_STEP(1);
        DUCK_CK_STEP(2); DUCK_CK_STEP(3);
        DUCK_CK_STEP(4); DUCK_CK_STEP(5);
        DUCK_CK_STEP(6); DUCK_CK_STEP(7);
        DUCK_CK_STEP(8); DUCK_CK_STEP(9);
        DUCK_CK_STEP(10); DUCK_CK_STEP(11);
        DUCK_CK_STEP(12); DUCK_CK_STEP(13);
        DUCK_CK_STEP(14); DUCK_CK_STEP(15);
      }
    } else {
      for (long j = 0; j < min_len; j++)
        for (long g = 0; g < group; g++) DUCK_CK_STEP(g);
    }
    for (long j = min_len; j < max_len; j++)
      for (long g = 0; g < group; g++)
        if (j < lens[g]) DUCK_CK_STEP(g);
    for (long g = 0; g < group; g++) {
      int64_t signed_h =
          hs[g] >= (1ULL << 62)
              ? (int64_t)(hs[g] - (1ULL << 63))
              : (int64_t)hs[g];
      Store_field(out, start + g, Val_long((long)signed_h));
    }
  }
  CAMLreturn(out);
}
#undef DUCK_CK_STEP

/* Phase 346: drop a pooled arena's interior pages
   back to the OS on release (MADV_DONTNEED over
   the page-aligned interior; edge pages stay).
   Retained touched pages count against the
   daemon/reader RSS budgets (phase229 sealed
   daemon bound); the arena bytes are dead at
   release, so zeroing on next touch is exact.
   POSIX only; elsewhere a no-op. */
#if defined(__linux__) || defined(__APPLE__)
#include <sys/mman.h>
#include <unistd.h>
#endif
CAMLprim value ocaml_duck_bytes_dontneed(value buf_v) {
  CAMLparam1(buf_v);
#if defined(__linux__) || defined(__APPLE__)
  uintptr_t start = (uintptr_t)Bytes_val(buf_v);
  uintptr_t end = start + caml_string_length(buf_v);
  long page = sysconf(_SC_PAGESIZE);
  /* phase 350 audit: the mask arithmetic below is
     only a round-up for a power-of-two page; a
     non-power-of-two would round into live heap */
  if (page > 0 && (page & (page - 1)) == 0) {
    uintptr_t lo = (start + (uintptr_t)page - 1) &
                   ~((uintptr_t)page - 1);
    uintptr_t hi = end & ~((uintptr_t)page - 1);
    if (hi > lo)
      (void)madvise((void *)lo, (size_t)(hi - lo),
                    MADV_DONTNEED);
  }
#else
  (void)buf_v;
#endif
  CAMLreturn(Val_unit);
}

/* Phase 271: lane64 over a bigarray slice (the
   mmap'ed FTS sidecar) plus madvise(DONTNEED)
   over a bigarray range, so the packed sidecar
   form can verify its checksum and scan its
   directory without copying the blob into the
   OCaml heap, then drop the faulted clean file
   pages back to on-demand state.  The lane64
   arithmetic is [ocaml_duck_lane64]'s exactly.
   Madvise is POSIX-only; elsewhere it is a no-op
   and residency is whatever the platform does
   with clean mapped pages.  Callers
   bounds-check both. */
#include <caml/bigarray.h>
#if defined(__linux__) || defined(__APPLE__)
#include <sys/mman.h>
#include <unistd.h>
#endif

CAMLprim value ocaml_duck_lane64_ba(value ba, value pos,
                                    value len) {
  CAMLparam3(ba, pos, len);
  const unsigned char *p =
      (const unsigned char *)Caml_ba_data_val(ba) +
      Long_val(pos);
  long n = Long_val(len);
  const uint64_t prime = 0x100000001b3ULL;
  uint64_t h0 = 0xcbf29ce484222325ULL;
  uint64_t h1 = 0x9e3779b97f4a7c15ULL;
  uint64_t h2 = 0xc2b2ae3d27d4eb4fULL;
  uint64_t h3 = 0x165667b19e3779f9ULL;
  long i = 0;
  while (i + 32 <= n) {
    h0 = (h0 ^ duck_load_le64(p + i)) * prime;
    h1 = (h1 ^ duck_load_le64(p + i + 8)) * prime;
    h2 = (h2 ^ duck_load_le64(p + i + 16)) * prime;
    h3 = (h3 ^ duck_load_le64(p + i + 24)) * prime;
    i += 32;
  }
  while (i + 8 <= n) {
    h0 = (h0 ^ duck_load_le64(p + i)) * prime;
    i += 8;
  }
  while (i < n) {
    h0 = (h0 ^ p[i]) * prime;
    i++;
  }
  uint64_t h = (h0 ^ h1) * prime;
  h = (h ^ h2) * prime;
  h = (h ^ h3) * prime;
  h = h ^ (uint64_t)n;
  CAMLreturn(caml_copy_int64((int64_t)h));
}

CAMLprim value ocaml_duck_madvise_dontneed_ba(value ba,
                                              value pos,
                                              value len) {
  CAMLparam3(ba, pos, len);
#if defined(__linux__) || defined(__APPLE__)
  long page = sysconf(_SC_PAGESIZE);
  if (page <= 0) page = 4096;
  uintptr_t base =
      (uintptr_t)Caml_ba_data_val(ba) + (uintptr_t)Long_val(pos);
  uintptr_t start = base & ~((uintptr_t)page - 1);
  uintptr_t end = base + (uintptr_t)Long_val(len);
  if (end > start) {
    int rc = madvise((void *)start, (size_t)(end - start),
                     MADV_DONTNEED);
    CAMLreturn(Val_bool(rc == 0));
  }
  CAMLreturn(Val_bool(0));
#else
  (void)ba;
  (void)pos;
  (void)len;
  CAMLreturn(Val_bool(0));
#endif
}


/* Phase 304: SIGBUS guard for the packed mmap
   sidecar.  The sidecar is a cache file another
   process (or a truncating writer) can shrink
   under a live mapping; touching a page past the
   new EOF raises SIGBUS and kills the process --
   daemon, FTS helper and embedded alike
   (probe-measured phase 304: truncation during
   packed creation and during packed evaluation
   both died by SIGBUS, while truncation between
   searches was already caught by the sidecar
   stat re-proof).
   [ocaml_duck_mmap_guard] runs the callback with
   a thread-local range armed for exactly the
   mapping; the SIGBUS handler replaces a faulting
   page inside the range with an anonymous zero
   page (MAP_FIXED) and returns, so the access
   completes reading zeros instead of dying.  The
   caller re-proves the sidecar stat after the
   guarded section and discards the packed form /
   result on any change, falling back to the heap
   decode/rebuild path exactly as on any other
   packed doubt, so zero-shadowed bytes are never
   served.  Zero bytes are safe inputs to every
   guarded decoder meanwhile: varints read as 0,
   counts stay bounded by the blob length checks,
   the creation checksum mismatches, and every
   scan advances or raises Sidecar_bad (audited
   phase 304).  A longjmp out of the callback was
   tried first and rejected: it abandons OCaml
   frames whose allocation/trap pointers live in
   registers synced to Caml state only at C-call
   boundaries, corrupting the heap (probe-measured
   fatal OOM / SIGSEGV in the fallback).
   A SIGBUS outside the armed range is not ours:
   the previous disposition is honoured (chained
   if custom, then re-raised under SIG_DFL if it
   returns, so a genuine bus error still kills
   instead of looping on the faulting instruction).
   The handler is installed only while SIGBUS
   still has its default disposition (the phase
   300 SIGXFSZ pattern): a host that ignores
   SIGBUS or installs its own handler keeps it,
   and the guard then reports unavailable ([None]
   without running the callback), so packed
   serving disables itself rather than touching
   the mapping unguarded.  A host that replaces
   the handler after installation re-opens the
   death window (documented bound).  Only pages
   containing an in-range fault address are
   replaced, so a neighbouring mapping past the
   page-rounded end is never clobbered; the
   bigarray finalizer unmaps the whole range,
   zero pages included.  POSIX only; elsewhere
   the guard is unavailable and packed serving
   is off. */
#if defined(__linux__) || defined(__APPLE__)
#include <signal.h>
#include <pthread.h>
#include <errno.h>
#include <caml/callback.h>

static __thread volatile uintptr_t duck_guard_lo;
static __thread volatile uintptr_t duck_guard_hi;
static __thread volatile sig_atomic_t duck_guard_armed;
static struct sigaction duck_guard_prev;
static int duck_guard_installed;
static long duck_guard_page;
static pthread_mutex_t duck_guard_install_m =
    PTHREAD_MUTEX_INITIALIZER;

static void duck_sigbus_handler(int sig, siginfo_t *info,
                                void *ctx) {
  int saved_errno = errno;
  if (duck_guard_armed && info != NULL) {
    uintptr_t addr = (uintptr_t)info->si_addr;
    if (addr >= duck_guard_lo && addr < duck_guard_hi &&
        duck_guard_page > 0) {
      uintptr_t page =
          addr & ~((uintptr_t)duck_guard_page - 1);
      void *r = mmap((void *)page, (size_t)duck_guard_page,
                     PROT_READ,
                     MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED,
                     -1, 0);
      if (r != MAP_FAILED) {
        errno = saved_errno;
        return;
      }
    }
  }
  errno = saved_errno;
  if ((duck_guard_prev.sa_flags & SA_SIGINFO) &&
      duck_guard_prev.sa_sigaction != NULL)
    duck_guard_prev.sa_sigaction(sig, info, ctx);
  else if (duck_guard_prev.sa_handler != SIG_DFL &&
           duck_guard_prev.sa_handler != SIG_IGN &&
           duck_guard_prev.sa_handler != NULL)
    duck_guard_prev.sa_handler(sig);
  signal(sig, SIG_DFL);
  raise(sig);
  _exit(128 + sig);
}

static int duck_guard_ensure_installed(void) {
  int ok;
  pthread_mutex_lock(&duck_guard_install_m);
  if (!duck_guard_installed) {
    struct sigaction cur;
    long page = sysconf(_SC_PAGESIZE);
    if (page > 0 && (page & (page - 1)) == 0 &&
        sigaction(SIGBUS, NULL, &cur) == 0 &&
        !(cur.sa_flags & SA_SIGINFO) &&
        cur.sa_handler == SIG_DFL) {
      struct sigaction act;
      memset(&act, 0, sizeof(act));
      act.sa_sigaction = duck_sigbus_handler;
      act.sa_flags = SA_SIGINFO;
      sigemptyset(&act.sa_mask);
      if (sigaction(SIGBUS, &act, &duck_guard_prev) == 0) {
        duck_guard_page = page;
        duck_guard_installed = 1;
      }
    }
  }
  ok = duck_guard_installed;
  pthread_mutex_unlock(&duck_guard_install_m);
  return ok;
}
#endif

CAMLprim value ocaml_duck_mmap_guard(value ba, value cb) {
  CAMLparam2(ba, cb);
#if defined(__linux__) || defined(__APPLE__)
  if (!duck_guard_ensure_installed())
    CAMLreturn(Val_none);
  {
    volatile uintptr_t prev_lo = duck_guard_lo;
    volatile uintptr_t prev_hi = duck_guard_hi;
    volatile sig_atomic_t prev_armed = duck_guard_armed;
    uintptr_t lo = (uintptr_t)Caml_ba_data_val(ba);
    long dim = Caml_ba_array_val(ba)->dim[0];
    duck_guard_lo = lo;
    duck_guard_hi = lo + (uintptr_t)(dim > 0 ? dim : 0);
    duck_guard_armed = 1;
    value res = caml_callback_exn(cb, Val_unit);
    duck_guard_armed = prev_armed;
    duck_guard_lo = prev_lo;
    duck_guard_hi = prev_hi;
    if (Is_exception_result(res))
      caml_raise(Extract_exception(res));
    CAMLlocal1(out);
    out = caml_alloc(1, 0);
    Store_field(out, 0, res);
    CAMLreturn(out);
  }
#else
  (void)ba;
  (void)cb;
  CAMLreturn(Val_none);
#endif
}

/* Phase 271: lane64 over a bigarray slice,
   dropping each completed 1MiB chunk's clean
   file pages with madvise(DONTNEED) as the
   checksum advances, so verifying an mmap'ed
   sidecar does not fault the whole file into
   residency on top of the materialized index
   being demoted.  Arithmetic is
   [ocaml_duck_lane64_ba]'s exactly (chunk size
   is a multiple of the 32-byte lane block). */
CAMLprim value ocaml_duck_lane64_ba_drop(value ba, value pos,
                                         value len) {
  CAMLparam3(ba, pos, len);
  const unsigned char *p =
      (const unsigned char *)Caml_ba_data_val(ba) +
      Long_val(pos);
  long n = Long_val(len);
  const uint64_t prime = 0x100000001b3ULL;
  uint64_t h0 = 0xcbf29ce484222325ULL;
  uint64_t h1 = 0x9e3779b97f4a7c15ULL;
  uint64_t h2 = 0xc2b2ae3d27d4eb4fULL;
  uint64_t h3 = 0x165667b19e3779f9ULL;
  long i = 0;
  long dropped = 0;
  while (i + 32 <= n) {
    h0 = (h0 ^ duck_load_le64(p + i)) * prime;
    h1 = (h1 ^ duck_load_le64(p + i + 8)) * prime;
    h2 = (h2 ^ duck_load_le64(p + i + 16)) * prime;
    h3 = (h3 ^ duck_load_le64(p + i + 24)) * prime;
    i += 32;
#if defined(__linux__) || defined(__APPLE__)
    if (i - dropped >= 1048576) {
      long page = sysconf(_SC_PAGESIZE);
      if (page <= 0) page = 4096;
      uintptr_t base = (uintptr_t)p + (uintptr_t)dropped;
      uintptr_t start = base & ~((uintptr_t)page - 1);
      uintptr_t end = (uintptr_t)p + (uintptr_t)i;
      if (end > start)
        (void)madvise((void *)start, (size_t)(end - start),
                      MADV_DONTNEED);
      dropped = i;
    }
#endif
  }
  while (i + 8 <= n) {
    h0 = (h0 ^ duck_load_le64(p + i)) * prime;
    i += 8;
  }
  while (i < n) {
    h0 = (h0 ^ p[i]) * prime;
    i++;
  }
  uint64_t h = (h0 ^ h1) * prime;
  h = (h ^ h2) * prime;
  h = (h ^ h3) * prime;
  h = h ^ (uint64_t)n;
  CAMLreturn(caml_copy_int64((int64_t)h));
}

/* Phase 272: C resolve of grouped distincts
   against the build cell cache (see
   [add_doc_single_col]).  [scratch] is the
   ascii_group layout; for each distinct the
   cache slot is the OCaml [hash lxor (hash lsr
   29)] land 1023 and a hit requires the cached
   token to equal the folded span exactly (the
   [span_eq_token_fold] comparison).  Hits fill
   [dcell] with the cached cell, and [dtok]
   only when a non-ASCII fallback follows
   (phase 273: without a fallback nothing reads
   the grouped distincts' [dtok] -- append takes
   [p_token] from the cell -- so the per-hit
   [caml_modify] is skipped);
   misses are listed in [miss] for the OCaml
   materialize/posting_cell_of path, which also
   fills the cache.  [dcount]/[dhash] fill for
   every distinct either way.  Returns the miss
   count, or -1 on a shape mismatch (the caller
   redoes the whole resolve in OCaml; partial
   hit fills are idempotent).  Portable C99. */
CAMLprim value ocaml_duck_build_resolve(value text,
                                        value scratch,
                                        value cache_tok,
                                        value cache_cell,
                                        value dcell,
                                        value dtok,
                                        value dcount,
                                        value dhash,
                                        value miss) {
  CAMLparam5(text, scratch, cache_tok, cache_cell, dcell);
  CAMLxparam4(dtok, dcount, dhash, miss);
  long nd = Long_val(Field(scratch, 2));
  long text_len = caml_string_length(text);
  if (nd < 0 || nd > 1024 ||
      Wosize_val(scratch) < (mlsize_t)(3 + 5 * nd) ||
      Wosize_val(cache_tok) != 1024 ||
      Wosize_val(cache_cell) != 1024 ||
      Wosize_val(dcell) < (mlsize_t)nd ||
      Wosize_val(dtok) < (mlsize_t)nd ||
      Wosize_val(dcount) < (mlsize_t)nd ||
      Wosize_val(dhash) < (mlsize_t)nd ||
      Wosize_val(miss) < (mlsize_t)nd)
    CAMLreturn(Val_long(-1));
  const unsigned char *p =
      (const unsigned char *)Bytes_val(text);
  long n_miss = 0;
  for (long d = 0; d < nd; d++) {
    long at = 3 + 5 * d;
    long lo = Long_val(Field(scratch, at));
    long len = Long_val(Field(scratch, at + 1));
    long h = Long_val(Field(scratch, at + 2));
    long has_upper = Long_val(Field(scratch, at + 3));
    long count = Long_val(Field(scratch, at + 4));
    if (lo < 0 || len < 0 || lo + len > text_len)
      CAMLreturn(Val_long(-1));
    uint64_t uh = (uint64_t)h & 0x7fffffffffffffffULL;
    uint64_t mixed = uh ^ (uh >> 29);
    int64_t smixed =
        mixed >= (1ULL << 62)
            ? (int64_t)(mixed - (1ULL << 63))
            : (int64_t)mixed;
    Field(dcount, d) = Val_long(count);
    Field(dhash, d) = Val_long((long)smixed);
    long slot = (long)(mixed & 1023);
    value cached = Field(cache_tok, slot);
    long hit = 0;
    if (caml_string_length(cached) == len && len > 0) {
      const unsigned char *c =
          (const unsigned char *)Bytes_val(cached);
      long j = 0;
      while (j < len) {
        unsigned char a = p[lo + j];
        if (has_upper && a >= 0x41 && a <= 0x5a) a += 32;
        if (a != c[j]) break;
        j++;
      }
      hit = (j == len);
    }
    if (hit) {
      if (Long_val(Field(scratch, 1)) >= 0)
        caml_modify(&Field(dtok, d), cached);
      caml_modify(&Field(dcell, d), Field(cache_cell, slot));
    } else {
      Field(miss, n_miss) = Val_long(d);
      n_miss++;
    }
  }
  CAMLreturn(Val_long(n_miss));
}

CAMLprim value ocaml_duck_build_resolve_bc(value *argv,
                                           int argn) {
  (void)argn;
  return ocaml_duck_build_resolve(argv[0], argv[1], argv[2],
                                  argv[3], argv[4], argv[5],
                                  argv[6], argv[7], argv[8]);
}

/* Phase 272: C position fill + scratch clear
   for [add_doc_single_col]'s tail: for each
   token position [i], append [i] at
   [dcursor[tok_d[i]]] in [dbuf[tok_d[i]]], then
   clear [dbuf[0..nd)] to [empty].  Validates
   every index/cursor before writing anything;
   returns 0, or -1 on a shape mismatch (nothing
   written, the caller runs the OCaml loop).
   Portable C99. */
CAMLprim value ocaml_duck_build_tail(value tok_d, value nt_v,
                                     value dbuf,
                                     value dcursor,
                                     value nd_v,
                                     value empty) {
  CAMLparam5(tok_d, nt_v, dbuf, dcursor, nd_v);
  CAMLxparam1(empty);
  long nt = Long_val(nt_v);
  long nd = Long_val(nd_v);
  if (nt < 0 || nd < 0 ||
      Wosize_val(tok_d) < (mlsize_t)nt ||
      Wosize_val(dbuf) < (mlsize_t)nd ||
      Wosize_val(dcursor) < (mlsize_t)nd)
    CAMLreturn(Val_long(-1));
  for (long d = 0; d < nd; d++) {
    long at = Long_val(Field(dcursor, d));
    if (at < 0 || at > (long)Wosize_val(Field(dbuf, d)))
      CAMLreturn(Val_long(-1));
  }
  /* simulate the cursor advance first, so a
     shape mismatch is reported before any
     posting byte is written; on failure the
     simulated prefix is rolled back */
  long done = 0;
  for (long i = 0; i < nt; i++) {
    long d = Long_val(Field(tok_d, i));
    if (d < 0 || d >= nd ||
        Long_val(Field(dcursor, d)) >=
            (long)Wosize_val(Field(dbuf, d))) {
      for (long j = 0; j < done; j++) {
        long dj = Long_val(Field(tok_d, j));
        Field(dcursor, dj) =
            Val_long(Long_val(Field(dcursor, dj)) - 1);
      }
      CAMLreturn(Val_long(-1));
    }
    Field(dcursor, d) =
        Val_long(Long_val(Field(dcursor, d)) + 1);
    done++;
  }
  /* cursors now sit past each entry; fill in
     reverse so each write lands at the cursor
     the forward loop would have used, leaving
     [dcursor] at its entry value -- no reader
     observes it after the tail either way */
  for (long i = nt - 1; i >= 0; i--) {
    long d = Long_val(Field(tok_d, i));
    long at = Long_val(Field(dcursor, d)) - 1;
    Field(dcursor, d) = Val_long(at);
    Field(Field(dbuf, d), at) = Val_long(i);
  }
  for (long d = 0; d < nd; d++)
    caml_modify(&Field(dbuf, d), empty);
  CAMLreturn(Val_long(0));
}

CAMLprim value ocaml_duck_build_tail_bc(value *argv, int argn) {
  (void)argn;
  return ocaml_duck_build_tail(argv[0], argv[1], argv[2],
                               argv[3], argv[4], argv[5]);
}

/* Phase 273: fused posting-entry append + tail
   fill for [add_doc_single_col].  The OCaml
   append loop (220k distincts on the 20k shape:
   cell deref, [posting_ensure_build] call, header
   writes, [dbuf]/[dcursor] stores) and the
   phase-272 C tail (two passes over [tok_d] with
   per-token [Field(dbuf, d)] / [Field(dcursor, d)]
   indirection) become one call: headers append
   for every distinct whose cell buffer already
   fits the entry, [terms] fills when given, and
   positions fill forward through per-distinct
   cursors cached in locals.  Entry bytes, header
   packing, [p_len]/[p_count] updates and the
   [dbuf] clear are the OCaml loop + tail's
   exactly; [dcursor] is left at each entry's
   position base, as the tail left it.
   [mode] 0 appends all distincts: distincts
   whose buffer must grow are listed in [grow]
   and the return is their count -- when it is
   positive the tail has NOT run, the caller
   grows those cells ([posting_ensure_build])
   and calls again with [mode] 1, which takes
   the grow list/count from [grow]/[grow_n],
   appends only those, then runs the tail.
   Returns 0 when
   append+tail completed, the grow count in
   mode 0, or -1 on an array-shape mismatch in
   mode 0 (nothing written; the caller runs the
   OCaml loop + tail exactly).  Internal
   invariant breaks (bad cell/count/token
   index, any mode-1 mismatch) return -2,
   possibly after partial appends: the caller
   failwiths rather than falling back into a
   double append.  Cell record layout is
   [p_token; p_buf; p_len; p_count] (duck_fts.ml).
   Portable C99. */
CAMLprim value ocaml_duck_append_tail(value dcell,
                                      value dcount,
                                      value nd_v,
                                      value did_v,
                                      value tok_d,
                                      value nt_v,
                                      value dbuf,
                                      value dcursor,
                                      value grow,
                                      value grow_n_v,
                                      value terms,
                                      value empty,
                                      value mode_v) {
  CAMLparam5(dcell, dcount, nd_v, did_v, tok_d);
  CAMLxparam5(nt_v, dbuf, dcursor, grow, grow_n_v);
  CAMLxparam3(terms, empty, mode_v);
  long nd = Long_val(nd_v);
  long did = Long_val(did_v);
  long nt = Long_val(nt_v);
  long grow_n = Long_val(grow_n_v);
  long mode = Long_val(mode_v);
  long bad = (mode == 0) ? -1 : -2;
  if (nd < 0 || nd > 2048 || nt < 0 || did < 0 ||
      Wosize_val(dcell) < (mlsize_t)nd ||
      Wosize_val(dcount) < (mlsize_t)nd ||
      Wosize_val(dbuf) < (mlsize_t)nd ||
      Wosize_val(dcursor) < (mlsize_t)nd ||
      Wosize_val(grow) < (mlsize_t)nd ||
      Wosize_val(tok_d) < (mlsize_t)nt ||
      !(Wosize_val(terms) == 0 ||
        Wosize_val(terms) >= (mlsize_t)nd) ||
      (mode == 1 && (grow_n < 0 || grow_n > nd)))
    CAMLreturn(Val_long(bad));
  /* Phase 273: no separate validation passes
     over [tok_d]/distincts (500k + 220k extra
     iterations on the 20k shape).  Array-shape
     mismatches above still return [bad] before
     any write, so mode 0 can fall back; cell /
     count / token-index invariants are checked
     in the loops below and report -2 (internal
     invariant break, possibly after partial
     appends -- the caller failwiths rather than
     falling back into a double append).  The
     grouped/streaming construction guarantees
     [tok_d[i] < nd] and sane cells. */
  if (mode == 1) {
    for (long k = 0; k < grow_n; k++) {
      long d = Long_val(Field(grow, k));
      if (d < 0 || d >= nd) CAMLreturn(Val_long(bad));
      value cell = Field(dcell, d);
      long need = Long_val(Field(cell, 2)) + 2 +
                  Long_val(Field(dcount, d));
      if (need > (long)Wosize_val(Field(cell, 1)))
        CAMLreturn(Val_long(bad));
    }
  }
  long n_grow = 0;
  unsigned char in_grow[2048];
  if (mode == 1) {
    memset(in_grow, 0, (size_t)nd);
    for (long k = 0; k < grow_n; k++)
      in_grow[Long_val(Field(grow, k))] = 1;
  }
  for (long d = 0; d < nd; d++) {
    if (mode == 1 && !in_grow[d]) continue;
    value cell = Field(dcell, d);
    if (Wosize_val(cell) != 4 ||
        Long_val(Field(dcount, d)) < 0 ||
        Long_val(Field(cell, 2)) < 0 ||
        Long_val(Field(cell, 3)) < 0)
      CAMLreturn(Val_long(-2));
    long n_pos = Long_val(Field(dcount, d));
    long size = 2 + n_pos;
    value buf = Field(cell, 1);
    long base = Long_val(Field(cell, 2));
    if (base + size > (long)Wosize_val(buf)) {
      /* mode 1 pre-validated the fit */
      Field(grow, n_grow) = Val_long(d);
      n_grow++;
      continue;
    }
    Field(buf, base) = Val_long(did | (size << 31));
    Field(buf, base + 1) = Val_long(n_pos << 31);
    caml_modify(&Field(dbuf, d), buf);
    Field(dcursor, d) = Val_long(base + 2);
    Field(cell, 2) = Val_long(base + size);
    Field(cell, 3) = Val_long(Long_val(Field(cell, 3)) + 1);
    if (Wosize_val(terms) >= (mlsize_t)nd && nd > 0)
      caml_modify(&Field(terms, d), Field(cell, 0));
  }
  if (mode == 0 && n_grow > 0) CAMLreturn(Val_long(n_grow));
  /* tail: forward fill through local cursors.
     [dcount] bounds each distinct's writes and
     the append phase proved [dcursor + n_pos]
     inside the buffer, so no per-token bounds
     check is needed beyond the [tok_d] range
     validation above. */
  {
    long cur[2048];
    value bufs[2048];
    for (long d = 0; d < nd; d++) {
      cur[d] = Long_val(Field(dcursor, d));
      bufs[d] = Field(dbuf, d);
    }
    for (long i = 0; i < nt; i++) {
      long d = Long_val(Field(tok_d, i));
      if (d < 0 || d >= nd) CAMLreturn(Val_long(-2));
      Field(bufs[d], cur[d]) = Val_long(i);
      cur[d]++;
    }
    for (long d = 0; d < nd; d++)
      caml_modify(&Field(dbuf, d), empty);
  }
  CAMLreturn(Val_long(0));
}

CAMLprim value ocaml_duck_append_tail_bc(value *argv,
                                         int argn) {
  (void)argn;
  return ocaml_duck_append_tail(argv[0], argv[1], argv[2],
                                argv[3], argv[4], argv[5],
                                argv[6], argv[7], argv[8],
                                argv[9], argv[10], argv[11],
                                argv[12]);
}

/* Phase 273: C occurrence probe for the
   streaming sync's seen arena (see
   [sync_index_streaming]): open addressing over
   16-byte digests, exact byte compare, first
   sighting returns 0 and inserts with occ 1,
   later sightings return and bump the stored
   occurrence -- the OCaml probe's semantics
   exactly, without the per-row recursive closure
   plus [token_slice_compare] call.  The caller
   grows the arena before the call (load bound),
   so a free slot always exists.  Returns -1 on
   a shape mismatch (nothing written); the caller
   runs the OCaml probe.  Portable C99. */
CAMLprim value ocaml_duck_seen_occurrence(value arena,
                                          value occ,
                                          value used,
                                          value digest) {
  CAMLparam4(arena, occ, used, digest);
  long cap = Wosize_val(occ);
  if (cap <= 0 || (cap & (cap - 1)) != 0 ||
      caml_string_length(arena) < 16 * cap ||
      caml_string_length(used) < cap ||
      caml_string_length(digest) != 16)
    CAMLreturn(Val_long(-1));
  unsigned char *a = (unsigned char *)Bytes_val(arena);
  unsigned char *u = (unsigned char *)Bytes_val(used);
  const unsigned char *dg =
      (const unsigned char *)Bytes_val(digest);
  long mask = cap - 1;
  long slot =
      (dg[0] | (dg[1] << 8) | (dg[2] << 16) |
       ((long)dg[3] << 24)) &
      mask;
  for (;;) {
    if (!u[slot]) {
      memcpy(a + 16 * slot, dg, 16);
      u[slot] = 1;
      Field(occ, slot) = Val_long(1);
      CAMLreturn(Val_long(0));
    }
    if (memcmp(a + 16 * slot, dg, 16) == 0) {
      long o = Long_val(Field(occ, slot));
      Field(occ, slot) = Val_long(o + 1);
      CAMLreturn(Val_long(o));
    }
    slot = (slot + 1) & mask;
  }
}

/* Phase 347: batch FTS build for a fresh
   single-column plain-unicode61 sync (see
   [sync_index_streaming] in duck_fts.ml).
   Profiling the 20k-doc shape: refresh ~80ms =
   fold decode ~5 + sync-pre (digest/seen/key)
   ~7 + add ~59 (timing-inflated) + encode/
   persist ~10; the pure C slices inside add
   (ascii_group ~11.5, build_resolve ~1.9,
   append_tail ~2) sum to ~15ms, so the rest is
   per-doc OCaml glue -- closures, plain-opts
   match, scratch sizing, three FFI calls and
   the scratch round-trip per doc -- plus miss
   handling and GC.  This stub processes up to
   256 buffered docs per call: mode 0 scans and
   groups each doc (the shared
   [duck_ascii_scan]), resolves distincts
   against the cell cache exactly as
   [ocaml_duck_build_resolve] does, records
   per-doc headers / token->distinct /
   distinct records / miss list / grow list in
   the caller's scratch, and appends nothing;
   the caller grows the listed cells
   ([posting_ensure_build]) and calls mode 1,
   which appends every cache-hit distinct's
   posting entry and fills positions.  Miss
   distincts (no cache entry) are listed for
   the caller, which materializes the token,
   resolves/creates the cell, fills the cache
   and appends through [ocaml_duck_append_miss]
   in doc order -- a token is consistently hit
   or miss within one batch (the cache only
   changes in the caller's miss pass), so
   per-cell entry order stays doc-ascending
   exactly as the per-doc path.  A doc with a
   non-ASCII fallback, over 1024 distincts, or
   over 8192 bytes stops the batch before it
   (mode 0 returns the processed count); the
   caller runs that doc through the ordinary
   [add_doc] and resumes with the rest, so
   unicode61/CJK semantics are the general
   path's exactly.  Scratch layout (int array,
   caller-allocated once per sync, bounded):
   meta[4] at 0 (processed, miss count, grow
   count, reserved); doc headers 256*4 at 4
   (nt, nd, tok_off, dist_off); token arena
   8192 at 1028; distinct records 8192*4 at
   9220 (lo, len | upper<<14 | count<<15, hash,
   cache slot or -1); miss list 8192*2 at
   41988 (doc, distinct); grow list 1024*2 at
   58372 (slot, extra words); total 60420.
   No OCaml allocation in either mode, so no
   GC can move the rooted arguments mid-call;
   cell layout is [p_token; p_buf; p_len;
   p_count] as in [ocaml_duck_append_tail].
   Returns the processed count (mode 0), 0
   (mode 1), -1 on a shape mismatch (nothing
   appended; mode 0 wrote only scratch), or
   -2 on an internal invariant break in mode 1
   (possibly partial appends; the caller
   failwiths rather than double-appending).
   Portable C99. */
#define DUCK_BATCH_HDR_OFF 4
#define DUCK_BATCH_TOK_OFF 1028
#define DUCK_BATCH_TOK_CAP 8192
#define DUCK_BATCH_DIST_OFF 9220
#define DUCK_BATCH_DIST_CAP 8192
#define DUCK_BATCH_MISS_OFF 41988
#define DUCK_BATCH_GROW_OFF 58372
#define DUCK_BATCH_SCRATCH_LEN 60420

CAMLprim value ocaml_duck_build_batch(value texts,
                                      value n_v,
                                      value base_did_v,
                                      value cache_tok,
                                      value cache_cell,
                                      value scratch,
                                      value mode_v) {
  CAMLparam5(texts, n_v, base_did_v, cache_tok,
             cache_cell);
  CAMLxparam2(scratch, mode_v);
  long n = Long_val(n_v);
  long base_did = Long_val(base_did_v);
  long mode = Long_val(mode_v);
  if (!Is_block(texts) || !Is_block(cache_tok) ||
      !Is_block(cache_cell) || !Is_block(scratch) ||
      n < 0 || n > 256 || base_did < 0 ||
      base_did > ((long)1 << 31) - 256 ||
      Wosize_val(texts) < (mlsize_t)n ||
      Wosize_val(cache_tok) != 1024 ||
      Wosize_val(cache_cell) != 1024 ||
      Wosize_val(scratch) < DUCK_BATCH_SCRATCH_LEN ||
      (mode != 0 && mode != 1))
    CAMLreturn(Val_long(mode == 0 ? -1 : -2));
  if (mode == 0) {
    long d_lo[1024];
    long d_len[1024];
    long d_hash[1024];
    long d_upper[1024];
    long d_count[1024];
    uint64_t d_pack[1024];
    long need_words[1024];
    long touched[1024];
    long n_touched = 0;
    for (long s = 0; s < 1024; s++) need_words[s] = 0;
    long tok_used = 0;
    long dist_used = 0;
    long miss_count = 0;
    long processed = 0;
    for (long doc = 0; doc < n; doc++) {
      value text = Field(texts, doc);
      long text_len = caml_string_length(text);
      if (text_len > 8192) break;
      /* worst-case arena need for this doc */
      if (tok_used + text_len / 2 + 1 >
              DUCK_BATCH_TOK_CAP ||
          dist_used + 1024 > DUCK_BATCH_DIST_CAP)
        break;
      long nt, nd, fallback;
      duck_ascii_scan(
          (const unsigned char *)Bytes_val(text),
          text_len, scratch,
          DUCK_BATCH_TOK_OFF + tok_used, d_lo, d_len,
          d_hash, d_upper, d_count, d_pack, &nt, &nd,
          &fallback);
      if (fallback != -1) break;
      const unsigned char *p =
          (const unsigned char *)Bytes_val(text);
      long hdr = DUCK_BATCH_HDR_OFF + 4 * doc;
      Field(scratch, hdr) = Val_long(nt);
      Field(scratch, hdr + 1) = Val_long(nd);
      Field(scratch, hdr + 2) = Val_long(tok_used);
      Field(scratch, hdr + 3) = Val_long(dist_used);
      for (long d = 0; d < nd; d++) {
        long lo = d_lo[d];
        long len = d_len[d];
        long h = d_hash[d];
        uint64_t uh = (uint64_t)h & 0x7fffffffffffffffULL;
        uint64_t mixed = uh ^ (uh >> 29);
        long slot = (long)(mixed & 1023);
        value cached = Field(cache_tok, slot);
        long hit = 0;
        if (caml_string_length(cached) == len &&
            len > 0) {
          const unsigned char *c =
              (const unsigned char *)Bytes_val(cached);
          long j = 0;
          while (j < len) {
            unsigned char a = p[lo + j];
            if (d_upper[d] && a >= 0x41 && a <= 0x5a)
              a += 32;
            if (a != c[j]) break;
            j++;
          }
          hit = (j == len);
        }
        long rec = DUCK_BATCH_DIST_OFF +
                   4 * (dist_used + d);
        Field(scratch, rec) = Val_long(lo);
        Field(scratch, rec + 1) =
            Val_long(len | (d_upper[d] << 14) |
                     (d_count[d] << 15));
        Field(scratch, rec + 2) = Val_long(h);
        if (hit) {
          Field(scratch, rec + 3) = Val_long(slot);
          if (need_words[slot] == 0)
            touched[n_touched++] = slot;
          need_words[slot] += 2 + d_count[d];
        } else {
          Field(scratch, rec + 3) = Val_long(-1);
          long m = DUCK_BATCH_MISS_OFF + 2 * miss_count;
          Field(scratch, m) = Val_long(doc);
          Field(scratch, m + 1) = Val_long(d);
          miss_count++;
        }
      }
      tok_used += nt;
      dist_used += nd;
      processed++;
    }
    long grow_count = 0;
    for (long t = 0; t < n_touched; t++) {
      long slot = touched[t];
      value cell = Field(cache_cell, slot);
      if (!Is_block(cell) || Wosize_val(cell) != 4 ||
          !Is_block(Field(cell, 1)))
        CAMLreturn(Val_long(-1));
      long p_len = Long_val(Field(cell, 2));
      long cap = (long)Wosize_val(Field(cell, 1));
      if (p_len < 0 || Long_val(Field(cell, 3)) < 0)
        CAMLreturn(Val_long(-1));
      if (p_len + need_words[slot] > cap) {
        long g = DUCK_BATCH_GROW_OFF + 2 * grow_count;
        Field(scratch, g) = Val_long(slot);
        Field(scratch, g + 1) =
            Val_long(need_words[slot]);
        grow_count++;
      }
    }
    Field(scratch, 0) = Val_long(processed);
    Field(scratch, 1) = Val_long(miss_count);
    Field(scratch, 2) = Val_long(grow_count);
    Field(scratch, 3) = Val_long(0);
    CAMLreturn(Val_long(processed));
  }
  /* mode 1: append cache-hit entries + positions.
     Validate every header/record/cell fit before
     writing anything. */
  long processed = Long_val(Field(scratch, 0));
  if (processed < 0 || processed > n)
    CAMLreturn(Val_long(-2));
  long slot_need[1024];
  long slot_touched[1024];
  long n_slot_touched = 0;
  for (long s = 0; s < 1024; s++) slot_need[s] = 0;
  for (long doc = 0; doc < processed; doc++) {
    long hdr = DUCK_BATCH_HDR_OFF + 4 * doc;
    long nt = Long_val(Field(scratch, hdr));
    long nd = Long_val(Field(scratch, hdr + 1));
    long tok_off = Long_val(Field(scratch, hdr + 2));
    long dist_off = Long_val(Field(scratch, hdr + 3));
    /* phase 350 audit: ordered bounds (no addition
       that a corrupt scratch value can wrap) */
    if (nt < 0 || nt > DUCK_BATCH_TOK_CAP ||
        nd < 0 || nd > 1024 ||
        tok_off < 0 || tok_off > DUCK_BATCH_TOK_CAP - nt ||
        dist_off < 0 ||
        dist_off > DUCK_BATCH_DIST_CAP - nd)
      CAMLreturn(Val_long(-2));
    for (long d = 0; d < nd; d++) {
      long rec = DUCK_BATCH_DIST_OFF + 4 * (dist_off + d);
      long packed = Long_val(Field(scratch, rec + 1));
      long count = packed >> 15;
      long slot = Long_val(Field(scratch, rec + 3));
      if (count < 0 || slot < -1 || slot >= 1024)
        CAMLreturn(Val_long(-2));
      if (slot >= 0) {
        value cell = Field(cache_cell, slot);
        if (!Is_block(cell) || Wosize_val(cell) != 4 ||
            !Is_block(Field(cell, 1)) ||
            Long_val(Field(cell, 2)) < 0 ||
            Long_val(Field(cell, 2)) >
                (long)Wosize_val(Field(cell, 1)) ||
            Long_val(Field(cell, 3)) < 0 ||
            Long_val(Field(cell, 3)) > ((long)1 << 30))
          CAMLreturn(Val_long(-2));
        if (slot_need[slot] == 0)
          slot_touched[n_slot_touched++] = slot;
        slot_need[slot] += 2 + count;
      }
    }
    /* phase 350 audit: the position fill below
       writes [count] slots per distinct; prove the
       arena really holds that many occurrences of
       each cache-hit distinct before writing, so a
       corrupt scratch cannot drive [cur] past the
       validated entry size */
    {
      long occ[1024];
      for (long d = 0; d < nd; d++) occ[d] = 0;
      for (long i = 0; i < nt; i++) {
        long d = Long_val(Field(
            scratch, DUCK_BATCH_TOK_OFF + tok_off + i));
        if (d < 0 || d >= nd) CAMLreturn(Val_long(-2));
        occ[d]++;
      }
      for (long d = 0; d < nd; d++) {
        long rec = DUCK_BATCH_DIST_OFF + 4 * (dist_off + d);
        long packed = Long_val(Field(scratch, rec + 1));
        long slot = Long_val(Field(scratch, rec + 3));
        if (slot >= 0 && occ[d] != (packed >> 15))
          CAMLreturn(Val_long(-2));
      }
    }
  }
  for (long t = 0; t < n_slot_touched; t++) {
    long slot = slot_touched[t];
    value cell = Field(cache_cell, slot);
    if (Long_val(Field(cell, 2)) + slot_need[slot] >
        (long)Wosize_val(Field(cell, 1)))
      CAMLreturn(Val_long(-2));
  }
  for (long doc = 0; doc < processed; doc++) {
    long hdr = DUCK_BATCH_HDR_OFF + 4 * doc;
    long nt = Long_val(Field(scratch, hdr));
    long nd = Long_val(Field(scratch, hdr + 1));
    long tok_off = Long_val(Field(scratch, hdr + 2));
    long dist_off = Long_val(Field(scratch, hdr + 3));
    long cur[1024];
    value bufs[1024];
    for (long d = 0; d < nd; d++) {
      long rec = DUCK_BATCH_DIST_OFF + 4 * (dist_off + d);
      long packed = Long_val(Field(scratch, rec + 1));
      long count = packed >> 15;
      long slot = Long_val(Field(scratch, rec + 3));
      if (slot < 0) {
        cur[d] = -1;
        bufs[d] = Val_unit;
        continue;
      }
      value cell = Field(cache_cell, slot);
      value buf = Field(cell, 1);
      long base = Long_val(Field(cell, 2));
      long size = 2 + count;
      Field(buf, base) =
          Val_long((base_did + doc) | (size << 31));
      Field(buf, base + 1) = Val_long(count << 31);
      Field(cell, 2) = Val_long(base + size);
      Field(cell, 3) =
          Val_long(Long_val(Field(cell, 3)) + 1);
      bufs[d] = buf;
      cur[d] = base + 2;
    }
    for (long i = 0; i < nt; i++) {
      long d = Long_val(Field(
          scratch, DUCK_BATCH_TOK_OFF + tok_off + i));
      if (cur[d] >= 0) {
        Field(bufs[d], cur[d]) = Val_long(i);
        cur[d]++;
      }
    }
  }
  CAMLreturn(Val_long(0));
}

CAMLprim value ocaml_duck_build_batch_bc(value *argv,
                                         int argn) {
  (void)argn;
  return ocaml_duck_build_batch(argv[0], argv[1], argv[2],
                                argv[3], argv[4], argv[5],
                                argv[6]);
}

/* Phase 347: append one cache-miss distinct's
   posting entry after the caller resolved its
   cell (see [ocaml_duck_build_batch]).
   [scratch]/[tok_off]/[nt] name the doc's
   token->distinct arena slice; positions are
   the indices whose distinct is [d], ascending.
   Validates shape, capacity and the position
   count before writing; -1 writes nothing and
   the caller appends through its OCaml loop
   exactly.  No allocation.  Portable C99. */
CAMLprim value ocaml_duck_append_miss(value cell,
                                      value did_v,
                                      value scratch,
                                      value tok_off_v,
                                      value nt_v,
                                      value d_v,
                                      value count_v) {
  CAMLparam5(cell, did_v, scratch, tok_off_v, nt_v);
  CAMLxparam2(d_v, count_v);
  long did = Long_val(did_v);
  long tok_off = Long_val(tok_off_v);
  long nt = Long_val(nt_v);
  long d = Long_val(d_v);
  long count = Long_val(count_v);
  /* phase 350 audit: ordered bounds throughout --
     no addition a corrupt argument can wrap past
     the capacity checks; [did]/[count] also stay
     inside the packed-header fields */
  if (!Is_block(cell) || Wosize_val(cell) != 4 ||
      !Is_block(scratch) || !Is_block(Field(cell, 1)) ||
      Long_val(Field(cell, 3)) > ((long)1 << 30) ||
      did < 0 || did >= ((long)1 << 31) ||
      tok_off < 0 || nt < 0 || nt > DUCK_BATCH_TOK_CAP ||
      d < 0 || d >= 1024 || count < 0 || count > nt ||
      tok_off > (long)Wosize_val(scratch) -
                    DUCK_BATCH_TOK_OFF - nt ||
      Long_val(Field(cell, 2)) < 0 ||
      Long_val(Field(cell, 3)) < 0 ||
      Long_val(Field(cell, 2)) >
          (long)Wosize_val(Field(cell, 1)) - 2 - count)
    CAMLreturn(Val_long(-1));
  long seen = 0;
  for (long i = 0; i < nt; i++)
    if (Long_val(Field(scratch,
                       DUCK_BATCH_TOK_OFF + tok_off + i)) ==
        d)
      seen++;
  if (seen != count) CAMLreturn(Val_long(-1));
  value buf = Field(cell, 1);
  long base = Long_val(Field(cell, 2));
  long size = 2 + count;
  Field(buf, base) = Val_long(did | (size << 31));
  Field(buf, base + 1) = Val_long(count << 31);
  long cur = base + 2;
  for (long i = 0; i < nt; i++)
    if (Long_val(Field(scratch,
                       DUCK_BATCH_TOK_OFF + tok_off + i)) ==
        d)
      Field(buf, cur++) = Val_long(i);
  Field(cell, 2) = Val_long(base + size);
  Field(cell, 3) = Val_long(Long_val(Field(cell, 3)) + 1);
  CAMLreturn(Val_long(0));
}

CAMLprim value ocaml_duck_append_miss_bc(value *argv,
                                         int argn) {
  (void)argn;
  return ocaml_duck_append_miss(argv[0], argv[1], argv[2],
                                argv[3], argv[4], argv[5],
                                argv[6]);
}

/* Phase 310: monotonic clock seconds for every
   interval/deadline in the duck layer (idle exit,
   lock waits, group-commit contention window,
   client/helper deadlines).  Wall-clock jumps must
   not stretch or shrink those bounds: a rollback
   previously kept an idle daemon (and a sealed
   plaintext work file) alive indefinitely and a
   forward jump fired idle exit / lock timeouts
   early.  Returns -1 where no monotonic source is
   available; the OCaml wrapper falls back to
   gettimeofday there (bound documented). */
#if defined(__unix__) || defined(__APPLE__)
#include <time.h>
#endif
CAMLprim value ocaml_duck_monotonic_now(value unit) {
  CAMLparam1(unit);
#if defined(__unix__) || defined(__APPLE__)
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) == 0)
    CAMLreturn(caml_copy_double((double)ts.tv_sec +
                                (double)ts.tv_nsec / 1e9));
#endif
  (void)unit;
  CAMLreturn(caml_copy_double(-1.0));
}

/* Phase 348: FFI+C fourth knife -- row_list frame
   encode/measure batching.  Profile on synthetic
   20000 rows (warm, median): row_list measure fold
   ~2.1ms + encode fold ~6.9ms was the largest warm
   CPU block left (checkpoint snapshot total ~4.0ms
   including write+fsync, warm fold count ~0.12ms,
   aggregate ~2.1ms, keyed lookup ~5.9us internal
   under the IPC floor).  The OCaml encode allocated
   one "T"^body string per cell plus Buffer copies.
   These stubs traverse a batch of rows (cell list
   list) once in C: measure sums the exact wire
   bytes (u32 length + N / I<decimal> / T<text> per
   cell, byte-identical to cell_to_field +
   put_field), encode writes them into a caller
   Bytes at an offset.  encode_fields does the same
   for a plain string list (encode_frame).  Zero
   OCaml allocation in all three stubs, parameters
   CAMLparam-rooted, no value is held across an
   allocation (there is none), shapes are fully
   validated (list cons tag/size, Null constant,
   Int custom int64, Text string) and any mismatch,
   overflow or insufficient capacity returns -1
   before the caller commits to the result; encode
   may have written a prefix on -1, which the caller
   discards and overwrites via the exact OCaml
   fallback.  OPENCODE_DUCK_ROWLIST_C=off rolls back
   to the per-cell OCaml path. */
static int duck_cell_wire_len(value cell, int64_t *out) {
  if (!Is_block(cell)) {
    if (cell != Val_int(0)) return -1; /* Null */
    *out = 4 + 1;
    return 0;
  }
  if (Tag_val(cell) == 0) { /* Int of int64 */
    if (Wosize_val(cell) != 1) return -1;
    value v = Field(cell, 0);
    if (!Is_block(v) || Tag_val(v) != Custom_tag) return -1;
    int64_t x = Int64_val(v);
    uint64_t u = x < 0 ? (uint64_t)(-(x + 1)) + 1 : (uint64_t)x;
    int nd = 1;
    while (u >= 10) { u /= 10; nd++; }
    *out = 4 + 1 + nd + (x < 0 ? 1 : 0);
    return 0;
  }
  if (Tag_val(cell) == 1) { /* Text of string */
    if (Wosize_val(cell) != 1) return -1;
    value s = Field(cell, 0);
    if (!Is_block(s) || Tag_val(s) != String_tag) return -1;
    *out = 4 + 1 + (int64_t)caml_string_length(s);
    return 0;
  }
  return -1;
}

static int duck_is_cons(value v) {
  return Is_block(v) && Tag_val(v) == 0 && Wosize_val(v) == 2;
}

CAMLprim value ocaml_duck_measure_cells_batch(value rows_v) {
  CAMLparam1(rows_v);
  int64_t total = 0;
  value rows = rows_v;
  while (duck_is_cons(rows)) {
    value row = Field(rows, 0);
    rows = Field(rows, 1);
    while (duck_is_cons(row)) {
      value cell = Field(row, 0);
      row = Field(row, 1);
      int64_t len = 0;
      if (duck_cell_wire_len(cell, &len) != 0)
        CAMLreturn(Val_long(-1));
      total += len;
      if (total > (int64_t)1 << 30) CAMLreturn(Val_long(-1));
    }
    if (row != Val_int(0)) CAMLreturn(Val_long(-1));
  }
  if (rows != Val_int(0)) CAMLreturn(Val_long(-1));
  CAMLreturn(Val_long((long)total));
}

static void duck_put_u32(unsigned char *buf, int64_t n) {
  buf[0] = (unsigned char)((n >> 24) & 0xff);
  buf[1] = (unsigned char)((n >> 16) & 0xff);
  buf[2] = (unsigned char)((n >> 8) & 0xff);
  buf[3] = (unsigned char)(n & 0xff);
}

CAMLprim value ocaml_duck_encode_cells_batch(value rows_v,
                                             value buf_v,
                                             value off_v) {
  CAMLparam3(rows_v, buf_v, off_v);
  if (!Is_block(buf_v) || Tag_val(buf_v) != String_tag)
    CAMLreturn(Val_long(-1));
  unsigned char *buf = (unsigned char *)Bytes_val(buf_v);
  int64_t cap = (int64_t)caml_string_length(buf_v);
  int64_t pos = (int64_t)Long_val(off_v);
  if (pos < 0 || pos > cap) CAMLreturn(Val_long(-1));
  int64_t start = pos;
  value rows = rows_v;
  while (duck_is_cons(rows)) {
    value row = Field(rows, 0);
    rows = Field(rows, 1);
    while (duck_is_cons(row)) {
      value cell = Field(row, 0);
      row = Field(row, 1);
      int64_t len = 0;
      if (duck_cell_wire_len(cell, &len) != 0)
        CAMLreturn(Val_long(-1));
      if (len > cap - pos) CAMLreturn(Val_long(-1));
      duck_put_u32(buf + pos, len - 4);
      pos += 4;
      if (!Is_block(cell)) {
        buf[pos++] = 'N';
      } else if (Tag_val(cell) == 0) {
        int64_t x = Int64_val(Field(cell, 0));
        uint64_t u =
            x < 0 ? (uint64_t)(-(x + 1)) + 1 : (uint64_t)x;
        char digits[24];
        int nd = 0;
        do {
          digits[nd++] = (char)('0' + (u % 10));
          u /= 10;
        } while (u > 0);
        buf[pos++] = 'I';
        if (x < 0) buf[pos++] = '-';
        while (nd > 0) buf[pos++] = (unsigned char)digits[--nd];
      } else {
        value s = Field(cell, 0);
        int64_t slen = (int64_t)caml_string_length(s);
        buf[pos++] = 'T';
        memcpy(buf + pos, Bytes_val(s), (size_t)slen);
        pos += slen;
      }
    }
    if (row != Val_int(0)) CAMLreturn(Val_long(-1));
  }
  if (rows != Val_int(0)) CAMLreturn(Val_long(-1));
  CAMLreturn(Val_long((long)(pos - start)));
}

CAMLprim value ocaml_duck_encode_fields(value fields_v,
                                        value buf_v,
                                        value off_v) {
  CAMLparam3(fields_v, buf_v, off_v);
  if (!Is_block(buf_v) || Tag_val(buf_v) != String_tag)
    CAMLreturn(Val_long(-1));
  unsigned char *buf = (unsigned char *)Bytes_val(buf_v);
  int64_t cap = (int64_t)caml_string_length(buf_v);
  int64_t pos = (int64_t)Long_val(off_v);
  if (pos < 0 || pos > cap) CAMLreturn(Val_long(-1));
  int64_t start = pos;
  value fields = fields_v;
  while (duck_is_cons(fields)) {
    value f = Field(fields, 0);
    fields = Field(fields, 1);
    if (!Is_block(f) || Tag_val(f) != String_tag)
      CAMLreturn(Val_long(-1));
    int64_t len = (int64_t)caml_string_length(f);
    if (len > cap - pos - 4) CAMLreturn(Val_long(-1));
    duck_put_u32(buf + pos, len);
    pos += 4;
    memcpy(buf + pos, Bytes_val(f), (size_t)len);
    pos += len;
  }
  if (fields != Val_int(0)) CAMLreturn(Val_long(-1));
  CAMLreturn(Val_long((long)(pos - start)));
}

/* Phase 349: FFI+C fifth knife -- cold fold segment
   decode batching.  Profile on synthetic 20000 rows
   (fresh load, fold once, median): collecting fold
   ~7.7ms = frame verify ~1.8ms (16KiB reads ~0.8 +
   lane64 feed ~1.0) + decode re-read ~0.8ms + cell
   decode/alloc ~2.5ms + collecting rows/spans and
   deliver ~2.6ms; streaming fold ~5.1ms (no
   collecting slice); aggregate consumer ~0ms;
   load/directory ~1.0ms outside the fold.  This stub
   decodes a batch of complete compact ('S') rows
   from the caller's current stream window directly
   into OCaml cell lists, replacing the per-row
   uvarint byte-closure plus fast-decode closure
   traffic.  It stops the batch before any row that
   does not decode cleanly and exactly inside the
   window (row crossing the window, varint overflow,
   row length over bound, bad cell tag, cell over
   bound, cell crossing the row bound, trailing
   bytes inside the row): the caller then redoes
   that one row through the exact OCaml path, so
   corrupt shapes raise the historical messages in
   the historical order (good prefix rows are
   delivered first, exactly as the streaming form
   delivered them before the corrupt row).  A row
   whose cells were partly built when an anomaly is
   found is discarded whole; nothing is delivered
   twice and no partial row escapes.
   GC audit (phase274/345-348 class): this stub DOES
   allocate (strings, int64 boxes, cell/cons blocks,
   result tuple), so every value held across an
   allocation is CAMLparam/CAMLlocal-rooted (buf,
   desc, rows_out, cells, cell, tmp, cons, result);
   all source positions are byte offsets, never
   pointers into [buf], and the source base is
   recomputed from the rooted [buf] after each
   allocation because a GC may move it; heap fields
   are written with Store_field (caml_modify) so
   young-to-major and promoted-cons mutation in the
   in-place list reversals keep the remembered set
   exact; [desc] receives only immediates and
   [rows_out] row pointers via Store_field.  The
   batch is bounded by the caller's window (fold
   256KiB, other callers 16KiB)
   and row cap, so allocation per call is bounded
   by the window shape; no scratch is retained.
   Returns (row count, bytes consumed from [off]);
   rows_out[i] receives row i (a caller-preallocated
   array, so no per-row cons is allocated) and
   desc[2i]/desc[2i+1] receive row i's payload start
   relative to [off] and its length.
   Any shape mismatch returns (0, 0) and the
   caller falls back.  OPENCODE_DUCK_SEGDECODE_C=off
   rolls back to the per-row OCaml path. */
static value duck_reverse_list(value list) {
  value prev = Val_int(0);
  while (Is_block(list)) {
    value next = Field(list, 1);
    Store_field(list, 1, prev);
    prev = list;
    list = next;
  }
  return prev;
}

CAMLprim value ocaml_duck_segment_decode_batch(
    value buf, value off_v, value avail_v, value n_cols_v,
    value max_rows_v, value desc, value rows_out,
    value max_cell_v, value max_record_v) {
  CAMLparam5(buf, off_v, avail_v, n_cols_v, max_rows_v);
  CAMLxparam4(desc, rows_out, max_cell_v, max_record_v);
  CAMLlocal4(cells, cell, tmp, cons);
  CAMLlocal1(result);
  cells = Val_int(0);
  cell = Val_int(0);
  tmp = Val_int(0);
  cons = Val_int(0);
  long off = Long_val(off_v);
  long avail = Long_val(avail_v);
  long n_cols = Long_val(n_cols_v);
  long max_rows = Long_val(max_rows_v);
  long max_cell = Long_val(max_cell_v);
  long max_record = Long_val(max_record_v);
  long count = 0;
  long pos = off;
  if (Is_block(buf) && Tag_val(buf) == String_tag &&
      Is_block(desc) && Tag_val(desc) == 0 &&
      Is_block(rows_out) && Tag_val(rows_out) == 0 &&
      off >= 0 &&
      avail >= 0 && n_cols >= 0 && max_rows > 0 &&
      max_cell >= 0 && max_cell <= ((long)1 << 30) &&
      max_record >= 0 && max_record <= ((long)1 << 30) &&
      off <= (long)caml_string_length(buf) &&
      avail <= (long)caml_string_length(buf) - off) {
    /* phase 350 audit: ordered bounds and sane
       caps, so [off + avail] / [max_record + 1] /
       [max_cell + 1] cannot wrap on corrupt args;
       a mismatch returns (0, 0) and the caller
       redoes the row in OCaml exactly */
    long desc_cap = (long)Wosize_val(desc) / 2;
    if (max_rows > desc_cap) max_rows = desc_cap;
    if (max_rows > (long)Wosize_val(rows_out))
      max_rows = (long)Wosize_val(rows_out);
    long end = off + avail;
    long cap = max_record + 1;
    while (count < max_rows) {
      /* row length uvarint, mirroring the OCaml
         [uvarint] saturation and overflow shape;
         any anomaly stops the batch before this row */
      long p = pos;
      long acc = 0;
      long shift = 0;
      int bad = 0;
      for (;;) {
        if (p >= end) { bad = 1; break; }
        unsigned char b =
            ((unsigned char *)Bytes_val(buf))[p++];
        if (shift > 63 || (shift == 63 && b > 1)) {
          bad = 1;
          break;
        }
        if (acc >= cap || shift >= 31)
          acc = cap;
        else {
          acc |= (long)(b & 0x7f) << shift;
          if (acc > cap) acc = cap;
        }
        if ((b & 0x80) == 0) break;
        shift += 7;
      }
      if (bad) break;
      long len = acc;
      if (len > max_record) break;
      long row_start = p;
      long row_end = p + len;
      if (row_end > end) break;
      cells = Val_int(0);
      long q = row_start;
      int ok = 1;
      for (long c = 0; c < n_cols; c++) {
        if (q >= row_end) { ok = 0; break; }
        unsigned char tag =
            ((unsigned char *)Bytes_val(buf))[q++];
        if (tag == 0) {
          cell = Val_int(0); /* Null */
        } else if (tag >= 1 && tag <= 8) {
          if (q + tag > row_end) { ok = 0; break; }
          const unsigned char *src =
              (unsigned char *)Bytes_val(buf) + q;
          uint64_t u = 0;
          for (int k = 0; k < tag; k++)
            u = (u << 8) | src[k];
          int64_t v;
          if (tag < 8 && src[0] >= 128)
            v = (int64_t)u - (int64_t)(1ULL << (8 * tag));
          else
            v = (int64_t)u;
          q += tag;
          tmp = caml_copy_int64(v);
          cell = caml_alloc_small(1, 0); /* Int */
          Store_field(cell, 0, tmp);
        } else if (tag == 9 || tag >= 16) {
          long n;
          if (tag >= 16) {
            n = tag - 16;
          } else {
            long tacc = 0;
            long tshift = 0;
            long tcap = max_cell + 1;
            n = -1;
            for (;;) {
              if (q >= row_end) break;
              unsigned char b =
                  ((unsigned char *)Bytes_val(buf))[q++];
              if (tshift > 63 || (tshift == 63 && b > 1))
                break;
              if (tacc >= tcap || tshift >= 31)
                tacc = tcap;
              else {
                tacc |= (long)(b & 0x7f) << tshift;
                if (tacc > tcap) tacc = tcap;
              }
              if ((b & 0x80) == 0) { n = tacc; break; }
              tshift += 7;
            }
            if (n < 0 || n > max_cell) { ok = 0; break; }
          }
          if (q + n > row_end) { ok = 0; break; }
          tmp = caml_alloc_string(n);
          memcpy(Bytes_val(tmp),
                 (unsigned char *)Bytes_val(buf) + q,
                 (size_t)n);
          q += n;
          cell = caml_alloc_small(1, 1); /* Text */
          Store_field(cell, 0, tmp);
        } else {
          ok = 0;
          break;
        }
        cons = caml_alloc_small(2, 0);
        Store_field(cons, 0, cell);
        Store_field(cons, 1, cells);
        cells = cons;
      }
      if (!ok || q != row_end) break;
      cell = duck_reverse_list(cells);
      Store_field(rows_out, count, cell);
      Field(desc, 2 * count) = Val_long(row_start - off);
      Field(desc, 2 * count + 1) = Val_long(len);
      count++;
      pos = row_end;
    }
  }
  result = caml_alloc_small(2, 0);
  Store_field(result, 0, Val_long(count));
  Store_field(result, 1, Val_long(pos - off));
  CAMLreturn(result);
}

CAMLprim value ocaml_duck_segment_decode_batch_bc(
    value *argv, int argn) {
  (void)argn;
  return ocaml_duck_segment_decode_batch(
      argv[0], argv[1], argv[2], argv[3], argv[4], argv[5],
      argv[6], argv[7], argv[8]);
}
