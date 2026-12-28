(* cxu standalone CLI for terminal use, scripting and
   testing. The TUI surface is the six panel slash commands
   (/cxu-replay /cxu-git /cxu-explorer /cxu-theme /cxu-lang
   /cxu-splitview); this CLI keeps subcommands per area:
   cxu add|list|show|sync|...      relay providers
   cxu replay <sub> ...            alias of the relay area
   cxu theme|lang|git|explorer ... panel areas
   cxu splitview [action]          split-view state
   cxu --help                      this help *)

let help_lines =
  [
    "cxu — third-party relay (中转站) connector + panels";
    "";
    "TUI panels (inside opencode): /cxu-replay /cxu-git";
    "  /cxu-explorer /cxu-theme /cxu-lang /cxu-splitview";
    "";
    "Relay providers (cxu replay <sub> is an alias):";
    "  cxu add <name> <baseUrl> <apiKey> [protocol] [models=a,b]";
    "      quick create: default group, fetch models, sync";
    "      protocol: openai-response|openai|anthropic|gemini";
    "  cxu list | cxu show <provider>";
    "  cxu set <provider> key=value...";
    "  cxu group-add <provider> <group> [key=value...]";
    "  cxu group-set <provider> <group> key=value...";
    "  cxu group-remove <provider> <group>";
    "  cxu group-clone <provider> <group> <newGroup>";
    "  cxu keys <provider> <group> add <key>...|list|clear|";
    "      remove <n|masked>...|rotate|test";
    "  cxu models <provider> <group> add|remove <model>...|";
    "      move <model> <group>";
    "  cxu fetch <provider> [group]   fetch upstream models";
    "  cxu catalog <provider> [url]   import new-api catalog";
    "  cxu use <provider> <group> <model>";
    "  cxu sync | cxu unsync          write/remove cxu-* config";
    "  cxu remove|restore|purge <provider>   trash lifecycle";
    "  cxu export <path>              profile, no keys";
    "  cxu export-keys <path>         relay config WITH keys";
    "  cxu import <path>";
    "  cxu gateway [status|start|stop|on|off]";
    "  cxu relay-client <cli> on|off|status|preview [provider group]";
    "      cli: codex claude codebuddy agy pi meta grok mini";
    "           cline command-code copilot kilo kiro auggie";
    "  cxu templates [id]   vendor template directory";
    "  cxu test <provider> [group] [model]   probe a relay";
    "  cxu export-backup <path>   relay backup WITH keys";
    "  cxu import-backup <path>   restore a relay backup";
    "  cxu stats [n] [all|month|week|day]";
    "        [--from YYYY-MM-DD] [--to YYYY-MM-DD]";
    "  cxu stats-reset";
    "  cxu blacklist <provider> <group> check <command...>|rules";
    "  cxu console [path] [json] [refresh] [fps=N]";
    "  cxu console watch [interval] [count] [path]";
    "  group fields: ratio weight priority quota context";
    "    protocol protocol_mode credential auth baseUrl endpoint";
    "    keyMode status kind tag remark requestLimit";
    "    requestIntervalSeconds fallback tiered_context";
    "    claudeCodeHeadersEnabled models keys ...";
    "";
    "Theme:";
    "  cxu theme [list|show <id>|use <id>|install [id]|";
    "    remove [id]|restore|mode cli|web|status|";
    "    system [dark|light]|import <path>|";
    "    export <id|all> <path>|delete <id>|help]";
    "";
    "Language:";
    "  cxu lang [list|status|<code>|t <key> [name=value...]|help]";
    "  codes: en zh zh-TW ja ko vi de fr es pt";
    "";
    "Git:";
    "  cxu git [changes|status|history [n]|branches|stash|";
    "    diff [path] [--staged]|diff-remote|show <sha>|";
    "    stage <path>...|unstage <path>...|stage-all|";
    "    unstage-all|discard <path> confirm|";
    "    commit [--amend] <message>|fetch|pull|push [-u]|";
    "    checkout <branch>|branch-create <name>|";
    "    branch-delete <name> [confirm]|";
    "    stash-push [-u] [message]|stash-apply [n]|";
    "    stash-pop [n]|stash-drop [n] [confirm]|help]";
    "";
    "Explorer:";
    "  cxu explorer [tree [path] [--hidden]|search <query>|";
    "    open <path>|new-file <path>|new-folder <path>|";
    "    rename <path> <new-name>|delete <path> --yes|";
    "    copy <path> <dest-dir>|move <path> <dest-dir>|";
    "    clipboard-copy <path>|clipboard-cut <path>|";
    "    paste [dest-dir]|clipboard-clear|help]";
    "";
    "Split view (offline state; a running TUI applies its";
    "  own layout and writes the state back):";
    "  cxu splitview [status|<action>|key=value...]";
    "  actions: left right up down pick-left pick-right";
    "    pick-up pick-down toggle focus maximize restore";
    "    reverse preset-columns preset-rows resize-grow";
    "    resize-shrink close separate close-live close-other";
    "    close-left close-right scroll-up scroll-down";
    "    scroll-bottom";
    "";
    "  cxu --help | cxu help | cxu <area> --help";
  ]

let relay_commands =
  [
    "add"; "list"; "show"; "set"; "group-add"; "group-set";
    "group-remove"; "group-clone"; "keys"; "fetch"; "sync";
    "unsync"; "use"; "remove"; "restore"; "purge"; "stats";
    "stats-reset"; "export"; "export-keys"; "import";
    "gateway"; "relay-client"; "models"; "catalog"; "blacklist"; "console";
    "templates"; "test"; "export-backup"; "import-backup";
    "help";
  ]

let print_result = function
  | Ok lines -> List.iter print_endline lines
  | Error message ->
      prerr_endline message;
      exit 1

let relay_exec command args =
  if command = "help" then List.iter print_endline help_lines
  else if List.mem command relay_commands then
    print_result (Cxu_common.exec_args ("cxu-" ^ command) args)
  else begin
    prerr_endline ("cxu: unknown command: " ^ command);
    prerr_endline "run `cxu --help` for the command list";
    exit 1
  end

let area_subcommands = function
  | "theme" ->
      [
        "list"; "show"; "use"; "install"; "remove"; "restore";
        "mode"; "status"; "system"; "import"; "export";
        "delete"; "help";
      ]
  | "lang" -> [ "list"; "status"; "help"; "t" ]
  | "git" ->
      [
        "changes"; "status"; "history"; "branches"; "stash";
        "diff"; "diff-remote"; "show"; "stage"; "unstage";
        "stage-all"; "unstage-all"; "discard"; "commit";
        "fetch"; "pull"; "push"; "checkout"; "branch-create";
        "branch-delete"; "stash-push"; "stash-apply";
        "stash-pop"; "stash-drop"; "help";
      ]
  | _ ->
      [
        "tree"; "search"; "open"; "new-file"; "new-folder";
        "rename"; "delete"; "copy"; "move"; "paste";
        "clipboard-copy"; "clipboard-cut"; "clipboard-clear";
        "help";
      ]

let splitview rest =
  match rest with
  | [ "help" ] | [ "--help" ] | [ "-h" ] ->
      List.iter print_endline
        ([
           "cxu splitview [status|<action>|key=value...]";
           "actions: " ^ String.concat " " Split_common.actions;
           "fields: on direction session ratio focused maximized";
           "offline: records/reads split-view.json only; it";
           "does not move panes in an already-running TUI";
           "(the /cxu-splitview panel does that, and the host";
           "writes the applied layout back to the same file)";
         ]
        @ Split_common.status_lines (Split_common.read_state ()))
  | _ ->
      let input = String.concat " " rest in
      (match Split_common.exec "cxu-splitview" input with
       | Ok lines ->
           List.iter print_endline lines;
           print_endline
             "note: offline state only; a running TUI is not \
              affected (use /cxu-splitview inside opencode)"
       | Error message ->
           prerr_endline message;
           exit 1)

let () =
  let argv = Array.to_list Sys.argv in
  match argv with
  | _ :: "gateway-serve" :: _ -> Cxu_common.gateway_serve ()
  | _ :: "gateway-ensure" :: _ ->
      exit (Cxu_common.gateway_ensure_cli ())
  | _ :: "relay-current-env" :: client_id :: _ ->
      exit (Cxu_common.relay_current_env_cli client_id)
  | [ _ ] | _ :: ("--help" | "-h" | "help") :: _ ->
      List.iter print_endline help_lines
  | _ :: "console" :: "watch" :: rest ->
      (* badge line every interval (default 15s, the cxu
         poll interval); count 0 = until Ctrl-C *)
      let interval =
        match rest with
        | value :: _ ->
            Option.value (float_of_string_opt value) ~default:15.
        | [] -> 15.
      in
      let count =
        match rest with
        | _ :: value :: _ ->
            Option.value (int_of_string_opt value) ~default:0
        | _ -> 0
      in
      let path =
        match rest with
        | _ :: _ :: value :: _ -> value
        | _ -> "/"
      in
      Cxu_console.watch ~interval ~count ~path
  | _ :: ("replay" | "relay" | "cxu-replay") :: rest -> (
      (* alias of the relay area: cxu replay add ...,
         bare cxu replay lists providers *)
      match rest with
      | [] -> relay_exec "list" []
      | [ "--help" ] | [ "-h" ] ->
          List.iter print_endline help_lines
      | command :: args -> relay_exec command args)
  | _ :: ("splitview" | "cxu-splitview" | "split") :: rest ->
      splitview rest
  | _ :: (( "theme" | "lang" | "git" | "explorer" | "cxu-theme"
          | "cxu-lang" | "cxu-git" | "cxu-explorer" ) as area)
    :: rest ->
      let area =
        if String.length area > 4 && String.sub area 0 4 = "cxu-"
        then String.sub area 4 (String.length area - 4)
        else area
      in
      let exec_args, prefix =
        match area with
        | "theme" -> (Cxu_theme_common.exec_args, "cxu-theme")
        | "lang" -> (Cxu_lang_common.exec_args, "cxu-lang")
        | "git" -> (Cxu_git_common.exec_args, "cxu-git")
        | _ -> (Explorer_common.exec_args, "cxu-explorer")
      in
      let name, args =
        match rest with
        | [] -> (prefix, [])
        | ("--help" | "-h") :: _ -> (prefix ^ "-help", [])
        | sub :: args
          when List.mem sub (area_subcommands area) ->
            (prefix ^ "-" ^ sub, args)
        | sub :: _
          when area = "git" ->
            (* a typo'd git subcommand must not silently
               print status *)
            prerr_endline
              (Printf.sprintf
                 "cxu git: unknown subcommand %S (try: cxu git \
                  --help)"
                 sub);
            exit 1
        | _ -> (prefix, rest)
      in
      print_result (exec_args name args)
  | _ :: command :: rest ->
      let command =
        if
          String.length command >= 4
          && String.sub command 0 4 = "cxu-"
        then String.sub command 4 (String.length command - 4)
        else command
      in
      relay_exec command rest
  | _ -> List.iter print_endline help_lines
