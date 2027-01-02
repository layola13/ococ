(* Slice23 scenario fragment: tui_slash. Spliced into
   oracle_main23.ml after p/pi/pb helpers (p label string prints
   hex). Mirror of tui_slash_rattle.inc; entry ts_run. *)

let ts_opt = function None -> "N:" | Some s -> "S:" ^ s
let ts_bool b = if b then "1" else "0"

let ts_ctx = function
  | Tui_slash.App -> "App"
  | Tui_slash.Prompt -> "Prompt"
  | Tui_slash.Session -> "Session"
  | Tui_slash.Feature -> "Feature"

let ts_kind = function
  | Tui_input.OFile -> "OFile"
  | Tui_input.OAgent -> "OAgent"
  | Tui_input.OSkill -> "OSkill"
  | Tui_input.OReference -> "OReference"
  | Tui_input.OCommand -> "OCommand"

let ts_cmd_line (c : Tui_slash.command) =
  String.concat "|"
    [
      c.id; c.title; ts_opt c.description; c.group; c.name;
      String.concat "," c.aliases; ts_bool c.arguments;
      ts_ctx c.context; ts_bool c.conditional;
    ]

let ts_opt_line (o : Tui_input.completion_option) =
  String.concat "|"
    [
      o.display; o.value; ts_opt o.description; ts_kind o.kind;
      ts_bool o.is_directory; String.concat "," o.aliases;
      ts_bool o.queueable; ts_bool o.takes_arguments;
      ts_opt o.command_id;
    ]

let ts_dump_options ts_label ts_opts =
  pi (ts_label ^ ".count") (List.length ts_opts);
  List.iteri
    (fun ts_i ts_o ->
      p (ts_label ^ "." ^ string_of_int ts_i) (ts_opt_line ts_o))
    ts_opts

let ts_dump_mini ts_label ts_opts =
  pi (ts_label ^ ".count") (List.length ts_opts);
  List.iteri
    (fun ts_i (ts_o : Tui_slash.mini_option) ->
      p
        (ts_label ^ "." ^ string_of_int ts_i)
        (String.concat "|"
           [ ts_o.mini_name; ts_o.mini_display; ts_o.mini_description ]))
    ts_opts

let ts_srv ts_name ts_desc : Tui_slash.server_command =
  { server_name = ts_name; server_description = ts_desc }

let ts_plug ts_id ts_name ts_aliases ts_desc ts_args :
    Tui_slash.plugin_command =
  {
    plugin_id = ts_id;
    plugin_name = ts_name;
    plugin_aliases = ts_aliases;
    plugin_description = ts_desc;
    plugin_arguments = ts_args;
  }

let ts_run () =
  pi "ts.reg.count" (List.length Tui_slash.registry);
  List.iteri
    (fun ts_i ts_c ->
      p ("ts.reg." ^ string_of_int ts_i) (ts_cmd_line ts_c))
    Tui_slash.registry;
  let ts_names =
    [
      "sessions"; "resume"; "continue"; "session"; "new"; "clear";
      "open"; "projects"; "project"; "models"; "model"; "agents";
      "agent"; "usage"; "mcps"; "variants"; "thinking"; "effort";
      "connect"; "login"; "auth"; "highlights"; "settings"; "status";
      "update"; "pair"; "web"; "restart"; "reload"; "debug"; "themes";
      "theme"; "help"; "exit"; "quit"; "q"; "cd"; "editor"; "skills";
      "worktrees"; "worktree"; "rename"; "timeline"; "find"; "fork";
      "compact"; "undo"; "redo"; "copy"; "export"; "terminal"; "btw";
      "diff"; "plugins"; "stats"; ""; "New"; "NEW"; "Sessions";
      "SESSION"; "Model"; "MODEL"; "Q"; "Quit"; "EXIT"; "/new";
      " new"; "new "; "new\t"; "unknown"; "fmt"; "form"; "permission";
      "goal"; "automation"; "review"; "init"; "mcp"; "variant";
      "setting"; "stat"; "plugin"; "new\x00"; "\xffnew"; "n\xc3\xa9w";
    ]
  in
  List.iteri
    (fun ts_i ts_n ->
      let ts_found, ts_id, ts_cname, ts_cctx =
        match Tui_slash.resolve ts_n with
        | None -> ("0", "", "", "")
        | Some ts_c -> ("1", ts_c.id, ts_c.name, ts_ctx ts_c.context)
      in
      p
        ("ts.resolve." ^ string_of_int ts_i)
        (String.concat "|"
           [
             ts_n; ts_found; ts_id; ts_cname; ts_cctx;
             ts_bool (Tui_slash.is_slash_name ts_n);
             ts_bool (Tui_slash.is_session_command_name ts_n);
           ]))
    ts_names;
  pi "ts.builtin.count" (List.length Tui_slash.builtin_server_commands);
  List.iteri
    (fun ts_i (ts_n, ts_d) ->
      p ("ts.builtin." ^ string_of_int ts_i) (ts_n ^ "|" ^ ts_d))
    Tui_slash.builtin_server_commands;
  List.iteri
    (fun ts_i ts_n ->
      p
        ("ts.isbuiltin." ^ string_of_int ts_i)
        (ts_n ^ "|"
        ^ ts_bool (Tui_slash.is_builtin_server_command ts_n)))
    [
      "goal"; "automation"; "review"; "init"; "Goal"; "GOAL"; "";
      "/goal"; " goal"; "new"; "goals";
    ];
  p "ts.goalcmd"
    (Tui_slash.goal_server_command.server_name ^ "|"
    ^ ts_opt Tui_slash.goal_server_command.server_description);
  pi "ts.minibuiltin.count" (List.length Tui_slash.mini_builtins);
  List.iteri
    (fun ts_i (ts_n, ts_d) ->
      p ("ts.minibuiltin." ^ string_of_int ts_i) (ts_n ^ "|" ^ ts_d))
    Tui_slash.mini_builtins;
  (* Tui_input completion_option constructor subset *)
  p "ts.ctor.0"
    (ts_opt_line
       (Tui_input.completion_option ~kind:Tui_input.OFile
          ~display:"@x" "x"));
  p "ts.ctor.1"
    (ts_opt_line
       (Tui_input.completion_option ~description:"d"
          ~is_directory:true ~aliases:[ "a1"; "a2" ] ~queueable:true
          ~takes_arguments:true ~command_id:"cid"
          ~kind:Tui_input.OReference ~display:"@y" "y"));
  ts_dump_options "ts.comp.default" (Tui_slash.completion_options ());
  ts_dump_options "ts.comp.nosession"
    (Tui_slash.completion_options ~in_session:false ());
  ts_dump_options "ts.comp.condall"
    (Tui_slash.completion_options ~highlights:true ~update:true
       ~restart:true ());
  ts_dump_options "ts.comp.highlights"
    (Tui_slash.completion_options ~highlights:true ());
  ts_dump_options "ts.comp.update"
    (Tui_slash.completion_options ~update:true ());
  ts_dump_options "ts.comp.restart"
    (Tui_slash.completion_options ~restart:true ());
  ts_dump_options "ts.comp.goaloff"
    (Tui_slash.completion_options ~goal_enabled:false ());
  ts_dump_options "ts.comp.goaloff-nosession"
    (Tui_slash.completion_options ~goal_enabled:false
       ~in_session:false ());
  ts_dump_options "ts.comp.server-override"
    (Tui_slash.completion_options
       ~server:
         [
           ts_srv "goal" None;
           ts_srv "custom" (Some "custom desc");
           ts_srv "goal" (Some "second goal");
           ts_srv "new" (Some "server new dup builtin");
           ts_srv "automation" (Some "custom automation");
           ts_srv "custom" (Some "custom again");
         ]
       ());
  ts_dump_options "ts.comp.server-override-goaloff"
    (Tui_slash.completion_options ~goal_enabled:false
       ~server:[ ts_srv "goal" (Some "my goal") ] ());
  ts_dump_options "ts.comp.plugin-ties"
    (Tui_slash.completion_options
       ~server:
         [ ts_srv "new" (Some "server new"); ts_srv "zeta" None ]
       ~plugin:
         [
           ts_plug "p.new" "new" [] None false;
           ts_plug "p.new2" "new" [ "nn" ] (Some "second plugin new")
             true;
           ts_plug "p.zeta" "zeta" [] (Some "plugin zeta") false;
           ts_plug "p.long" "a" [ "averyverylongaliasname" ] None true;
         ]
       ());
  ts_dump_options "ts.comp.sort-bytes"
    (Tui_slash.completion_options ~goal_enabled:false
       ~in_session:false
       ~server:
         [
           ts_srv "apple" None; ts_srv "Apple" None;
           ts_srv "Zebra" None; ts_srv "0abc" None; ts_srv "_x" None;
           ts_srv "" (Some "empty name"); ts_srv "\xc3\xa9clair" None;
           ts_srv "apple" (Some "apple dup"); ts_srv "app" None;
           ts_srv "apple-pie" None;
         ]
       ());
  ts_dump_mini "ts.mini.default" (Tui_slash.mini_options ());
  ts_dump_mini "ts.mini.mix"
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
