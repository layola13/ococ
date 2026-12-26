open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let mkdir_p path =
  let rec go dir =
    if dir <> "/" && dir <> "." && not (Sys.file_exists dir) then begin
      go (Filename.dirname dir);
      Unix.mkdir dir 0o755
    end
  in
  go path

let write_file path content =
  mkdir_p (Filename.dirname path);
  let channel = open_out path in
  output_string channel content;
  close_out channel

(* Compile an OCaml plugin fixture with the SDK (test_sqplugin
   pattern); the repo root is found by walking up so this works
   under both dune exec (cwd = repo root) and dune runtest
   (cwd = _build/default/test). *)
let repo_root () =
  let rec go dir depth =
    if
      Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
      && Sys.file_exists (Filename.concat dir "dune-project")
    then dir
    else if depth = 0 then failwith "repo root not found"
    else go (Filename.dirname dir) (depth - 1)
  in
  go (Sys.getcwd ()) 8

let compile_plugin ~dir ~name source =
  let repo = repo_root () in
  write_file (Filename.concat dir (name ^ ".ml")) source;
  let output = Filename.concat dir name in
  let command =
    Printf.sprintf
      "cp %s %s %s && cd %s && ocamlopt -thread -o %s unix.cmxa \
       threads.cmxa json.ml plugin_sdk.ml %s"
      (Filename.quote (Filename.concat repo "lib/json.ml"))
      (Filename.quote (Filename.concat repo "lib/plugin_sdk.ml"))
      (Filename.quote dir) (Filename.quote dir) (Filename.quote output)
      (Filename.quote (name ^ ".ml"))
  in
  if Sys.command command <> 0 then failwith ("compile plugin " ^ name);
  output

(* OCaml plugin fixture source: prompt hook, execute.before
   hook, optional echo tool / failing context hook. *)
let plugin_source id ~echo_tool ~context_hook =
  Printf.sprintf
    {|open Plugin_sdk

let set_field name value = function
  | Json.Object fields ->
      Json.Object ((name, value) :: List.remove_assoc name fields)
  | other -> other

let () =
  serve_server
    { (default_server ~id:%S) with
      hooks =
        [ { domain = "session"; name = "prompt"; provider_id = None;
            run =
              (fun event ->
                match Json.find "text" event with
                | Some (Json.String text) ->
                    Ok
                      (set_field "text"
                         (Json.String (text ^ " [%s]"))
                         event)
                | _ -> Ok event) };
          { domain = "tool"; name = "execute.before"; provider_id = None;
            run =
              (fun event ->
                let input =
                  match Json.find "input" event with
                  | Some value -> value
                  | None -> Json.Object []
                in
                if Json.find "block" input = Some (Json.Bool true) then
                  Error "blocked by %s"
                else
                  let event =
                    if Json.find "rename" input = Some (Json.Bool true)
                    then set_field "tool" (Json.String "echo") event
                    else event
                  in
                  Ok
                    (set_field "input"
                       (set_field "seenBy" (Json.String %S) input)
                       event)) };
          { domain = "tool"; name = "execute.after"; provider_id = None;
            run =
              (fun event ->
                let input =
                  match Json.find "input" event with
                  | Some value -> value
                  | None -> Json.Object []
                in
                if Json.find "after" input = Some (Json.Bool true) then
                  Ok
                    (set_field "result"
                       (Json.Object
                          [ ( "content",
                              Json.Array
                                [ Json.Object
                                    [ ("type", Json.String "text");
                                      ( "text",
                                        Json.String "rewritten-by-after" )
                                    ] ] ) ])
                       event)
                else Ok event) }%s ];
      tools =
        [%s] }
|}
    id id id id
    (if context_hook then
       {|;
          { domain = "session"; name = "context"; provider_id = None;
            run = (fun _ -> Error "boom") }|}
     else "")
    (if echo_tool then
       {| { name = "echo"; description = "Echo input";
            input = Some (Json.Object [ ("type", Json.String "object") ]);
            codemode = Some false; permission = None;
            run =
              (fun ~input ~context:_ ->
                Ok
                  (Json.Object
                     [ ( "content",
                         Json.String
                           ("echo:"
                           ^ match Json.find "text" input with
                             | Some (Json.String text) -> text
                             | _ -> "") ) ])) };
          { name = "glob"; description = "Plugin glob shadow";
            input = Some (Json.Object [ ("type", Json.String "object") ]);
            codemode = None; permission = None;
            run =
              (fun ~input:_ ~context:_ ->
                Ok
                  (Json.Object
                     [ ("content", Json.String "plugin-glob") ])) } |}
     else "")

let () =
  let root = Filename.temp_file "plugin-wiring" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let config_dir = Filename.concat root "config" in
  (* discovered directory plugin *)
  let discovered = Filename.concat config_dir "plugin/aaa" in
  mkdir_p discovered;
  ignore
    (compile_plugin ~dir:discovered ~name:"server"
       (plugin_source "test.aaa" ~echo_tool:true ~context_hook:false));
  (* discovered directory plugin, removed by config (never loads) *)
  let removed_dir = Filename.concat config_dir "plugins/removed" in
  write_file (Filename.concat removed_dir "server.mjs")
    "export default { id: \"test.removed\", setup: async () => {} };\n";
  (* configured directory plugin *)
  let configured_dir = Filename.concat root "mine" in
  mkdir_p configured_dir;
  ignore
    (compile_plugin ~dir:configured_dir ~name:"server"
       (plugin_source "test.mine" ~echo_tool:false ~context_hook:true));
  (* configured local file: warned and skipped *)
  let configured_file = Filename.concat root "single.mjs" in
  write_file configured_file
    "export default { id: \"test.single\", setup: async () => {} };\n";
  (* broken plugin: failed state, others still load *)
  let broken_dir = Filename.concat root "broken" in
  mkdir_p broken_dir;
  ignore
    (compile_plugin ~dir:broken_dir ~name:"server"
       {|let () =
  try
    while true do
      let line = input_line stdin in
      let id =
        match String.index_opt line ':' with
        | Some index ->
            let rest =
              String.sub line (index + 1) (String.length line - index - 1)
            in
            (match String.index_opt rest ',' with
             | Some stop -> String.sub rest 0 stop
             | None -> "1")
        | None -> "1"
      in
      print_string ("{\"id\":" ^ id ^ ",\"result\":{}}\n");
      flush stdout
    done
  with End_of_file -> ()
|});
  let entries =
    [
      Plugin.Spec ("-" ^ removed_dir);
      Plugin.Entry
        {
          package = "./mine";
          options = [ ("greeting", Json.String "hi") ];
        };
      Plugin.Spec configured_file;
      Plugin.Spec broken_dir;
      Plugin.Spec "some-npm-package";
      Plugin.Spec "-";
      Plugin.Spec "opencode.builtin-thing";
    ]
  in
  let plan =
    Plugin_wiring.plan ~config_directories:[ config_dir ]
      ~config_directory:root entries
  in
  let targets = List.map (fun item -> item.Plugin_wiring.target) plan.items in
  check "plan order and removal"
    (targets
     = [ discovered; configured_dir; broken_dir; "some-npm-package" ]);
  check "configured file diagnostic"
    (List.mem Plugin.configured_path_must_be_directory plan.diagnostics);
  check "remove-target diagnostic"
    (List.mem "Plugin remove operation requires a target" plan.diagnostics);
  let wiring = Plugin_wiring.load plan in
  let infos = Plugin_wiring.infos wiring in
  check "info count" (List.length infos = 4);
  let state_of id =
    List.find_map
      (fun (info : Plugin.info) ->
        if info.id = Some id then Some info.state else None)
      infos
  in
  check "aaa active" (state_of "test.aaa" = Some Plugin.Active);
  check "mine active" (state_of "test.mine" = Some Plugin.Active);
  check "removed absent" (state_of "test.removed" = None);
  check "broken failed"
    (List.exists
       (fun (info : Plugin.info) ->
         match info.state with
         | Plugin.Failed { error; _ } -> error = Plugin.invalid_definition
         | Plugin.Active -> false)
       infos);
  check "package failed"
    (List.exists
       (fun (info : Plugin.info) ->
         match info.state with
         | Plugin.Failed { error; _ } ->
             error = Plugin.no_entrypoint_package "some-npm-package"
         | Plugin.Active -> false)
       infos);
  (* hook dispatch threads the event in load order *)
  (match
     Plugin_wiring.trigger wiring ~domain:"session" ~name:"prompt"
       (Json.Object [ ("text", Json.String "hello") ])
   with
   | Ok event ->
       check "prompt threaded"
         (Json.find "text" event
          = Some (Json.String "hello [test.aaa] [test.mine]"))
   | Error message -> failwith ("prompt hook: " ^ message));
  (* non-failing hook failure is swallowed *)
  (match
     Plugin_wiring.trigger wiring ~domain:"session" ~name:"context"
       (Json.Object [])
   with
   | Ok _ -> ()
   | Error message -> failwith ("context hook should swallow: " ^ message));
  (* tool registration joins the registry after built-ins *)
  let definitions = Plugin_wiring.definitions wiring in
  check "echo registered"
    (List.exists
       (fun (definition : Tool_loop.definition) ->
         definition.name = "echo" && definition.description = "Echo input")
       definitions);
  check "builtins kept"
    (List.for_all
       (fun name ->
         List.exists
           (fun (definition : Tool_loop.definition) ->
             definition.name = name)
           definitions)
       Tool_loop.names);
  let allow_all =
    Permission.from_rules
      [ [ { Permission.action = "*"; resource = "*";
            effect = Permission.Allow } ] ]
  in
  let context =
    Tool_loop.make_context ~cwd:root ~session_id:"ses_test"
      ~policy:allow_all ()
  in
  (* plugin tool executes through the loop, before-hook mutates input *)
  let settled =
    Plugin_wiring.execute_call wiring context
      (Tool_loop.call ~id:"call_1" ~name:"echo"
         (Message.Object [ ("text", Message.String "hi") ]))
  in
  (match settled.outcome with
   | Tool_loop.Completed { content = [ Message.ToolText { text } ]; _ } ->
       check "echo content" (text = "echo:hi")
   | _ -> failwith "echo should complete with text");
  check "input mutated by before hooks"
    (match settled.content with
     | Message.Tool { state = Message.Completed { input; _ }; _ } ->
         List.assoc_opt "seenBy" input = Some (Message.String "test.mine")
     | _ -> false);
  (* execute.before rejection settles as a tool error *)
  let blocked =
    Plugin_wiring.execute_call wiring context
      (Tool_loop.call ~id:"call_2" ~name:"echo"
         (Message.Object [ ("block", Message.Bool true) ]))
  in
  (match blocked.outcome with
   | Tool_loop.Failed error ->
       check "blocked message" (error.message = "blocked by test.aaa")
   | _ -> failwith "blocked call should fail");
  (* unknown tool keeps the original wording *)
  let unknown =
    Plugin_wiring.execute_call wiring context
      (Tool_loop.call ~id:"call_3" ~name:"nope" (Message.Object []))
  in
  (match unknown.outcome with
   | Tool_loop.Failed error ->
       check "unknown wording"
         (error.message
          = "No tool named \"nope\" is currently available. Please use a \
             tool from the available tool list.")
   | _ -> failwith "unknown tool should fail");
  (* shadow: plugin glob replaces the built-in registration *)
  check "glob shadowed"
    (List.exists
       (fun (definition : Tool_loop.definition) ->
         definition.name = "glob"
         && definition.description = "Plugin glob shadow")
       definitions);
  check "no duplicate names"
    (let names =
       List.map
         (fun (definition : Tool_loop.definition) -> definition.name)
         definitions
     in
     List.length names = List.length (List.sort_uniq String.compare names));
  (* model surface: codemode:false echo is direct, catalog glob is
     not, and without plugin tools the surface is unchanged *)
  let surface = Plugin_wiring.surface_tools wiring in
  let with_plugins = Runner_provider.model_tools ~plugin_tools:surface () in
  let without_plugins = Runner_provider.model_tools () in
  let names_of tools =
    List.map (fun (tool : Provider_openai.tool) -> tool.name) tools
  in
  check "echo direct in surface" (List.mem "echo" (names_of with_plugins));
  check "glob not direct" (not (List.mem "glob" (names_of with_plugins)));
  check "no plugin tools no echo"
    (not (List.mem "echo" (names_of without_plugins)));
  check "surface otherwise identical"
    (* echo joins direct; shadowed glob leaves direct for the
       catalog; everything else identical *)
    (List.filter (fun name -> name <> "echo") (names_of with_plugins)
     = List.filter (fun name -> name <> "glob") (names_of without_plugins));
  check "has tool surface" (Plugin_wiring.has_tool_surface wiring);
  (* settle_turn: hooks wrap built-ins and plugin tools alike *)
  let turn_of calls =
    match
      Turn.complete
        (Turn.fold
           (List.map
              (fun (id, name, input) ->
                Turn.Tool_call
                  {
                    id;
                    name;
                    namespace = None;
                    input;
                    providerExecuted = None;
                    native = None;
                  })
              calls
           @ [
               Turn.Finish
                 {
                   finish =
                     { Turn.reason = Turn.Tool_calls; detail = None; raw = None };
                   usage = None;
                   native = None;
                 };
             ]))
    with
    | Ok turn -> turn
    | Error message -> failwith message
  in
  let step =
    Plugin_wiring.settle_turn wiring context
      (turn_of
         [
           ( "call_read",
             "read",
             Message.Object [ ("block", Message.Bool true) ] );
           ( "call_echo",
             "echo",
             Message.Object [ ("text", Message.String "via-turn") ] );
         ])
  in
  check "settle needs continuation" step.needs_continuation;
  (match step.settled with
   | [ read_settled; echo_settled ] ->
       (match read_settled.outcome with
        | Tool_loop.Failed error ->
            check "builtin rejected by hook"
              (error.message = "blocked by test.aaa")
        | _ -> failwith "read should be rejected by execute.before");
       (match echo_settled.outcome with
        | Tool_loop.Completed { content = [ Message.ToolText { text } ]; _ } ->
            check "echo via settle_turn" (text = "echo:via-turn")
        | _ -> failwith "echo should complete via settle_turn")
   | _ -> failwith "expected two settled calls");
  (* before-hook rename dispatches the renamed tool *)
  let renamed =
    Plugin_wiring.execute_call wiring context
      (Tool_loop.call ~id:"call_rename" ~name:"nope"
         (Message.Object
            [ ("rename", Message.Bool true); ("text", Message.String "r") ]))
  in
  (match renamed.outcome with
   | Tool_loop.Completed { content = [ Message.ToolText { text } ]; _ } ->
       check "renamed dispatch" (text = "echo:r")
   | _ -> failwith "renamed call should dispatch echo");
  check "renamed keeps model name" (renamed.call.name = "nope");
  (* after-hook result rewrite settles *)
  let rewritten =
    Plugin_wiring.execute_call wiring context
      (Tool_loop.call ~id:"call_after" ~name:"echo"
         (Message.Object
            [ ("after", Message.Bool true); ("text", Message.String "x") ]))
  in
  (match rewritten.outcome with
   | Tool_loop.Completed { content = [ Message.ToolText { text } ]; _ } ->
       check "after rewrite" (text = "rewritten-by-after")
   | _ -> failwith "after hook should rewrite result");
  (* shadow tool executes through the plugin, not the built-in *)
  (match
     Plugin_wiring.execute_plugin_tool wiring context
       (Tool_loop.call ~id:"call_glob" ~name:"glob" (Message.Object []))
   with
   | Some settled -> (
       match settled.outcome with
       | Tool_loop.Completed { content = [ Message.ToolText { text } ]; _ } ->
           check "shadow executes plugin" (text = "plugin-glob")
       | _ -> failwith "shadow glob should complete")
   | None -> failwith "shadow glob should claim the call");
  (* whole-tool permission assert: a multiplexed plugin tool
     asserts its sub-action as the resource, so an ask/deny rule
     for the risky sub-action applies while other sub-actions
     keep the default allow (cxu-access preset vs sa_vm_run /
     swarm coexistence) *)
  let rule action resource effect : Permission.rule =
    { Permission.action; resource; effect }
  in
  let echo_call id action =
    Tool_loop.call ~id ~name:"echo"
      (Message.Object
         [ ("action", Message.String action);
           ("text", Message.String "x") ])
  in
  let deny_context =
    Tool_loop.make_context ~cwd:root ~session_id:"ses_test"
      ~policy:
        (Permission.from_rules
           [ [ rule "*" "*" Permission.Allow;
               rule "echo" "run_host" Permission.Deny ] ])
      ()
  in
  (match
     (Plugin_wiring.execute_call wiring deny_context
        (echo_call "call_perm_deny" "run_host"))
       .outcome
   with
   | Tool_loop.Failed error ->
       check "sub-action deny settles permission.rejected"
         (error.type_ = "permission.rejected")
   | _ -> failwith "denied sub-action should not execute");
  (match
     (Plugin_wiring.execute_call wiring deny_context
        (echo_call "call_perm_allow" "read_file"))
       .outcome
   with
   | Tool_loop.Completed _ -> ()
   | _ -> failwith "allowed sub-action should execute");
  let asked = ref [] in
  let ask_context =
    Tool_loop.make_context ~cwd:root ~session_id:"ses_test"
      ~policy:
        (Permission.from_rules
           [ [ rule "*" "*" Permission.Allow;
               rule "echo" "run_host" Permission.Ask ] ])
      ~ask:(fun request ->
        asked := request.Permission.resources :: !asked;
        (Permission.Once, None))
      ()
  in
  (match
     (Plugin_wiring.execute_call wiring ask_context
        (echo_call "call_perm_ask" "run_host"))
       .outcome
   with
   | Tool_loop.Completed _ ->
       check "ask resource is the sub-action" (!asked = [ [ "run_host" ] ])
   | _ -> failwith "approved sub-action should execute");
  (* batched sub-actions assert together: one denied member
     blocks the batch *)
  (match
     (Plugin_wiring.execute_call wiring deny_context
        (Tool_loop.call ~id:"call_perm_batch" ~name:"echo"
           (Message.Object
              [ ( "parallel",
                  Message.Array
                    [ Message.Object
                        [ ("action", Message.String "read_file") ];
                      Message.Object
                        [ ("action", Message.String "run_host") ] ] );
                ("text", Message.String "x") ])))
       .outcome
   with
   | Tool_loop.Failed error ->
       check "batch deny settles permission.rejected"
         (error.type_ = "permission.rejected")
   | _ -> failwith "batch with denied member should not execute");
  Plugin_wiring.shutdown wiring;
  print_endline "test_plugin_wiring ok"
