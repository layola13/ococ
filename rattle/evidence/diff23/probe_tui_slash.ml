(* Slice23 oracle probe: tui_slash semantics.
   Oracle: cat-sla/lib/tui_slash.ml copied verbatim to
   diff23/tui_slash.ml; Tui_input subset extraction in
   diff23/tui_input.ml (lib/tui_input.ml lines 61-91). *)

let opt_str = function None -> "<none>" | Some s -> Printf.sprintf "%S" s

let ctx_str = function
  | Tui_slash.App -> "App"
  | Tui_slash.Prompt -> "Prompt"
  | Tui_slash.Session -> "Session"
  | Tui_slash.Feature -> "Feature"

let dump_command (c : Tui_slash.command) =
  Printf.printf
    "cmd id=%S title=%S desc=%s group=%S name=%S aliases=[%s] args=%b \
     ctx=%s cond=%b\n"
    c.id c.title (opt_str c.description) c.group c.name
    (String.concat ";" c.aliases) c.arguments (ctx_str c.context)
    c.conditional

let kind_str = function
  | Tui_input.OFile -> "OFile"
  | Tui_input.OAgent -> "OAgent"
  | Tui_input.OSkill -> "OSkill"
  | Tui_input.OReference -> "OReference"
  | Tui_input.OCommand -> "OCommand"

let dump_options label opts =
  Printf.printf "== %s count=%d\n" label (List.length opts);
  List.iter
    (fun (o : Tui_input.completion_option) ->
      Printf.printf
        "opt display=%S dlen=%d value=%S desc=%s kind=%s isdir=%b \
         aliases=[%s] queue=%b args=%b cmdid=%s\n"
        o.display (String.length o.display) o.value
        (opt_str o.description) (kind_str o.kind) o.is_directory
        (String.concat ";" o.aliases) o.queueable o.takes_arguments
        (opt_str o.command_id))
    opts

let dump_mini label opts =
  Printf.printf "== %s count=%d\n" label (List.length opts);
  List.iter
    (fun (o : Tui_slash.mini_option) ->
      Printf.printf "mini name=%S display=%S desc=%S\n" o.mini_name
        o.mini_display o.mini_description)
    opts

let () =
  Printf.printf "== registry count=%d\n" (List.length Tui_slash.registry);
  List.iter dump_command Tui_slash.registry;
  (* resolve: names, aliases, case, slash, whitespace, unknown *)
  let names =
    [
      "sessions"; "resume"; "continue"; "session"; "new"; "clear";
      "open"; "projects"; "project"; "models"; "model"; "agents";
      "agent"; "usage"; "mcps"; "variants"; "thinking"; "effort";
      "connect"; "login"; "auth"; "highlights"; "settings"; "status";
      "update"; "pair"; "web"; "restart"; "reload"; "debug"; "themes";
      "theme"; "help"; "exit"; "quit"; "q"; "cd"; "editor"; "skills";
      "worktrees"; "worktree"; "rename"; "timeline"; "find"; "fork";
      "compact"; "undo"; "redo"; "copy"; "export"; "terminal"; "btw";
      "diff"; "plugins"; "stats";
      (* counterexamples *)
      ""; "New"; "NEW"; "Sessions"; "SESSION"; "Model"; "MODEL"; "Q";
      "Quit"; "EXIT"; "/new"; " new"; "new "; "new\t"; "unknown";
      "fmt"; "form"; "permission"; "goal"; "automation"; "review";
      "init"; "mcp"; "variant"; "setting"; "stat"; "plugin";
      "new\x00"; "\xffnew"; "n\xc3\xa9w";
    ]
  in
  List.iter
    (fun n ->
      let r =
        match Tui_slash.resolve n with
        | None -> "<none>"
        | Some c -> c.id ^ "/" ^ c.name ^ "/" ^ ctx_str c.context
      in
      Printf.printf "resolve %S -> %s slash=%b session=%b\n" n r
        (Tui_slash.is_slash_name n)
        (Tui_slash.is_session_command_name n))
    names;
  (* builtin server commands *)
  Printf.printf "== builtin_server_commands\n";
  List.iter
    (fun (n, d) -> Printf.printf "builtin %S %S\n" n d)
    Tui_slash.builtin_server_commands;
  List.iter
    (fun n ->
      Printf.printf "is_builtin %S %b\n" n
        (Tui_slash.is_builtin_server_command n))
    [ "goal"; "automation"; "review"; "init"; "Goal"; "GOAL"; "";
      "/goal"; " goal"; "new"; "goals" ];
  Printf.printf "goal_server_command name=%S desc=%s\n"
    Tui_slash.goal_server_command.server_name
    (opt_str Tui_slash.goal_server_command.server_description);
  Printf.printf "== mini_builtins\n";
  List.iter
    (fun (n, d) -> Printf.printf "mini_builtin %S %S\n" n d)
    Tui_slash.mini_builtins;
  (* completion_options: defaults *)
  dump_options "completion default" (Tui_slash.completion_options ());
  dump_options "completion in_session=false"
    (Tui_slash.completion_options ~in_session:false ());
  dump_options "completion conditionals all true"
    (Tui_slash.completion_options ~highlights:true ~update:true
       ~restart:true ());
  dump_options "completion highlights only"
    (Tui_slash.completion_options ~highlights:true ());
  dump_options "completion goal_enabled=false"
    (Tui_slash.completion_options ~goal_enabled:false ());
  dump_options "completion goal off + not in session"
    (Tui_slash.completion_options ~goal_enabled:false ~in_session:false
       ());
  (* server override / dedup / duplicate retention *)
  let srv name desc : Tui_slash.server_command =
    { server_name = name; server_description = desc }
  in
  dump_options "completion server override"
    (Tui_slash.completion_options
       ~server:
         [
           srv "goal" None;
           srv "custom" (Some "custom desc");
           srv "goal" (Some "second goal");
           srv "new" (Some "server new dup builtin");
           srv "automation" (Some "custom automation");
           srv "custom" (Some "custom again");
         ]
       ());
  dump_options "completion server override goal off"
    (Tui_slash.completion_options ~goal_enabled:false
       ~server:[ srv "goal" (Some "my goal") ] ());
  (* plugin: ties with builtin/server, aliases, padding *)
  let plug id name aliases desc args : Tui_slash.plugin_command =
    {
      plugin_id = id;
      plugin_name = name;
      plugin_aliases = aliases;
      plugin_description = desc;
      plugin_arguments = args;
    }
  in
  dump_options "completion plugin ties"
    (Tui_slash.completion_options
       ~server:[ srv "new" (Some "server new"); srv "zeta" None ]
       ~plugin:
         [
           plug "p.new" "new" [] None false;
           plug "p.new2" "new" [ "nn" ] (Some "second plugin new") true;
           plug "p.zeta" "zeta" [] (Some "plugin zeta") false;
           plug "p.long" "a" [ "averyverylongaliasname" ] None true;
         ]
       ());
  (* sorting: case, digits, underscore, empty, non-ascii bytes *)
  dump_options "completion sort bytes"
    (Tui_slash.completion_options ~goal_enabled:false ~in_session:false
       ~server:
         [
           srv "apple" None; srv "Apple" None; srv "Zebra" None;
           srv "0abc" None; srv "_x" None; srv "" (Some "empty name");
           srv "\xc3\xa9clair" None; srv "apple" (Some "apple dup");
           srv "app" None; srv "apple-pie" None;
         ]
       ());
  (* mini_options *)
  dump_mini "mini default" (Tui_slash.mini_options ());
  dump_mini "mini server mix"
    (Tui_slash.mini_options
       ~server:
         [
           ("editor", "hidden editor", "server");
           ("new", "hidden new", "mcp");
           ("q", "hidden q", "server");
           ("Editor", "case not hidden", "server");
           ("goal", "goal desc", "server");
           ("foo", "foo mcp", "mcp");
           ("foo", "foo plain dup", "server");
           ("foo-bar", "foo-bar desc", "server");
           ("bar", "bar MCP upper", "MCP");
           ("baz", "baz mcp space", "mcp ");
           ("", "empty name", "server");
           ("", "empty mcp", "mcp");
           ("compact", "hidden compact", "server");
           ("exit", "hidden exit", "server");
           ("quit", "hidden quit", "server");
           ("settings", "hidden settings", "server");
           ("Zebra", "zebra", "mcp");
           ("apple", "apple", "server");
         ]
       ())
