/* Host stub for lib/pty.ml's C externals (spawn_native,
   resize_native, unsetenv): no real spawn. spawn_native
   returns a scripted fake pid and one end of a socketpair as
   the master; the oracle feeds output / drains input through
   the peer end via the stub_* controls below, mirroring the
   SLA PtHost process table. waitpid on the fake pid raises
   ECHILD, so exit is observed through EOF + ECHILD exactly as
   the SLA wait-step script models it. */
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <caml/mlvalues.h>
#include <caml/memory.h>
#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/unixsupport.h>

#define MAX_PROCS 256
static struct { int pid; int master; int peer; } procs[MAX_PROCS];
static int nprocs = 0;
static int next_pid = 900001;
static int spawn_fail_errno = 0;
static int resize_fail = 0;
static char spawn_log[262144];
static size_t spawn_log_len = 0;
static char resize_log[65536];
static size_t resize_log_len = 0;

static void log_append(char *buf, size_t *len, size_t cap, const char *s) {
  size_t n = strlen(s);
  if (*len + n + 1 < cap) {
    memcpy(buf + *len, s, n);
    *len += n;
    buf[*len] = 0;
  }
}

CAMLprim value ocaml_pty_spawn(value argv, value env, value cwd,
                               value cols, value rows) {
  CAMLparam5(argv, env, cwd, cols, rows);
  CAMLlocal1(pair);
  if (spawn_fail_errno != 0) {
    int e = spawn_fail_errno;
    spawn_fail_errno = 0;
    unix_error(e, "spawn_native", Nothing);
  }
  int sv[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv) != 0)
    unix_error(errno, "socketpair", Nothing);
  int pid = next_pid++;
  if (nprocs < MAX_PROCS) {
    procs[nprocs].pid = pid;
    procs[nprocs].master = sv[0];
    procs[nprocs].peer = sv[1];
    nprocs++;
  }
  char tmp[64];
  log_append(spawn_log, &spawn_log_len, sizeof spawn_log, "argv=");
  for (int i = 0; i < Wosize_val(argv); i++) {
    if (i) log_append(spawn_log, &spawn_log_len, sizeof spawn_log, "\037");
    log_append(spawn_log, &spawn_log_len, sizeof spawn_log,
               String_val(Field(argv, i)));
  }
  log_append(spawn_log, &spawn_log_len, sizeof spawn_log, " env=");
  for (int i = 0; i < Wosize_val(env); i++) {
    if (i) log_append(spawn_log, &spawn_log_len, sizeof spawn_log, "\037");
    log_append(spawn_log, &spawn_log_len, sizeof spawn_log,
               String_val(Field(env, i)));
  }
  snprintf(tmp, sizeof tmp, " cwd=%s cols=%d rows=%d\n",
           String_val(cwd), Int_val(cols), Int_val(rows));
  log_append(spawn_log, &spawn_log_len, sizeof spawn_log, tmp);
  pair = caml_alloc_tuple(2);
  Store_field(pair, 0, Val_int(pid));
  Store_field(pair, 1, Val_int(sv[0]));
  CAMLreturn(pair);
}

CAMLprim value ocaml_pty_resize(value fd, value cols, value rows) {
  if (resize_fail) unix_error(EINVAL, "resize_native", Nothing);
  char tmp[64];
  snprintf(tmp, sizeof tmp, "%dx%d\n", Int_val(cols), Int_val(rows));
  log_append(resize_log, &resize_log_len, sizeof resize_log, tmp);
  return Val_unit;
}

CAMLprim value ocaml_unsetenv(value s) {
  unsetenv(String_val(s));
  return Val_unit;
}

/* --- oracle controls --- */
CAMLprim value stub_set_next_pid(value pid) {
  next_pid = Int_val(pid);
  return Val_unit;
}
CAMLprim value stub_set_spawn_fail(value e) {
  spawn_fail_errno = Int_val(e);
  return Val_unit;
}
CAMLprim value stub_set_resize_fail(value b) {
  resize_fail = Bool_val(b);
  return Val_unit;
}
static int peer_of(int pid) {
  for (int i = 0; i < nprocs; i++)
    if (procs[i].pid == pid) return procs[i].peer;
  return -1;
}
CAMLprim value stub_feed(value pid, value data) {
  int peer = peer_of(Int_val(pid));
  if (peer >= 0) {
    const char *s = String_val(data);
    size_t n = caml_string_length(data), off = 0;
    while (off < n) {
      ssize_t w = write(peer, s + off, n - off);
      if (w <= 0) break;
      off += (size_t)w;
    }
  }
  return Val_unit;
}
CAMLprim value stub_close_peer(value pid) {
  int peer = peer_of(Int_val(pid));
  if (peer >= 0) close(peer);
  return Val_unit;
}
CAMLprim value stub_drain(value pid) {
  CAMLparam1(pid);
  CAMLlocal1(result);
  static char buf[262144];
  size_t total = 0;
  int peer = peer_of(Int_val(pid));
  if (peer >= 0) {
    int flags = fcntl(peer, F_GETFL, 0);
    fcntl(peer, F_SETFL, flags | O_NONBLOCK);
    for (;;) {
      ssize_t r = read(peer, buf + total, sizeof buf - total);
      if (r <= 0) break;
      total += (size_t)r;
      if (total >= sizeof buf) break;
    }
    fcntl(peer, F_SETFL, flags);
  }
  result = caml_alloc_string(total);
  memcpy(String_val(result), buf, total);
  CAMLreturn(result);
}
CAMLprim value stub_spawn_log(value unit) {
  CAMLparam1(unit);
  CAMLlocal1(result);
  result = caml_copy_string(spawn_log);
  spawn_log_len = 0;
  spawn_log[0] = 0;
  CAMLreturn(result);
}
CAMLprim value stub_resize_log(value unit) {
  CAMLparam1(unit);
  CAMLlocal1(result);
  result = caml_copy_string(resize_log);
  resize_log_len = 0;
  resize_log[0] = 0;
  CAMLreturn(result);
}
