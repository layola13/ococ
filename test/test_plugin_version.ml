(* Plugin package VERSION/manifest convention: package.sh
   writes <plugin>/VERSION + manifest.json; the host reader
   Plugin_ocaml.read_version returns the trimmed version and
   None for missing/empty files (older packages). *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("test_plugin_version: " ^ name)

let write path content =
  let channel = open_out_bin path in
  output_string channel content;
  close_out channel

let () =
  let dir =
    let base = Filename.temp_file "ococ-plugin-version" "" in
    Sys.remove base;
    Unix.mkdir base 0o700;
    base
  in
  check "missing VERSION is None"
    (Plugin_ocaml.read_version dir = None);
  write (Filename.concat dir "VERSION") "0.1.205\n";
  check "VERSION read back trimmed"
    (Plugin_ocaml.read_version dir = Some "0.1.205");
  write (Filename.concat dir "VERSION") "  \n";
  check "empty VERSION is None"
    (Plugin_ocaml.read_version dir = None);
  (* plugin list VERSION column: a local plugin directory with
     a VERSION file shows the real package version; without
     one it keeps the original "local" wording. *)
  let local_info =
    {
      Plugin.id = Some "cxu";
      source = Plugin.Local dir;
      features = Plugin.no_features;
      state = Plugin.Active;
    }
  in
  let contains haystack needle =
    let n = String.length needle and h = String.length haystack in
    let rec go i =
      i + n <= h && (String.sub haystack i n = needle || go (i + 1))
    in
    go 0
  in
  check "list shows local without VERSION"
    (contains (Plugin.format_list [ local_info ] []) "local");
  write (Filename.concat dir "VERSION") "0.1.205\n";
  check "list shows VERSION file version"
    (contains (Plugin.format_list [ local_info ] []) "0.1.205");
  (* the five shipped plugins' package.sh must write both
     identity files into the staged package root *)
  let root =
    match Sys.getenv_opt "OCOC_REPO_ROOT" with
    | Some root -> root
    | None -> Sys.getcwd ()
  in
  List.iter
    (fun name ->
      let script =
        Filename.concat root
          (Filename.concat "plugins" (Filename.concat name "package.sh"))
      in
      if Sys.file_exists script then begin
        let channel = open_in_bin script in
        let content =
          really_input_string channel (in_channel_length channel)
        in
        close_in channel;
        let contains needle =
          let n = String.length needle and h = String.length content in
          let rec go i =
            i + n <= h && (String.sub content i n = needle || go (i + 1))
          in
          go 0
        in
        check (name ^ " package.sh writes VERSION")
          (contains ("/" ^ name ^ "/VERSION"));
        check (name ^ " package.sh writes manifest.json")
          (contains ("/" ^ name ^ "/manifest.json"))
      end)
    [ "cxu"; "cxu-savmtool"; "swarm"; "savm-safe"; "priten-rule" ];
  print_endline "test_plugin_version: ok"
