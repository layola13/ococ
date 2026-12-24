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
