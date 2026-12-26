open Ocaml_opencode_lib

(* Audit R8/R9 (2026-12-26):
   R8: a plugin slash typed before the lazy plugin load lands
   must wake/wait for the plugin and dispatch as a plugin
   command, never go to the model as an ordinary prompt.
   Unknown slash names keep the original behavior (ordinary
   prompt), and the //cd forms keep switching directory.
   R9: the plugin generation cache must not serve a stale
   registry snapshot after the seeded config content changed
   under the same ids (agent/command/provider/model fields). *)

let failures = ref []

let check name condition =
  if condition then Printf.printf "ok: %s\n%!" name
  else begin
    Printf.printf "FAIL: %s\n%!" name;
    failures := name :: !failures
  end

let temp_dir label =
  let dir = Filename.temp_file label "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  dir

let write_file path content =
  let channel = open_out_bin path in
  output_string channel content;
  close_out channel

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

let () =
  (* ---- R8: plugin slash before lazy load lands ---- *)
  let session = Session.create_new ~title:"AuditR89" () in
  Session.add_user session "first question";
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/tmp" ~color_enabled:false session
  in
  let app =
    Tui_app.create ~width:100 ~height:30
      ~candidates:Tui_input.no_candidates tui
  in
  let action text = snd (Tui_app.submit_prompt app text) in
  check "r8 unknown slash is ordinary prompt"
    (action "/nope-xyz hi" = Tui_app.Submit "/nope-xyz hi");
  check "r8 //cd still switches directory"
    (action "//cd ococ" = Tui_app.Cd_directory "ococ");
  (* No plugin candidates yet (lazy load has not landed): the
     host wake hook loads the plugins on submit and resolves
     the name; the typed plugin slash must dispatch as a
     plugin command, never go to the model. *)
  let wake_calls = ref [] in
  let option ~id ~name ~aliases ~takes_arguments =
    Tui_input.completion_option ~kind:Tui_input.OCommand
      ~display:("/" ^ name) ~aliases ~takes_arguments ~command_id:id
      name
  in
  Tui_app.plugin_slash_wake_hook :=
    (fun name ->
      wake_calls := name :: !wake_calls;
      match name with
      | "cxu-git" | "cxug" ->
          Some
            (option ~id:"cxu.git" ~name:"cxu-git" ~aliases:[ "cxug" ]
               ~takes_arguments:false)
      | "cxu-args" ->
          Some
            (option ~id:"cxu.args" ~name:"cxu-args" ~aliases:[]
               ~takes_arguments:true)
      | _ -> None);
  check "r8 plugin slash before load dispatches to plugin"
    (action "/cxu-git" = Tui_app.Command "plugin.command:cxu.git\n");
  check "r8 plugin alias before load dispatches to plugin"
    (action "/cxug" = Tui_app.Command "plugin.command:cxu.git\n");
  check "r8 plugin argument slash before load dispatches"
    (action "/cxu-args some args"
     = Tui_app.Command "plugin.command:cxu.args\nsome args");
  check "r8 argument_slash wakes plugin argument command"
    (Tui_app.argument_slash app "/cxu-args x");
  check "r8 argument_slash plugin non-argument is false"
    (not (Tui_app.argument_slash app "/cxu-git x"));
  check "r8 unknown slash after wake stays ordinary prompt"
    (action "/nope-xyz hi" = Tui_app.Submit "/nope-xyz hi");
  check "r8 //cd does not wake plugins"
    (action "//cd ococ" = Tui_app.Cd_directory "ococ"
     && not (List.mem "cd" !wake_calls));
  check "r8 builtin slash does not wake plugins"
    (match action "/models" with
     | Tui_app.Command _ | Tui_app.Continue ->
         not (List.mem "models" !wake_calls)
     | _ -> false);
  (* Enter on the empty "No matching commands" popup: the
     typed plugin slash wakes and runs instead of being
     swallowed; an unknown name stays swallowed. *)
  let typed text =
    let app =
      Tui_app.create ~width:100 ~height:30
        ~candidates:Tui_input.no_candidates tui
    in
    let app, _ = Tui_app.step_input app (Tui_input.Char text) in
    Tui_app.step_input app Tui_input.Enter
  in
  check "r8 empty popup enter wakes plugin slash"
    (snd (typed "/cxu-git")
     = Tui_app.Command "plugin.command:cxu.git\n");
  check "r8 empty popup enter unknown stays swallowed"
    (snd (typed "/nope-xyz") = Tui_app.Continue);
  Tui_app.plugin_slash_wake_hook := (fun _ -> None);

  (* ---- R9: generation cache vs config content change ---- *)
  let dir = temp_dir "auditr89" in
  let config_dir = Filename.concat dir "config" in
  Unix.mkdir config_dir 0o755;
  Unix.mkdir (Filename.concat config_dir "plugin") 0o755;
  let aaa_dir = Filename.concat config_dir "plugin/aaa" in
  Unix.mkdir aaa_dir 0o755;
  ignore
    (compile_plugin ~dir:aaa_dir ~name:"server"
       {|open Plugin_sdk

(* Transform echoes the seeded registry with a marker on the
   build agent description, so a stale snapshot is visible. *)
let snapshot = ref (Json.Object [])

let () =
  serve_server
    { (default_server ~id:"test.r89") with
      on_load =
        (fun params ->
          let state =
            match Json.find "state" params with
            | Some value -> value
            | None -> Json.Object []
          in
          let seeded = snapshot_of_seed state in
          let agents =
            match Json.find "agent" seeded with
            | Some agent -> (
                match Json.find "agents" agent with
                | Some (Json.Array items) -> items
                | _ -> [])
            | None -> []
          in
          let agents =
            List.map
              (function
                | Json.Object fields as agent ->
                    if Json.find "id" agent = Some (Json.String "build") then
                      let description =
                        match Json.find "description" agent with
                        | Some (Json.String value) -> value
                        | _ -> "unseeded"
                      in
                      Json.Object
                        (("description",
                          Json.String (description ^ "+plugin"))
                        :: List.remove_assoc "description" fields)
                    else agent
                | other -> other)
              agents
          in
          let commands =
            match Json.find "command" seeded with
            | Some (Json.Array items) -> items
            | _ -> []
          in
          snapshot :=
            Json.Object
              [ ("agent", Json.Object [ ("agents", Json.Array agents) ]);
                ("command", Json.Array commands) ];
          Ok ());
      transforms = (fun () -> !snapshot) }
|});
  let agents_with description =
    let registry = Agent.registry_of (Agent.builtins ~home:dir ()) in
    {
      registry with
      Agent.agents =
        List.map
          (fun (agent : Agent.info) ->
            if agent.id = "build" then
              { agent with description = Some description }
            else agent)
          registry.Agent.agents;
    }
  in
  let catalog_with provider_name model_name =
    [
      {
        Models_catalog.provider =
          {
            (Models_catalog.empty_provider "gw") with
            name = provider_name;
          };
        models =
          [
            {
              (Models_catalog.empty_model "gw" "fast") with
              name = model_name;
            };
          ];
        environment = [];
      };
    ]
  in
  let load ~description ~command_description ~provider_name ~model_name =
    Cli_wire.load_plugins ~install:None
      ~config_directories:[ config_dir ] ~config_directory:config_dir
      ~entries:[] ~agents:(agents_with description)
      ~catalog:(catalog_with provider_name model_name)
      ~commands:[ ("init", Some command_description) ]
  in
  let agents1, _catalog1, commands1, _default1, _wiring1 =
    load ~description:"old-desc" ~command_description:"old-cmd"
      ~provider_name:"Old GW" ~model_name:"Old Fast"
  in
  check "r9 first load sees seeded description"
    (match Agent.get agents1 "build" with
     | Some agent -> agent.description = Some "old-desc+plugin"
     | None -> false);
  check "r9 first load keeps seeded command"
    (List.assoc_opt "init" commands1 = Some (Some "old-cmd"));
  (* Same ids everywhere, changed config content. *)
  let agents2, _catalog2, commands2, _default2, wiring2 =
    load ~description:"new-desc" ~command_description:"new-cmd"
      ~provider_name:"New GW" ~model_name:"New Fast"
  in
  check "r9 config change reaches agent registry"
    (match Agent.get agents2 "build" with
     | Some agent -> agent.description = Some "new-desc+plugin"
     | None -> false);
  check "r9 config change reaches command registry"
    (List.assoc_opt "init" commands2 = Some (Some "new-cmd"));
  (match wiring2 with
   | Some wiring ->
       let registry_agents =
         Plugin_transform.registry_agents wiring.Plugin_wiring.registry
       in
       check "r9 plugin registry not stale"
         (match List.assoc_opt "build" registry_agents.agents with
          | Some agent ->
              Json.find "description" agent
              = Some (Json.String "new-desc+plugin")
          | None -> false);
       Plugin_wiring.dispose wiring
   | None -> check "r9 wiring present" false);
  (* known plugin slash absent: install hint, not bare
     no-matching (swarm panel user report 2026-12-26) *)
  check "known plugin slash swarm"
    (Tui_input.known_plugin_slash "swarm"
     && Tui_input.known_plugin_slash "cxu-relay-codex"
     && not (Tui_input.known_plugin_slash "models"));
  check "empty popup hint for swarm"
    (let msg =
       Tui_input.autocomplete_empty_message ~query:"swarm"
         Tui_input.Command
     in
     String.length msg > 20
     && msg <> "No matching commands");
  if !failures <> [] then begin
    Printf.printf "audit_r89 FAILURES: %s\n%!"
      (String.concat ", " (List.rev !failures));
    exit 1
  end;
  print_endline "audit_r89 ok"
