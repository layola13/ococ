open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  go 0

let () =
  let root = Filename.temp_file "codexskin" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let home = Filename.concat root "home" in
  Unix.mkdir home 0o755;
  Unix.putenv "HOME" home;
  Unix.putenv "XDG_CONFIG_HOME" (Filename.concat home ".config");
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth = 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 8
  in
  let plugin_src = Filename.concat repo "plugins/codex-skin" in
  let plugin_dir = Filename.concat root "codex-skin" in
  Unix.mkdir plugin_dir 0o755;
  let compile part =
    let command =
      Printf.sprintf
        "cp %s %s %s %s %s && cd %s && ocamlopt -thread -o %s unix.cmxa threads.cmxa json.ml plugin_sdk.ml codex_skin_common.ml %s"
        (Filename.quote (Filename.concat repo "lib/json.ml"))
        (Filename.quote (Filename.concat repo "lib/plugin_sdk.ml"))
        (Filename.quote (Filename.concat plugin_src "codex_skin_common.ml"))
        (Filename.quote (Filename.concat plugin_src (part ^ ".ml")))
        (Filename.quote plugin_dir)
        (Filename.quote plugin_dir)
        (Filename.quote (Filename.concat plugin_dir part))
        (Filename.quote (part ^ ".ml"))
    in
    check ("compile " ^ part) (Sys.command command = 0)
  in
  compile "server";
  compile "tui";
  compile "frontend";
  let theme_document = ref Json.Null in
  (* TUI part: /codex-prompt and /codex-skin toggles + theme. *)
  (match Tui_plugin_js.load plugin_dir with
   | Error message -> failwith ("tui load: " ^ message)
   | Ok loaded ->
       check "tui id" (loaded.plugin_id = "codex-skin.tui");
       check "slash commands"
         (List.exists
            (fun (c : Tui_plugin_js.command) ->
              c.slash_name = Some "codex-skin")
            loaded.commands
         && List.exists
              (fun (c : Tui_plugin_js.command) ->
                c.slash_name = Some "codex-prompt")
              loaded.commands);
       (match Tui_plugin_js.dispatch loaded ~id:"codex-prompt" () with
        | Ok toasts ->
            check "prompt on toast"
              (List.exists
                 (fun (t : Tui_plugin_js.toast) ->
                   contains t.message "Codex prompt on")
                 toasts)
        | Error message -> failwith ("dispatch prompt: " ^ message));
       (match Tui_plugin_js.dispatch loaded ~id:"codex-skin" () with
        | Ok _ -> (
            match loaded.pending_theme with
            | Some (Json.Object fields) ->
                check "theme name codex"
                  (List.assoc_opt "name" fields
                   = Some (Json.String "codex"));
                check "theme document present"
                  (List.mem_assoc "document" fields);
                theme_document :=
                  Option.value (List.assoc_opt "document" fields)
                    ~default:Json.Null
            | _ -> failwith "expected theme request")
        | Error message -> failwith ("dispatch skin: " ^ message));
       (* /codex-skin enters the plugin's own frontend renderer
          process (no host descriptor): mode "codex" plus
          layout.frontendRenderer pointing at the plugin's
          frontend executable. *)
       check "skin mode codex" (loaded.pending_mode = Some "codex");
       (match loaded.pending_layout with
        | Some (Json.Object fields) -> (
            match List.assoc_opt "frontendRenderer" fields with
            | Some (Json.String path) ->
                check "renderer is plugin frontend"
                  (Filename.basename path = "frontend");
                (match Frontend_plugin.spawn (Filename.concat plugin_dir "frontend") with
                 | None -> failwith "frontend spawn"
                 | Some renderer ->
                     check "renderer name" (renderer.Frontend_plugin.name = "codex");
                     check "renderer exit slashes"
                       (List.mem "opencode" renderer.Frontend_plugin.exit_slashes);
                     let frame =
                       Frontend_plugin.frame renderer ~width:80 ~height:24
                         ~settled:[ ("user", "hello codex", ""); ("assistant", "done", "") ]
                         ~live:[]
                         ~state_fields:
                           [
                             ("input", Json.String "");
                             ("cursor", Json.Number "0");
                             ("model", Json.String "iceman-free");
                             ("provider", Json.String "opencode");
                             ("agent", Json.String "build");
                             ("directory", Json.String "/tmp/proj");
                             ("version", Json.String "2.5.1");
                             ("tokens", Json.String "");
                             ("running", Json.Bool false);
                             ("notice", Json.String "");
                             ("pending", Json.Number "0");
                             ("shell", Json.Bool false);
                             ("exitArmed", Json.Bool false);
                             ("now", Json.Number "1000.0");
                           ]
                     in
                     (match frame with
                      | None -> failwith "frontend frame"
                      | Some frame ->
                          let settled = String.concat "\n" frame.Frontend_plugin.settled in
                          let footer = String.concat "\n" frame.Frontend_plugin.footer in
                          check "header codex" (contains settled ">_ ");
                          check "header title" (contains settled "OpenAI Codex");
                          check "header directory" (contains settled "/tmp/proj");
                          check "user cell" (contains settled "hello codex");
                          check "assistant cell" (contains settled "done");
                          check "composer placeholder"
                            (contains footer "Ask Codex to do anything");
                          check "footer hints" (contains footer "for shortcuts");
                          check "footer statusline" (contains footer "iceman-free"));
                     (* parity2 cells: exec continuations,
                        exploring aggregation, plan, patch,
                        pending preview, context-left, pager *)
                     let frame2 =
                       Frontend_plugin.frame renderer ~width:80
                         ~height:24
                         ~settled:
                           [
                             ("user", "hello codex", "");
                             ("assistant", "done", "");
                             ( "tool",
                               "shell\nline1\nline2\nline3\nline4",
                               "{\"command\":\"echo one\\necho two\\necho three\\necho four\"}" );
                             ("tool", "read", "{\"filePath\":\"a.ml\"}");
                             ("tool", "read", "{\"filePath\":\"b.ml\"}");
                             ( "tool",
                               "grep",
                               "{\"pattern\":\"shimmer\",\"path\":\"src\"}" );
                             ( "tool",
                               "todowrite",
                               "{\"todos\":[{\"content\":\"step one\",\"status\":\"completed\"},{\"content\":\"step two\",\"status\":\"in_progress\"}]}" );
                             ( "tool",
                               "edit",
                               "{\"filePath\":\"x.ml\",\"diff\":\"-before\\n+after\"}" );
                           ]
                         ~live:[]
                         ~state_fields:
                           [
                             ("input", Json.String "");
                             ("cursor", Json.Number "0");
                             ("model", Json.String "iceman-free");
                             ("provider", Json.String "opencode");
                             ("agent", Json.String "build");
                             ("directory", Json.String "/tmp/proj");
                             ("version", Json.String "2.5.1");
                             ("tokens", Json.String "");
                             ("running", Json.Bool false);
                             ("notice", Json.String "");
                             ("pending", Json.Number "1");
                             ( "pendingTexts",
                               Json.Array
                                 [
                                   Json.Object
                                     [
                                       ("text", Json.String "queued hello");
                                       ("delivery", Json.String "queue");
                                     ];
                                 ] );
                             ("contextUsed", Json.Number "62000");
                             ("contextLimit", Json.Number "112000");
                             ("shell", Json.Bool false);
                             ("exitArmed", Json.Bool false);
                             ("now", Json.Number "1001.0");
                           ]
                     in
                     (match frame2 with
                      | None -> failwith "parity frame"
                      | Some frame ->
                          let settled =
                            String.concat "\n" frame.Frontend_plugin.settled
                          in
                          let footer =
                            String.concat "\n" frame.Frontend_plugin.footer
                          in
                          check "exec Ran" (contains settled "Ran" && contains settled "echo one");
                          check "exec continuation"
                            (contains settled "│ echo two");
                          check "exec continuation cap"
                            (contains settled "… +1 line");
                          check "exec output preview"
                            (contains settled "└ line1");
                          check "exec output truncation"
                            (contains settled "+1 line (⌃t to view transcript)");
                          check "explored" (contains settled "Explored");
                          check "explored reads merged"
                            (contains settled "Read" && contains settled "a.ml"
                             && contains settled "b.ml");
                          check "explored search"
                            (contains settled "Search" && contains settled "shimmer");
                          check "plan" (contains settled "Updated Plan");
                          check "plan completed" (contains settled "✔");
                          check "plan in progress" (contains settled "□");
                          check "patch" (contains settled "Edited");
                          check "patch counts"
                            (contains settled "+1" && contains settled "-1");
                          check "pending preview"
                            (contains footer "Queued follow-up inputs"
                             && contains footer "↳"
                             && contains footer "queued hello");
                          check "context left"
                            (contains footer "50% context left"));
                     (* transcript pager modal *)
                     check "pager opens modal"
                       (Frontend_plugin.key renderer "ctrl+t" = Some "modal"
                        && renderer.Frontend_plugin.modal);
                     ignore (Frontend_plugin.key renderer "home");
                     let pager_frame =
                       Frontend_plugin.frame renderer ~width:80
                         ~height:24
                         ~settled:
                           [
                             ("user", "hello codex", "");
                             ("assistant", "done", "");
                             ("tool", "shell", "{}");
                             ("tool", "read", "{}");
                             ("tool", "read", "{}");
                             ("tool", "grep", "{}");
                             ("tool", "todowrite", "{}");
                             ("tool", "edit", "{}");
                           ]
                         ~live:[]
                         ~state_fields:
                           [
                             ("input", Json.String "");
                             ("model", Json.String "iceman-free");
                             ("directory", Json.String "/tmp/proj");
                             ("version", Json.String "2.5.1");
                             ("running", Json.Bool false);
                             ("pending", Json.Number "0");
                             ("now", Json.Number "1002.0");
                           ]
                     in
                     (match pager_frame with
                      | None -> failwith "pager frame"
                      | Some frame ->
                          let footer =
                            String.concat "\n" frame.Frontend_plugin.footer
                          in
                          check "pager title"
                            (contains footer "T R A N S C R I P T");
                          check "pager scrolled status"
                            (contains footer "latest");
                          check "pager body has history"
                            (contains footer "hello codex"));
                     ignore (Frontend_plugin.key renderer "up");
                     check "pager closes"
                       (Frontend_plugin.key renderer "q" = Some "unmodal"
                        && not renderer.Frontend_plugin.modal);
                     Frontend_plugin.close renderer)
            | _ -> failwith "expected layout.frontendRenderer")
        | _ -> failwith "expected layout request");
       (match Tui_plugin_js.dispatch loaded ~id:"codex-off" () with
        | Ok _ ->
            check "theme restore"
              (loaded.pending_theme
               = Some
                   (Json.Object [ ("restore", Json.Bool true) ]));
            check "skin mode opencode"
              (loaded.pending_mode = Some "opencode")
        | Error message -> failwith ("dispatch skin off: " ^ message));
       Tui_plugin_js.deactivate loaded);
  (* Server part through real wiring: context hook rewrites
     system + tool descriptions while prompt toggle is on. *)
  let wiring =
    Plugin_wiring.load
      {
        Plugin_wiring.items =
          [
            {
              Plugin_wiring.target = plugin_dir;
              options = [];
              kind = Plugin_wiring.Configured;
              name = None;
            };
          ];
        diagnostics = [];
      }
  in
  check "context hook registered"
    (Plugin_wiring.has_hook_point wiring ~domain:"session" ~name:"context");
  let event =
    Json.Object
      [
        ("sessionID", Json.String "ses_test");
        ("agent", Json.String "build");
        ("system", Json.Array [ Json.String "original system" ]);
        ( "tools",
          Json.Array
            [
              Json.Object
                [
                  ("name", Json.String "shell");
                  ("description", Json.String "original shell");
                ];
              Json.Object
                [
                  ("name", Json.String "read");
                  ("description", Json.String "original read");
                ];
            ] );
      ]
  in
  (match
     Plugin_wiring.trigger wiring ~domain:"session" ~name:"context" event
   with
   | Error message -> failwith ("context hook: " ^ message)
   | Ok edited -> (
       match Json.find "system" edited with
       | Some (Json.Array [ Json.String system ]) ->
           check "codex system prompt" (contains system "You are Codex");
           check "original replaced"
             (not (contains system "original system"))
       | _ -> failwith "system shape");
       match Json.find "tools" edited with
       | Some (Json.Array tools) ->
           let description name =
             List.find_map
               (fun item ->
                 match
                   (Json.find "name" item, Json.find "description" item)
                 with
                 | Some (Json.String n), Some (Json.String d) when n = name ->
                     Some d
                 | _ -> None)
               tools
           in
           check "shell description rewritten"
             (match description "shell" with
              | Some d -> contains d "Runs a command in a shell"
              | None -> false);
           check "read description rewritten"
             (match description "read" with
              | Some d -> contains d "line numbers"
              | None -> false)
       | _ -> failwith "tools shape");
  Plugin_wiring.shutdown wiring;
  (* Host override plumbing: edited descriptions reach model_tools. *)
  Tool_loop.set_description_overrides
    [ ("read", "codex-style read description") ];
  let tools = Runner_provider.model_tools ~execute_denied:true () in
  check "override reaches request tools"
    (List.exists
       (fun (tool : Provider_openai.tool) ->
         tool.name = "read"
         && tool.description = "codex-style read description")
       tools);
  Tool_loop.set_description_overrides [];
  (* Theme document resolves through the host registry. *)
  let document = !theme_document in
  let registry =
    Tui_themes.register_custom_theme Tui_themes.empty_registry "codex"
      document
  in
  check "codex theme resolves"
    (match Tui_themes.resolve registry "codex" Tui_theme.Dark with
     | Ok _ -> true
     | Error _ -> false);
  print_endline "test_codexskin ok"
