(* Phase 199: exec/query stub and set_backend residue
   audit (phase 170-177 deleted the sqlite fallback).

   Audit outcome this guard pins:
   - Sqlite_store.ensure_open and Duck_backend.override
     had zero callers anywhere: deleted.
   - The backend-selection mechanism (Duck_backend
     backend type / backend_override / set_backend and
     the Kv aliases) had exactly one live semantic left:
     an explicit [--db duck] beats
     OPENCODE_KV_BACKEND=sqlite in env_error.  It is
     rewired to the narrow explicit-duck flag
     (note_explicit_duck); extract_db_arg returns that
     bool, Cli records it, env_error reads it.  No
     backend value is selectable any more.
   - Sqlite_store.exec/query/query_one stay as the
     removed-backend error stubs: lib/bin callers are
     zero (guarded below on the domain files), but
     phase27/132/170/175/177 and the main test set
     assert the removed-backend error semantics, so
     deleting them would change the observable API,
     not just dead code (phase 177 evaluation, kept).
   - Session_store.set_backend is live code (the lazy
     session backend install in Store_wiring), not
     residue: kept, guarded present below.

   Synthetic data only. *)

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
      let duck_backend = lib "duck_backend" in
      let kv = lib "kv" in
      let cli = lib "cli" in
      let sqlite_store = lib "sqlite_store" in
      (* ---- dead mechanism deleted ---- *)
      check "duck_backend: no set_backend"
        (not (contains duck_backend "let set_backend"));
      check "duck_backend: no backend_override"
        (not (contains duck_backend "backend_override"));
      check "duck_backend: no backend type"
        (not (contains duck_backend "type backend"));
      check "duck_backend: no override getter"
        (not (contains duck_backend "let override"));
      check "duck_backend: explicit-duck flag present"
        (contains duck_backend "let note_explicit_duck");
      check "kv: no set_backend alias"
        (not (contains kv "let set_backend"));
      check "kv: no backend type alias"
        (not (contains kv "type backend"));
      check "kv: no extract_db_arg alias"
        (not (contains kv "let extract_db_arg"));
      check "cli: no Kv.set_backend"
        (not (contains cli "Kv.set_backend"));
      check "cli: records explicit duck via Duck_backend"
        (contains cli "Duck_backend.note_explicit_duck");
      check "sqlite_store: ensure_open stub deleted"
        (not (contains sqlite_store "let ensure_open"));
      (* ---- retained stubs: present, lib callers zero ---- *)
      check "sqlite_store: exec stub retained"
        (contains sqlite_store "let exec _store _script");
      check "sqlite_store: query stub retained"
        (contains sqlite_store "let query _store _columns _rest");
      List.iter
        (fun name ->
          let text = lib name in
          check
            (name ^ ": no Sqlite_store.exec/query caller")
            (not (contains text "Sqlite_store.exec")
            && not (contains text "Sqlite_store.query")))
        [ "kv"; "session_search"; "migrations"; "v1_migration";
          "store_wiring"; "server_gap"; "cli_wire" ];
      (* ---- live set_backend kept ---- *)
      check "session_store: set_backend is live, kept"
        (contains (lib "session_store") "let set_backend store backend");
      check "store_wiring: installs session backend"
        (contains (lib "store_wiring") "Session_store.set_backend");
      (* ---- behaviour: --db / env semantics unchanged ---- *)
      check "extract --db sqlite refused with duck guidance"
        (match
           Duck_backend.extract_db_arg [ "--db"; "sqlite"; "session" ]
         with
         | Error msg -> contains msg "removed" && contains msg "duck"
         | Ok _ -> false);
      check "extract --db=sqlite refused with duck guidance"
        (match Duck_backend.extract_db_arg [ "session"; "--db=sqlite" ] with
         | Error msg -> contains msg "removed" && contains msg "duck"
         | Ok _ -> false);
      check "extract --db duck accepted, flag consumed"
        (match
           Duck_backend.extract_db_arg [ "--db"; "duck"; "session" ]
         with
         | Ok (args, _) -> args = [ "session" ]
         | Error _ -> false);
      check "extract absent flag accepted, args kept"
        (match Duck_backend.extract_db_arg [ "session"; "list" ] with
         | Ok (args, _) -> args = [ "session"; "list" ]
         | Error _ -> false);
      check "extract bogus value refused"
        (match Duck_backend.extract_db_arg [ "--db"; "bogus" ] with
         | Error _ -> true
         | Ok _ -> false);
      Unix.putenv "OPENCODE_KV_BACKEND" "sqlite";
      check "env sqlite refused without explicit duck"
        (match Duck_backend.env_error () with
         | Some msg -> contains msg "removed" && contains msg "duck"
         | None -> false);
      Unix.putenv "OPENCODE_KV_BACKEND" "";
      check "env absent is duck, no error"
        (Duck_backend.env_error () = None);
      (* ---- behaviour: stubs + kv roundtrip, synthetic ---- *)
      let dir =
        Filename.concat (Filename.get_temp_dir_name ())
          (Printf.sprintf "duck199-%d" (Unix.getpid ()))
      in
      (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
      let path = Filename.concat dir "opencode.db" in
      (match Sqlite_store.open_store path with
       | Error _ ->
           check "open synthetic store" false;
           check "exec reports backend removed" false;
           check "query reports backend removed" false;
           check "query_one reports backend removed" false;
           check "kv roundtrip on duck" false
       | Ok db ->
           check "open synthetic store" true;
           check "exec reports backend removed"
             (match Sqlite_store.exec db "SELECT 1;" with
              | Error e ->
                  let msg = Sqlite_store.error_to_string e in
                  contains msg "removed" && contains msg "duck"
              | Ok _ -> false);
           check "query reports backend removed"
             (match Sqlite_store.query db [ "1" ] "" with
              | Error e ->
                  contains (Sqlite_store.error_to_string e) "removed"
              | Ok _ -> false);
           check "query_one reports backend removed"
             (match Sqlite_store.query_one db [ "1" ] "" with
              | Error e ->
                  contains (Sqlite_store.error_to_string e) "removed"
              | Ok _ -> false);
           Kv.set db "phase199:key" (Json.String "duck-row");
           check "kv roundtrip on duck"
             (Kv.get db "phase199:key" = Some (Json.String "duck-row"));
           Sqlite_store.close db);
      check "no sqlite file created by duck open"
        (not (Sys.file_exists path));
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      if !failures > 0 then exit 1
