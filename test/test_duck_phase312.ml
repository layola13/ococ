(* Phase 312: memory pressure / OOM (lion maintenance
   ordering).
   Probe holes: an [Out_of_memory] escaping a daemon
   dispatch killed the handler thread uncaught -- the
   client saw a dropped connection, possibly after a
   partial reply frame, with no classified error; a
   failed resync reload could leave unacked mutations
   for the next commit to persist; CLI vacuum /
   checkpoint / dump under a memory limit died with a
   [Fatal error] traceback (rc=2); the reader process
   died on a large list; deep FTS query parentheses
   recursed without a depth cap.  Now allocation
   failure at the daemon / helper / reader / client /
   CLI / embedded load-save boundaries is a classified
   [out-of-memory] error (sqlite [SQLITE_NOMEM]
   shape), the daemon resyncs to the acked state or
   poisons itself until a resync succeeds, acked
   writes survive SIGKILL/respawn, and FTS query
   nesting is capped.  Guard re-measures: hot tree
   Pss, fts_create vs sqlite rebuild, checkpoint
   tail, CJK superset, big base load hash.  Synthetic
   data only; ack fsync unchanged; PIE.  Needs
   binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe test/test_duck_phase312.exe *)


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
      (Printf.sprintf "duck312-%s-%d" label (Unix.getpid ()))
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
  let _main_exe = Filename.concat root "_build/default/bin/main.exe" in
  let dir = tmpdir "bench" in
  Printf.printf "bench312 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase311 section present"
    (contains duck_doc "第三百一十一阶段");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && data.[0] = '\x7f' && data.[1] = 'E'
    && Char.code data.[16] + (Char.code data.[17] lsl 8) = 3
  in
  check "duck binary is PIE (ET_DYN)" (elf_is_pie duck);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";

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
  Printf.printf "bench312 base_bytes=%d loadavg %s\n%!" base_len
    (loadavg ());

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
  let load_or_fail file =
    match D.load_classified file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  let small_db name =
    let file = Filename.concat dir (name ^ ".duck") in
    let db = D.open_db () in
    (match D.kv_init db with
     | Ok () -> () | Error e -> failwith e);
    must (D.create_table_classified db "t" [ "id"; "body" ]);
    for i = 0 to 49 do
      must
        (D.insert_classified db "t"
           [ D.Text (Printf.sprintf "k%d" i);
             D.Text (Printf.sprintf "body%d" i) ])
    done;
    must (D.save_classified db file);
    file
  in
  let integrity_ok file =
    let code, out =
      run_capture [| duck; "integrity-check"; file |]
    in
    code = 0 && contains out "ok"
  in
  (* ---- memory pressure / OOM ---- *)
  let alive pid =
    match Unix.waitpid [ Unix.WNOHANG ] pid with
    | 0, _ -> true
    | _ -> false
    | exception Unix.Unix_error _ -> false
  in
  check "out-of-memory kind roundtrip"
    (D.error_kind_to_string D.Out_of_memory_error
     = "out-of-memory"
    && Duck_serve.kind_of_string "out-of-memory"
       = D.Out_of_memory_error);
  let spawn_limited file sock limit_kb =
    Unix.create_process "sh"
      [| "sh"; "-c";
         Printf.sprintf "ulimit -v %d; exec %s serve %s %s"
           limit_kb duck file sock |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  let is_oom = function
    | Error e -> e.D.kind = D.Out_of_memory_error
    | Ok _ -> false
  in
  let show_result = function
    | Ok fields ->
        "Ok[" ^ String.concat "," (List.map (fun f ->
          if String.length f > 40 then String.sub f 0 40 else f)
          fields) ^ "]"
    | Error e ->
        "Error:" ^ D.error_kind_to_string e.D.kind ^ ":"
        ^ e.D.message
  in
  let row_present client key =
    match
      Duck_serve.call client "row_get"
        [ "t"; "1"; "id"; "T" ^ key ]
    with
    | Ok ("1" :: _) -> true
    | _ -> false
  in
  (* synthetic db: 500 rows x 2KiB + an acked marker *)
  let oom_file = Filename.concat dir "oom.duck" in
  let oom_db = D.open_db () in
  must (D.create_table_classified oom_db "t" [ "id"; "body" ]);
  for i = 0 to 499 do
    must
      (D.insert_classified oom_db "t"
         [ D.Text (Printf.sprintf "k%05d" i);
           D.Text (String.make 2000 'x') ])
  done;
  must
    (D.insert_classified oom_db "t"
       [ D.Text "acked-before"; D.Text "yes" ]);
  must (D.save_classified oom_db oom_file);
  (* big write under RLIMIT_AS 40MiB: classified
     out-of-memory, daemon alive, acked state intact,
     small write after lands, big row absent *)
  let oom_sock = Filename.concat dir "oom.sock" in
  let oom_pid = spawn_limited oom_file oom_sock 40960 in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists oom_sock));
  let oc1 = connect oom_sock oom_file in
  check "oom daemon ping under limit"
    (Duck_serve.call oc1 "ping" [] = Ok [ "pong" ]);
  let big_put =
    Duck_serve.call oc1 "row_put"
      [ "t"; "Tbig-oom"; "T" ^ String.make (8 * 1024 * 1024) 'y' ]
  in
  Printf.printf "bench312 big_put %s\n%!" (show_result big_put);
  check "big write under limit: classified out-of-memory"
    (is_oom big_put);
  Duck_serve.close_client oc1;
  check "oom daemon survives" (alive oom_pid);
  let oc2 = connect oom_sock oom_file in
  check "oom daemon serves after: ping + acked row present"
    (Duck_serve.call oc2 "ping" [] = Ok [ "pong" ]
    && row_present oc2 "acked-before");
  check "oom big row absent (not silently committed)"
    (not (row_present oc2 "big-oom"));
  check "small write after oom lands"
    (Duck_serve.call oc2 "row_put" [ "t"; "Tafter-oom"; "Tx" ]
     = Ok []
    && row_present oc2 "after-oom");
  Duck_serve.close_client oc2;
  check "oom integrity holds" (integrity_ok oom_file);
  kill_tree oom_file oom_pid;
  (* batch under limit: classified, no partial batch *)
  let batch_sock = Filename.concat dir "oom-batch.sock" in
  let batch_pid = spawn_limited oom_file batch_sock 40960 in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists batch_sock));
  let bc = connect batch_sock oom_file in
  let batch_args =
    "20"
    :: List.concat
         (List.init 20 (fun i ->
              [ "row_put"; "3"; "t";
                Printf.sprintf "Tbatch-oom-%d" i;
                "T" ^ String.make (1024 * 1024) 'b' ]))
  in
  let batch_result = Duck_serve.call bc "batch" batch_args in
  Printf.printf "bench312 batch %s\n%!" (show_result batch_result);
  check "batch under limit: classified out-of-memory"
    (is_oom batch_result);
  Duck_serve.close_client bc;
  check "batch oom daemon survives" (alive batch_pid);
  let bc2 = connect batch_sock oom_file in
  check "batch oom: no partial batch, small write lands"
    ((not (row_present bc2 "batch-oom-0"))
    && (not (row_present bc2 "batch-oom-19"))
    && Duck_serve.call bc2 "row_put" [ "t"; "Tbatch-after"; "Tx" ]
       = Ok []);
  Duck_serve.close_client bc2;
  kill_tree oom_file batch_pid;
  (* transaction under limit: big write classified,
     transaction rolled back, lock released *)
  let txn_sock = Filename.concat dir "oom-txn.sock" in
  let txn_pid = spawn_limited oom_file txn_sock 40960 in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists txn_sock));
  let tc = connect txn_sock oom_file in
  ignore (Duck_serve.call tc "begin" []);
  let txn_put =
    Duck_serve.call tc "row_put"
      [ "t"; "Ttxn-oom"; "T" ^ String.make (8 * 1024 * 1024) 'q' ]
  in
  Printf.printf "bench312 txn_put %s\n%!" (show_result txn_put);
  check "txn big write: classified out-of-memory" (is_oom txn_put);
  Duck_serve.close_client tc;
  let tc2 = connect txn_sock oom_file in
  check "txn oom: lock released, row absent, write lands"
    ((not (row_present tc2 "txn-oom"))
    && Duck_serve.call tc2 "row_put" [ "t"; "Ttxn-after"; "Tx" ]
       = Ok []);
  Duck_serve.close_client tc2;
  check "txn oom integrity holds" (integrity_ok oom_file);
  kill_tree oom_file txn_pid;
  (* concurrent big writes under limit: every writer
     gets ok / classified oom / dropped connection
     (thread-stack virtual memory bound), none hangs,
     daemon survives and serves after *)
  let conc_sock = Filename.concat dir "oom-conc.sock" in
  let conc_pid = spawn_limited oom_file conc_sock 49152 in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists conc_sock));
  let conc_result_file w =
    Filename.concat dir (Printf.sprintf "oom-conc-%d.txt" w)
  in
  let conc_pids =
    List.init 4 (fun w ->
        match Unix.fork () with
        | 0 ->
            let outcome =
              match
                Duck_serve.connect_tagged conc_sock
                  (Some oom_file)
              with
              | Duck_serve.Connected c ->
                  let r =
                    Duck_serve.call c "row_put"
                      [ "t";
                        Printf.sprintf "Tconc-oom-%d" w;
                        "T" ^ String.make (2 * 1024 * 1024) 'z' ]
                  in
                  Duck_serve.close_client c;
                  (match r with
                   | Ok _ -> "ok"
                   | Error e -> D.error_kind_to_string e.D.kind)
              | _ -> "connect-failed"
            in
            write_file (conc_result_file w) outcome;
            exit 0
        | p -> p)
  in
  let conc_done =
    wait_until ~timeout_s:20.0 (fun () ->
        List.for_all
          (fun p ->
            match Unix.waitpid [ Unix.WNOHANG ] p with
            | 0, _ -> false
            | _ -> true
            | exception Unix.Unix_error _ -> true)
          conc_pids)
  in
  List.iter
    (fun p ->
      try Unix.kill p Sys.sigkill with Unix.Unix_error _ -> ())
    conc_pids;
  let conc_outcomes =
    List.init 4 (fun w ->
        try String.trim (read_file (conc_result_file w))
        with Sys_error _ -> "missing")
  in
  Printf.printf "bench312 conc outcomes=%s\n%!"
    (String.concat "," conc_outcomes);
  check "concurrent oom writers: none hangs, classified/dropped"
    (conc_done
    && List.for_all
         (fun o ->
           o = "ok" || o = "out-of-memory" || o = "io"
           || o = "other" || o = "connect-failed")
         conc_outcomes);
  check "conc oom daemon survives" (alive conc_pid);
  let cc = connect conc_sock oom_file in
  check "conc oom: small write after lands"
    (Duck_serve.call cc "row_put" [ "t"; "Tconc-after"; "Tx" ]
     = Ok []);
  Duck_serve.close_client cc;
  check "conc oom integrity holds" (integrity_ok oom_file);
  kill_tree oom_file conc_pid;
  (* FTS create under limit (helper inherits): ok or
     classified oom with registry rolled back; daemon
     serves after either way *)
  let fts_sock = Filename.concat dir "oom-fts.sock" in
  let fts_pid = spawn_limited oom_file fts_sock 40960 in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists fts_sock));
  let fc = connect fts_sock oom_file in
  let fts_result =
    Duck_serve.call fc "fts_create"
      [ "t_fts_oom"; "t"; "body"; "unicode61" ]
  in
  Printf.printf "bench312 fts_create %s\n%!"
    (show_result fts_result);
  check "fts_create under limit: ok or classified oom"
    (fts_result = Ok [] || is_oom fts_result);
  check "fts oom daemon serves after"
    (Duck_serve.call fc "ping" [] = Ok [ "pong" ]);
  (match fts_result with
   | Error _ ->
       check "fts_create oom: registry rolled back"
         (match
            Duck_serve.call fc "fts_search"
              [ "t_fts_oom"; "xxxx"; "10" ]
          with
          | Error _ -> true
          | Ok _ -> false)
   | Ok _ ->
       check "fts_create ok: search answers"
         (match
            Duck_serve.call fc "fts_search"
              [ "t_fts_oom"; "xxxx"; "10" ]
          with
          | Ok _ -> true
          | Error _ -> false));
  Duck_serve.close_client fc;
  check "fts oom integrity holds" (integrity_ok oom_file);
  kill_tree oom_file fts_pid;
  (* deep FTS query nesting: classified syntax error,
     not stack overflow / dead daemon *)
  let deep_sock = Filename.concat dir "oom-deep.sock" in
  let deep_pid = spawn oom_file deep_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists deep_sock));
  let dc = connect deep_sock oom_file in
  ignore
    (Duck_serve.call dc "fts_create"
       [ "t_fts_deep"; "t"; "body"; "unicode61" ]);
  let deep_query =
    String.make 5000 '(' ^ "xxxx" ^ String.make 5000 ')'
  in
  let deep_result =
    Duck_serve.call dc "fts_search"
      [ "t_fts_deep"; deep_query; "10" ]
  in
  Printf.printf "bench312 deep_query %s\n%!"
    (show_result deep_result);
  check "deep fts query: classified error, daemon alive"
    ((match deep_result with Error _ -> true | Ok _ -> false)
    && Duck_serve.call dc "ping" [] = Ok [ "pong" ]);
  Duck_serve.close_client dc;
  kill_tree oom_file deep_pid;
  (* CLI under limit: classified Error exit 1, never a
     Fatal error traceback; file stays loadable *)
  let bigcell_file = Filename.concat dir "bigcell.duck" in
  let bigcell_db = D.open_db () in
  must (D.create_table_classified bigcell_db "t" [ "id"; "body" ]);
  for i = 0 to 31 do
    must
      (D.insert_classified bigcell_db "t"
         [ D.Text (Printf.sprintf "k%d" i);
           D.Text (String.make (1024 * 1024) 'y') ])
  done;
  must (D.save_classified bigcell_db bigcell_file);
  (* journal tail so checkpoint/vacuum must fold *)
  must
    (D.insert_classified bigcell_db "t"
       [ D.Text "tail"; D.Text (String.make (1024 * 1024) 't') ]);
  must (D.save_classified bigcell_db bigcell_file);
  let cli_limited cmd file limit_kb =
    run_capture
      [| "sh"; "-c";
         Printf.sprintf "ulimit -v %d; exec %s %s %s" limit_kb
           duck cmd file |]
  in
  (* dump materializes the whole db: classified oom.
     vacuum/checkpoint stream the snapshot rewrite and
     succeed on a 34MiB file under a 16MiB limit --
     pinned as the streaming bound, not forced to
     fail. *)
  List.iter
    (fun (cmd, limit_kb, expect_oom) ->
      let copy =
        Filename.concat dir
          (Printf.sprintf "cli-%s.duck" cmd)
      in
      copy_file bigcell_file copy;
      let code, out = cli_limited cmd copy limit_kb in
      Printf.printf "bench312 cli %s limit=%d rc=%d out=%s\n%!"
        cmd limit_kb code
        (String.sub out 0 (min 120 (String.length out)));
      check
        (Printf.sprintf "cli %s under limit" cmd)
        (if expect_oom then
           code = 1 && contains out "out of memory"
           && not (contains out "Fatal error")
         else code = 0);
      check
        (Printf.sprintf "cli %s: file still loadable" cmd)
        (integrity_ok copy))
    [ ("dump", 32768, true); ("vacuum", 16384, false);
      ("checkpoint", 16384, false) ];
  (* reader under limit: classified oom frame, reader
     stays up and answers ping on the same connection *)
  let reader_exe =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  let reader_sock = Filename.concat dir "oom-reader.sock" in
  let reader_pid =
    Unix.create_process "sh"
      [| "sh"; "-c";
         Printf.sprintf
           "ulimit -v 32768; exec %s serve %s %s" reader_exe
           bigcell_file reader_sock |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists reader_sock));
  let rc1 = connect reader_sock bigcell_file in
  let reader_list = Duck_serve.call rc1 "row_list" [ "t" ] in
  Printf.printf "bench312 reader_list %s\n%!"
    (show_result reader_list);
  check "reader big list under limit: classified oom"
    (is_oom reader_list);
  check "reader survives oom, ping on same connection"
    (alive reader_pid
    && Duck_serve.call rc1 "ping" [] = Ok [ "pong" ]);
  Duck_serve.close_client rc1;
  kill_tree bigcell_file reader_pid;
  (* SIGKILL (OOM-killer shape): acked write survives
     respawn, integrity holds *)
  let kill_sock = Filename.concat dir "oom-kill.sock" in
  let kill_pid = spawn oom_file kill_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists kill_sock));
  let kc = connect kill_sock oom_file in
  check "sigkill: write acked before kill"
    (Duck_serve.call kc "row_put"
       [ "t"; "Tsigkill-acked"; "Tyes" ]
     = Ok []);
  Duck_serve.close_client kc;
  Unix.kill kill_pid Sys.sigkill;
  ignore (Unix.waitpid [] kill_pid);
  Unix.sleepf 0.2;
  let kill_sock2 = Filename.concat dir "oom-kill2.sock" in
  let kill_pid2 = spawn oom_file kill_sock2 [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists kill_sock2));
  let kc2 = connect kill_sock2 oom_file in
  check "sigkill: acked write present after respawn"
    (row_present kc2 "sigkill-acked");
  Duck_serve.close_client kc2;
  check "sigkill integrity holds" (integrity_ok oom_file);
  kill_tree oom_file kill_pid2;
  (* auto daemon killed: next client call respawns,
     acked writes present *)
  let auto_file = small_db "oom-auto" in
  let auto_db_path = Filename.concat dir "oom-auto.db" in
  Unix.putenv "OPENCODE_KV_DUCK_PATH" auto_file;
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  Unix.putenv "OPENCODE_DUCK_DAEMON_EXE" duck;
  Unix.putenv "OPENCODE_DUCK_READER_EXE" reader_exe;
  Unix.putenv "OPENCODE_DUCK_READER" "";
  Duck_client.disconnect ();
  let auto_call op args =
    Duck_client.call auto_db_path "auto" op args
  in
  check "auto write before kill"
    (auto_call "row_put" [ "t"; "Tauto-acked"; "Tx" ] = Ok []);
  let auto_daemons =
    pids_matching auto_file
    |> List.filter (fun hp ->
           match Duck_client.reader_worker_pid () with
           | Some rp -> hp <> rp
           | None -> true)
  in
  Printf.printf "bench312 auto daemons=%s\n%!"
    (String.concat "," (List.map string_of_int auto_daemons));
  List.iter
    (fun hp ->
      try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
    auto_daemons;
  Unix.sleepf 0.3;
  check "auto respawn after sigkill: write lands"
    (auto_call "row_put" [ "t"; "Tauto-after"; "Ty" ] = Ok []);
  check "auto respawn: acked write still present"
    (match auto_call "row_get" [ "t"; "1"; "id"; "Tauto-acked" ] with
     | Ok ("1" :: _) -> true
     | _ -> false);
  ignore (Duck_client.stop_daemon_file auto_file);
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";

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
  Printf.printf "bench312 big base_bytes=%d\n%!" big_len;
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
      "bench312 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench312 big ab median load off=%.2f on=%.2f save \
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
      "bench312 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench312 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench312 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt312-%d-%d" w i;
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
    "bench312 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench312 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench312 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench312 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase312 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end

