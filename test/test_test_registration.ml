(* Test registration gate: every test/test_*.ml file must be
   registered in test/dune (names ...), and every registered
   name must have its file. Four tests sat unregistered
   (test_cxu_gitplugin, test_ocamlfetch, test_sqhttp,
   test_sqprobe) while GAP-AUDIT still named two long-registered
   ones; this gate makes that drift fail loudly instead.
   Repo root: $OCOC_REPO_ROOT, else cwd (same convention as
   test_plugin_version); skips when test/dune is not found,
   e.g. running from the build directory without the env. *)

let check name condition =
  if not condition then failwith ("FAIL: " ^ name)

let read_all path =
  let channel = open_in_bin path in
  let content =
    really_input_string channel (in_channel_length channel)
  in
  close_in channel;
  content

let is_name_char c =
  (c >= 'a' && c <= 'z')
  || (c >= '0' && c <= '9')
  || c = '_'

(* All test_* tokens in test/dune, in order, duplicates kept. *)
let dune_names content =
  let n = String.length content in
  let rec go i acc =
    if i >= n then List.rev acc
    else if
      i + 5 <= n
      && String.sub content i 5 = "test_"
      && (i = 0 || not (is_name_char content.[i - 1]))
    then begin
      let j = ref (i + 5) in
      while !j < n && is_name_char content.[!j] do
        incr j
      done;
      go !j (String.sub content i (!j - i) :: acc)
    end
    else go (i + 1) acc
  in
  go 0 []

(* Repo root: $OCOC_REPO_ROOT, else walk up from cwd (dune
   runtest runs tests under _build/default/test) to the first
   directory holding both dune-project and test/dune. *)
let find_root () =
  match Sys.getenv_opt "OCOC_REPO_ROOT" with
  | Some root -> root
  | None ->
      let rec go dir depth =
        if
          Sys.file_exists (Filename.concat dir "dune-project")
          && Sys.file_exists
               (Filename.concat (Filename.concat dir "test") "dune")
        then dir
        else if depth <= 0 then Sys.getcwd ()
        else
          let parent = Filename.dirname dir in
          if parent = dir then Sys.getcwd () else go parent (depth - 1)
      in
      go (Sys.getcwd ()) 8

let () =
  let root = find_root () in
  let test_dir = Filename.concat root "test" in
  let dune_path = Filename.concat test_dir "dune" in
  if not (Sys.file_exists dune_path) then
    print_endline
      "test_test_registration: test/dune not found, skipping"
  else begin
    let files =
      Sys.readdir test_dir |> Array.to_list
      |> List.filter (fun name ->
             String.length name > 8
             && String.sub name 0 5 = "test_"
             && Filename.check_suffix name ".ml")
      |> List.map (fun name -> Filename.chop_suffix name ".ml")
      |> List.sort String.compare
    in
    let names = dune_names (read_all dune_path) in
    let sorted_names = List.sort String.compare names in
    check "no duplicate registrations"
      (List.length names = List.length sorted_names
       && sorted_names
          = (let rec dedup = function
               | a :: (b :: _ as rest) ->
                   if a = b then dedup rest else a :: dedup rest
               | other -> other
             in
             dedup sorted_names));
    List.iter
      (fun file ->
        check (file ^ " registered in test/dune")
          (List.mem file names))
      files;
    List.iter
      (fun name ->
        check (name ^ " has test/" ^ name ^ ".ml")
          (List.mem name files))
      names;
    Printf.printf
      "test_test_registration: ok (%d files, %d registered)\n"
      (List.length files) (List.length names)
  end
