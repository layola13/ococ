# RESULT ruili-c hello 24-extern collision (2026-12-19)

Branch `ruili-c` baseline
`1b6f8f3818c372dc4f20e42403d770112e72b17f` (pushed; sa pin +
completions). Division: komodo ocaml-sa, bear SA substrate
(pin `54dc542`), ruili sa-c + ococ `--clang`.

## Sample availability (registered gap)

komodo relay 67759 names the true sample `hello.sa`
(11856 lines, 24 externs) + `hello-externs.txt` +
`INTERFACE.md` in `komodo-evidence/ruili-c-interface-2026-12-19/`.
That directory is komodo-side: searched this machine
(`~/workspace`, home) — no `hello.sa` sample, no
`hello-externs.txt`, no komodo-evidence tree. The true-file
pipeline run (emit_c -> clang -> output vs ASM) is therefore
blocked on sample transfer; requested via parent relay.
This segment instead measured the collision surface with a
probe `.sa` declaring the 16 exactly-named externs from
67759 (scratch `~/workspace/ococ-tmp/hello-collision/`,
sa driver copied read-only from ocaml-sci `_build`,
`sa ocaml-sci 0.1.0`; ocaml-sci tree untouched).

## Collision table (16 measured + 8 unpinned)

| extern | class | evidence |
|---|---|---|
| memmove | libc | direct list, no def emitted |
| memset | libc | direct list, no def emitted |
| mmap | libc | direct list (-ldl note in header) |
| mprotect | libc | direct list (-ldl note) |
| sys_argc | builtin | inline def emitted |
| sys_argv | builtin | inline def emitted |
| sys_exit | builtin | inline def emitted |
| sa_env_get | core | SA_CORE_LINK def |
| sa_env_current_exe | core | SA_CORE_LINK def |
| sa_fd_write | weak-stub | SA_WEAK fatal stub, exit 1 if called |
| sa_io_write_all | core | SA_CORE_LINK def |
| sa_last_errno | weak-stub | SA_WEAK fatal stub |
| sa_modstate_get | name-collision | emit_c loud-rejects whole file |
| sa_modstate_set | name-collision | emit_c loud-rejects whole file |
| sa_signal_pending | weak-stub | SA_WEAK fatal stub |
| sa_std_fs_file_seek | core | SA_CORE_LINK def |
| thr tls/mutex/cond + time instant/cpu ns (8) | unpinned | exact names pending hello-externs.txt |

Distribution of 24: builtin 3, libc 4, core 4, weak-stub 3,
name-collision 2, unpinned 8.

## Pipeline readings

- Probe with all 16: `sa build-c` rc1,
  `emit_c: C symbol sa_modstate_get would be emitted more
  than once (extern/defined/const/helper name collision)` —
  sa_modstate_get/set collide with emit_c internal helpers
  (the `_u64` core names' backing functions). As declared in
  komodo's hello.sa header, the true file cannot pass emit_c
  until resolved: either emit_c renames its helpers / mirrors
  the plain names (ocaml-sci-side decision, priced there),
  or komodo emits `sa_modstate_get_u64`/`set_u64`. Loud
  rejection, no silent degradation — per 67759 contract.
- Probe minus modstate pair (14 externs + print):
  build-c rc0, C 262,910 B; `clang -std=c99 -O2 -lm` rc0;
  run prints `hello, clang`, rc0.
- Through ococ: `OPENCODE_CLANG_SA=hello-probe2.sa
  OPENCODE_CLANG_SA_BIN=sa-bin main.exe --clang --version`
  -> pipeline-ok marker `run_rc=0 stdout=hello, clang`,
  stdout `opencode v2.5.1`, rc0. With modstate probe:
  pipeline-failed marker (emit_c step rc1), exit 1, loud.

## Implemented

- `Cli.clang_hello_extern_collision`: 24-entry registry
  (name -> class) with the table above, unpinned slots for
  the thr/time family. Gaps registered/priced only; no
  emit_c expansion (ocaml-sci tree has a parallel worker,
  read-only reference).

## Verification

- Fail-before checkpoint `38dc90c`: test_clang registry
  probe fails compile, `Unbound value
  Cli.clang_hello_extern_collision`.
- Pass-after, touched tests only (AGENTS.md), ococ-4.14.1
  switch: test_clang rc0, test_cli rc0, test_completions
  rc0.

## Residuals

- True hello.sa transfer from komodo (11856 lines) +
  hello-externs.txt to pin the 8 thr/time names and run
  the true-file pipeline vs ASM output.
- sa_modstate_get/set name-collision: ocaml-sci-side fix
  or komodo rename to _u64 forms; blocks hello acceptance.
- sa_fd_write / sa_last_errno / sa_signal_pending
  weak-stub gaps: mirror pricing on ocaml-sci side.
- ococ 0.1.48 (`ab1e441`) full extern list still owed by
  komodo; acceptance order unchanged.
