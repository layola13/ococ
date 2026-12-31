# ococrt C shim

Subprocess / pty / termios / signals for the Rattle port, because
Rattle std has no `process::Command`, pty or termios surface
(see `rt/C-SHIM.md`). Files:

- `ococ_cshim.h` / `ococ_cshim.c` — real C implementation.
  Spawn (argv/env/cwd, stdin/stdout/stderr inherit/pipe/fd/null,
  exec failure reported as `-errno` over a cloexec error pipe),
  waitpid, kill, pipe, dup2, cloexec/nonblock, forkpty spawn,
  openpty, winsize get/set, termios raw save/restore, isatty,
  signal ignore/default, signal self-pipe delivery
  (Sys.signal Handle route), socketpair, shutdown, single-fd
  select-readable, flock, CSPRNG bytes (getrandom(2) +
  /dev/urandom fallback, sq_stubs.c caml_sq_random_bytes shape),
  crash-safe terminal restore
  (lib/term_stubs.c shape), strerror. Every function returns
  0 or `-errno`; nothing fakes success.
- `rt/src/cshim.rt` — `unsafe extern "C"` declarations plus safe
  wrappers returning `Result<_, Error>` with the real errno and
  operation name. `mod cshim;` still has to be declared in
  `rt/src/main.rt` by the integrating shard.

## Verified (2026-12-31)

C side, `cc -Wall -Wextra -Werror -c ococ_cshim.c` clean, and a
C test main exercising spawn echo + stdout pipe + wait, env/cwd/
stdin pipe, loud exec failure (`rc=-2 No such file or
directory`), pipe/dup2 helpers, pty spawn + winsize 100x30 ->
80x24, kill + signaled wait, termios raw/restore on a pty slave,
signal ignore/default, restore install: ALL PASS.

## Linking with Rattle (the missing step, now known)

`rattle build` cannot link foreign code: a crate calling
`ocsh_spawn` fails with

    error: the program calls foreign code through `ocsh_spawn`, so it needs an `--image`

and `build` rejects `--image` (`only link and verdict take an
--image`). The working route is the step pipeline, verified end
to end with a probe crate that spawns `/bin/echo` through
`cshim.rt` and waits for it (`hello-from-rattle-cshim`,
`child exited 0`, rc 0):

1. `rattle bodies` for the crate (std deps via `--interface` /
   `--codegen-interface` against the prebuilt `.rti`/`.rtc`).
2. `rattle object` with the std `.rtg` exports -> `probe.rts`.
3. `rattle imports` over the crate + std `.rts` files ->
   `imports.o`, an ELF relocatable whose undefined symbols name
   the foreign functions (`ocsh_spawn`, ... plus libc/pthread).
4. System linker makes the image:
   `cc imports.o ococ_cshim.o -lutil -o image`
   (`-lutil` for forkpty/openpty). The image alone is not
   runnable; it is an input to the next step.
5. `rattle link --unproved --image image <crate>.rts <std>.rts...`
   -> final executable.

So the ococrt build script needs this five-step shape instead of
one `rattle build` once `mod cshim;` is wired in. Dev/debug only,
no -O3, per contract.
