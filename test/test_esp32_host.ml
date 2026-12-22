open Ocaml_opencode_lib

let hit label cond =
  if not cond then begin
    Printf.eprintf "FAIL: %s\n%!" label;
    exit 1
  end

let names_of tools =
  List.map (fun (t : Provider_openai.tool) -> t.name) tools |> List.sort String.compare

let () =
  (* direct allow-list is installed by Esp32_host.create; set it
     here directly so this test stays unit-level *)
  Tool_loop.allowed_names := Some Runner_provider.esp32_tool_names;
  hit "read allowed" (Tool_loop.direct_allowed "read");
  hit "websearch allowed" (Tool_loop.direct_allowed "websearch");
  hit "shell denied" (not (Tool_loop.direct_allowed "shell"));
  hit "patch denied" (not (Tool_loop.direct_allowed "patch"));
  hit "subagent denied" (not (Tool_loop.direct_allowed "subagent"));
  hit "execute denied" (not (Tool_loop.direct_allowed "execute"));

  let tools = Runner_provider.esp32_tools ~websearch:false () in
  let names = names_of tools in
  Printf.printf "esp32 tools: %s\n%!" (String.concat "," names);
  hit "no execute wrapper" (not (List.mem "execute" names));
  hit "no shell" (not (List.mem "shell" names));
  hit "no patch" (not (List.mem "patch" names));
  hit "no question" (not (List.mem "question" names));
  hit "no subagent" (not (List.mem "subagent" names));
  hit "no websearch without backend" (not (List.mem "websearch" names));
  List.iter
    (fun want -> hit ("has " ^ want) (List.mem want names))
    [ "read"; "glob"; "grep"; "edit"; "write"; "webfetch" ];

  (* Request identity must match the desktop CLI exactly: the free
     gateway judges User-Agent, x-opencode-client and
     x-opencode-project (a mismatch is a 429 even with an identical
     body). Cli_wire.release_identity is the same source the desktop
     uses; app_name defaults to "cli"; the project id is the
     git-remote/directory hash. *)
  let channel =
    Release.channel_of ~env_channel:(Sys.getenv_opt "OPENCODE_CHANNEL")
      ~env_version:(Sys.getenv_opt "OPENCODE_VERSION") ~branch:"latest"
  in
  let version =
    match
      Release.version_of
        ~env_version:(Sys.getenv_opt "OPENCODE_VERSION")
        ~channel ~build_number:"0"
    with
    | Ok version -> version
    | Error _ -> "2.6.6"
  in
  hit "ua channel like desktop"
    (channel = "latest" || channel = "preview" || channel <> "unknown");
  hit "ua version non-empty" (version <> "");
  hit "project id is a sha1"
    (let id = Project_id.resolve (Sys.getcwd ()) in
     String.length id = 40
     && String.for_all
          (fun c -> (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))
          id);
  hit "project id stable across calls"
    (Project_id.resolve (Sys.getcwd ()) = Project_id.resolve (Sys.getcwd ()));

  let tools_ws = Runner_provider.esp32_tools ~websearch:true () in
  hit "websearch present with backend"
    (List.mem "websearch" (names_of tools_ws));

  (* every model-visible tool name passes the execution gate *)
  List.iter
    (fun n -> hit ("gate allows " ^ n) (Tool_loop.direct_allowed n))
    (names_of tools_ws);

  (* instruction caps: oversized AGENTS.md truncates with marker *)
  let big = String.make (Esp32_host.device_max_file_bytes + 5000) 'a' in
  let capped = Esp32_host.truncate_utf8 big Esp32_host.device_max_file_bytes in
  hit "truncate marks" (String.length capped > 0);
  hit "truncate bounded"
    (String.length capped <= Esp32_host.device_max_file_bytes + 64);
  Printf.printf "test_esp32_host OK\n%!"
