/* Phase 227 memory: pre-main cold-page eviction for
   the standalone duck / duck-reader binaries only.
   This constructor runs after the loader has applied
   relocations (and faulted the relocation table in)
   but before caml_startup runs every linked module's
   initialiser, so the cold loader pages are gone
   before init faults text/data in and sets the peak.
   The embedded library (ococ main) does not link
   this file: the host owns its residency policy.
   OPENCODE_DUCK_DROP_MASK overrides the mask (see
   lib/duck_stubs.c for the bits; 0 disables, for
   measurement).  OPENCODE_DUCK_DROP_REPORT=1 prints
   VmHWM before/after the constructor to stderr so
   the pre-eviction peak is on record: VmHWM is a
   historical peak, eviction cannot hide it. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

long duck_drop_cold_pages_mask(long mask);

static long duck_vmhwm_kib(void) {
#if defined(__linux__)
  FILE *f = fopen("/proc/self/status", "r");
  char line[128];
  long v = -1;
  if (!f) return -1;
  while (fgets(line, sizeof line, f)) {
    if (strncmp(line, "VmHWM:", 6) == 0) {
      v = strtol(line + 6, NULL, 10);
      break;
    }
  }
  fclose(f);
  return v;
#else
  return -1;
#endif
}

__attribute__((constructor)) static void duck_cold_ctor(void) {
  long mask = -1;
  const char *m = getenv("OPENCODE_DUCK_DROP_MASK");
  const char *report = getenv("OPENCODE_DUCK_DROP_REPORT");
  long before = -1, dropped;
  if (m && *m) mask = strtol(m, NULL, 0);
  if (report && *report && *report != '0') before = duck_vmhwm_kib();
  dropped = duck_drop_cold_pages_mask(mask);
  if (before >= 0)
    fprintf(stderr,
            "duck cold-drop: mask=%ld dropped=%ld "
            "VmHWM before=%ldKiB after=%ldKiB\n",
            mask, dropped, before, duck_vmhwm_kib());
}
