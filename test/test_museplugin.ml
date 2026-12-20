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
  check "muse-status" (Ocmini_cmd.parse "/muse-status" = Ocmini_cmd.Muse_status);
  check "muse-memory" (Ocmini_cmd.parse "/muse-memory" = Ocmini_cmd.Muse_memory);
  check "muse-goals" (Ocmini_cmd.parse "/muse-goals" = Ocmini_cmd.Muse_goals);
  check "muse-settings" (Ocmini_cmd.parse "/muse-settings" = Ocmini_cmd.Muse_settings);
  check "muse-help" (Ocmini_cmd.parse "/muse-help" = Ocmini_cmd.Muse_help);
  check "muse-clear" (Ocmini_cmd.parse "/muse-clear" = Ocmini_cmd.Muse_clear);
  check "muse-remember"
    (Ocmini_cmd.parse "/muse-remember 喜欢简短回复"
     = Ocmini_cmd.Muse_remember "喜欢简短回复");
  check "muse-model"
    (Ocmini_cmd.parse "/muse-model ember" = Ocmini_cmd.Switch_model "ember");
  check "muse-cd"
    (Ocmini_cmd.parse "/muse-cd /tmp" = Ocmini_cmd.Switch_dir "/tmp");
  check "global session" (Muse_mode.global_session_id = "ses_muse");
  check "muse tools"
    (List.for_all
       (fun name -> List.mem name Muse_mode.names)
       [ "muse_status"; "muse_settings"; "muse_memory";
         "muse_remember"; "muse_goals" ]);
  (* compile both plugins, dispatch mode requests *)
  let root = Filename.temp_file "museplugin" "" in
  Sys.remove root; Unix.mkdir root 0o755;
  let home = Filename.concat root "home" in
  Unix.mkdir home 0o755; Unix.putenv "HOME" home;
  (* MEMORY/USER summaries: loaded, summarized, injected, appended *)
  let write path text =
    let oc = open_out path in output_string oc text; close_out oc in
  write (Filename.concat home "MEMORY.md")
    "# MEMORY\n\n- 偏好简短中文回复\n- 项目代号 alpha\n";
  write (Filename.concat home "USER.md") "# USER\n\n- 时区 Asia/Shanghai\n";
  let memory = Muse_mode.load_memory () in
  check "memory loaded" (Muse_mode.memory_loaded memory);
  check "memory summary"
    (Ocmini_error.contains memory.Muse_mode.memory_summary "偏好简短中文回复");
  check "user summary"
    (Ocmini_error.contains memory.Muse_mode.user_summary "Asia/Shanghai");
  let instruction = Muse_mode.instruction memory in
  check "instruction memory"
    (Ocmini_error.contains instruction "偏好简短中文回复"
     && Ocmini_error.contains instruction "muse_remember"
     && Ocmini_error.contains instruction "one global conversation");
  (match Muse_mode.remember "新偏好：先给结论" with
   | Ok path ->
       check "remember path" (path = Filename.concat home "MEMORY.md");
       let memory = Muse_mode.load_memory () in
       check "remember reload"
         (Ocmini_error.contains memory.Muse_mode.memory_summary "先给结论")
   | Error m -> failwith ("remember: " ^ m));
  check "header"
    (Ocmini_error.contains
       (Muse_mode.header_text ~provider:"opencode" ~model:"m"
          ~agent:"build" ~directory:"/tmp" ~messages:3 memory)
       "单一全局对话");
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
        (if name = "muse-mode" then begin
           List.iter
             (fun slash ->
               check ("muse slash " ^ slash)
                 (List.exists
                    (fun (c : Tui_plugin_js.command) ->
                      c.slash_name = Some slash)
                    loaded.commands);
               match Tui_plugin_js.dispatch loaded ~id:slash () with
               | Ok _ -> ()
               | Error m -> failwith ("dispatch " ^ slash ^ ": " ^ m))
             [ "muse-status"; "muse-memory"; "muse-help" ];
           match
             Tui_plugin_js.dispatch loaded ~id:"muse-remember"
               ~input:"插件记住这一条" ()
           with
           | Ok _ ->
               let memory = Muse_mode.load_memory () in
               check "plugin remember"
                 (Ocmini_error.contains
                    memory.Muse_mode.memory_summary "插件记住这一条")
           | Error m -> failwith ("dispatch muse-remember: " ^ m)
         end);
        (match Tui_plugin_js.dispatch loaded ~id:"opencode" () with
         | Ok _ -> check (name ^ " back") (loaded.pending_mode = Some "opencode")
         | Error m -> failwith ("dispatch back " ^ name ^ ": " ^ m));
        Tui_plugin_js.deactivate loaded
  in
  build_plugin "muse-mode" (Some "muse_common.ml") "muse-mode" "muse";
  build_plugin "ocmini" None "mini-mode" "mini";
  print_endline "test_museplugin ok"
