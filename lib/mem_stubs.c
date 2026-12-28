/* glibc malloc tuning for low-memory hosts (see Gc_policy).

   The OCaml 4.14 major heap grows in chunks that the runtime gets
   from malloc. glibc's dynamic mmap threshold rises to the size of
   the largest chunk freed so far, so after the first compaction
   frees a heap chunk, later chunks land in an arena (brk or a
   per-thread 64MB arena heap) instead of their own mmap, and a
   later compaction that frees them only returns pages when they
   happen to sit at the arena top. A fixed threshold keeps every
   heap chunk in its own mapping, so freeing it unmaps it. Fewer
   arenas cap the per-thread arena reservations and the fragmented
   small-object pages they hold. */
/* Windows (mingw): neither __GLIBC__ nor __linux__ is defined, so
   every entry point below is already a no-op returning false/0.
   No _WIN32 code needed; keep it that way. */
#include <caml/mlvalues.h>

/* Lite embedded runtime parameter: OCaml 4.14's ocamlopt has no
   -runtime-param (that arrived later), so set OCAMLRUNPARAM from a
   constructor, which runs before main/caml_startup allocates the
   initial major heap. h=16384 (128k words initial heap instead of
   the default) measured idle anon/RSS -~510kB: one fewer ~512kB
   heap chunk stays resident for the process lifetime. A user
   OCAMLRUNPARAM wins: an explicit h= is respected, other params
   get h= appended. OPENCODE_NO_LITE_RUNTIME_PARAM=1 opts out
   (A/B measurement). Linux/macOS only; other platforms keep the
   runtime default heap. */
#if defined(__linux__) || defined(__APPLE__)
#include <stdlib.h>
#include <string.h>
__attribute__((constructor)) static void lite_runtime_param(void) {
  const char *opt_out = getenv("OPENCODE_NO_LITE_RUNTIME_PARAM");
  if (opt_out && strcmp(opt_out, "1") == 0) return;
  const char *cur = getenv("OCAMLRUNPARAM");
  if (!cur || !*cur) {
    setenv("OCAMLRUNPARAM", "h=16384", 1);
    return;
  }
  /* explicit h= anywhere in the comma list: respect it */
  for (const char *p = cur; *p; p++) {
    if ((*p == 'h' || *p == 'H') && p[1] == '=' &&
        (p == cur || p[-1] == ','))
      return;
  }
  size_t len = strlen(cur);
  char *merged = malloc(len + sizeof(",h=16384"));
  if (!merged) return;
  memcpy(merged, cur, len);
  memcpy(merged + len, ",h=16384", sizeof(",h=16384"));
  setenv("OCAMLRUNPARAM", merged, 1);
  free(merged);
}
#endif
#if defined(__GLIBC__)
#include <malloc.h>
#endif

CAMLprim value ocaml_opencode_malloc_tune(value mmap_threshold,
                                          value arena_max) {
#if defined(__GLIBC__)
  if (Long_val(mmap_threshold) > 0)
    mallopt(M_MMAP_THRESHOLD, (int)Long_val(mmap_threshold));
  if (Long_val(arena_max) > 0) mallopt(M_ARENA_MAX, (int)Long_val(arena_max));
  return Val_true;
#else
  /* bionic included: no mallopt tuning, heap chunks unmap on free */
  (void)mmap_threshold;
  (void)arena_max;
  return Val_false;
#endif
}

CAMLprim value ocaml_opencode_malloc_trim(value unit) {
  (void)unit;
#if defined(__GLIBC__)
  return Val_bool(malloc_trim(0));
#else
  /* bionic included: no malloc_trim, nothing to trim */
  return Val_false;
#endif
}

/* Drop this process's page-table entries for executable file
   mappings (the binary's text segment, which also holds rodata and
   the .rela.dyn of a PIE --
   ~7 MB read once by ld.so at exec -- and shared libraries' text).
   Those pages are clean copies of the file: dropping them is what
   kernel reclaim would do under pressure, the next touch refaults
   them from the page cache (a minor fault). Writable mappings are
   never touched (MADV_DONTNEED would discard private
   modifications). Returns the bytes advised. Linux only. */
#if defined(__linux__)
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#endif

CAMLprim value ocaml_opencode_trim_file_text(value unit) {
  (void)unit;
#if defined(__linux__)
  FILE *f = fopen("/proc/self/maps", "r");
  if (f == NULL) return Val_long(0);
  char line[4096];
  long total = 0;
  while (fgets(line, sizeof line, f) != NULL) {
    unsigned long lo, hi, off;
    char perms[8];
    unsigned int major, minor;
    unsigned long inode;
    int path_at = 0;
    if (sscanf(line, "%lx-%lx %7s %lx %x:%x %lu %n", &lo, &hi, perms, &off,
               &major, &minor, &inode, &path_at) < 7)
      continue;
    /* r-xp only: a read-only non-executable mapping can be a RELRO
       region whose pages were relocated (private, dirty) before
       mprotect; executable mappings are never written */
    if (inode == 0 || strcmp(perms, "r-xp") != 0) continue;
    if (line[path_at] != '/') continue;
    if (madvise((void *)lo, hi - lo, MADV_DONTNEED) == 0) total += (long)(hi - lo);
  }
  fclose(f);
  return Val_long(total);
#else
  return Val_long(0);
#endif
}

/* The binary's own private file mappings that are not executable
   (.data, .rodata/.data.rel.ro and, non-PIE, the static OCaml data):
   drop only the pages that are still clean file pages -- present and
   reported file-backed by /proc/self/pagemap (bit 61). A page this
   process ever wrote is an anonymous COW copy (bit 61 clear) and is
   left alone. Runs with the OCaml runtime lock held, so no OCaml
   thread writes in between; a never-written page of the binary that
   a C thread outside the runtime would write in the microseconds
   between the pagemap read and the madvise is the only window.
   Returns the bytes dropped. Linux only. */
#if defined(__linux__)
#include <fcntl.h>
#include <stdint.h>
#include <unistd.h>
#endif

CAMLprim value ocaml_opencode_trim_file_data(value unit) {
  (void)unit;
#if defined(__linux__)
  char exe[4096];
  ssize_t exe_len = readlink("/proc/self/exe", exe, sizeof exe - 1);
  if (exe_len <= 0) return Val_long(0);
  exe[exe_len] = '\0';
  FILE *f = fopen("/proc/self/maps", "r");
  if (f == NULL) return Val_long(0);
  int pm = open("/proc/self/pagemap", O_RDONLY);
  if (pm < 0) {
    fclose(f);
    return Val_long(0);
  }
  long page = sysconf(_SC_PAGESIZE);
  char line[4096 + 256];
  long total = 0;
  uint64_t ent[512];
  while (fgets(line, sizeof line, f) != NULL) {
    unsigned long lo, hi, off;
    char perms[8];
    unsigned int major, minor;
    unsigned long inode;
    int path_at = 0;
    if (sscanf(line, "%lx-%lx %7s %lx %x:%x %lu %n", &lo, &hi, perms, &off,
               &major, &minor, &inode, &path_at) < 7)
      continue;
    if (inode == 0 || perms[3] != 'p' || perms[2] == 'x') continue;
    char *path = line + path_at;
    size_t pl = strlen(path);
    while (pl > 0 && (path[pl - 1] == '\n' || path[pl - 1] == ' ')) path[--pl] = '\0';
    if (strcmp(path, exe) != 0) continue;
    unsigned long run_lo = 0, a = lo;
    while (a < hi) {
      unsigned long n = (hi - a) / (unsigned long)page;
      if (n > 512) n = 512;
      off_t at = (off_t)(a / (unsigned long)page) * 8;
      ssize_t got = pread(pm, ent, n * 8, at);
      if (got <= 0) break;
      n = (unsigned long)got / 8;
      for (unsigned long i = 0; i < n; i++, a += (unsigned long)page) {
        int clean_file = (ent[i] >> 63) & 1 && (ent[i] >> 61) & 1;
        if (clean_file) {
          if (run_lo == 0) run_lo = a;
        } else if (run_lo != 0) {
          if (madvise((void *)run_lo, a - run_lo, MADV_DONTNEED) == 0)
            total += (long)(a - run_lo);
          run_lo = 0;
        }
      }
    }
    if (run_lo != 0 && a > run_lo) {
      if (madvise((void *)run_lo, a - run_lo, MADV_DONTNEED) == 0)
        total += (long)(a - run_lo);
    }
  }
  close(pm);
  fclose(f);
  return Val_long(total);
#else
  return Val_long(0);
#endif
}

/* Shrink the OCaml runtime's frame-descriptor hash table.
 *
 * init_frame_descriptors (OCaml 4.14 runtime) sizes the table at
 * the smallest power of two >= 2x the descriptor count and zeroes
 * every bucket, so the whole table stays resident for the life of
 * the process: 159,562 descriptors -> 524,288 buckets = 4 MiB of
 * anon RSS at load factor 0.30 (lite-split-10M idle profile,
 * docs/LITE-STAGE0.md). The GC stack scanner and backtraces look
 * descriptors up by return address with linear probing, so the
 * same entries fit a table half the size at load ~0.61.
 *
 * This rebuilds the table at the smallest power of two keeping
 * load <= 0.65, using the runtime's own hash ((retaddr >> 3) &
 * mask, caml/stack.h Hash_retaddr), verifies every entry is
 * findable in the new table, then swaps caml_frame_descriptors /
 * caml_frame_descriptors_mask and frees the old table. Measured
 * anon RSS -2.00 MiB on the lite build.
 *
 * Guards, all fail-silent (return 0, original table untouched):
 * - compile time: only OCaml 4.14.1 exactly (the pinned runtime;
 *   the table layout/hash are runtime internals) on Linux/macOS;
 *   Windows and other versions are a no-op;
 * - link time: the runtime globals are weak references, so a
 *   bytecode/custom-runtime link without them resolves to NULL
 *   instead of failing to link;
 * - run time: table present, size a sane power of two, every
 *   entry aligned with a nonzero retaddr, the smaller table
 *   really is smaller by >= 256 KiB, calloc succeeds, and the
 *   post-insert lookup verification passes.
 *
 * The new table comes from calloc, not a raw mmap: if Dynlink
 * later registers more frametables the runtime rebuilds this
 * table and frees the old pointer, which must stay a malloc
 * pointer. (This app does not use Dynlink -- plugins are
 * out-of-process -- but the table must not become a trap if that
 * changes.) After malloc_tune's 64 KiB mmap threshold the calloc
 * is mmap-backed anyway, and freeing the old table returns its
 * pages to the OS; call this only after malloc_tune, or freeing
 * 4 MiB raises glibc's dynamic mmap threshold and later heap
 * chunks land in the brk arena.
 *
 * Called from Gc_policy.configure on the main thread before
 * Cli.run, with the runtime lock held and no other OCaml thread
 * started yet, so no stack scan can observe the swap. Idempotent:
 * a second call finds the table already at load > 0.5 and the
 * next size down would not fit, so it no-ops.
 * Returns bytes saved. */
#if (defined(__linux__) || defined(__APPLE__))
#include <caml/version.h>
#if OCAML_VERSION == 41401
#define OCC_FRAME_SHRINK 1
#endif
#endif

#ifdef OCC_FRAME_SHRINK
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Only the first field of frame_descr (caml/stack.h) is read. */
typedef struct {
  uintptr_t retaddr;
} occ_frame_descr;

static uintptr_t occ_frame_sort_mask;
static int occ_frame_descr_cmp(const void *a, const void *b) {
  uintptr_t ha = ((*(occ_frame_descr *const *)a)->retaddr >> 3) &
                 occ_frame_sort_mask;
  uintptr_t hb = ((*(occ_frame_descr *const *)b)->retaddr >> 3) &
                 occ_frame_sort_mask;
  return (ha > hb) - (ha < hb);
}

extern occ_frame_descr **caml_frame_descriptors
    __attribute__((weak));
extern uintptr_t caml_frame_descriptors_mask __attribute__((weak));
#endif

CAMLprim value ocaml_opencode_shrink_frame_descriptors(value unit) {
  (void)unit;
#ifdef OCC_FRAME_SHRINK
  /* OCC_FRAME_SHRINK_DEBUG=1: one stderr line with the table
     geometry / abort reason (the shrink is otherwise silent). */
  int dbg = getenv("OCC_FRAME_SHRINK_DEBUG") != NULL &&
            strcmp(getenv("OCC_FRAME_SHRINK_DEBUG"), "1") == 0;
  if (&caml_frame_descriptors == NULL ||
      &caml_frame_descriptors_mask == NULL)
    return Val_long(0);
  occ_frame_descr **old = caml_frame_descriptors;
  uintptr_t old_mask = caml_frame_descriptors_mask;
  if (old == NULL) return Val_long(0);
  uintptr_t old_size = old_mask + 1;
  /* power of two, sane bounds (mask+1 must not wrap) */
  if (old_size < 4096 || old_size > ((uintptr_t)1 << 26) ||
      (old_size & (old_size - 1)) != 0)
    return Val_long(0);
  uintptr_t count = 0;
  for (uintptr_t i = 0; i < old_size; i++) {
    occ_frame_descr *d = old[i];
    if (d == NULL) continue;
    if (((uintptr_t)d & (sizeof(void *) - 1)) != 0 || d->retaddr == 0)
      return Val_long(0);
    count++;
  }
  if (count == 0) return Val_long(0);
  if (dbg)
    fprintf(stderr, "frame_shrink: count=%lu old=%lu\n",
            (unsigned long)count, (unsigned long)old_size);
  /* Smallest power of two with load <= 0.65. Stage3 tried 0.90
     (116,763 descriptors -> 131,072 buckets = 1 MiB, anon
     -972kB measured) and it backfired: hash clustering makes
     the average successful probe 113 buckets, every probe
     dereferences a descriptor scattered across the 4.5 MiB of
     frametables in .data, so GC stack scans faulted ~1.8 MiB
     of frametable file pages into the idle working set --
     net RSS +~0.9 MiB, and `opencode models` ran ~25% slower.
     Do not raise this without re-measuring both. The verify
     pass bounds the worst probe: pathological clustering
     aborts the shrink. */
  uintptr_t new_size = 1024;
  while (count * 20 > new_size * 13) new_size <<= 1;
  if (new_size >= old_size) return Val_long(0);
  uintptr_t saved = (old_size - new_size) * sizeof(void *);
  if (saved < 256 * 1024) return Val_long(0);
  occ_frame_descr **tab = calloc(new_size, sizeof(void *));
  if (tab == NULL) return Val_long(0);
  uintptr_t new_mask = new_size - 1;
  /* Insert in hash order: at load ~0.89 the occupied set is the
     same whatever the order, but which descriptor sits where in
     a cluster is not -- hash-order insertion puts each entry as
     close to its hash bucket as the cluster allows (measured
     max probe 1171 -> 623 at load 0.89; average is invariant). */
  occ_frame_descr **sorted = malloc(count * sizeof(void *));
  if (sorted == NULL) {
    free(tab);
    return Val_long(0);
  }
  uintptr_t n = 0;
  for (uintptr_t i = 0; i < old_size; i++)
    if (old[i] != NULL) sorted[n++] = old[i];
  occ_frame_sort_mask = new_mask;
  qsort(sorted, count, sizeof(void *), occ_frame_descr_cmp);
  for (uintptr_t i = 0; i < count; i++) {
    occ_frame_descr *d = sorted[i];
    uintptr_t h = (d->retaddr >> 3) & new_mask;
    while (tab[h] != NULL) h = (h + 1) & new_mask;
    tab[h] = d;
  }
  free(sorted);
  /* Verify with the runtime's lookup rule (probe from the hash
     until the retaddr matches or an empty bucket ends the chain)
     that every descriptor is still findable before swapping. */
  uintptr_t probe_total = 0, probe_max = 0, probe_over256 = 0;
  for (uintptr_t i = 0; i < old_size; i++) {
    occ_frame_descr *d = old[i];
    if (d == NULL) continue;
    uintptr_t h = (d->retaddr >> 3) & new_mask;
    uintptr_t probes = 0;
    while (tab[h] != NULL && tab[h]->retaddr != d->retaddr) {
      h = (h + 1) & new_mask;
      if (++probes > new_size) break;
    }
    probe_total += probes;
    if (probes > probe_max) probe_max = probes;
    if (probes > 256) probe_over256++;
    if (tab[h] == NULL || tab[h]->retaddr != d->retaddr ||
        probes > 4096) {
      if (dbg)
        fprintf(stderr,
                "frame_shrink: abort verify new=%lu probes=%lu\n",
                (unsigned long)new_size, (unsigned long)probes);
      free(tab);
      return Val_long(0);
    }
  }
  if (dbg)
    fprintf(stderr,
            "frame_shrink: %lu -> %lu buckets, saved %lu, "
            "probe avg=%.1f max=%lu over256=%lu\n",
            (unsigned long)old_size, (unsigned long)new_size,
            (unsigned long)saved,
            count ? (double)probe_total / (double)count : 0.0,
            (unsigned long)probe_max, (unsigned long)probe_over256);
  caml_frame_descriptors = tab;
  caml_frame_descriptors_mask = new_mask;
  free(old);
#if defined(__GLIBC__)
  malloc_trim(0);
#endif
  return Val_long((long)saved);
#else
  return Val_long(0);
#endif
}
