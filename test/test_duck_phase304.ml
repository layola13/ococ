(* Phase 304: SIGBUS dimension -- packed mmap FTS
   sidecar truncated/shrunk under a live mapping
   (lion maintenance ordering).  Probe-measured
   before the fix (synthetic 20000 rows, sidecar
   2291016 bytes, forked children, parent truncates
   to 4096 mid-operation): truncation during packed
   evaluation and during packed creation both
   killed the child by SIGBUS (the only mmap in
   the tree is the phase-271 packed sidecar;
   daemon, FTS helper and embedded share it);
   truncation between searches was already caught
   by the sidecar stat re-proof.  Now a C SIGBUS
   guard arms the mapping range around creation
   and evaluation: the handler zero-page-shadows a
   faulting page, the caller re-proves the sidecar
   stat afterwards and discards the packed form /
   result on any change, falling back to heap
   decode/rebuild with exact results.  A longjmp
   variant was probe-rejected (heap corruption:
   OCaml alloc/trap pointers live in registers).
   Guard installs only under a default SIGBUS
   disposition (phase-300 pattern); a host ignore /
   custom handler disables packed serving instead.
   libsqlite with mmap_size dies by SIGBUS on the
   same truncation (oracle pinned, divergence
   stated).  Guard re-measures: hot tree Pss,
   fts_create vs sqlite rebuild, checkpoint tail,
   CJK superset, big base load full-region hash.
   Synthetic 20000 rows, warmup 2 + measure 5
   medians where timed; ack fsync unchanged; PIE.
   Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase304.exe *)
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
      (Printf.sprintf "duck304-%s-%d" label (Unix.getpid ()))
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

let () =
  begin


  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  Random.self_init ();
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let dir = tmpdir "bench" in
  Printf.printf "bench304 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase303 section present"
    (contains duck_doc "第三百零三阶段");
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
  Printf.printf "bench304 base_bytes=%d loadavg %s\n%!" base_len
    (loadavg ());

  let load_or_fail file =
    match D.load_classified file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  let _count_key db key =
    match D.lookup_by_classified db "t" "id" (D.Text key) with
    | Ok rows -> List.length rows
    | Error _ -> -1
  in
  let _is_link p = (Unix.lstat p).Unix.st_kind = Unix.S_LNK in
  let _small_db rows =
    let d = D.open_db () in
    must (D.create_table_classified d "t" [ "id"; "body"; "n" ]);
    List.iter
      (fun k ->
        must
          (D.insert_classified d "t"
             [ D.Text k; D.Text ("body " ^ k); D.Int 304L ]))
      rows;
    d
  in
  let _insert304 d k =
    must
      (D.insert_classified d "t"
         [ D.Text k; D.Text ("body " ^ k); D.Int 304L ])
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
      [ "t"; "T" ^ key; "T" ^ body; "I304" ]
  in
  let _row_get c key =
    Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ key ]
  in
  (* ---- dimension: SIGBUS / packed mmap sidecar
     truncated under a live mapping (phase304) ---- *)
  let dim_file = Filename.concat dir "dim.duck" in
  copy_file base_file dim_file;
  let dim_db = load_or_fail dim_file in
  (match
     Duck_fts.create_with_tokenizer dim_db "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "dim registry create");
  must (D.save_classified dim_db dim_file);
  let dim_mgr = Duck_fts.create_manager dim_file in
  dim_mgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh dim_mgr dim_db "t_fts");
  let sidecar = dim_file ^ ".ftsidx" in
  let sidecar_backup = read_file sidecar in
  Printf.printf "bench304 sidecar_bytes=%d\n%!"
    (String.length sidecar_backup);
  let hits_ids mgr db q =
    match Duck_fts.search_weighted mgr db "t_fts" q 100 [] with
    | Ok (_, hits) ->
        Ok
          (List.map
             (fun (_, row) ->
               match row with D.Text id :: _ -> id | _ -> "?")
             hits)
    | Error e -> Error e.D.message
  in
  let baseline_ids =
    match hits_ids dim_mgr dim_db phrase with
    | Ok ids -> ids
    | Error e -> failwith e
  in
  check "dimension baseline phrase hits 100"
    (List.length baseline_ids = 100);
  (* forked child roles; child verifies exact hits
     itself and exits 0 only on exact results *)
  let child_exact mgr db =
    match hits_ids mgr db phrase with
    | Ok ids -> ids = baseline_ids
    | Error _ -> false
  in
  let attempt label child delay_ms action =
    write_file sidecar sidecar_backup;
    let ready_r, ready_w = Unix.pipe () in
    let go_r, go_w = Unix.pipe () in
    let pid =
      match Unix.fork () with
      | 0 ->
          Unix.close ready_r;
          Unix.close go_w;
          let code =
            try if child ready_w go_r then 0 else 3
            with _ -> 4
          in
          exit code
      | pid -> pid
    in
    Unix.close ready_w;
    Unix.close go_r;
    let buf = Bytes.create 1 in
    ignore (Unix.read ready_r buf 0 1);
    ignore (Unix.write go_w (Bytes.of_string "G") 0 1);
    if delay_ms > 0.0 then Unix.sleepf (delay_ms /. 1000.0);
    action ();
    let _, status = Unix.waitpid [] pid in
    Unix.close ready_r;
    Unix.close go_w;
    let desc =
      match status with
      | Unix.WEXITED n -> Printf.sprintf "exit=%d" n
      | Unix.WSIGNALED s -> Printf.sprintf "signal=%d" s
      | Unix.WSTOPPED s -> Printf.sprintf "stopped=%d" s
    in
    Printf.printf "bench304 attempt %s delay_ms=%.1f -> %s\n%!"
      label delay_ms desc;
    status = Unix.WEXITED 0
  in
  let truncate_sidecar n () =
    let fd = Unix.openfile sidecar [ Unix.O_WRONLY ] 0o600 in
    Unix.ftruncate fd n;
    Unix.close fd
  in
  let handshake ready_w go_r =
    ignore (Unix.write ready_w (Bytes.of_string "R") 0 1);
    let buf = Bytes.create 1 in
    ignore (Unix.read go_r buf 0 1)
  in
  let child_eval ready_w go_r =
    let db = load_or_fail dim_file in
    let mgr = Duck_fts.create_manager dim_file in
    mgr.Duck_fts.drop_doc_rows <- true;
    must (Duck_fts.refresh mgr db "t_fts");
    let demoted = Duck_fts.demote_materialized mgr in
    handshake ready_w go_r;
    (* wide prefix evaluation touches the token
       directory and entry streams across the whole
       mapping; the phrase search after it exercises
       the discard/fallback path *)
    let wide_ok =
      match hits_ids mgr db "row*" with
      | Ok ids -> List.length ids = 100
      | Error _ -> false
    in
    demoted && wide_ok && child_exact mgr db
  in
  let child_create ready_w go_r =
    let db = load_or_fail dim_file in
    let mgr = Duck_fts.create_manager dim_file in
    mgr.Duck_fts.drop_doc_rows <- true;
    handshake ready_w go_r;
    child_exact mgr db
  in
  let child_between ready_w go_r =
    let db = load_or_fail dim_file in
    let mgr = Duck_fts.create_manager dim_file in
    mgr.Duck_fts.drop_doc_rows <- true;
    must (Duck_fts.refresh mgr db "t_fts");
    ignore (Duck_fts.demote_materialized mgr);
    let first = child_exact mgr db in
    handshake ready_w go_r;
    first && child_exact mgr db
  in
  check "eval truncate mid-search: alive, exact fallback x4"
    (List.for_all
       (fun d -> attempt "eval" child_eval d (truncate_sidecar 4096))
       [ 0.5; 1.0; 3.0; 5.0 ]);
  check "create truncate mid-create: alive, exact fallback x4"
    (List.for_all
       (fun d ->
         attempt "create" child_create d (truncate_sidecar 4096))
       [ 0.5; 2.0; 5.0; 8.0 ]);
  check "between searches truncate 4096/0: exact fallback"
    (attempt "between4096" child_between 0.0
       (truncate_sidecar 4096)
    && attempt "between0" child_between 0.0 (truncate_sidecar 0));
  check "eval truncate+restore same size: alive, exact"
    (attempt "eval-restore" child_eval 1.0 (fun () ->
         truncate_sidecar 4096 ();
         Unix.sleepf 0.002;
         write_file sidecar sidecar_backup));
  (* host SIGBUS disposition bound: packed serving
     disables itself, fallback stays exact *)
  let child_host disposition ready_w go_r =
    Sys.set_signal Sys.sigbus disposition;
    let db = load_or_fail dim_file in
    let mgr = Duck_fts.create_manager dim_file in
    mgr.Duck_fts.drop_doc_rows <- true;
    handshake ready_w go_r;
    let exact = child_exact mgr db in
    exact && not (Duck_fts.has_packed mgr)
  in
  check "host SIGBUS ignore: packed off, exact fallback"
    (attempt "host-ignore"
       (child_host Sys.Signal_ignore) 0.0 (fun () -> ()));
  check "host SIGBUS handler: packed off, exact fallback"
    (attempt "host-handler"
       (child_host (Sys.Signal_handle (fun _ -> ()))) 0.0
       (fun () -> ()));
  write_file sidecar sidecar_backup;
  (* daemon + FTS helper: same guard in the helper
     process; truncate/restore under a search loop *)
  let dm_file = Filename.concat dir "dm.duck" in
  copy_file dim_file dm_file;
  write_file (dm_file ^ ".ftsidx") sidecar_backup;
  let dm_sock = Filename.concat dir "dm.sock" in
  let dm_pid =
    spawn dm_file dm_sock [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
  in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dm_sock));
  let dm_client = connect dm_sock dm_file in
  let dm_search () =
    match
      Duck_serve.call dm_client "fts_search"
        [ "t_fts"; phrase; "100" ]
    with
    | Ok (n :: _) -> int_of_string_opt n = Some 100
    | _ -> false
  in
  let dm_first = dm_search () in
  let dm_helpers_before = helpers_of dm_file dm_pid in
  let dm_loop_ok = ref true in
  for i = 1 to 40 do
    if i = 10 then begin
      let fd =
        Unix.openfile (dm_file ^ ".ftsidx") [ Unix.O_WRONLY ] 0o600
      in
      Unix.ftruncate fd 4096;
      Unix.close fd
    end;
    if i = 25 then
      write_file (dm_file ^ ".ftsidx") sidecar_backup;
    if not (dm_search ()) then dm_loop_ok := false
  done;
  (* note: dm sidecar is dm_file's; restore it too *)
  write_file (dm_file ^ ".ftsidx") sidecar_backup;
  let dm_after = dm_search () in
  let dm_ping = Duck_serve.call dm_client "ping" [] in
  let dm_helpers_after = helpers_of dm_file dm_pid in
  Printf.printf
    "bench304 daemon first=%b loop=%b after=%b helpers %d->%d\n%!"
    dm_first !dm_loop_ok dm_after
    (List.length dm_helpers_before)
    (List.length dm_helpers_after);
  check "daemon+helper truncate under search loop: exact, alive"
    (dm_first && !dm_loop_ok && dm_after
    && (match dm_ping with Ok _ -> true | Error _ -> false));
  Duck_serve.close_client dm_client;
  kill_tree dm_file dm_pid;
  (* sqlite oracle: mmap_size + truncation dies *)
  let sq_py = Filename.concat dir "sqbus.py" in
  write_file sq_py
    "import sqlite3, os, sys\n\
     p = sys.argv[1]\n\
     con = sqlite3.connect(p)\n\
     con.execute('PRAGMA journal_mode=WAL')\n\
     con.execute('PRAGMA mmap_size=268435456')\n\
     con.execute('CREATE TABLE t(id TEXT, body TEXT)')\n\
     con.executemany('INSERT INTO t VALUES (?,?)',\n\
     [(f'k{i:08d}', 'x'*180) for i in range(20000)])\n\
     con.commit()\n\
     con.execute('PRAGMA wal_checkpoint(TRUNCATE)')\n\
     print('rows', con.execute('SELECT count(*) FROM t').fetchone())\n\
     sys.stdout.flush()\n\
     os.truncate(p, 4096)\n\
     try:\n\
     \    print('after', con.execute(\n\
     \        \"SELECT count(*) FROM t WHERE body LIKE '%x%'\"\n\
     \        ).fetchone())\n\
     except Exception as e:\n\
     \    print('error', type(e).__name__, e)\n\
     print('survived')\n";
  let sq_db = Filename.concat dir "sqbus.db" in
  let sq_code, sq_out =
    run_capture [| "python3"; sq_py; sq_db |]
  in
  Printf.printf "bench304 sqlite oracle rc=%d\n%s%!" sq_code sq_out;
  check "sqlite mmap truncate dies SIGBUS (divergence pinned)"
    (sq_code = -1 && contains sq_out "rows (20000,)"
    && not (contains sq_out "survived"));
  write_file sidecar sidecar_backup;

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
  Printf.printf "bench304 big base_bytes=%d\n%!" big_len;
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
      "bench304 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench304 big ab median load off=%.2f on=%.2f save \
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
      "bench304 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench304 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench304 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt304-%d-%d" w i;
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
    "bench304 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench304 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench304 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench304 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase304 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end
