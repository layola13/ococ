(* Standalone test for session_message duck wiring (phase 6):
   widened bounds (262144 rows / 1 MiB cells), Duck_db
   session_message semantics, shared-file coexistence with kv
   through Duck_backend, persistence across processes.

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/message.ml \
       lib/duck_db.ml .tmp-build/sqlite_store.ml \
       lib/duck_backend.ml lib/kv.ml \
       test/test_duck_session_message.ml \
       -o .tmp-build/test_duck_session_message
   Run: .tmp-build/test_duck_session_message

   The Sqlite_store core dispatch (append/messages/get/update/
   delete/save_session/message_seq/remove_session) cannot compile
   standalone (full library pins OCaml 4.14); it is covered here
   at the Duck_db/Duck_backend layer it calls, plus diff review. *)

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
      ("duck_session_message_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir


(* phase 24: raw-layer FK enforcement needs parent rows seeded,
   as real callers ensure them first *)
let seed_session db id =
  ignore (Duck_db.session_v2_init db);
  ignore
    (Duck_db.session_v2_upsert db
       (Duck_db.Text id :: List.init 36 (fun _ -> Duck_db.Null)))

let append db id session type_ data =
  Duck_db.session_message_append db ~id ~session_id:session ~type_
    ~created:1000L ~data

let verify_mode db_path =
  Kv.set_backend (Some Kv.Duck);
  let db = Sqlite_store.make db_path in
  let rows =
    Duck_backend.with_duck "session_message" db.Sqlite_store.path
      db.Sqlite_store.duck_token (fun state ->
        Duck_db.session_message_list state.duck "ses_1" ())
  in
  let kv = Kv.get db "shared" in
  match (rows, kv) with
  | [ r1; r2 ], Some _ when r1.sm_seq = 0 && r2.sm_seq = 1 ->
      print_endline "verify-ok";
      0
  | _ ->
      print_endline "verify-mismatch";
      3

let () =
  match Array.to_list Sys.argv with
  | [ _; "verify"; db_path ] -> exit (verify_mode db_path)
  | _ ->
      (* semantics *)
      let db = Duck_db.open_db () in
      check "init" (Duck_db.session_message_init db = Ok ());
      check "init idempotent" (Duck_db.session_message_init db = Ok ());
      seed_session db "ses_1";
      seed_session db "ses_2";
      seed_session db "ses_big";
      check "append seq 0" (append db "m1" "ses_1" "user" "{}" = Ok 0);
      check "append seq 1"
        (append db "m2" "ses_1" "assistant" "{\"x\":1}" = Ok 1);
      check "append other session seq 0"
        (append db "m3" "ses_2" "user" "{}" = Ok 0);
      check "duplicate id rejected"
        (is_error (append db "m1" "ses_1" "user" "{}"));
      check "list asc"
        (List.map (fun r -> r.Duck_db.sm_id)
           (Duck_db.session_message_list db "ses_1" ())
         = [ "m1"; "m2" ]);
      check "list desc limit"
        (List.map (fun r -> r.Duck_db.sm_id)
           (Duck_db.session_message_list db "ses_1" ~desc:true ~limit:1 ())
         = [ "m2" ]);
      check "list type filter"
        (List.map (fun r -> r.Duck_db.sm_id)
           (Duck_db.session_message_list db "ses_1" ~type_:"user" ())
         = [ "m1" ]);
      check "get" (match Duck_db.session_message_get db "m2" with
        | Some r -> r.sm_data = "{\"x\":1}" | None -> false);
      check "get miss" (Duck_db.session_message_get db "nope" = None);
      check "seq_of" (Duck_db.session_message_seq_of db "ses_1" "m2" = Some 1);
      check "seq_of wrong session"
        (Duck_db.session_message_seq_of db "ses_2" "m2" = None);
      check "update"
        (Duck_db.session_message_update db ~session_id:"ses_1" ~id:"m2"
           ~type_:"assistant" ~updated:2000L ~data:"{\"x\":2}" = Ok true);
      check "update visible"
        (match Duck_db.session_message_get db "m2" with
         | Some r -> r.sm_data = "{\"x\":2}" && r.sm_updated = 2000L
         | None -> false);
      check "update missing false"
        (Duck_db.session_message_update db ~session_id:"ses_1" ~id:"nope"
           ~type_:"user" ~updated:1L ~data:"{}" = Ok false);
      check "update wrong session false"
        (Duck_db.session_message_update db ~session_id:"ses_2" ~id:"m2"
           ~type_:"assistant" ~updated:3L ~data:"{}" = Ok false);
      check "insert explicit seq"
        (Duck_db.session_message_insert db
           { Duck_db.sm_id = "m9"; sm_session_id = "ses_1";
             sm_type = "user"; sm_seq = 9; sm_created = 1L;
             sm_updated = 1L; sm_data = "{}" }
         = Ok ());
      check "insert duplicate seq rejected"
        (is_error
           (Duck_db.session_message_insert db
              { Duck_db.sm_id = "m10"; sm_session_id = "ses_1";
                sm_type = "user"; sm_seq = 9; sm_created = 1L;
                sm_updated = 1L; sm_data = "{}" }));
      check "append after explicit seq"
        (append db "m11" "ses_1" "user" "{}" = Ok 10);
      check "delete" (Duck_db.session_message_delete db "m11" = Ok true);
      check "delete gone" (Duck_db.session_message_get db "m11" = None);
      check "delete missing false"
        (Duck_db.session_message_delete db "m11" = Ok false);
      check "delete session"
        (Duck_db.session_message_delete_session db "ses_2" = Ok 1);
      (* widened bounds: 1 MiB cell, 262144 rows (phase 25) *)
      let big = String.make 1048576 'x' in
      check "1MiB data accepted"
        (append db "big" "ses_big" "assistant" big = Ok 0);
      check "1MiB data roundtrip"
        (match Duck_db.session_message_get db "big" with
         | Some r -> r.sm_data = big | None -> false);
      check "over 16MiB rejected (phase 35)"
        (is_error
           (append db "over" "ses_big" "assistant"
              (String.make (Duck_db.max_cell_bytes + 1) 'x')));
      let db2 = Duck_db.open_db () in
      ignore (Duck_db.session_message_init db2);
      seed_session db2 "ses_many";
      let t0 = Unix.gettimeofday () in
      let rec fill i =
        if i < 262144 then begin
          ignore
            (append db2 (Printf.sprintf "m%05d" i) "ses_many" "user"
               "{\"role\":\"user\",\"content\":\"hello\"}");
          fill (i + 1)
        end
      in
      fill 0;
      let fill_s = Unix.gettimeofday () -. t0 in
      check "262144 rows fit"
        (List.length (Duck_db.session_message_list db2 "ses_many" ()) = 262144);
      check "262145th row rejected"
        (is_error (append db2 "m262144" "ses_many" "user" "{}"));
      (* whole-file save cost at the row bound *)
      let path = Filename.concat tmpdir "many.duck" in
      let t0 = Unix.gettimeofday () in
      check "save 262144 rows" (Duck_db.save db2 path = Ok ());
      let save_s = Unix.gettimeofday () -. t0 in
      let size = (Unix.stat path).Unix.st_size in
      let t0 = Unix.gettimeofday () in
      let loaded = Duck_db.load path in
      let load_s = Unix.gettimeofday () -. t0 in
      check "load 262144 rows"
        (match loaded with
         | Ok d ->
             List.length (Duck_db.session_message_list d "ses_many" ())
             = 262144
         | Error _ -> false);
      Printf.printf
        "bench rows=262144 fill=%.3fs save=%.3fs load=%.3fs file=%dB\n"
        fill_s save_s load_s size;
      (* shared file with kv through the backend + persistence *)
      let db_path = Filename.concat tmpdir "opencode.db" in
      let store = Sqlite_store.make db_path in
      Kv.set_backend (Some Kv.Sqlite);
      check "no duck file on sqlite path"
        (not (Sys.file_exists (db_path ^ ".duck")));
      Kv.set_backend (Some Kv.Duck);
      Kv.set store "shared" (Json.String "v1");
      let seqs =
        Duck_backend.with_duck "session_message" store.Sqlite_store.path
          store.Sqlite_store.duck_token (fun state ->
            seed_session state.duck "ses_1";
            let a =
              Duck_db.session_message_append state.duck ~id:"m1"
                ~session_id:"ses_1" ~type_:"user" ~created:1L ~data:"{}"
            in
            let b =
              Duck_db.session_message_append state.duck ~id:"m2"
                ~session_id:"ses_1" ~type_:"assistant" ~created:2L
                ~data:"{}"
            in
            Duck_backend.persist "session_message" state;
            (a, b))
      in
      check "backend append seqs" (seqs = (Ok 0, Ok 1));
      check "kv coexists" (Kv.get store "shared" = Some (Json.String "v1"));
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote db_path)
      in
      check "persistence across processes" (Sys.command cmd = 0);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      exit (if !failures = 0 then 0 else 1)
