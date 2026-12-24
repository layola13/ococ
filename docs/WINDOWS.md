# Windows paths and sqrequest discovery

Scope of this branch slice: `lib/global_paths.ml` (global
directory roots) and sqrequest discovery in `lib/sqrequest.ml`.
Linux/POSIX behavior is unchanged; everything below is gated on
`Sys.os_type = "Win32"` (native Windows OCaml). Cygwin keeps the
POSIX path layout (its home and paths are POSIX-shaped), while
sqrequest candidate ordering already treated Cygwin as Windows
and still does.

## Global paths (`lib/global_paths.ml`)

The record shape, field order (`home data cache config state
tmp bin log repos db`, as in `opencode debug paths`), and the
override variables keep the original `global.ts` shape on every
platform. Only the default roots move:

| field  | win32 default                                             |
|--------|-----------------------------------------------------------|
| home   | `%USERPROFILE%` (Node `os.homedir()`), then `HOMEDRIVE`+`HOMEPATH`, then `HOME` |
| config | `%APPDATA%\opencode` (roaming)                            |
| data   | `%LOCALAPPDATA%\opencode`                                 |
| cache  | `%LOCALAPPDATA%\opencode\cache`                           |
| state  | `%LOCALAPPDATA%\opencode\state`                           |
| tmp    | `%TMP%\opencode`, then `%TEMP%`, then `TMPDIR`, then `%LOCALAPPDATA%\Temp\opencode` |
| bin    | `<cache>\bin`                                             |
| log    | `<data>\log`                                              |
| repos  | `<data>\repos`                                            |
| db     | `<data>\opencode.db`                                      |

Unset `APPDATA`/`LOCALAPPDATA` fall back to the standard
profile layout (`<home>\AppData\Roaming` / `<home>\AppData\Local`).
Cache and state nest under the local app directory so they do
not collide with data, which owns the directory itself (log,
repos, and the database live there, as on POSIX).

Precedence, highest first:

1. `OPENCODE_CONFIG_DIR` (config only, empty value ignored),
   `OPENCODE_DB` (db only, `:memory:` kept, empty value resolves
   to the data directory), `OPENCODE_TEST_HOME` (reported home
   only; roots still resolve from the real home).
2. Explicit `XDG_DATA_HOME` / `XDG_CACHE_HOME` /
   `XDG_CONFIG_HOME` / `XDG_STATE_HOME` (empty value ignored):
   a Windows user who already has an XDG layout keeps it.
3. The APPDATA/LOCALAPPDATA defaults above.

Win32 paths are joined with backslashes (`path.win32.join`
shape). `OPENCODE_DB` resolution follows `path.win32.resolve`:
drive-absolute (`C:\...`, `C:/...`) and UNC
(`\\server\share\...`) values win, root-relative values
(`\...`) keep the data directory's drive/share, `.`/`..`
collapse without escaping the root. One known approximation:
a drive-relative value (`C:foo`) on a different drive than the
data directory resolves against that drive's root, because
Node's per-drive cwd is not tracked here.

`Global_paths.of_env_for ~os_type env` is the pure entry point
(`of_env` passes `Sys.os_type`), so the win32 layout is
testable on Linux.

## sqrequest discovery (`lib/sqrequest.ml`)

Discovery order is unchanged: `$OPENCODE_SQREQUEST`, next to
the executable, `PATH`, then fallback directories (cwd, home
bin dirs, config/cache dirs). Win32 specifics:

- Candidate names, host OS first: `sqrequest`,
  `sqrequest-windows-x64.exe`, `sqrequest-windows-arm64.exe`,
  `sqrequest-win32-x64.exe`, `sqrequest-win32-arm64.exe`,
  `sqrequest.exe`, then the other-OS asset names, then any
  other `sqrequest-*.exe` in the directory (generic scan,
  case-insensitive prefix). Keeping the downloaded asset name
  (`sqrequest-windows-x64.exe`) next to the executable works
  without renaming, as on Linux.
- Only `.exe` candidates count as executable on win32
  (`Unix.access X_OK` there only proves existence), so a stray
  extensionless or Linux binary named `sqrequest` never shadows
  `sqrequest.exe`, and non-`.exe` files are not reported as
  "found but not executable" (there is no chmod fix on Windows).
- `PATH` splits on `;`, not `:` (a `:` split shreds drive
  letters). Backslash `argv0`/`Sys.executable_name` values
  (`.\occ.exe`, `bin\occ.exe`, `C:\...\occ.exe`, UNC) resolve
  lexically to their directory; a bare name resolves through
  `PATH` with or without its `.exe`.
- `OPENCODE_SQREQUEST` accepts backslash paths, and a bare
  name (`OPENCODE_SQREQUEST=sqrequest`) also tries
  `sqrequest.exe` on `PATH`.
- Fallback directories read the home from `USERPROFILE`
  (falling back to `HOME`) and add `%APPDATA%\opencode`,
  `%LOCALAPPDATA%\opencode\cache\bin`,
  `%LOCALAPPDATA%\opencode\bin`, and `%LOCALAPPDATA%\opencode`
  — the global-paths roots above. The discovery cache key
  includes `USERPROFILE`/`APPDATA`/`LOCALAPPDATA`.
- The missing-sqrequest error names the Windows asset
  (`sqrequest-windows-x64.exe`), joins searched `PATH`
  directories with `;`, and the loud spawn-failure fallback
  name is `sqrequest.exe`.

`Sqrequest.candidate_names_for`, `path_dirs_for`,
`generic_candidate_name_for`, `exe_dirs_of_for`,
`extra_search_dirs_of_for`, and `missing_message_of_for` take
`~os_type` explicitly (and `exe_dir_of` an optional one) so
win32 behavior is testable on Linux; the existing entry
points keep their signatures and Linux results.

## Install (special package)

Download `special-opencode-fast-windows-x64.zip`, unzip anywhere,
run `opencode-fast.exe`. No installer, no PATH setup required.

Bundled dependencies (chosen for zero user setup): `sqlite3.exe`
(required, session/credential DB) and `zstd.exe` (optional,
request compression with plain fallback) ship inside the zip next
to `opencode-fast.exe`, together with `sqrequest.exe` (required
for free models). Users do not need winget/choco. The exe is not
code-signed yet, so SmartScreen may warn on first run
("More info" -> "Run anyway").

## Lite tiers (16M / 10M) on Windows

The Windows workflow builds three tiers from the same runner
shape: `full` (triggering ref), `16` (`lite-split-16M` tree) and
`10` (`lite-split-10M` tree), packaged as
`special-opencode-fast-windows-x64.zip`,
`special-opencode-fast-windows-x64-lite16m.zip` and
`special-opencode-fast-windows-x64-lite10m.zip`. Lite legs build
with `OCC_LITE_COMPACT=1` (ocamlopt `-compact`; wired on the 10M
tree today, a no-op on 16M until it grows the same rule) and stage
`catalog.bin` flat beside `opencode-fast.exe` (source
`catalog/catalog.bin` in the lite tree) -- the lite catalog is cut
from the binary, so keep `catalog.bin` next to the exe when moving
it. `sqlite3.exe` / `zstd.exe` / `sqrequest.exe` ship as in the
full zip, and every staged exe is stripped.

PE ASLR stays on for all tiers: the Linux lite tiers lean on
`-no-pie` to fit their idle lines, but disabling dynamicbase on
Windows is untested and drops ASLR, so it is not done here. Idle
on Windows may therefore land above the 16/10MiB tier lines. CI
measures idle per tier (staged exe, cold isolated profile,
stdin/stdout/stderr pipes held open, 15s settle, main-process
WorkingSet64 + PrivateMemorySize64, 3 runs, median) and reports
it without failing the leg. That caliber is the root TUI on
non-tty pipes, not a console/ConPTY idle: non-tty stdio skips the
lite10 line home, so the shipped line-home idle is not what the
number describes, and a run that exits before settle reports its
stderr tail instead of a number.

The real-test gate (`bench/windows_gate.py`: mock hi, shell tool
round, ConPTY TUI hi, free-model hi) runs on every tier before
packaging. On lite10 the gate sets `OPENCODE_LITE_LINE_HOME=0`:
the gate TUI case asserts a rendered frame, echo probes and a
focus/mouse/resize flood before typing hi, none of which the
cooked-mode line-home prompt produces, so gating the default
shape would fail on form rather than function. The gate thus
proves the full TUI path the line home hands off to; the line-home
default itself is not yet gate-covered on Windows, and its read
loop waits with `Unix.select` on stdin (`lib/lite_line_home.ml`),
which on Win32 only works on sockets -- treat the shipped lite10
default home as unverified on Windows until that wait goes through
`Spawn.select` and a ConPTY line-home gate case exists
(`OPENCODE_LITE_LINE_HOME=0` is the workaround).

## Not covered here

- Installer/release packaging for Windows is separate work;
  process spawning, TUI Console VT, ConPTY terminals, shell
  selection, and process-tree kill are covered by the stage
  2-5 sections below and `test/test_spawn.ml` in CI.
- Whether the upstream original keeps an XDG layout on Windows
  instead of APPDATA/LOCALAPPDATA roots should be re-checked
  against `global.ts` before a Windows release ships; the
  explicit-XDG-wins rule above keeps both layouts reachable,
  but the default decides where existing Windows users' data
  is found.

## Stage 2: process spawning (fork removal)

`Unix.fork` does not exist on Windows, so all 22 fork+exec sites
now go through `lib/spawn.ml`: Unix keeps the exact
fork+dup2+exec shape (exec failure exits 127), Windows uses
`Unix.create_process_env` (exec failure raises `Unix.Unix_error`
in the parent; callers convert to their historical failure
shape). Per-child cwd on Windows is a parent chdir under a lock
for the duration of the spawn. `Spawn.select` is the pipe-safe
readiness poll (Windows `Unix.select` only works on sockets;
pipes are polled with PeekNamedPipe in `lib/spawn_stubs.c`), and
`/dev/null` opens go through `Spawn.devnull_path` (`NUL`).
Shell selection and process-tree kill are stage 5 below.

## Stage 3: TUI Console VT

The interactive TUI (main notty frontend, mini, wizard, session
selector, secret prompts) starts and interacts on a Windows
console. Linux/POSIX behaviour is verbatim; everything below is
gated on `Sys.os_type = "Win32"`.

- Console mode instead of termios: all `tcgetattr`/`tcsetattr`
  sites go through `lib/term_mode.ml`. POSIX keeps the exact
  captured-termios transform per surface; Windows sets
  `ENABLE_VIRTUAL_TERMINAL_INPUT` on stdin (keys arrive as the
  escape sequences the decoders parse), clears line/echo input
  for raw surfaces and processed input where signals were off
  (ctrl+c arrives as the 0x03 byte), sets
  `ENABLE_VIRTUAL_TERMINAL_PROCESSING` on stdout/stderr, and
  switches the console code pages to UTF-8. Secret prompts keep
  line input with echo off. Captured modes/code pages are
  restored on exit and around external-editor suspend. A
  non-console stdin (pipe/file) captures nothing and the mode
  calls are no-ops, so line prompts keep working. The vendored
  notty console setup (stage 1) composes with this: it saves
  the mode `Term_mode` applied and restores back to it before
  `Term_mode` restores the user's original.
- stdin readiness without `Unix.select` (sockets only on
  Windows): `Spawn.select` polls pipes with PeekNamedPipe and
  the console with PeekConsoleInput (`lib/spawn_stubs.c`). A
  console reader is readable only when a queued record will
  produce bytes on read (key-down/mouse); key-up, resize, focus
  and menu records are discarded when they are all that is
  queued, so a following read never blocks past the caller's
  timeout. Regular files and `NUL` are always readable, as
  POSIX select reports them. TUI/mini/wizard/selector stdin
  waits all go through `Spawn.select`; on POSIX it is
  `Unix.select` verbatim.
- Resize by polling (no SIGWINCH): the vendored notty
  `Winch.add` thread polls the console size, the main reader
  caps each Windows wait slice at 100ms and re-checks the size
  (a resize event is delivered with no keypress), mini already
  re-checked size on its 250ms tick, and vendored
  `Term.event`/`Term.pending` poll console readiness in slices
  on Win32 instead of blocking in `Unix.read`.
- Enter is CR: VT input delivers the return key as CR, which
  the main decoder maps to submit (`is_return`) and mini to
  `Enter`; LF (ctrl+j) stays newline. Secret line prompts
  strip the CR `input_line` leaves on Windows.
- Controlling terminal: mini opens `CONIN$` instead of
  `/dev/tty` when stdin is piped.
- Mouse capture on raw surfaces: `ENABLE_MOUSE_INPUT` +
  `ENABLE_WINDOW_INPUT` + `ENABLE_EXTENDED_FLAGS` set,
  quick-edit cleared (both in `Platform.Terminal` mode
  transforms and the vendored notty console setup; secret
  prompts keep the configured bits). With quick-edit left on,
  the click that refocuses a legacy conhost window started a
  text selection instead of delivering mouse input and
  conhost paused console output until the selection ended —
  the TUI read as very laggy after switching away and back
  (user report 2026-12-22). The captured mode is restored on
  exit, so the user's selection setting returns with the
  shell. (Earlier slices left these bits exactly as
  configured; that is superseded.)
- Focus switching: mode 1004 focus reporting is enabled at
  term creation (it was only queried in the caps batch
  before, so no focus report ever arrived). On focus-in —
  CSI I from a VT terminal, or a console
  `FOCUS_EVENT_RECORD` flagged by the spawn stub when it
  discards the record — the TUI re-asserts the console mode
  and the mouse/paste/focus DECSET modes (throttled to
  250ms) and flags a full repaint, so a terminal/console
  that dropped modes while unfocused recovers instead of
  staying degraded. The console readiness stub drains the
  whole non-byte head of the input queue (focus/resize/
  key-up/menu records, capped at 8192) instead of 64 records
  per select call, so a key queued behind records
  accumulated while unfocused is readable immediately;
  exceptional-only select returns are counted in the reader
  and backed off with a 10ms sleep instead of spinning.
  Zero-timeout reader polls also consume already-queued
  stdin bytes (bounded), so motion/key coalescing sees the
  console queue, not just the decoder queue. The gate
  (`bench/windows_gate.py`) injects focus out/in + a
  3000-report mouse-motion flood + a resize toggle storm
  (ResizePseudoConsole on Windows) and asserts input echo
  stays steady-state and idle CPU does not spin.
  `Platform.Terminal` console get/set mode also read the
  HANDLE from the boxed `Unix.file_descr` block now (the
  `Long_val` shape always failed, so apply/restore silently
  did nothing on Windows and only the notty setup ever set a
  mode).

Not yet verified on real Windows hardware in this slice:
conhost vs Windows Terminal key/mouse shapes, editor suspend
with a Windows editor, and the free-model `hi` gate in the
real TUI. `test/test_win_tui.ml` covers the pure console-mode
transforms, CR/LF decoding, and non-socket select readiness on
every platform, and runs in the Windows CI workflow.

## Stage 4: ConPTY terminals

PTY sessions (`lib/pty.ml`, both the ordinary and persistent
registries) spawn through a Windows pseudoconsole instead of
failing ENOSYS: `lib/pty_stubs.c` creates the input/output
pipes, calls `CreatePseudoConsole`/`ResizePseudoConsole`/
`ClosePseudoConsole`, and starts the shell with
`PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE`. The proc record carries
both pipe fds plus the HPCON/process/job handles (Unix keeps
the single forkpty master, handles 0). Reads poll pipe
readiness via `Spawn.select` (PeekNamedPipe) before reading the
blocking output pipe; exit is reaped with `WaitForSingleObject`
on the kept process handle (the pid is not in the runtime's
create_process table), the HPCON is then closed (on a thread,
since `ClosePseudoConsole` can block until the output pipe is
drained) and the exit event fires after the final output/EOF.
Kill terminates the job object the child was assigned to
(`CREATE_SUSPENDED` + assign + resume, `KILL_ON_JOB_CLOSE`), so
the whole process tree dies like the Unix session SIGHUP.
The ConPTY entry points are resolved with `GetProcAddress`, not
linked: they exist only on Windows 10 1809+, and a static
import would stop the executable starting on older Windows
(terminal creation there raises ENOSYS instead). Known limits:
the input pipe write is blocking (keystroke-sized writes are
fine; a huge paste to a child that is not reading can block),
and `.bat`/`.cmd` commands cannot be started directly by
`CreateProcess` (the default shell is powershell/cmd.exe).

## Stage 5: PowerShell shell execution + process-tree kill

Shell execution resolves exactly like the original
`shell/select.ts` on Windows -- `pwsh`, then `powershell`
(both `-NoLogo -NoProfile -NonInteractive -Command <command>`),
then gitbash (`-c`), `COMSPEC`/`cmd.exe` (`/c`) only as the
last fallback; a configured/`SHELL` shell still wins when it
is compatible and executable. This covers the shell tool
(`lib/tool_bash.ml`), the shell registry, mini's shell
commands, and automation shell capture; Unix branches keep
their historical `/bin/sh -c` / `$SHELL -c` shapes. The
Microsoft Store app-execution alias (`WindowsApps\pwsh.exe`,
a reparse point whose stat fails with EACCES) counts as
executable via the lstat-is-symlink check from `util/which.ts`,
so Store PowerShell 7 is not skipped. The shell tool's rg
`PATH` append uses `;` on Windows.

Kill goes through `Spawn.kill` / `Spawn.kill_tree`
(`lib/spawn.ml`); no other module calls `Unix.kill` directly.
Signals are named (`Probe|Term|Kill|Int|Hup|Usr1|Tstp|Number`)
because the Win32 `Sys.sig*` values for unavailable signals
collapse to one value, so an int cannot distinguish SIGKILL
from SIGUSR1 there. On Unix both are the historical
`Unix.kill` shapes verbatim. On Windows, matching the
original `killGroup`/`killOne`: `kill_tree` runs
`taskkill /pid <pid> /T /F` for any terminating signal and
falls back to terminating the root alone; `kill` terminates
just the process (TerminateProcess, `taskkill /F` fallback);
`Probe` is the existence check. OCaml's Win32 `Unix.kill`
implements only `Sys.sigkill` (`kill pid 0` and `kill pid
Sys.sigterm` raise `EINVAL` there), so termination goes
through `Unix.kill pid Sys.sigkill` and `Probe` through an
`OpenProcess` + zero-timeout-wait stub, never `Unix.kill pid
0`. A `Spawn.spawn` pid on Windows is the process HANDLE
value (OCaml `create_process` / CRT `_spawn` shape, kept so
`Unix.waitpid` works), not `dwProcessId`; `taskkill /pid`
and the probe convert through `GetProcessId`
(`Spawn.real_pid`), falling back to treating the value as a
real pid for pidfile/daemon pids. `Usr1`/`Tstp` raise
`Unix_error EINVAL` instead of terminating the target. A
negative pid is never forwarded to Win32/taskkill: on
Windows it means the tree rooted at `-pid`, and `kill_tree`
requires a positive pid on every platform. The one exception
is a ConPTY terminal (stage 4): killing it terminates its job
object instead of taskkilling the tree, and on Unix the same
path is `Spawn.kill_tree pid Hup`.

## Platform interface (2026-12-22, after real-hardware acceptance)

All platform conditions in the main program now go through
`lib/platform.ml`: identity (`os`/`is_windows`/`is_darwin`/
`arch`, with the Cygwin split), `Paths`, `Which` (PATH/PATHEXT/
bundled-exe discovery), `Process` (spawn/kill/select/random),
`Terminal`, `Shell`, `Deps`, and the `Ca` anchor policy
contract. The old modules (`Spawn`, `Global_paths`, ...) are
one-line aliases. sqrequest is a separate binary and mirrors
the contract in `sqrequest/sq_platform.ml` (identity, CSPRNG,
CA system store, socket timeout encoding). No `Sys.os_type`
checks remain outside those two files. This is the Mac/ARM
on-ramp: Darwin identity and arm64 arch normalization already
resolve; bundle/CA candidates include the macOS paths.

Input lag fix in the same change: Windows `Process.select`
used to poll every 5ms via `Thread.delay` (rounded to ~15.6ms
by the default timer resolution) and re-probe every fd through
a raising zero-timeout select per slice. Now fds classify
once, pure-socket waits block in `Unix.select`, console
readers block in `WaitForMultipleObjects` (wake on the key;
resize records wake via the exceptional set), and pipe
readers poll on a precise 2ms high-resolution timer slice.
Queued key events (fast typing, backspace repeat, paste)
step together and paint once. The CI gate measures input
echo latency (type -> ConPTY output) and stage timings.
