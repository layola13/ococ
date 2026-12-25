(* Phase 177: delete the remaining dead sqlite helper
   graphs.  Phase 176 removed the dispatch branches; the
   helpers they called stayed behind, exported but
   unreachable: session_search's sqlite FTS index graph
   (source view, triggers, build_chunk/reindex_batch,
   list_sessions/search_sessions over MATCH), the
   migrations exec/query helpers and all 78 migration
   bodies (apply is a no-op; the id registry stays), and
   v1_migration's exec/query/count helpers.

   Sqlite_store.exec/query/query_one themselves stay:
   phase27/175 guards and the main test set assert the
   removed-backend error semantics, so deleting the stubs
   would change the observable API, not just dead code.

   Static guard, phase 176 style: the three files may not
   mention Sqlite_store.exec/query or the dead symbols
   again.  Behaviour spot-checks on synthetic data:
   ensure/build_all/state, search list mode, migrations
   registry/apply, exec/query removed error. *)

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

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  go 0

let read_file path =
  let ic = open_in_bin path in
  let data = In_channel.input_all ic in
  close_in ic;
  data

let repo_root () =
  let is_root dir =
    Sys.file_exists (Filename.concat dir "lib/duck_backend.ml")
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

let () =
  match repo_root () with
  | None -> check "repo root found" false
  | Some root ->
      let lib name = read_file (Filename.concat root ("lib/" ^ name ^ ".ml")) in
      List.iter
        (fun name ->
          let text = lib name in
          check
            (name ^ ": no Sqlite_store.exec/query")
            (not (contains text "Sqlite_store.exec")
            && not (contains text "Sqlite_store.query")))
        [ "session_search"; "migrations"; "v1_migration" ];
      let search = lib "session_search" in
      List.iter
        (fun symbol ->
          check
            ("session_search: dead " ^ symbol ^ " deleted")
            (not (contains search symbol)))
        [
          "let search_sessions db";
          "let list_sessions db";
          "let build_chunk";
          "let reindex_batch";
          "let source_view";
          "let fts_sql";
          "let session_conditions";
          "session_search MATCH";
        ];
      let migrations = lib "migrations" in
      List.iter
        (fun symbol ->
          check
            ("migrations: dead " ^ symbol ^ " deleted")
            (not (contains migrations symbol)))
        [
          "Statements";
          "Imperative";
          "let blob_catalog";
          "let session_asset";
          "let workspace_name";
          "let loose_psylocke";
          "let run_statements";
        ];
      let v1 = lib "v1_migration" in
      List.iter
        (fun symbol ->
          check
            ("v1_migration: dead " ^ symbol ^ " deleted")
            (not (contains v1 symbol)))
        [ "let exec db"; "let query db"; "let query_one db"; "let count db" ];
      (* Registry and no-op apply survive the body deletion. *)
      check "migrations registry still 78 ids"
        (List.length Migrations.ids = 78
        && List.length Migrations.all = 78
        && List.hd Migrations.ids
           = "20260127222353_familiar_lady_ursula");
      (* Behaviour spot-checks on synthetic data. *)
      let dir =
        Filename.concat (Filename.get_temp_dir_name ())
          ("duck177-" ^ string_of_int (Unix.getpid ()))
      in
      (try Unix.mkdir dir 0o755 with Unix.Unix_error _ -> ());
      let path = Filename.concat dir "opencode.db" in
      (match Sqlite_store.open_store path with
       | Error _ -> check "open duck store" false
       | Ok db ->
           check "migrations apply no-op"
             (Migrations.apply ~data_dir:dir db = Ok []);
           check "session_search ensure Ready/Done"
             (match Session_search.ensure db with
              | Ok (Session_search.Ready state) ->
                  state.Session_search.status = `Done
              | _ -> false);
           check "session_search build_all no-op"
             (Session_search.build_all db = Ok ());
           check "session_search state reports removed backend"
             (match Session_search.state db with
              | Error message -> contains message "sqlite backend removed"
              | Ok _ -> false);
           check "session_search list mode on duck"
             (match
                Session_search.search db
                  {
                    Session_search.query = None;
                    project_id = None;
                    session_id = None;
                    directory = None;
                    subagents = None;
                    limit = None;
                    offset = None;
                  }
              with
              | Ok json -> contains (Json.to_string json) "\"sessions\""
              | Error _ -> false);
           check "exec stub still reports removed backend"
             (match Sqlite_store.exec db "SELECT 1;" with
              | Error _ -> true
              | Ok _ -> false);
           check "query stub still reports removed backend"
             (match Sqlite_store.query db [ "1" ] "" with
              | Error _ -> true
              | Ok _ -> false);
           Sqlite_store.close db);
      Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
      if !failures > 0 then exit 1
