(* cxu explorer panel: /cxu-explorer opens the in-TUI file
   panel (dialog select/prompt/confirm). Drives the plugin
   tui executable over its NDJSON protocol with dialog
   answers, like the host does. *)
let check name condition =
  if not condition then failwith ("FAIL: " ^ name)

let contains text needle =
  let n = String.length needle and m = String.length text in
  let rec go i =
    i + n <= m && (String.sub text i n = needle || go (i + 1))
  in
  n = 0 || go 0

let write path content =
  let oc = open_out path in
  output_string oc content;
  close_out oc

let () =
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth = 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 6
  in
  let plugin = Filename.concat repo "plugins/cxu" in
  check "build.sh"
    (Sys.command
       (Printf.sprintf "cd %s && ./build.sh >/dev/null 2>&1"
          (Filename.quote plugin))
     = 0);
  let root = Filename.temp_file "cxu-explorer-test" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Unix.mkdir (Filename.concat root "src") 0o755;
  write (Filename.concat root "src/main.ml") "let x = 1\n";
  write (Filename.concat root "README.md") "# hi\n";
  write (Filename.concat root ".hidden") "secret\n";
  Unix.putenv "CXU_EXPLORER_ROOT" root;
  let tui = Filename.concat plugin "tui" in
  let stdin, stdout, _stderr =
    Unix.open_process_full tui (Unix.environment ())
  in
  let send line =
    output_string stdout (line ^ "\n");
    flush stdout;
    input_line stdin
  in
  let ready = input_line stdin in
  check "ready cxu" (contains ready "\"cxu\"");
  check "slash cxu-explorer" (contains ready "cxu-explorer");
  check "no per-action slash"
    (not (contains ready "cxu-explorer-tree"));
  (* open panel: entries src(dir), README.md + actions *)
  let dialog =
    send {|{"type":"dispatch","id":"cxu-explorer"}|}
  in
  check "panel dialog" (contains dialog "\"kind\":\"select\"");
  check "tree shows src" (contains dialog "src");
  check "hidden off" (not (contains dialog ".hidden"));
  (* enter src *)
  let dialog = send {|{"type":"dialog_result","seq":1,"value":0}|} in
  check "expanded main.ml" (contains dialog "main.ml");
  (* up action is last: entries(1) + actions(4) -> index 4 *)
  let dialog = send {|{"type":"dialog_result","seq":2,"value":4}|} in
  check "back to root" (contains dialog "README.md");
  (* new file: entries(2) + action 0 -> index 2 *)
  let dialog = send {|{"type":"dialog_result","seq":3,"value":2}|} in
  check "new file prompt" (contains dialog "\"kind\":\"prompt\"");
  let dialog =
    send {|{"type":"dialog_result","seq":4,"value":"note.txt"}|}
  in
  check "created alert" (contains dialog "created file note.txt");
  check "file created"
    (Sys.file_exists (Filename.concat root "note.txt"));
  let dialog = send {|{"type":"dialog_result","seq":5,"value":null}|} in
  check "panel again" (contains dialog "note.txt");
  (* esc closes panel -> dispatch_result *)
  let result = send {|{"type":"dialog_result","seq":6,"value":null}|} in
  check "dispatch result" (contains result "dispatch_result");
  ignore (Unix.close_process_full (stdin, stdout, _stderr));
  print_endline "test_cxuexplorer ok"
