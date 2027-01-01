/* ococrt C shim implementation. See ococ_cshim.h for the contract.
 * Linux/POSIX only in this slice; anything unavailable returns
 * -ENOSYS loudly instead of faking success. */
#define _GNU_SOURCE
#include "ococ_cshim.h"

#include <errno.h>
#if defined(__GLIBC__)
#include <malloc.h>
#endif
#include <fcntl.h>
#include <pty.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <math.h>
#include <unistd.h>
#include <sys/random.h>
#include <sys/socket.h>
#include <netdb.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <sys/file.h>
#include <sys/select.h>

extern char **environ;

static int neg_errno(void) { return errno ? -errno : -EIO; }

static int set_cloexec_fd(int fd) {
  int flags = fcntl(fd, F_GETFD);
  if (flags < 0) return -1;
  return fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
}

/* Child-side: report errno to the parent, then die. */
static void child_fail(int errpipe_w, int err) {
  ssize_t ignored = write(errpipe_w, &err, sizeof(err));
  (void)ignored;
  _exit(127);
}

/* Parent-side: read the error pipe. 0 = exec succeeded (EOF),
 * otherwise the child's errno. */
static int read_child_error(int errpipe_r) {
  int err = 0;
  size_t got = 0;
  char *p = (char *)&err;
  while (got < sizeof(err)) {
    ssize_t n = read(errpipe_r, p + got, sizeof(err) - got);
    if (n == 0) break; /* EOF: exec closed the pipe */
    if (n < 0) {
      if (errno == EINTR) continue;
      return errno;
    }
    got += (size_t)n;
  }
  return got == sizeof(err) ? err : 0;
}

struct stdio_plan {
  int mode;
  int given_fd;
  int parent_end; /* pipe end kept by parent, -1 if none */
  int child_end;  /* pipe end dup2'ed in child, -1 if none */
};

static int plan_stdio(struct stdio_plan *plan, int mode, int given_fd,
                      int is_stdin) {
  plan->mode = mode;
  plan->given_fd = given_fd;
  plan->parent_end = -1;
  plan->child_end = -1;
  if (mode == OCSH_PIPE) {
    int fds[2];
    if (pipe(fds) != 0) return neg_errno();
    /* Parent reads stdout/stderr, writes stdin. */
    plan->parent_end = is_stdin ? fds[1] : fds[0];
    plan->child_end = is_stdin ? fds[0] : fds[1];
    set_cloexec_fd(plan->parent_end);
    set_cloexec_fd(plan->child_end);
  } else if (mode != OCSH_INHERIT && mode != OCSH_FD && mode != OCSH_NULL) {
    return -EINVAL;
  }
  return 0;
}

static void close_plan_parent(struct stdio_plan *plan) {
  if (plan->parent_end >= 0) close(plan->parent_end);
  plan->parent_end = -1;
}

/* Child-side stdio setup; dies via child_fail on error. */
static void child_stdio(struct stdio_plan *plans, int index,
                        int errpipe_w) {
  struct stdio_plan *plan = &plans[index];
  int target = index;
  int is_stdin = index == 0;
  int src = -1;
  if (plan->mode == OCSH_INHERIT) return;
  if (plan->mode == OCSH_PIPE) src = plan->child_end;
  if (plan->mode == OCSH_FD) src = plan->given_fd;
  if (plan->mode == OCSH_NULL) {
    src = open("/dev/null", is_stdin ? O_RDONLY : O_WRONLY);
    if (src < 0) child_fail(errpipe_w, errno);
  }
  if (src != target) {
    if (dup2(src, target) < 0) child_fail(errpipe_w, errno);
    /* The same given fd may serve two targets (stdout and
       stderr merged onto one pipe, the sqlite3 shape): closing
       the source after the first dup2 would make the second
       dup2 fail EBADF. Keep it while a later plan needs it. */
    int needed_later = 0;
    for (int j = index + 1; j < 3; j++) {
      int later_src = plans[j].mode == OCSH_PIPE ? plans[j].child_end
                      : plans[j].mode == OCSH_FD ? plans[j].given_fd
                                                 : -1;
      if (later_src == src) needed_later = 1;
    }
    if (!needed_later && src > 2) close(src);
  }
}

static int spawn_impl(const char *const *argv, const char *const *envp,
               const char *cwd, int stdin_mode, int stdout_mode,
               int stderr_mode, int stdin_fd, int stdout_fd,
               int stderr_fd, int flags, int *out_pid, int *parent_stdin,
               int *parent_stdout, int *parent_stderr) {
  if (!argv || !argv[0] || !out_pid) return -EINVAL;
  if (flags & ~OCSH_SPAWN_SETSID) return -EINVAL;
  struct stdio_plan plans[3];
  int modes[3] = {stdin_mode, stdout_mode, stderr_mode};
  int givens[3] = {stdin_fd, stdout_fd, stderr_fd};
  for (int i = 0; i < 3; i++) {
    int rc = plan_stdio(&plans[i], modes[i], givens[i], i == 0);
    if (rc != 0) {
      for (int j = 0; j < i; j++) {
        close_plan_parent(&plans[j]);
        if (plans[j].child_end >= 0) close(plans[j].child_end);
      }
      return rc;
    }
  }
  int errpipe[2];
  if (pipe(errpipe) != 0) {
    int rc = neg_errno();
    for (int i = 0; i < 3; i++) {
      close_plan_parent(&plans[i]);
      if (plans[i].child_end >= 0) close(plans[i].child_end);
    }
    return rc;
  }
  set_cloexec_fd(errpipe[0]);
  set_cloexec_fd(errpipe[1]); /* EOF on successful exec */

  pid_t pid = fork();
  if (pid < 0) {
    int rc = neg_errno();
    close(errpipe[0]);
    close(errpipe[1]);
    for (int i = 0; i < 3; i++) {
      close_plan_parent(&plans[i]);
      if (plans[i].child_end >= 0) close(plans[i].child_end);
    }
    return rc;
  }
  if (pid == 0) {
    close(errpipe[0]);
    signal(SIGPIPE, SIG_DFL);
    if ((flags & OCSH_SPAWN_SETSID) && setsid() < 0)
      child_fail(errpipe[1], errno);
    for (int i = 0; i < 3; i++) {
      if (plans[i].parent_end >= 0) close(plans[i].parent_end);
      child_stdio(plans, i, errpipe[1]);
    }
    if (cwd && cwd[0] != '\0' && chdir(cwd) != 0)
      child_fail(errpipe[1], errno);
    if (envp) environ = (char **)envp;
    execvp(argv[0], (char *const *)argv);
    child_fail(errpipe[1], errno);
  }
  close(errpipe[1]);
  for (int i = 0; i < 3; i++)
    if (plans[i].child_end >= 0) close(plans[i].child_end);
  int child_err = read_child_error(errpipe[0]);
  close(errpipe[0]);
  if (child_err != 0) {
    int status;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
    }
    for (int i = 0; i < 3; i++) close_plan_parent(&plans[i]);
    return -child_err;
  }
  *out_pid = (int)pid;
  if (parent_stdin) *parent_stdin = plans[0].parent_end;
  if (parent_stdout) *parent_stdout = plans[1].parent_end;
  if (parent_stderr) *parent_stderr = plans[2].parent_end;
  return 0;
}

int ocsh_wait(int pid, int options, int *kind, int *code) {
  if (!kind || !code) return -EINVAL;
  int status;
  pid_t r;
  do {
    r = waitpid((pid_t)pid, &status, options);
  } while (r < 0 && errno == EINTR);
  if (r < 0) return neg_errno();
  if (r == 0) { /* WNOHANG, no state change */
    *kind = -1;
    *code = 0;
    return 0;
  }
  if (WIFEXITED(status)) {
    *kind = 0;
    *code = WEXITSTATUS(status);
  } else if (WIFSIGNALED(status)) {
    *kind = 1;
    *code = WTERMSIG(status);
  } else if (WIFSTOPPED(status)) {
    *kind = 2;
    *code = WSTOPSIG(status);
  } else if (WIFCONTINUED(status)) {
    *kind = 3;
    *code = 0;
  } else {
    return -EIO;
  }
  return 0;
}

int ocsh_kill(int pid, int sig) {
  return kill((pid_t)pid, sig) == 0 ? 0 : neg_errno();
}

int ocsh_pipe(int *read_fd, int *write_fd) {
  if (!read_fd || !write_fd) return -EINVAL;
  int fds[2];
  if (pipe(fds) != 0) return neg_errno();
  set_cloexec_fd(fds[0]);
  set_cloexec_fd(fds[1]);
  *read_fd = fds[0];
  *write_fd = fds[1];
  return 0;
}

int ocsh_dup2(int old_fd, int new_fd) {
  return dup2(old_fd, new_fd) < 0 ? neg_errno() : 0;
}

int ocsh_close(int fd) { return close(fd) == 0 ? 0 : neg_errno(); }

int ocsh_set_cloexec(int fd, int on) {
  int flags = fcntl(fd, F_GETFD);
  if (flags < 0) return neg_errno();
  flags = on ? (flags | FD_CLOEXEC) : (flags & ~FD_CLOEXEC);
  return fcntl(fd, F_SETFD, flags) < 0 ? neg_errno() : 0;
}

int ocsh_set_nonblock(int fd, int on) {
  int flags = fcntl(fd, F_GETFL);
  if (flags < 0) return neg_errno();
  flags = on ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK);
  return fcntl(fd, F_SETFL, flags) < 0 ? neg_errno() : 0;
}

int ocsh_pty_spawn(const char *const *argv, const char *const *envp,
                   const char *cwd, int cols, int rows, int *out_pid,
                   int *out_master) {
  if (!argv || !argv[0] || !out_pid || !out_master) return -EINVAL;
  int errpipe[2];
  if (pipe(errpipe) != 0) return neg_errno();
  set_cloexec_fd(errpipe[0]);
  set_cloexec_fd(errpipe[1]);
  struct winsize ws;
  memset(&ws, 0, sizeof(ws));
  ws.ws_col = (unsigned short)cols;
  ws.ws_row = (unsigned short)rows;
  int master = -1;
  pid_t pid = forkpty(&master, NULL, NULL, &ws);
  if (pid < 0) {
    int rc = neg_errno();
    close(errpipe[0]);
    close(errpipe[1]);
    return rc;
  }
  if (pid == 0) {
    close(errpipe[0]);
    signal(SIGPIPE, SIG_DFL);
    if (cwd && cwd[0] != '\0' && chdir(cwd) != 0)
      child_fail(errpipe[1], errno);
    if (envp) environ = (char **)envp;
    execvp(argv[0], (char *const *)argv);
    child_fail(errpipe[1], errno);
  }
  close(errpipe[1]);
  set_cloexec_fd(master);
  int child_err = read_child_error(errpipe[0]);
  close(errpipe[0]);
  if (child_err != 0) {
    int status;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
    }
    close(master);
    return -child_err;
  }
  *out_pid = (int)pid;
  *out_master = master;
  return 0;
}

int ocsh_pty_open(int *out_master, int *out_slave, int cols, int rows) {
  if (!out_master || !out_slave) return -EINVAL;
  struct winsize ws;
  memset(&ws, 0, sizeof(ws));
  ws.ws_col = (unsigned short)cols;
  ws.ws_row = (unsigned short)rows;
  int master = -1, slave = -1;
  if (openpty(&master, &slave, NULL, NULL, &ws) != 0) return neg_errno();
  set_cloexec_fd(master);
  set_cloexec_fd(slave);
  *out_master = master;
  *out_slave = slave;
  return 0;
}

int ocsh_winsize_set(int fd, int cols, int rows) {
  struct winsize ws;
  memset(&ws, 0, sizeof(ws));
  ws.ws_col = (unsigned short)cols;
  ws.ws_row = (unsigned short)rows;
  return ioctl(fd, TIOCSWINSZ, &ws) == 0 ? 0 : neg_errno();
}

int ocsh_winsize_get(int fd, int *cols, int *rows) {
  if (!cols || !rows) return -EINVAL;
  struct winsize ws;
  memset(&ws, 0, sizeof(ws));
  if (ioctl(fd, TIOCGWINSZ, &ws) != 0) return neg_errno();
  *cols = ws.ws_col;
  *rows = ws.ws_row;
  return 0;
}

int ocsh_termios_size(void) { return (int)sizeof(struct termios); }

int ocsh_term_raw(int fd, void *saved, size_t cap) {
  if (!saved || cap < sizeof(struct termios)) return -EINVAL;
  struct termios cur;
  if (tcgetattr(fd, &cur) != 0) return neg_errno();
  memcpy(saved, &cur, sizeof(cur));
  struct termios raw = cur;
  cfmakeraw(&raw);
  if (tcsetattr(fd, TCSANOW, &raw) != 0) return neg_errno();
  return 0;
}

int ocsh_term_restore(int fd, const void *saved) {
  if (!saved) return -EINVAL;
  struct termios tio;
  memcpy(&tio, saved, sizeof(tio));
  return tcsetattr(fd, TCSANOW, &tio) == 0 ? 0 : neg_errno();
}

int ocsh_isatty(int fd) {
  errno = 0;
  int r = isatty(fd);
  if (r == 1) return 1;
  return errno ? -errno : 0;
}

static int install_disposition(int sig, void (*handler)(int)) {
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = handler;
  sigemptyset(&sa.sa_mask);
  return sigaction(sig, &sa, NULL) == 0 ? 0 : neg_errno();
}

int ocsh_signal_ignore(int sig) { return install_disposition(sig, SIG_IGN); }
int ocsh_signal_default(int sig) { return install_disposition(sig, SIG_DFL); }

/* Terminal restore on signals: same shape as lib/term_stubs.c. */
static char restore_seq[256];
static size_t restore_len = 0;
static volatile sig_atomic_t restore_active = 0;
static pid_t restore_owner = 0;
static struct termios saved_termios;
static int have_termios = 0;

static void restore_handler(int sig) {
  if (restore_active && getpid() == restore_owner) {
    restore_active = 0;
    if (restore_len > 0) {
      ssize_t ignored = write(STDOUT_FILENO, restore_seq, restore_len);
      (void)ignored;
    }
    if (have_termios) tcsetattr(STDIN_FILENO, TCSANOW, &saved_termios);
  }
  signal(sig, SIG_DFL);
  sigset_t set;
  sigemptyset(&set);
  sigaddset(&set, sig);
  sigprocmask(SIG_UNBLOCK, &set, NULL);
  raise(sig);
  _exit(128 + sig);
}

int ocsh_term_restore_install(const char *seq, size_t len) {
  if (!seq && len > 0) return -EINVAL;
  if (len >= sizeof(restore_seq)) len = sizeof(restore_seq) - 1;
  if (len > 0) memcpy(restore_seq, seq, len);
  restore_len = len;
  restore_owner = getpid();
  have_termios = tcgetattr(STDIN_FILENO, &saved_termios) == 0;
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = restore_handler;
  sigemptyset(&sa.sa_mask);
  int sigs[] = {SIGINT, SIGTERM, SIGHUP, SIGQUIT,
                SIGSEGV, SIGABRT, SIGBUS, SIGFPE};
  for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++) {
    if (sigaction(sigs[i], &sa, NULL) != 0) return neg_errno();
  }
  return 0;
}

int ocsh_term_restore_set_active(int active) {
  restore_active = active ? 1 : 0;
  return 0;
}

int ocsh_strerror(int err, char *buf, size_t cap) {
  if (!buf || cap == 0) return -EINVAL;
  const char *msg = strerror(err < 0 ? -err : err);
  size_t len = strlen(msg);
  if (len >= cap) len = cap - 1;
  memcpy(buf, msg, len);
  buf[len] = '\0';
  return 0;
}

int ocsh_spawn(const char *const *argv, const char *const *envp,
               const char *cwd, int stdin_mode, int stdout_mode,
               int stderr_mode, int stdin_fd, int stdout_fd,
               int stderr_fd, int *out_pid, int *parent_stdin,
               int *parent_stdout, int *parent_stderr) {
  return spawn_impl(argv, envp, cwd, stdin_mode, stdout_mode, stderr_mode,
                    stdin_fd, stdout_fd, stderr_fd, 0, out_pid, parent_stdin,
                    parent_stdout, parent_stderr);
}

int ocsh_spawn_ex(const char *const *argv, const char *const *envp,
                  const char *cwd, int stdin_mode, int stdout_mode,
                  int stderr_mode, int stdin_fd, int stdout_fd,
                  int stderr_fd, int flags, int *out_pid,
                  int *parent_stdin, int *parent_stdout,
                  int *parent_stderr) {
  return spawn_impl(argv, envp, cwd, stdin_mode, stdout_mode, stderr_mode,
                    stdin_fd, stdout_fd, stderr_fd, flags, out_pid,
                    parent_stdin, parent_stdout, parent_stderr);
}

int ocsh_setsid(int *out_sid) {
  pid_t sid = setsid();
  if (sid < 0) return neg_errno();
  if (out_sid) *out_sid = (int)sid;
  return 0;
}

int ocsh_fork(int *out_pid) {
  if (!out_pid) return -EINVAL;
  pid_t pid = fork();
  if (pid < 0) return neg_errno();
  *out_pid = (int)pid;
  return 0;
}

void ocsh_exit(int code) { _exit(code); }

int ocsh_bind_listen(const char *host, int port, int *out_fd) {
  if (!host || !out_fd || port < 0 || port > 65535) return -EINVAL;
  char service[8];
  snprintf(service, sizeof(service), "%d", port);
  struct addrinfo hints;
  memset(&hints, 0, sizeof(hints));
  hints.ai_socktype = SOCK_STREAM;
  struct addrinfo *res = NULL;
  int gai = getaddrinfo(host, service, &hints, &res);
  if (gai != 0) return gai == EAI_NONAME ? -ENOENT : -EIO;
  if (!res) return -ENOENT;
  int fd = socket(res->ai_family, SOCK_STREAM, 0);
  if (fd < 0) {
    int e = neg_errno();
    freeaddrinfo(res);
    return e;
  }
  int flags = fcntl(fd, F_GETFD);
  if (flags >= 0) fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
  int one = 1;
  setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
  if (res->ai_family == AF_INET6) {
    int zero = 0;
    setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &zero, sizeof(zero));
  }
  if (bind(fd, res->ai_addr, res->ai_addrlen) != 0 || listen(fd, 128) != 0) {
    int e = neg_errno();
    close(fd);
    freeaddrinfo(res);
    return e;
  }
  freeaddrinfo(res);
  *out_fd = fd;
  return 0;
}

int ocsh_localtime(double t, long long *fields) {
  if (!fields) return -EINVAL;
  if (!isfinite(t)) return -EINVAL;
  /* time_t is 64-bit on the supported targets; reject values a
   * cast would silently wrap. */
  if (t > 9.0e18 || t < -9.0e18) return -EOVERFLOW;
  time_t tt = (time_t)t; /* truncates toward zero, as OCaml */
  struct tm tmv;
  errno = 0;
  if (!localtime_r(&tt, &tmv)) return errno ? -errno : -EOVERFLOW;
  fields[0] = tmv.tm_sec;
  fields[1] = tmv.tm_min;
  fields[2] = tmv.tm_hour;
  fields[3] = tmv.tm_mday;
  fields[4] = tmv.tm_mon;
  fields[5] = tmv.tm_year;
  fields[6] = tmv.tm_wday;
  fields[7] = tmv.tm_yday;
  fields[8] = tmv.tm_isdst;
  return 0;
}

int ocsh_mktime(const long long *fields, double *out_t) {
  if (!fields || !out_t) return -EINVAL;
  struct tm tmv;
  memset(&tmv, 0, sizeof(tmv));
  /* struct tm fields are int; reject what a cast would wrap.
   * mktime itself normalizes merely out-of-range values. */
  for (int i = 0; i < 9; i++)
    if (fields[i] > 2000000000LL || fields[i] < -2000000000LL)
      return -EOVERFLOW;
  tmv.tm_sec = (int)fields[0];
  tmv.tm_min = (int)fields[1];
  tmv.tm_hour = (int)fields[2];
  tmv.tm_mday = (int)fields[3];
  tmv.tm_mon = (int)fields[4];
  tmv.tm_year = (int)fields[5];
  tmv.tm_wday = (int)fields[6];
  tmv.tm_yday = (int)fields[7];
  tmv.tm_isdst = fields[8] > 0 ? 1 : (fields[8] < 0 ? -1 : 0);
  errno = 0;
  time_t tt = mktime(&tmv);
  if (tt == (time_t)-1 && errno != 0) return -errno;
  *out_t = (double)tt;
  return 0;
}

int ocsh_putenv(const char *name, const char *value) {
  if (!name || !name[0] || strchr(name, '=') || !value) return -EINVAL;
  if (setenv(name, value, 1) != 0) return neg_errno();
  tzset(); /* a changed TZ must reach the next localtime */
  return 0;
}

/* CSPRNG bytes (sqrequest/sq_stubs.c caml_sq_random_bytes shape:
 * BCryptGenRandom on Windows there, /dev/urandom on POSIX; this
 * shim is Linux/POSIX, so getrandom(2) first and /dev/urandom
 * when the syscall is unavailable). Never fake randomness: any
 * failure is -errno and the caller must not use the buffer. */
int ocsh_random_bytes(unsigned char *buf, size_t len) {
  if (len == 0) return 0;
  if (!buf) return -EINVAL;
  size_t off = 0;
  while (off < len) {
    ssize_t got = getrandom(buf + off, len - off, 0);
    if (got < 0 && errno == EINTR) continue;
    if (got < 0 && (errno == ENOSYS || errno == EINVAL)) break;
    if (got <= 0) return neg_errno();
    off += (size_t)got;
  }
  if (off == len) return 0;
  int fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
  if (fd < 0) return neg_errno();
  while (off < len) {
    ssize_t got = read(fd, buf + off, len - off);
    if (got < 0 && errno == EINTR) continue;
    if (got <= 0) {
      int e = errno ? errno : EIO;
      close(fd);
      return -e;
    }
    off += (size_t)got;
  }
  close(fd);
  return 0;
}

/* Socketpair / shutdown / select / flock / signal self-pipe:
 * the Unix.* and Platform.Process.select surfaces Rattle std
 * does not have (round 6 shard 6). */

int ocsh_socketpair(int *out_a, int *out_b) {
  int fds[2];
  if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, fds) != 0)
    return neg_errno();
  *out_a = fds[0];
  *out_b = fds[1];
  return 0;
}

int ocsh_shutdown(int fd, int how) {
  int native_how;
  switch (how) {
    case 0: native_how = SHUT_RD; break;
    case 1: native_how = SHUT_WR; break;
    case 2: native_how = SHUT_RDWR; break;
    default: return -EINVAL;
  }
  return shutdown(fd, native_how) == 0 ? 0 : neg_errno();
}

int ocsh_select_readable(int fd, double timeout_secs, int *out_ready) {
  if (fd < 0 || fd >= FD_SETSIZE) return -EINVAL;
  struct timespec deadline;
  int have_deadline = timeout_secs >= 0;
  if (have_deadline) {
    if (clock_gettime(CLOCK_MONOTONIC, &deadline) != 0)
      return neg_errno();
    long long whole = (long long)timeout_secs;
    deadline.tv_sec += (time_t)whole;
    deadline.tv_nsec += (long)((timeout_secs - (double)whole) * 1e9);
    if (deadline.tv_nsec >= 1000000000L) {
      deadline.tv_nsec -= 1000000000L;
      deadline.tv_sec += 1;
    }
  }
  for (;;) {
    fd_set readfds;
    FD_ZERO(&readfds);
    FD_SET(fd, &readfds);
    struct timeval tv;
    struct timeval *tvp = NULL;
    if (have_deadline) {
      struct timespec now;
      if (clock_gettime(CLOCK_MONOTONIC, &now) != 0)
        return neg_errno();
      long long usec = (long long)(deadline.tv_sec - now.tv_sec) * 1000000LL
                     + (deadline.tv_nsec - now.tv_nsec) / 1000;
      if (usec < 0) usec = 0;
      tv.tv_sec = (time_t)(usec / 1000000);
      tv.tv_usec = (suseconds_t)(usec % 1000000);
      tvp = &tv;
    }
    int rc = select(fd + 1, &readfds, NULL, NULL, tvp);
    if (rc > 0) { *out_ready = 1; return 0; }
    if (rc == 0) { *out_ready = 0; return 0; }
    if (errno != EINTR) return neg_errno();
    /* EINTR: loop recomputes the remaining time from the
     * deadline, so a signal neither extends nor shortens
     * the wait the caller asked for. */
  }
}

int ocsh_flock(int fd, int lock) {
  return flock(fd, lock ? LOCK_EX : LOCK_UN) == 0 ? 0 : neg_errno();
}

static int signal_pipe_read = -1;
static volatile sig_atomic_t signal_pipe_write = -1;

static void signal_pipe_handler(int sig) {
  int fd = (int)signal_pipe_write;
  if (fd >= 0 && sig >= 0 && sig < 256) {
    unsigned char byte = (unsigned char)sig;
    ssize_t ignored = write(fd, &byte, 1);
    (void)ignored; /* full pipe: pending bytes still wake reader */
  }
}

int ocsh_signal_pipe(int *out_read_fd) {
  if (signal_pipe_read >= 0) { *out_read_fd = signal_pipe_read; return 0; }
  int fds[2];
  if (pipe2(fds, O_CLOEXEC) != 0) return neg_errno();
  int flags = fcntl(fds[1], F_GETFL);
  if (flags < 0 || fcntl(fds[1], F_SETFL, flags | O_NONBLOCK) != 0) {
    int e = errno ? errno : EIO;
    close(fds[0]);
    close(fds[1]);
    return -e;
  }
  signal_pipe_write = fds[1];
  signal_pipe_read = fds[0];
  *out_read_fd = fds[0];
  return 0;
}

int ocsh_signal_watch(int sig) {
  int read_fd;
  int rc = ocsh_signal_pipe(&read_fd);
  if (rc != 0) return rc;
  return install_disposition(sig, signal_pipe_handler);
}

/* glibc malloc tuning (lib/mem_stubs.c shape): fixed mmap
 * threshold keeps heap chunks in their own mapping so freeing
 * unmaps; arena cap bounds per-thread reservations. Non-glibc:
 * no tuning surface, return 0 (false) like the OCaml stub. */
int ocsh_malloc_tune(long mmap_threshold, long arena_max) {
#if defined(__GLIBC__)
  if (mmap_threshold > 0) mallopt(M_MMAP_THRESHOLD, (int)mmap_threshold);
  if (arena_max > 0) mallopt(M_ARENA_MAX, (int)arena_max);
  return 1;
#else
  (void)mmap_threshold; (void)arena_max;
  return 0;
#endif
}

int ocsh_malloc_trim(void) {
#if defined(__GLIBC__)
  return malloc_trim(0) ? 1 : 0;
#else
  return 0;
#endif
}

int ocsh_unsetenv(const char *name) {
  if (!name || !name[0] || strchr(name, '=')) return -EINVAL;
  if (unsetenv(name) != 0) return neg_errno();
  tzset();
  return 0;
}

/* sqrequest Happy-Eyeballs race (sq_tls): nonblocking connect to
 * a numeric address. host is an IP literal (v4 or v6, no zone);
 * *out_fd is set whenever a socket was created, including the
 * pending and failed cases (caller closes on failure). Returns
 * 0 = connected, 1 = pending (EINPROGRESS/EWOULDBLOCK/EAGAIN),
 * -errno = failed. FD_CLOEXEC set, O_NONBLOCK left on: the
 * caller clears it on the winner via ocsh_set_nonblock. */
int ocsh_connect_nonblock(const char *host, int port, int *out_fd) {
  if (!host || !out_fd || port < 0 || port > 65535) return -EINVAL;
  *out_fd = -1;
  struct sockaddr_storage addr;
  memset(&addr, 0, sizeof(addr));
  struct sockaddr_in *in4 = (struct sockaddr_in *)&addr;
  struct sockaddr_in6 *in6 = (struct sockaddr_in6 *)&addr;
  socklen_t addrlen;
  int family;
  if (inet_pton(AF_INET, host, &in4->sin_addr) == 1) {
    family = AF_INET;
    in4->sin_family = AF_INET;
    in4->sin_port = htons((unsigned short)port);
    addrlen = sizeof(*in4);
  } else if (inet_pton(AF_INET6, host, &in6->sin6_addr) == 1) {
    family = AF_INET6;
    in6->sin6_family = AF_INET6;
    in6->sin6_port = htons((unsigned short)port);
    addrlen = sizeof(*in6);
  } else {
    return -EINVAL;
  }
  int fd = socket(family, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  if (fd < 0) return neg_errno();
  *out_fd = fd;
  if (connect(fd, (struct sockaddr *)&addr, addrlen) == 0) return 0;
  int e = errno;
  if (e == EINPROGRESS || e == EWOULDBLOCK || e == EAGAIN) return 1;
  return -e;
}

/* Unix.select [] pending pending wait: writable + exceptional
 * sets over fds[0..n). ready[i] is set to 1 when fds[i] is in
 * either set (getsockopt SO_ERROR decides success, as on
 * Windows a completed connect reports in both). Waits up to
 * timeout_secs (negative waits forever). Returns 0 or -errno;
 * EINTR is returned as -EINTR for the caller's retry, matching
 * Unix.select raising Unix_error EINTR. Any fd >= FD_SETSIZE
 * fails loudly with -EINVAL. */
int ocsh_select_writable(const int *fds, int n, double timeout_secs,
                         unsigned char *ready) {
  if (n < 0 || (n > 0 && (!fds || !ready))) return -EINVAL;
  fd_set writefds, exceptfds;
  FD_ZERO(&writefds);
  FD_ZERO(&exceptfds);
  int maxfd = -1;
  for (int i = 0; i < n; i++) {
    if (fds[i] < 0 || fds[i] >= FD_SETSIZE) return -EINVAL;
    FD_SET(fds[i], &writefds);
    FD_SET(fds[i], &exceptfds);
    ready[i] = 0;
    if (fds[i] > maxfd) maxfd = fds[i];
  }
  struct timeval tv;
  struct timeval *tvp = NULL;
  if (timeout_secs >= 0) {
    long long whole = (long long)timeout_secs;
    tv.tv_sec = (time_t)whole;
    tv.tv_usec = (suseconds_t)((timeout_secs - (double)whole) * 1e6);
    tvp = &tv;
  }
  int rc = select(maxfd + 1, NULL, &writefds, &exceptfds, tvp);
  if (rc < 0) return neg_errno();
  for (int i = 0; i < n; i++) {
    if (FD_ISSET(fds[i], &writefds) || FD_ISSET(fds[i], &exceptfds))
      ready[i] = 1;
  }
  return 0;
}

/* Unix.getsockopt_error: *out_err is 0 when the socket has no
 * pending error (connect succeeded), else the errno value.
 * Returns 0 or -errno when getsockopt itself fails. */
int ocsh_getsockopt_error(int fd, int *out_err) {
  if (!out_err) return -EINVAL;
  int err = 0;
  socklen_t len = sizeof(err);
  if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len) != 0)
    return neg_errno();
  *out_err = err;
  return 0;
}

/* Host disk capacity (lib/mem_stubs.c ocaml_opencode_statvfs):
 * total = f_blocks * f_frsize, free = f_bavail * f_frsize, as
 * doubles. Returns 0 or -errno; the caller folds failure to
 * (0, 0) exactly as the OCaml stub does. */
#include <sys/statvfs.h>
int ocsh_statvfs(const char *path, double *out_total, double *out_free) {
  if (!path || !out_total || !out_free) return -EINVAL;
  struct statvfs st;
  if (statvfs(path, &st) != 0) return neg_errno();
  *out_total = (double)st.f_blocks * (double)st.f_frsize;
  *out_free = (double)st.f_bavail * (double)st.f_frsize;
  return 0;
}
