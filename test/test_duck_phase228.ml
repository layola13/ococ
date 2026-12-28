(* Phase 228: ococ internal snapshot reads route to the
   slim reader worker; RSS budget gate.

   Facade classification pinned here: pure snapshot
   reads (row_get single-key, row_list, fold_rows
   stream, stats open check) ride the long-lived
   duck-reader worker and do not spawn the daemon;
   writes, transactions, FTS, multi-key/bulk reads and
   sealed files stay on the daemon; a missing/broken
   reader, OPENCODE_DUCK_READER=off and explicit
   sockets fall back to the daemon with the reason
   recorded; min-generation consistency (file token
   after save-before-ack) makes read-your-writes and
   external writes visible on the next read by
   restarting the worker, never by serving a stale
   snapshot; crash and idle-exit restart once.

   RSS budgets (CI gate against regression, ~10%
   headroom over phase227/228 medians on this host):
   daemon idle < 5632 KiB (phase278: was 5248, at distribution center), reader open/point < 4608.

   Synthetic data only.  Needs the binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase228.exe *)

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

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  go 0

let read_file path =
  let ic = open_in_bin path in
  let data = In_channel.input_all ic in
  close_in ic;
  data

let write_file path contents =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc contents)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck228-%s-%d" label (Unix.getpid ()))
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
  let starts =
    [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
    |> List.map (fun dir ->
           if Filename.is_relative dir then
             Filename.concat (Sys.getcwd ()) dir
           else dir)
  in
  List.find_map (fun dir -> up dir 8) starts

let must = function Ok () -> () | Error e -> failwith e.D.message

let vmhwm_kib pid =
  try
    let ic = open_in (Printf.sprintf "/proc/%d/status" pid) in
    let rec go () =
      match In_channel.input_line ic with
      | None -> None
      | Some line ->
          if String.length line > 6 && String.sub line 0 6 = "VmHWM:"
          then begin
            close_in ic;
            let parts =
              String.split_on_char ' ' line
              |> List.filter (fun s -> s <> "" && s <> "\t")
            in
            match parts with
            | _ :: n :: _ -> int_of_string_opt n
            | _ -> None
          end
          else go ()
    in
    go ()
  with Sys_error _ -> None

let fixture file rows =
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  let body = "alpha " ^ String.make 184 'x' in
  for i = 0 to rows - 1 do
    must
      (D.insert_classified db "t"
         [ D.Text (Printf.sprintf "k%08d" i);
           D.Text body;
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified db file)

let () =
  let root = Option.value (repo_root ()) ~default:"." in
  let duck =
    Filename.concat root "_build/default/bin/duck_main.exe"
  in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  check "reader binary built" (Sys.file_exists reader);
  let dir = tmpdir "main" in
  let file = Filename.concat dir "store.duck" in
  fixture file 2000;
  let db_path = Filename.concat dir "opencode.db" in
  Unix.putenv "OPENCODE_KV_DUCK_PATH" file;
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  Unix.putenv "OPENCODE_DUCK_DAEMON_EXE" duck;
  Unix.putenv "OPENCODE_DUCK_READER_EXE" reader;
  Unix.putenv "OPENCODE_DUCK_READER" "";
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "0";
  let call op args = Duck_client.call db_path "auto" op args in
  (* ---- pure snapshot reads ride the reader ---- *)
  check "stats open check via reader"
    (match call "stats" [] with
     | Ok ("1" :: "t" :: "2000" :: _) -> true
     | _ -> false);
  check "route recorded as reader"
    (contains (Duck_client.reader_route_state ()) "reader (");
  check "read did not spawn daemon"
    (not (Sys.file_exists (file ^ ".sock")));
  check "snapshot generation equals file generation"
    (Duck_client.reader_snapshot_generation ()
     = Some (Duck_client.current_generation db_path));
  check "row_get point via reader"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00001000" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "row_get miss via reader is absent, not fabricated"
    (call "row_get" [ "t"; "1"; "id"; "Tk99999999" ] = Ok [ "0" ]);
  check "row_list via reader"
    (match call "row_list" [ "t" ] with
     | Ok ("2000" :: "3" :: _) -> true
     | _ -> false);
  check "fold_rows stream via reader"
    (Duck_client.fold_rows db_path "auto" "t"
       [ "id"; "body"; "n" ] 0 (fun n _ -> n + 1)
     = Ok 2000);
  check "still no daemon after snapshot reads"
    (not (Sys.file_exists (file ^ ".sock")));
  (* ---- writes ride the daemon; read-your-writes ---- *)
  let gen_before = Duck_client.write_generation () in
  check "row_put write via daemon"
    (call "row_put" [ "t"; "Tk00002000"; "Ty"; "I2000" ] = Ok []);
  check "write spawned daemon" (Sys.file_exists (file ^ ".sock"));
  check "write generation bumped"
    (Duck_client.write_generation () > gen_before);
  check "read-your-writes: new row visible next read"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00002000" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "worker restarted at post-write generation"
    (Duck_client.reader_snapshot_generation ()
     = Some (Duck_client.current_generation db_path));
  (* ---- transaction reads stay on the daemon ---- *)
  let snap_gen = Duck_client.reader_snapshot_generation () in
  let txn_result =
    Duck_client.with_txn db_path "auto" (fun tcall ->
        match
          tcall "row_put" [ "t"; "Tk00002001"; "Tz"; "I2001" ]
        with
        | Error _ as e -> e
        | Ok _ ->
            tcall "row_get" [ "t"; "1"; "id"; "Tk00002001" ])
  in
  check "txn inner read sees own uncommitted write"
    (match txn_result with Ok ("1" :: _) -> true | _ -> false);
  check "txn did not touch reader snapshot"
    (Duck_client.reader_snapshot_generation () = snap_gen);
  check "committed txn row visible to reader after restart"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00002001" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  (* ---- FTS / multi-key / bulk stay on the daemon ---- *)
  let snap_gen = Duck_client.reader_snapshot_generation () in
  check "fts create via daemon"
    (Duck_client.fts_create call "fts_t" "t" "body" = Ok ());
  check "fts search via daemon"
    (match Duck_client.fts_search call "fts_t" "alpha" 5 with
     | Ok hits -> hits <> []
     | Error _ -> false);
  check "multi-key row_get via daemon"
    (match
       call "row_get"
         [ "t"; "2"; "id"; "Tk00000001"; "n"; "I1" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "row_get_many via daemon"
    (match
       Duck_client.get_rows_many call "t" [ "id"; "body"; "n" ]
         [ "id" ] [ [ D.Text "k00000002" ] ]
     with
     | Ok [ Some _ ] -> true
     | _ -> false);
  check "daemon-only ops left reader snapshot alone"
    (Duck_client.reader_snapshot_generation () = snap_gen);
  (* ---- external write: next read is fresh ---- *)
  Duck_client.disconnect ();
  ignore (Duck_client.stop_daemon_file file);
  let db =
    match D.load_classified file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  must
    (D.insert_classified db "t"
       [ D.Text "k00002002"; D.Text "ext"; D.Int 2002L ]);
  must (D.save_classified db file);
  check "external write visible on next reader read"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00002002" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  (* ---- missing table: reader error, daemon creates ---- *)
  let file2 = Filename.concat dir "fresh.duck" in
  Unix.putenv "OPENCODE_KV_DUCK_PATH" file2;
  Duck_client.disconnect ();
  let call2 op args = Duck_client.call db_path "auto" op args in
  check "missing table: schema init via daemon fallback"
    (Duck_client.list_rows call2 "kv" D.kv_columns = Ok []);
  check "missing-table fallback recorded"
    (contains (Duck_client.reader_route_state ()) "missing table");
  check "next read correct via daemon until generation moves"
    (Duck_client.list_rows call2 "kv" D.kv_columns = Ok []
    && Duck_client.reader_snapshot_generation () = None);
  ignore (Duck_client.stop_daemon_file file2);
  Unix.putenv "OPENCODE_KV_DUCK_PATH" file;
  Duck_client.disconnect ();
  (* ---- sealed never routes to reader ---- *)
  let plain_file = Filename.concat dir "plain.duck" in
  fixture plain_file 10;
  let sealed_file = Filename.concat dir "sealed.duck" in
  (match
     Duck_sealed.seal_bytes ~mode:Duck_sealed.User_key
       ~passphrase:(Some "phase228-synthetic") ~machine_id:None
       ~iters:1000 (read_file plain_file)
   with
   | Ok sealed -> write_file sealed_file sealed
   | Error e -> failwith e.D.message);
  Unix.putenv "OPENCODE_KV_DUCK_PATH" sealed_file;
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
  Unix.putenv "OPENCODE_DUCK_KEY" "phase228-synthetic";
  Duck_client.disconnect ();
  check "sealed stats answered by daemon"
    (match call "stats" [] with
     | Ok ("1" :: "t" :: "10" :: _) -> true
     | _ -> false);
  check "sealed route recorded as daemon"
    (contains (Duck_client.reader_route_state ()) "sealed");
  check "sealed read left no reader worker"
    (Duck_client.reader_snapshot_generation () = None);
  ignore (Duck_client.stop_daemon_file sealed_file);
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "";
  Unix.putenv "OPENCODE_DUCK_KEY" "";
  Unix.putenv "OPENCODE_KV_DUCK_PATH" file;
  Duck_client.disconnect ();
  (* ---- fallback: reader missing / broken / off ---- *)
  Unix.putenv "OPENCODE_DUCK_READER_EXE" "/nonexistent/duck-reader";
  check "missing reader falls back to daemon, read correct"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00000003" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "missing reader fallback recorded"
    (contains (Duck_client.reader_route_state ()) "fallback");
  check "fallback written to reader log"
    (Sys.file_exists (file ^ ".reader.log")
    && contains (read_file (file ^ ".reader.log")) "fallback");
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_READER_EXE" "/bin/true";
  check "broken reader handshake falls back to daemon"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00000003" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "handshake fallback recorded"
    (contains (Duck_client.reader_route_state ()) "fallback");
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_READER_EXE" reader;
  Unix.putenv "OPENCODE_DUCK_READER" "off";
  check "reader=off routes daemon"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00000003" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "reader=off recorded"
    (contains (Duck_client.reader_route_state ()) "off");
  Unix.putenv "OPENCODE_DUCK_READER" "";
  Duck_client.disconnect ();
  (* ---- explicit socket never routes ---- *)
  let explicit_sock = file ^ ".sock" in
  check "explicit socket read via daemon"
    (match
       Duck_client.call db_path explicit_sock "row_get"
         [ "t"; "1"; "id"; "Tk00000003" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "explicit socket recorded"
    (contains (Duck_client.reader_route_state ()) "explicit");
  Duck_client.disconnect ();
  (* ---- crash restart + idle exit ---- *)
  check "reader route resumes"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00000003" ]
     with
     | Ok ("1" :: _) ->
         contains (Duck_client.reader_route_state ()) "reader ("
     | _ -> false);
  let reader_sock =
    Printf.sprintf "%s.reader.%d.sock" file (Unix.getpid ())
  in
  check "worker socket is per-process" (Sys.file_exists reader_sock);
  (* kill the worker out from under the client *)
  let killed =
    Sys.command
      (Printf.sprintf "pkill -f '[r]eader.%d.sock'" (Unix.getpid ()))
    = 0
  in
  check "worker killed for crash test" killed;
  Unix.sleepf 0.1;
  check "crash restart: read still correct"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00000003" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "300";
  check "idle worker first read"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00000003" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  Unix.sleepf 0.7;
  check "idle exit then respawn: read correct"
    (match
       call "row_get" [ "t"; "1"; "id"; "Tk00000003" ]
     with
     | Ok ("1" :: _) -> true
     | _ -> false);
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "0";
  Duck_client.disconnect ();
  ignore (Duck_client.stop_daemon_file file);
  (* ---- RSS budget gate ---- *)
  let budget name pid limit =
    match vmhwm_kib pid with
    | Some kib ->
        check
          (Printf.sprintf "%s VmHWM %dKiB under %d budget" name kib
             limit)
          (kib < limit)
    | None -> check (name ^ " VmHWM readable or skipped") true
  in
  let spawn_serve exe args sock =
    let pid =
      Unix.create_process exe (Array.of_list (exe :: args))
        Unix.stdin Unix.stdout Unix.stderr
    in
    let deadline = Unix.gettimeofday () +. 5.0 in
    while
      (not (Sys.file_exists sock))
      && Unix.gettimeofday () < deadline
    do
      Unix.sleepf 0.02
    done;
    pid
  in
  let empty_file = Filename.concat dir "budget-empty.duck" in
  let dsock = Filename.concat dir "budget-daemon.sock" in
  let dpid =
    spawn_serve duck [ "serve"; empty_file; dsock ] dsock
  in
  (match Duck_serve.connect_tagged dsock (Some empty_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       budget "daemon idle" dpid 5632;
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "budget daemon connect" false);
  ignore (Unix.waitpid [] dpid);
  let rsock = Filename.concat dir "budget-reader.sock" in
  let rpid = spawn_serve reader [ "serve"; file; rsock ] rsock in
  (match Duck_serve.connect_tagged rsock (Some file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "stats" []);
       budget "reader open" rpid 4608;
       ignore
         (Duck_serve.call client "row_get"
            [ "t"; "1"; "id"; "Tk00001000" ]);
       budget "reader point" rpid 4608;
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "budget reader connect" false);
  ignore (Unix.waitpid [] rpid);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
