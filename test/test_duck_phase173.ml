(* Phase 173: delete sqlite fallback, third cut --
   v1/next foreign source spawn points.  The legacy
   v1 source (session/message/part/project/
   migration_v1_api_message in the main sqlite file,
   read under duck) and the opencode-next.db source
   (project/session/session_message) used to be read
   through a spawned sqlite3 child (open_store on the
   source file; next even forced the sqlite backend).
   They now read through the native Sqlite_file
   read-only reader (WAL replay included), so the
   whole migration runs with no sqlite3 binary at
   all.  Synthetic data only: both source files are
   produced by the phase-54 native writer, and the
   main store is opened with a bogus sqlite3 path --
   any remaining spawn fails cannot-execute.

     dune build -j 2 test/test_duck_phase173.exe
     _build/default/test/test_duck_phase173.exe *)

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

let die = function Ok x -> x | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()) ^ "_"
       ^ string_of_int (int_of_float (Unix.gettimeofday ())))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  go 0

let write_sqlite path build =
  let db = Duck_db.open_db () in
  build db;
  ignore (die (Sqlite_file.write_sqlite_file db path))

let text s = Duck_db.Text s
let int n = Duck_db.Int (Int64.of_int n)
let null = Duck_db.Null

let table db name columns rows =
  die (Duck_db.create_table db name columns);
  List.iter (fun row -> die (Duck_db.insert db name row)) rows

let digest path =
  let ic = open_in_bin path in
  let data = In_channel.input_all ic in
  close_in ic;
  Digest.to_hex (Digest.string data)

let session_columns =
  [
    "id"; "project_id"; "workspace_id"; "parent_id"; "slug";
    "directory"; "path"; "title"; "version"; "share_url";
    "summary_additions"; "summary_deletions"; "summary_files";
    "summary_diffs"; "metadata"; "cost"; "tokens_input";
    "tokens_output"; "tokens_reasoning"; "tokens_cache_read";
    "tokens_cache_write"; "revert"; "permission"; "agent";
    "model"; "time_created"; "time_updated"; "time_compacting";
    "time_archived";
  ]

let session_row id project slug directory updated =
  List.map
    (fun column ->
      match column with
      | "id" -> text id
      | "project_id" -> text project
      | "slug" -> text slug
      | "directory" -> text directory
      | "title" -> text ("Title " ^ id)
      | "version" -> text "1.0"
      | "cost" -> text "0"
      | "time_created" -> int 100
      | "time_updated" -> int updated
      | c
        when String.length c > 7
             && String.sub c 0 7 = "tokens_" ->
          int 0
      | _ -> null)
    session_columns

let () =
  let dir = temp_dir "duck173" in
  let db_path = Filename.concat dir "opencode.db" in
  (* legacy v1 source, native writer only *)
  write_sqlite db_path (fun db ->
      table db "project"
        [
          "id"; "worktree"; "vcs"; "name"; "icon_url";
          "icon_url_override"; "icon_color"; "time_created";
          "time_updated"; "time_initialized"; "time_active";
          "sandboxes"; "commands";
        ]
        [
          [
            text "proj_1"; text "/w"; null; null; null; null; null;
            int 1; int 1; null; int 1; text "[]"; null;
          ];
        ];
      table db "session" session_columns
        [
          session_row "ses_1" "proj_1" "slug" "/w" 500;
          session_row "ses_3" "proj_1" "slug3" "/w" 700;
        ];
      table db "message"
        [ "id"; "session_id"; "time_created"; "time_updated"; "data" ]
        [
          [
            text "msg_1"; text "ses_1"; int 100; int 100;
            text
              "{\"role\":\"user\",\"time\":{\"created\":100},\"agent\":\"build\",\"model\":{\"providerID\":\"p\",\"modelID\":\"m\"}}";
          ];
        ];
      table db "part"
        [
          "id"; "message_id"; "session_id"; "time_created";
          "time_updated"; "data";
        ]
        [
          [
            text "prt_1"; text "msg_1"; text "ses_1"; int 100;
            int 100; text "{\"type\":\"text\",\"text\":\"hello v1\"}";
          ];
        ];
      table db "migration_v1_api_message"
        [
          "id"; "session_id"; "type"; "seq"; "time_created";
          "time_updated"; "data";
        ]
        [
          [
            text "api_1"; text "ses_3"; text "user"; int 0; int 100;
            int 100; text "{\"text\":\"from api\"}";
          ];
        ]);
  (* opencode-next.db source; note: no icon_url_override /
     time_suspended columns (older next schema, fallback
     projection) *)
  let next_path = Filename.concat dir "opencode-next.db" in
  write_sqlite next_path (fun db ->
      table db "project"
        [
          "id"; "worktree"; "vcs"; "name"; "icon_url"; "icon_color";
          "time_created"; "time_updated"; "time_initialized";
          "sandboxes"; "commands";
        ]
        [
          [
            text "proj_next"; text "/n"; null; null; null; null;
            int 1; int 1; null; text "[]"; null;
          ];
        ];
      table db "session"
        (session_columns @ [ "fork_session_id"; "fork_boundary" ])
        [
          session_row "ses_next" "proj_next" "slugn" "/n" 800
          @ [ null; null ];
        ];
      (* native-writer FK parent for session_message *)
      table db "session_v2" Duck_db.session_v2_columns
        [
          List.map
            (fun column ->
              match column with
              | "id" -> text "ses_next"
              | "project_id" -> text "proj_next"
              | "slug" -> text "slugn"
              | "directory" -> text "/n"
              | "title" -> text "Next"
              | "version" -> text "2.0"
              | "cost" -> text "0"
              | "time_created" -> int 100
              | "time_updated" -> int 800
              | c
                when String.length c > 7
                     && String.sub c 0 7 = "tokens_" ->
                  int 0
              | "resume_attempts" -> int 0
              | _ -> null)
            Duck_db.session_v2_columns;
        ];
      table db "session_message"
        [
          "id"; "session_id"; "type"; "seq"; "time_created";
          "time_updated"; "data";
        ]
        [
          [
            text "nmsg_1"; text "ses_next"; text "user"; int 0;
            int 100; int 100; text "{\"text\":\"next hello\"}";
          ];
        ]);
  let before = digest db_path in
  let before_next = digest next_path in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  (* bogus sqlite3: any spawn fails cannot-execute *)
  let db =
    match
      Sqlite_store.open_store ~sqlite3:"/nonexistent/sqlite3-173"
        ~schema:false db_path
    with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  check "v1 status required, no spawn"
    (V1_migration.status db = Ok V1_migration.Required);
  let options = V1_migration.default_options ~data_dir:dir in
  (match V1_migration.run db options with
   | Ok V1_migration.Completed -> check "v1+next run completed" true
   | Ok _ -> check "v1+next run completed" false
   | Error e ->
       Printf.printf "v1+next error: %s\n"
         (Sqlite_store.error_to_string e);
       check "v1+next run completed" false);
  check "v1 status completed, no spawn"
    (V1_migration.status db = Ok V1_migration.Completed);
  check "v1 source unchanged" (digest db_path = before);
  check "next source unchanged" (digest next_path = before_next);
  check "no duck file beside next source"
    (not (Sys.file_exists (next_path ^ ".duck")));
  let sessions =
    Duck_backend.with_duck "test173" db.Sqlite_store.path
      db.Sqlite_store.duck_token (fun state ->
        Duck_db.session_v2_all state.Duck_backend.duck)
  in
  let cell row i =
    match List.nth_opt row i with
    | Some (Duck_db.Text s) -> Some s
    | _ -> None
  in
  let by_id id =
    List.find_opt (fun row -> cell row 0 = Some id) sessions
  in
  check "ses_1 migrated with proj_1"
    (match by_id "ses_1" with
     | Some row -> cell row 1 = Some "proj_1"
     | None -> false);
  check "ses_3 migrated" (by_id "ses_3" <> None);
  check "ses_next imported from next source"
    (match by_id "ses_next" with
     | Some row -> cell row 1 = Some "proj_next"
     | None -> false);
  let messages =
    Duck_backend.with_duck "test173" db.Sqlite_store.path
      db.Sqlite_store.duck_token (fun state ->
        Duck_db.session_message_all state.Duck_backend.duck)
  in
  let count_for sid =
    List.length
      (List.filter
         (fun (r : Duck_db.session_message_row) ->
           r.sm_session_id = sid)
         messages)
  in
  check "ses_1 projected message" (count_for "ses_1" = 1);
  check "ses_3 api message restored" (count_for "ses_3" = 1);
  check "ses_next message imported" (count_for "ses_next" = 1);
  (* rerun no-op, still no spawn *)
  (match V1_migration.run db options with
   | Ok V1_migration.Completed -> check "rerun completed" true
   | _ -> check "rerun completed" false);
  Sqlite_store.close db;
  (* corrupt next source: native refusal, no cannot-execute *)
  let dir2 = temp_dir "duck173_corrupt" in
  let db2_path = Filename.concat dir2 "opencode.db" in
  write_sqlite db2_path (fun db ->
      table db "session" session_columns
        [ session_row "ses_x" "global" "slugx" "/x" 500 ]);
  let oc = open_out_bin (Filename.concat dir2 "opencode-next.db") in
  output_string oc "this is not a sqlite database file at all......";
  close_out oc;
  let db2 =
    match
      Sqlite_store.open_store ~sqlite3:"/nonexistent/sqlite3-173"
        ~schema:false db2_path
    with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  (match
     V1_migration.run db2
       (V1_migration.default_options ~data_dir:dir2)
   with
   | Error e ->
       let msg = Sqlite_store.error_to_string e in
       check "corrupt next cannot-read"
         (contains msg "cannot read database:");
       check "corrupt next no cannot-execute"
         (not (contains msg "cannot execute"))
   | Ok _ -> check "corrupt next refused" false);
  Sqlite_store.close db2;
  (* incompatible next source (missing session_message):
     skipped with warning, legacy still migrates *)
  let dir3 = temp_dir "duck173_incompat" in
  let db3_path = Filename.concat dir3 "opencode.db" in
  write_sqlite db3_path (fun db ->
      table db "session" session_columns
        [ session_row "ses_y" "global" "slugy" "/y" 500 ];
      table db "message"
        [ "id"; "session_id"; "time_created"; "time_updated"; "data" ]
        [];
      table db "part"
        [
          "id"; "message_id"; "session_id"; "time_created";
          "time_updated"; "data";
        ]
        []);
  write_sqlite
    (Filename.concat dir3 "opencode-next.db")
    (fun db -> table db "project" [ "id" ] [ [ text "p" ] ]);
  let db3 =
    match
      Sqlite_store.open_store ~sqlite3:"/nonexistent/sqlite3-173"
        ~schema:false db3_path
    with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  let warnings = ref [] in
  let options3 =
    {
      (V1_migration.default_options ~data_dir:dir3) with
      V1_migration.on_warning =
        (fun w -> warnings := w :: !warnings);
    }
  in
  (match V1_migration.run db3 options3 with
   | Ok V1_migration.Completed ->
       check "incompatible next skipped, run completed" true
   | Ok _ -> check "incompatible next skipped, run completed" false
   | Error e ->
       Printf.printf "incompat error: %s\n"
         (Sqlite_store.error_to_string e);
       check "incompatible next skipped, run completed" false);
  check "incompatible next warning"
    (List.exists
       (fun w -> contains w "Skipped incompatible opencode-next.db")
       !warnings);
  Sqlite_store.close db3;
  Printf.printf "phase173 %d/%d\n" (!total - !failures) !total;
  if !failures > 0 then exit 1
