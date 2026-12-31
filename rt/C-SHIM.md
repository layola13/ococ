# C assistance plan (user 2026-12-31)

Rattle std gaps found in fix round 1:
- std::process has only exit/id/ExitCode: no Command/Stdio/Child.
- std::sync has Arc/Mutex/RwLock/Once/Barrier/Promise: no mpsc.
- No include! macro (fragment stitch debt is ours to reassemble).

Routes, no fake success anywhere:
- mpsc/channel: pure Rattle on std::sync Mutex + Condvar-equivalent
  (futex/promise) + VecDeque. No C needed.
- Subprocess (fork/exec/waitpid/pipe/dup2/kill), pty (forkpty/openpty,
  winsize), termios raw mode, signal handling beyond std::signal:
  C shim via extern "C" (core::ffi supports extern "C" fn types).
  One small C file rt/cshim/ococ_cshim.c, compiled with cc and linked
  beside the rattle output; Rattle side declares the extern block in
  one module rt/src/cshim.rt and every caller goes through it.
  Original OCaml C stubs (lib/pty_stubs.c, term_stubs.c, spawn_stubs.c,
  mem_stubs.c, sqrequest/sq_stubs.c) are the reference for semantics.
- Until the shim lands, every such site stays a loud RT-STUB panic
  naming the stub. Never return fake success.
