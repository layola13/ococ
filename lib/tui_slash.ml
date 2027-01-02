(* TUI slash command registry, 1:1 with opencode.
   Evidence (original source read as plain text only):
   - packages/tui/src/app.tsx appCommands: sessions/new/clear/open/
     models/agents/usage/mcps/variants/connect/highlights/settings/
     status/update/pair/restart/reload/debug/themes/help/exit.
   - cli-rs tui/src/app.rs install_keys: automations
     (automations.list, System; opens the automations dialog).
   - packages/tui/src/component/prompt/index.tsx: cd/editor/skills/
     worktrees (note plural; no /worktree).
   - packages/tui/src/routes/session/index.tsx baseCommands (session
     route only): rename/timeline/find/fork/compact/undo/redo/copy/
     export.
   - packages/tui/src/component/session-frame.tsx: terminal.
   - feature-plugins: btw (prompt/btw.tsx), diff, plugins, stats.
   - component/prompt/autocomplete.tsx commands(): display "/name",
     description = description ?? title, aliases shown when matched,
     argument commands insert "/name " instead of running, server
     (custom/MCP/skill) commands are queueable and insert, all sorted
     by display, display padded to max+2 including aliases.
   - mini/footer.prompt.tsx slashOptions + mini/prompt.shared.ts
     EXIT_COMMANDS: mini builtins editor/settings/new/compact/
     exit/quit/q with their own descriptions; server commands first
     (":mcp" suffix for MCP), builtins hidden from server list,
     sorted by display. /fmt /form /permission exist only in
     mini/demo.ts (demo mode), not in the real mini or TUI.
   - /q /quit are aliases of /exit; /connect aliases login/auth.
     The singular /model /agent /session /theme aliases are
     retained on purpose and must not be deleted.
   - Gating (keymap reachable commands only): highlights only
     with release highlights, update only with an updater,
     restart only with a restartable service, find only with
     the session-find experiment, redo only with a staged
     revert, terminal only while session terminals are
     available. *)

type context = App | Prompt | Session | Feature

type command = {
  id : string;
  title : string;
  description : string option;
  group : string;
  name : string;
  aliases : string list;
  arguments : bool;
  context : context;
  conditional : bool; (* only registered when its condition holds *)
}

let cmd ?description ?(aliases = []) ?(arguments = false)
    ?(conditional = false) ~context id title group name =
  { id; title; description; group; name; aliases; arguments; context;
    conditional }

let registry =
  [
    (* app.tsx *)
    cmd ~context:App ~aliases:[ "resume"; "continue"; "session" ] "session.list"
      "Switch session" "Session" "sessions";
    cmd ~context:App "session.new" "New session" "Session" "new";
    cmd ~context:App "session.clear" "Clear session" "Session" "clear";
    cmd ~context:App ~aliases:[ "projects"; "project" ] "open.menu"
      "Open session or project" "Session" "open";
    cmd ~context:App "automations.list" "Automations"
      "System" "automations";
    cmd ~context:App ~aliases:[ "model" ] "model.list" "Switch model" "Agent" "models";
    cmd ~context:App ~aliases:[ "agent" ] "agent.list" "Switch agent" "Agent" "agents";
    cmd ~context:App "usage.show" "View usage" "Agent" "usage";
    cmd ~context:App "mcp.list" "MCP servers" "Agent" "mcps";
    cmd ~context:App ~aliases:[ "thinking"; "effort" ] "variant.list"
      "Switch model variant" "Agent" "variants";
    cmd ~context:App ~aliases:[ "login"; "auth" ] "provider.connect"
      "Connect an integration" "Integration" "connect";
    cmd ~context:App ~conditional:true "opencode.highlights"
      "Show release highlights" "System" "highlights";
    cmd ~context:App "opencode.settings" "Open settings" "System"
      "settings";
    cmd ~context:App "opencode.status" "View status" "System" "status";
    (* user 2027-01-01: /update updates ococ itself (main +
       plugins from ococ Releases), never upstream opencode;
       arguments extend the original no-argument dialog *)
    cmd ~context:App ~conditional:true ~arguments:true
      ~description:
        "Update ococ [all|main|plugins|plugin|check|status|cancel]"
      "opencode.update" "Update OpenCode" "System" "update";
    cmd ~context:App ~aliases:[ "web" ] "server.pair" "Pair device"
      "System" "pair";
    cmd ~context:App ~conditional:true "service.restart"
      "Restart service" "System" "restart";
    cmd ~context:App "location.reload" "Reload configuration" "System"
      "reload";
    cmd ~context:App "opencode.debug" "View debug info" "System" "debug";
    cmd ~context:App ~aliases:[ "theme" ] "theme.switch" "Switch theme" "System" "themes";
    cmd ~context:App "help.show" "Help" "System" "help";
    cmd ~context:App ~aliases:[ "quit"; "q" ] "app.exit" "Exit the app"
      "System" "exit";
    (* component/prompt/index.tsx *)
    cmd ~context:Prompt ~arguments:true "session.cd"
      "Change working directory" "Session" "cd";
    cmd ~context:Prompt "prompt.editor" "Open editor" "Session" "editor";
    cmd ~context:Prompt "prompt.skills" "Skills" "Prompt" "skills";
    cmd ~context:Prompt ~description:"Manage workspaces" "session.move"
      "Manage workspaces" "Session" "worktrees";
    (* routes/session/index.tsx, session route only *)
    cmd ~context:Session ~arguments:true "session.rename"
      "Rename session" "Session" "rename";
    cmd ~context:Session "session.timeline" "Jump to message" "Session"
      "timeline";
    cmd ~context:Session ~conditional:true "session.find" "Find in session" "Session"
      "find";
    cmd ~context:Session "session.fork" "Fork session" "Session" "fork";
    cmd ~context:Session "session.compact" "Compact session" "Session"
      "compact";
    cmd ~context:Session "session.undo" "Undo previous message"
      "Session" "undo";
    cmd ~context:Session ~conditional:true "session.redo" "Redo" "Session" "redo";
    cmd ~context:Session "messages.copy" "Copy last assistant message"
      "Session" "copy";
    cmd ~context:Session "session.export" "Export session transcript"
      "Session" "export";
    (* component/session-frame.tsx *)
    cmd ~context:Session ~conditional:true "session.terminal" "New terminal" "Session"
      "terminal";
    (* feature-plugins *)
    (* btw.tsx slash { name: "btw", aliases: ["side"] } (2.7) *)
    cmd ~context:Feature ~arguments:true ~aliases:[ "side" ]
      ~description:
        "One-shot answer from the session's context without adding to \
         the conversation"
      "session.aside" "Ask a side question" "Session" "btw";
    cmd ~context:Feature "diff.open" "Open diff viewer" "VCS" "diff";
    cmd ~context:Feature "plugins.list" "Plugins" "System" "plugins";
    cmd ~context:Feature "stats.open" "Usage statistics" "System"
      "stats";
    (* user addition 2026-12-23: no upstream /memory slash *)
    cmd ~context:App ~arguments:true
      ~description:"Global memory on|off|status" "memory.toggle"
      "Global memory" "System" "memory";
    (* user addition 2026-12-23: no upstream /fps slash *)
    cmd ~context:App ~arguments:true
      ~description:"Show FPS on|off|status" "fps.toggle"
      "Show FPS" "System" "fps";
    (* user addition 2026-12-28: info-bar icon legend *)
    cmd ~context:App
      ~description:"Explain the info-bar icons" "icon.mean"
      "Icon meanings" "System" "icon-mean";
    (* user addition 2026-12-29: transcript file-path preview;
       no argument lists recent files, an argument opens it *)
    cmd ~context:App ~arguments:true
      ~description:"Preview a file mentioned in the conversation"
      "file.preview" "Preview file" "System" "files";
    (* user addition 2026-12-31: no upstream
       /kill-currentsession; stop the other terminal driving
       this session so this one can continue *)
    cmd ~context:Session
      ~description:
        "Stop the other terminal driving this session"
      "session.kill-current" "Kill current session owner" "Session"
      "kill-currentsession";
  ]

(* Render-time translation of a registry entry. *)
let localized c =
  {
    c with
    title = I18n.tr c.title;
    description = Option.map I18n.tr c.description;
    group = I18n.tr c.group;
  }

let resolve name =
  List.find_opt
    (fun c -> c.name = name || List.mem name c.aliases)
    registry

let is_slash_name name = resolve name <> None

(* routes/session baseCommands register only on the session
   route; the home prompt's autocomplete must not offer them
   (they otherwise crowd /mo ranking: timeline/rename/compact
   ahead of automation/btw/review). *)
let is_session_command_name name =
  match resolve name with
  | Some c -> c.context = Session
  | None -> false

(* autocomplete.tsx commands(): keymap slash commands + server
   commands, sorted by display, padded to longest display/alias + 2. *)
type server_command = {
  server_name : string;
  server_description : string option;
}

(* plugin/goal.ts ctx.command.transform: /goal is a server command,
   always registered, queueable like other server commands. *)
let goal_server_command =
  {
    server_name = "goal";
    server_description =
      Some "keep working until an objective is met [pause|resume|clear]";
  }

(* External TUI plugin keymap commands with a slash entry
   (plugin api keymap.layer): named commands only, description
   falls back to title, arguments commands insert "/name ". *)
type plugin_command = {
  plugin_id : string; (* keymap command id *)
  plugin_owner : string option; (* owning TUI plugin *)
  plugin_name : string;
  plugin_aliases : string list;
  plugin_description : string option;
  plugin_arguments : bool;
}

(* builtin server commands (core plugin/command.ts init/review,
   tool/plugin/automation.ts automation, plugin/goal.ts goal):
   always registered, queueable like other server commands *)
let builtin_server_commands =
  [
    ("goal", "keep working until an objective is met [pause|resume|clear]");
    ( "automation",
      "create an automation, or list, update, pause, resume and \
       delete this project's automations" );
    ("review", "review changes [commit|branch|pr], defaults to uncommitted");
    ("init", "guided AGENTS.md setup");
  ]

let is_builtin_server_command name =
  List.mem_assoc name builtin_server_commands

let completion_options ?(server = []) ?(plugin = []) ?(in_session = true)
    ?(goal_enabled = true) ?(automation_enabled = true)
    ?(highlights = false) ?(update = false) ?(restart = false)
    ?(find = false) ?(redo = false) ?(terminal = true) () :
    Tui_input.completion_option list =
  let enabled c =
    (c.context <> Session || in_session)
    &&
    match c.name with
    | "highlights" -> highlights
    | "update" -> update
    | "restart" -> restart
    | "find" -> find
    | "redo" -> redo
    | "terminal" -> terminal
    | _ -> true
  in
  let builtin =
    registry |> List.filter enabled
    |> List.map (fun c ->
           Tui_input.completion_option ~kind:Tui_input.OCommand
             ~display:("/" ^ c.name) ~aliases:c.aliases
             ~takes_arguments:c.arguments
             ?description:
               (Some
                  (I18n.tr
                     (Option.value c.description ~default:c.title)))
             c.name)
  in
  let server =
    List.fold_left
      (fun acc (name, description) ->
        if List.exists (fun s -> s.server_name = name) acc then acc
        else
          {
            server_name = name;
            server_description = Some description;
          }
          :: acc)
      server
      (builtin_server_commands
       |> List.filter (fun (name, _) ->
              (goal_enabled || name <> "goal")
              && (automation_enabled || name <> "automation")))
  in
  let server_options =
    List.map
      (fun s ->
        Tui_input.completion_option ~kind:Tui_input.OCommand
          ~display:("/" ^ s.server_name) ~queueable:true
          ?description:(Option.map I18n.tr s.server_description)
          s.server_name)
      server
  in
  let plugin_options =
    List.map
      (fun c ->
        Tui_input.completion_option ~kind:Tui_input.OCommand
          ~display:("/" ^ c.plugin_name) ~aliases:c.plugin_aliases
          ~takes_arguments:c.plugin_arguments
          ~command_id:c.plugin_id ?plugin_owner:c.plugin_owner
          ?description:c.plugin_description
          c.plugin_name)
      plugin
  in
  let all =
    (* command_items: localeCompare order, displays padded to the
       widest name or alias in UTF-16 units, plus two *)
    List.sort
      (fun (a : Tui_input.completion_option) b ->
        Fuzzy.locale_compare a.display b.display)
      (builtin @ plugin_options @ server_options)
  in
  let max_len =
    List.fold_left
      (fun acc (o : Tui_input.completion_option) ->
        List.fold_left
          (fun acc alias -> max acc (Tui_input.utf16_length alias + 1))
          (max acc (Tui_input.utf16_length o.display))
          o.aliases)
      0 all
  in
  List.map
    (fun (o : Tui_input.completion_option) ->
      { o with
        Tui_input.display =
          o.display
          ^ String.make
              (max_len + 2 - Tui_input.utf16_length o.display)
              ' '
      })
    all

(* mini/footer.prompt.tsx slashOptions *)
type mini_option = {
  mini_name : string;
  mini_display : string;
  mini_description : string;
}

let mini_builtins =
  [
    ("editor", "compose in your external editor");
    ("settings", "configure Mini transcript output");
    ("new", "start a new session");
    ("compact", "compact older session context to free space");
    ("memory", "global memory on|off|status");
    ("fps", "show FPS on|off|status");
    ("exit", "close OpenCode");
    ("quit", "close OpenCode");
    ("q", "close OpenCode");
  ]

let mini_options ?(server = []) () =
  let hidden = List.map fst mini_builtins in
  let server_options =
    server
    |> List.filter (fun (name, _, _) -> not (List.mem name hidden))
    |> List.map (fun (name, description, source) ->
           {
             mini_name = name;
             mini_display =
               "/" ^ name ^ if source = "mcp" then ":mcp" else "";
             mini_description = description;
           })
  in
  let builtins =
    List.map
      (fun (name, description) ->
        {
          mini_name = name;
          mini_display = "/" ^ name;
          mini_description = I18n.tr description;
        })
      mini_builtins
  in
  List.sort
    (fun a b -> String.compare a.mini_display b.mini_display)
    (server_options @ builtins)
