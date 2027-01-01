/* ococrt C shim: subprocess / pty / termios / signals for Rattle.
 *
 * Rattle std has no process::Command and no pty/termios surface, so
 * these go through extern "C" (see rt/C-SHIM.md). Semantics follow
 * the original OCaml stubs (lib/pty_stubs.c, lib/term_stubs.c,
 * lib/spawn_stubs.c), with one deliberate improvement: exec/chdir
 * failure in the child is reported to the parent as -errno over a
 * close-on-exec error pipe instead of surfacing as exit code 1.
 *
 * Convention: every function returns 0 on success or -errno on
 * failure, except ocsh_isatty which returns 1/0/-errno. Nothing
 * fakes success. Linux x86_64 first; other platforms fail loudly
 * with -ENOSYS where the facility does not exist.
 */
#ifndef OCOC_CSHIM_H
#define OCOC_CSHIM_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* stdio modes for ocsh_spawn */
#define OCSH_INHERIT 0 /* keep the parent's fd */
#define OCSH_PIPE 1    /* create a pipe; parent end returned */
#define OCSH_FD 2      /* dup2 the given fd */
#define OCSH_NULL 3    /* /dev/null (read for stdin, write else) */

/* Spawn argv[0] (PATH lookup via execvp). argv is NULL-terminated
 * and includes argv[0]. envp NULL means inherit environ, otherwise
 * a NULL-terminated "KEY=value" array replacing it. cwd NULL or ""
 * means inherit. For each stdio stream, mode selects inherit /
 * pipe / given fd / /dev/null; parent_* receive the parent pipe
 * end when mode is OCSH_PIPE and -1 otherwise. On success *out_pid
 * is the child pid. On failure returns -errno (including the
 * child's exec/chdir errno) and no child is left running. */
int ocsh_spawn(const char *const *argv, const char *const *envp,
               const char *cwd, int stdin_mode, int stdout_mode,
               int stderr_mode, int stdin_fd, int stdout_fd,
               int stderr_fd, int *out_pid, int *parent_stdin,
               int *parent_stdout, int *parent_stderr);

/* ocsh_spawn_ex flags. OCSH_SPAWN_SETSID: the child calls setsid()
 * before stdio setup/exec, so it leads its own session/process
 * group (kill_tree signals -pid); a setsid failure is reported
 * over the error pipe like an exec failure. */
#define OCSH_SPAWN_SETSID 1
int ocsh_spawn_ex(const char *const *argv, const char *const *envp,
                  const char *cwd, int stdin_mode, int stdout_mode,
                  int stderr_mode, int stdin_fd, int stdout_fd,
                  int stderr_fd, int flags, int *out_pid,
                  int *parent_stdin, int *parent_stdout,
                  int *parent_stderr);

/* setsid() for the calling process; *out_sid is the new session
 * id (= pid). Fails with -EPERM for a process-group leader. */
int ocsh_setsid(int *out_sid);

/* fork(): *out_pid is 0 in the child, the child pid in the
 * parent; -errno on failure. The child must only run work that
 * tolerates a copied address space (locks held by other threads
 * at fork time stay locked in the child) and leave via
 * ocsh_exit, never returning into parent cleanup. */
int ocsh_fork(int *out_pid);
void ocsh_exit(int code); /* _exit: no atexit, no flush */

/* waitpid wrapper. options is passed through (0, WNOHANG=1, ...).
 * On reap: *kind 0 = exited (*code = exit status), 1 = signaled
 * (*code = signal), 2 = stopped (*code = signal), 3 = continued.
 * With WNOHANG and no state change returns 0 with *kind = -1. */
int ocsh_wait(int pid, int options, int *kind, int *code);

int ocsh_kill(int pid, int sig);
int ocsh_pipe(int *read_fd, int *write_fd); /* both FD_CLOEXEC */
int ocsh_dup2(int old_fd, int new_fd);
int ocsh_close(int fd);
int ocsh_set_cloexec(int fd, int on);
int ocsh_set_nonblock(int fd, int on);

/* PTY. ocsh_pty_spawn mirrors ocaml_pty_spawn: forkpty gives the
 * child a controlling terminal in its own session, winsize set
 * before exec, SIGPIPE reset to default in the child, master fd
 * FD_CLOEXEC in the parent. envp/cwd as in ocsh_spawn. */
int ocsh_pty_spawn(const char *const *argv, const char *const *envp,
                   const char *cwd, int cols, int rows, int *out_pid,
                   int *out_master);
int ocsh_pty_open(int *out_master, int *out_slave, int cols, int rows);
int ocsh_winsize_set(int fd, int cols, int rows);
int ocsh_winsize_get(int fd, int *cols, int *rows);

/* Termios raw mode. saved is an opaque caller buffer holding the
 * previous termios; pass cap >= ocsh_termios_size(). Raw mode is
 * cfmakeraw. Restore puts the saved state back verbatim. */
int ocsh_termios_size(void);
int ocsh_term_raw(int fd, void *saved, size_t cap);
int ocsh_term_restore(int fd, const void *saved);
int ocsh_isatty(int fd); /* 1 yes, 0 no, -errno on error */

/* Signals. ignore/default install SIG_IGN/SIG_DFL via sigaction. */
int ocsh_signal_ignore(int sig);
int ocsh_signal_default(int sig);

/* Terminal restore on signals, mirroring lib/term_stubs.c: capture
 * the current stdin termios and arm handlers (SIGINT/TERM/HUP/
 * QUIT/SEGV/ABRT/BUS/FPE) that, when active and in the installing
 * process, write seq to stdout, restore termios, reset the
 * disposition and re-raise. Call install before raw mode. */
int ocsh_term_restore_install(const char *seq, size_t len);
int ocsh_term_restore_set_active(int active);

/* strerror into a caller buffer; returns 0 or -errno. */
int ocsh_strerror(int err, char *buf, size_t cap);

/* Broken-down local time (Unix.localtime / Unix.mktime shape).
 * fields[9] = sec, min, hour, mday, mon (0-11), year (since
 * 1900), wday (0=Sunday), yday, isdst. ocsh_localtime truncates
 * t toward zero like OCaml's time_t_of_float and rejects
 * non-finite / out-of-range input with -EINVAL/-EOVERFLOW.
 * ocsh_mktime interprets fields as local time (isdst >0 / =0 /
 * <0 passed through), normalizing out-of-range fields the way
 * mktime does; -1 is a valid result (1969-12-31 23:59:59 local
 * in some zones), so failure is decided by errno, not value. */
int ocsh_localtime(double t, long long *fields);
int ocsh_mktime(const long long *fields, double *out_t);

/* setenv(name, value, 1) + tzset(), so a following
 * ocsh_localtime sees a changed TZ (Unix.putenv shape). */
int ocsh_putenv(const char *name, const char *value);

/* CSPRNG bytes into buf[0..len): getrandom(2), /dev/urandom
 * fallback (sq_stubs.c caml_sq_random_bytes POSIX shape).
 * Returns 0 or -errno; on failure the buffer contents are
 * unspecified and must not be used. len == 0 succeeds. */
int ocsh_random_bytes(unsigned char *buf, size_t len);

/* Unix.socketpair PF_UNIX SOCK_STREAM: both ends FD_CLOEXEC
 * (the OCaml call sites set close-on-exec right after creating
 * the pair; doing it atomically here only removes the race). */
int ocsh_socketpair(int *out_a, int *out_b);

/* Unix.shutdown: how 0 = SHUT_RD, 1 = SHUT_WR, 2 = SHUT_RDWR
 * (OCaml SHUTDOWN_RECEIVE/SEND/ALL order). Other how: -EINVAL. */
int ocsh_shutdown(int fd, int how);

/* Http_server.listen: getaddrinfo(host, port, SOCK_STREAM),
 * first result, socket + FD_CLOEXEC + SO_REUSEADDR (+
 * IPV6_ONLY=0 best-effort on v6), bind, listen(128).
 * *out_fd is the listening fd; -errno on failure (EADDRINUSE
 * preserved so callers can try the next port), -EAI_NONAME
 * mapped to -ENOENT when the host does not resolve. */
int ocsh_bind_listen(const char *host, int port, int *out_fd);

/* Platform.Process.select [fd] [] [] timeout, single-fd readable
 * form: waits up to timeout_secs (negative waits forever, like
 * Unix.select with a negative timeout) for fd to become readable.
 * *out_ready is 1 when readable (including EOF/error pending,
 * which select reports as readable), 0 on timeout. EINTR is
 * retried against the original deadline, matching the OCaml
 * callers' remaining-time recomputation. fd >= FD_SETSIZE fails
 * loudly with -EINVAL instead of overflowing fd_set. */
int ocsh_select_readable(int fd, double timeout_secs, int *out_ready);

/* Unix.lockf fd F_LOCK/F_ULOCK 0: flock(2) LOCK_EX (blocking) /
 * LOCK_UN on the whole file. lock != 0 takes, 0 releases. */
int ocsh_flock(int fd, int lock);

/* Signal delivery through a self-pipe, for Sys.signal Handle:
 * ocsh_signal_pipe creates the pipe once (both ends FD_CLOEXEC,
 * write end nonblocking) and returns its read fd in *out_read_fd;
 * repeat calls return the same fd. ocsh_signal_watch(sig) installs
 * a handler that writes the signal number as one byte to the pipe
 * (async-signal-safe; a full pipe drops the byte, the pending
 * bytes still wake the reader). The reader thread owns dispatch
 * to the registered handler, so no Rattle code runs in signal
 * context. Watch replaces any previous disposition for sig;
 * restore with ocsh_signal_ignore/default. */
int ocsh_signal_pipe(int *out_read_fd);
int ocsh_signal_watch(int sig);

#ifdef __cplusplus
}
#endif

#endif /* OCOC_CSHIM_H */

/* sqrequest Happy-Eyeballs race: nonblocking connect to a
 * numeric IP literal. *out_fd set whenever a socket was
 * created. Returns 0 connected, 1 pending, -errno failed.
 * O_NONBLOCK left on; caller clears on the winner. */
int ocsh_connect_nonblock(const char *host, int port, int *out_fd);

/* Unix.select [] fds fds wait: ready[i]=1 when fds[i] is
 * writable or exceptional. Returns 0 or -errno (-EINTR for
 * the caller's retry). */
int ocsh_select_writable(const int *fds, int n, double timeout_secs,
                         unsigned char *ready);

/* Unix.getsockopt_error: *out_err 0 = no pending error, else
 * errno value. Returns 0 or -errno. */
int ocsh_getsockopt_error(int fd, int *out_err);

/* statvfs(2) disk capacity: total/free out-params in bytes.
 * Returns 0 or -errno. */
int ocsh_statvfs(const char *path, double *out_total, double *out_free);
