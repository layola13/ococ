(* Phase 299: file permissions / read-only (lion
   maintenance ordering).  Rename-based writes
   replaced any regular file the directory allowed
   unlinking: a 0444 database was vacuumed, backed
   up over, dump/seal-dst replaced and checkpoint-
   folded, coming back 0600 (sqlite refuses a
   readonly database), 0640/0644 lost group/other
   read on every snapshot, and the daemon socket
   sat at umask mode (srwxr-xr-x under 022, full
   database access for any local user).  Fix:
   no-write-bit or not-writable rename/append
   targets refuse classified untouched (mode-bit
   test binds root too), rename preserves the
   replaced file's bits (0o777 mask, setuid/setgid/
   sticky dropped) and group, new files stay 0600
   at any umask (sqlite 0644&~umask, pinned
   divergence), daemon/helper sockets and the
   serve lock are 0600.  Read-only directory:
   append to a writable file still lands (no
   sidecar; sqlite refuses, needs its journal),
   snapshot refuses classified, retry exact.
   ACL/xattr loss on rename and hardlink break
   stay bounds.  Guard re-measures: hot tree Pss,
   fts_create vs sqlite rebuild, checkpoint tail,
   CJK superset, big load full-region hash,
   hardlink + complete-invalid repins.  Synthetic
   20000 rows, warmup 2 + measure 5 medians where
   timed; ack fsync unchanged; PIE.
   Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase299.exe *)
open Ocaml_opencode_lib
module D = Duck_db

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub hay i m = needle || go (i + 1))
  in
  m = 0 || go 0

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let copy_file src dst = write_file dst (read_file src)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck299-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let repo_root () =
  let is_root dir =
    Sys.file_exists (Filename.concat dir "release/build.sh")
    && Sys.file_exists (Filename.concat dir "docs/DUCK-DB.md")
  in
  let rec up dir depth =
    if is_root dir then Some dir
    else if depth = 0 then None
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else up parent (depth - 1)
  in
  [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
  |> List.map (fun dir ->
         if Filename.is_relative dir then
           Filename.concat (Sys.getcwd ()) dir
         else dir)
  |> List.find_map (fun dir -> up dir 8)

let must = function Ok () -> () | Error e -> failwith e.D.message

let median xs =
  let a = Array.of_list (List.sort compare xs) in
  a.(Array.length a / 2)

let wait_until ?(timeout_s = 8.0) f =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec go () =
    if f () then true
    else if Unix.gettimeofday () >= deadline then f ()
    else begin Unix.sleepf 0.05; go () end
  in go ()

let loadavg () =
  try String.trim (read_file "/proc/loadavg")
  with Sys_error _ -> "?"

let kib_field lines field =
  List.find_map
    (fun line ->
      if
        String.length line > String.length field
        && String.sub line 0 (String.length field) = field
      then
        match
          String.split_on_char ' ' line
          |> List.filter (fun x -> x <> "" && x <> "\t")
        with
        | _ :: n :: _ -> int_of_string_opt (String.trim n)
        | _ -> None
      else None)
    lines
  |> Option.value ~default:0

let split_of pid =
  try
    let rollup =
      String.split_on_char '\n'
        (read_file (Printf.sprintf "/proc/%d/smaps_rollup" pid))
    in
    let status =
      String.split_on_char '\n'
        (read_file (Printf.sprintf "/proc/%d/status" pid))
    in
    (kib_field rollup "Pss:", kib_field status "VmHWM:")
  with Sys_error _ -> (0, 0)

let pids_matching needle =
  let proc = Unix.opendir "/proc" in
  Fun.protect ~finally:(fun () -> Unix.closedir proc) (fun () ->
      let acc = ref [] in
      (try
         while true do
           let name = Unix.readdir proc in
           match int_of_string_opt name with
           | Some pid when pid <> Unix.getpid () -> (
               try
                 let cmd =
                   read_file
                     (Printf.sprintf "/proc/%d/cmdline" pid)
                 in
                 if contains cmd needle then acc := pid :: !acc
               with Sys_error _ -> ())
           | _ -> ()
         done
       with End_of_file -> ());
      !acc)

let run_capture_env env argv =
  let out_file =
    Filename.concat (tmpdir "cap")
      (Printf.sprintf "out-%d.txt" (Random.int 1_000_000_000))
  in
  let fd =
    Unix.openfile out_file
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
  in
  let pid =
    Unix.create_process_env argv.(0) argv env Unix.stdin fd fd
  in
  Unix.close fd;
  let _, status = Unix.waitpid [] pid in
  let code =
    match status with Unix.WEXITED n -> n | _ -> -1
  in
  (code, try read_file out_file with Sys_error _ -> "")

let run_capture argv = run_capture_env (Unix.environment ()) argv

let fi_source299 = {|
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/uio.h>
#include <unistd.h>
static ssize_t (*real_write)(int, const void *, size_t);
static ssize_t (*real_pwrite)(int, const void *, size_t, off_t);
static ssize_t (*real_pwrite64)(int, const void *, size_t, off64_t);
static ssize_t (*real_writev)(int, const struct iovec *, int);
static int (*real_fsync)(int);
static int (*real_fdatasync)(int);
static int (*real_rename)(const char *, const char *);
static ssize_t (*real_cfr)(int, off64_t *, int, off64_t *, size_t, unsigned);
static char last_control[128] = "";
static long budget = -1;
static void init(void) {
  if (!real_write) {
    real_write = dlsym(RTLD_NEXT, "write");
    real_pwrite = dlsym(RTLD_NEXT, "pwrite");
    real_pwrite64 = dlsym(RTLD_NEXT, "pwrite64");
    real_writev = dlsym(RTLD_NEXT, "writev");
    real_fsync = dlsym(RTLD_NEXT, "fsync");
    real_fdatasync = dlsym(RTLD_NEXT, "fdatasync");
    real_rename = dlsym(RTLD_NEXT, "rename");
    real_cfr = dlsym(RTLD_NEXT, "copy_file_range");
  }
}
static int control_mode(void) {
  const char *path = getenv("DUCK_FI_CONTROL");
  if (!path) return 0;
  int fd = open(path, O_RDONLY);
  if (fd < 0) return 0;
  char buf[128];
  ssize_t n = read(fd, buf, sizeof buf - 1);
  close(fd);
  if (n <= 0) return 0;
  buf[n] = 0;
  while (n > 0 && (buf[n-1] == '\n' || buf[n-1] == ' ')) buf[--n] = 0;
  if (strcmp(buf, last_control) != 0) {
    strncpy(last_control, buf, sizeof last_control - 1);
    last_control[sizeof last_control - 1] = 0;
    budget = -1;
    if (buf[0] == 'w' && buf[1] == ':') budget = atol(buf + 2);
  }
  if (strcmp(buf, "off") == 0) return 0;
  if (buf[0] == 'w') return 'w';
  if (strcmp(buf, "f") == 0) return 'f';
  if (strcmp(buf, "d") == 0) return 'd';
  if (strcmp(buf, "ren") == 0) return 'r';
  return 0;
}
static int fd_matches(int fd, int want_dir) {
  const char *match = getenv("DUCK_FI_MATCH");
  if (!match || !*match) return 0;
  char linkpath[64], target[PATH_MAX];
  snprintf(linkpath, sizeof linkpath, "/proc/self/fd/%d", fd);
  ssize_t n = readlink(linkpath, target, sizeof target - 1);
  if (n <= 0) return 0;
  target[n] = 0;
  if (!strstr(target, match)) return 0;
  if (want_dir) {
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISDIR(st.st_mode)) return 0;
  }
  return 1;
}
static long gate(int fd, size_t count) {
  if (control_mode() != 'w') return (long)count;
  if (!fd_matches(fd, 0)) return (long)count;
  if (budget < 0) return (long)count;
  if (budget == 0) { errno = ENOSPC; return -1; }
  if ((long)count > budget) {
    long allowed = budget;
    budget = 0;
    return allowed;
  }
  budget -= (long)count;
  return (long)count;
}
ssize_t write(int fd, const void *buf, size_t count) {
  init();
  long allowed = gate(fd, count);
  if (allowed < 0) return -1;
  return real_write(fd, buf, (size_t)allowed);
}
ssize_t pwrite(int fd, const void *buf, size_t count, off_t off) {
  init();
  long allowed = gate(fd, count);
  if (allowed < 0) return -1;
  return real_pwrite(fd, buf, (size_t)allowed, off);
}
ssize_t pwrite64(int fd, const void *buf, size_t count, off64_t off) {
  init();
  long allowed = gate(fd, count);
  if (allowed < 0) return -1;
  return real_pwrite64(fd, buf, (size_t)allowed, off);
}
ssize_t writev(int fd, const struct iovec *iov, int iovcnt) {
  init();
  size_t total = 0;
  for (int i = 0; i < iovcnt; i++) total += iov[i].iov_len;
  long allowed = gate(fd, total);
  if (allowed < 0) return -1;
  if ((size_t)allowed == total) return real_writev(fd, iov, iovcnt);
  ssize_t done = 0;
  for (int i = 0; i < iovcnt && done < allowed; i++) {
    size_t chunk = iov[i].iov_len;
    if (done + (long)chunk > allowed) chunk = (size_t)(allowed - done);
    ssize_t r = real_write(fd, iov[i].iov_base, chunk);
    if (r < 0) return done > 0 ? done : -1;
    done += r;
    if ((size_t)r < chunk) break;
  }
  return done;
}
static int fsync_gate(int fd) {
  int mode = control_mode();
  if (mode == 'f' && fd_matches(fd, 0)) { errno = ENOSPC; return -1; }
  if (mode == 'd' && fd_matches(fd, 1)) { errno = ENOSPC; return -1; }
  return 0;
}
int fsync(int fd) {
  init();
  if (fsync_gate(fd) < 0) return -1;
  return real_fsync(fd);
}
int fdatasync(int fd) {
  init();
  if (fsync_gate(fd) < 0) return -1;
  return real_fdatasync(fd);
}
int rename(const char *oldp, const char *newp) {
  init();
  const char *match = getenv("DUCK_FI_MATCH");
  if (control_mode() == 'r' && match && strstr(newp, match)) {
    errno = ENOSPC;
    return -1;
  }
  return real_rename(oldp, newp);
}
ssize_t copy_file_range(int fd_in, off64_t *off_in, int fd_out,
                        off64_t *off_out, size_t len, unsigned flags) {
  init();
  long allowed = gate(fd_out, len);
  if (allowed < 0) return -1;
  return real_cfr(fd_in, off_in, fd_out, off_out, (size_t)allowed, flags);
}
|}

let n_rows = 20000

let body_of i =
  let words =
    [| "database"; "migration"; "compiler"; "cache"; "session";
       "message"; "turn"; "storage"; "index"; "query" |]
  in
  let buf = Buffer.create 192 in
  for k = 0 to 23 do
    Buffer.add_string buf words.((i + k * 3) mod 10);
    Buffer.add_char buf ' '
  done;
  Buffer.add_string buf (Printf.sprintf "row%d" i);
  Buffer.contents buf

let key_of i = Printf.sprintf "k%08d" i
let phrase = "\"database cache\""

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  Random.self_init ();
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let dir = tmpdir "bench" in
  Printf.printf "bench299 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase299 section present"
    (contains duck_doc "第二百九十八阶段");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && data.[0] = '\x7f' && data.[1] = 'E'
    && Char.code data.[16] + (Char.code data.[17] lsl 8) = 3
  in
  check "duck binary is PIE (ET_DYN)" (elf_is_pie duck);

  let base_file = Filename.concat dir "base.duck" in
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  must (D.create_table_classified db "s" [ "id"; "body" ]);
  for i = 0 to 2 do
    must
      (D.insert_classified db "s"
         [ D.Text (Printf.sprintf "s%d" i);
           D.Text (Printf.sprintf "small body %d" i) ])
  done;
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified db "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  (match D.create_index db "t" "id" with
   | Ok () -> () | Error e -> failwith e);
  must (D.save_classified db base_file);
  let base_len = (Unix.stat base_file).Unix.st_size in
  Printf.printf "bench299 base_bytes=%d loadavg %s\n%!" base_len
    (loadavg ());

  let load_or_fail file =
    match D.load_classified file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  let count_key db key =
    match D.lookup_by_classified db "t" "id" (D.Text key) with
    | Ok rows -> List.length rows
    | Error _ -> -1
  in
  let is_link p = (Unix.lstat p).Unix.st_kind = Unix.S_LNK in
  let small_db rows =
    let d = D.open_db () in
    must (D.create_table_classified d "t" [ "id"; "body"; "n" ]);
    List.iter
      (fun k ->
        must
          (D.insert_classified d "t"
             [ D.Text k; D.Text ("body " ^ k); D.Int 299L ]))
      rows;
    d
  in
  let insert299 d k =
    must
      (D.insert_classified d "t"
         [ D.Text k; D.Text ("body " ^ k); D.Int 299L ])
  in
  let spawn_env file sock env =
    Unix.create_process_env duck [| duck; "serve"; file; sock |] env
      Unix.stdin Unix.stdout Unix.stderr
  in
  let spawn file sock env_extra =
    let overridden =
      List.map
        (fun kv ->
          match String.index_opt kv '=' with
          | Some i -> String.sub kv 0 (i + 1)
          | None -> kv)
        env_extra
    in
    let env =
      Array.append
        (Unix.environment () |> Array.to_list
         |> List.filter (fun kv ->
                not
                  (List.exists
                     (fun prefix ->
                       String.length kv >= String.length prefix
                       && String.sub kv 0 (String.length prefix)
                          = prefix)
                     overridden))
         |> Array.of_list)
        (Array.of_list env_extra)
    in
    spawn_env file sock env
  in
  let helpers_of file daemon_pid =
    pids_matching file |> List.filter (fun hp -> hp <> daemon_pid)
  in
  let kill_tree file pid =
    List.iter
      (fun hp ->
        try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
      (helpers_of file pid);
    (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
    (try ignore (Unix.waitpid [] pid)
     with Unix.Unix_error _ -> ());
    Unix.sleepf 0.2
  in
  let connect sock file =
    let deadline = Unix.gettimeofday () +. 5.0 in
    let rec go () =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected c -> c
      | Duck_serve.Wrong_db e | Duck_serve.Connect_failed e ->
          if Unix.gettimeofday () >= deadline then
            failwith ("connect " ^ sock ^ ": " ^ e.D.message)
          else begin
            Unix.sleepf 0.05;
            go ()
          end
    in
    go ()
  in
  let _show_call = function
    | Ok cells -> "Ok[" ^ String.concat "," cells ^ "]"
    | Error e -> "Error:" ^ e.D.message
  in
  let _row_put c key body =
    Duck_serve.call c "row_put"
      [ "t"; "T" ^ key; "T" ^ body; "I299" ]
  in
  let _row_get c key =
    Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ key ]
  in

  (* ---- dimension: file permissions / read-only
     (phase299 fix).  Rename writes replaced any
     regular file the directory allowed unlinking:
     a 0444 database was vacuumed / backed up over /
     checkpoint-folded and came back 0600 (sqlite
     refuses readonly), 0640/0644 lost group/other
     read on every snapshot, and the daemon socket
     sat at umask mode (srwxr-xr-x under 022).
     Now: no-write-bit or not-writable targets
     refuse classified untouched, rename preserves
     bits (0o777 mask) + group, new files stay
     0600 at any umask, socket/lock private.
     Suite runs as root here, so the mode-bit rule
     is what pins 0444; directory-permission shapes
     fork a nobody child (root bypasses them). ---- *)
  let perm_of p = (Unix.stat p).Unix.st_perm land 0o7777 in
  let is_ro_err = function
    | Error e -> contains e.D.message "read-only file"
    | Ok _ -> false
  in
  let fresh_small name rows =
    let p = Filename.concat dir name in
    must (D.save_classified (small_db rows) p);
    p
  in
  (* new file private at any umask *)
  let old_umask = Unix.umask 0o022 in
  let new022 = fresh_small "new022.duck" [ "n1" ] in
  ignore (Unix.umask 0o077);
  let new077 = fresh_small "new077.duck" [ "n1" ] in
  ignore (Unix.umask 0o000);
  let new000 = fresh_small "new000.duck" [ "n1" ] in
  ignore (Unix.umask old_umask);
  check "new db 0600 at umask 022/077/000"
    (perm_of new022 = 0o600 && perm_of new077 = 0o600
     && perm_of new000 = 0o600);
  (* snapshot/compact/vacuum preserve bits, refuse 0444 *)
  List.iter
    (fun m ->
      let p = fresh_small (Printf.sprintf "snap%o.duck" m) [ "s1" ] in
      Unix.chmod p m;
      let d = load_or_fail p in
      insert299 d "s2";
      let ok = D.save_snapshot d p = Ok () in
      check
        (Printf.sprintf "snapshot preserves %o" m)
        (ok && perm_of p = m && count_key (load_or_fail p) "s2" = 1))
    [ 0o600; 0o640; 0o644; 0o664; 0o755 ];
  let ro_snap = fresh_small "ro-snap.duck" [ "r1" ] in
  Unix.chmod ro_snap 0o444;
  let ro_before = read_file ro_snap in
  let ro_db = load_or_fail ro_snap in
  insert299 ro_db "r2";
  check "snapshot 0444 refuses read-only, bytes untouched"
    (is_ro_err (D.save_snapshot ro_db ro_snap)
     && read_file ro_snap = ro_before && perm_of ro_snap = 0o444);
  check "append save 0444 refuses, journal retained"
    (is_ro_err (D.save_classified ro_db ro_snap)
     && read_file ro_snap = ro_before);
  Unix.chmod ro_snap 0o600;
  check "chmod +w retry append exact"
    (D.save_classified ro_db ro_snap = Ok ()
     && count_key (load_or_fail ro_snap) "r2" = 1
     && perm_of ro_snap = 0o600);
  (* append preserves mode + inode at 0640 *)
  let app640 = fresh_small "app640.duck" [ "a1" ] in
  Unix.chmod app640 0o640;
  let app_ino = (Unix.stat app640).Unix.st_ino in
  let app_db = load_or_fail app640 in
  insert299 app_db "a2";
  check "append 0640 preserves mode and inode"
    (D.save_classified app_db app640 = Ok ()
     && perm_of app640 = 0o640
     && (Unix.stat app640).Unix.st_ino = app_ino
     && count_key (load_or_fail app640) "a2" = 1);
  (* vacuum / checkpoint fold *)
  List.iter
    (fun m ->
      let p = fresh_small (Printf.sprintf "vac%o.duck" m) [ "v1" ] in
      Unix.chmod p m;
      let before = read_file p in
      let r = D.vacuum_file p in
      if m = 0o444 then
        check "vacuum 0444 refuses, untouched"
          (is_ro_err r && read_file p = before
           && perm_of p = 0o444)
      else
        check
          (Printf.sprintf "vacuum preserves %o" m)
          (match r with Ok _ -> true | Error _ -> false);
      if m <> 0o444 then
        check
          (Printf.sprintf "vacuum mode still %o" m)
          (perm_of p = m))
    [ 0o640; 0o444 ];
  let ck640 = fresh_small "ck640.duck" [ "c1" ] in
  Unix.chmod ck640 0o640;
  let ck_db = load_or_fail ck640 in
  insert299 ck_db "c2";
  must (D.save_classified ck_db ck640);
  check "checkpoint truncate preserves 0640"
    ((match D.checkpoint_file ck640 D.Truncate with
      | Ok _ -> true
      | Error _ -> false)
     && perm_of ck640 = 0o640
     && count_key (load_or_fail ck640) "c2" = 1);
  let ck444 = fresh_small "ck444.duck" [ "c1" ] in
  let ck444_db = load_or_fail ck444 in
  insert299 ck444_db "c2";
  must (D.save_classified ck444_db ck444);
  Unix.chmod ck444 0o444;
  let ck444_before = read_file ck444 in
  check "checkpoint truncate 0444 refuses, untouched"
    (is_ro_err
       (match D.checkpoint_file ck444 D.Truncate with
        | Ok _ -> Ok ()
        | Error e -> Error e)
     && read_file ck444 = ck444_before);
  (* setuid/setgid/sticky dropped, group preserved *)
  let suid = fresh_small "suid.duck" [ "u1" ] in
  Unix.chmod suid 0o4755;
  let suid_db = load_or_fail suid in
  insert299 suid_db "u2";
  check "snapshot drops setuid, keeps 0755"
    (D.save_snapshot suid_db suid = Ok () && perm_of suid = 0o755);
  let grp = fresh_small "grp.duck" [ "g1" ] in
  (try Unix.chown grp (-1) 65534 with Unix.Unix_error _ -> ());
  Unix.chmod grp 0o640;
  let grp_db = load_or_fail grp in
  insert299 grp_db "g2";
  check "snapshot preserves group + 0640"
    (D.save_snapshot grp_db grp = Ok ()
     && (Unix.stat grp).Unix.st_gid = 65534
     && perm_of grp = 0o640);
  (* explicit dst: backup/dump/seal preserve, refuse 0444 *)
  let src = fresh_small "src.duck" [ "b1" ] in
  List.iter
    (fun m ->
      let dst = Filename.concat dir (Printf.sprintf "bk%o.duck" m) in
      write_file dst "old";
      Unix.chmod dst m;
      let r =
        match D.backup_db (load_or_fail src) dst with
        | Ok _ -> Ok ()
        | Error e -> Error e
      in
      if m = 0o444 then
        check "backup dst 0444 refuses, untouched"
          (is_ro_err r && read_file dst = "old")
      else
        check
          (Printf.sprintf "backup dst preserves %o" m)
          (r = Ok () && perm_of dst = m
           && count_key (load_or_fail dst) "b1" = 1))
    [ 0o640; 0o444 ];
  let bk_new = Filename.concat dir "bk-new.duck" in
  check "backup new dst 0600"
    ((match D.backup_db (load_or_fail src) bk_new with
      | Ok _ -> true
      | Error _ -> false)
     && perm_of bk_new = 0o600);
  List.iter
    (fun m ->
      let dst = Filename.concat dir (Printf.sprintf "dp%o.txt" m) in
      write_file dst "old";
      Unix.chmod dst m;
      let r = D.write_atomic dst "dump-text" in
      if m = 0o444 then
        check "dump dst 0444 refuses, untouched"
          (is_ro_err r && read_file dst = "old")
      else
        check
          (Printf.sprintf "dump dst preserves %o" m)
          (r = Ok () && perm_of dst = m
           && read_file dst = "dump-text"))
    [ 0o640; 0o444 ];
  (* explicit dst symlink to 0444 target: link replaced,
     target untouched (phase193 rule kept) *)
  let victim = Filename.concat dir "victim.txt" in
  write_file victim "keep";
  Unix.chmod victim 0o444;
  let dst_link = Filename.concat dir "dst-link.txt" in
  Unix.symlink victim dst_link;
  check "explicit dst symlink replaced, 0444 target untouched"
    (D.write_atomic dst_link "new" = Ok ()
     && not (is_link dst_link) && perm_of dst_link = 0o600
     && read_file victim = "keep" && perm_of victim = 0o444);
  Unix.chmod victim 0o600;
  (* own-path symlink to 0640 target: snapshot follows,
     preserves target bits, link kept *)
  let own_real = fresh_small "own-real.duck" [ "o1" ] in
  Unix.chmod own_real 0o640;
  let own_link = Filename.concat dir "own-link.duck" in
  Unix.symlink own_real own_link;
  let own_db = load_or_fail own_link in
  insert299 own_db "o2";
  check "own-path symlink snapshot preserves target 0640"
    (D.save_snapshot own_db own_link = Ok () && is_link own_link
     && perm_of own_real = 0o640
     && count_key (load_or_fail own_real) "o2" = 1);
  (* restore copy (txn_copy_atomic) dst rules *)
  List.iter
    (fun m ->
      let dst = Filename.concat dir (Printf.sprintf "rc%o.duck" m) in
      write_file dst "old";
      Unix.chmod dst m;
      let r = D.txn_copy_atomic src dst in
      if m = 0o444 then
        check "restore copy dst 0444 refuses, untouched"
          (is_ro_err r && read_file dst = "old")
      else
        check
          (Printf.sprintf "restore copy dst preserves %o" m)
          (r = Ok () && perm_of dst = m
           && count_key (load_or_fail dst) "b1" = 1))
    [ 0o640; 0o444 ];
  (* sealed: seal dst rules + daemon reseal/append *)
  let machine_id =
    Printf.sprintf "synthetic-%d-%d" (Unix.getpid ())
      (Random.int 1_000_000_000)
  in
  List.iter
    (fun m ->
      let dst = Filename.concat dir (Printf.sprintf "se%o.duck" m) in
      write_file dst "old";
      Unix.chmod dst m;
      let r =
        Duck_sealed.seal_file ~mode:Duck_sealed.Machine
          ~passphrase:None ~machine_id:(Some machine_id) src dst
      in
      if m = 0o444 then
        check "seal dst 0444 refuses, untouched"
          (is_ro_err r && read_file dst = "old")
      else
        check
          (Printf.sprintf "seal dst preserves %o" m)
          (r = Ok () && perm_of dst = m))
    [ 0o640; 0o444 ];
  let sealed_env =
    [ "OPENCODE_DUCK_SEALED_MODE=machine";
      "DUCK_MACHINE_ID=" ^ machine_id ]
  in
  let sealed640 = Filename.concat dir "sealed640.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.Machine
       ~passphrase:None ~machine_id:(Some machine_id) base_file
       sealed640
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  Unix.chmod sealed640 0o640;
  let sealed_sock = Filename.concat dir "sealed299.sock" in
  let spid = spawn sealed640 sealed_sock sealed_env in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists sealed_sock));
  let sc = connect sealed_sock sealed640 in
  ignore (Duck_serve.call sc "ping" []);
  let sealed_put =
    Duck_serve.call sc "row_put"
      [ "t"; "Tseal299"; "Tsealed body"; "I299" ]
  in
  Duck_serve.close_client sc;
  kill_tree sealed640 spid;
  check "sealed daemon commit preserves 0640"
    (sealed_put = Ok [] && perm_of sealed640 = 0o640);
  Unix.chmod sealed640 0o444;
  let sealed_before = read_file sealed640 in
  let spid2 = spawn sealed640 sealed_sock sealed_env in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists sealed_sock));
  let sc2 = connect sealed_sock sealed640 in
  let sealed_ping = Duck_serve.call sc2 "ping" [] in
  let sealed_put2 =
    Duck_serve.call sc2 "row_put"
      [ "t"; "Tseal299b"; "Tsealed body"; "I299" ]
  in
  Duck_serve.close_client sc2;
  kill_tree sealed640 spid2;
  check "sealed 0444 daemon serves reads, write refused untouched"
    (sealed_ping = Ok [ "pong" ]
     && (match sealed_put2 with Error _ -> true | Ok _ -> false)
     && read_file sealed640 = sealed_before
     && perm_of sealed640 = 0o444);
  Unix.chmod sealed640 0o600;
  (* attach save_all with 0444 aux *)
  let att_main = Filename.concat dir "att-main.duck" in
  let att_aux = Filename.concat dir "att-aux.duck" in
  copy_file base_file att_main;
  copy_file base_file att_aux;
  Unix.chmod att_aux 0o444;
  let att_aux_before = read_file att_aux in
  let att_db = load_or_fail att_main in
  must
    (match
       D.attach_db_classified att_db ~name:"aux" ~path:att_aux ()
     with
     | Ok () -> Ok ()
     | Error e -> Error e);
  insert299 att_db "att299main";
  must
    (D.insert_qualified_classified att_db "aux.t"
       [ D.Text "att299aux"; D.Text "aux body"; D.Int 299L ]);
  let att_r =
    D.save_all_classified att_db ~main_path:att_main
      ~main_opaque:false
      ~main_flush:(fun () -> D.save_classified att_db att_main)
  in
  check "attach save_all 0444 aux refused, aux untouched"
    ((match att_r with Error _ -> true | Ok () -> false)
     && read_file att_aux = att_aux_before);
  Unix.chmod att_aux 0o600;
  (* FTS sidecar 0444 / 0640 *)
  let fts_file = Filename.concat dir "fts.duck" in
  let fdb = small_db [ "f1" ] in
  must (D.save_classified fdb fts_file);
  (match
     Duck_fts.create_with_tokenizer fdb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok _ -> ()
   | Error e -> failwith e.D.message);
  must (D.save_classified fdb fts_file);
  let sidecar = fts_file ^ ".ftsidx" in
  let fmgr = Duck_fts.create_manager fts_file in
  fmgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh fmgr fdb "t_fts");
  check "fts sidecar fresh 0600"
    (Sys.file_exists sidecar && perm_of sidecar = 0o600);
  Unix.chmod sidecar 0o640;
  insert299 fdb "f2";
  must (D.save_classified fdb fts_file);
  let fmgr2 = Duck_fts.create_manager fts_file in
  fmgr2.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh fmgr2 fdb "t_fts");
  check "fts sidecar persist preserves 0640"
    (perm_of sidecar = 0o640);
  Unix.chmod sidecar 0o444;
  let sidecar_before = read_file sidecar in
  insert299 fdb "f3";
  must (D.save_classified fdb fts_file);
  let fmgr3 = Duck_fts.create_manager fts_file in
  fmgr3.Duck_fts.drop_doc_rows <- true;
  let fts_ro_ok =
    match Duck_fts.refresh fmgr3 fdb "t_fts" with
    | Ok () -> (
        match Duck_fts.search fmgr3 fdb "t_fts" "body" 100 with
        | Ok (_, hits) -> List.length hits = 3
        | Error _ -> false)
    | Error _ -> false
  in
  check "fts sidecar 0444 persist skipped, search exact, untouched"
    (fts_ro_ok && read_file sidecar = sidecar_before
     && perm_of sidecar = 0o444);
  Unix.chmod sidecar 0o600;
  (* daemon plain: socket/lock private at umask 022,
     checkpoint swap preserves 0640, 0444 write refused *)
  let dmn = Filename.concat dir "dmn.duck" in
  copy_file base_file dmn;
  Unix.chmod dmn 0o640;
  let dmn_sock = Filename.concat dir "dmn299.sock" in
  let saved_umask = Unix.umask 0o022 in
  let dpid =
    spawn dmn dmn_sock [ "OPENCODE_DUCK_CHECKPOINT_BYTES=16384" ]
  in
  ignore (Unix.umask saved_umask);
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dmn_sock));
  let dc = connect dmn_sock dmn in
  ignore (Duck_serve.call dc "ping" []);
  let sock_perm = perm_of dmn_sock in
  let lock_perm = perm_of (dmn ^ ".serve.lock") in
  let dmn_puts =
    List.init 30 (fun i ->
        Duck_serve.call dc "row_put"
          [ "t";
            "T" ^ Printf.sprintf "dmn299-%d" i;
            "T" ^ String.make 1000 'p';
            "I299" ])
  in
  Unix.sleepf 0.8;
  Duck_serve.close_client dc;
  kill_tree dmn dpid;
  check "daemon socket+lock 0600 at umask 022"
    (sock_perm = 0o600 && lock_perm = 0o600);
  check "daemon checkpoint swap preserves 0640, rows exact"
    (List.for_all (fun r -> r = Ok []) dmn_puts
     && perm_of dmn = 0o640
     && count_key (load_or_fail dmn) "dmn299-29" = 1);
  Unix.chmod dmn 0o444;
  let dmn_before = read_file dmn in
  let dpid2 = spawn dmn dmn_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dmn_sock));
  let dc2 = connect dmn_sock dmn in
  let dmn_ping = Duck_serve.call dc2 "ping" [] in
  let dmn_put_ro =
    Duck_serve.call dc2 "row_put"
      [ "t"; "Tdmn299ro"; "Tro body"; "I299" ]
  in
  Duck_serve.close_client dc2;
  kill_tree dmn dpid2;
  check "daemon 0444 serves, write refused, file untouched"
    (dmn_ping = Ok [ "pong" ]
     && (match dmn_put_ro with Error _ -> true | Ok _ -> false)
     && read_file dmn = dmn_before && perm_of dmn = 0o444);
  Unix.chmod dmn 0o600;
  (* read-only directory shapes via nobody child (root
     bypasses dir permissions): append to a writable
     file in a 0555 dir succeeds (no sidecar needed;
     sqlite refuses, it needs its journal), snapshot
     refuses classified untouched, retry exact *)
  let ro_base =
    Filename.concat "/tmp"
      (Printf.sprintf "duck299-ro-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir ro_base 0o755 with Unix.Unix_error _ -> ());
  let ro_dir = Filename.concat ro_base "rodir" in
  (try Unix.mkdir ro_dir 0o755 with Unix.Unix_error _ -> ());
  let ro_file = Filename.concat ro_dir "db.duck" in
  must (D.save_classified (small_db [ "d1" ]) ro_file);
  Unix.chmod ro_file 0o666;
  Unix.chmod ro_base 0o755;
  Unix.chmod ro_dir 0o555;
  let ro_result = Filename.concat ro_base "result.txt" in
  write_file ro_result "";
  Unix.chmod ro_result 0o666;
  (match Unix.fork () with
   | 0 ->
       (try
          Unix.setgid 65534;
          Unix.setuid 65534
        with Unix.Unix_error _ -> ());
       let verdict =
         try
           let d = load_or_fail ro_file in
           insert299 d "d2";
           let append_ok = D.save_classified d ro_file = Ok () in
           insert299 d "d3";
           let snap_refused =
             match D.save_snapshot d ro_file with
             | Error _ -> true
             | Ok () -> false
           in
           Printf.sprintf "append=%b snap_refused=%b" append_ok
             snap_refused
         with e -> "exn " ^ Printexc.to_string e
       in
       (try write_file ro_result verdict with Sys_error _ -> ());
       exit 0
   | pid -> ignore (Unix.waitpid [] pid));
  let ro_verdict = read_file ro_result in
  Printf.printf "bench299 rodir nobody verdict %s\n%!" ro_verdict;
  check "rodir append ok, snapshot refused (nobody)"
    (contains ro_verdict "append=true"
     && contains ro_verdict "snap_refused=true"
     && count_key (load_or_fail ro_file) "d2" = 1
     && count_key (load_or_fail ro_file) "d3" = 0);
  Unix.chmod ro_dir 0o755;
  let ro_retry_db = load_or_fail ro_file in
  insert299 ro_retry_db "d3";
  check "rodir restored writable, snapshot retry exact"
    (D.save_snapshot ro_retry_db ro_file = Ok ()
     && count_key (load_or_fail ro_file) "d3" = 1);
  (* hardlink bound repin (phase297) *)
  let h1 = Filename.concat dir "h1.duck" in
  let h2 = Filename.concat dir "h2.duck" in
  must (D.save_classified (small_db [ "h0" ]) h1);
  Unix.link h1 h2;
  let dha = load_or_fail h1 in
  insert299 dha "ha";
  let hl_append = D.save_classified dha h1 = Ok () in
  let hl_shared =
    hl_append
    && (Unix.stat h1).Unix.st_ino = (Unix.stat h2).Unix.st_ino
    && count_key (load_or_fail h2) "ha" = 1
  in
  insert299 dha "hc";
  let hl_snap = D.save_snapshot dha h1 = Ok () in
  check "hardlink append shared, snapshot breaks link (bound)"
    (hl_shared && hl_snap
     && (Unix.stat h1).Unix.st_ino <> (Unix.stat h2).Unix.st_ino
     && count_key (load_or_fail h1) "hc" = 1
     && count_key (load_or_fail h2) "hc" = 0
     && count_key (load_or_fail h2) "ha" = 1);
  (* phase296 repin: complete-but-invalid tail refuses *)
  let torn_file = Filename.concat dir "torn299.duck" in
  let tdb = small_db [ "t1" ] in
  must (D.save_classified tdb torn_file);
  must
    (D.insert_classified tdb "t"
       [ D.Text "t2"; D.Text (String.make 5000 'b'); D.Int 299L ]);
  must (D.save_classified tdb torn_file);
  let torn_bytes = Bytes.of_string (read_file torn_file) in
  let flip_at = Bytes.length torn_bytes - 100 in
  Bytes.set torn_bytes flip_at
    (Char.chr (Char.code (Bytes.get torn_bytes flip_at) lxor 0xff));
  write_file torn_file (Bytes.to_string torn_bytes);
  let torn_before = read_file torn_file in
  let torn_refused =
    match D.load_classified torn_file with
    | Error e -> contains e.D.message "corrupt"
    | Ok _ -> false
  in
  check "phase296 complete-invalid tail refuses (repin)"
    (torn_refused && read_file torn_file = torn_before);
  (* sqlite oracle as nobody (root bypasses readonly):
     preserves modes, refuses 0444, new file umask *)
  let oracle_dir =
    Filename.concat "/tmp"
      (Printf.sprintf "duck299-oracle-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir oracle_dir 0o755 with Unix.Unix_error _ -> ());
  Unix.chmod oracle_dir 0o777;
  let oracle_py = Filename.concat dir "perm-oracle.py" in
  write_file oracle_py
    "import sqlite3, sys, os, stat\n\
     if os.getuid() == 0:\n\
     \    os.setgid(65534); os.setuid(65534)\n\
     os.umask(0o022)\n\
     d = sys.argv[1]\n\
     def mode(p): return oct(stat.S_IMODE(os.stat(p).st_mode))\n\
     def mk(p):\n\
     \    try: os.unlink(p)\n\
     \    except OSError: pass\n\
     \    c = sqlite3.connect(p)\n\
     \    c.execute('CREATE TABLE t(id TEXT)')\n\
     \    c.execute(\"INSERT INTO t VALUES('a')\")\n\
     \    c.commit(); c.close()\n\
     base = os.path.join(d, 'base.db'); mk(base)\n\
     print('sq_new=%s' % mode(base))\n\
     for m in (0o640, 0o444):\n\
     \    p = os.path.join(d, 'v%o.db' % m); mk(p); os.chmod(p, m)\n\
     \    try:\n\
     \        c = sqlite3.connect(p); c.execute('VACUUM')\n\
     \        c.commit(); c.close(); r = 'ok'\n\
     \    except Exception as e: r = 'readonly' if 'readonly' in str(e) else str(e)\n\
     \    print('sq_vacuum_%o=%s %s' % (m, mode(p), r))\n\
     for m in (0o640, 0o444):\n\
     \    dst = os.path.join(d, 'bk%o.db' % m); mk(dst); os.chmod(dst, m)\n\
     \    try:\n\
     \        s = sqlite3.connect(base); t = sqlite3.connect(dst)\n\
     \        s.backup(t); t.close(); s.close(); r = 'ok'\n\
     \    except Exception as e: r = 'readonly' if 'readonly' in str(e) else str(e)\n\
     \    print('sq_backup_%o=%s %s' % (m, mode(dst), r))\n";
  let ocode, oout = run_capture [| "python3"; oracle_py; oracle_dir |] in
  Printf.printf "bench299 perm oracle rc=%d\n%s%!" ocode oout;
  check "sqlite oracle preserves 0640 vacuum/backup"
    (ocode = 0 && contains oout "sq_vacuum_640=0o640 ok"
     && contains oout "sq_backup_640=0o640 ok");
  check "sqlite oracle refuses 0444 vacuum/backup"
    (contains oout "sq_vacuum_444=0o444 readonly"
     && contains oout "sq_backup_444=0o444 readonly");
  check "sqlite oracle new file 0644 at umask 022 (duck 0600)"
    (contains oout "sq_new=0o644");


  (* ---- lion rulings (phase299): complete-invalid
     tail explicit recovery + directory fsync hard
     fail + EMFILE ---- *)
  let tail_base = Filename.concat dir "tail-base.duck" in
  let tail_db0 = small_db [ "t1" ] in
  must (D.save_classified tail_db0 tail_base);
  let snap_len = (Unix.stat tail_base).Unix.st_size in
  must
    (D.insert_classified tail_db0 "t"
       [ D.Text "t2"; D.Text (String.make 5000 'b'); D.Int 299L ]);
  must (D.save_classified tail_db0 tail_base);
  let tail_full = read_file tail_base in
  let tail_full_len = String.length tail_full in
  let tail_case name mutate =
    let f = Filename.concat dir ("tail-" ^ name ^ ".duck") in
    let data = Bytes.of_string tail_full in
    mutate data;
    write_file f (Bytes.to_string data);
    let before = read_file f in
    let refused =
      match D.load_classified f with
      | Error e ->
          e.D.kind = D.Corrupt_file
          && contains e.D.message
               (Printf.sprintf "at journal offset %d" snap_len)
      | Ok _ -> false
    in
    Printf.printf "bench299 tail %s refused_with_offset=%b\n%!" name
      refused;
    let recovered = D.truncate_invalid_tail f in
    let exact =
      match recovered with
      | Ok dropped ->
          dropped = tail_full_len - snap_len
          && count_key (load_or_fail f) "t1" = 1
          && count_key (load_or_fail f) "t2" = 0
      | Error _ -> false
    in
    (* subsequent save lands after recovery *)
    let save_ok =
      if exact then begin
        let d = load_or_fail f in
        insert299 d "t3";
        D.save_classified d f = Ok ()
        && count_key (load_or_fail f) "t3" = 1
      end
      else false
    in
    check
      ("complete-invalid " ^ name
       ^ " refuses w/ offset, explicit recovery exact")
      (refused && read_file f <> before && exact && save_ok)
  in
  tail_case "zero-filled" (fun data ->
      Bytes.fill data (snap_len + 4) (tail_full_len - snap_len - 4)
        '\x00');
  tail_case "ff-filled" (fun data ->
      Bytes.fill data (snap_len + 4) (tail_full_len - snap_len - 4)
        '\xff');
  tail_case "flipped-payload" (fun data ->
      let off = snap_len + 20 in
      Bytes.set data off
        (Char.chr (Char.code (Bytes.get data off) lxor 0xff)));
  tail_case "flipped-trailer" (fun data ->
      let off = tail_full_len - 1 in
      Bytes.set data off
        (Char.chr (Char.code (Bytes.get data off) lxor 0xff)));
  tail_case "garbage-length" (fun data ->
      Bytes.set_int32_be data snap_len 0x7fffffffl);
  tail_case "zero-length" (fun data ->
      Bytes.set_int32_be data snap_len 0l);
  (* valid tail: recovery entry is a no-op refusal *)
  let valid_tail = Filename.concat dir "tail-valid.duck" in
  write_file valid_tail tail_full;
  check "valid tail truncate-invalid-tail refuses no-op untouched"
    ((match D.truncate_invalid_tail valid_tail with
      | Error e -> contains e.D.message "no complete-invalid tail"
      | Ok _ -> false)
     && read_file valid_tail = tail_full
     && count_key (load_or_fail valid_tail) "t2" = 1);
  (* torn (incomplete) tail: load drops, recovery refuses *)
  let torn_tail = Filename.concat dir "tail-torn.duck" in
  write_file torn_tail
    (String.sub tail_full 0 (tail_full_len - 100));
  check "torn tail recovery refuses no-op, load still drops"
    ((match D.truncate_invalid_tail torn_tail with
      | Error e -> contains e.D.message "no complete-invalid tail"
      | Ok _ -> false)
     && count_key (load_or_fail torn_tail) "t1" = 1);
  (* CLI explicit entry *)
  let cli_tail = Filename.concat dir "tail-cli.duck" in
  let cli_data = Bytes.of_string tail_full in
  Bytes.set cli_data (snap_len + 20)
    (Char.chr
       (Char.code (Bytes.get cli_data (snap_len + 20)) lxor 0xff));
  write_file cli_tail (Bytes.to_string cli_data);
  let cli_code, cli_out =
    run_capture [| duck; "truncate-invalid-tail"; cli_tail |]
  in
  Printf.printf "bench299 cli truncate rc=%d %s\n%!" cli_code
    (String.trim cli_out);
  check "cli truncate-invalid-tail recovers exact"
    (cli_code = 0 && contains cli_out "truncated"
     && count_key (load_or_fail cli_tail) "t1" = 1);
  (* sealed complete-invalid: no truncation entry,
     unified refusal untouched (明列 bound) *)
  check "sealed file truncate-invalid-tail refuses untouched"
    (let before = read_file sealed640 in
     (match D.truncate_invalid_tail sealed640 with
      | Error _ -> true
      | Ok _ -> false)
     && read_file sealed640 = before);
  (* directory fsync ENOSPC hard fail (LD_PRELOAD 'd'
     shim, phase296 method): vacuum/compact and
     backup/seal dst ack paths *)
  let fi_c = Filename.concat dir "fi299.c" in
  let fi_so = Filename.concat dir "fi299.so" in
  write_file fi_c fi_source299;
  let cc_code, _ =
    run_capture
      [| "cc"; "-shared"; "-fPIC"; "-O2"; "-o"; fi_so; fi_c; "-ldl" |]
  in
  check "fi shim compiled (299)" (cc_code = 0);
  let fi_control = Filename.concat dir "fi299-control.txt" in
  write_file fi_control "off";
  let fi_run match_str argv =
    let env =
      Array.append
        (Unix.environment () |> Array.to_list
         |> List.filter (fun kv ->
                not
                  (String.length kv >= 11
                   && String.sub kv 0 11 = "LD_PRELOAD="))
         |> Array.of_list)
        [| "LD_PRELOAD=" ^ fi_so;
           "DUCK_FI_CONTROL=" ^ fi_control;
           "DUCK_FI_MATCH=" ^ match_str;
           "OPENCODE_DUCK_DAEMON=off" |]
    in
    run_capture_env env argv
  in
  let dfsync_dir = Filename.concat dir "dfsync299" in
  Unix.mkdir dfsync_dir 0o700;
  let dfsync_file = Filename.concat dfsync_dir "db.duck" in
  copy_file base_file dfsync_file;
  write_file fi_control "d";
  let vcode, vout =
    fi_run "dfsync299" [| duck; "vacuum"; dfsync_file |]
  in
  Printf.printf "bench299 dfsync vacuum rc=%d %s\n%!" vcode
    (String.trim vout);
  check "dir-fsync ENOSPC vacuum hard-fails classified"
    (vcode <> 0 && contains vout "directory fsync");
  check "dir-fsync landed snapshot exact"
    (count_key (load_or_fail dfsync_file) (key_of 19999) = 1);
  write_file fi_control "off";
  let vcode2, _ =
    fi_run "dfsync299" [| duck; "vacuum"; dfsync_file |]
  in
  check "dir-fsync retry vacuum lands" (vcode2 = 0);
  let bk_dst = Filename.concat dfsync_dir "bk.duck" in
  write_file bk_dst "old";
  write_file fi_control "d";
  let bcode, bout =
    fi_run "dfsync299" [| duck; "backup"; dfsync_file; bk_dst |]
  in
  Printf.printf "bench299 dfsync backup rc=%d %s\n%!" bcode
    (String.trim bout);
  check "dir-fsync ENOSPC backup hard-fails classified"
    (bcode <> 0 && contains bout "directory fsync");
  write_file fi_control "off";
  let bcode2, _ =
    fi_run "dfsync299" [| duck; "backup"; dfsync_file; bk_dst |]
  in
  check "dir-fsync retry backup lands exact"
    (bcode2 = 0
     && count_key (load_or_fail bk_dst) (key_of 19999) = 1);
  (* EMFILE: exhaust fds in a forked child; entries
     refuse classified, no hang/corruption, retry
     exact after release *)
  let emfile_file = Filename.concat dir "emfile.duck" in
  must (D.save_classified (small_db [ "e1" ]) emfile_file);
  let emfile_before = read_file emfile_file in
  let emfile_result = Filename.concat dir "emfile-result.txt" in
  write_file emfile_result "";
  (match Unix.fork () with
   | 0 ->
       let fds = ref [] in
       (try
          while true do
            fds :=
              Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 :: !fds
          done
        with Unix.Unix_error _ -> ());
       let classify name f =
         try
           match f () with
           | Ok _ -> name ^ "=ok"
           | Error e -> name ^ "=err:" ^ D.error_kind_to_string e.D.kind
         with e -> name ^ "=exn:" ^ Printexc.to_string e
       in
       let verdict =
         String.concat " "
           [ classify "load" (fun () ->
                 match D.load_classified emfile_file with
                 | Ok _ -> Ok ()
                 | Error e -> Error e);
             classify "vacuum" (fun () ->
                 match D.vacuum_file emfile_file with
                 | Ok _ -> Ok ()
                 | Error e -> Error e);
             classify "write_atomic" (fun () ->
                 D.write_atomic
                   (Filename.concat dir "emfile-dst.txt") "x") ]
       in
       List.iter (fun fd -> try Unix.close fd with _ -> ()) !fds;
       let retry =
         match D.load_classified emfile_file with
         | Ok d -> count_key d "e1" = 1
         | Error _ -> false
       in
       (try
          write_file emfile_result
            (verdict ^ Printf.sprintf " fds=%d retry=%b"
               (List.length !fds) retry)
        with Sys_error _ -> ());
       exit 0
   | pid -> ignore (Unix.waitpid [] pid));
  let emfile_verdict = read_file emfile_result in
  Printf.printf "bench299 emfile verdict %s\n%!" emfile_verdict;
  check "emfile entries classified, retry exact, file untouched"
    (contains emfile_verdict "load=err:"
     && contains emfile_verdict "vacuum=err:"
     && contains emfile_verdict "write_atomic=err:"
     && contains emfile_verdict "retry=true"
     && read_file emfile_file = emfile_before);


  (* ---- guard: big base load full-region hash A/B ---- *)
  let big_file = Filename.concat dir "big.duck" in
  let big_db = D.open_db () in
  must (D.create_table_classified big_db "t" [ "id"; "body" ]);
  must (D.create_table_classified big_db "s" [ "id"; "body" ]);
  let big_body = String.make 1024 'b' in
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified big_db "t"
         [ D.Text (key_of i); D.Text big_body ])
  done;
  must (D.save_classified big_db big_file);
  let big_len = (Unix.stat big_file).Unix.st_size in
  Printf.printf "bench299 big base_bytes=%d\n%!" big_len;
  check "big base above former full-digest cap"
    (big_len > 16 * 1024 * 1024);
  let big_ab_run mode rep =
    Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" mode;
    let file =
      Filename.concat dir
        (Printf.sprintf "big-ab-%s-%d.duck" mode rep)
    in
    copy_file big_file file;
    let t0 = Unix.gettimeofday () in
    let db = load_or_fail file in
    let load_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    must
      (D.insert_classified db "s"
         [ D.Text (Printf.sprintf "big-ab-%s-%d" mode rep);
           D.Text "latency" ]);
    let t1 = Unix.gettimeofday () in
    let ok = D.save_classified db file = Ok () in
    let save_ms = (Unix.gettimeofday () -. t1) *. 1000.0 in
    Printf.printf
      "bench299 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
      mode rep load_ms save_ms ok;
    (ok, load_ms, save_ms)
  in
  List.iter
    (fun rep ->
      ignore (big_ab_run "off" (100 + rep));
      ignore (big_ab_run "on" (100 + rep)))
    [ 0; 1 ];
  let big_ab_off = ref [] and big_ab_on = ref [] in
  List.iter
    (fun rep ->
      big_ab_off := big_ab_run "off" rep :: !big_ab_off;
      big_ab_on := big_ab_run "on" rep :: !big_ab_on)
    [ 0; 1; 2; 3; 4 ];
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  Printf.printf
    "bench299 big ab median load off=%.2f on=%.2f save \
     off=%.2f on=%.2f loadavg %s\n%!"
    (median (List.map (fun (_, l, _) -> l) !big_ab_off))
    (median (List.map (fun (_, l, _) -> l) !big_ab_on))
    (median (List.map (fun (_, _, s) -> s) !big_ab_off))
    (median (List.map (fun (_, _, s) -> s) !big_ab_on))
    (loadavg ());
  check "big append save exact x5 both arms, on median <150ms"
    (List.for_all (fun (ok, _, _) -> ok)
       (!big_ab_off @ !big_ab_on)
    && median (List.map (fun (_, _, s) -> s) !big_ab_on)
       < 150.0);

  (* ---- guard: hot tree + fts_create vs sqlite rebuild ---- *)
  let search_count client name query =
    match Duck_serve.call client "fts_search" [ name; query; "100" ] with
    | Ok (n :: _) -> int_of_string_opt n
    | _ -> None
  in
  let hot_run rep =
    let file =
      Filename.concat dir (Printf.sprintf "hot-%d.duck" rep)
    in
    copy_file base_file file;
    let sock =
      Filename.concat dir (Printf.sprintf "hot-%d.sock" rep)
    in
    let pid =
      spawn file sock [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let client = connect sock file in
    ignore (Duck_serve.call client "ping" []);
    let t0 = Unix.gettimeofday () in
    let created =
      Duck_serve.call client "fts_create"
        [ "t_fts"; "t"; "body"; "unicode61" ]
    in
    let create_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let t1 = Unix.gettimeofday () in
    let ok = search_count client "t_fts" phrase = Some 100 in
    let first_ms = (Unix.gettimeofday () -. t1) *. 1000.0 in
    let d_pss, d_hwm = split_of pid in
    let helpers = helpers_of file pid in
    let h_pss, h_hwm =
      List.fold_left
        (fun (ps, hw) hp ->
          let p, h = split_of hp in
          (ps + p, max hw h))
        (0, 0) helpers
    in
    let tree = d_pss + h_pss in
    Printf.printf
      "bench299 hot rep%d create_ms=%.1f first_ms=%.1f \
       tree_Pss=%dKiB daemon_Pss=%dKiB daemon_VmHWM=%dKiB \
       helper_Pss=%dKiB helper_VmHWM=%dKiB ok=%b\n%!"
      rep create_ms first_ms tree d_pss d_hwm h_pss h_hwm ok;
    Duck_serve.close_client client;
    kill_tree file pid;
    (created = Ok [] && ok, float_of_int tree, create_ms, first_ms)
  in
  let _warm = hot_run 100 in
  let _warm2 = hot_run 101 in
  let hot_runs = List.map hot_run [ 0; 1; 2; 3; 4 ] in
  let hot_tree_med =
    median (List.map (fun (_, t, _, _) -> t) hot_runs)
  in
  let create_med =
    median (List.map (fun (_, _, c, _) -> c) hot_runs)
  in
  Printf.printf
    "bench299 hot median tree_Pss=%.0fKiB create_ms=%.1f \
     first_ms=%.1f loadavg %s\n%!"
    hot_tree_med create_med
    (median (List.map (fun (_, _, _, f) -> f) hot_runs))
    (loadavg ());
  check "hot create+search exact x5 (guard)"
    (List.for_all (fun (ok, _, _, _) -> ok) hot_runs);
  check "hot tree peak median under 40MiB budget (guard)"
    (hot_tree_med < 40960.0);
  let bodies_tsv = Filename.concat dir "bodies.tsv" in
  let oc = open_out bodies_tsv in
  for i = 0 to n_rows - 1 do
    Printf.fprintf oc "%d\t%s\n" i (body_of i)
  done;
  close_out oc;
  let rebuild_py = Filename.concat dir "rebuild.py" in
  write_file rebuild_py
    "import sqlite3, sys, time, statistics, os\n\
     rows=[l.rstrip('\\n').split('\\t',1) for l in open(sys.argv[1],encoding='utf-8')]\n\
     times=[]\n\
     for rep in range(7):\n\
     \    p=sys.argv[2]+str(rep)+'.db'\n\
     \    for suf in ('','-wal','-shm'):\n\
     \        try: os.unlink(p+suf)\n\
     \        except OSError: pass\n\
     \    con=sqlite3.connect(p)\n\
     \    con.execute('PRAGMA journal_mode=WAL')\n\
     \    con.execute('PRAGMA synchronous=FULL')\n\
     \    con.execute('CREATE TABLE t(id TEXT, body TEXT, n INTEGER)')\n\
     \    con.executemany('INSERT INTO t VALUES (?,?,?)',[(f'k{int(i):08d}',b,int(i)) for i,b in rows])\n\
     \    con.commit()\n\
     \    t0=time.perf_counter()\n\
     \    con.execute(\"CREATE VIRTUAL TABLE ft USING fts5(body, content='t', content_rowid='rowid', tokenize='unicode61 remove_diacritics 1')\")\n\
     \    con.execute(\"INSERT INTO ft(ft) VALUES('rebuild')\")\n\
     \    con.commit()\n\
     \    times.append((time.perf_counter()-t0)*1000)\n\
     \    con.close()\n\
     print('sqlite_rebuild_median_ms=%.1f' % statistics.median(times[2:]))\n";
  let rcode, rout =
    run_capture
      [| "python3"; rebuild_py; bodies_tsv;
         Filename.concat dir "sq" |]
  in
  Printf.printf "bench299 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
    (String.trim rout) rcode create_med;
  check "sqlite rebuild oracle ran (guard)" (rcode = 0);

  (* ---- guard: checkpoint tail ---- *)
  let ckpt_file = Filename.concat dir "ckpt.duck" in
  copy_file base_file ckpt_file;
  let ckpt_sock = Filename.concat dir "ckpt.sock" in
  let ckpt_pid =
    spawn ckpt_file ckpt_sock
      [ "OPENCODE_DUCK_CHECKPOINT_BYTES=16384" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ckpt_sock));
  let lat_file w =
    Filename.concat dir (Printf.sprintf "ckpt-lat-%d.txt" w)
  in
  let writer_pids =
    List.init 8 (fun w ->
        match Unix.fork () with
        | 0 ->
            (match
               Duck_serve.connect_tagged ckpt_sock (Some ckpt_file)
             with
             | Duck_serve.Connected c ->
                 let ok = ref true in
                 let lats = ref [] in
                 for i = 0 to 49 do
                   let t0 = Unix.gettimeofday () in
                   (match
                      Duck_serve.call c "row_put"
                        [ "t";
                          "T" ^ Printf.sprintf "ckpt299-%d-%d" w i;
                          "T" ^ String.make 1000 'p';
                          "I" ^ string_of_int i ]
                    with
                    | Ok _ -> ()
                    | Error _ -> ok := false);
                   lats :=
                     (Unix.gettimeofday () -. t0) *. 1000.0 :: !lats
                 done;
                 let oc = open_out (lat_file w) in
                 List.iter
                   (fun ms -> Printf.fprintf oc "%.3f\n" ms)
                   !lats;
                 close_out oc;
                 Duck_serve.close_client c;
                 exit (if !ok then 0 else 1)
             | _ -> exit 2)
        | p -> p)
  in
  let writers_ok =
    List.for_all
      (fun p ->
        match Unix.waitpid [] p with
        | _, Unix.WEXITED 0 -> true
        | _ -> false)
      writer_pids
  in
  let ckpt_client = connect ckpt_sock ckpt_file in
  let stats_of () =
    match Duck_serve.call ckpt_client "commit_stats" [] with
    | Ok fields -> fields
    | Error _ -> []
  in
  let checkpoints_of stats =
    match stats with
    | _ :: _ :: _ :: c :: _ ->
        int_of_string_opt c |> Option.value ~default:0
    | _ -> 0
  in
  ignore
    (wait_until ~timeout_s:3.0 (fun () ->
         checkpoints_of (stats_of ()) > 0));
  Unix.sleepf 0.8;
  let ckpt_stats = stats_of () in
  let ckpt_bytes = (Unix.stat ckpt_file).Unix.st_size in
  Duck_serve.close_client ckpt_client;
  let lats =
    List.concat_map
      (fun w ->
        try
          read_file (lat_file w)
          |> String.split_on_char '\n'
          |> List.filter_map float_of_string_opt
        with Sys_error _ -> [])
      (List.init 8 (fun w -> w))
  in
  let sorted = Array.of_list (List.sort compare lats) in
  let pct q =
    if Array.length sorted = 0 then 0.0
    else
      sorted.(
        min (Array.length sorted - 1)
          (int_of_float (q *. float_of_int (Array.length sorted))))
  in
  let t0 = Unix.gettimeofday () in
  let reload_ok =
    match D.load_classified ckpt_file with
    | Ok _ -> true
    | Error _ -> false
  in
  let reload_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
  Printf.printf
    "bench299 checkpoint guard ok=%b n=%d p50_ms=%.1f \
     p95_ms=%.1f max_ms=%.1f checkpoints=%d file_bytes=%d \
     reload_ms=%.1f stats=%s loadavg %s\n%!"
    writers_ok (Array.length sorted) (pct 0.5) (pct 0.95)
    (pct 1.0) (checkpoints_of ckpt_stats) ckpt_bytes reload_ms
    (String.concat "," ckpt_stats) (loadavg ());
  kill_tree ckpt_file ckpt_pid;
  check "checkpoint guard writers acked+reload"
    (writers_ok && Array.length sorted = 400 && reload_ok);
  check "checkpoint guard fired" (checkpoints_of ckpt_stats > 0);

  (* ---- guard: CJK superset small sample ---- *)
  let corpus =
    [ (0, "database migration compiler cache database");
      (7, "数据库迁移工具 数据库");
      (17, "database 数据库 database 数据库");
      (19, "database 数据库迁移工具数据库系统迁移工具数据库系统");
      (20, "database 数据库");
      (21, "数据库迁移工具数据库系统迁移工具数据库系统迁移工具数据库系统");
      (22, "数据库") ]
  in
  let corpus_file = Filename.concat dir "corpus.duck" in
  let cdb = D.open_db () in
  must (D.create_table_classified cdb "docs" [ "id"; "body" ]);
  List.iter
    (fun (id, body) ->
      must
        (D.insert_classified cdb "docs"
           [ D.Int (Int64.of_int id); D.Text body ]))
    corpus;
  must (D.save_classified cdb corpus_file);
  (match
     Duck_fts.create_with_tokenizer cdb "docs_fts" "docs" "body"
       "unicode61"
   with
   | Ok _ -> ()
   | Error e -> failwith e.D.message);
  must (D.save_classified cdb corpus_file);
  let cmgr = Duck_fts.create_manager corpus_file in
  cmgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh cmgr cdb "docs_fts");
  let duck_ids query =
    match Duck_fts.search cmgr cdb "docs_fts" query 100 with
    | Ok (_, hits) ->
        List.map
          (fun (_, row) ->
            match row with
            | D.Int id :: _ -> Int64.to_int id
            | _ -> -1)
          hits
    | Error e -> failwith (query ^ ": " ^ e.D.message)
  in
  let corpus_tsv = Filename.concat dir "corpus.tsv" in
  write_file corpus_tsv
    (String.concat ""
       (List.map
          (fun (id, body) ->
            Printf.sprintf "%d\t%s\n" id
              (String.map
                 (fun c -> if c = '\t' || c = '\n' then ' ' else c)
                 body))
          corpus));
  let oracle_py = Filename.concat dir "oracle.py" in
  write_file oracle_py
    "import sqlite3, sys\n\
     con = sqlite3.connect(':memory:')\n\
     con.execute(\"CREATE VIRTUAL TABLE ft USING fts5(body, \
     tokenize='unicode61 remove_diacritics 1')\")\n\
     for line in open(sys.argv[1], encoding='utf-8'):\n\
     \    i, body = line.rstrip('\\n').split('\\t', 1)\n\
     \    con.execute('INSERT INTO ft(rowid, body) VALUES (?, ?)', \
     (int(i), body))\n\
     for q in ['数据库', 'database']:\n\
     \    rows = con.execute('SELECT rowid FROM ft WHERE ft \
     MATCH ? ORDER BY bm25(ft)', (q,)).fetchall()\n\
     \    print(q + '\\t' + ','.join(str(r[0]) for r in rows))\n";
  let ocode, oout =
    run_capture [| "python3"; oracle_py; corpus_tsv |]
  in
  Printf.printf "bench299 cjk oracle rc=%d\n%s%!" ocode oout;
  let oracle_ids q =
    String.split_on_char '\n' oout
    |> List.find_map (fun line ->
           match String.split_on_char '\t' line with
           | [ q'; ids ] when q' = q ->
               Some
                 (if ids = "" then []
                  else
                    String.split_on_char ',' ids
                    |> List.filter_map int_of_string_opt)
           | _ -> None)
  in
  (match oracle_ids "数据库" with
   | Some sqlite_ids ->
       Printf.printf "bench299 cjk guard duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "数据库")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk duck superset of sqlite (guard)"
         (List.for_all
            (fun id -> List.mem id (duck_ids "数据库"))
            sqlite_ids)
   | None -> check "cjk oracle present (guard)" false);
  (match oracle_ids "database" with
   | Some sqlite_ids ->
       Printf.printf
         "bench299 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase299 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1

