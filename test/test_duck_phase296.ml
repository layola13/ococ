(* Phase 296: ENOSPC + torn write correctness round
   (lion maintenance ordering).  Fault injection via an
   LD_PRELOAD shim compiled at test time (cc): partial
   write then ENOSPC, fsync ENOSPC, directory-fsync
   ENOSPC, rename ENOSPC, toggled through a control file
   so the same db value / daemon can retry after the
   "disk" frees -- the sqlite SQLITE_FULL contract
   (statement fails, transaction/journal retained, retry
   lands, no corruption, no duplicate).  Torn write:
   journal frame truncation sweep at every offset,
   sector-boundary truncations of a large frame,
   zero/0xFF-filled and bit-flipped complete tails,
   snapshot truncation, orphan temp, sealed journal
   torn/flipped tails; sqlite WAL oracle for the same
   shapes.  Guard re-measures: hot tree Pss, fts_create
   vs sqlite rebuild, checkpoint tail, CJK superset,
   big load full-region hash.  Synthetic, warmup 2 +
   measure 5 medians where timed; ack fsync unchanged;
   PIE.  Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase296.exe *)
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
      (Printf.sprintf "duck296-%s-%d" label (Unix.getpid ()))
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

(* ---- fault-injection shim source (compiled by the
   parent test with cc; child processes and daemons run
   under LD_PRELOAD).  Control file contents, re-read on
   every intercepted call touching a path containing
   DUCK_FI_MATCH: off | w:N (N more write bytes to
   matching fds, partial at the boundary, then ENOSPC)
   | f (fsync on matching fd -> ENOSPC) | d (fsync on a
   matching directory fd -> ENOSPC) | ren (rename to a
   matching dst -> ENOSPC).  Changing the contents
   resets the byte budget, so a scenario can fail one
   save and retry the same db value after "freeing"
   the disk. ---- *)
let fi_source = {|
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

let show_res = function
  | Ok () -> "ok"
  | Error e ->
      Printf.sprintf "err:%s:%s" (D.error_kind_to_string e.D.kind)
        e.D.message

let count_key db key =
  match D.lookup_by_classified db "t" "id" (D.Text key) with
  | Ok rows -> List.length rows
  | Error _ -> -1

let fold_count db =
  D.fold_rows_classified db "t" 0 (fun a _ -> a + 1)

(* ---- child scenarios: same db value, fail one save
   under injection, free the disk, retry.  Prints
   key=value lines the parent asserts on. ---- *)
let fi_child scenario file control aux =
  let set_control s = write_file control s in
  let load () =
    match D.load_classified file with
    | Ok db -> db
    | Error e -> failwith ("load: " ^ e.D.message)
  in
  let reload_count key =
    match D.load_classified file with
    | Ok db -> count_key db key
    | Error e ->
        Printf.printf "reload_err=%s\n%!" e.D.message;
        -99
  in
  let big = String.make 5000 'x' in
  (match scenario with
   | "append" | "append-fsync" ->
       let db = load () in
       must
         (D.insert_classified db "t"
            [ D.Text "fi296"; D.Text big; D.Int 296L ]);
       set_control (if scenario = "append" then "w:100" else "f");
       Printf.printf "save1=%s\n%!"
         (show_res (D.save_classified db file));
       Printf.printf "size_after_fail=%d\n%!"
         (Unix.stat file).Unix.st_size;
       set_control "off";
       Printf.printf "save2=%s\n%!"
         (show_res (D.save_classified db file));
       Printf.printf "reload_fi296=%d\n%!" (reload_count "fi296");
       Printf.printf "reload_total=%s\n%!"
         (match D.load_classified file with
          | Ok db -> (
              match fold_count db with
              | Ok n -> string_of_int n
              | Error e -> "err:" ^ e.D.message)
          | Error e -> "err:" ^ e.D.message)
   | "snapshot" | "snapshot-ren" | "snapshot-dfsync" ->
       let db = load () in
       must
         (D.insert_classified db "t"
            [ D.Text "fi296"; D.Text big; D.Int 296L ]);
       let before = Digest.to_hex (Digest.file file) in
       set_control
         (match scenario with
          | "snapshot" -> "w:1000"
          | "snapshot-ren" -> "ren"
          | _ -> "d");
       Printf.printf "compact1=%s\n%!"
         (show_res (D.compact_classified db file));
       Printf.printf "file_unchanged=%b\n%!"
         (Digest.to_hex (Digest.file file) = before);
       set_control "off";
       Printf.printf "compact2=%s\n%!"
         (show_res (D.compact_classified db file));
       Printf.printf "reload_fi296=%d\n%!" (reload_count "fi296")
   | "backup" ->
       let db = load () in
       let before =
         if Sys.file_exists aux then Digest.to_hex (Digest.file aux)
         else "absent"
       in
       set_control "w:1000";
       Printf.printf "backup1=%s\n%!"
         (match D.backup_db db aux with
          | Ok _ -> "ok"
          | Error e ->
              Printf.sprintf "err:%s:%s"
                (D.error_kind_to_string e.D.kind) e.D.message);
       Printf.printf "dst_unchanged=%b\n%!"
         ((if Sys.file_exists aux then
             Digest.to_hex (Digest.file aux)
           else "absent")
          = before);
       set_control "off";
       Printf.printf "backup2=%s\n%!"
         (match D.backup_db db aux with
          | Ok _ -> "ok"
          | Error e -> "err:" ^ e.D.message);
       Printf.printf "dst_reload=%s\n%!"
         (match D.load_classified aux with
          | Ok db -> (
              match fold_count db with
              | Ok n -> string_of_int n
              | Error e -> "err:" ^ e.D.message)
          | Error e -> "err:" ^ e.D.message)
   | "seal" ->
       let before =
         if Sys.file_exists aux then Digest.to_hex (Digest.file aux)
         else "absent"
       in
       set_control "w:1000";
       let seal () =
         Duck_sealed.seal_file ~mode:Duck_sealed.Machine
           ~passphrase:None
           ~machine_id:(Some "synthetic-machine-296") file aux
       in
       Printf.printf "seal1=%s\n%!" (show_res (seal ()));
       Printf.printf "dst_unchanged=%b\n%!"
         ((if Sys.file_exists aux then
             Digest.to_hex (Digest.file aux)
           else "absent")
          = before);
       set_control "off";
       Printf.printf "seal2=%s\n%!" (show_res (seal ()))
   | "attach" ->
       let db = load () in
       must
         (match D.attach_db_classified db ~name:"aux" ~path:aux ()
          with
          | Ok () -> Ok ()
          | Error e -> Error e);
       must
         (D.insert_classified db "t"
            [ D.Text "fi296main"; D.Text big; D.Int 296L ]);
       must
         (D.insert_qualified_classified db "aux.t"
            [ D.Text "fi296aux"; D.Text big; D.Int 296L ]);
       set_control "w:100";
       let save_all () =
         D.save_all_classified db ~main_path:file
           ~main_opaque:false
           ~main_flush:(fun () -> D.save_classified db file)
       in
       Printf.printf "save_all1=%s\n%!" (show_res (save_all ()));
       set_control "off";
       Printf.printf "save_all2=%s\n%!" (show_res (save_all ()))
   | other -> failwith ("unknown scenario " ^ other));
  exit 0

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  Random.self_init ();
  (match Array.to_list Sys.argv with
   | _ :: "--fi-child" :: scenario :: file :: control :: rest ->
       fi_child scenario file control
         (match rest with aux :: _ -> aux | [] -> "")
   | _ -> ());
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let self_exe =
    let cand =
      Filename.concat root
        "_build/default/test/test_duck_phase296.exe"
    in
    if Sys.file_exists cand then cand
    else if Filename.is_relative Sys.argv.(0) then
      Filename.concat (Sys.getcwd ()) Sys.argv.(0)
    else Sys.argv.(0)
  in
  let dir = tmpdir "bench" in
  Printf.printf "bench296 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase296 section present"
    (contains duck_doc "第二百九十六阶段");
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
  Printf.printf "bench296 base_bytes=%d loadavg %s\n%!" base_len
    (loadavg ());

  let load_or_fail file =
    match D.load_classified file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  (* phase295 neighbour re-pin: identical rename, save lands *)
  let rn_file = Filename.concat dir "rename-repin.duck" in
  copy_file base_file rn_file;
  let rn_db = load_or_fail rn_file in
  copy_file rn_file (rn_file ^ ".copy296");
  Unix.rename (rn_file ^ ".copy296") rn_file;
  must
    (D.insert_classified rn_db "t"
       [ D.Text "rn296"; D.Text "rename repin"; D.Int 296L ]);
  check "phase295 identical rename save lands (re-pin)"
    (D.save_classified rn_db rn_file = Ok ()
     && count_key (load_or_fail rn_file) "rn296" = 1);

  (* ---- compile the fault-injection shim ---- *)
  let fi_c = Filename.concat dir "fi.c" in
  let fi_so = Filename.concat dir "fi.so" in
  write_file fi_c fi_source;
  let cc_code, cc_out =
    run_capture
      [| "cc"; "-shared"; "-fPIC"; "-O2"; "-o"; fi_so; fi_c;
         "-ldl" |]
  in
  Printf.printf "bench296 fi compile rc=%d %s\n%!" cc_code
    (String.trim cc_out);
  check "fault injection shim compiled" (cc_code = 0);

  let control = Filename.concat dir "fi-control.txt" in
  write_file control "off";
  let fi_env match_str extra =
    let overridden =
      [ "LD_PRELOAD="; "DUCK_FI_CONTROL="; "DUCK_FI_MATCH=";
        "OPENCODE_DUCK_DAEMON=" ]
      @ List.map
          (fun kv ->
            match String.index_opt kv '=' with
            | Some i -> String.sub kv 0 (i + 1)
            | None -> kv)
          extra
    in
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
      (Array.of_list
         ([ "LD_PRELOAD=" ^ fi_so;
            "DUCK_FI_CONTROL=" ^ control;
            "DUCK_FI_MATCH=" ^ match_str;
            "OPENCODE_DUCK_DAEMON=off" ]
          @ extra))
  in
  let run_child scenario file match_str aux =
    write_file control "off";
    let code, out =
      run_capture_env (fi_env match_str [])
        [| self_exe; "--fi-child"; scenario; file; control; aux |]
    in
    Printf.printf "bench296 child %s rc=%d\n%s%!" scenario code out;
    (code, out)
  in
  let kv out key =
    String.split_on_char '\n' out
    |> List.find_map (fun line ->
           let prefix = key ^ "=" in
           if
             String.length line > String.length prefix
             && String.sub line 0 (String.length prefix) = prefix
           then
             Some
               (String.sub line (String.length prefix)
                  (String.length line - String.length prefix))
           else None)
  in
  let is_err_io = function
    | Some s -> contains s "err:io:" && contains s "No space"
    | None -> false
  in

  (* ENOSPC 1: journal append, partial frame then ENOSPC;
     same db value retries after freeing (sqlite
     SQLITE_FULL contract), exactly one row lands. *)
  let app_file = Filename.concat dir "fi-append.duck" in
  copy_file base_file app_file;
  let code, out =
    run_child "append" app_file "fi-append.duck" ""
  in
  check "enospc append save fails io/no-space"
    (code = 0 && is_err_io (kv out "save1"));
  check "enospc append retry same db value lands once"
    (kv out "save2" = Some "ok" && kv out "reload_fi296" = Some "1"
     && kv out "reload_total" = Some (string_of_int (n_rows + 1)));

  (* ENOSPC 2: fsync ENOSPC after the whole frame wrote;
     retry must not duplicate the row. *)
  let appf_file = Filename.concat dir "fi-append-fsync.duck" in
  copy_file base_file appf_file;
  let code, out =
    run_child "append-fsync" appf_file "fi-append-fsync.duck" ""
  in
  check "enospc append fsync save fails io/no-space"
    (code = 0 && is_err_io (kv out "save1"));
  check "enospc append fsync retry lands exactly once"
    (kv out "save2" = Some "ok" && kv out "reload_fi296" = Some "1"
     && kv out "reload_total" = Some (string_of_int (n_rows + 1)));

  (* ENOSPC 3: snapshot compaction mid-temp-write;
     original byte-identical, retry lands. *)
  let snap_file = Filename.concat dir "fi-snapshot.duck" in
  copy_file base_file snap_file;
  let code, out =
    run_child "snapshot" snap_file "fi-snapshot.duck" ""
  in
  check "enospc snapshot compact fails, original untouched"
    (code = 0 && is_err_io (kv out "compact1")
     && kv out "file_unchanged" = Some "true");
  check "enospc snapshot retry lands"
    (kv out "compact2" = Some "ok"
     && kv out "reload_fi296" = Some "1");
  let snap_tmp_leftovers =
    Sys.readdir dir |> Array.to_list
    |> List.filter (fun n -> contains n "fi-snapshot.duck.tmp")
  in
  check "enospc snapshot temp cleaned" (snap_tmp_leftovers = []);

  (* ENOSPC 4: rename itself fails; original untouched,
     retry lands. *)
  let ren_file = Filename.concat dir "fi-rename.duck" in
  copy_file base_file ren_file;
  let code, out =
    run_child "snapshot-ren" ren_file "fi-rename.duck" ""
  in
  check "enospc rename compact fails, original untouched"
    (code = 0 && is_err_io (kv out "compact1")
     && kv out "file_unchanged" = Some "true");
  check "enospc rename retry lands"
    (kv out "compact2" = Some "ok"
     && kv out "reload_fi296" = Some "1");

  (* ENOSPC 5: directory fsync after rename fails.
     Phase299 lion ruling superseded the best-effort
     bound pinned here originally: compact hard-fails
     before ack, the landed snapshot is exact, and a
     retry confirms. *)
  let dfsync_dir = Filename.concat dir "snapd296" in
  Unix.mkdir dfsync_dir 0o700;
  let dfsync_file = Filename.concat dfsync_dir "db.duck" in
  copy_file base_file dfsync_file;
  let code, out = run_child "snapshot-dfsync" dfsync_file "snapd296" "" in
  Printf.printf "bench296 dfsync probe compact1=%s unchanged=%s\n%!"
    (Option.value (kv out "compact1") ~default:"?")
    (Option.value (kv out "file_unchanged") ~default:"?");
  check "enospc dir-fsync compact hard-fails (phase299 ruling)"
    (code = 0 && is_err_io (kv out "compact1")
     && kv out "compact2" = Some "ok"
     && kv out "reload_fi296" = Some "1");

  (* ENOSPC 6: backup destination mid-write; old dst
     byte-identical, retry lands full copy. *)
  let bk_src = Filename.concat dir "fi-backup-src.duck" in
  let bk_dst = Filename.concat dir "fi-backup-dst.duck" in
  copy_file base_file bk_src;
  write_file bk_dst "old-backup-bytes";
  let code, out =
    run_child "backup" bk_src "fi-backup-dst.duck" bk_dst
  in
  check "enospc backup fails, old dst untouched"
    (code = 0 && is_err_io (kv out "backup1")
     && kv out "dst_unchanged" = Some "true");
  check "enospc backup retry lands"
    (kv out "backup2" = Some "ok"
     && kv out "dst_reload" = Some (string_of_int n_rows));

  (* ENOSPC 7: seal (write_atomic_with) mid-write; old
     envelope untouched, retry lands. *)
  let seal_dst = Filename.concat dir "fi-sealed-dst.duck" in
  write_file seal_dst "old-envelope-bytes";
  let code, out =
    run_child "seal" bk_src "fi-sealed-dst.duck" seal_dst
  in
  check "enospc seal fails, old dst untouched"
    (code = 0 && is_err_io (kv out "seal1")
     && kv out "dst_unchanged" = Some "true");
  check "enospc seal retry lands" (kv out "seal2" = Some "ok");

  (* ENOSPC 8: cross-file attach save_all, aux append
     fills mid-flush: error leaves the transaction
     prepared; reopening rolls both files back, then a
     clean save_all lands. *)
  let att_main = Filename.concat dir "fi-att-main.duck" in
  let att_aux = Filename.concat dir "fi-att-aux.duck" in
  copy_file base_file att_main;
  copy_file base_file att_aux;
  let code, out =
    run_child "attach" att_main "fi-att-aux.duck" att_aux
  in
  check "enospc attach save_all fails prepared"
    (code = 0
     && (match kv out "save_all1" with
         | Some s -> contains s "err:" && contains s "prepared"
         | None -> false));
  Printf.printf "bench296 attach same-process retry=%s\n%!"
    (Option.value (kv out "save_all2") ~default:"?");
  let att_reopened = load_or_fail att_main in
  check "enospc attach reopen rolls back both"
    (count_key att_reopened "fi296main" = 0
     && count_key (load_or_fail att_aux) "fi296aux" = 0);
  must
    (match
       D.attach_db_classified att_reopened ~name:"aux" ~path:att_aux
         ()
     with
     | Ok () -> Ok ()
     | Error e -> Error e);
  must
    (D.insert_classified att_reopened "t"
       [ D.Text "fi296main"; D.Text "after recovery"; D.Int 296L ]);
  must
    (D.insert_qualified_classified att_reopened "aux.t"
       [ D.Text "fi296aux"; D.Text "after recovery"; D.Int 296L ]);
  check "enospc attach clean save_all after recovery lands"
    (D.save_all_classified att_reopened ~main_path:att_main
       ~main_opaque:false
       ~main_flush:(fun () ->
         D.save_classified att_reopened att_main)
     = Ok ()
     && count_key (load_or_fail att_main) "fi296main" = 1
     && count_key (load_or_fail att_aux) "fi296aux" = 1);

  (* ---- daemon ENOSPC: plain append, checkpoint
     snapshot, sealed journal append ---- *)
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
  let show_call = function
    | Ok cells -> "Ok[" ^ String.concat "," cells ^ "]"
    | Error e -> "Error:" ^ e.D.message
  in
  let row_put c key body =
    Duck_serve.call c "row_put"
      [ "t"; "T" ^ key; "T" ^ body; "I296" ]
  in
  let row_get c key =
    Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ key ]
  in
  let spawn_fi file sock match_str extra =
    write_file control "off";
    let pid = spawn_env file sock (fi_env match_str extra) in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    (pid, connect sock file)
  in

  (* daemon plain append ENOSPC: error ack, next write
     after freeing must land both rows (journal
     retained, not wedged). *)
  let d_file = Filename.concat dir "fi-daemon.duck" in
  copy_file base_file d_file;
  let d_sock = Filename.concat dir "fi-daemon.sock" in
  let d_pid, d_c = spawn_fi d_file d_sock "fi-daemon.duck" [] in
  ignore (Duck_serve.call d_c "ping" []);
  write_file control "w:50";
  let d_put1 = row_put d_c "d296a" (String.make 5000 'd') in
  write_file control "off";
  let d_put2 = row_put d_c "d296b" "second" in
  let d_get_a = row_get d_c "d296a" in
  let d_get_b = row_get d_c "d296b" in
  Printf.printf "bench296 daemon put1=%s put2=%s get_a=%s get_b=%s\n%!"
    (show_call d_put1) (show_call d_put2) (show_call d_get_a)
    (show_call d_get_b);
  check "enospc daemon append error ack"
    (match d_put1 with Error _ -> true | Ok _ -> false);
  (* daemon commit error resyncs by reload: the unacked
     row is dropped, the daemon is not wedged, the next
     write lands; the client retries the failed put *)
  check "enospc daemon resync drops unacked, next write lands"
    (d_put2 = Ok [] && d_get_a = Ok [ "0" ]
     && (match d_get_b with Ok [ _; _; _; _; _ ] -> true | _ -> false));
  let d_put3 = row_put d_c "d296a" (String.make 5000 'd') in
  check "enospc daemon client retry lands"
    (d_put3 = Ok []
     && (match row_get d_c "d296a" with
         | Ok [ _; _; _; _; _ ] -> true
         | _ -> false));
  Duck_serve.close_client d_c;
  kill_tree d_file d_pid;
  check "enospc daemon rows survive respawn reload"
    (count_key (load_or_fail d_file) "d296a" = 1
     && count_key (load_or_fail d_file) "d296b" = 1);

  (* daemon checkpoint snapshot ENOSPC (threshold 1:
     every commit snapshots): error ack, retry lands. *)
  let ck_file = Filename.concat dir "fi-daemon-ckpt.duck" in
  copy_file base_file ck_file;
  let ck_sock = Filename.concat dir "fi-daemon-ckpt.sock" in
  let ck_pid, ck_c =
    spawn_fi ck_file ck_sock "fi-daemon-ckpt.duck"
      [ "OPENCODE_DUCK_CHECKPOINT_BYTES=1" ]
  in
  ignore (Duck_serve.call ck_c "ping" []);
  write_file control "w:1000";
  let ck_put1 = row_put ck_c "ck296a" (String.make 5000 'c') in
  write_file control "off";
  let ck_put2 = row_put ck_c "ck296b" "second" in
  Printf.printf "bench296 daemon-ckpt put1=%s put2=%s\n%!"
    (show_call ck_put1) (show_call ck_put2);
  check "enospc daemon checkpoint error ack"
    (match ck_put1 with Error _ -> true | Ok _ -> false);
  check "enospc daemon checkpoint resync, next write lands"
    (ck_put2 = Ok [] && row_get ck_c "ck296a" = Ok [ "0" ]);
  let ck_put3 = row_put ck_c "ck296a" (String.make 5000 'c') in
  check "enospc daemon checkpoint client retry lands"
    (ck_put3 = Ok []
     && (match row_get ck_c "ck296a" with
         | Ok [ _; _; _; _; _ ] -> true
         | _ -> false));
  Duck_serve.close_client ck_c;
  kill_tree ck_file ck_pid;
  check "enospc daemon checkpoint rows reload exact"
    (count_key (load_or_fail ck_file) "ck296a" = 1
     && count_key (load_or_fail ck_file) "ck296b" = 1);

  (* daemon sealed journal append ENOSPC: sealed append
     already truncates back on failure (phase220);
     pin error ack + retry lands both, respawn exact. *)
  let sealed_env =
    [ "OPENCODE_DUCK_SEALED_MODE=machine";
      "DUCK_MACHINE_ID=synthetic-machine-296" ]
  in
  let seal_copy tag src =
    let file = Filename.concat dir (tag ^ ".duck") in
    (match
       Duck_sealed.seal_file ~mode:Duck_sealed.Machine
         ~passphrase:None
         ~machine_id:(Some "synthetic-machine-296") src file
     with
     | Ok () -> ()
     | Error e -> failwith e.D.message);
    file
  in
  let sd_file = seal_copy "fi-sealed-daemon" base_file in
  let sd_sock = Filename.concat dir "fi-sealed-daemon.sock" in
  let sd_pid, sd_c =
    spawn_fi sd_file sd_sock "fi-sealed-daemon.duck" sealed_env
  in
  ignore (Duck_serve.call sd_c "ping" []);
  ignore (row_get sd_c (key_of 7));
  write_file control "w:50";
  let sd_put1 = row_put sd_c "sd296a" (String.make 5000 's') in
  write_file control "off";
  let sd_put2 = row_put sd_c "sd296b" "second" in
  Printf.printf "bench296 sealed-daemon put1=%s put2=%s\n%!"
    (show_call sd_put1) (show_call sd_put2);
  check "enospc sealed daemon append error ack"
    (match sd_put1 with Error _ -> true | Ok _ -> false);
  check "enospc sealed daemon resync, next write lands"
    (sd_put2 = Ok [] && row_get sd_c "sd296a" = Ok [ "0" ]);
  let sd_put3 = row_put sd_c "sd296a" (String.make 5000 's') in
  check "enospc sealed daemon client retry lands"
    (sd_put3 = Ok []
     && (match row_get sd_c "sd296a" with
         | Ok [ _; _; _; _; _ ] -> true
         | _ -> false));
  Duck_serve.close_client sd_c;
  kill_tree sd_file sd_pid;
  let sd2_sock = Filename.concat dir "fi-sealed-daemon2.sock" in
  let sd2_pid, sd2_c =
    spawn_fi sd_file sd2_sock "fi-sealed-daemon.duck" sealed_env
  in
  check "enospc sealed daemon rows survive respawn"
    ((match row_get sd2_c "sd296a" with
      | Ok [ _; _; _; _; _ ] -> true
      | _ -> false)
     && (match row_get sd2_c "sd296b" with
         | Ok [ _; _; _; _; _ ] -> true
         | _ -> false));
  Duck_serve.close_client sd2_c;
  kill_tree sd_file sd2_pid;

  (* ---- torn write: journal frame truncation sweep.
     Small frame, every offset; large frame, sector
     boundaries.  A torn append was never acked: load
     drops it, prior state exact, next save truncates
     and lands. ---- *)
  let torn_base = Filename.concat dir "torn-base.duck" in
  let tdb = D.open_db () in
  must (D.create_table_classified tdb "t" [ "id"; "body"; "n" ]);
  for i = 0 to 2 do
    must
      (D.insert_classified tdb "t"
         [ D.Text (Printf.sprintf "a%d" i);
           D.Text (Printf.sprintf "body %d" i); D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified tdb torn_base);
  let snap_len = (Unix.stat torn_base).Unix.st_size in
  must
    (D.insert_classified tdb "t"
       [ D.Text "torn296"; D.Text (String.make 200 't'); D.Int 296L ]);
  must (D.save_classified tdb torn_base);
  let full = read_file torn_base in
  let full_len = String.length full in
  Printf.printf "bench296 torn snap_len=%d full_len=%d frame=%d\n%!"
    snap_len full_len (full_len - snap_len);
  let sweep_file = Filename.concat dir "torn-sweep.duck" in
  let sweep_bad = ref [] in
  for off = snap_len to full_len - 1 do
    write_file sweep_file (String.sub full 0 off);
    match D.load_classified sweep_file with
    | Ok db ->
        let ok =
          fold_count db = Ok 3 && count_key db "torn296" = 0
          && (off = snap_len
              || D.tail_status db
                 = D.Incomplete_tail_dropped (off - snap_len))
        in
        if not ok then sweep_bad := off :: !sweep_bad
    | Error e ->
        sweep_bad := off :: !sweep_bad;
        Printf.printf "bench296 torn sweep off=%d err=%s\n%!" off
          e.D.message
  done;
  check "torn journal truncation sweep every offset drops clean"
    (!sweep_bad = []);
  (* next save after torn drop truncates and lands *)
  write_file sweep_file (String.sub full 0 (full_len - 7));
  let sweep_db = load_or_fail sweep_file in
  must
    (D.insert_classified sweep_db "t"
       [ D.Text "after296"; D.Text "landed"; D.Int 296L ]);
  check "torn tail next save truncates and lands"
    (D.save_classified sweep_db sweep_file = Ok ()
     && count_key (load_or_fail sweep_file) "after296" = 1
     && fold_count (load_or_fail sweep_file) = Ok 4);

  (* large frame sector-boundary truncations *)
  let big_torn = Filename.concat dir "torn-big.duck" in
  copy_file torn_base big_torn;
  let bdb = load_or_fail big_torn in
  must
    (D.insert_classified bdb "t"
       [ D.Text "bigtorn296"; D.Text (String.make 20000 'b');
         D.Int 296L ]);
  must (D.save_classified bdb big_torn);
  let big_full = read_file big_torn in
  let big_bad = ref [] in
  let sector_offsets =
    let acc = ref [] in
    let off = ref (full_len + 512) in
    while !off < String.length big_full do
      acc := (!off - 1) :: !off :: (!off + 1) :: !acc;
      off := !off + 512
    done;
    !acc
  in
  List.iter
    (fun off ->
      write_file sweep_file (String.sub big_full 0 off);
      match D.load_classified sweep_file with
      | Ok db ->
          if not (fold_count db = Ok 4 && count_key db "bigtorn296" = 0)
          then big_bad := off :: !big_bad
      | Error e ->
          big_bad := off :: !big_bad;
          Printf.printf "bench296 torn sector off=%d err=%s\n%!" off
            e.D.message)
    sector_offsets;
  check "torn large frame sector truncations drop clean"
    (!big_bad = []);

  (* complete-but-invalid tails: size landed, payload
     sectors zero/garbage/flipped (sector torn write
     with metadata replay), garbage length.  Phase42
     semantics: refuse Corrupt with journal offset,
     file untouched -- bit rot in an acked tail frame
     is indistinguishable, sqlite WAL drops instead
     (oracle below); bound recorded in docs. *)
  let tail_case name mutate =
    let data = Bytes.of_string full in
    mutate data;
    write_file sweep_file (Bytes.to_string data);
    let before = Digest.to_hex (Digest.file sweep_file) in
    let res = D.load_classified sweep_file in
    Printf.printf "bench296 torn %s -> %s\n%!" name
      (match res with
       | Ok db ->
           Printf.sprintf "ok total=%s"
             (match fold_count db with
              | Ok n -> string_of_int n
              | Error e -> "err:" ^ e.D.message)
       | Error e ->
           Printf.sprintf "err:%s:%s"
             (D.error_kind_to_string e.D.kind) e.D.message);
    check ("torn complete-invalid " ^ name ^ " refuses untouched")
      ((match res with
        | Error e -> e.D.kind = D.Corrupt_file
        | Ok _ -> false)
       && Digest.to_hex (Digest.file sweep_file) = before)
  in
  tail_case "zero-filled payload" (fun data ->
      Bytes.fill data (snap_len + 4) (full_len - snap_len - 4) '\x00');
  tail_case "0xff-filled payload" (fun data ->
      Bytes.fill data (snap_len + 4) (full_len - snap_len - 4) '\xff');
  tail_case "flipped payload byte" (fun data ->
      let off = snap_len + 20 in
      Bytes.set data off
        (Char.chr (Char.code (Bytes.get data off) lxor 0xff)));
  tail_case "flipped trailer byte" (fun data ->
      let off = full_len - 1 in
      Bytes.set data off
        (Char.chr (Char.code (Bytes.get data off) lxor 0xff)));
  tail_case "garbage length header" (fun data ->
      Bytes.set_int32_be data snap_len 0x7fffffffl);
  tail_case "zero length header" (fun data ->
      Bytes.set_int32_be data snap_len 0l);

  (* snapshot truncation: never a partial accept *)
  let snap_bad = ref [] in
  List.iter
    (fun off ->
      write_file sweep_file (String.sub full 0 off);
      match D.load_classified sweep_file with
      | Ok _ -> snap_bad := off :: !snap_bad
      | Error _ -> ())
    [ 0; 1; 7; 8; 100; snap_len / 2; snap_len - 1 ];
  check "torn snapshot truncations all refuse" (!snap_bad = []);

  (* orphan snapshot temp beside a live file: ignored *)
  let orphan_file = Filename.concat dir "torn-orphan.duck" in
  copy_file torn_base orphan_file;
  write_file (orphan_file ^ ".tmp.999.1.1")
    (String.sub full 0 (snap_len / 2));
  check "torn orphan temp ignored, live file exact"
    (fold_count (load_or_fail orphan_file) = Ok 4);

  (* sealed journal torn tail: daemon write lands a
     journal frame, kill, truncate tail bytes, respawn
     opens with the torn frame dropped; flipped byte
     in the complete frame refuses (unified refusal). *)
  let st_file = seal_copy "torn-sealed" torn_base in
  let st_sock = Filename.concat dir "torn-sealed.sock" in
  let st_pid, st_c =
    spawn_fi st_file st_sock "torn-sealed.duck" sealed_env
  in
  ignore (Duck_serve.call st_c "ping" []);
  let st_put = row_put st_c "st296" (String.make 500 's') in
  Duck_serve.close_client st_c;
  kill_tree st_file st_pid;
  let st_bytes = read_file st_file in
  Printf.printf "bench296 sealed torn put=%s sealed_len=%d\n%!"
    (show_call st_put) (String.length st_bytes);
  let st_trunc = Filename.concat dir "torn-sealed-trunc.duck" in
  write_file st_trunc
    (String.sub st_bytes 0 (String.length st_bytes - 10));
  let st2_sock = Filename.concat dir "torn-sealed2.sock" in
  let st2_pid, st2_c =
    spawn_fi st_trunc st2_sock "torn-sealed-trunc.duck" sealed_env
  in
  let st2_get = row_get st2_c "st296" in
  let st2_old = row_get st2_c "a0" in
  Printf.printf "bench296 sealed torn respawn get=%s old=%s\n%!"
    (show_call st2_get) (show_call st2_old);
  check "torn sealed journal tail drops, prior state exact"
    (st_put = Ok [] && st2_get = Ok [ "0" ]
     && (match st2_old with Ok [ _; _; _; _; _ ] -> true | _ -> false));
  Duck_serve.close_client st2_c;
  kill_tree st_trunc st2_pid;
  let st_flip = Filename.concat dir "torn-sealed-flip.duck" in
  let st_data = Bytes.of_string st_bytes in
  let flip_off = Bytes.length st_data - 20 in
  Bytes.set st_data flip_off
    (Char.chr (Char.code (Bytes.get st_data flip_off) lxor 0xff));
  write_file st_flip (Bytes.to_string st_data);
  let st3_sock = Filename.concat dir "torn-sealed3.sock" in
  write_file control "off";
  let st3_pid =
    spawn_env st_flip st3_sock
      (fi_env "torn-sealed-flip.duck" sealed_env)
  in
  Unix.sleepf 1.0;
  let st3_alive =
    match Unix.waitpid [ Unix.WNOHANG ] st3_pid with
    | 0, _ -> true
    | _ -> false
    | exception Unix.Unix_error _ -> false
  in
  let st3_serves =
    st3_alive
    && (match Duck_serve.connect_tagged st3_sock (Some st_flip) with
        | Duck_serve.Connected c ->
            let r = row_get c "a0" in
            Duck_serve.close_client c;
            (match r with Ok [ _; _; _; _; _ ] -> true | _ -> false)
        | _ -> false)
  in
  Printf.printf "bench296 sealed flipped tail alive=%b serves=%b\n%!"
    st3_alive st3_serves;
  check "torn sealed complete-invalid tail refuses to serve"
    (not st3_serves);
  kill_tree st_flip st3_pid;

  (* ---- sqlite oracle: ENOSPC (RLIMIT_FSIZE) and WAL
     torn tails, same shapes ---- *)
  let oracle_py = Filename.concat dir "enospc_oracle.py" in
  write_file oracle_py
    "import sqlite3, sys, os\n\
     d, control = sys.argv[1], sys.argv[2]\n\
     p = os.path.join(d, 'sq-full.db')\n\
     con = sqlite3.connect(p)\n\
     con.execute('PRAGMA journal_mode=WAL')\n\
     con.execute('PRAGMA synchronous=FULL')\n\
     con.execute('CREATE TABLE t(id TEXT, body TEXT)')\n\
     con.execute('INSERT INTO t VALUES (?,?)', ('a', 'x'*100))\n\
     con.commit()\n\
     open(control, 'w').write('w:1000')\n\
     err = ''\n\
     try:\n\
     \    con.execute('INSERT INTO t VALUES (?,?)', ('b', 'y'*200000))\n\
     \    con.commit()\n\
     except Exception as e:\n\
     \    err = type(e).__name__ + ':' + str(e)\n\
     print('sqlite_full_err=' + err)\n\
     print('sqlite_txn_active=' + str(con.in_transaction))\n\
     open(control, 'w').write('off')\n\
     con.execute('INSERT INTO t VALUES (?,?)', ('b', 'y'*200000))\n\
     con.commit()\n\
     print('sqlite_rows=' + str(con.execute('SELECT count(*) FROM t').fetchone()[0]))\n\
     print('sqlite_integrity=' + con.execute('PRAGMA integrity_check').fetchone()[0])\n\
     con.close()\n\
     for shape in ('trunc', 'flip'):\n\
     \    p = os.path.join(d, 'sq-wal-' + shape + '.db')\n\
     \    pid = os.fork()\n\
     \    if pid == 0:\n\
     \        c = sqlite3.connect(p)\n\
     \        c.execute('PRAGMA journal_mode=WAL')\n\
     \        c.execute('PRAGMA synchronous=FULL')\n\
     \        c.execute('PRAGMA wal_autocheckpoint=0')\n\
     \        c.execute('CREATE TABLE t(id TEXT, body TEXT)')\n\
     \        c.execute('INSERT INTO t VALUES (?,?)', ('a', 'x'*100))\n\
     \        c.commit()\n\
     \        c.execute('INSERT INTO t VALUES (?,?)', ('b', 'y'*5000))\n\
     \        c.commit()\n\
     \        os._exit(0)\n\
     \    os.waitpid(pid, 0)\n\
     \    wal = p + '-wal'\n\
     \    data = bytearray(open(wal, 'rb').read())\n\
     \    if shape == 'trunc':\n\
     \        open(wal, 'wb').write(data[:-10])\n\
     \    else:\n\
     \        data[-20] ^= 0xff\n\
     \        open(wal, 'wb').write(data)\n\
     \    c = sqlite3.connect(p)\n\
     \    rows = [r[0] for r in c.execute('SELECT id FROM t ORDER BY id')]\n\
     \    print('sqlite_wal_' + shape + '_rows=' + ','.join(rows))\n\
     \    print('sqlite_wal_' + shape + '_integrity=' + c.execute('PRAGMA integrity_check').fetchone()[0])\n\
     \    c.close()\n";
  write_file control "off";
  let ocode, oout =
    run_capture_env (fi_env "sq-full" [])
      [| "python3"; oracle_py; dir; control |]
  in
  Printf.printf "bench296 sqlite oracle rc=%d\n%s%!" ocode oout;
  check "sqlite enospc oracle ran" (ocode = 0);
  (* sqlite: SQLITE_FULL at commit rolls the transaction
     back (client re-executes after freeing, like the
     daemon resync); embedded duck retains the journal
     and the same save retries, strictly stronger *)
  check "sqlite full rolls back, re-execute lands (oracle)"
    ((match kv oout "sqlite_full_err" with
      | Some s -> contains s "full"
      | None -> false)
     && kv oout "sqlite_txn_active" = Some "False"
     && kv oout "sqlite_rows" = Some "2"
     && kv oout "sqlite_integrity" = Some "ok");
  check "sqlite wal torn tails drop, prior state (oracle)"
    (kv oout "sqlite_wal_trunc_rows" = Some "a"
     && kv oout "sqlite_wal_flip_rows" = Some "a"
     && kv oout "sqlite_wal_flip_integrity" = Some "ok");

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
  Printf.printf "bench296 big base_bytes=%d\n%!" big_len;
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
      "bench296 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench296 big ab median load off=%.2f on=%.2f save \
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
      "bench296 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench296 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench296 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt296-%d-%d" w i;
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
    "bench296 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench296 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench296 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench296 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase296 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
