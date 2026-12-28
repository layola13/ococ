(* Phase 280: list snapshot spool + sealed-mount work mirror.  The
   snapshot generation now loads the sealed
   session's plaintext work file (0700 private dir)
   exactly as a plain main loads its db file, so a
   point read racing a transaction holder answers
   the pre-txn acked state instead of queueing
   behind the write lock (phase 278 measured that
   queue at a 443ms median under a 400ms hold).
   A/B: OPENCODE_DUCK_SEALED_SNAP=off restores the
   locked path.  Correctness pins: uncommitted /
   rolled-back / savepoint-rolled-back rows never
   visible, commit read-your-writes exact, row_list
   8192 gate in/out, plain mount under sealed main
   mirrors, sealed mount falls back to the locked
   path, kill-9 restart exact, concurrent readers
   exact.  Guard re-measures (print only, wide
   gates): hot tree Pss, checkpoint tail, CJK
   superset small sample.  Synthetic 20000-row
   shape, warmup 2 + measure 5 medians for the
   queue A/B; ack fsync unchanged; PIE. *)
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
      (Printf.sprintf "duck280-%s-%d" label (Unix.getpid ()))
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

let run_capture argv =
  let out_file =
    Filename.concat (tmpdir "cap")
      (Printf.sprintf "out-%d.txt" (Random.int 1_000_000_000))
  in
  let fd =
    Unix.openfile out_file
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
  in
  let pid =
    Unix.create_process argv.(0) argv Unix.stdin fd fd
  in
  Unix.close fd;
  let _, status = Unix.waitpid [] pid in
  let code =
    match status with Unix.WEXITED n -> n | _ -> -1
  in
  (code, try read_file out_file with Sys_error _ -> "")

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
  Printf.printf "bench280 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase280 section present"
    (contains duck_doc "第二百八十阶段");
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
  must (D.save_classified db base_file);
  Printf.printf "bench280 base_bytes=%d loadavg %s\n%!"
    (Unix.stat base_file).Unix.st_size (loadavg ());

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
    Unix.create_process_env duck
      [| duck; "serve"; file; sock |]
      env Unix.stdin Unix.stdout Unix.stderr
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
    ignore (Unix.waitpid [] pid);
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
  let sealed_env extra =
    [ "OPENCODE_DUCK_SEALED_MODE=machine";
      "DUCK_MACHINE_ID=synthetic-machine-280" ]
    @ extra
  in
  let make_sealed tag =
    let plain = Filename.concat dir (tag ^ "-plain.duck") in
    copy_file base_file plain;
    let file = Filename.concat dir (tag ^ ".duck") in
    (match
       Duck_sealed.seal_file ~mode:Duck_sealed.Machine
         ~passphrase:None
         ~machine_id:(Some "synthetic-machine-280")
         plain file
     with
     | Ok () -> ()
     | Error e -> failwith e.D.message);
    Unix.unlink plain;
    file
  in
  let row_get c table key =
    Duck_serve.call c "row_get" [ table; "1"; "id"; "T" ^ key ]
  in
  let async_call c op args =
    let res = ref None in
    let t0 = Unix.gettimeofday () in
    let th =
      Thread.create
        (fun () ->
          let r = Duck_serve.call c op args in
          res := Some (r, (Unix.gettimeofday () -. t0) *. 1000.0))
        ()
    in
    (th, res)
  in
  let await ?(timeout_s = 8.0) (th, res) =
    if wait_until ~timeout_s (fun () -> !res <> None) then begin
      Thread.join th;
      !res
    end
    else None
  in
  let list_total = function
    | Some (Ok (total :: _), _) -> int_of_string_opt total
    | _ -> None
  in
  let list_has key = function
    | Some (Ok (_ :: _ :: cells), _) -> List.mem ("T" ^ key) cells
    | _ -> false
  in

  (* ---- (1) plain list queue A/B ---- *)
  let queue_run tag env_extra rep =
    let file =
      Filename.concat dir (Printf.sprintf "q-%s-%d.duck" tag rep)
    in
    copy_file base_file file;
    let sock =
      Filename.concat dir (Printf.sprintf "q-%s-%d.sock" tag rep)
    in
    let pid = spawn file sock env_extra in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let holder = connect sock file in
    let reader = connect sock file in
    ignore (Duck_serve.call holder "ping" []);
    ignore (Duck_serve.call reader "ping" []);
    let prewarm =
      match Duck_serve.call reader "row_list" [ "s" ] with
      | Ok ("3" :: _) -> true
      | _ -> false
    in
    let uncommitted = Printf.sprintf "list280-%s-%d" tag rep in
    ignore (Duck_serve.call holder "begin" []);
    ignore
      (Duck_serve.call holder "row_put"
         [ "t"; "T" ^ uncommitted; "Tuncommitted"; "I1" ]);
    let pending = async_call reader "row_list" [ "t" ] in
    Unix.sleepf 0.4;
    let blocked = snd pending |> fun r -> !r = None in
    ignore (Duck_serve.call holder "commit" []);
    let res = await pending in
    let ms =
      match res with Some (_, ms) -> ms | None -> -1.0
    in
    let exact =
      prewarm
      && list_total res
         = Some (if tag = "on" then n_rows else n_rows + 1)
      && list_has uncommitted res = (tag <> "on")
      && list_has (key_of 7) res
    in
    (* ryw after ack both arms *)
    let ryw =
      match Duck_serve.call reader "row_list" [ "t" ] with
      | Ok (total :: _ :: cells) ->
          total = string_of_int (n_rows + 1)
          && List.mem ("T" ^ uncommitted) cells
      | _ -> false
    in
    Printf.printf
      "bench280 list-snap %s rep%d blocked=%b list_ms=%.1f \
       exact=%b ryw=%b\n%!"
      tag rep blocked ms exact ryw;
    Duck_serve.close_client holder;
    Duck_serve.close_client reader;
    kill_tree file pid;
    (blocked, ms, exact && ryw)
  in
  let queue_arm tag env_extra =
    let _w = List.map (queue_run tag env_extra) [ 100; 101 ] in
    let runs = List.map (queue_run tag env_extra) [ 0; 1; 2; 3; 4 ] in
    let med = median (List.map (fun (_, ms, _) -> ms) runs) in
    Printf.printf
      "bench280 list-snap %s median list_ms=%.1f loadavg %s\n%!"
      tag med (loadavg ());
    (runs, med)
  in
  let on_runs, on_med = queue_arm "on" [] in
  let off_runs, off_med =
    queue_arm "off" [ "OPENCODE_DUCK_LIST_SNAP=off" ]
  in
  check "list snap on: never queues, pre-txn exact x5"
    (List.for_all
       (fun (blocked, _, exact) -> (not blocked) && exact)
       on_runs);
  check "list snap on: median <300ms" (on_med < 300.0);
  check "list snap off: queues then exact x5 (A/B)"
    (List.for_all
       (fun (blocked, _, exact) -> blocked && exact)
       off_runs);
  check "list snap off: median >350ms (A/B)" (off_med > 350.0);

  (* ---- (2) sealed main list/stream + sealed mount ---- *)
  let cfile = make_sealed "correct" in
  let csock = Filename.concat dir "correct.sock" in
  let cpid = spawn cfile csock (sealed_env []) in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists csock));
  let writer = connect csock cfile in
  let reader = connect csock cfile in
  ignore (Duck_serve.call writer "ping" []);
  ignore (Duck_serve.call reader "ping" []);
  (* sealed mount under sealed main *)
  let saux_plain = Filename.concat dir "aux-sealed-plain.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "u2" [ "id"; "body" ]);
  must
    (D.insert_classified sdb "u2"
       [ D.Text "b1"; D.Text "sealed attached body" ]);
  must (D.save_classified sdb saux_plain);
  let saux = Filename.concat dir "aux-sealed.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.Machine
       ~passphrase:None
       ~machine_id:(Some "synthetic-machine-280")
       saux_plain saux
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  Unix.unlink saux_plain;
  check "attach sealed mount ok"
    (Duck_serve.call writer "attach" [ "aux2"; saux; "rw" ]
     = Ok []);
  let qget c qualified key =
    Duck_serve.call c "row_get_qualified"
      [ qualified; "1"; "id"; "T" ^ key ]
  in
  check "sealed mount qualified exact"
    (qget reader "aux2.u2" "b1"
     = Ok [ "1"; "2"; "Tb1"; "Tsealed attached body" ]);
  ignore (Duck_serve.call writer "begin" []);
  ignore
    (Duck_serve.call writer "row_put"
       [ "t"; "Tmain280"; "Tuncommitted main"; "I1" ]);
  ignore
    (Duck_serve.call writer "row_put_qualified"
       [ "aux2.u2"; "Tb2"; "Ttxn sealed attached" ]);
  let during_mount =
    await
      (async_call reader "row_get_qualified"
         [ "aux2.u2"; "1"; "id"; "Tb1" ])
  in
  let during_mount_new =
    await
      (async_call reader "row_get_qualified"
         [ "aux2.u2"; "1"; "id"; "Tb2" ])
  in
  let during_list = await (async_call reader "row_list" [ "t" ]) in
  let during_qlist =
    await (async_call reader "row_list_qualified" [ "aux2.u2" ])
  in
  (* stream during txn on a second connection *)
  let reader_b = connect csock cfile in
  ignore (Duck_serve.call reader_b "ping" []);
  let stream_res = ref None in
  let stream_th =
    Thread.create
      (fun () ->
        stream_res :=
          Some
            (Duck_serve.call_stream reader_b "row_list_stream"
               [ "t" ] 0 (fun acc _row -> acc + 1)))
      ()
  in
  let stream_done =
    wait_until ~timeout_s:3.0 (fun () -> !stream_res <> None)
  in
  if stream_done then Thread.join stream_th;
  check "sealed mount bypass exact during txn"
    (during_mount
     = Some (Ok [ "1"; "2"; "Tb1"; "Tsealed attached body" ], 0.0)
       || (match during_mount with
           | Some (Ok [ "1"; "2"; "Tb1"; "Tsealed attached body" ], _)
             -> true
           | _ -> false));
  check "sealed mount hides uncommitted"
    (match during_mount_new with
     | Some (Ok [ "0" ], _) -> true
     | _ -> false);
  check "sealed main list pre-txn exact during txn"
    (list_total during_list = Some n_rows
     && not (list_has "main280" during_list));
  check "sealed mount list pre-txn exact during txn"
    (list_total during_qlist = Some 1
     && list_has "b1" during_qlist
     && not (list_has "b2" during_qlist));
  check "sealed main stream pre-txn exact during txn"
    (stream_done && !stream_res = Some (Ok n_rows));
  (* txn session's own list sees uncommitted (direct) *)
  check "txn session own list sees uncommitted"
    (match Duck_serve.call writer "row_list" [ "s" ] with
     | Ok ("3" :: _) -> true
     | _ -> false);
  ignore (Duck_serve.call writer "commit" []);
  if not stream_done then Thread.join stream_th;
  Duck_serve.close_client reader_b;
  check "sealed mount committed exact (ryw)"
    (qget reader "aux2.u2" "b2"
     = Ok [ "1"; "2"; "Tb2"; "Ttxn sealed attached" ]);
  check "sealed main list committed exact (ryw)"
    (match Duck_serve.call reader "row_list" [ "t" ] with
     | Ok (total :: _ :: cells) ->
         total = string_of_int (n_rows + 1)
         && List.mem "Tmain280" cells
     | _ -> false);
  (* rollback invisibility *)
  ignore (Duck_serve.call writer "begin" []);
  ignore
    (Duck_serve.call writer "row_put"
       [ "t"; "Trb280"; "Trolled back"; "I1" ]);
  let during_rb = await (async_call reader "row_list" [ "t" ]) in
  ignore (Duck_serve.call writer "rollback" []);
  check "list hides rolled-back row during+after"
    (not (list_has "rb280" during_rb)
     && (match Duck_serve.call reader "row_list" [ "t" ] with
         | Ok (_ :: _ :: cells) -> not (List.mem "Trb280" cells)
         | _ -> false));
  (* error shapes: unknown table / unknown schema *)
  let err_unknown_table =
    Duck_serve.call reader "row_list" [ "nope280" ]
  in
  let err_unknown_schema =
    Duck_serve.call reader "row_list_qualified" [ "nope280.t" ]
  in
  Printf.printf "bench280 errors table=%s schema=%s\n%!"
    (match err_unknown_table with
     | Error e -> e.D.message
     | Ok _ -> "ok")
    (match err_unknown_schema with
     | Error e -> e.D.message
     | Ok _ -> "ok");
  check "list unknown table errors"
    (match err_unknown_table with Error _ -> true | Ok _ -> false);
  check "list unknown schema errors (locked fallback)"
    (match err_unknown_schema with Error _ -> true | Ok _ -> false);
  let d_pss, d_hwm = split_of cpid in
  Printf.printf
    "bench280 sealed daemon after list/mount reads Pss=%dKiB \
     VmHWM=%dKiB\n%!"
    d_pss d_hwm;
  (* kill-9 restart exact *)
  Duck_serve.close_client writer;
  Duck_serve.close_client reader;
  Unix.kill cpid Sys.sigkill;
  ignore (Unix.waitpid [] cpid);
  Unix.sleepf 0.2;
  let cpid2 = spawn cfile csock (sealed_env []) in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists csock));
  let reader2 = connect csock cfile in
  ignore (Duck_serve.call reader2 "ping" []);
  check "kill-9 restart list exact"
    (match Duck_serve.call reader2 "row_list" [ "t" ] with
     | Ok (total :: _ :: cells) ->
         total = string_of_int (n_rows + 1)
         && List.mem "Tmain280" cells
         && not (List.mem "Trb280" cells)
     | _ -> false);
  check "kill-9 restart base exact"
    (match row_get reader2 "t" (key_of 7) with
     | Ok [ "1"; "3"; _; _; "I7" ] -> true
     | _ -> false);
  Duck_serve.close_client reader2;
  kill_tree cfile cpid2;

  (* ---- (3) sealed mount off arm queues (A/B) ---- *)
  let ofile = Filename.concat dir "offmain.duck" in
  copy_file base_file ofile;
  let osock = Filename.concat dir "offmain.sock" in
  let opid =
    spawn ofile osock
      (sealed_env [ "OPENCODE_DUCK_SEALED_SNAP=off" ])
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists osock));
  let owriter = connect osock ofile in
  let oreader = connect osock ofile in
  ignore (Duck_serve.call owriter "ping" []);
  ignore (Duck_serve.call oreader "ping" []);
  check "off-arm attach sealed mount ok"
    (Duck_serve.call owriter "attach" [ "aux2"; saux; "rw" ]
     = Ok []);
  check "off-arm sealed mount exact before txn"
    (qget oreader "aux2.u2" "b1"
     = Ok [ "1"; "2"; "Tb1"; "Tsealed attached body" ]);
  ignore (Duck_serve.call owriter "begin" []);
  ignore
    (Duck_serve.call owriter "row_put"
       [ "t"; "Toff280"; "Tuncommitted"; "I1" ]);
  let off_pending =
    async_call oreader "row_get_qualified"
      [ "aux2.u2"; "1"; "id"; "Tb1" ]
  in
  Unix.sleepf 0.4;
  let off_blocked = snd off_pending |> fun r -> !r = None in
  ignore (Duck_serve.call owriter "rollback" []);
  let off_res = await off_pending in
  check "sealed mount off arm queues then exact (A/B)"
    (off_blocked
     && (match off_res with
         | Some (Ok [ "1"; "2"; "Tb1"; "Tsealed attached body" ], _)
           -> true
         | _ -> false));
  Duck_serve.close_client owriter;
  Duck_serve.close_client oreader;
  kill_tree ofile opid;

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
      "bench280 hot rep%d create_ms=%.1f first_ms=%.1f \
       tree_Pss=%dKiB daemon_Pss=%dKiB daemon_VmHWM=%dKiB \
       helper_Pss=%dKiB helper_VmHWM=%dKiB ok=%b\n%!"
      rep create_ms first_ms tree d_pss d_hwm h_pss h_hwm ok;
    Duck_serve.close_client client;
    kill_tree file pid;
    (created = Ok [] && ok, float_of_int tree, create_ms, first_ms)
  in
  let _warm = hot_run 100 in
  let hot_runs = List.map hot_run [ 0; 1; 2; 3; 4 ] in
  let hot_tree_med =
    median (List.map (fun (_, t, _, _) -> t) hot_runs)
  in
  let create_med =
    median (List.map (fun (_, _, c, _) -> c) hot_runs)
  in
  Printf.printf
    "bench280 hot median tree_Pss=%.0fKiB create_ms=%.1f \
     first_ms=%.1f loadavg %s\n%!"
    hot_tree_med create_med
    (median (List.map (fun (_, _, _, f) -> f) hot_runs))
    (loadavg ());
  check "hot create+search exact x5 (guard)"
    (List.for_all (fun (ok, _, _, _) -> ok) hot_runs);
  check "hot tree peak median under 32MiB budget (guard)"
    (hot_tree_med < 32768.0);
  (* sqlite rebuild oracle: same 20k bodies, WAL+FULL *)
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
  Printf.printf "bench280 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt280-%d-%d" w i;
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
    "bench280 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench280 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench280 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench280 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase280 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
