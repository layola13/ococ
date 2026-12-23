(* Standalone test for session_part duck wiring (phase 17).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/duck_db.ml \
       .tmp-build/sqlite_store.ml lib/duck_backend.ml lib/kv.ml \
       lib/session_part_store.ml \
       test/test_duck_session_part.ml \
       -o .tmp-build/test_duck_session_part
   Run: .tmp-build/test_duck_session_part

   Covers: explicit sqlite and duck dual paths for insert
   (duplicate PK errors)/put-replace/get/list_message ordinal
   order/list_session/list/delete/delete_message/
   delete_session/replace_message, duck over-bound data
   (put/insert/replace_message) erroring and keeping old
   rows, shared-file kv coexistence, persistence across
   processes, --db sqlite forcing.  The sqlite_store message
   dispatch (append/update/save split, decode merge,
   delete/remove cleanup) cannot compile standalone (full
   library pins OCaml 4.14); it is covered here at the
   Session_part_store/Duck_db layer it calls, plus diff
   review and the duck search test's part-row text check. *)

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let tmpdir =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      ("duck_part_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let part mid sid ordinal type_ call_id data =
  { Duck_db.sp_message_id = mid; sp_session_id = sid;
    sp_ordinal = ordinal; sp_type = type_; sp_call_id = call_id;
    sp_created = 1000L; sp_updated = 1000L; sp_data = data }

let ordinals rows = List.map (fun r -> r.Duck_db.sp_ordinal) rows

let exercise label db =
  (* insert out of ordinal order; list_message sorts *)
  check (label ^ " insert tool part")
    (Session_part_store.insert db
       (part "msg1" "ses1" 1 "tool" (Some "call1")
          "{\"type\":\"tool\",\"name\":\"read\"}")
     = Ok ());
  check (label ^ " insert text part")
    (Session_part_store.insert db
       (part "msg1" "ses1" 0 "text" None
          "{\"type\":\"text\",\"text\":\"hello\"}")
     = Ok ());
  check (label ^ " insert duplicate PK errors")
    (match
       Session_part_store.insert db
         (part "msg1" "ses1" 0 "text" None "{}")
     with
     | Error _ -> true
     | Ok () -> false);
  check (label ^ " duplicate keeps old data")
    (match Session_part_store.get db "msg1" 0 with
     | Some r ->
         r.sp_data = "{\"type\":\"text\",\"text\":\"hello\"}"
         && r.sp_call_id = None && r.sp_type = "text"
     | None -> false);
  check (label ^ " get tool call_id")
    (match Session_part_store.get db "msg1" 1 with
     | Some r -> r.sp_call_id = Some "call1" && r.sp_type = "tool"
     | None -> false);
  check (label ^ " get miss")
    (Session_part_store.get db "msg1" 9 = None);
  check (label ^ " list_message ordinal order")
    (ordinals (Session_part_store.list_message db "msg1") = [ 0; 1 ]);
  ignore
    (Session_part_store.insert db
       (part "msg2" "ses1" 0 "text" None "{\"type\":\"text\"}"));
  ignore
    (Session_part_store.insert db
       (part "msg9" "ses2" 0 "text" None "{\"type\":\"text\"}"));
  check (label ^ " list_session message/ordinal order")
    (List.map
       (fun r -> (r.Duck_db.sp_message_id, r.sp_ordinal))
       (Session_part_store.list_session db "ses1")
     = [ ("msg1", 0); ("msg1", 1); ("msg2", 0) ]);
  check (label ^ " list all order")
    (List.map
       (fun r -> r.Duck_db.sp_message_id)
       (Session_part_store.list db)
     = [ "msg1"; "msg1"; "msg2"; "msg9" ]);
  (* put replaces by PK, clearing call_id *)
  check (label ^ " put replace")
    (Session_part_store.put db
       { (part "msg1" "ses1" 1 "text" None
            "{\"type\":\"text\",\"text\":\"swapped\"}")
         with
         sp_updated = 2000L }
     = Ok ());
  check (label ^ " put replaced row")
    (match Session_part_store.get db "msg1" 1 with
     | Some r ->
         r.sp_type = "text" && r.sp_call_id = None
         && r.sp_updated = 2000L
     | None -> false);
  (* replace_message swaps the whole part set *)
  check (label ^ " replace_message")
    (Session_part_store.replace_message db ~message_id:"msg1"
       [
         part "msg1" "ses1" 0 "reasoning" None
           "{\"type\":\"reasoning\"}";
         part "msg1" "ses1" 1 "text" None
           "{\"type\":\"text\",\"text\":\"final\"}";
         part "msg1" "ses1" 2 "tool" (Some "call2")
           "{\"type\":\"tool\"}";
       ]
     = Ok ());
  check (label ^ " replace_message rows")
    (List.map
       (fun r -> r.Duck_db.sp_type)
       (Session_part_store.list_message db "msg1")
     = [ "reasoning"; "text"; "tool" ]);
  check (label ^ " delete single")
    (Session_part_store.delete db "msg1" 2 = Ok true
    && Session_part_store.delete db "msg1" 2 = Ok false
    && ordinals (Session_part_store.list_message db "msg1")
       = [ 0; 1 ]);
  check (label ^ " delete_message count")
    (Session_part_store.delete_message db "msg2" = Ok 1
    && Session_part_store.list_message db "msg2" = []);
  check (label ^ " delete_session count")
    (Session_part_store.delete_session db "ses2" = Ok 1
    && Session_part_store.list_session db "ses2" = []);
  (* leave rows for cross-process verify *)
  ignore
    (Session_part_store.insert db
       (part "msgKeep" "sesKeep" 0 "text" None
          "{\"type\":\"text\",\"text\":\"keep\"}"));
  ignore
    (Session_part_store.insert db
       (part "msgKeep" "sesKeep" 1 "tool" (Some "callK")
          "{\"type\":\"tool\"}"))

(* phase 20 FK parent checks: seed parent rows the child
   writes reference, as real callers ensure them first *)
let seed_parents db ?(projects = []) ?(sessions = [])
    ?(messages = []) ?(aggregates = []) ?(accounts = []) () =
  Duck_backend.with_duck "seed" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      let duck = state.Duck_backend.duck in
      List.iter
        (fun (id, worktree) ->
          ignore
            (Duck_db.project_ensure duck ~id ~worktree ~now_ms:1L))
        projects;
      (* phase 24: seeded sessions reference proj1; ensure the
         project parent row exists *)
      if sessions <> [] then
        ignore
          (Duck_db.project_ensure duck ~id:"proj1" ~worktree:"/work"
             ~now_ms:1L);
      List.iter
        (fun id ->
          ignore
            (Duck_db.session_v2_upsert duck
               (List.mapi
                  (fun i _ ->
                    match i with
                    | 0 -> Duck_db.Text id
                    | 1 -> Duck_db.Text "proj1"
                    | 6 -> Duck_db.Text "s"
                    | 7 -> Duck_db.Text "/work"
                    | 10 -> Duck_db.Text "2.5.1"
                    | 17 -> Duck_db.Text "0"
                    | 27 -> Duck_db.Int 1L
                    | 28 -> Duck_db.Int 1L
                    | 36 -> Duck_db.Int 0L
                    | _ -> Duck_db.Null)
                  Duck_db.session_v2_columns)))
        sessions;
      List.iter
        (fun (id, session_id) ->
          ignore
            (Duck_db.session_message_append duck ~id ~session_id
               ~type_:"user" ~created:1L ~data:"{\"text\":\"seed\"}"))
        messages;
      List.iter
        (fun id ->
          ignore (Duck_db.event_sequence_put duck id 0 None))
        aggregates;
      List.iter
        (fun id ->
          ignore
            (Duck_db.account_insert duck
               { Duck_db.ac_id = id;
                 ac_email = "a@example.invalid";
                 ac_url = "https://example.invalid";
                 ac_access_token = "synthetic";
                 ac_refresh_token = "synthetic";
                 ac_token_expiry = None; ac_created = 1L;
                 ac_updated = 1L }))
        accounts;
      Duck_backend.persist "seed" state)

let verify_mode db_path =
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let db = Sqlite_store.make db_path in
  if
    ordinals (Session_part_store.list_message db "msgKeep") = [ 0; 1 ]
    && (match Session_part_store.get db "msgKeep" 1 with
        | Some r -> r.sp_call_id = Some "callK"
        | None -> false)
    && Kv.get db "shared" <> None
  then begin
    print_endline "verify-ok";
    0
  end
  else begin
    print_endline "verify-mismatch";
    3
  end

let () =
  match Array.to_list Sys.argv with
  | [ _; "verify"; db_path ] -> exit (verify_mode db_path)
  | _ ->
      let path = Filename.concat tmpdir "opencode.db" in
      Duck_backend.set_backend (Some Duck_backend.Sqlite);
      let db = Sqlite_store.make path in
      exercise "sqlite" db;
      check "sqlite no duck file"
        (not (Sys.file_exists (path ^ ".duck")));
      let duck_path = Filename.concat tmpdir "duck.db" in
      Duck_backend.set_backend (Some Duck_backend.Duck);
      let db2 = Sqlite_store.make duck_path in
      ignore (Kv.set db2 "shared" (Json.String "v"));
      seed_parents db2 ~sessions:[ "ses1"; "ses2"; "sesKeep" ]
        ~messages:[ ("msg1", "ses1"); ("msg2", "ses1");
                    ("msg9", "ses2"); ("msgKeep", "sesKeep");
                    ("msgBig", "sesKeep") ] ();
      exercise "duck" db2;
      (* over-bound: 16MiB cell bound (phase 35), old rows kept *)
      let big = String.make (Duck_db.max_cell_bytes + 1) 'x' in
      check "duck put over-bound errors"
        (match
           Session_part_store.put db2
             (part "msgKeep" "sesKeep" 0 "text" None big)
         with
         | Error _ -> true
         | Ok () -> false);
      check "duck put over-bound keeps old"
        (match Session_part_store.get db2 "msgKeep" 0 with
         | Some r ->
             r.sp_data = "{\"type\":\"text\",\"text\":\"keep\"}"
         | None -> false);
      check "duck insert over-bound errors"
        (match
           Session_part_store.insert db2
             (part "msgBig" "sesKeep" 0 "text" None big)
         with
         | Error _ -> true
         | Ok () -> false);
      check "duck insert over-bound absent"
        (Session_part_store.get db2 "msgBig" 0 = None);
      check "duck replace_message over-bound errors"
        (match
           Session_part_store.replace_message db2
             ~message_id:"msgKeep"
             [ part "msgKeep" "sesKeep" 0 "text" None big ]
         with
         | Error _ -> true
         | Ok () -> false);
      check "duck replace_message over-bound keeps old rows"
        (ordinals (Session_part_store.list_message db2 "msgKeep")
         = [ 0; 1 ]);
      check "duck file exists" (Sys.file_exists (duck_path ^ ".duck"));
      check "duck kv coexists" (Kv.get db2 "shared" <> None);
      check "duck parts survive kv write"
        (Session_part_store.list_message db2 "msgKeep" <> []);
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote duck_path)
      in
      check "duck cross-process reopen" (Sys.command cmd = 0);
      Duck_backend.set_backend (Some Duck_backend.Sqlite);
      let db3 = Sqlite_store.make duck_path in
      check "sqlite forced sees no duck rows"
        (Session_part_store.list db3 = []);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      if !failures > 0 then exit 1
