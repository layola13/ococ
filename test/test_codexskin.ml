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
       (* /codex-skin enters the Codex layout frontend: mode
          "codex" plus a layout.frontend descriptor. *)
       check "skin mode codex" (loaded.pending_mode = Some "codex");
       (match loaded.pending_layout with
        | Some (Json.Object fields) -> (
            match List.assoc_opt "frontend" fields with
            | Some descriptor -> (
                match Mini.layout_of_json descriptor with
                | Some layout ->
                    check "layout header codex"
                      (List.exists
                         (fun line -> contains line "Muse")
                         layout.Mini.header);
                    check "layout composer"
                      (layout.Mini.composer_prompt = "› ");
                    check "layout placeholder"
                      (layout.Mini.placeholder
                       = "Ask Codex to do anything");
                    check "layout exit slashes"
                      (List.mem "opencode" layout.Mini.exit_slashes
                       && List.mem "codex-skin"
                            layout.Mini.exit_slashes);
                    (* Host renders the descriptor generically:
                       header/composer/footer/entry prefixes. *)
                    let header =
                      Mini.layout_header_lines ~width:80 layout
                        ~model:"iceman-free" ~provider:"opencode"
                        ~agent:"build" ~directory:"/tmp/proj"
                        ~version:"2.5.1"
                    in
                    check "header renders directory"
                      (List.exists
                         (fun line -> contains line "/tmp/proj")
                         header);
                    check "header renders model"
                      (List.exists
                         (fun line ->
                           contains line "model: iceman-free")
                         header);
                    let user_lines =
                      Mini.layout_entry_lines ~width:80 ~mono:true
                        layout
                        { Mini.kind = Mini.User; text = "hello codex" }
                    in
                    check "user cell prefix"
                      (List.exists
                         (fun line ->
                           contains line "› hello codex")
                         user_lines);
                    let assistant_lines =
                      Mini.layout_entry_lines ~width:80 ~mono:true
                        layout
                        {
                          Mini.kind = Mini.Assistant;
                          text = "done";
                        }
                    in
                    check "assistant cell prefix"
                      (List.exists
                         (fun line -> contains line "• done")
                         assistant_lines);
                    let footer =
                      Mini.layout_footer_line ~width:80 layout
                        ~model:"iceman-free" ~provider:"opencode"
                        ~agent:"build" ~directory:"/tmp/proj"
                        ~version:"2.5.1" ~tokens:""
                    in
                    check "footer hints"
                      (contains footer "? for shortcuts");
                    check "footer model directory"
                      (contains footer "iceman-free · /tmp/proj")
                | None -> failwith "layout descriptor parse")
            | None -> failwith "expected layout.frontend")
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
