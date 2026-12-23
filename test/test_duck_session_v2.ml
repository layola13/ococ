(* Standalone test for session_v2 duck wiring (phase 8):
   column bound 40, Duck_db session_v2 37-column semantics,
   shared-file coexistence with kv/session_message through
   Duck_backend, persistence across processes.

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/message.ml \
       lib/duck_db.ml .tmp-build/sqlite_store.ml \
       lib/duck_backend.ml lib/kv.ml \
       test/test_duck_session_v2.ml \
       -o .tmp-build/test_duck_session_v2
   Run: .tmp-build/test_duck_session_v2

   The Sqlite_store dispatch (put/get/list/children/create/
   remove, append touch) cannot compile standalone (full
   library pins OCaml 4.14); it is covered here at the
   Duck_db/Duck_backend layer it calls, plus diff review. *)

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let is_error = function Error _ -> true | Ok _ -> false

let tmpdir =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      ("duck_session_v2_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let row id parent title updated =
  List.mapi
    (fun i _ ->
      match i with
      | 0 -> Duck_db.Text id
      | 1 -> Duck_db.Text "proj_1"
      | 3 -> (match parent with None -> Duck_db.Null | Some p -> Duck_db.Text p)
      | 6 -> Duck_db.Text "slug"
      | 7 -> Duck_db.Text "/tmp/work"
      | 9 -> Duck_db.Text title
      | 10 -> Duck_db.Text "2.5.1"
      | 17 -> Duck_db.Text "0.5"
      | 27 -> Duck_db.Int 1000L
      | 28 -> Duck_db.Int updated
      | 36 -> Duck_db.Int 0L
      | _ -> Duck_db.Null)
    Duck_db.session_v2_columns

(* phase 24: raw-layer FK enforcement needs the project parent *)
let seed_project db =
  ignore (Duck_db.project_init db);
  ignore
    (Duck_db.project_ensure db ~id:"proj_1" ~worktree:"/tmp/work"
       ~now_ms:1L)

let verify_mode db_path =
  Kv.set_backend (Some Kv.Duck);
  let db = Sqlite_store.make db_path in
  let got =
    Duck_backend.with_duck "session_v2" db.Sqlite_store.path
      db.Sqlite_store.duck_token (fun state ->
        Duck_db.session_v2_get state.duck "ses_1")
  in
  match got with
  | Some cells when List.length cells = 37 ->
      print_endline "verify-ok";
      0
  | _ ->
      print_endline "verify-fail";
      1

let () =
  match Sys.argv with
  | [| _; "verify"; db_path |] -> exit (verify_mode db_path)
  | _ ->
      check "37 columns" (List.length Duck_db.session_v2_columns = 37);
      check "column bound 40" (Duck_db.max_columns = 40);
      let db = Duck_db.open_db () in
      check "init" (Duck_db.session_v2_init db = Ok ());
      check "init idempotent" (Duck_db.session_v2_init db = Ok ());
      seed_project db;
      check "upsert root"
        (Duck_db.session_v2_upsert db (row "ses_1" None "Root" 2000L)
         = Ok ());
      check "upsert child"
        (Duck_db.session_v2_upsert db (row "ses_2" (Some "ses_1") "Kid" 3000L)
         = Ok ());
      check "exists" (Duck_db.session_v2_exists db "ses_1");
      check "not exists" (not (Duck_db.session_v2_exists db "ses_x"));
      check "get 37 cells"
        (match Duck_db.session_v2_get db "ses_2" with
         | Some cells ->
             List.length cells = 37
             && List.nth cells 3 = Duck_db.Text "ses_1"
             && List.nth cells 17 = Duck_db.Text "0.5"
         | None -> false);
      check "all insertion order"
        (List.map Duck_db.session_v2_id_of (Duck_db.session_v2_all db)
         = [ Some "ses_1"; Some "ses_2" ]);
      (* replace preserves position *)
      check "replace"
        (Duck_db.session_v2_upsert db (row "ses_1" None "Root2" 4000L)
         = Ok ());
      check "replace keeps order and one row"
        (List.map Duck_db.session_v2_id_of (Duck_db.session_v2_all db)
         = [ Some "ses_1"; Some "ses_2" ]
         && (match Duck_db.session_v2_get db "ses_1" with
             | Some cells -> List.nth cells 9 = Duck_db.Text "Root2"
             | None -> false));
      check "touch"
        (Duck_db.session_v2_touch db "ses_2" 5000L = Ok true
         && (match Duck_db.session_v2_get db "ses_2" with
             | Some cells -> List.nth cells 28 = Duck_db.Int 5000L
             | None -> false));
      check "touch missing" (Duck_db.session_v2_touch db "ses_x" 1L = Ok false);
      check "bad width rejected"
        (is_error (Duck_db.session_v2_upsert db [ Duck_db.Text "ses_3" ]));
      check "null id rejected"
        (is_error
           (Duck_db.session_v2_upsert db
              (List.mapi
                 (fun i c -> if i = 0 then Duck_db.Null else c)
                 (row "ses_3" None "X" 1L))));
      check "over-cell rejected, old row kept"
        (is_error
           (Duck_db.session_v2_upsert db
              (List.mapi
                 (fun i c ->
                   if i = 9 then Duck_db.Text (String.make (Duck_db.max_cell_bytes + 1) 'x')
                   else c)
                 (row "ses_1" None "Big" 1L)))
         && (match Duck_db.session_v2_get db "ses_1" with
             | Some cells -> List.nth cells 9 = Duck_db.Text "Root2"
             | None -> false));
      (* save/load roundtrip incl. journal replay of replace+delete *)
      let path = Filename.concat tmpdir "v2.duck" in
      check "save" (Duck_db.save db path = Ok ());
      check "delete" (Duck_db.session_v2_delete db "ses_2" = Ok true);
      check "delete missing" (Duck_db.session_v2_delete db "ses_2" = Ok false);
      check "save journal" (Duck_db.save db path = Ok ());
      check "load roundtrip"
        (match Duck_db.load path with
         | Ok d ->
             List.map Duck_db.session_v2_id_of (Duck_db.session_v2_all d)
             = [ Some "ses_1" ]
         | Error _ -> false);
      (* shared file with kv + session_message through backend *)
      let db_path = Filename.concat tmpdir "opencode.db" in
      let store = Sqlite_store.make db_path in
      Kv.set_backend (Some Kv.Sqlite);
      check "no duck file on sqlite path"
        (not (Sys.file_exists (db_path ^ ".duck")));
      Kv.set_backend (Some Kv.Duck);
      Kv.set store "shared" (Json.String "v1");
      let put =
        Duck_backend.with_duck "session_v2" store.Sqlite_store.path
          store.Sqlite_store.duck_token (fun state ->
            seed_project state.duck;
            let r =
              Duck_db.session_v2_upsert state.duck
                (row "ses_1" None "Root" 2000L)
            in
            let m =
              Duck_db.session_message_append state.duck ~id:"m1"
                ~session_id:"ses_1" ~type_:"user" ~created:1L ~data:"{}"
            in
            Duck_backend.persist "session_v2" state;
            (r, m))
      in
      check "backend upsert+append" (put = (Ok (), Ok 0));
      check "kv coexists" (Kv.get store "shared" = Some (Json.String "v1"));
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote db_path)
      in
      check "persistence across processes" (Sys.command cmd = 0);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      exit (if !failures = 0 then 0 else 1)
