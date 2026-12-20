open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let () =
  (* slash namespace: /muse-* /mini-* enter, /opencode returns,
     original slash preserved *)
  check "mini-mode" (Ocmini_cmd.parse "/mini-mode" = Ocmini_cmd.Mode_switch "mini");
  check "muse-mode" (Ocmini_cmd.parse "/muse-mode" = Ocmini_cmd.Mode_switch "muse");
  check "opencode" (Ocmini_cmd.parse "/opencode" = Ocmini_cmd.Mode_switch "opencode");
  check "orig model" (Ocmini_cmd.parse "/models" = Ocmini_cmd.List_models);
  check "orig compact" (Ocmini_cmd.parse "/compact" = Ocmini_cmd.Compact);
  check "prompt" (Ocmini_cmd.parse "hello" = Ocmini_cmd.Prompt "hello");
  (* compile both plugins, dispatch mode requests *)
  let root = Filename.temp_file "museplugin" "" in
  Sys.remove root; Unix.mkdir root 0o755;
  let home = Filename.concat root "home" in
  Unix.mkdir home 0o755; Unix.putenv "HOME" home;
  let repo =
    let rec go dir depth =
      if Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
         && Sys.file_exists (Filename.concat dir "dune-project") then dir
      else if depth = 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in go (Sys.getcwd ()) 8
  in
  let build_plugin name common slash mode =
    let src = Filename.concat repo ("plugins/" ^ name) in
    let dir = Filename.concat root name in
    Unix.mkdir dir 0o755;
    let common_file = match common with Some f -> f | None -> "" in
    List.iter (fun part ->
      let command = Printf.sprintf
        "cp %s %s %s %s %s && cd %s && ocamlopt -thread -o %s unix.cmxa threads.cmxa json.ml plugin_sdk.ml %s %s"
        (Filename.quote (Filename.concat repo "lib/json.ml"))
        (Filename.quote (Filename.concat repo "lib/plugin_sdk.ml"))
        (if common_file = "" then "" else Filename.quote (Filename.concat src common_file))
        (Filename.quote (Filename.concat src (part ^ ".ml")))
        (Filename.quote dir) (Filename.quote dir)
        (Filename.quote (Filename.concat dir part))
        common_file (Filename.quote (part ^ ".ml")) in
      check ("compile " ^ name ^ " " ^ part) (Sys.command command = 0))
      [ "server"; "tui" ];
    match Tui_plugin_js.load dir with
    | Error message -> failwith ("tui load " ^ name ^ ": " ^ message)
    | Ok loaded ->
        check (name ^ " slash")
          (List.exists (fun (c : Tui_plugin_js.command) -> c.slash_name = Some slash) loaded.commands);
        check (name ^ " opencode slash")
          (List.exists (fun (c : Tui_plugin_js.command) -> c.slash_name = Some "opencode") loaded.commands);
        (match Tui_plugin_js.dispatch loaded ~id:slash () with
         | Ok _ -> check (name ^ " mode") (loaded.pending_mode = Some mode)
         | Error m -> failwith ("dispatch " ^ name ^ ": " ^ m));
        (match Tui_plugin_js.dispatch loaded ~id:"opencode" () with
         | Ok _ -> check (name ^ " back") (loaded.pending_mode = Some "opencode")
         | Error m -> failwith ("dispatch back " ^ name ^ ": " ^ m));
        Tui_plugin_js.deactivate loaded
  in
  build_plugin "muse-mode" (Some "muse_common.ml") "muse-mode" "muse";
  build_plugin "ocmini" None "mini-mode" "mini";
  print_endline "test_museplugin ok"
