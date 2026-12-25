(* Phase 200: orphan test_duck_*.ml audit guard.

   Phase 199 left one unverified item: test_duck_*.ml
   files not in test/dune still mentioned the removed
   backend-selection names (they were never built).
   This guard pins the audit outcome:
   - every test/test_duck_*.ml is named in test/dune
     (or in the explicit whitelist below, with the
     reason recorded in docs/DUCK-DB.md);
   - the orphan count is zero and dune names no
     phantom duck test without a file;
   - no test_duck_*.ml mentions the removed names
     (set_backend with a backend value, Kv/Duck_backend
     Sqlite/Duck constructors) or the standalone
     standalone sqlite-stub build recipe;
   - the standalone sqlite stub file is gone (its
     only users
     were the deleted orphans).

   Synthetic data only; reads sources, runs nothing. *)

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

(* Files allowed to exist without a dune entry, each
   with its reason also recorded in docs/DUCK-DB.md.
   Empty since phase 200: every test_duck_*.ml builds. *)
let whitelist : (string * string) list = []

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
      let test_dir = Filename.concat root "test" in
      let files =
        Sys.readdir test_dir |> Array.to_list
        |> List.filter (fun name ->
               String.length name > 13
               && String.sub name 0 10 = "test_duck_"
               && Filename.check_suffix name ".ml")
        |> List.map (fun name -> Filename.chop_suffix name ".ml")
        |> List.sort String.compare
      in
      let dune_text = read_file (Filename.concat test_dir "dune") in
      let dune_tokens =
        let buf = Buffer.create 64 in
        let tokens = ref [] in
        let flush () =
          if Buffer.length buf > 0 then begin
            tokens := Buffer.contents buf :: !tokens;
            Buffer.clear buf
          end
        in
        String.iter
          (fun c ->
            if
              (c >= 'a' && c <= 'z')
              || (c >= '0' && c <= '9')
              || c = '_'
            then Buffer.add_char buf c
            else flush ())
          dune_text;
        flush ();
        !tokens
      in
      let in_dune name = List.mem name dune_tokens in
      let whitelisted name = List.mem_assoc name whitelist in
      let orphans =
        List.filter (fun name -> not (in_dune name) && not (whitelisted name)) files
      in
      let dune_duck =
        dune_tokens
        |> List.filter (fun name ->
               String.length name > 10 && String.sub name 0 10 = "test_duck_")
        |> List.sort_uniq String.compare
      in
      let phantom =
        List.filter (fun name -> not (List.mem name files)) dune_duck
      in
      check "test_duck_*.ml files found" (files <> []);
      check "orphan count is zero" (orphans = []);
      check "every test_duck file in dune or whitelist"
        (List.for_all (fun name -> in_dune name || whitelisted name) files);
      check "no phantom duck name in dune" (phantom = []);
      check "file count = dune duck count + whitelist"
        (List.length files = List.length dune_duck + List.length whitelist);
      check "phase200 itself in dune" (in_dune "test_duck_phase200");
      List.iter
        (fun (name, _reason) ->
          check
            ("whitelist documented: " ^ name)
            (contains
               (read_file (Filename.concat root "docs/DUCK-DB.md"))
               name))
        whitelist;
      let all_text =
        files
        |> List.map (fun name ->
               read_file (Filename.concat test_dir (name ^ ".ml")))
        |> String.concat "\n"
      in
      List.iter
        (fun pattern ->
          check
            ("old name absent: " ^ pattern)
            (not (contains all_text pattern)))
        (* split so this guard does not match itself *)
        [ "set_backend " ^ "(Some"; "set_backend " ^ "None";
          "Kv" ^ ".Sqlite"; "Duck_backend" ^ ".Sqlite";
          "Kv" ^ ".Duck"; "Duck_backend" ^ ".Duck";
          "sqlite_store" ^ "_stub" ];
      check "standalone sqlite stub deleted"
        (not (Sys.file_exists (Filename.concat test_dir ("sqlite_store" ^ "_stub.ml"))));
      let docs = read_file (Filename.concat root "docs/DUCK-DB.md") in
      check "docs record phase 200 disposition" (contains docs "第二百阶段");
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      if !failures > 0 then exit 1
