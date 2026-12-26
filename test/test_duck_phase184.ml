(* Phase 184: ococ thin-client instruction + session_v2
   families over the daemon.  OPENCODE_DUCK_DAEMON=<socket>
   routes the instruction_entry/state/blob family (row
   level and the values/fork/advance composites, both the
   Sqlite_store bodies and the Instruction_store mirror)
   and the session_v2 body family (exists/put/get/
   metadata/list/children/create/update_columns/
   location_rows/remove cascade) through the frame
   protocol (generic row ops + daemon transactions);
   unset (or empty) keeps the embedded path.  A set-but-
   unreachable or wrong-db daemon is an explicit stderr
   error with the embedded shapes kept and NO silent
   fallback to the embedded file.  Synthetic data only. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let tmpdir () =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck184-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let wait_for pred =
  let rec go n =
    if pred () then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      go (n - 1)
    end
  in
  go 500

let start_server db sock max_clients =
  let result = ref None in
  let _thread =
    Thread.create
      (fun () ->
        result :=
          Some
            (try
               Duck_serve.serve ~db_path:db ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients ()
             with exn ->
               Error
                 (Duck_db.classified Duck_db.Other_error
                    (Printexc.to_string exn))))
      ()
  in
  ignore (wait_for (fun () -> Sys.file_exists sock));
  result

let raw_call sock op args =
  let client = Duck_serve.connect sock in
  ignore (Duck_serve.call client "hello" [ "1" ]);
  let r = Duck_serve.call client op args in
  (try ignore (Duck_serve.call client "close" [])
   with Unix.Unix_error _ -> ());
  (try Duck_serve.close_client client with Unix.Unix_error _ -> ());
  r

(* raw daemon row_list decoded to cell rows *)
let raw_rows sock table =
  match raw_call sock "row_list" [ table ] with
  | Ok (n :: ncols :: rest) -> (
      match (int_of_string_opt n, int_of_string_opt ncols) with
      | Some n, Some ncols when List.length rest = n * ncols ->
          let rec take k acc = function
            | [] -> (List.rev acc, [])
            | x :: xs ->
                if k = 0 then (List.rev acc, x :: xs)
                else take (k - 1) (x :: acc) xs
          in
          let rec rows acc fields =
            if fields = [] then List.rev acc
            else
              let row, rest = take ncols [] fields in
              rows (row :: acc) rest
          in
          rows [] rest
      | _ -> [])
  | _ -> []

let raw_has sock table col_idx value =
  List.exists
    (fun row -> List.nth_opt row col_idx = Some ("T" ^ value))
    (raw_rows sock table)

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in ic)
    (fun () -> really_input_string ic (in_channel_length ic))

let location dir =
  { Sqlite_store.project_id = "prj184"; directory = dir;
    slug = "p184"; version = "2.5.1"; workspace_id = None;
    path = None }

(* cell-field row of [columns] with (index, field) overrides *)
let raw_row columns overrides =
  List.mapi
    (fun i _ ->
      Option.value (List.assoc_opt i overrides) ~default:"N")
    columns

let () =
  let dir = tmpdir () in
  let store_path = Filename.concat dir "opencode.db" in
  let duck_path = store_path ^ ".duck" in
  let sock = Filename.concat dir "duck.sock" in
  let db =
    match Sqlite_store.open_store store_path with
    | Ok db -> db
    | Error _ -> failwith "open_store"
  in
  (* default: embedded seed *)
  (* phase192: embedded sections pin [off] explicitly;
     unset/empty is now the auto daemon default *)
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "default embedded project"
    (Sqlite_store.upsert_project db ~id:"prj184" ~worktree:dir ()
     = Ok ());
  check "default embedded create_session seed"
    (match
       Sqlite_store.create_session db ~id:"ses_seed"
         ~title:"seed title" ~location:(location dir) ()
     with
     | Ok s -> s.Session.id = "ses_seed"
     | Error _ -> false);
  check "default embedded instruction entry put"
    (Sqlite_store.instruction_entry_put db "ses_seed" "core"
       (Some (Json.String "seed-core"))
     = Ok ());
  Sqlite_store.instruction_values_save db "ses_seed"
    [ ("core", Json.String "seed-core") ];
  check "default embedded values_load"
    (Sqlite_store.instruction_values_load db "ses_seed"
     = [ ("core", Json.String "seed-core") ]);
  Instruction_store.blob_put db "hashseed" (Some "{\"a\":1}");
  check "default embedded Instruction_store blob_get"
    (Instruction_store.blob_get db "hashseed" = Some "{\"a\":1}");
  (* daemon up: both families route through it *)
  let _srv = start_server duck_path sock max_int in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock;
  check "daemon get_session_metadata sees embedded seed"
    (match Sqlite_store.get_session_metadata db "ses_seed" with
     | Ok (Some s) -> s.Session.title = Some "seed title"
     | _ -> false);
  check "daemon get_session seed"
    (match Sqlite_store.get_session db "ses_seed" with
     | Ok (Some s) -> s.Session.id = "ses_seed"
     | _ -> false);
  check "daemon exists session_v2"
    (Sqlite_store.exists db "session_v2" "ses_seed" = Ok true
    && Sqlite_store.exists db "session_v2" "ses_nope" = Ok false);
  check "daemon list_sessions sees seed"
    (match Sqlite_store.list_sessions db () with
     | Ok [ s ] -> s.Session.id = "ses_seed"
     | _ -> false);
  check "daemon create_session lands in daemon"
    (match
       Sqlite_store.create_session db ~id:"ses_a" ~title:"alpha"
         ~location:(location dir) ()
     with
     | Ok s -> s.Session.id = "ses_a"
     | Error _ -> false)
  ;
  check "daemon raw session_v2 has ses_a (routed, not embedded)"
    (raw_has sock "session_v2" 0 "ses_a");
  check "daemon create child + children"
    (match
       Sqlite_store.create_session db ~id:"ses_b"
         ~parentID:"ses_a" ~title:"beta" ~location:(location dir)
         ()
     with
     | Ok _ -> (
         match Sqlite_store.children db "ses_a" with
         | Ok [ s ] -> s.Session.id = "ses_b"
         | _ -> false)
     | Error _ -> false);
  check "daemon create with missing parent refused"
    (match
       Sqlite_store.create_session db ~id:"ses_orphan"
         ~parentID:"ses_ghost" ~location:(location dir) ()
     with
     | Error (Sqlite_store.Not_found _) -> true
     | _ -> false);
  check "daemon create existing returns recorded"
    (match
       Sqlite_store.create_session db ~id:"ses_a"
         ~location:(location dir) ()
     with
     | Ok s -> s.Session.title = Some "alpha"
     | Error _ -> false);
  check "daemon put_session update title"
    (match Sqlite_store.get_session_metadata db "ses_a" with
     | Ok (Some s) ->
         s.Session.title <- Some "alpha2";
         s.Session.time_updated <- 424242L;
         Sqlite_store.put_session db s = Ok s
         &&
         (match Sqlite_store.get_session_metadata db "ses_a" with
          | Ok (Some s2) ->
              s2.Session.title = Some "alpha2"
              && s2.Session.time_updated = 424242L
          | _ -> false)
     | _ -> false);
  check "daemon put new session without location refused"
    (match
       Sqlite_store.put_session db (Session.create "ses_new")
     with
     | Error (Sqlite_store.Invalid _) -> true
     | _ -> false);
  check "daemon put session missing project FK refused"
    (match
       Sqlite_store.create_session db ~id:"ses_fk"
         ~location:
           { (location dir) with
             Sqlite_store.project_id = "prj_ghost" }
         ()
     with
     | Error _ -> true
     | Ok _ -> false);
  check "daemon session_v2_update_columns"
    (Sqlite_store.session_v2_update_columns db "ses_b"
       [ ("title", Some "beta2") ]
     = Ok true
    && Sqlite_store.session_v2_update_columns db "ses_nope"
         [ ("title", Some "x") ]
       = Ok false
    && Sqlite_store.session_v2_update_columns db "ses_b"
         [ ("nope_col", Some "x") ]
       = Error (Sqlite_store.Invalid "unknown session_v2 column")
    &&
    match Sqlite_store.get_session_metadata db "ses_b" with
    | Ok (Some s) -> s.Session.title = Some "beta2"
    | _ -> false);
  check "daemon touch_session"
    (Sqlite_store.touch_session db "ses_b" = Ok true
    && Sqlite_store.touch_session db "ses_nope" = Ok false
    &&
    match Sqlite_store.get_session_metadata db "ses_b" with
    | Ok (Some s) -> s.Session.time_updated > 424242L
    | _ -> false);
  check "daemon session_v2_location_rows"
    (List.exists
       (fun row -> List.nth_opt row 0 = Some (Some "ses_a"))
       (Sqlite_store.session_v2_location_rows db));
  check "daemon list search + parent filters"
    (match
       Sqlite_store.list_sessions db ~search:"ALPHA" ()
     with
     | Ok [ s ] -> s.Session.id = "ses_a"
     | _ -> false);
  (* instruction family through daemon *)
  check "daemon instruction entries sees seed"
    (match Sqlite_store.instruction_entries db "ses_seed" with
     | Ok [ ("core", Json.String "seed-core") ] -> true
     | _ -> false);
  check "daemon instruction entry_put lands in daemon"
    (Sqlite_store.instruction_entry_put db "ses_a" "core"
       (Some (Json.String "a-core"))
     = Ok ()
    && raw_has sock "instruction_entry" 0 "ses_a");
  check "daemon instruction entry_put upsert keeps created"
    (let before =
       match Sqlite_store.instruction_entry_rows db "ses_a" with
       | Ok [ r ] -> r.Duck_domain.ie_created
       | _ -> -1L
     in
     Sqlite_store.instruction_entry_put db "ses_a" "core"
       (Some (Json.String "a-core2"))
     = Ok ()
     &&
     match Sqlite_store.instruction_entry_rows db "ses_a" with
     | Ok [ r ] ->
         r.Duck_domain.ie_created = before
         && r.ie_value = Some "\"a-core2\""
     | _ -> false);
  check "daemon instruction entry_put missing session FK"
    (match
       Sqlite_store.instruction_entry_put db "ses_ghost" "core"
         (Some (Json.String "x"))
     with
     | Error (Sqlite_store.Invalid msg) ->
         String.length msg > 0
     | _ -> false);
  check "daemon instruction entries_copy parent to child"
    (Sqlite_store.instruction_entries_copy_rows db
       ~parent_id:"ses_a" ~child_id:"ses_b";
     match Sqlite_store.instruction_entries db "ses_b" with
     | Ok [ ("core", Json.String "a-core2") ] -> true
     | _ -> false);
  check "daemon instruction values_save/load roundtrip"
    (Sqlite_store.instruction_values_save db "ses_a"
       [ ("core", Json.String "a-core2");
         ("extra", Json.Number "7") ];
     Sqlite_store.instruction_values_load db "ses_a"
     = [ ("core", Json.String "a-core2"); ("extra", Json.Number "7") ]
     && raw_has sock "instruction_state" 0 "ses_a");
  check "daemon instruction state advance + epoch_start"
    (Sqlite_store.instruction_advance_epoch db "ses_a" 5;
     Sqlite_store.instruction_epoch_start db "ses_a" = Some 5
     &&
     match Sqlite_store.instruction_state_get_row db "ses_a" with
     | Some r ->
         r.Duck_domain.is_through_seq = 5
         && r.is_initial = r.is_current
     | None -> false);
  check "daemon instruction_at at/after through"
    (match Sqlite_store.instruction_at db "ses_a" 9 with
     | Some at -> at.Sqlite_store.at_epoch_start = 5
     | None -> false);
  check "daemon instruction_at before epoch is None"
    (Sqlite_store.instruction_at db "ses_a" 2 = None);
  check "daemon instruction fork_seed"
    (Sqlite_store.instruction_fork_seed db ~parent_id:"ses_seed"
       ~child_id:"ses_b" ~copied_seq:(-1);
     match Sqlite_store.instruction_state_get_row db "ses_b" with
     | Some r -> r.Duck_domain.is_epoch_start = 0
     | None -> false);
  ignore
    (raw_call sock "row_put"
       [ "event_sequence"; "Tses_b"; "I9"; "N" ]);
  ignore
    (raw_call sock "row_put"
       [ "event"; "Tev_b"; "Tses_b"; "I9"; "I100"; "Ttest";
         "T{}" ]);
  check "daemon instruction advance_epoch_current reads daemon event"
    (Sqlite_store.instruction_advance_epoch_current db "ses_b" = 9
    && Sqlite_store.instruction_epoch_start db "ses_b" = Some 9);
  check "daemon Instruction_store mirror entries/state/blob"
    (Instruction_store.entries db "ses_seed" <> Ok []
    && Instruction_store.state_get db "ses_seed" <> None
    && Instruction_store.blob_get db "hashseed"
       = Some "{\"a\":1}");
  check "daemon Instruction_store blob_put lands in daemon"
    (Instruction_store.blob_put db "hasha" (Some "{\"b\":2}");
     raw_has sock "instruction_blob" 0 "hasha"
     && Instruction_store.blob_get db "hasha"
        = Some "{\"b\":2}");
  check "daemon instruction blob over-bound dropped, old kept"
    (Instruction_store.blob_put db "hasha"
       (Some (String.make (16 * 1024 * 1024 + 1) 'x'));
     Instruction_store.blob_get db "hasha" = Some "{\"b\":2}");
  check "daemon instruction entry over-bound refused"
    (match
       Sqlite_store.instruction_entry_put db "ses_a" "big"
         (Some
            (Json.String (String.make (16 * 1024 * 1024 + 1) 'x')))
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon instruction state_save missing session dropped"
    (Sqlite_store.instruction_state_save_current_row db "ses_ghost"
       "{}";
     Sqlite_store.instruction_state_get_row db "ses_ghost" = None);
  (* remove_session cascade: seed subtable rows raw in daemon *)
  let seed_raw table columns overrides =
    ignore
      (raw_call sock "row_put"
         (table :: raw_row columns overrides))
  in
  seed_raw "session_message" Duck_db.session_message_columns
    [ (0, "Tmsg_b"); (1, "Tses_b"); (2, "Tuser"); (3, "I1");
      (4, "I100"); (5, "I100"); (6, "T{}") ];
  seed_raw "session_part" Duck_db.session_part_columns
    [ (0, "Tmsg_b"); (1, "Tses_b"); (2, "I0"); (3, "Ttext");
      (5, "I100"); (6, "I100"); (7, "T{}") ];
  seed_raw "job" Duck_db.job_columns
    [ (0, "Tnotif_b"); (1, "Tjob_b"); (2, "Tses_b") ];
  seed_raw "blob_v2" Duck_db.blob_v2_columns
    [ (0, "Tblob_b"); (1, "Tses_b"); (2, "Thashb"); (3, "Ttext");
      (4, "I3"); (10, "I100"); (11, "I100") ];
  seed_raw "blob_ref_v2" Duck_db.blob_ref_v2_columns
    [ (0, "Tses_b"); (1, "Tmsg_b"); (2, "Tblob_b"); (3, "I1") ];
  seed_raw "codemode_repl_blob" Duck_db.codemode_repl_blob_columns
    [ (0, "Tcmhash"); (1, "I3"); (2, "Tfake") ];
  seed_raw "codemode_repl_blob_ref"
    Duck_db.codemode_repl_blob_ref_columns
    [ (0, "Tses_b"); (1, "Tcmhash") ];
  seed_raw "session_inbox" Duck_db.session_inbox_columns
    [ (0, "Tinbox_b"); (1, "Tses_b"); (2, "Tuser");
      (3, "T{}"); (4, "Tqueue"); (5, "I0"); (6, "I1");
      (7, "I100") ];
  check "daemon remove_session cascades tree + subtables"
    (Sqlite_store.remove_session db "ses_a" = Ok ()
    && Sqlite_store.exists db "session_v2" "ses_a" = Ok false
    && Sqlite_store.exists db "session_v2" "ses_b" = Ok false
    && not (raw_has sock "session_message" 1 "ses_b")
    && not (raw_has sock "session_part" 1 "ses_b")
    && not (raw_has sock "instruction_entry" 0 "ses_b")
    && not (raw_has sock "instruction_state" 0 "ses_b")
    && not (raw_has sock "job" 2 "ses_b")
    && not (raw_has sock "blob_ref_v2" 0 "ses_b")
    && not (raw_has sock "blob_v2" 0 "blob_b")
    && not (raw_has sock "codemode_repl_blob_ref" 0 "ses_b")
    && not (raw_has sock "codemode_repl_blob" 0 "cmhash")
    && not (raw_has sock "session_inbox" 1 "ses_b"));
  check "daemon remove keeps instruction_blob + seed session"
    (raw_has sock "instruction_blob" 0 "hashseed"
    && Sqlite_store.exists db "session_v2" "ses_seed" = Ok true);
  check "daemon remove missing is Not_found"
    (match Sqlite_store.remove_session db "ses_a" with
     | Error (Sqlite_store.Not_found _) -> true
     | _ -> false);
  (* concurrent writers *)
  let threads =
    List.init 8 (fun i ->
        Thread.create
          (fun () ->
            ignore
              (Sqlite_store.instruction_entry_put db "ses_seed"
                 (Printf.sprintf "k%d" i)
                 (Some (Json.Number (string_of_int i))));
            ignore
              (Sqlite_store.create_session db
                 ~id:(Printf.sprintf "ses_t%d" i)
                 ~location:(location dir) ()))
          ())
  in
  List.iter Thread.join threads;
  check "daemon concurrent entry_puts all land"
    (match Sqlite_store.instruction_entry_rows db "ses_seed" with
     | Ok rows -> List.length rows = 9
     | Error _ -> false);
  check "daemon concurrent create_sessions all land"
    (match Sqlite_store.list_sessions db ~limit:100 () with
     | Ok rows -> List.length rows = 9
     | Error _ -> false);
  (* unreachable daemon: explicit error, no silent fallback,
     embedded file byte-identical afterwards *)
  Kv.daemon_disconnect ();
  let before = read_file duck_path in
  Unix.putenv "OPENCODE_DUCK_DAEMON"
    (Filename.concat dir "nope.sock");
  check "unreachable get_session_metadata is Error, no fallback"
    (match Sqlite_store.get_session_metadata db "ses_seed" with
     | Error _ -> true
     | Ok _ -> false);
  check "unreachable list_sessions is Error"
    (match Sqlite_store.list_sessions db () with
     | Error _ -> true
     | Ok _ -> false);
  check "unreachable exists is false"
    (Sqlite_store.exists db "session_v2" "ses_seed" = Ok false);
  check "unreachable create_session refused"
    (match
       Sqlite_store.create_session db ~id:"ses_ghost2"
         ~location:(location dir) ()
     with
     | Error _ -> true
     | Ok _ -> false);
  check "unreachable instruction entries keeps Ok [] shape"
    (Sqlite_store.instruction_entries db "ses_seed" = Ok []);
  check "unreachable instruction entry_put refused"
    (match
       Sqlite_store.instruction_entry_put db "ses_seed" "ghost"
         (Some (Json.String "x"))
     with
     | Error _ -> true
     | Ok () -> false);
  check "unreachable instruction state/blob reads miss"
    (Sqlite_store.instruction_state_get_row db "ses_seed" = None
    && Instruction_store.blob_get db "hashseed" = None
    && Sqlite_store.instruction_values_load db "ses_seed" = []);
  check "unreachable remove_session is Not_found, nothing deleted"
    (match Sqlite_store.remove_session db "ses_seed" with
     | Error (Sqlite_store.Not_found _) -> true
     | _ -> false);
  Sqlite_store.instruction_values_save db "ses_seed"
    [ ("ghost", Json.String "x") ];
  check "unreachable writes never touched embedded file"
    (read_file duck_path = before);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after unreachable, no ghost rows"
    (Sqlite_store.exists db "session_v2" "ses_seed" = Ok true
    && Sqlite_store.exists db "session_v2" "ses_ghost2" = Ok false
    &&
    match Sqlite_store.instruction_entries db "ses_seed" with
    | Ok rows -> not (List.mem_assoc "ghost" rows)
    | Error _ -> false);
  (* wrong-db daemon refused, never written *)
  let wrong_sock = Filename.concat dir "wrong.sock" in
  let _srvw =
    start_server (Filename.concat dir "wrong.duck") wrong_sock
      max_int
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" wrong_sock;
  check "wrong-db get_session_metadata refused"
    (match Sqlite_store.get_session_metadata db "ses_seed" with
     | Error _ -> true
     | Ok _ -> false);
  ignore
    (Sqlite_store.create_session db ~id:"ses_wrong"
       ~location:(location dir) ());
  ignore
    (Sqlite_store.instruction_entry_put db "ses_seed" "wrong"
       (Some (Json.String "x")));
  check "wrong-db writes never landed"
    (not (raw_has wrong_sock "session_v2" 0 "ses_wrong")
    && not (raw_has wrong_sock "instruction_entry" 1 "wrong"));
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after wrong-db"
    (Sqlite_store.exists db "session_v2" "ses_wrong" = Ok false);
  (* restart reconnect on a second store *)
  let store2_path = Filename.concat dir "two.db" in
  let duck2_path = store2_path ^ ".duck" in
  let sock2 = Filename.concat dir "duck2.sock" in
  let db2 =
    match Sqlite_store.open_store store2_path with
    | Ok db -> db
    | Error _ -> failwith "open_store2"
  in
  ignore
    (Sqlite_store.upsert_project db2 ~id:"prj184" ~worktree:dir ());
  ignore
    (Sqlite_store.create_session db2 ~id:"ses_two_a"
       ~location:(location dir) ());
  let _srv2 = start_server duck2_path sock2 1 in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock2;
  check "second daemon create_session"
    (match
       Sqlite_store.create_session db2 ~id:"ses_two_b"
         ~location:(location dir) ()
     with
     | Ok _ -> true
     | Error _ -> false);
  Kv.daemon_disconnect ();
  check "first daemon exits after its one client"
    (wait_for (fun () -> not (Sys.file_exists sock2)));
  let _srv3 = start_server duck2_path sock2 max_int in
  check "reconnect to restarted daemon"
    (match Sqlite_store.list_sessions db2 () with
     | Ok rows -> List.length rows = 2
     | Error _ -> false);
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
