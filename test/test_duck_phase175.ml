(* Phase 175: delete sqlite fallback, fifth cut -- the main
   backend subprocess.  [--db sqlite] and
   OPENCODE_KV_BACKEND=sqlite are refused with guidance to
   duck (the default; a stock opencode.db beside the duck
   file is imported one-way read-only on first duck start),
   Sqlite_store no longer forks/execs a sqlite3 child, and
   the raw SQL exec/query escape hatch reports the removed
   backend instead of spawning.  The native stock-import
   reader (Sqlite_file.with_tables, via maybe_import_legacy)
   and the duck->sqlite file export writer
   (Sqlite_file.write_sqlite_file, file interoperation --
   retained, see docs/DUCK-DB.md phase 175) stay.
   Duck_backend.enabled was always true then; phase 176
   deleted it, the Sqlite constructor and the dead else
   branches.  The constructor remained only so callers
   compile, and setting it no longer hides duck rows.
   Synthetic data only; sqlite fixtures are produced by
   the native writer, no sqlite3 CLI anywhere.

     dune build -j 2 test/test_duck_phase175.exe
     _build/default/test/test_duck_phase175.exe *)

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
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  go 0

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()) ^ "_"
       ^ string_of_int (int_of_float (Unix.gettimeofday ())))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  let data = In_channel.input_all ic in
  close_in ic;
  data

let repo_root () =
  let is_root dir =
    Sys.file_exists (Filename.concat dir "lib/sqlite_store.ml")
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

let is_removed_error = function
  | Error msg -> contains msg "removed" && contains msg "duck"
  | Ok _ -> false

let () =
  (* ---- --db extraction: sqlite refused, duck kept ---- *)
  check "extract --db sqlite refused with duck guidance"
    (is_removed_error
       (Duck_backend.extract_db_arg [ "--db"; "sqlite"; "session" ]));
  check "extract --db=sqlite refused with duck guidance"
    (is_removed_error
       (Duck_backend.extract_db_arg [ "session"; "--db=sqlite" ]));
  check "extract --db duck still accepted"
    (Duck_backend.extract_db_arg [ "--db"; "duck"; "session" ]
     = Ok ([ "session" ], Some Duck_backend.Duck));
  check "extract absent flag is None (duck default)"
    (Duck_backend.extract_db_arg [ "session"; "list" ]
     = Ok ([ "session"; "list" ], None));
  check "extract bogus value refused"
    (match Duck_backend.extract_db_arg [ "--db"; "bogus" ] with
     | Error _ -> true
     | Ok _ -> false);

  (* ---- enabled is always duck now ---- *)
  Unix.putenv "OPENCODE_KV_BACKEND" "sqlite";
  Duck_backend.set_backend None;
  check "env sqlite refused at startup"
    (Duck_backend.env_error () <> None);
  Unix.putenv "OPENCODE_KV_BACKEND" "";
  Duck_backend.set_backend (Some Duck_backend.Duck);
  check "explicit duck override accepted (phase 176: no Sqlite switch)"
    (Duck_backend.env_error () = None);
  Duck_backend.set_backend (Some Duck_backend.Duck);
  check "explicit duck accepted" (Duck_backend.env_error () = None);

  (* ---- no subprocess: bogus sqlite3 path is irrelevant,
     raw SQL reports the removed backend ---- *)
  let dir = temp_dir "duck175" in
  let path = Filename.concat dir "opencode.db" in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store =
    Sqlite_store.open_store ~sqlite3:"/nonexistent/sqlite3-xyz" path
  in
  check "open_store needs no sqlite3 binary"
    (match store with Ok _ -> true | Error _ -> false);
  (match store with
   | Error _ ->
       check "exec reports backend removed" false;
       check "query reports backend removed" false;
       check "kv roundtrip on duck" false;
       check "duck row visible after switch back" false
   | Ok db ->
       check "exec reports backend removed"
         (match Sqlite_store.exec db "SELECT 1;" with
          | Error e ->
              let msg = Sqlite_store.error_to_string e in
              contains msg "removed" && contains msg "duck"
              && not (contains msg "cannot execute")
          | Ok _ -> false);
       check "query reports backend removed"
         (match Sqlite_store.query db [ "1" ] "" with
          | Error e ->
              contains (Sqlite_store.error_to_string e) "removed"
          | Ok _ -> false);
       Kv.set db "phase175:key" (Json.String "duck-row");
       check "kv roundtrip on duck"
         (Kv.get db "phase175:key" = Some (Json.String "duck-row"));
       Duck_backend.set_backend (Some Duck_backend.Duck);
       check "duck row visible after switch back"
         (Kv.get db "phase175:key" = Some (Json.String "duck-row"));
       Sqlite_store.close db);
  check "no sqlite file created by duck open"
    (not (Sys.file_exists path));
  check "duck file created beside opencode.db path"
    (Sys.file_exists (path ^ ".duck"));

  (* ---- stock import retained: native reader, read-only ---- *)
  let dir2 = temp_dir "duck175import" in
  let stock = Filename.concat dir2 "opencode.db" in
  let seed = Duck_db.open_db () in
  ignore (Duck_db.kv_init seed);
  ignore
    (Duck_db.kv_set seed ~now_ms:1L "import:key" "\"stock\"");
  check "export writer writes sqlite file (retained)"
    (match Sqlite_file.write_sqlite_file seed stock with
     | Ok _ -> Sys.file_exists stock
     | Error _ -> false);
  let digest_before = Digest.to_hex (Digest.file stock) in
  Duck_backend.set_backend None;
  Unix.putenv "OPENCODE_KV_BACKEND" "";
  (match Sqlite_store.open_store stock with
   | Ok db ->
       check "stock opencode.db auto-imported read-only"
         (Kv.get db "import:key" = Some (Json.String "stock"));
       Sqlite_store.close db
   | Error _ -> check "stock opencode.db auto-imported read-only" false);
  check "stock sqlite file unchanged by import"
    (Digest.to_hex (Digest.file stock) = digest_before);

  (* ---- source: subprocess path deleted ---- *)
  let root = repo_root () in
  check "repo root located" (Option.is_some root);
  let root = Option.value root ~default:"." in
  let store_src =
    read_file (Filename.concat root "lib/sqlite_store.ml")
  in
  check "sqlite_store has no fork/execvp spawn"
    (not (contains store_src "Unix.fork")
     && not (contains store_src "execvp"));
  let backend_src =
    read_file (Filename.concat root "lib/duck_backend.ml")
  in
  check "duck_backend carries removed-backend guidance"
    (contains backend_src "removed");

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
