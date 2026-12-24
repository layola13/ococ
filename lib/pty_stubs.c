/* Native PTY spawn/resize for the OCaml replica.
   Mirrors the bun-pty / @lydell/node-pty surface the original uses
   (packages/core/src/pty/pty.bun.ts, pty.node.ts): spawn(file, args,
   {name, cols, rows, cwd, env}) returning pid + master fd, and
   resize(cols, rows). forkpty gives the child a controlling
   terminal in its own session, exactly like the native bindings. */
#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/unixsupport.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifndef _WIN32
#if defined(__APPLE__)
#include <util.h>
#else
#include <pty.h>
#endif
#include <sys/ioctl.h>
#include <sys/utsname.h>
#if defined(__APPLE__)
#include <sys/sysctl.h>
#endif
#include <termios.h>
#include <unistd.h>
#include <dlfcn.h>

extern char **environ;
#else
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

/* argv/env are OCaml string arrays (argv includes argv[0]); the
   returned pair is (pid, master_fd). On exec/chdir failure the child
   exits 1 after writing nothing (bun-pty's child exit code for a
   resolvable-but-unexecable command: directory, bad interpreter,
   non-executable relative/bare path; dual-serve v2.5.1, par177),
   matching a failed spawn surfacing
   as an immediately-exited terminal; pre-fork failures raise
   Unix_error. */
CAMLprim value ocaml_pty_spawn(value argv, value env, value cwd,
                               value cols, value rows) {
  CAMLparam5(argv, env, cwd, cols, rows);
#ifdef _WIN32
  /* No forkpty on Windows, and this extern's single master fd
     cannot express a ConPTY's two pipes; the Windows spawn is
     ocaml_pty_spawn_conpty below and pty.ml dispatches on
     Spawn.is_windows.  Fail loudly if this is reached there. */
  (void)argv;
  (void)env;
  (void)cwd;
  (void)cols;
  (void)rows;
  unix_error(ENOSYS, "pty_spawn", Nothing);
  CAMLreturn(Val_unit); /* unreachable: unix_error raises */
#else
  CAMLlocal1(result);
  int argc = Wosize_val(argv);
  int envc = Wosize_val(env);
  char **cargv = malloc(sizeof(char *) * (argc + 1));
  char **cenv = malloc(sizeof(char *) * (envc + 1));
  if (!cargv || !cenv) caml_failwith("pty spawn: out of memory");
  for (int i = 0; i < argc; i++) cargv[i] = strdup(String_val(Field(argv, i)));
  cargv[argc] = NULL;
  for (int i = 0; i < envc; i++) cenv[i] = strdup(String_val(Field(env, i)));
  cenv[envc] = NULL;
  char *ccwd = strdup(String_val(cwd));
  struct winsize ws;
  memset(&ws, 0, sizeof(ws));
  ws.ws_col = (unsigned short)Int_val(cols);
  ws.ws_row = (unsigned short)Int_val(rows);
  int master = -1;
  pid_t pid = forkpty(&master, NULL, NULL, &ws);
  if (pid < 0) {
    int err = errno;
    for (int i = 0; i < argc; i++) free(cargv[i]);
    for (int i = 0; i < envc; i++) free(cenv[i]);
    free(cargv);
    free(cenv);
    free(ccwd);
    unix_error(err, "pty_spawn", Nothing);
  }
  if (pid == 0) {
    /* Child: controlling terminal is stdin/stdout/stderr. */
    signal(SIGPIPE, SIG_DFL);
    if (ccwd[0] != '\0' && chdir(ccwd) != 0) _exit(1);
    environ = cenv;
    execvp(cargv[0], cargv);
    _exit(1);
  }
  /* Master is parent-only: close-on-exec so a concurrent spawn
     cannot inherit it and hold the terminal open past close.
     (OCaml also sets it, but only after this returns.) */
  fcntl(master, F_SETFD, FD_CLOEXEC);
  for (int i = 0; i < argc; i++) free(cargv[i]);
  for (int i = 0; i < envc; i++) free(cenv[i]);
  free(cargv);
  free(cenv);
  free(ccwd);
  result = caml_alloc_tuple(2);
  Store_field(result, 0, Val_int(pid));
  Store_field(result, 1, Val_int(master));
  CAMLreturn(result);
#endif
}

CAMLprim value ocaml_pty_resize(value fd, value cols, value rows) {
  CAMLparam3(fd, cols, rows);
#ifdef _WIN32
  /* Windows resize goes through ocaml_pty_resize_conpty (the
     HPCON, not a pipe fd); see below. */
  (void)fd;
  (void)cols;
  (void)rows;
  unix_error(ENOSYS, "pty_resize", Nothing);
#else
  struct winsize ws;
  memset(&ws, 0, sizeof(ws));
  ws.ws_col = (unsigned short)Int_val(cols);
  ws.ws_row = (unsigned short)Int_val(rows);
  if (ioctl(Int_val(fd), TIOCSWINSZ, &ws) != 0)
    unix_error(errno, "pty_resize", Nothing);
#endif
  CAMLreturn(Val_unit);
}

/* --- Windows ConPTY (stage 4) ---

   A pseudoconsole has two pipes, not one master fd: the parent
   writes keystrokes to the input pipe and reads rendered output
   from the output pipe, and Resize/Close act on the HPCON.  So
   the Windows spawn is a separate extern returning
   (pid, input_handle, output_handle, hpcon, process_handle,
   job_handle); lib/pty.ml keeps both pipe HANDLEs plus the
   other handles in its proc record (on Unix input == output ==
   the forkpty master fd and the handles are 0).  Every HANDLE
   crosses as nativeint and pipe I/O goes through the
   ocaml_pty_read/write_pipe stubs: a Win32 Unix.file_descr is
   not a bare HANDLE value, so fabricating one from a HANDLE
   crashes inside Unix.write/set_close_on_exec.

   CreatePseudoConsole & friends are resolved with GetProcAddress
   instead of linked directly: they exist only on Windows 10
   1809+, and a static kernel32 import would stop the whole
   executable from starting on older Windows.  When they are
   missing the spawn raises ENOSYS, like the pre-ConPTY stub.

   The child is put in a job object (CREATE_SUSPENDED, assign,
   resume) with KILL_ON_JOB_CLOSE, so kill terminates the whole
   process tree the way Unix kill(-pid, SIGHUP) reaches the
   session, and closing the job handle in close_proc cannot leak
   a shell's children.  If job creation/assignment fails the
   spawn still proceeds with job = 0 and kill falls back to
   TerminateProcess on the shell alone. */

#ifdef _WIN32

typedef void *ocaml_hpcon;
typedef HRESULT(WINAPI *ocaml_create_pseudo_console_fn)(COORD, HANDLE,
                                                         HANDLE, DWORD,
                                                         ocaml_hpcon *);
typedef HRESULT(WINAPI *ocaml_resize_pseudo_console_fn)(ocaml_hpcon, COORD);
typedef void(WINAPI *ocaml_close_pseudo_console_fn)(ocaml_hpcon);

#ifndef PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE
#define PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE 0x00020016
#endif

static ocaml_create_pseudo_console_fn ocaml_create_pseudo_console;
static ocaml_resize_pseudo_console_fn ocaml_resize_pseudo_console;
static ocaml_close_pseudo_console_fn ocaml_close_pseudo_console;

static int ocaml_conpty_load(void) {
  static int tried = 0;
  static int available = 0;
  if (!tried) {
    HMODULE kernel32 = GetModuleHandleA("kernel32.dll");
    tried = 1;
    if (kernel32) {
      ocaml_create_pseudo_console =
          (ocaml_create_pseudo_console_fn)GetProcAddress(
              kernel32, "CreatePseudoConsole");
      ocaml_resize_pseudo_console =
          (ocaml_resize_pseudo_console_fn)GetProcAddress(
              kernel32, "ResizePseudoConsole");
      ocaml_close_pseudo_console =
          (ocaml_close_pseudo_console_fn)GetProcAddress(
              kernel32, "ClosePseudoConsole");
      available = ocaml_create_pseudo_console &&
                  ocaml_resize_pseudo_console &&
                  ocaml_close_pseudo_console;
    }
  }
  return available;
}

/* Stage markers for CI diagnosis, gated so the shipped binary
   stays quiet: OPENCODE_PTY_DEBUG=1 (test_spawn sets it). */
static int ocaml_conpty_debug(void) {
  const char *value = getenv("OPENCODE_PTY_DEBUG");
  return value && value[0] && value[0] != '0';
}

#define OCAML_CONPTY_DEBUG(...)                                            \
  do {                                                                     \
    if (ocaml_conpty_debug()) {                                            \
      fprintf(stderr, "conpty: " __VA_ARGS__);                             \
      fputc('\n', stderr);                                                 \
      fflush(stderr);                                                      \
    }                                                                      \
  } while (0)

static int ocaml_conpty_errno(DWORD error) {
  switch (error) {
  case ERROR_FILE_NOT_FOUND:
  case ERROR_PATH_NOT_FOUND:
    return ENOENT;
  case ERROR_ACCESS_DENIED:
    return EACCES;
  case ERROR_INVALID_PARAMETER:
    return EINVAL;
  default:
    return EIO;
  }
}

static COORD ocaml_conpty_size(value cols, value rows) {
  COORD size;
  int c = Int_val(cols);
  int r = Int_val(rows);
  if (c < 1) c = 1;
  if (c > 32767) c = 32767;
  if (r < 1) r = 1;
  if (r > 32767) r = 32767;
  size.X = (SHORT)c;
  size.Y = (SHORT)r;
  return size;
}

/* Append one argument to a CreateProcess command line using the
   standard quoting rules (quote when empty or containing space,
   tab or quote; backslashes double before a quote or at the
   closing quote).  Returns the new buffer/length via pointers,
   or 0 on allocation failure. */
static int ocaml_conpty_append_arg(char **buf, size_t *len, size_t *cap,
                                   const char *arg, int first) {
  size_t arg_len = strlen(arg);
  int quote = arg_len == 0;
  for (size_t i = 0; i < arg_len && !quote; i++)
    if (arg[i] == ' ' || arg[i] == '\t' || arg[i] == '"') quote = 1;
  size_t need = *len + (first ? 0 : 1) + arg_len * 2 + 3;
  if (need > *cap) {
    size_t new_cap = *cap ? *cap : 256;
    while (new_cap < need) new_cap *= 2;
    char *grown = realloc(*buf, new_cap);
    if (!grown) return 0;
    *buf = grown;
    *cap = new_cap;
  }
  char *out = *buf + *len;
  if (!first) *out++ = ' ';
  if (!quote) {
    memcpy(out, arg, arg_len);
    out += arg_len;
  } else {
    *out++ = '"';
    size_t backslashes = 0;
    for (size_t i = 0; i < arg_len; i++) {
      if (arg[i] == '\\') {
        backslashes++;
      } else if (arg[i] == '"') {
        for (size_t j = 0; j < backslashes * 2 + 1; j++) *out++ = '\\';
        backslashes = 0;
        *out++ = '"';
      } else {
        for (size_t j = 0; j < backslashes; j++) *out++ = '\\';
        backslashes = 0;
        *out++ = arg[i];
      }
    }
    for (size_t j = 0; j < backslashes * 2; j++) *out++ = '\\';
    *out++ = '"';
  }
  *out = '\0';
  *len = (size_t)(out - *buf);
  return 1;
}

CAMLprim value ocaml_pty_spawn_conpty(value argv, value env, value cwd,
                                      value cols, value rows) {
  CAMLparam5(argv, env, cwd, cols, rows);
  CAMLlocal5(result, input_value, master_value, hpcon_value, process_value);
  CAMLlocal1(job_value);
  OCAML_CONPTY_DEBUG("spawn entry argc=%d envc=%d cwd=%s",
                     (int)Wosize_val(argv), (int)Wosize_val(env),
                     String_val(cwd));
  if (!ocaml_conpty_load()) unix_error(ENOSYS, "pty_spawn_conpty", Nothing);

  int argc = Wosize_val(argv);
  int envc = Wosize_val(env);
  if (argc == 0) unix_error(EINVAL, "pty_spawn_conpty", Nothing);

  /* Build the command line and the double-NUL-terminated ANSI
     environment block before touching any handles, so allocation
     failure cannot leak a pseudoconsole.  Strings are copied out
     of the OCaml heap first (no OCaml allocation below until the
     result tuple, and the copies make that irrelevant anyway). */
  char *cmdline = NULL;
  size_t cmdline_len = 0, cmdline_cap = 0;
  for (int i = 0; i < argc; i++) {
    if (!ocaml_conpty_append_arg(&cmdline, &cmdline_len, &cmdline_cap,
                                 String_val(Field(argv, i)), i == 0)) {
      free(cmdline);
      caml_failwith("pty spawn conpty: out of memory");
    }
  }
  size_t env_size = 1;
  for (int i = 0; i < envc; i++)
    env_size += caml_string_length(Field(env, i)) + 1;
  char *env_block = malloc(env_size);
  char *ccwd = strdup(String_val(cwd));
  if (!env_block || !ccwd) {
    free(cmdline);
    free(env_block);
    free(ccwd);
    caml_failwith("pty spawn conpty: out of memory");
  }
  char *env_out = env_block;
  for (int i = 0; i < envc; i++) {
    size_t entry_len = caml_string_length(Field(env, i));
    memcpy(env_out, String_val(Field(env, i)), entry_len);
    env_out += entry_len;
    *env_out++ = '\0';
  }
  *env_out = '\0';

  HANDLE input_read = NULL, input_write = NULL;
  HANDLE output_read = NULL, output_write = NULL;
  ocaml_hpcon hpcon = NULL;
  HANDLE job = NULL;
  LPPROC_THREAD_ATTRIBUTE_LIST attrs = NULL;
  DWORD error = 0;

  /* NULL security attributes: none of the four ends is
     inheritable.  The pseudoconsole duplicates its two ends into
     conhost; our two ends are the parent's alone (the close-on-
     exec the OCaml side also requests is then a no-op). */
  OCAML_CONPTY_DEBUG("cmdline=%s env_bytes=%u", cmdline,
                     (unsigned)env_size);
  if (!CreatePipe(&input_read, &input_write, NULL, 65536) ||
      !CreatePipe(&output_read, &output_write, NULL, 65536)) {
    error = GetLastError();
    goto fail;
  }
  {
    HRESULT hr = ocaml_create_pseudo_console(
        ocaml_conpty_size(cols, rows), input_read, output_write, 0, &hpcon);
    OCAML_CONPTY_DEBUG("CreatePseudoConsole hr=0x%08lx hpcon=%p",
                       (unsigned long)hr, hpcon);
    if (FAILED(hr)) {
      error = (DWORD)hr;
      goto fail;
    }
  }
  /* The pseudoconsole owns its ends now. */
  CloseHandle(input_read);
  input_read = NULL;
  CloseHandle(output_write);
  output_write = NULL;

  {
    SIZE_T attrs_size = 0;
    InitializeProcThreadAttributeList(NULL, 1, 0, &attrs_size);
    attrs = malloc(attrs_size);
    if (!attrs) {
      free(cmdline);
      free(env_block);
      free(ccwd);
      CloseHandle(input_write);
      CloseHandle(output_read);
      ocaml_close_pseudo_console(hpcon);
      caml_failwith("pty spawn conpty: out of memory");
    }
    if (!InitializeProcThreadAttributeList(attrs, 1, 0, &attrs_size) ||
        !UpdateProcThreadAttribute(attrs, 0,
                                   PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE,
                                   hpcon, sizeof(hpcon), NULL, NULL)) {
      error = GetLastError();
      goto fail;
    }
  }

  OCAML_CONPTY_DEBUG("attribute list ok");
  job = CreateJobObjectA(NULL, NULL);
  if (job) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits;
    memset(&limits, 0, sizeof(limits));
    limits.BasicLimitInformation.LimitFlags =
        JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation,
                                 &limits, sizeof(limits))) {
      CloseHandle(job);
      job = NULL;
    }
  }

  STARTUPINFOEXA startup;
  PROCESS_INFORMATION process;
  memset(&startup, 0, sizeof(startup));
  memset(&process, 0, sizeof(process));
  startup.StartupInfo.cb = sizeof(startup);
  startup.lpAttributeList = attrs;
  /* The pseudoconsole supplies the child's std handles; without
     STARTF_USESTDHANDLES + INVALID_HANDLE_VALUE (the Microsoft
     ConPTY sample shape) CreateProcess hands the child the
     parent's std handles instead, so the shell would read the
     parent's stdin and write to the parent's stdout, bypassing
     the pseudoconsole entirely. */
  startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
  startup.StartupInfo.hStdInput = INVALID_HANDLE_VALUE;
  startup.StartupInfo.hStdOutput = INVALID_HANDLE_VALUE;
  startup.StartupInfo.hStdError = INVALID_HANDLE_VALUE;
  /* lpApplicationName NULL: CreateProcess searches the exe
     directory, current directory, system directories and PATH
     and appends .exe to a bare name, matching how the OCaml side
     resolved the command.  A relative path containing a
     separator is made absolute against the spawn cwd there,
     since this search does not use lpCurrentDirectory. */
  OCAML_CONPTY_DEBUG("job=%p, CreateProcessA", job);
  if (!CreateProcessA(NULL, cmdline, NULL, NULL, FALSE,
                      EXTENDED_STARTUPINFO_PRESENT | CREATE_SUSPENDED,
                      env_block, ccwd[0] != '\0' ? ccwd : NULL,
                      &startup.StartupInfo, &process)) {
    error = GetLastError();
    goto fail;
  }
  OCAML_CONPTY_DEBUG("CreateProcessA pid=%lu process=%p",
                     (unsigned long)process.dwProcessId, process.hProcess);
  if (job && !AssignProcessToJobObject(job, process.hProcess)) {
    CloseHandle(job);
    job = NULL;
  }
  OCAML_CONPTY_DEBUG("assign done job=%p, resume", job);
  ResumeThread(process.hThread);
  CloseHandle(process.hThread);

  DeleteProcThreadAttributeList(attrs);
  free(attrs);
  free(cmdline);
  free(env_block);
  free(ccwd);

  /* Allocate the nativeints into roots before the tuple:
     Store_field(result, i, caml_copy_nativeint(...)) would
     compute &Field(result, i) in an unspecified order against
     an allocation that can move result, writing through a
     stale address and corrupting the heap. */
  /* The pipe ends cross as nativeint HANDLEs, never as
     Unix.file_descr: a Win32 file_descr is not a bare HANDLE
     value, and handing OCaml a Val_long(handle) made
     Unix.set_close_on_exec / Unix.write dereference it as a
     descriptor block and crash (CI runs 50765740328,
     50767568621).  All pipe I/O therefore goes through the
     ocaml_pty_read/write_pipe stubs below. */
  input_value = caml_copy_nativeint((intnat)input_write);
  master_value = caml_copy_nativeint((intnat)output_read);
  hpcon_value = caml_copy_nativeint((intnat)hpcon);
  process_value = caml_copy_nativeint((intnat)process.hProcess);
  job_value = caml_copy_nativeint((intnat)job);
  result = caml_alloc_tuple(6);
  Store_field(result, 0, Val_int((int)process.dwProcessId));
  Store_field(result, 1, input_value);
  Store_field(result, 2, master_value);
  Store_field(result, 3, hpcon_value);
  Store_field(result, 4, process_value);
  Store_field(result, 5, job_value);
  OCAML_CONPTY_DEBUG("spawn return pid=%lu",
                     (unsigned long)process.dwProcessId);
  CAMLreturn(result);

fail:
  OCAML_CONPTY_DEBUG("spawn fail error=%lu", (unsigned long)error);
  if (attrs) {
    DeleteProcThreadAttributeList(attrs);
    free(attrs);
  }
  if (job) CloseHandle(job);
  if (hpcon) ocaml_close_pseudo_console(hpcon);
  if (input_read) CloseHandle(input_read);
  if (input_write) CloseHandle(input_write);
  if (output_read) CloseHandle(output_read);
  if (output_write) CloseHandle(output_write);
  free(cmdline);
  free(env_block);
  free(ccwd);
  unix_error(ocaml_conpty_errno(error), "pty_spawn_conpty", Nothing);
  CAMLreturn(Val_unit); /* unreachable: unix_error raises */
}

CAMLprim value ocaml_pty_resize_conpty(value hpcon, value cols, value rows) {
  CAMLparam3(hpcon, cols, rows);
  if (!ocaml_conpty_load() || Nativeint_val(hpcon) == 0)
    unix_error(ENOSYS, "pty_resize_conpty", Nothing);
  HRESULT hr = ocaml_resize_pseudo_console(
      (ocaml_hpcon)Nativeint_val(hpcon), ocaml_conpty_size(cols, rows));
  if (FAILED(hr))
    unix_error(ocaml_conpty_errno((DWORD)hr), "pty_resize_conpty", Nothing);
  CAMLreturn(Val_unit);
}

struct ocaml_conpty_close_request {
  ocaml_hpcon hpcon;
  ocaml_close_pseudo_console_fn close_fn;
};

static DWORD WINAPI ocaml_conpty_close_thread(void *param) {
  struct ocaml_conpty_close_request *request = param;
  request->close_fn(request->hpcon);
  free(request);
  return 0;
}

/* ClosePseudoConsole can block until the output pipe is drained
   (conhost flushes its final frame on close), and the caller is
   the single-threaded server loop that would do the draining, so
   the close runs on a detached thread; the output pipe then
   reaches EOF asynchronously and the OCaml poll drains the final
   bytes before reporting the exit. */
CAMLprim value ocaml_pty_close_conpty(value hpcon) {
  CAMLparam1(hpcon);
  ocaml_hpcon handle = (ocaml_hpcon)Nativeint_val(hpcon);
  if (handle && ocaml_conpty_load()) {
    struct ocaml_conpty_close_request *request = malloc(sizeof(*request));
    HANDLE thread = NULL;
    if (request) {
      request->hpcon = handle;
      request->close_fn = ocaml_close_pseudo_console;
      thread = CreateThread(NULL, 0, ocaml_conpty_close_thread, request, 0,
                            NULL);
    }
    if (thread) {
      CloseHandle(thread);
    } else {
      free(request);
      ocaml_close_pseudo_console(handle);
    }
  }
  CAMLreturn(Val_unit);
}

/* Non-blocking exit check on the process handle kept from
   CreateProcess: the pid is not in the OCaml runtime's
   create_process table, so Unix.waitpid cannot reap it.
   Returns None while running, Some exit_code once exited. */
CAMLprim value ocaml_pty_wait_conpty(value process_handle) {
  CAMLparam1(process_handle);
  CAMLlocal1(result);
  HANDLE handle = (HANDLE)Nativeint_val(process_handle);
  if (!handle) unix_error(EINVAL, "pty_wait_conpty", Nothing);
  DWORD wait = WaitForSingleObject(handle, 0);
  if (wait == WAIT_TIMEOUT) {
    CAMLreturn(Val_none);
  }
  if (wait != WAIT_OBJECT_0)
    unix_error(ocaml_conpty_errno(GetLastError()), "pty_wait_conpty",
               Nothing);
  DWORD exit_code = 0;
  if (!GetExitCodeProcess(handle, &exit_code))
    unix_error(ocaml_conpty_errno(GetLastError()), "pty_wait_conpty",
               Nothing);
  result = caml_alloc(1, 0);
  Store_field(result, 0, Val_int((int)exit_code));
  CAMLreturn(result);
}

/* Terminate the job (whole tree) when there is one, else just
   the shell process.  Best-effort like Unix.kill in kill_proc:
   already-exited is not an error. */
CAMLprim value ocaml_pty_kill_conpty(value process_handle, value job_handle) {
  CAMLparam2(process_handle, job_handle);
  HANDLE job = (HANDLE)Nativeint_val(job_handle);
  HANDLE process = (HANDLE)Nativeint_val(process_handle);
  if (job) {
    TerminateJobObject(job, 1);
  } else if (process) {
    TerminateProcess(process, 1);
  }
  CAMLreturn(Val_unit);
}

CAMLprim value ocaml_pty_close_handle_conpty(value handle) {
  CAMLparam1(handle);
  HANDLE win_handle = (HANDLE)Nativeint_val(handle);
  if (win_handle) CloseHandle(win_handle);
  CAMLreturn(Val_unit);
}

/* Pipe I/O on the ConPTY HANDLEs (see the spawn return comment
   for why these are not Unix.read/write on a file_descr).
   No runtime-lock release: writes are keystroke-sized and
   reads only happen after PeekNamedPipe reports data, so
   neither blocks materially, and the bytes buffer stays put. */
CAMLprim value ocaml_pty_write_pipe(value handle, value buf, value ofs,
                                    value len) {
  CAMLparam4(handle, buf, ofs, len);
  DWORD written = 0;
  if (!WriteFile((HANDLE)Nativeint_val(handle),
                 (char *)Bytes_val(buf) + Long_val(ofs),
                 (DWORD)Long_val(len), &written, NULL))
    unix_error(ocaml_conpty_errno(GetLastError()), "pty_write_pipe",
               Nothing);
  CAMLreturn(Val_long((intnat)written));
}

CAMLprim value ocaml_pty_read_pipe(value handle, value buf, value ofs,
                                   value len) {
  CAMLparam4(handle, buf, ofs, len);
  DWORD read_count = 0;
  if (!ReadFile((HANDLE)Nativeint_val(handle),
                (char *)Bytes_val(buf) + Long_val(ofs),
                (DWORD)Long_val(len), &read_count, NULL)) {
    DWORD error = GetLastError();
    if (error == ERROR_BROKEN_PIPE) CAMLreturn(Val_long(0));
    unix_error(ocaml_conpty_errno(error), "pty_read_pipe", Nothing);
  }
  CAMLreturn(Val_long((intnat)read_count));
}

CAMLprim value ocaml_pty_pipe_available(value handle) {
  CAMLparam1(handle);
  DWORD available = 0;
  if (PeekNamedPipe((HANDLE)Nativeint_val(handle), NULL, 0, NULL,
                    &available, NULL))
    CAMLreturn(Val_bool(available > 0));
  /* Broken pipe: a read returns EOF, so the pipe is readable. */
  CAMLreturn(Val_bool(GetLastError() == ERROR_BROKEN_PIPE));
}

#else /* !_WIN32: ConPTY externs exist so pty.ml links everywhere;
         they are never called off Windows. */

CAMLprim value ocaml_pty_spawn_conpty(value argv, value env, value cwd,
                                      value cols, value rows) {
  CAMLparam5(argv, env, cwd, cols, rows);
  (void)argv;
  (void)env;
  (void)cwd;
  (void)cols;
  (void)rows;
  unix_error(ENOSYS, "pty_spawn_conpty", Nothing);
  CAMLreturn(Val_unit); /* unreachable: unix_error raises */
}

CAMLprim value ocaml_pty_resize_conpty(value hpcon, value cols, value rows) {
  CAMLparam3(hpcon, cols, rows);
  (void)hpcon;
  (void)cols;
  (void)rows;
  unix_error(ENOSYS, "pty_resize_conpty", Nothing);
  CAMLreturn(Val_unit); /* unreachable: unix_error raises */
}

CAMLprim value ocaml_pty_close_conpty(value hpcon) {
  CAMLparam1(hpcon);
  (void)hpcon;
  CAMLreturn(Val_unit);
}

CAMLprim value ocaml_pty_wait_conpty(value process_handle) {
  CAMLparam1(process_handle);
  (void)process_handle;
  unix_error(ENOSYS, "pty_wait_conpty", Nothing);
  CAMLreturn(Val_unit); /* unreachable: unix_error raises */
}

CAMLprim value ocaml_pty_kill_conpty(value process_handle, value job_handle) {
  CAMLparam2(process_handle, job_handle);
  (void)process_handle;
  (void)job_handle;
  CAMLreturn(Val_unit);
}

CAMLprim value ocaml_pty_close_handle_conpty(value handle) {
  CAMLparam1(handle);
  (void)handle;
  CAMLreturn(Val_unit);
}

CAMLprim value ocaml_pty_write_pipe(value handle, value buf, value ofs,
                                    value len) {
  CAMLparam4(handle, buf, ofs, len);
  (void)handle;
  (void)buf;
  (void)ofs;
  (void)len;
  unix_error(ENOSYS, "pty_write_pipe", Nothing);
  CAMLreturn(Val_unit); /* unreachable: unix_error raises */
}

CAMLprim value ocaml_pty_read_pipe(value handle, value buf, value ofs,
                                   value len) {
  CAMLparam4(handle, buf, ofs, len);
  (void)handle;
  (void)buf;
  (void)ofs;
  (void)len;
  unix_error(ENOSYS, "pty_read_pipe", Nothing);
  CAMLreturn(Val_unit); /* unreachable: unix_error raises */
}

CAMLprim value ocaml_pty_pipe_available(value handle) {
  CAMLparam1(handle);
  (void)handle;
  CAMLreturn(Val_false);
}

#endif /* _WIN32 */

/* glibc 2.31 (Ubuntu 20.04 / Debian 11, the original's floor)
   compatibility for binaries built on newer glibc (build host
   Ubuntu 24.04, glibc 2.39).

   Dynamic symbols that would otherwise require > GLIBC_2.31, all
   pulled in by the prebuilt OCaml runtime / crt objects, not by
   our code:

   - fmod@GLIBC_2.38, hypot@GLIBC_2.35 (libm new defaults)
   - __isoc23_strtol@GLIBC_2.38 (C23 header redirect)
   - pthread_*, dlopen/dlclose/dlerror/dlsym, forkpty,
     __libc_start_main@GLIBC_2.34 (libpthread/libdl/libutil merged
     into libc in 2.34; on <=2.31 they live in those libraries at
     GLIBC_2.2.5)
   - pthread_sigmask@GLIBC_2.32, stat64/fstat64/lstat64@GLIBC_2.33

   A .symver pin only versions references from the same object, and
   the referencing objects are the prebuilt runtime, so each symbol
   is defined locally here and forwards to the host's real one,
   resolved with dlvsym pinned at GLIBC_2.2.5 from this object
   (the one reference we can pin; release/build.sh adds
   DT_NEEDED libdl/libpthread/libutil so <=2.31 hosts find them).
   stat64 has no 2.2.5 compat symbol left on new glibc, so the
   resolver tries a short version list. Nothing is bundled: the
   binary still dynamically links only system libraries.

   Kept in pty_stubs.c because that object is always linked; a
   separate stub archive member defining only these symbols is
   not pulled by the linker (shared libc/libm satisfy the
   references first). On a build host whose runtime references
   none of these, the definitions are harmless forwarders. */

/* x86_64 only: the 2.31 floor and the GLIBC_2.2.5 pin are x86_64
   release concerns. On aarch64 the base version is GLIBC_2.17, so
   fmod/hypot (2.17 + 2.38) resolve to NULL through the version list
   below and the first fmod call segfaults (seen in the TUI). */
#if defined(__linux__) && defined(__GLIBC__) && defined(__x86_64__) && \
    !defined(OCC_STATIC_BUILD)

#include <dlfcn.h>
#include <pthread.h>
#include <sys/stat.h>

/* GLIBC_2.2.5 exists only on x86_64; pinning it elsewhere
   (aarch64) breaks the link. Other architectures use the plain
   dlvsym reference and its default version. */
#if defined(__x86_64__)
extern void *ocaml_opencode_dlvsym(void *, const char *, const char *)
    __asm__("dlvsym");
__asm__(".symver dlvsym,dlvsym@GLIBC_2.2.5");
#else
#define ocaml_opencode_dlvsym dlvsym
#endif

static void *ocaml_opencode_resolve(const char *name) {
  static const char *versions[] = {"GLIBC_2.2.5", "GLIBC_2.33",
                                   "GLIBC_2.34", "GLIBC_2.35",
                                   "GLIBC_2.32", NULL};
  for (int i = 0; versions[i]; i++) {
    void *p = ocaml_opencode_dlvsym(RTLD_NEXT, name, versions[i]);
    if (p) return p;
  }
  return NULL;
}

/* Hidden visibility: these forwarders exist only to satisfy
   references from objects linked into this executable (prebuilt
   OCaml runtime / crt).  Exporting them put 24 libc-named symbols
   (dlopen, pthread_create, __libc_start_main, ...) in .dynsym
   despite --no-export-dynamic, so dlopened libraries and
   LD_PRELOAD would interpose on the forwarder instead of libc
   (third-party binary review, 0.1.191).  Hidden definitions
   still bind the in-executable references locally. */
#define OCAML_OPENCODE_SHIM(ret, name, params, args)                       \
  static ret (*ocaml_opencode_real_##name) params;                         \
  __attribute__((visibility("hidden"))) ret name params {                                                        \
    if (!ocaml_opencode_real_##name)                                       \
      ocaml_opencode_real_##name =                                         \
          (ret(*) params)ocaml_opencode_resolve(#name);                    \
    return ocaml_opencode_real_##name args;                                \
  }

OCAML_OPENCODE_SHIM(double, hypot, (double x, double y), (x, y))
OCAML_OPENCODE_SHIM(double, fmod, (double x, double y), (x, y))
OCAML_OPENCODE_SHIM(pid_t, forkpty,
                    (int *amaster, char *name, const struct termios *termp,
                     const struct winsize *winp),
                    (amaster, name, termp, winp))
OCAML_OPENCODE_SHIM(int, pthread_create,
                    (pthread_t *thread, const pthread_attr_t *attr,
                     void *(*start)(void *), void *arg),
                    (thread, attr, start, arg))
OCAML_OPENCODE_SHIM(int, pthread_join, (pthread_t thread, void **retval),
                    (thread, retval))
OCAML_OPENCODE_SHIM(int, pthread_once,
                    (pthread_once_t *once, void (*init)(void)),
                    (once, init))
OCAML_OPENCODE_SHIM(int, pthread_key_create,
                    (pthread_key_t *key, void (*destructor)(void *)),
                    (key, destructor))
OCAML_OPENCODE_SHIM(int, pthread_setspecific,
                    (pthread_key_t key, const void *value), (key, value))
OCAML_OPENCODE_SHIM(void *, pthread_getspecific, (pthread_key_t key), (key))
OCAML_OPENCODE_SHIM(int, pthread_mutexattr_init, (pthread_mutexattr_t *attr),
                    (attr))
OCAML_OPENCODE_SHIM(int, pthread_mutexattr_destroy,
                    (pthread_mutexattr_t *attr), (attr))
OCAML_OPENCODE_SHIM(int, pthread_mutexattr_settype,
                    (pthread_mutexattr_t *attr, int type), (attr, type))
OCAML_OPENCODE_SHIM(int, pthread_mutex_trylock, (pthread_mutex_t *mutex),
                    (mutex))
OCAML_OPENCODE_SHIM(int, pthread_sigmask,
                    (int how, const sigset_t *set, sigset_t *oldset),
                    (how, set, oldset))
OCAML_OPENCODE_SHIM(void *, dlopen, (const char *file, int mode), (file, mode))
OCAML_OPENCODE_SHIM(int, dlclose, (void *handle), (handle))
OCAML_OPENCODE_SHIM(char *, dlerror, (void), ())
OCAML_OPENCODE_SHIM(void *, dlsym, (void *handle, const char *name),
                    (handle, name))
OCAML_OPENCODE_SHIM(int, stat64, (const char *path, struct stat64 *buf),
                    (path, buf))
OCAML_OPENCODE_SHIM(int, fstat64, (int fd, struct stat64 *buf), (fd, buf))
/* spawn_stubs.c fd-kind probe: plain fstat is GLIBC_2.33 on new
   glibc (stat family moved), shim it like fstat64. */
OCAML_OPENCODE_SHIM(int, fstat, (int fd, struct stat *buf), (fd, buf))
OCAML_OPENCODE_SHIM(int, lstat64, (const char *path, struct stat64 *buf),
                    (path, buf))

/* crt1.o references __libc_start_main@GLIBC_2.34 on new glibc;
   define it locally and forward. Runs before constructors, so it
   resolves on first (only) call via the pinned dlvsym. */
__attribute__((visibility("hidden"))) int __libc_start_main(int (*main)(int, char **, char **), int argc,
                      char **argv, void (*init)(void), void (*fini)(void),
                      void (*rtld_fini)(void), void *stack_end) {
  typedef int (*start_main_fn)(int (*)(int, char **, char **), int, char **,
                               void (*)(void), void (*)(void),
                               void (*)(void), void *);
  start_main_fn real =
      (start_main_fn)ocaml_opencode_resolve("__libc_start_main");
  return real(main, argc, argv, init, fini, rtld_fini, stack_end);
}

extern long ocaml_opencode_strtol(const char *, char **, int)
    __asm__("strtol");

__attribute__((visibility("hidden"))) long __isoc23_strtol(const char *nptr, char **endptr, int base) {
  return ocaml_opencode_strtol(nptr, endptr, base);
}

/* lowmem2's /proc/self/maps parsing (lib/mem_stubs.c) calls
   sscanf, which the C23 headers redirect to
   __isoc23_sscanf@GLIBC_2.38; forward to the classic vsscanf. */
#include <stdarg.h>
extern int ocaml_opencode_vsscanf(const char *, const char *, va_list)
    __asm__("vsscanf");

__attribute__((visibility("hidden"))) int __isoc23_sscanf(const char *str, const char *format, ...) {
  va_list ap;
  va_start(ap, format);
  int r = ocaml_opencode_vsscanf(str, format, ap);
  va_end(ap);
  return r;
}

#endif

/* OCaml 4.14 Unix has no unsetenv; index.ts deletes
   OSC7577_TOKEN so it never reaches children. */
CAMLprim value ocaml_unsetenv(value name) {
  CAMLparam1(name);
#ifdef _WIN32
  /* _putenv_s with an empty value deletes from the CRT environ;
     SetEnvironmentVariableA deletes from the Win32 environment
     block CreateProcess children inherit. Do both. */
  _putenv_s(String_val(name), "");
  SetEnvironmentVariableA(String_val(name), NULL);
#else
  unsetenv(String_val(name));
#endif
  CAMLreturn(Val_unit);
}

/* uname(2) field without forking /bin/sh -c uname at startup:
   0=sysname 1=machine 2=release, "" on failure. */
CAMLprim value ocaml_uname_field(value which) {
  CAMLparam1(which);
#if defined(_WIN32)
  const char *field = "";
  switch (Int_val(which)) {
  case 0: field = "Windows_NT"; break;
  case 1: {
    const char *arch = getenv("PROCESSOR_ARCHITECTURE");
    if (arch) field = arch;
    break;
  }
  default: break;
  }
  CAMLreturn(caml_copy_string(field));
#else
  struct utsname uts;
  const char *field = "";
  if (uname(&uts) == 0) {
    switch (Int_val(which)) {
    case 0: field = uts.sysname; break;
    case 1: field = uts.machine; break;
    case 2: field = uts.release; break;
    default: break;
    }
  }
  CAMLreturn(caml_copy_string(field));
#endif
}

/* Total physical memory in KiB, 0 when unknown: /proc/meminfo
   on Linux, hw.memsize on macOS, GlobalMemoryStatusEx on
   Windows.  Drives the low-memory tier choice. */
CAMLprim value ocaml_platform_mem_total_kb(value unit) {
  CAMLparam1(unit);
  long kb = 0;
#if defined(_WIN32)
  MEMORYSTATUSEX status;
  status.dwLength = sizeof(status);
  if (GlobalMemoryStatusEx(&status))
    kb = (long)(status.ullTotalPhys / 1024);
#elif defined(__APPLE__)
  {
    unsigned long long memsize = 0;
    size_t len = sizeof(memsize);
    if (sysctlbyname("hw.memsize", &memsize, &len, NULL, 0) == 0)
      kb = (long)(memsize / 1024);
  }
#elif defined(__linux__)
  {
    FILE *f = fopen("/proc/meminfo", "r");
    if (f) {
      char line[256];
      while (fgets(line, sizeof line, f)) {
        if (sscanf(line, "MemTotal: %ld kB", &kb) == 1) break;
      }
      fclose(f);
    }
  }
#endif
  CAMLreturn(Val_long(kb));
}
