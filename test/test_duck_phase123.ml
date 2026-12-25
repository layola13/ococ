(* Phase 123: session_search caller rewiring to the
   classified twins (real caller tool_namespace_wire
   session_search_fts: empty query lists, otherwise FTS).

   Grep of lib/ after phase 122: the classified twins exist,
   but every duck read inside Session_search still runs on
   the plain forms.  duck_sessions reads session_v2_all
   plain, so a corrupt session_v2 segment silently lists /
   searches as no sessions at all.  duck_docs (scan) and
   idx_build (index) read session_message_all /
   session_part_list plain, so a corrupt message/part
   segment silently searches as an empty corpus (and the
   empty index is cached).  This phase rewires every
   session_search duck read to the classified twins:
   shapes keep their historical form (result Json), a
   corrupt read answers Error index_unavailable (the
   module's existing broken-backend / sqlite-FTS-failure
   message verbatim) plus a stderr classified-failure
   line, and a failed index build is never cached.
   Sqlite path unchanged.  Synthetic data only, isolated
   temp dir.

     dune build -j 2 test/test_duck_phase123.exe
     _build/default/test/test_duck_phase123.exe *)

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

let die = function Ok v -> v | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let find_sub data needle =
  let n = String.length data and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub data i m = needle then Some i
    else go (i + 1)
  in
  go 0

let contains data needle = find_sub data needle <> None

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let corrupt_marker duck_path marker =
  let data = read_file duck_path in
  let corrupt =
    match find_sub data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let capture_stderr dir f =
  let path = Filename.concat dir "stderr.txt" in
  let fd =
    Unix.openfile path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
      0o600
  in
  let saved = Unix.dup Unix.stderr in
  Unix.dup2 fd Unix.stderr;
  Unix.close fd;
  let v =
    Fun.protect
      ~finally:(fun () ->
        flush stderr;
        Unix.dup2 saved Unix.stderr;
        Unix.close saved)
      f
  in
  (v, read_file path)

let with_scan f =
  let old = Sys.getenv_opt "OPENCODE_DUCK_FTS" in
  Unix.putenv "OPENCODE_DUCK_FTS" "scan";
  Fun.protect
    ~finally:(fun () ->
      Unix.putenv "OPENCODE_DUCK_FTS" (Option.value old ~default:""))
    f

let input ?query () =
  {
    Session_search.query;
    project_id = None;
    session_id = None;
    directory = None;
    subagents = None;
    limit = Some 20;
    offset = None;
  }

let ids_of key = function
  | Ok json -> (
      match Json.find key json with
      | Some (Json.Array rows) ->
          List.filter_map
            (fun row ->
              match Json.find "sessionID" row with
              | Some (Json.String id) -> Some id
              | _ -> None)
            rows
      | _ -> [])
  | Error _ -> []

let search_ids db query = ids_of "results" (Session_search.search db (input ~query ()))

let list_ids db = ids_of "sessions" (Session_search.search db (input ()))

let unavailable = function
  | Error message -> message = Session_search.index_unavailable
  | Ok _ -> false

let session_row ~id ~title ~updated =
  List.mapi
    (fun i _ ->
      match i with
      | 0 -> Duck_db.Text id
      | 1 -> Duck_db.Text "proj1"
      | 6 -> Duck_db.Text "s"
      | 7 -> Duck_db.Text "/work/app"
      | 9 -> Duck_db.Text title
      | 10 -> Duck_db.Text "2.5.1"
      | 17 -> Duck_db.Text "0"
      | 27 -> Duck_db.Int 1700000000000L
      | 28 -> Duck_db.Int updated
      | 36 -> Duck_db.Int 0L
      | _ -> Duck_db.Null)
    Duck_db.session_v2_columns

let user_data text =
  Json.to_string (Json.Object [ ("text", Json.String text) ])

let assistant_data text =
  Json.to_string
    (Json.Object
       [
         ( "time",
           Json.Object [ ("completed", Json.Number "1700000000000") ] );
         ( "content",
           Json.Array
             [
               Json.Object
                 [
                   ("type", Json.String "text");
                   ("text", Json.String text);
                 ];
             ] );
       ])

(* Build a duck file directly, then open it through the
   store so the search path sees a reloaded lazy file. *)
let seed_file duck_path fill =
  let db = Duck_db.open_db () in
  die (Duck_db.project_init db);
  die (Duck_db.session_v2_init db);
  die (Duck_db.session_message_init db);
  die (Duck_db.session_part_init db);
  die
    (Duck_db.project_ensure db ~id:"proj1" ~worktree:"/work"
       ~now_ms:1L);
  fill db;
  die (Duck_db.save db duck_path)

let add_session db ~id ~title ~updated =
  die (Duck_db.session_v2_upsert db (session_row ~id ~title ~updated))

let add_message db ~id ~session_id ~type_ ~data =
  ignore
    (die
       (Duck_db.session_message_append db ~id ~session_id ~type_
          ~created:1700000001000L ~data))

let () =
  let dir = temp_dir "duck_phase123" in
  let at name = Filename.concat dir name in

  (* ---- clean duck: list order, index + scan search,
     part text searchable ---- *)
  let clean_path = at "clean.db" in
  seed_file (clean_path ^ ".duck") (fun db ->
      add_session db ~id:"ses_a" ~title:"Database migration plan"
        ~updated:1700000100000L;
      add_message db ~id:"msg_a1" ~session_id:"ses_a" ~type_:"user"
        ~data:(user_data "the database migration crashes");
      add_message db ~id:"msg_a2" ~session_id:"ses_a"
        ~type_:"assistant" ~data:(assistant_data "fixed the runner");
      die
        (Duck_db.session_part_insert db
           {
             Duck_db.sp_message_id = "msg_a2";
             sp_session_id = "ses_a";
             sp_ordinal = 0;
             sp_type = "text";
             sp_call_id = None;
             sp_created = 1700000001000L;
             sp_updated = 1700000001000L;
             sp_data = user_data "partonly alpha notes";
           });
      add_session db ~id:"ses_b" ~title:"Cooking notes"
        ~updated:1700000200000L;
      add_message db ~id:"msg_b1" ~session_id:"ses_b" ~type_:"user"
        ~data:(user_data "recipes and running trails"));
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store = open_store clean_path in
  check "clean duck list newest first" (list_ids store = [ "ses_b"; "ses_a" ]);
  check "clean duck index search hits"
    (search_ids store "database" = [ "ses_a" ]);
  check "clean duck scan search hits"
    (with_scan (fun () -> search_ids store "database") = [ "ses_a" ]);
  check "clean duck part text searchable"
    (search_ids store "partonly" = [ "ses_a" ]);
  Sqlite_store.close store;

  (* ---- corrupt session_v2 segment: list / index / scan
     all Error index_unavailable, no longer silent [] ---- *)
  let v2_path = at "v2.db" in
  let v2_duck = v2_path ^ ".duck" in
  seed_file v2_duck (fun db ->
      for i = 1 to 200 do
        add_session db
          ~id:(Printf.sprintf "ses%05d" i)
          ~title:(Printf.sprintf "sestitle%05d database" i)
          ~updated:(Int64.add 1700000000000L (Int64.of_int i))
      done);
  corrupt_marker v2_duck "sestitle00042";
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store = open_store v2_path in
  let result, err =
    capture_stderr dir (fun () -> Session_search.search store (input ()))
  in
  check "corrupt session_v2: list Error, stderr reports failure"
    (unavailable result && contains err "session_search duck backend"
     && contains err "failed");
  let result, err =
    capture_stderr dir (fun () ->
        Session_search.search store (input ~query:"database" ()))
  in
  check "corrupt session_v2: index search Error, stderr reports"
    (unavailable result && contains err "session_search duck backend"
     && contains err "failed");
  let result, err =
    capture_stderr dir (fun () ->
        Session_search.search store (input ~query:"database" ()))
  in
  check "corrupt session_v2: failed index build not cached"
    (unavailable result && contains err "failed");
  let result, err =
    capture_stderr dir (fun () ->
        with_scan (fun () ->
            Session_search.search store (input ~query:"database" ())))
  in
  check "corrupt session_v2: scan search Error, stderr reports"
    (unavailable result && contains err "session_search duck backend"
     && contains err "failed");
  Sqlite_store.close store;

  (* ---- corrupt session_message segment: search Error,
     list (session_v2 only) still answers ---- *)
  let msg_path = at "msg.db" in
  let msg_duck = msg_path ^ ".duck" in
  seed_file msg_duck (fun db ->
      add_session db ~id:"ses_a" ~title:"Database plan"
        ~updated:1700000100000L;
      for i = 1 to 200 do
        add_message db
          ~id:(Printf.sprintf "msg%05d" i)
          ~session_id:"ses_a" ~type_:"user"
          ~data:
            (user_data (Printf.sprintf "msgval%05d database" i))
      done);
  corrupt_marker msg_duck "msgval00042";
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store = open_store msg_path in
  check "corrupt message: list still answers" (list_ids store = [ "ses_a" ]);
  let result, err =
    capture_stderr dir (fun () ->
        Session_search.search store (input ~query:"database" ()))
  in
  check "corrupt message: index search Error, stderr reports"
    (unavailable result && contains err "session_search duck backend"
     && contains err "failed");
  let result, err =
    capture_stderr dir (fun () ->
        with_scan (fun () ->
            Session_search.search store (input ~query:"database" ())))
  in
  check "corrupt message: scan search Error, stderr reports"
    (unavailable result && contains err "session_search duck backend"
     && contains err "failed");
  Sqlite_store.close store;

  (* ---- corrupt session_part segment: search Error ---- *)
  let part_path = at "part.db" in
  let part_duck = part_path ^ ".duck" in
  seed_file part_duck (fun db ->
      add_session db ~id:"ses_a" ~title:"Database plan"
        ~updated:1700000100000L;
      add_message db ~id:"msg_a1" ~session_id:"ses_a"
        ~type_:"assistant" ~data:(assistant_data "fixed the runner");
      for i = 1 to 200 do
        die
          (Duck_db.session_part_insert db
             {
               Duck_db.sp_message_id = "msg_a1";
               sp_session_id = "ses_a";
               sp_ordinal = i;
               sp_type = "text";
               sp_call_id = None;
               sp_created = 1700000001000L;
               sp_updated = 1700000001000L;
               sp_data =
                 user_data (Printf.sprintf "partval%05d database" i);
             })
      done);
  corrupt_marker part_duck "partval00042";
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store = open_store part_path in
  let result, err =
    capture_stderr dir (fun () ->
        Session_search.search store (input ~query:"database" ()))
  in
  check "corrupt part: index search Error, stderr reports"
    (unavailable result && contains err "session_search duck backend"
     && contains err "failed");
  let result, err =
    capture_stderr dir (fun () ->
        with_scan (fun () ->
            Session_search.search store (input ~query:"database" ())))
  in
  check "corrupt part: scan search Error, stderr reports"
    (unavailable result && contains err "session_search duck backend"
     && contains err "failed");
  Sqlite_store.close store;

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let sql_path = at "sqlite.db" in
  let store = open_store sql_path in
  (* phase 175: seed a legacy sqlite file with the
     fixture CLI, then reopen to import it into duck *)
  let exec_ok script =
    let oc =
      Unix.open_process_out
        ("sqlite3 -batch -bail " ^ Filename.quote sql_path)
    in
    output_string oc script;
    output_string oc "\n";
    match Unix.close_process_out oc with
    | Unix.WEXITED 0 -> ()
    | _ -> failwith "fixture sqlite3 failed"
  in
  exec_ok Sqlite_store.schema_sql;
  exec_ok
    "INSERT INTO project (id, worktree, sandboxes, time_created, \
     time_updated) VALUES ('proj1', '/work', '[]', 1, 1);";
  exec_ok
    "INSERT INTO session_v2 (id, project_id, slug, directory, \
     title, version, time_created, time_updated) VALUES ('ses_a', \
     'proj1', 's', '/work/app', 'Database migration plan', '2.5.1', \
     1700000000000, 1700000100000);";
  exec_ok
    (Printf.sprintf
       "INSERT INTO session_message (id, session_id, type, seq, \
        time_created, time_updated, data) VALUES ('msg_a1', 'ses_a', \
        'user', 0, 1700000001000, 1700000001000, %s);"
       (Sqlite_store.sql_text
          (user_data "the database migration crashes")));
  Sqlite_store.close store;
  let store = open_store sql_path in
  (match Session_search.build_all store with
   | Ok () -> ()
   | Error message -> failwith message);
  check "sqlite-file import search hits"
    (search_ids store "database" = [ "ses_a" ]);
  check "sqlite-file import list answers" (list_ids store = [ "ses_a" ]);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
