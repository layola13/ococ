(* Phase 176: delete the dead sqlite else branches.
   Phase 175 made Duck_backend.enabled () always true, so
   every [if Duck_backend.enabled () then duck else sql]
   in the domain stores (and migrations / session_search /
   v1_migration / sqlite_store dispatch) had an unreachable
   else whose raw SQL only ever received the backend-removed
   error.  This phase removes those branches, the
   [duck_enabled] aliases, and the [Sqlite] constructor of
   Duck_backend.backend (the switch no longer selects
   anything; phase tests that flipped it now flip [Duck],
   same behaviour).  Behaviour is unchanged: duck was
   already the only path taken.

   Static guard, phase 174 style: no target file may
   mention Duck_backend.enabled / duck_enabled again, and
   no domain store may call Sqlite_store.exec/query (raw
   SQL) again.  Synthetic data only.

     dune build -j 2 test/test_duck_phase176.exe
     _build/default/test/test_duck_phase176.exe *)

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

(* Files that dispatched on Duck_backend.enabled () before
   phase 176 (26 files, 250 mentions). *)
let dispatch_files =
  [
    "account_state"; "account_store"; "artifact_automation_store";
    "blob_family_store"; "cli_wire"; "codemode_repl_store";
    "env_secret_store"; "event_sequence"; "event_store";
    "instruction_store"; "job_store"; "kv"; "machine_link";
    "migrations"; "permission_saved"; "project_directory_store";
    "project_store"; "server_gap"; "session_asset_store";
    "session_inbox_store"; "session_part_store"; "session_search";
    "space_store"; "sqlite_store"; "v1_migration"; "workspace_store";
  ]

(* Domain stores: raw SQL must be gone entirely. *)
let domain_files =
  [
    "account_state"; "account_store"; "artifact_automation_store";
    "blob_family_store"; "codemode_repl_store"; "env_secret_store";
    "event_sequence"; "event_store"; "instruction_store"; "job_store";
    "kv"; "machine_link"; "permission_saved";
    "project_directory_store"; "project_store"; "session_asset_store";
    "session_inbox_store"; "session_part_store"; "space_store";
    "workspace_store";
  ]

let () =
  match repo_root () with
  | None -> check "repo root found" false
  | Some root ->
      let lib name = read_file (Filename.concat root ("lib/" ^ name ^ ".ml")) in
      List.iter
        (fun name ->
          let text = lib name in
          check
            (name ^ ": no enabled dispatch")
            (not (contains text "Duck_backend.enabled")
            && not (contains text "duck_enabled")))
        dispatch_files;
      let offenders =
        List.filter
          (fun name ->
            let text = lib name in
            contains text "Sqlite_store.exec"
            || contains text "Sqlite_store.query")
          domain_files
      in
      check
        ("domain stores: no raw SQL exec/query"
        ^ if offenders = [] then ""
          else " (offenders: " ^ String.concat "," offenders ^ ")")
        (offenders = []);
      let backend = lib "duck_backend" in
      check "duck_backend: enabled dispatch deleted"
        (not (contains backend "let enabled"));
      check "backend type: no Sqlite constructor"
        (not (contains backend "Sqlite | Duck")
        && not (contains backend "| Sqlite"));
      check "extract --db sqlite still refused"
        (match Duck_backend.extract_db_arg [ "--db"; "sqlite" ] with
         | Error _ -> true
         | Ok _ -> false);
      (* Behaviour spot-check on synthetic data: kv roundtrip
         through a fresh duck store (the path the deleted
         else branches never took). *)
      let dir =
        Filename.concat (Filename.get_temp_dir_name ())
          ("duck176-" ^ string_of_int (Unix.getpid ()))
      in
      (try Unix.mkdir dir 0o755 with Unix.Unix_error _ -> ());
      let path = Filename.concat dir "opencode.db" in
      (match Sqlite_store.open_store path with
       | Error _ -> check "kv roundtrip on duck" false
       | Ok db ->
           Kv.set db "phase176:key" (Json.String "duck-row");
           check "kv roundtrip on duck"
             (Kv.get db "phase176:key" = Some (Json.String "duck-row"));
           Sqlite_store.close db);
      Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
      if !failures > 0 then exit 1
