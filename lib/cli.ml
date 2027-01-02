(* Command surface mirrors opencode v2.6.6 (see docs/ALIGNMENT.md).
   Help text and flag names follow the original CLI; do not invent
   commands, flags, or output formats here. *)

(* version.ts: the build embeds OPENCODE_VERSION / OPENCODE_CHANNEL
   (script/index.ts); unset, this is the aligned release build. *)
(* Build-embedded identity: runtime OPENCODE_CHANNEL /
   OPENCODE_VERSION env vars do not change it (verified against
   the original binary: --version stays opencode v2.6.6). *)
let app_channel, version = Cli_wire.release_identity ()

let global_flags =
  String.concat "\n"
    [
      "GLOBAL FLAGS";
      "  --help, -h                                                          Show help information";
      "  --version, -v                                                       Show version information";
      "  --wizard                                                            Start wizard mode for a command";
      "  --completions <bash|zsh|fish|powershell|sh|pwsh>                    Print shell completion script (choices: bash, zsh, fish, powershell, sh, pwsh)";
      "  --log-level <all|trace|debug|info|warn|warning|error|fatal|none>    Sets the minimum log level (choices: all, trace, debug, info, warn, warning, error, fatal, none)";
      "  --print-logs                                                        Print logs to stderr (server logs require --standalone)";
      "  --proxy [url]                                                       Use a proxy: explicit URL, or bare for local sing-box (opencode-fast addition, not in original opencode)";
      "  --clean-codex                                                       Back up legacy codex plugin state (codex-skin.json, plugin/codex-skin) and exit (opencode-fast addition)";
    ]

let server_global_flags =
  global_flags
  ^ "\n"
  ^ String.concat "\n"
      [
        "  --standalone                                                        Run with a private server instead of the background service";
        "  --server string                                                     Connect to a server URL instead of the background service";
      ]

let root_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  OpenCode command line interface (opencode-fast 0.1.267)";
      "";
      "USAGE";
      "  opencode <subcommand> [flags] [<directory>]";
      "";
      "ARGUMENTS";
      "  directory string    Directory to start OpenCode in (optional)";
      "";
      "FLAGS";
      "  --standalone            Run with a private server instead of the background service";
      "  --server string         Connect to a server URL instead of the background service";
      "  --auto                  Auto-approve permissions that are not explicitly denied";
      "  --continue, -c          Continue the last session";
      "  --session, -s string    Session ID to continue, or to create if it does not exist";
      "  --prompt, -p string     Prompt to use";
      "";
      global_flags;
      "";
      "SUBCOMMANDS";
      "  upgrade, update    Upgrade OpenCode to the latest or a specific version";
      "  uninstall          Uninstall OpenCode, keeping session data, configuration, and state";
      "  acp                Start an Agent Client Protocol server";
      "  api                Make a request to the running server";
      "  debug              Debugging and troubleshooting tools";
      "  auth               manage integrations and credentials";
      "  mcp                Manage MCP (Model Context Protocol) servers";
      "  plugin             Manage plugins";
      "  models             List all available models";
      "  stats              Show shareable usage statistics";
      "  mini               Start the minimal interactive interface";
      "  run                Run OpenCode with a message";
      "  session            Manage sessions";
      "  service            Manage the background server";
      "  reload             Reload configuration";
      "  machine            Manage remote machines";
      "  pair               Print one-time links to connect a browser or app";
      "  serve              Start the v2 API and web server";
      "";
    ]

let run_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Run OpenCode with a message";
      "";
      "USAGE";
      "  opencode run [flags] [<message...>]";
      "";
      "ARGUMENTS";
      "  message... string    Message to send (optional)";
      "";
      "FLAGS";
      "  --continue, -c            Continue the last session";
      "  --session, -s string      Session ID to continue, or to create if it does not exist";
      "  --fork                    Fork the session before continuing";
      "  --worktree, -w [=name]    Start a new session in a new git worktree, optionally with this name";
      "  --model, -m string        Model to use in the format provider/model#variant";
      "  --agent string            Agent to use";
      "  --format choice           Output format (choices: default, json)";
      "  --file, -f string         File to attach to the message";
      "  --title string            Session title";
      "  --archived                Create the session archived so it stays out of session lists (useful for scripted or CI runs)";
      "  --thinking                Show thinking blocks";
      "  --auto                    Auto-approve permissions that are not explicitly denied";
      "";
      server_global_flags;
      "";
    ]

let mini_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Start the minimal interactive interface";
      "";
      "USAGE";
      "  opencode mini [flags]";
      "";
      "FLAGS";
      "  --continue, -c            Continue the last session";
      "  --session, -s string      Session ID to continue, or to create if it does not exist";
      "  --fork                    Fork the session when continuing";
      "  --replay                  Restore session history on resume and resize (disable with --no-replay)";
      "  --replay-limit integer    Limit replay to the newest N messages (default: 200)";
      "  --model, -m string        Model to use in the format provider/model";
      "  --agent string            Agent to use";
      "  --prompt, -p string       Prompt to use";
      "";
      server_global_flags;
      "";
    ]

let debug_paths_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Show global paths (data, config, cache, state)";
      "";
      "USAGE";
      "  opencode debug paths [flags] [<name>]";
      "";
      "ARGUMENTS";
      "  name choice    Print only one path: db, home, data, config, cache, state, tmp, bin, log, repos (optional)";
      "";
      global_flags;
      "";
    ]


let auth_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  manage integrations and credentials";
      "";
      "USAGE";
      "  opencode auth <subcommand> [flags]";
      "";
      server_global_flags;
      "";
      "SUBCOMMANDS";
      "  list      list integrations and credentials";
      "  login     connect an integration";
      "  logout    log out of a saved account";
      "  export    print stored credentials, including secrets, as JSON";
      "  import    import credentials exported by auth export";
      "  switch    switch the active account for an integration";
      "";
    ]

let auth_list_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  list integrations and credentials";
      "";
      "USAGE";
      "  opencode auth list [flags]";
      "";
      "FLAGS";
      "  --format choice    Output format (choices: default, json)";
      "";
      server_global_flags;
      "";
    ]

let models_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  List all available models";
      "";
      "USAGE";
      "  opencode models [flags]";
      "";
      server_global_flags;
      "";
    ]

let session_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Manage sessions";
      "";
      "USAGE";
      "  opencode session <subcommand> [flags]";
      "";
      server_global_flags;
      "";
      "SUBCOMMANDS";
      "  list      List top-level sessions in the current project, newest first";
      "  delete    Delete a session and its child sessions";
      "  export    Export session data as JSON";
      "  import    Import session data from a JSON file or URL";
      "";
    ]

let session_list_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  List top-level sessions in the current project, newest first";
      "";
      "USAGE";
      "  opencode session list [flags]";
      "";
      "FLAGS";
      "  --max-count, -n integer    Limit to N most recent sessions (default: 100)";
      "  --format choice            Output format (choices: table, json)";
      "";
      server_global_flags;
      "";
    ]

let session_delete_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Delete a session and its child sessions";
      "";
      "USAGE";
      "  opencode session delete [flags] <sessionID>";
      "";
      "ARGUMENTS";
      "  sessionID string    Session ID to delete";
      "";
      server_global_flags;
      "";
    ]

let session_export_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Export session data as JSON";
      "";
      "USAGE";
      "  opencode session export [flags] [<session>]";
      "";
      "ARGUMENTS";
      "  session string    Session ID to export (optional)";
      "";
      "FLAGS";
      "  --sanitize    Redact sensitive transcript and file data";
      "";
      server_global_flags;
      "";
    ]

let session_import_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Import session data from a JSON file or URL";
      "";
      "USAGE";
      "  opencode session import [flags] <file>";
      "";
      "ARGUMENTS";
      "  file string    JSON file or URL to import";
      "";
      "FLAGS";
      "  --directory string    Directory in which to import the session";
      "";
      server_global_flags;
      "";
    ]

let debug_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Debugging and troubleshooting tools";
      "";
      "USAGE";
      "  opencode debug <subcommand> [flags]";
      "";
      global_flags;
      "";
      "SUBCOMMANDS";
      "  agents       List all agents";
      "  config       List configuration sources";
      "  heap-dump    Write a heap snapshot of the running server and print its path";
      "  paths        Show global paths (data, config, cache, state)";
      "";
    ]

let acp_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Start an Agent Client Protocol server";
      "";
      "USAGE";
      "  opencode acp [flags]";
      "";
      "FLAGS";
      "  --login    Run auth login instead of starting the server";
      "";
      global_flags;
      "";
    ]

let stats_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Show shareable usage statistics";
      "";
      "USAGE";
      "  opencode stats [flags]";
      "";
      "FLAGS";
      "  --days integer      Show the last N days; 0 means today";
      "  --year integer      Show a calendar year";
      "  --all               Show lifetime statistics";
      "  --project string    Filter by project ID, or use \".\" for the current project";
      "  --models            Show model usage";
      "  --tools             Show tool reliability";
      "  --cost              Show cost and token details";
      "  --full              Show every detailed section";
      "  --limit integer     Number of rows in detailed sections";
      "  --json              Output statistics as JSON";
      "";
      server_global_flags;
      "";
    ]

let debug_agents_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  List all agents";
      "";
      "USAGE";
      "  opencode debug agents [flags]";
      "";
      server_global_flags;
      "";
    ]

let debug_config_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  List configuration sources";
      "";
      "USAGE";
      "  opencode debug config [flags]";
      "";
      server_global_flags;
      "";
    ]

let debug_heap_dump_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Write a heap snapshot of the running server and print its path";
      "";
      "USAGE";
      "  opencode debug heap-dump [flags]";
      "";
      "FLAGS";
      "  --directory string    Directory to write the snapshot into instead of the server's log directory";
      "";
      global_flags;
      "  --server string                                                     Connect to a server URL instead of the background service";
      "";
    ]

let service_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Manage the background server";
      "";
      "USAGE";
      "  opencode service <subcommand> [flags]";
      "";
      global_flags;
      "";
      "SUBCOMMANDS";
      "  start      Start the background server";
      "  restart    Restart the background server";
      "  status     Show background server status";
      "  stop       Stop the background server";
      "  get        Get service configuration";
      "  set        Set service configuration";
      "  unset      Unset service configuration";
      "";
    ]

let service_simple_help description name =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  " ^ description;
      "";
      "USAGE";
      "  opencode service " ^ name ^ " [flags]";
      "";
      global_flags;
      "";
    ]

let service_get_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Get service configuration";
      "";
      "USAGE";
      "  opencode service get [flags] [<key>] [<name>]";
      "";
      "ARGUMENTS";
      "  key string     Service setting or env (optional)";
      "  name string    Environment variable name (optional)";
      "";
      global_flags;
      "";
    ]

let service_set_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Set service configuration";
      "";
      "USAGE";
      "  opencode service set [flags] <key> <value> [<env-value>]";
      "";
      "ARGUMENTS";
      "  key string          Service setting or env";
      "  value string        Setting value or environment variable name";
      "  env-value string    Environment variable value (optional)";
      "";
      global_flags;
      "";
    ]

let service_unset_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Unset service configuration";
      "";
      "USAGE";
      "  opencode service unset [flags] <key> [<name>]";
      "";
      "ARGUMENTS";
      "  key string     Service setting or env";
      "  name string    Environment variable name (optional)";
      "";
      global_flags;
      "";
    ]

let serve_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Start the v2 API and web server";
      "";
      "USAGE";
      "  opencode serve [flags]";
      "";
      "FLAGS";
      "  --hostname string    ";
      "  --port integer       ";
      "  --cors string        Additional allowed CORS origin (repeat for multiple origins)";
      "  --service            ";
      "  --stdio              ";
      "";
      global_flags;
      "";
    ]

let mcp_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Manage MCP (Model Context Protocol) servers";
      "";
      "USAGE";
      "  opencode mcp <subcommand> [flags]";
      "";
      global_flags;
      "";
      "SUBCOMMANDS";
      "  list      List configured MCP servers and their status";
      "  add       Add an MCP server to your configuration";
      "  auth      Authenticate with an OAuth-capable remote MCP server";
      "  logout    Remove stored OAuth credentials for an MCP server";
      "";
    ]

let mcp_list_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  List configured MCP servers and their status";
      "";
      "USAGE";
      "  opencode mcp list [flags]";
      "";
      server_global_flags;
      "";
    ]

let mcp_add_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Add an MCP server to your configuration";
      "";
      "USAGE";
      "  opencode mcp add [flags] <name> [<command...>]";
      "";
      "ARGUMENTS";
      "  name string          Name of the MCP server";
      "  command... string    Command and arguments for a local server, passed after -- (optional)";
      "";
      "FLAGS";
      "  --url string          URL for a remote MCP server";
      "  --header key=value    HTTP header for a remote server, as name=value";
      "  --env key=value       Environment variable for a local server, as name=value";
      "  --global              Write to the global config instead of the project config";
      "";
      global_flags;
      "";
    ]

let plugin_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Manage plugins";
      "";
      "USAGE";
      "  opencode plugin <subcommand> [flags]";
      "";
      global_flags;
      "";
      "SUBCOMMANDS";
      "  list      List plugins";
      "  add       Install a plugin and add it to the global configuration";
      "  check     Check package plugins for updates";
      "  update    Update package plugins";
      "  remove    Remove a plugin from global configuration";
      "";
    ]

let plugin_list_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  List plugins";
      "";
      "USAGE";
      "  opencode plugin list [flags]";
      "";
      "FLAGS";
      "  --builtin    Include built-in server plugins";
      "";
      server_global_flags;
      "";
    ]

let upgrade_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Upgrade OpenCode to the latest or a specific version";
      "";
      "USAGE";
      "  opencode upgrade [flags] [<target>]";
      "";
      "ARGUMENTS";
      "  target string    Version to upgrade to (with or without a leading v) (optional)";
      "";
      "FLAGS";
      "  --method, -m choice    Installation method to use (choices: curl, npm, pnpm, bun, yarn, vp, brew, winget)";
      "";
      global_flags;
      "";
    ]

let uninstall_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Uninstall OpenCode, keeping session data, configuration, and state";
      "";
      "USAGE";
      "  opencode uninstall [flags]";
      "";
      "FLAGS";
      "  --dry-run      Show what would be removed without removing";
      "  --force, -f    Skip confirmation prompts";
      "";
      global_flags;
      "";
    ]

let api_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Make a request to the running server";
      "";
      "USAGE";
      "  opencode api [flags] <operation | method path...>";
      "";
      "ARGUMENTS";
      "  operation | method path... string OpenAPI operation ID, or an HTTP method followed by a path";
      "";
      "FLAGS";
      "  --data, -d string      Request body";
      "  --header, -H string    Request header in name:value form";
      "  --param key=value      OpenAPI path or query parameter";
      "";
      server_global_flags;
      "";
    ]

let reload_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Reload configuration";
      "";
      "USAGE";
      "  opencode reload [flags]";
      "";
      server_global_flags;
      "";
    ]

let machine_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Manage remote machines";
      "";
      "USAGE";
      "  opencode machine <subcommand> [flags]";
      "";
      server_global_flags;
      "";
      "SUBCOMMANDS";
      "  add       Add a machine and print a one-time join string";
      "  list      List machines";
      "  remove    Remove a machine";
      "  update    Update a machine's worker";
      "";
    ]

let pair_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Print one-time links to connect a browser or app";
      "";
      "USAGE";
      "  opencode pair [flags]";
      "";
      "FLAGS";
      "  --url string    Use an external HTTP(S) server URL in pairing links";
      "  --remote        Pair through the OpenTunnel remote address, enabling remote access if needed (exposes the server to the internet)";
      "  --yes, -y       Accept exposing the server to the internet when --remote enables remote access for the first time (required without an interactive terminal)";
      "";
      global_flags;
      "";
    ]

let auth_login_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  connect an integration";
      "";
      "USAGE";
      "  opencode auth login [flags] [<target>]";
      "";
      "ARGUMENTS";
      "  target string    Integration ID, name, or well-known provider URL (optional)";
      "";
      "FLAGS";
      "  --method string    Authentication method ID";
      "  --answer string    Provider form answer (key=value; repeat for multiple fields)";
      "";
      server_global_flags;
      "";
    ]

let login_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Connect an integration (alias for auth login)";
      "";
      "USAGE";
      "  opencode login [flags] [<target>]";
      "";
      "ARGUMENTS";
      "  target string    Integration ID, name, or well-known provider URL (optional)";
      "";
      "FLAGS";
      "  --method string    Authentication method ID";
      "  --answer string    Provider form answer (key=value; repeat for multiple fields)";
      "";
      server_global_flags;
      "";
    ]

let auth_logout_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  log out of a saved account";
      "";
      "USAGE";
      "  opencode auth logout [flags] [<target>] [<credential>]";
      "";
      "ARGUMENTS";
      "  target string        Integration ID or name (optional)";
      "  credential string    Credential ID or label (opens an account picker when omitted) (optional)";
      "";
      server_global_flags;
      "";
    ]

let auth_export_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  print stored credentials, including secrets, as JSON";
      "";
      "USAGE";
      "  opencode auth export [flags] [<target>]";
      "";
      "ARGUMENTS";
      "  target string    Integration ID or name (exports every integration when omitted) (optional)";
      "";
      server_global_flags;
      "";
    ]

let auth_import_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  import credentials exported by auth export";
      "";
      "USAGE";
      "  opencode auth import [flags] [<file>]";
      "";
      "ARGUMENTS";
      "  file string    JSON file to import (reads stdin when omitted) (optional)";
      "";
      server_global_flags;
      "";
    ]

let auth_switch_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  switch the active account for an integration";
      "";
      "USAGE";
      "  opencode auth switch [flags] [<target>] [<credential>]";
      "";
      "ARGUMENTS";
      "  target string        Integration ID or name (optional)";
      "  credential string    Credential ID or label (opens an account picker when omitted) (optional)";
      "";
      server_global_flags;
      "";
    ]

let mcp_auth_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Authenticate with an OAuth-capable remote MCP server";
      "";
      "USAGE";
      "  opencode mcp auth [flags] [<name>]";
      "";
      "ARGUMENTS";
      "  name string    Name of the MCP server (optional)";
      "";
      server_global_flags;
      "";
    ]

let mcp_logout_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Remove stored OAuth credentials for an MCP server";
      "";
      "USAGE";
      "  opencode mcp logout [flags] <name>";
      "";
      "ARGUMENTS";
      "  name string    Name of the MCP server";
      "";
      server_global_flags;
      "";
    ]

let plugin_add_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Install a plugin and add it to the global configuration";
      "";
      "USAGE";
      "  opencode plugin add [flags] <package>";
      "";
      "ARGUMENTS";
      "  package string    npm registry or Git package specifier";
      "";
      global_flags;
      "";
    ]

let plugin_check_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Check package plugins for updates";
      "";
      "USAGE";
      "  opencode plugin check [flags] [<target>]";
      "";
      "ARGUMENTS";
      "  target string    Configured package target (optional)";
      "";
      server_global_flags;
      "";
    ]

let plugin_update_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Update package plugins";
      "";
      "USAGE";
      "  opencode plugin update [flags] [<target>]";
      "";
      "ARGUMENTS";
      "  target string    Configured package target; omit to update all outdated plugins (optional)";
      "";
      server_global_flags;
      "";
    ]

let plugin_remove_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Remove a plugin from global configuration";
      "";
      "USAGE";
      "  opencode plugin remove [flags] <package>";
      "";
      "ARGUMENTS";
      "  package string    configured package specifier";
      "";
      global_flags;
      "";
    ]

let machine_add_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Add a machine and print a one-time join string";
      "";
      "USAGE";
      "  opencode machine add [flags] <name>";
      "";
      "ARGUMENTS";
      "  name string    Name of the machine";
      "";
      "FLAGS";
      "  --url string    Use an external HTTP(S) server URL in the join string";
      "  --replace       Replace the key of an already-paired machine";
      "";
      server_global_flags;
      "";
    ]

let machine_list_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  List machines";
      "";
      "USAGE";
      "  opencode machine list [flags]";
      "";
      server_global_flags;
      "";
    ]

let machine_remove_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Remove a machine";
      "";
      "USAGE";
      "  opencode machine remove [flags] <name>";
      "";
      "ARGUMENTS";
      "  name string    Name of the machine";
      "";
      server_global_flags;
      "";
    ]

let machine_update_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Update a machine's worker";
      "";
      "USAGE";
      "  opencode machine update [flags] [<name>]";
      "";
      "ARGUMENTS";
      "  name string    Name of the machine (optional)";
      "";
      "FLAGS";
      "  --all          Update every online machine";
      "  --to string    Worker version to update to, such as 0.2.0 (default: the one this server recommends)";
      "  --force        Stop running commands and port forwards instead of waiting for them";
      "  --wait         Wait until each machine reconnects on the new version";
      "";
      server_global_flags;
      "";
    ]

let help_text = root_help

let is_directory path =
  try Sys.is_directory path with Sys_error _ -> false

let bool_expected =
  "\"true\" | \"yes\" | \"on\" | \"1\" | \"y\" | \"false\" | \"no\" | \"off\" | \
   \"0\" | \"n\""

let bool_of_string_opt = function
  | "true" | "yes" | "on" | "1" | "y" -> Some true
  | "false" | "no" | "off" | "0" | "n" -> Some false
  | _ -> None

let split_eq arg =
  match String.index_opt arg '=' with
  | Some i when i > 0 ->
      (String.sub arg 0 i, Some (String.sub arg (i + 1) (String.length arg - i - 1)))
  | _ -> (arg, None)

(* A help/version token: long, --h/--v, short, =bool forms, and
   short clusters containing h/v (Effect CLI cluster parsing;
   verified: -hv, -vh, -ch, -xh all show help). Tokens after [--]
   are positionals, never help/version. *)
let cluster_chars arg =
  let name, _ = split_eq arg in
  if
    String.length name > 1 && name.[0] = '-' && name.[1] <> '-'
  then
    Some
      (List.init (String.length name - 1) (fun i -> name.[i + 1]))
  else None

let help_version_token kind arg =
  let long, short = if kind = `Help then ("--help", 'h') else ("--version", 'v') in
  let name, inline = split_eq arg in
  if name = long || name = "--" ^ String.make 1 short
     || name = "-" ^ String.make 1 short
  then
    match inline with
    | None -> `Valid
    | Some "" -> `Missing
    | Some value -> (
        match bool_of_string_opt value with
        | Some _ -> `Valid
        | None -> `Invalid value)
  else
    match cluster_chars arg with
    | Some chars when List.mem short chars -> (
        (* Cluster: the inline value belongs to the last char
           (-hv=true is help, -vh=bogus invalid help, -hc=bogus
           valid help); earlier chars are bare occurrences. *)
        let last = List.nth chars (List.length chars - 1) in
        let single =
          List.length (List.filter (( = ) short) chars) = 1
        in
        match inline with
        | Some "" when last = short && single -> `Missing
        | Some value
          when last = short && single && bool_of_string_opt value = None ->
            `Invalid value
        | _ -> `Valid)
    | _ -> `No

let scan_help_version kind args =
  let short = if kind = `Help then 'h' else 'v' in
  let rec go valid invalid = function
    | [] | "--" :: _ -> (valid, invalid)
    | arg :: rest -> (
        match help_version_token kind arg with
        | `Valid ->
            (* Each cluster char is an occurrence: -hh and
               -hv=false --help are duplicate help. *)
            let occurrences =
              let name, _ = split_eq arg in
              if
                List.mem name
                  [ "--help"; "--version"; "--h"; "--v"; "-h"; "-v" ]
              then 1
              else
                match cluster_chars arg with
                | Some chars ->
                    List.length (List.filter (( = ) short) chars)
                | None -> 1
            in
            go (valid + occurrences) invalid rest
        | `Missing ->
            go valid
              (invalid
              @ [
                  Printf.sprintf "Missing value for flag %s. Expected %s"
                    (if kind = `Help then "--help" else "--version")
                    bool_expected;
                ])
              rest
        | `Invalid value ->
            go valid
              (invalid
              @ [
                  Printf.sprintf
                    "Invalid value for flag %s: %S. Expected %s"
                    (if kind = `Help then "--help" else "--version")
                    value bool_expected;
                ])
              rest
        | `No -> go valid invalid rest)
  in
  go 0 [] args

let has_help args = fst (scan_help_version `Help args) > 0

let has_version args = fst (scan_help_version `Version args) > 0

(* Effect CLI error shape: help on stdout, blank line + ERROR block
   on stderr, exit 1 (verified against the original binary).
   Multiple parse errors print ERRORS with one error per line; the
   message carries the leading S. *)
(* OPENCODE_PRINT_LOGS=1 (observability/logging.ts): the cli
   starting line on stderr before anything else, and a cli
   process failed line on failure. --print-logs alone does not
   emit these for help/version (verified against the original
   binary). Timestamp/run id are per-process, as in the
   original. *)
exception Cli_exit of int

let print_logs_state : (string * string list * bool) option ref = ref None

let log_timestamp () =
  let now = Unix.gettimeofday () in
  let tm = Unix.gmtime now in
  let ms = int_of_float ((now -. floor now) *. 1000.) in
  Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ" (tm.Unix.tm_year + 1900)
    (tm.Unix.tm_mon + 1) tm.Unix.tm_mday tm.Unix.tm_hour tm.Unix.tm_min
    tm.Unix.tm_sec ms

let json_escape text =
  let buffer = Buffer.create (String.length text + 8) in
  String.iter
    (fun c ->
      match c with
      | '"' -> Buffer.add_string buffer "\\\""
      | '\\' -> Buffer.add_string buffer "\\\\"
      | '\n' -> Buffer.add_string buffer "\\n"
      | '\r' -> Buffer.add_string buffer "\\r"
      | '\t' -> Buffer.add_string buffer "\\t"
      | c when Char.code c < 0x20 ->
          Buffer.add_string buffer (Printf.sprintf "\\u%04x" (Char.code c))
      | c -> Buffer.add_char buffer c)
    text;
  Buffer.contents buffer

let log_args args =
  "["
  ^ String.concat ","
      (List.map (fun arg -> "\\\"" ^ json_escape arg ^ "\\\"") args)
  ^ "]"

(* util/observability/logging.ts minimumLogLevel: OPENCODE_LOG_LEVEL
   DEBUG/INFO/WARN/ERROR (any case), anything else means INFO.
   The cli starting line is INFO, cli process failed is ERROR. *)
let log_level_rank () =
  match Sys.getenv_opt "OPENCODE_LOG_LEVEL" with
  | Some value -> (
      match String.uppercase_ascii value with
      | "DEBUG" -> 0
      | "INFO" -> 1
      | "WARN" -> 2
      | "ERROR" -> 3
      | _ -> 1)
  | None -> 1

(* cli/index.ts loggedArgs: values after [service set] (or
   [service set env <name>]) may be secrets and are redacted. *)
let logged_args args =
  let rec find index = function
    | "service" :: "set" :: rest ->
        index
        + (match rest with "env" :: _ -> 4 | _ -> 3)
    | _ :: rest -> find (index + 1) rest
    | [] -> List.length args
  in
  let kept = find 0 args in
  List.mapi (fun index arg -> if index < kept then arg else "<redacted>") args

(* Observability file logger: every process appends to
   <log>/opencode.log; OPENCODE_PRINT_LOGS=1 also mirrors to
   stderr. Global directories are created first, as
   Global.acquire does before any command runs. *)
let log_trim_started = ref false

let append_log_line line =
  try
    let paths = Platform.Paths.current () in
    Platform.Paths.ensure_directories paths;
    if not !log_trim_started then begin
      log_trim_started := true;
      let target =
        Filename.concat paths.Platform.Paths.log "opencode.log"
      in
      Logging.trim target;
      (* fileLogger: repeat trim spaced LOG_TRIM_INTERVAL (1 hour)
         for the life of the process, not only at first write. *)
      ignore
        (Thread.create
           (fun () ->
             let rec loop () =
               Thread.delay Logging.log_trim_interval_seconds;
               Logging.trim target;
               loop ()
             in
             loop ())
           ())
    end;
    let channel =
      open_out_gen
        [ Open_append; Open_creat; Open_binary ]
        0o666
        (Filename.concat paths.Platform.Paths.log "opencode.log")
    in
    output_string channel line;
    close_out channel
  with Sys_error _ | Unix.Unix_error _ -> ()

let print_logs_start args =
  let args = logged_args args in
  let seed =
    int_of_float (Unix.gettimeofday () *. 1000.) lxor Unix.getpid ()
  in
  let run_id = Printf.sprintf "%08x" (seed land 0xffffffff) in
  let print_logs_flag =
    let rec scan state = function
      | [] | "--" :: _ -> state
      | "--print-logs" :: rest -> scan true rest
      | "--no-print-logs" :: rest -> scan false rest
      | arg :: rest ->
          let name, inline = split_eq arg in
          if name = "--print-logs" then
            scan
              (match inline with
               | Some value -> bool_of_string_opt value = Some true
               | None -> true)
              rest
          else if name = "--no-print-logs" then scan false rest
          else scan state rest
    in
    scan false args
  in
  print_logs_state := Some (run_id, args, print_logs_flag);
  if log_level_rank () <= 1 then begin
    let line =
      Printf.sprintf
        "timestamp=%s level=INFO run=%s message=\"cli starting\" \
         version=%s channel=%s local=false args=\"%s\" role=cli\n"
        (log_timestamp ()) run_id version app_channel (log_args args)
    in
    append_log_line line;
    if Sys.getenv_opt "OPENCODE_PRINT_LOGS" = Some "1" then
      prerr_string line
  end
  else
    (* Directories still exist even when the INFO line is
       filtered out by the log level. *)
    (try Platform.Paths.ensure_directories (Platform.Paths.current ())
     with Sys_error _ | Unix.Unix_error _ -> ())

let print_logs_failed cause =
  match !print_logs_state with
  | None -> ()
  | Some (run_id, args, _) when log_level_rank () <= 3 ->
      let line =
        Printf.sprintf
          "timestamp=%s level=ERROR run=%s message=\"cli process \
           failed\" cause=\"%s\" args=\"%s\" role=cli\n"
          (log_timestamp ()) run_id cause (log_args args)
      in
      append_log_line line;
      if Sys.getenv_opt "OPENCODE_PRINT_LOGS" = Some "1" then
        prerr_string line
  | Some _ -> ()

(* Handler failure with the original's stack frames (Cause.pretty
   shape); caught in [run]'s guard. The kind mirrors Effect:
   Effect.fail is Fail, a thrown error is Die; it only shows in
   the OPENCODE_PRINT_LOGS cause. *)
type handler_cause = Fail | Die

exception Handler_error of handler_cause * string * string list

(* Preformatted Cause.pretty (named error + frames + [cause] chain),
   e.g. NpmInstallFailedError / UnknownError tryPromise. *)
exception Handler_pretty of handler_cause * string

let handler_fail message frames = Handler_error (Fail, message, frames)
let handler_die message frames = Handler_error (Die, message, frames)

let error_exit ?(handler_log = false) help message =
  print_string help;
  if
    String.length message > 0
    && (message.[0] = '\n'
       || (String.length message > 1 && message.[0] = 'S'
          && message.[1] = '\n'))
  then Printf.eprintf "\nERROR%s\n" message
  else Printf.eprintf "\nERROR\n  %s\n" message;
  print_logs_failed
    "Cause([Fail(~effect/cli/CliError/ShowHelp: Help requested)])";
  (* Root handler ShowHelp (unknown directory/command) with
     --print-logs: the original also mirrors the cli process
     failed line to stderr, even at --log-level none; plain
     parse errors do not. *)
  (if handler_log && Sys.getenv_opt "OPENCODE_PRINT_LOGS" <> Some "1" then
     match !print_logs_state with
     | Some (run_id, args, true) ->
         prerr_string
           (Printf.sprintf
              "timestamp=%s level=ERROR run=%s message=\"cli process \
               failed\" \
               cause=\"Cause([Fail(~effect/cli/CliError/ShowHelp: Help \
               requested)])\" args=\"%s\" role=cli\n"
              (log_timestamp ()) run_id (log_args args))
     | _ -> ());
  1

let format_errors = function
  | [ error ] -> "  " ^ error |> fun s -> "\n" ^ s
  | errors -> "S\n  " ^ String.concat "\n  " errors

let print_version () =
  print_endline ("opencode v" ^ version);
  0

(* Startup dependency gate (user-requested first-run list +
   install prompt): armed in [run] for every invocation but
   only flushed by a real startup command (root TUI, run, mini,
   serve, acp) after its arguments parse, so parse errors,
   help/version, wizard and management commands never print
   the list. *)
let deps_gate_pending = ref false

let flush_deps_gate () =
  if !deps_gate_pending then begin
    deps_gate_pending := false;
    let gate =
      Platform.Deps.gate
        ~bin:(Some (Platform.Paths.current ()).bin)
        ~state_dir:(Platform.Paths.current ()).state
        ~interactive:(Unix.isatty Unix.stdin && Unix.isatty Unix.stderr)
        ~read_line:(fun () ->
          try Some (input_line stdin) with End_of_file -> None)
        ~write:(fun text ->
          prerr_string text;
          flush stderr)
        ~run_command:Platform.Deps.run_install ~euid:(Unix.geteuid ()) ()
    in
    match (gate.Platform.Deps.exit_code, gate.Platform.Deps.message) with
    | Some code, message ->
        prerr_endline message;
        raise (Cli_exit code)
    | None, "" -> ()
    | None, warning -> prerr_endline warning
  end

(* Did-you-mean: Levenshtein distance <= 2 on dash-stripped names,
   candidates are the command's own flags (global flags and
   help/version excluded; verified against the original binary). *)
let levenshtein a b =
  let la = String.length a and lb = String.length b in
  let prev = Array.init (lb + 1) (fun j -> j) in
  for i = 1 to la do
    let cur = Array.make (lb + 1) i in
    for j = 1 to lb do
      let cost = if a.[i - 1] = b.[j - 1] then 0 else 1 in
      cur.(j) <-
        min (min (prev.(j) + 1) (cur.(j - 1) + 1)) (prev.(j - 1) + cost)
    done;
    Array.blit cur 0 prev 0 (lb + 1)
  done;
  prev.(lb)

let strip_dashes name =
  let rec go i =
    if i < String.length name && name.[i] = '-' then go (i + 1) else i
  in
  let i = go 0 in
  String.sub name i (String.length name - i)

let suggestions candidates name =
  let target = strip_dashes name in
  let scored =
    List.map
      (fun candidate -> (candidate, levenshtein target (strip_dashes candidate)))
      candidates
  in
  match scored with
  | [] -> []
  | _ ->
      let best =
        List.fold_left (fun acc (_, d) -> min acc d) max_int scored
      in
      if best > 2 then []
      else
        List.filter_map
          (fun (candidate, d) -> if d = best then Some candidate else None)
          scored

let did_you_mean candidates name =
  match suggestions candidates name with
  | [] -> ""
  | found ->
      "\n\n  Did you mean this?\n"
      ^ String.concat "\n" (List.map (fun c -> "    " ^ c) found)

let unrecognized_flag ~command ~candidates name =
  Printf.sprintf "Unrecognized flag: %s in command %s%s" name command
    (did_you_mean candidates name)

let unknown_subcommand ~command ~candidates name =
  Printf.sprintf "Unknown subcommand %S for %S%s" name command
    (did_you_mean candidates name)

let unexpected_positionals extras =
  match extras with
  | [ extra ] -> Printf.sprintf "Unexpected positional argument: %S" extra
  | _ ->
      "Unexpected positional arguments: "
      ^ String.concat ", " (List.map (Printf.sprintf "%S") extras)

(* --- generic flag parsing for the wired subcommands --- *)

type parsed = {
  values : (string * string) list;
  bools : string list;
  positionals : string list;
}

let global_value_flags =
  [ ("--server", "--server"); ("--log-level", "--log-level");
    ("--completions", "--completions") ]

let global_bool_flags = [ "--standalone"; "--print-logs"; "--wizard" ]

let expected_of_flag ~command canonical =
  match (command, canonical) with
  | _, "--log-level" ->
      "all | trace | debug | info | warn | warning | error | fatal | none"
  | _, "--completions" -> "bash | zsh | fish | powershell | sh | pwsh"
  | "opencode auth list", "--format" -> "default | json"
  | "opencode session list", "--format" -> "table | json"
  | "opencode upgrade", "--method" ->
      "curl | npm | pnpm | bun | yarn | vp | brew | winget"
  | "opencode mcp add", ("--header" | "--env") -> "key=value"
  | "opencode api", "--param" -> "key=value"
  | _, ("--port" | "--days" | "--year" | "--limit" | "--max-count"
       | "--replay-limit") ->
      "integer"
  | _ -> "string"

let missing_value_message ~command canonical =
  Printf.sprintf "Missing value for flag %s. Expected: %s" canonical
    (expected_of_flag ~command canonical)

(* Integer flags (commands.ts Flag.Int + optional Schema checks):
   the value first parses as a finite decimal number (non-numeric
   text reports "a string representing a finite number"), then
   must be a safe integer ("Expected an integer" for 1.5, .5,
   5e-1 and magnitudes past 2^53-1), then the per-flag schema
   range. Verified against the original binary: +5, 007 and 1e3
   are accepted; 0x10, 5., Infinity and NaN are not numeric. *)
let int_flag_range = function
  | "--days" -> Some (0, None)
  | "--year" -> Some (1970, Some 9999)
  | "--limit" | "--max-count" -> Some (1, None)
  | "--port" -> Some (0, Some 65535)
  | "--replay-limit" -> None
  | _ -> None

let is_int_flag canonical =
  List.mem canonical
    [ "--port"; "--days"; "--year"; "--limit"; "--max-count";
      "--replay-limit" ]

let parse_int_flag canonical text =
  let invalid expected =
    Error
      (Printf.sprintf "Invalid value for flag %s: %S. %s" canonical text
         expected)
  in
  let numeric =
    let n = String.length text in
    let digit i = i < n && text.[i] >= '0' && text.[i] <= '9' in
    let rec digits i = if digit i then digits (i + 1) else i in
    let i = if n > 0 && (text.[0] = '+' || text.[0] = '-') then 1 else 0 in
    let int_end = digits i in
    let mantissa_end, mantissa_ok =
      if int_end > i then
        if int_end < n && text.[int_end] = '.' then
          let frac_end = digits (int_end + 1) in
          (frac_end, frac_end > int_end + 1)
        else (int_end, true)
      else if i < n && text.[i] = '.' then
        let frac_end = digits (i + 1) in
        (frac_end, frac_end > i + 1)
      else (i, false)
    in
    if not mantissa_ok then false
    else if mantissa_end = n then true
    else if text.[mantissa_end] = 'e' || text.[mantissa_end] = 'E' then
      let j =
        if
          mantissa_end + 1 < n
          && (text.[mantissa_end + 1] = '+'
             || text.[mantissa_end + 1] = '-')
        then mantissa_end + 2
        else mantissa_end + 1
      in
      let exp_end = digits j in
      exp_end > j && exp_end = n
    else false
  in
  if not numeric then
    invalid "Expected a string representing a finite number"
  else
    let value = float_of_string text in
    if
      (not (Float.is_integer value))
      || abs_float value > 9007199254740991.
    then invalid "Expected an integer"
    else
      let n = int_of_float value in
      (* Schema range errors echo the normalized number, not the
         raw token (+0 / 0e3 / -0 report "0", +70000 reports
         "70000"); the finite/integer errors above echo the raw
         token. Verified against the original binary. *)
      let invalid_schema expected =
        Error
          (Printf.sprintf "Invalid value for flag %s: %S. %s" canonical
             (string_of_int n) expected)
      in
      match int_flag_range canonical with
      | Some (minimum, None) when n < minimum ->
          invalid_schema
            (Printf.sprintf
               "Expected: Schema validation failed: Expected a value \
                greater than or equal to %d"
               minimum)
      | Some (minimum, Some maximum) when n < minimum || n > maximum ->
          invalid_schema
            (Printf.sprintf
               "Expected: Schema validation failed: Expected a value \
                between %d and %d"
               minimum maximum)
      | _ -> Ok n

(* Empty inline value (--format=): choice/integer flags report a
   missing value with the validation phrasing; string flags accept
   the empty string (verified against the original binary). *)
let empty_value_message ~command canonical =
  let expected = expected_of_flag ~command canonical in
  if expected = "integer" then
    Some
      (Printf.sprintf
         "Missing value for flag %s. Expected a string representing a \
          finite number"
         canonical)
  else if String.contains expected '|' then
    Some
      (Printf.sprintf "Missing value for flag %s. Expected: %s" canonical
         (String.concat " | "
            (List.map
               (fun choice -> Printf.sprintf "%S" (String.trim choice))
               (String.split_on_char '|' expected))))
  else None

let repeatable_flags =
  [ "--answer"; "--header"; "--env"; "--cors"; "--file"; "--param" ]

let flag_like token =
  String.length token > 1 && token.[0] = '-'
  && (token.[1] = '-' || (token.[1] >= 'a' && token.[1] <= 'z')
     || (token.[1] >= 'A' && token.[1] <= 'Z'))

(* Effect CLI: a negative numeric token (-1, -1.5, -.5, -1e3) is a
   positional argument, never a short-flag cluster (verified
   against the original binary). *)
let negative_numeric token =
  let n = String.length token in
  let digit i = i < n && token.[i] >= '0' && token.[i] <= '9' in
  let rec digits i = if digit i then digits (i + 1) else i in
  if n < 2 || token.[0] <> '-' then false
  else
    let int_end = digits 1 in
    let mantissa_end, ok =
      if int_end > 1 then
        if int_end < n && token.[int_end] = '.' then
          let frac_end = digits (int_end + 1) in
          (frac_end, true)
        else (int_end, true)
      else if token.[1] = '.' then
        let frac_end = digits 2 in
        (frac_end, frac_end > 2)
      else (1, false)
    in
    if not ok then false
    else if mantissa_end = n then true
    else if token.[mantissa_end] = 'e' || token.[mantissa_end] = 'E' then
      let j =
        if
          mantissa_end + 1 < n
          && (token.[mantissa_end + 1] = '+'
             || token.[mantissa_end + 1] = '-')
        then mantissa_end + 2
        else mantissa_end + 1
      in
      let exp_end = digits j in
      exp_end > j && exp_end = n
    else false

(* [arity] = (min, max, missing messages by count): positional arity is
   checked before flag value validation, matching Effect CLI
   (verified: api --log-level bogus reports the missing required
   argument, stats extra --log-level bogus the unexpected
   positional). Unknown-flag / missing-value errors still win. *)
let parse_spec ?(server_flags = true) ?arity ~command ~value_flags ~bool_flags
    args =
  let local_candidates =
    List.filter
      (fun name ->
        not (List.mem name [ "--help"; "-h"; "--version"; "-v" ]))
      (bool_flags @ List.map fst value_flags)
  in
  let value_flags =
    value_flags
    @ (if server_flags then global_value_flags
       else
         List.filter
           (fun (name, _) -> name <> "--server")
           global_value_flags)
  in
  let bool_flags =
    bool_flags
    @ (if server_flags then global_bool_flags
       else List.filter (fun name -> name <> "--standalone") global_bool_flags)
  in
  let errors = ref [] in
  (* (is_global, message): local flag validation beats positional
     arity, global flag validation (--log-level/--completions)
     loses to it (verified against the original binary). *)
  let validation = ref [] in
  let add_validation ?(duplicate = false) canonical message =
    let is_global =
      List.mem canonical [ "--log-level"; "--completions"; "--server" ]
    in
    (* Duplicate-occurrence validation beats value validation for
       the same flag (pair --url a --url b reports occurrences). *)
    if duplicate then validation := (is_global, message) :: !validation
    else validation := !validation @ [ (is_global, message) ]
  in
  let counts = ref [] in
  let count canonical =
    let n =
      match List.assoc_opt canonical !counts with
      | Some n -> n + 1
      | None -> 1
    in
    counts := (canonical, n) :: List.remove_assoc canonical !counts;
    if n = 2 && not (List.mem canonical repeatable_flags) then
      add_validation ~duplicate:true canonical
        (Printf.sprintf
           "Invalid value for flag %s: \"2 occurrences\". Expected: at \
            most 1 value"
           canonical)
  in
  (* Short bool aliases share the long flag's canonical name so
     duplicates across spellings count together (-c/--continue). *)
  let bool_canonical name =
    match
      List.assoc_opt name
        [ ("-c", "--continue"); ("-f", "--force"); ("-y", "--yes") ]
    with
    | Some long when List.mem long bool_flags -> long
    | _ -> name
  in
  let add_bool bools canonical value =
    let canonical = bool_canonical canonical in
    count canonical;
    if value then
      if List.mem canonical bools then bools
      else
        canonical
        :: List.filter
             (fun name -> name <> "--no" ^ String.sub canonical 1 (String.length canonical - 1))
             bools
    else
      (* Record the negation so default-true bools (--replay) can
         tell --no-replay from absence. *)
      let marker =
        if String.length canonical > 2 && canonical.[1] = '-' then
          "--no-" ^ String.sub canonical 2 (String.length canonical - 2)
        else canonical
      in
      marker :: List.filter (fun name -> name <> canonical) bools
  in
  let record_value canonical value values =
    (match (canonical, value) with
     | "--log-level", value
       when not
              (List.mem value
                 [ "all"; "trace"; "debug"; "info"; "warn"; "warning";
                   "error"; "fatal"; "none" ]) ->
         add_validation "--log-level"
           (Printf.sprintf
              "Invalid value for flag --log-level: %S. Expected: \
               \"all\" | \"trace\" | \"debug\" | \"info\" | \"warn\" | \
               \"warning\" | \"error\" | \"fatal\" | \"none\""
              value)
     | "--completions", value
       when not
              (List.mem value
                 [ "bash"; "zsh"; "fish"; "powershell"; "sh"; "pwsh" ]) ->
         add_validation "--completions"
           (Printf.sprintf
              "Invalid value for flag --completions: %S. Expected: \
               \"bash\" | \"zsh\" | \"fish\" | \"powershell\" | \"sh\" | \
               \"pwsh\""
              value)
     | "--server", "" ->
         errors :=
           !errors
           @ [
               "Missing value for flag --server. Expected an http(s) \
                server URL or a host such as example.com";
             ]
     | "--server", value
       when (let valid_host_port host =
               let hostname, port =
                 if String.length host > 0 && host.[0] = '[' then
                   match String.index_opt host ']' with
                   | Some i ->
                       ( String.sub host 0 (i + 1),
                         if i + 1 < String.length host
                            && host.[i + 1] = ':'
                         then
                           Some
                             (String.sub host (i + 2)
                                (String.length host - i - 2))
                         else if i + 1 = String.length host then None
                         else Some "" )
                   | None -> (host, Some "")
                 else
                   match String.rindex_opt host ':' with
                   | Some i ->
                       ( String.sub host 0 i,
                         Some
                           (String.sub host (i + 1)
                              (String.length host - i - 1)) )
                   | None -> (host, None)
               in
               hostname <> ""
               && String.for_all
                    (fun c ->
                      (c >= 'a' && c <= 'z')
                      || (c >= 'A' && c <= 'Z')
                      || (c >= '0' && c <= '9')
                      || String.contains "._-[]:" c)
                    hostname
               &&
               match port with
               | None -> true
               | Some port ->
                   port <> ""
                   && String.for_all
                        (fun c -> c >= '0' && c <= '9')
                        port
             in
             let authority =
               match String.index_opt value ':' with
               | Some i
                 when i + 2 < String.length value
                      && String.sub value (i + 1) 2 = "//" ->
                   if
                     not
                       (List.mem (String.sub value 0 i)
                          [ "http"; "https" ])
                   then None
                   else
                     let rest =
                       String.sub value (i + 3)
                         (String.length value - i - 3)
                     in
                     Some
                       (match String.index_opt rest '/' with
                        | Some j -> String.sub rest 0 j
                        | None -> rest)
               | _ ->
                   Some
                     (match String.index_opt value '/' with
                      | Some j -> String.sub value 0 j
                      | None -> value)
             in
             String.exists
               (fun c -> c = ' ' || c = '\t' || c = '\n' || c = '@')
               value
             ||
             match authority with
             | None -> true
             | Some host -> not (valid_host_port host)) ->
         add_validation "--server"
           (Printf.sprintf
              "Invalid value for flag --server: %S. Expected an http(s) \
               server URL or a host such as example.com"
              value)
     | canonical, value
       when expected_of_flag ~command canonical = "key=value" -> (
         match String.index_opt value '=' with
         | None ->
             add_validation canonical
               (Printf.sprintf
                  "Invalid value for flag %s: %S. Expected: Invalid \
                   key=value format. Expected format: key=value, got: %s"
                  canonical value value)
         | Some i when i = 0 || i = String.length value - 1 ->
             add_validation canonical
               (Printf.sprintf
                  "Invalid value for flag %s: %S. Expected: Invalid \
                   key=value format. Both key and value must be \
                   non-empty. Got: %s"
                  canonical value value)
         | Some _ -> ())
     | canonical, value
       when (match (command, canonical) with
             | "opencode auth list", "--format" ->
                 not (List.mem value [ "default"; "json" ])
             | "opencode session list", "--format" ->
                 not (List.mem value [ "table"; "json" ])
             | "opencode upgrade", "--method" ->
                 not
                   (List.mem value
                      [ "curl"; "npm"; "pnpm"; "bun"; "yarn"; "vp"; "brew";
                        "winget" ])
             | _ -> false) ->
         let choices =
           match (command, canonical) with
           | "opencode auth list", _ -> [ "default"; "json" ]
           | "opencode session list", _ -> [ "table"; "json" ]
           | _ ->
               [ "curl"; "npm"; "pnpm"; "bun"; "yarn"; "vp"; "brew";
                 "winget" ]
         in
         add_validation canonical
           (Printf.sprintf "Invalid value for flag %s: %S. Expected: %s"
              canonical value
              (String.concat " | "
                 (List.map (Printf.sprintf "%S") choices)))
     | "--url", value
       when command = "opencode pair" && value <> ""
            && (match Service.parse_server_url value with
                | Ok _ -> false
                | Error _ -> true) ->
         add_validation "--url"
           (Printf.sprintf
              "Invalid value for flag --url: %S. Expected an HTTP(S) \
               server URL without credentials, query parameters, or a \
               fragment"
              value)
     | canonical, value when is_int_flag canonical -> (
         match parse_int_flag canonical value with
         | Ok _ -> ()
         | Error message -> add_validation canonical message)
     | _ -> ());
    (canonical, value) :: values
  in
  let bool_inline ?(negated = false) ?(space_form = false) canonical inline =
    match inline with
    | None -> Some true
    | Some value when negated ->
        (* --no-thinking=false is itself invalid (verified). *)
        errors :=
          !errors
          @ [
              Printf.sprintf
                "Invalid value for flag %s: %S. Expected: omit the value \
                 and use --no-%s%s by itself to set %s to false"
                canonical value
                (String.sub canonical 2 (String.length canonical - 2))
                (if space_form then "" else "=" ^ value)
                canonical;
            ];
        None
    | Some "" ->
        errors :=
          !errors
          @ [
              Printf.sprintf "Missing value for flag %s. Expected %s"
                canonical bool_expected;
            ];
        None
    | Some value -> (
        match bool_of_string_opt value with
        | Some parsed -> Some parsed
        | None ->
            add_validation canonical
              (Printf.sprintf "Invalid value for flag %s: %S. Expected %s"
                 canonical value bool_expected);
            None)
  in
  (* Resolve a long name: exact, --<short> alias, --no-<bool>. *)
  let resolve_long name =
    match List.assoc_opt name value_flags with
    | Some canonical -> `Value canonical
    | None ->
        if List.mem name bool_flags then
          if
            String.length name > 5
            && String.sub name 0 5 = "--no-"
            && List.mem ("--" ^ String.sub name 5 (String.length name - 5))
                 bool_flags
          then
            `Bool
              ("--" ^ String.sub name 5 (String.length name - 5), true)
          else `Bool (name, false)
        else if
          String.length name > 5
          && String.sub name 0 5 = "--no-"
          && List.mem ("--" ^ String.sub name 5 (String.length name - 5))
               bool_flags
        then
          `Bool ("--" ^ String.sub name 5 (String.length name - 5), true)
        else if String.length name = 3 && name.[0] = '-' && name.[1] = '-'
        then
          let short = "-" ^ String.make 1 name.[2] in
          match List.assoc_opt short value_flags with
          | Some canonical -> `Value canonical
          | None ->
              if List.mem short bool_flags then `Bool (short, false)
              else `Unknown
        else `Unknown
  in
  let rec loop values bools pos = function
    | [] -> (values, bools, pos)
    | "--" :: rest -> (values, bools, List.rev pos @ rest |> List.rev)
    | arg :: rest -> (
        let name, inline = split_eq arg in
        if name = "--" && inline <> None then
          (* --=foo: empty flag name is a positional in the
             original (root: No directory or command named). *)
          loop values bools (arg :: pos) rest
        else if String.length name >= 2 && name.[0] = '-' && name.[1] = '-' then
          match resolve_long name with
          | `Value canonical -> (
              count canonical;
              match inline with
              | Some "" -> (
                  match empty_value_message ~command canonical with
                  | Some message ->
                      errors := !errors @ [ message ];
                      loop values bools pos rest
                  | None -> loop (record_value canonical "" values) bools pos rest)
              | Some value -> loop (record_value canonical value values) bools pos rest
              | None -> (
                  match rest with
                  | value :: rest' when not (flag_like value) ->
                      loop (record_value canonical value values) bools pos rest'
                  | _ ->
                      errors :=
                        !errors @ [ missing_value_message ~command canonical ];
                      loop values bools pos rest))
          | `Bool (canonical, negated) -> (
              (* A boolean flag consumes a following boolean literal
                 token as its value (stats --models false,
                 run --thinking true); --no-<bool> <literal> is the
                 omit-the-value error. Verified against the
                 original binary. *)
              let inline, rest, space_form =
                match (inline, rest) with
                | None, next :: rest'
                  when bool_of_string_opt next <> None ->
                    (Some next, rest', true)
                | _ -> (inline, rest, false)
              in
              match bool_inline ~negated ~space_form canonical inline with
              | Some value ->
                  loop values
                    (add_bool bools canonical (value <> negated))
                    pos rest
              | None ->
                  count (bool_canonical canonical);
                  loop values bools pos rest)
          | `Unknown ->
              errors :=
                !errors
                @ [
                    unrecognized_flag ~command ~candidates:local_candidates
                      name;
                  ];
              loop values bools pos rest
        else if negative_numeric arg then
          loop values bools (arg :: pos) rest
        else if String.length name > 1 && name.[0] = '-' then
          (* Short cluster: each character is a flag; a value flag
             takes =value or the next argument only when last. *)
          let chars =
            List.init (String.length name - 1) (fun i -> name.[i + 1])
          in
          let rec cluster values bools = function
            | [] -> loop values bools pos rest
            | [ last ] -> (
                let short = "-" ^ String.make 1 last in
                match List.assoc_opt short value_flags with
                | Some canonical -> (
                    count canonical;
                    match inline with
                    | Some "" -> (
                        match empty_value_message ~command canonical with
                        | Some message ->
                            errors := !errors @ [ message ];
                            loop values bools pos rest
                        | None ->
                            loop (record_value canonical "" values) bools pos rest)
                    | Some value ->
                        loop (record_value canonical value values) bools pos rest
                    | None -> (
                        match rest with
                        | value :: rest' when not (flag_like value) ->
                            loop (record_value canonical value values) bools pos
                              rest'
                        | _ ->
                            errors :=
                              !errors
                              @ [ missing_value_message ~command canonical ];
                            loop values bools pos rest))
                | None ->
                    if List.mem short bool_flags then
                      let inline, rest =
                        match (inline, rest) with
                        | None, next :: rest'
                          when bool_of_string_opt next <> None ->
                            (Some next, rest')
                        | _ -> (inline, rest)
                      in
                      match bool_inline short inline with
                      | Some value ->
                          loop values (add_bool bools short value) pos rest
                      | None ->
                          count (bool_canonical short);
                          loop values bools pos rest
                    else if last = 'h' || last = 'v' then
                      loop values bools pos rest
                    else begin
                      errors :=
                        !errors
                        @ [
                            unrecognized_flag ~command
                              ~candidates:local_candidates short;
                          ];
                      loop values bools pos rest
                    end)
            | char :: more -> (
                let short = "-" ^ String.make 1 char in
                match List.assoc_opt short value_flags with
                | Some canonical ->
                    count canonical;
                    errors :=
                      !errors @ [ missing_value_message ~command canonical ];
                    cluster values bools more
                | None ->
                    if List.mem short bool_flags then
                      cluster values (add_bool bools short true) more
                    else if char = 'h' || char = 'v' then
                      cluster values bools more
                    else begin
                      errors :=
                        !errors
                        @ [
                            unrecognized_flag ~command
                              ~candidates:local_candidates short;
                          ];
                      cluster values bools more
                    end)
          in
          cluster values bools chars
        else loop values bools (arg :: pos) rest)
  in
  let values, bools, pos = loop [] [] [] args in
  let positionals = List.rev pos in
  let arity =
    match arity with
    | Some _ -> arity
    | None ->
        (* Positional arity per command spec (commands.ts). *)
        let spec minimum maximum missing =
          Some (minimum, maximum, missing)
        in
        (match command with
         | "opencode api" ->
             spec 1 (Some 2)
               [ "Missing required argument: operation | method path" ]
         | "opencode mcp add" ->
             spec 1 None [ "Missing required argument: name" ]
         | "opencode plugin add" ->
             spec 1 (Some 1) [ "Missing required argument: package" ]
         | "opencode plugin remove" ->
             spec 1 (Some 1) [ "Missing required argument: package" ]
         | "opencode machine add" | "opencode machine remove"
         | "opencode mcp logout" ->
             spec 1 (Some 1) [ "Missing required argument: name" ]
         | "opencode session delete" ->
             spec 1 (Some 1) [ "Missing required argument: sessionID" ]
         | "opencode session import" ->
             spec 1 (Some 1) [ "Missing required argument: file" ]
         | "opencode service set" ->
             spec 2 (Some 3)
               [ "Missing required argument: key";
                 "Missing required argument: value" ]
         | "opencode service unset" ->
             spec 1 (Some 2) [ "Missing required argument: key" ]
         | "opencode service get" | "opencode auth logout"
         | "opencode auth switch" ->
             spec 0 (Some 2) []
         | "opencode auth login" | "opencode auth export"
         | "opencode auth import" | "opencode session export"
         | "opencode mcp auth"
         | "opencode plugin check" | "opencode plugin update"
         | "opencode machine update" | "opencode upgrade" ->
             spec 0 (Some 1) []
         | "opencode debug paths" -> spec 0 None []
         | "opencode mini" | "opencode auth list" | "opencode models"
         | "opencode session list" | "opencode acp" | "opencode stats"
         | "opencode serve" | "opencode mcp list"
         | "opencode plugin list" | "opencode debug agents"
         | "opencode debug config" | "opencode debug heap-dump"
         | "opencode uninstall" | "opencode reload" | "opencode pair"
         | "opencode machine list" ->
             spec 0 (Some 0) []
         | _ -> None)
  in
  let arity_error =
    match arity with
    | None -> None
    | Some (minimum, maximum, missing) ->
        let count = List.length positionals in
        if count < minimum then
          Some
            (match List.nth_opt missing count with
             | Some message -> message
             | None -> "Missing required argument")
        else
          match maximum with
          | Some maximum when count > maximum ->
              Some
                (unexpected_positionals
                   (List.filteri (fun i _ -> i >= maximum) positionals))
          | _ -> None
  in
  let local_validation =
    List.find_map
      (fun (is_global, message) -> if is_global then None else Some message)
      !validation
  in
  let global_validation =
    List.find_map
      (fun (is_global, message) -> if is_global then Some message else None)
      !validation
  in
  match (!errors, local_validation, arity_error, global_validation) with
  | [], None, None, None ->
      Ok { values = List.rev values; bools = List.rev bools; positionals }
  | [], Some message, _, _ -> Error (format_errors [ message ])
  | [], None, Some message, _ -> Error (format_errors [ message ])
  | [], None, None, Some message -> Error (format_errors [ message ])
  | errors, _, _, _ -> Error (format_errors errors)

let value_of parsed name = List.assoc_opt name parsed.values
let has_bool parsed name = List.mem name parsed.bools

(* Extra positionals beyond [max]: original wording, checked
   before any context load so the error is immediate. *)

let require_positionals ~help ~max parsed =
  match
    let count = List.length parsed.positionals in
    if count <= max then None
    else
      Some
        (unexpected_positionals
           (List.filteri (fun i _ -> i >= max) parsed.positionals))
  with
  | Some message -> raise (Cli_exit (error_exit help message))
  | None -> ()

let positional_error ~max parsed =
  let count = List.length parsed.positionals in
  if count <= max then None
  else
    Some
      (unexpected_positionals
         (List.filteri (fun i _ -> i >= max) parsed.positionals))

(* Unknown subcommand: --help wins over the error and prints the
   parent help (verified against the original binary). *)
let parent_help_wins known = function
  | arg :: _ when List.mem arg known -> false
  | args -> has_help args

(* Parent command dispatch: global flags may precede the
   subcommand (auth --log-level info list), unknown flags before
   a known subcommand report the subcommand help with the parent
   command name, unknown subcommands get Did-you-mean
   suggestions (all verified against the original binary). *)
let is_global_flag_token arg =
  let name, _ = split_eq arg in
  List.mem name
    [ "--server"; "--log-level"; "--completions"; "--standalone";
      "--print-logs"; "--wizard"; "--no-standalone"; "--no-print-logs";
      "--no-wizard"; "--help"; "--h"; "-h"; "--version"; "--v"; "-v" ]

let scan_leading_flags ~value_flags ~bool_flags args =
  let rec scan leading unknowns = function
    | [] -> (List.rev leading, List.rev unknowns, [])
    | "--" :: rest -> (List.rev leading, List.rev unknowns, "--" :: rest)
    | arg :: rest
      when String.length arg > 1 && arg.[0] = '-' && arg <> "-"
           && not (negative_numeric arg) -> (
        let name, inline = split_eq arg in
        if List.mem name value_flags then
          match (inline, rest) with
          | None, value :: rest' when not (flag_like value) ->
              scan (value :: arg :: leading) unknowns rest'
          | _ -> scan (arg :: leading) unknowns rest
        else if
          List.mem name bool_flags || is_global_flag_token arg
          || (String.length name > 5
             && String.sub name 0 5 = "--no-"
             && List.mem
                  ("--" ^ String.sub name 5 (String.length name - 5))
                  bool_flags)
        then scan (arg :: leading) unknowns rest
        else if String.length name >= 2 && name.[1] = '-' then
          scan leading (name :: unknowns) rest
        else
          (* Short cluster: known bool chars stay, unknown chars
             each report; h/v are help/version. *)
          let chars =
            List.init (String.length name - 1) (fun i -> name.[i + 1])
          in
          let unknown_chars =
            List.filter
              (fun c ->
                c <> 'h' && c <> 'v'
                && not (List.mem ("-" ^ String.make 1 c) bool_flags)
                && not (List.mem ("-" ^ String.make 1 c) value_flags))
              chars
          in
          if unknown_chars = [] then scan (arg :: leading) unknowns rest
          else
            scan leading
              (List.rev_map (fun c -> "-" ^ String.make 1 c) unknown_chars
              @ unknowns)
              rest)
    | rest -> (List.rev leading, List.rev unknowns, rest)
  in
  scan [] [] args

let parent_dispatch ~help ~command ~subs args =
  let known = List.map (fun (name, _, _) -> name) subs in
  let leading, unknowns, rest =
    scan_leading_flags
      ~value_flags:[ "--server"; "--log-level"; "--completions" ]
      ~bool_flags:[] args
  in
  let unknown_errors () =
    format_errors
      (List.map (unrecognized_flag ~command ~candidates:[]) unknowns)
  in
  match rest with
  | sub :: sub_rest when List.mem sub known ->
      let _, sub_help, handler =
        List.find (fun (name, _, _) -> name = sub) subs
      in
      if unknowns <> [] && not (has_help args) then
        error_exit sub_help (unknown_errors ())
      else handler (leading @ sub_rest)
  | [] ->
      if has_help args then begin
        print_string help;
        0
      end
      else if has_version args then print_version ()
      else if unknowns <> [] then error_exit help (unknown_errors ())
      else
        (* Validate bare global flags (missing/duplicate/invalid)
           through the generic parser. *)
        let check =
          List.filter
            (fun arg ->
              help_version_token `Help arg = `No
              && help_version_token `Version arg = `No)
            leading
        in
        (match
           parse_spec ~command ~value_flags:[] ~bool_flags:[] check
         with
        | Error message -> error_exit help message
        | Ok _ ->
            print_string help;
            0)
  | "--" :: extras ->
      (* After [--] every token is a positional, never a
         subcommand: auth -- list / auth -- --help are unexpected
         positionals, bare auth -- prints the parent help. *)
      if unknowns <> [] then error_exit help (unknown_errors ())
      else if extras = [] then begin
        print_string help;
        0
      end
      else error_exit help (unexpected_positionals extras)
  | arg :: _ ->
      if has_help args then begin
        print_string help;
        0
      end
      else if unknowns <> [] then error_exit help (unknown_errors ())
      else
        error_exit help (unknown_subcommand ~command ~candidates:known arg)

(* --- runtime context: config + sqlite-backed stores --- *)

type context = {
  mutable config : Config.t;
  mutable config_entries : Config_load.entry list;
  wired : Store_wiring.t option;
  store : Session_store.t;
  mutable credentials : Credential.store;
  mutable catalog : Models_catalog.catalog;
  mutable connected : bool;
  mutable connected_ids : string list;
  (* Recompute connection state from the credential store and
     re-finalize the catalog when it changed (a /connect sign-in
     during the session must surface the paid models, like the
     original's reactive integration/model stores). *)
  refresh_connected : unit -> unit;
  mutable agents : Agent.registry;
  (* Wired subsystems (Cli_wire): formatter service for this
     location, identity token service and goal plugin (built
     lazily through hooks below, their env/generate live further
     down this file), plugin transform commands/default model and
     the loaded plugin host. *)
  formatter : Formatter.t;
  identity_service : unit option ref;
  goal : Goal_wire.t option ref;
  mutable plugin_commands : (string * string option) list;
  mutable plugin_default_model : Model_ref.t option;
  mutable plugin_wiring : Lite_stub.Plugin_wiring.t option;
  (* Server plugin load deferred off the TUI first frame
     (root_tui); run once by the startup thread, merging plugin
     agents/catalog/commands into this context. *)
  deferred_plugin_load : (unit -> unit) option ref;
  (* Catalog load deferred off the TUI first frame (root_tui):
     decoding the models.dev snapshot (marshal cache hit included)
     took ~0.5s before any paint. The startup thread runs this;
     a turn submitted before it lands waits in ensure_catalog. *)
  deferred_catalog_load : (unit -> unit) option ref;
  (* Expand a snapshot-filtered catalog to the full decode (lite:
     a provider outside the usable set just connected). *)
  expand_catalog_load : (unit -> unit) option ref;
  (* Plugin transform re-apply over the landed catalog, running
     in the background after the catalog itself published (the
     /models picker shows cached/free rows at once instead of
     waiting out a full plugin host respawn -- tens of seconds
     with cxu-class plugins). [Some wait] while it runs; a turn
     waits it out in ensure_catalog_full so plugin providers
     route, the picker does not. *)
  catalog_plugins_wait : (unit -> unit) option ref;
  (* Config hot reload (watcher / location.reload): the reload
     rebuilds the catalog over the new config and hands the
     pre-finalize base here so the load_context closures
     (merged_base/catalog_base, discovery overlay, policy
     filter, attribution, free transforms) stay in sync instead
     of resurrecting the startup config on the next refresh.
     Installed by load_context; None keeps the reload's own
     attribution/free fallback. *)
  finalize_reloaded_catalog :
    (Models_catalog.catalog -> Models_catalog.catalog) option ref;
  catalog_mutex : Mutex.t;
  (* Session deep state (inbox/fork/move/revert/form), shared by
     the server handlers and the goal plugin's compact admission,
     attached to the database when wired. *)
  deep : Session_deep.state;
  (* One compaction executor per context (wake coalescing and
     precomputed summaries are per-context state; a process-wide
     single-slot cache rebuilt it whenever contexts alternated). *)
  compaction_executor : Compaction_exec.t option ref;
  (* cxu save mode (user 2026-12-29): per-session cheap
     compaction model override, keyed by session id. Memory
     only -- never written to config, session records, or
     disk; a new session (or a restart) starts off. *)
  compaction_model_override : (string, Message.model_ref) Hashtbl.t;
  compaction_model_override_mutex : Mutex.t;
  (* cxu save call limit (user 2026-12-29): per-session
     dialogue call limit state (limit/rotate switches,
     per-model counts, rotated upstream session id). Memory
     only, keyed by session id; new session starts off. *)
  save_limits : (string, Save_limit.state) Hashtbl.t;
  save_limits_mutex : Mutex.t;
  (* Forced summary model while a save-limit compaction runs
     for a session (save override, else current chat model --
     never the compaction agent). Set/cleared by the trigger
     around the synchronous compaction; summarize reads it. *)
  save_limit_forced_model : (string, Message.model_ref) Hashtbl.t;
  (* Generic upstream session id override registry (plugin
     hook, SDK set/clear/rotate): requests for a session
     carry the override id in identity headers/affinity/
     prompt_cache_key while the UI session is unchanged.
     Memory only; cleared when the session is deleted. *)
  upstream_session_ids : Upstream_session.t;
  (* Config observers + the domain services they feed
     (config/plugin/observers.ts): shell, websearch, tool-output,
     snapshot, image/compaction settings, watcher, worktree. *)
  config_wire : Config_wire.t;
}

let shell_notice_ctx : context option ref = ref None

(* Package plugin installer (plugin/module.ts Npm.add branch),
   filled after plugin_install below; load_context passes it to
   Cli_wire.load_plugins so configured package specifiers install
   and load as installed {directory, name}. *)
let plugin_install_hook :
    (string -> (string * string option, string) result) option ref =
  ref None

(* Generic plugin host hooks (docs/SWARM-HOOKS.md): the cli
   layer registers session.*/quota.query handlers per context
   (it owns sessions, worktrees and permission modes); the
   registration function lives below stream_turn, load_context
   reaches it through this hook. Last context wins, matching
   the single active surface a plugin talks to. *)
let plugin_host_hooks_register : (context -> unit) option ref = ref None

(* Live permission mode for plugin-spawned child sessions:
   root_tui keeps this in sync with its auto ref (prompt |
   autoaccept); a worker inherits, never exceeds, it. *)
let plugin_permission_auto : bool ref = ref false

(* Flag.enabled over the resolved experimental flags
   (core/flag.ts), as the media_blob wiring resolves it. *)
let flag_enabled ctx name =
  Server_seed.resolve_flags ~channel:app_channel ctx.config_entries
  |> List.assoc_opt name
  |> Option.map (fun (state : Server_seed.flag_state) -> state.enabled)
  |> Option.value ~default:false

(* App identity for the companion request headers the gateway
   requires (User-Agent opencode/<channel>/<version>/<client> and
   x-opencode-client): channel is the release channel of this
   build, client follows OPENCODE_CLIENT as in server-process.ts. *)
(* Build-time identity (cli/script/build.ts, script/src/index.ts):
   a release build embeds channel "latest" and artifact "cli", so
   the User-Agent is opencode/latest/<version>/cli and
   x-opencode-client is "cli" unless OPENCODE_CLIENT overrides it
   (server-process.ts: process.env.OPENCODE_CLIENT ?? artifact). *)
let app_name () =
  match Sys.getenv_opt "OPENCODE_CLIENT" with
  | Some name -> name
  | None -> "cli"

let user_agent () =
  Printf.sprintf "opencode/%s/%s/%s" app_channel version (app_name ())

(* server-process.ts truthy(): only "1" / "true" (any case). *)
let truthy_env name =
  match Sys.getenv_opt name with
  | Some value -> value = "1" || String.lowercase_ascii value = "true"
  | None -> false

(* server-process.ts: `truthy(A ?? B)` — when A is set at all
   (even to a non-truthy value) B is ignored. *)
let truthy_env_fallback first second =
  match Sys.getenv_opt first with
  | Some _ -> truthy_env first
  | None -> truthy_env second

(* server-process.ts config/instructions env gates. *)
let project_config_enabled () =
  not
    (truthy_env_fallback "OPENCODE_CONFIG_PROJECT_DISABLE"
       "OPENCODE_DISABLE_PROJECT_CONFIG")

(* fs.filewatcher gate: OPENCODE_FILEWATCHER_DISABLE ??
   OPENCODE_DISABLE_FILEWATCHER (server-process.ts, tui watch.ts). *)
let filewatcher_enabled () =
  not
    (truthy_env_fallback "OPENCODE_FILEWATCHER_DISABLE"
       "OPENCODE_DISABLE_FILEWATCHER")

(* server-process.ts fs.fff: unset -> on except win32; set ->
   !truthy. The replica search path is ripgrep (the original's
   fff-off layer), so the gate is recorded for parity. *)
let fff_enabled () =
  match Sys.getenv_opt "OPENCODE_DISABLE_FFF" with
  | None -> not Platform.is_windows
  | Some _ -> not (truthy_env "OPENCODE_DISABLE_FFF")

(* server-process.ts simulation: truthy(OPENCODE_SIMULATE) swaps
   the service graph for the simulation backend. *)
let simulation_enabled () = false (* lite: simulation backend cut *)

let integrations_activated = ref false

(* Lazy catalog: subsystems that captured ctx.catalog at startup
   (generate/media ops env) re-configure when the deferred catalog
   lands; filled below once configure_generate_ops exists. *)
let catalog_loaded_hook : (context -> unit) option ref = ref None

(* Background catalog/plugin landing notification for the TUI:
   root_tui installs a data re-feed so an open /models picker
   updates in place when plugin models land (the original's
   reactive model store). None outside the TUI. *)
let catalog_refreshed_hook : (unit -> unit) option ref = ref None

(* mini-host.ts startup.showTiming: OPENCODE_SHOW_TTFD 1/true. *)
let show_ttfd () = truthy_env "OPENCODE_SHOW_TTFD"

let claude_skills_enabled () =
  not
    (truthy_env "OPENCODE_DISABLE_CLAUDE_CODE"
    || truthy_env "OPENCODE_DISABLE_CLAUDE_CODE_SKILLS")

let claude_prompt_enabled () =
  not
    (truthy_env "OPENCODE_DISABLE_CLAUDE_CODE"
    || truthy_env "OPENCODE_DISABLE_CLAUDE_CODE_PROMPT")

let env_nonempty name =
  match Sys.getenv_opt name with
  | Some value when value <> "" -> Some value
  | _ -> None

let discover_sources paths start =
  Config_discovery.discover ~paths ~start
    ~project_enabled:(project_config_enabled ())
    ~claude_enabled:(claude_skills_enabled ())
    (* server-process.ts config.file: OPENCODE_CONFIG explicit file *)
    ?explicit:(env_nonempty "OPENCODE_CONFIG") ()

(* Models catalog through Catalog_fetch, wired as server-process.ts
   wires ModelsDev options: OPENCODE_MODELS_URL source,
   OPENCODE_MODELS_PATH file, OPENCODE_DISABLE_MODELS_FETCH fetch
   switch. Populate precedence is file > pending > KV cache >
   bundled > fetch; a stale cache is refreshed (TTL/ETag inside
   Catalog_fetch) and a refreshed catalog replaces the populated
   one. Offline with no cache the catalog is empty and configured
   providers still apply, instead of failing the command. The
   original refreshes in the background on the TTL; this shell is
   synchronous, so a stale cache refreshes inline. *)

(* Simulated tool registry (simulation/backend simulated-provider.ts
   plugin opencode.simulation.tools): tool.attach registrations
   become model tools for the step; calls invoke over the Drive
   socket with the registration generation captured here, so a
   replaced registration fails the call instead of running stale. *)
let simulated_tools_snapshot () = (None, [])

let simulated_handler_of _snapshot ~session_id:_ ~agent_id:_ ~message_id:_
    ~progress:_ =
  None

let simulated_dynamic_handler ~session_id:_ ~agent_id:_ ~message_id:_
    ~progress:_ =
  None

let simulated_permission_list tools =
  List.concat_map
    (fun (name, _, _, _, permission, _, catalog_path) ->
      if catalog_path = name then [ (name, permission) ]
      else [ (name, permission); (catalog_path, permission) ])
    tools

(* Generic plugin-frontend context hook: while a plugin
   frontend renderer is live, it may inject dialogue tools
   (and an optional instruction layer) into its own session's
   turns through the frontend context protocol
   (Plugin_sdk.serve_frontend on_context/on_tool). Registered
   by mini_live_terminal for the renderer's current session
   only; [None] on every occ surface and for subagent
   children, keeping the occ tool surface 1:1. All tool
   definitions, validation and receipts are plugin-side; the
   host only executes generic core actions the plugin
   delegates. *)
type frontend_context = {
  definitions : Provider_openai.tool list;
  instruction : string option;
  handler : string -> Message.json -> (string, string) result;
}

let frontend_context_host :
    (string -> frontend_context option) option ref =
  ref None

let frontend_context_of session_id =
  match !frontend_context_host with
  | Some host -> host session_id
  | None -> None

(* Frontend mode switch (plugin dispatch_result mode, or a
   mode-switch action from a plugin frontend): (mode,
   session_id, layout descriptor). The dispatch loop re-enters
   the requested frontend on the SAME session -- one global
   conversation, context preserved across frontends and
   plugin layout modes. *)
let pending_frontend : (string * string * Json.t option) option ref =
  ref None

(* Process-wide catalog fetch singleton (memory red line): every
   load_context / config reload used to build a fresh
   Catalog_fetch.t, re-decode the whole catalog into a new copy,
   and spawn another immortal refresh thread whose closure kept
   that copy resident forever. Fresh-dir first run (config watcher
   reloads while cache files appear) stacked copies toward GBs.
   One fetch object + one refresh thread per (cache, source, file)
   key; refresh callbacks accumulate so every live context still
   re-finalizes on a refreshed catalog. *)
type catalog_singleton = {
  fetch : Catalog_fetch.t;
  options : Catalog_fetch.options;
  callbacks : (Models_catalog.catalog -> unit) list ref;
  mutable thread_started : bool;
}

let catalog_singletons : (string, catalog_singleton) Hashtbl.t =
  Hashtbl.create 4

let catalog_singleton_mutex = Mutex.create ()

let catalog_fetch_of (paths : Platform.Paths.t) =
  let options =
    {
      (Catalog_fetch.default_options ~app_version:version
         ~user_agent:(user_agent ()) ~cache_dir:paths.cache) with
      Catalog_fetch.source =
        Option.value (env_nonempty "OPENCODE_MODELS_URL")
          ~default:Models_catalog.default_source;
      file = env_nonempty "OPENCODE_MODELS_PATH";
      (* Lite build (user order 2027-01-02): no models.dev
         download by default -- a refresh is an 11 MB body plus
         its decode, +40 MB transient, and the 60 s delayed
         background refresh spiked lite16 idle RSS 28 -> 83 MB.
         The bundled catalog.bin snapshot / existing cache serve
         the catalog; OPENCODE_MODELS_FETCH=1 opts back in. *)
      fetch_enabled =
        (not (truthy_env "OPENCODE_DISABLE_MODELS_FETCH"))
        && truthy_env "OPENCODE_MODELS_FETCH";
    }
  in
  let key =
    String.concat "\n"
      [
        options.cache_dir;
        options.source;
        Option.value options.file ~default:"";
        string_of_bool options.fetch_enabled;
      ]
  in
  Mutex.lock catalog_singleton_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock catalog_singleton_mutex)
    (fun () ->
      match Hashtbl.find_opt catalog_singletons key with
      | Some singleton -> singleton
      | None ->
          let singleton =
            {
              fetch = Catalog_fetch.create options;
              options;
              callbacks = ref [];
              thread_started = false;
            }
          in
          Hashtbl.replace catalog_singletons key singleton;
          singleton)

let load_catalog ?on_refresh (paths : Platform.Paths.t) =
  (* Simulation backend (simulation/src/backend): the models route
     answers an empty catalog; providers come from seeded config. *)
  let singleton = catalog_fetch_of paths in
  let options = singleton.options and fetch = singleton.fetch in
  (match on_refresh with
   | Some apply -> singleton.callbacks := apply :: !(singleton.callbacks)
   | None -> ());
  match Catalog_fetch.get fetch with
  | Error error ->
      (* no cache/bundled and the fetch failed: the catalog is
         empty (configured providers still apply) and the picker
         keeps whatever rows it already had; say why in the log
         instead of swallowing it *)
      Logging.error
        ("Failed to load models.dev catalog: " ^ error.Catalog_fetch.message);
      []
  | Ok base ->
      (* caller derives its working catalog from [base] and holds
         the reference; the fetch object's retained decoded copies
         are duplicates from here on (lite stage3) *)
      Catalog_fetch.release_decoded_copies fetch;
      if
        options.file = None && options.fetch_enabled && base <> []
        && not singleton.thread_started
      then begin
        singleton.thread_started <- true;
        (* Original refreshes in the background (TTL); doing it
           inline blocked TUI startup for the full curl timeout on
           a fresh machine. The refreshed catalog lands in the
           cache for the next start. *)
        ignore
          (Thread.create
             (fun () ->
               (* models-dev.ts: background refresh repeats on the
                  TTL and publishes Refreshed; the plugin reloads
                  providers from the new catalog in-process, so a
                  model added upstream appears without a restart
                  (previously the refreshed catalog only landed in
                  the cache for the next start). *)
               (* First refresh deferred 60s: a cold/stale refresh
                  re-decodes + re-encodes the whole catalog
                  (~2s CPU on a fast machine, 5-12s on Colab-class
                  CPUs) and landed inside the startup/idle window,
                  reading as TUI idle spin. The original refreshes
                  in the background on the 5min TTL; the exact
                  first-run offset is not user-visible beyond the
                  model list updating a minute later. *)
               (* Startup build_data/plugin churn re-expands the
                  heap after the catalog-load compaction; one more
                  compaction once startup settles returns those
                  pages too (~50ms, once, 10s in). *)
               Thread.delay 10.0;
               Gc_policy.compact_if_heap_over ~mb:28;
               Thread.delay 50.0;
               let rec loop () =
                 (* low-memory mode: only when the TUI is idle *)
                 Gc_policy.wait_for_idle ();
                 Gc_policy.with_burst_gc (fun () ->
                  (* A refresh defect must not kill the thread:
                     the next TTL tick retries, as the original's
                     background refresh swallows errors. *)
                  (try
                     match Catalog_fetch.refresh fetch with
                     | Catalog_fetch.Refreshed_catalog raw ->
                         List.iter
                           (fun apply -> try apply raw with _ -> ())
                           !(singleton.callbacks);
                         (* Raw pending/bundled copies are duplicates
                            once applied; do not keep them resident. *)
                         Catalog_fetch.release_transient fetch
                     | Catalog_fetch.Failed error ->
                         (* original: tapCause logError "Failed to
                            fetch models.dev", then ignore *)
                         Logging.error
                           ("Failed to fetch models.dev: "
                           ^ error.Catalog_fetch.message)
                     | _ -> ()
                   with _ -> ()));
                 (* catalog JSON parse churn leaves the major heap
                    mostly empty; compact so idle RSS returns the
                    pages instead of holding ~70MB. Only when the
                    heap is actually bloated: compacting with two
                    catalogs live transiently doubles the copy. *)
                 (* quick_stat reports live_words = 0, so the old
                    "heap > 2 x live" test was always true and this
                    background thread compacted (stop-the-world,
                    stalling the UI) every TTL. Hand the compaction
                    to the TUI's idle window instead; without a TUI
                    loop, compact only when actually bloated. *)
                 if Gc_policy.has_idle_loop () then
                   Gc_policy.request_compact ()
                 else Gc_policy.compact_if_bloated ();
                 Thread.delay
                   (float_of_int Models_catalog.cache_ttl_ms /. 1000.);
                 loop ()
               in
               loop ())
             ());
        base
      end
      else base

(* Populate only (file/cache/bundled), never the network refresh:
   for commands the original answers from the already-running
   service without waiting on a catalog fetch (auth export). *)
let load_catalog_cached (paths : Platform.Paths.t) =
    let singleton = catalog_fetch_of paths in
    match Catalog_fetch.get singleton.fetch with
    | Error _ -> []
    | Ok base ->
        Catalog_fetch.release_decoded_copies singleton.fetch;
        base

(* Config discovery/load only, without store/catalog/plugins:
   for flag checks the original resolves before starting or
   contacting a server (machine commands). *)
let load_config_only () =
  let paths = Platform.Paths.current () in
  let start = Sys.getcwd () in
  try
    let sources = discover_sources paths start in
    let loaded = Config_load.load ?content:(Sys.getenv_opt "OPENCODE_CONFIG_CONTENT") ~paths ~sources ~start () in
    (paths, loaded.Config_load.config, loaded.Config_load.entries)
  with Sys_error _ as exn -> raise exn | _ -> (paths, Config.empty, [])

(* Serve only: a config load defect (OPENCODE_CONFIG at a
   directory) does not stop the server; requests answer the
   defect 500 shape. CLI commands keep raising. *)
let serve_config_defect : string option ref = ref None

(* Console integration document (plugin/provider/opencode.ts) and
   well-known documents (config.ts loadWellknown): both load right
   after managed policies, so user/project config overrides their
   settings while their policies outrank user/project policies. *)
let console_entry : Config_load.entry option ref = ref None
let console_connection : string option ref = ref None

(* Console event watches (plugin/provider/opencode-watches.ts):
   the host services its plugin context would carry, installed
   per context; the wake lands through wake_for_notice once that
   is defined. Storage is the plugin KV (ctx.storage). *)
let console_watch_wake_hook : (context -> string -> unit) option ref =
  ref None

(* Lite: console watches are cut; no host to install. Console
   config discovery below still runs (provider config), only the
   watch connection/tools are gone. *)
let install_console_watch_host _ctx = ()

let wellknown_entries : Config_load.entry list ref = ref []

let insert_remote_entries entries =
  let remote = Option.to_list !console_entry @ !wellknown_entries in
  let entries =
    List.filter
      (function
        | Config_load.Integration _ -> false
        | Config_load.Wellknown _ -> false
        | _ -> true)
      entries
  in
  if remote = [] then entries
  else
    let rec go acc = function
      | [] -> List.rev acc @ remote
      | (Config_load.Document { info; _ } as head) :: rest
        when info.Config.policies <> None
             && info = { Config.empty with Config.policies = info.policies } ->
          go (head :: acc) rest
      | rest -> List.rev acc @ remote @ rest
    in
    go [] entries

let insert_console_entry = insert_remote_entries

(* config.get entries for a non-serve location: discover and load
   that directory's documents fresh, remote entries inserted as
   for the serve location (dual-serve v2.5.1, par164). *)
let config_entries_json_for directory =
  try
    let paths = Platform.Paths.current () in
    let sources = discover_sources paths directory in
    let loaded =
      Config_load.load
        ?content:(Sys.getenv_opt "OPENCODE_CONFIG_CONTENT")
        ~paths ~sources ~start:directory ()
    in
    Some
      (Server_seed.entries_json
         (insert_remote_entries loaded.Config_load.entries))
  with _ -> None

(* persistent-shell configured shell (46334e0f): discover and load
   the directory's config fresh (as config_entries_json_for does)
   and resolve its shell with Config priority; a load failure
   falls back to the pty default (None), never swallowing
   Sys.Break. *)
let configured_shell_for directory =
  try
    let paths = Platform.Paths.current () in
    let sources = discover_sources paths directory in
    let loaded =
      Config_load.load
        ?content:(Sys.getenv_opt "OPENCODE_CONFIG_CONTENT")
        ~paths ~sources ~start:directory ()
    in
    Some
      (Platform.Shell.resolve Platform.Shell.Config
         loaded.Config_load.config.Config.shell)
  with
  | Sys.Break -> raise Sys.Break
  | _ -> None

(* Managed-policy lockdown statements (config.ts supplies): only
   managed policies can withhold an integration document. *)
let lockdown_statements entries =
  let rec take acc = function
    | (Config_load.Document { info; _ } as head) :: rest
      when info.Config.policies <> None
           && info = { Config.empty with Config.policies = info.policies } ->
        take (head :: acc) rest
    | _ -> List.rev acc
  in
  Managed_policy.statements_of_entries (take [] entries)

(* --- WellKnown service wiring (wellknown.ts + wellknown/plugin.ts) --- *)

(* Set by load_context: reload well-known (and Console) documents
   into the live context. WellKnown.Event.Updated and credential
   switches for a well-known origin both land here. *)
let wellknown_reload_hook : (unit -> unit) option ref = ref None
let wellknown_polling = ref false

let wellknown_http : Wellknown.http =
  {
    Wellknown.get =
      (fun ~url ~headers ->
        let curl_argv _config =
          [ "curl"; "-sSL"; "-i"; "--max-time"; "15" ]
          @ List.concat_map
              (fun (name, value) -> [ "-H"; name ^ ": " ^ value ])
              headers
          @ [ url ]
        in
        match
          Http_engine.request ~method_:"GET" ~url ~headers ~body:None
            ~redirects:5 ~curl_argv
            ~deadline:(Unix.gettimeofday () +. 15.0)
            ()
        with
        | Error message -> Error message
        | Ok collected -> (
            (* curl -L -i stacks one head per redirect hop. *)
            let rec final raw =
              match Http_engine.split_head raw with
              | Some (status, _headers, body)
                when status >= 300 && status < 400
                     && String.length body >= 5
                     && String.sub body 0 5 = "HTTP/" ->
                  final body
              | other -> other
            in
            match final collected.raw with
            | Some (status, _headers, body) -> Ok (status, body)
            | None -> (
                match collected.status with
                | Unix.WEXITED 0 -> Ok (200, collected.raw)
                | _ ->
                    Error
                      (let message = Lite_stub.Http.trim collected.stderr in
                       if message = "" then "request failed" else message))));
  }

let wellknown_memory : (string, Json.t) Hashtbl.t = Hashtbl.create 8

let wellknown_service_cache : (string * Wellknown.service) option ref =
  ref None

let wellknown_service_of_db (db : Sqlite_store.t option) =
  let key =
    match db with
    | Some db -> db.Sqlite_store.path
    | None -> ":memory:"
  in
  match !wellknown_service_cache with
  | Some (cached, service) when cached = key -> service
  | _ ->
      let kv : Wellknown.kv =
        match db with
        | Some db ->
            {
              Wellknown.get = (fun key -> Kv.get db key);
              set = (fun key value -> Kv.set db key value);
              remove = (fun key -> Kv.remove db key);
            }
        | None ->
            {
              Wellknown.get = (fun key -> Hashtbl.find_opt wellknown_memory key);
              set =
                (fun key value -> Hashtbl.replace wellknown_memory key value);
              remove = (fun key -> Hashtbl.remove wellknown_memory key);
            }
      in
      let service =
        Wellknown.make_service ~http:wellknown_http ~kv
          ~publish:(fun () ->
            match !wellknown_reload_hook with
            | Some reload -> (try reload () with _ -> ())
            | None -> ())
      in
      wellknown_service_cache := Some (key, service);
      service

let wellknown_service ctx =
  wellknown_service_of_db (Option.map Store_wiring.db ctx.wired)

(* wellknown/plugin.ts integration rows: hostname name, one command
   method "login" / "Log in". Snapshot only; discovery (entries)
   runs in load_context / add, not on every list. *)
let wellknown_integration_rows ctx =
  let service = wellknown_service ctx in
  (* A source added through the server API lands in KV first; pick
     it up when the registered origins moved. *)
  let snapshot = Wellknown.snapshot service in
  let entries =
    if
      List.sort String.compare (Wellknown.origins service)
      = List.sort String.compare
          (List.map (fun (e : Wellknown.entry) -> e.origin) snapshot)
    then snapshot
    else try Wellknown.entries service with _ -> snapshot
  in
  List.filter_map
    (fun (entry : Wellknown.entry) ->
      Option.map
        (fun (auth : Wellknown.auth) ->
          {
            Auth_login.id = entry.integration_id;
            name = Wellknown.hostname_of_origin entry.origin;
            metadata_source = None;
            experimental_status = None;
            methods =
              [
                Auth_login.Command_method
                  { id = "login"; label = "Log in"; command = auth.command };
              ];
            connections =
              Auth_models.connections ~store:ctx.credentials
                ~integration_id:entry.integration_id ~env_names:[]
                ~getenv:Sys.getenv_opt ();
          })
        entry.manifest.auth)
    entries

(* Agent documents in config entry order: JSON documents plus
   agent/mode markdown files from each Directory entry. *)
let agent_documents entries =
  List.concat_map
    (function
      | Config_load.Document { info; _ } -> [ info ]
      | Config_load.Integration { info; _ } -> [ info ]
      | Config_load.Wellknown { info; _ } -> [ info ]
      | Config_load.Directory path -> Agent.documents_of_directory path)
    entries

(* Background model discovery state (plugin/provider/local.ts +
   discovery.ts + ProviderRefresh.start in refresh.ts): local
   (ollama/lmstudio/vllm), gateway, and subscription
   (github-copilot/digitalocean/litellm/console) discovery runs
   in the background, first attempt immediately, then every 30
   seconds; startup, the models command, and serve do not wait
   for it, and discovered models land in live contexts through
   the registered callbacks when a poll changes the overlay. One
   poller per home+directory; a changed discovery signature
   (provider config / credentials) resets the overlay and retries
   at once, as the original's config.updated reload and
   credential-switch refresh do. A fetch returns the discovered
   catalog, the provider ids whose discovery failed (their
   previous overlay is kept; a successful empty list clears it —
   see Models_catalog.merge_discovery_overlay), and a notify key
   for side-effect state a poll can move without changing the
   overlay (the Console config entry). *)
type discovery_state = {
  mutable signature : string;
  mutable overlay : Models_catalog.snapshot list;
  mutable base : Models_catalog.snapshot list;
  mutable fetch :
    Models_catalog.snapshot list ->
    Models_catalog.snapshot list * string list * string;
  mutable notify_key : string;
  mutable callbacks : (Models_catalog.snapshot list -> unit) list;
  mutable started : bool;
  (* Gateway model lists refresh on the SharedCache interval
     (ten minutes from each response), not on every 30s poll;
     the cache lives here so it survives across passes. *)
  gateway_cache : Shared_cache.t;
}

let discovery_states : (string, discovery_state) Hashtbl.t =
  Hashtbl.create 4

let discovery_mutex = Mutex.create ()

let discovery_state_of key =
  Mutex.lock discovery_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock discovery_mutex)
    (fun () ->
      match Hashtbl.find_opt discovery_states key with
      | Some state -> state
      | None ->
          let state =
            {
              signature = "";
              overlay = [];
              base = [];
              fetch = (fun catalog -> (catalog, [], ""));
              notify_key = "";
              callbacks = [];
              started = false;
              gateway_cache = Shared_cache.make Shared_cache.real_clock;
            }
          in
          Hashtbl.replace discovery_states key state;
          state)

let discovery_poll state =
  let base = state.base in
  (* A fetch that raises outright keeps the whole previous
     overlay; per-provider failures ride in the failed list. *)
  match (try Some (state.fetch base) with _ -> None) with
  | None -> ()
  | Some (result, failed, notify_key) ->
      let overlay =
        Models_catalog.merge_discovery_overlay ~previous:state.overlay
          ~failed
          (Models_catalog.discovery_overlay ~base result)
      in
      let changed =
        Models_catalog.discovery_changed overlay state.overlay
        || notify_key <> state.notify_key
      in
      state.overlay <- overlay;
      state.notify_key <- notify_key;
      if changed then
        List.iter
          (fun apply -> try apply overlay with _ -> ())
          state.callbacks

(* Copilot discovery snapshot for Auto routing (github-copilot.ts
   discovered.current): root/token/remotes/tiers from the last
   successful /models + /meta pass. *)
(* Claude Agent login status (claude/status.ts), refreshed by
   the catalog discovery pass; integration.ts maps it to the
   connection needs_auth problem. *)
let claude_agent_status : Claude_agent.status ref =
  ref Claude_agent.Checking

let claude_agent_connection_status id connections =
  if id <> Claude_agent.provider_id then connections
  else
    match Claude_agent.status_problem !claude_agent_status with
    | None -> connections
    | Some (message, url) ->
        List.map
          (function
            | Auth_models.Credential_connection connection ->
                Auth_models.Credential_connection
                  {
                    connection with
                    status = Some { Auth_models.message; url };
                  }
            | other -> other)
          connections

let copilot_discovered :
    (string * string * Subscription_models.Copilot.remote list
     * string list option)
    option
    ref =
  ref None

let load_context ?(defer_plugins = false) ?(defer_catalog = false)
    ?(tolerate_config_defect = false) () =
  let paths = Platform.Paths.current () in
  let start = Sys.getcwd () in
  let config, config_entries =
    try
      let sources = discover_sources paths start in
      let loaded = Config_load.load ?content:(Sys.getenv_opt "OPENCODE_CONFIG_CONTENT") ~paths ~sources ~start () in
      (loaded.Config_load.config, loaded.Config_load.entries)
    with
    | Sys_error message when tolerate_config_defect ->
        serve_config_defect := Some message;
        (Config.empty, [])
    | Sys_error _ as exn -> raise exn
    | _ -> (Config.empty, [])
  in
  (* The context under construction, for catalog closures that
     run after it exists (deferred catalog load, background
     catalog refresh, discovery overlay): they must read the
     live config/entries, not the startup snapshot, or a config
     hot reload (cxu sync) is overwritten by the stale overlay
     the next time one of them lands. *)
  let ctx_ref = ref None in
  let live_config () =
    match !ctx_ref with Some ctx -> ctx.config | None -> config
  in
  let live_entries () =
    match !ctx_ref with
    | Some ctx -> ctx.config_entries
    | None -> config_entries
  in
  (* Store_wiring owns the sqlite load/persist path (migration
     checks, session/credential caches). A database that cannot be
     opened (sqlite3 child failed, migrations pending, corrupt
     file) is a hard error: silently falling back to empty
     in-memory stores would lose every session/credential write
     while reporting success. *)
  let wired =
    match
      Store_wiring.open_default
        ~location:(Store_wiring.default_location ~version start)
        ()
    with
    | Ok wired -> Some wired
    | Error error ->
        raise
          (handler_die
             (Printf.sprintf "cannot open database %s: %s" paths.db
                (Store_wiring.error_to_string error))
             [])
  in
  let store, credentials =
    match wired with
    | Some wired -> (Store_wiring.sessions wired, Store_wiring.credentials wired)
    | None -> (Session_store.create_store (), Credential.create_store ())
  in
  (* experimental.media_blob: session writes externalize inline
     media to <data>/blobs (session/blob.ts). *)
  (match wired with
   | Some wired ->
       let enabled =
         Server_seed.resolve_flags ~channel:app_channel config_entries
         |> List.assoc_opt "media_blob"
         |> Option.map (fun (state : Server_seed.flag_state) -> state.enabled)
         |> Option.value ~default:false
       in
       Store_wiring.set_media_blob wired ~enabled
         ~blob_dir:(Some (Filename.concat paths.data "blobs"))
   | None -> ());
  let deep = Session_deep.make_state () in
  (match wired with
   | Some wired -> Session_deep.attach_db deep (Store_wiring.db wired)
   | None -> ());
  (* Built-in config observers registered over the loaded entries
     (config/plugin/observers.ts); the snapshot service joins
     revert stage/clear. *)
  let config_wire =
    Config_wire.create ~paths ~directory:start
      ~project_id:(Project_id.resolve start) ~entries:config_entries
  in
  Session_deep.attach_snapshot deep config_wire.Config_wire.snapshot;
  let connected_ids_of () =
    (* Integration connections (core/integration.ts resolveConnections):
       stored credentials plus env connections from provider plugin
       descriptors (e.g. COPILOT_GITHUB_TOKEN, GITLAB_TOKEN), which
       catalog environment lists do not always carry. Without the env
       half, /model stayed free-only for env-connected providers. *)
    let stored =
      List.map
        (fun (entry : Credential.entry) -> entry.integration_id)
        (Credential.all credentials)
    in
    let from_env =
      Provider_plugins.all
      |> List.filter (fun (plugin : Provider_plugins.plugin) ->
             plugin.methods
             |> List.exists (fun (method_ : Provider_plugins.auth_method) ->
                    method_.kind = Provider_plugins.Env
                    && Provider_env.lookup ~getenv:Sys.getenv_opt
                         method_.env_names
                       <> None))
      |> List.map (fun (plugin : Provider_plugins.plugin) ->
             plugin.integration_id)
    in
    List.sort_uniq String.compare (stored @ from_env)
  in
  (* Model discovery wiring (plugin/provider/local.ts +
     discovery.ts): the pure decoders in Provider_plugins were never
     called, so ollama/lmstudio/vllm and gateway-discovery providers
     never contributed models to /model. Runs inside compute_catalog
     (deferred off the first frame in the TUI); localhost refusals
     fail fast, each request is deadline-bounded. *)
  let discovery_http ~method_ ~url ~headers ~body =
    let curl_argv _config =
      [ "curl"; "-fsSL"; "--max-time"; "15"; "-X"; method_ ]
      @ List.concat_map
          (fun (name, value) -> [ "-H"; name ^ ": " ^ value ])
          headers
      @ (match body with
         | Some text -> [ "--data-binary"; text ]
         | None -> [])
      @ [ url ]
    in
    match
      Http_engine.request ~method_ ~url ~headers ~body ~redirects:5
        ~curl_argv
        ~deadline:(Unix.gettimeofday () +. 15.0)
        ()
    with
    | Error _ -> None
    | Ok collected -> (
        let text =
          match collected.engine with
          | Sqrequest.Curl -> collected.raw
          | Sqrequest.Sqrequest _ -> (
              match Http_engine.split_head collected.raw with
              | Some (code, _headers, body) when code >= 200 && code < 300 ->
                  body
              | _ -> "")
        in
        match collected.status with
        | Unix.WEXITED 0 -> (
            match Json.parse text with Ok json -> Some json | Error _ -> None)
        | _ -> None)
  in
  let discovery_api_key provider_id snapshot =
    let stored =
      Credential.all credentials
      |> List.find_map (fun (entry : Credential.entry) ->
             if entry.integration_id = provider_id then
               match entry.value with
               | Credential.Key { key; _ } when key <> "" -> Some key
               | Credential.OAuth { access; _ } when access <> "" ->
                   Some access
               | _ -> None
             else None)
    in
    match stored with
    | Some _ as found -> found
    | None -> (
        match Models_catalog.configured_api_key snapshot.Models_catalog.provider with
        | Some _ as found -> found
        | None ->
            Option.map snd
              (Provider_env.lookup ~getenv:Sys.getenv_opt
                 (Provider_env.credential_env_names provider_id
                    snapshot.environment)))
  in
  let discovery_model provider_id (item : Provider_plugins.local_model) =
    let base = Models_catalog.empty_model provider_id item.id in
    {
      base with
      Models_catalog.name = item.name;
      family = item.family;
      type_ = (if item.decision then "decision" else "chat");
      package =
        Some
          (if item.decision then Provider_plugins.Local.decision_package
           else Provider_plugins.Local.package);
      capabilities =
        {
          base.capabilities with
          tools = item.tools;
          input = "text" :: (if item.vision then [ "image" ] else []);
          output = (if item.decision then [ "decision" ] else [ "text" ]);
        };
      limit_context =
        (match item.context with
         | Some context when context > 0 -> context
         | _ -> base.limit_context);
    }
  in
  let discovery_state = discovery_state_of (paths.home ^ "\000" ^ start) in
  let discover_local catalog =
    let locals =
      [
        ("ollama", "Ollama", Provider_plugins.Ollama.origin,
         Provider_plugins.Ollama.strip_suffixes);
        ("lmstudio", "LM Studio", Provider_plugins.Lmstudio.origin,
         Provider_plugins.Lmstudio.strip_suffixes);
        ("vllm", "vLLM", Provider_plugins.Vllm.origin, [ "/v1" ]);
      ]
    in
    List.fold_left
      (fun (catalog, failed) (provider_id, name, origin, suffixes) ->
        (* Local plugins register their provider even when the
           catalog has no entry for it (ollama/lmstudio/vllm are
           absent from the models.dev chat catalog). *)
        let snapshot =
          match
            List.find_opt
              (fun (snap : Models_catalog.snapshot) ->
                snap.provider.id = provider_id)
              catalog
          with
          | Some snapshot -> snapshot
          | None ->
              {
                Models_catalog.provider =
                  { (Models_catalog.empty_provider provider_id) with name };
                models = [];
                environment = [];
              }
        in
            if snapshot.provider.activation = Models_catalog.Disabled then
              (catalog, failed)
            else
              let configured_base =
                Option.bind snapshot.provider.settings
                  (Models_catalog.field_string "baseURL")
              in
              let base_url =
                Provider_plugins.strip_trailing_slashes
                  (Option.value configured_base ~default:(origin ^ "/v1"))
              in
              let root =
                Provider_plugins.Local.root_of ~suffixes base_url
              in
              let api_key = discovery_api_key provider_id snapshot in
              let headers =
                ("accept", "application/json")
                :: (match api_key with
                    | Some key -> [ ("authorization", "Bearer " ^ key) ]
                    | None -> [])
              in
              let get path =
                discovery_http ~method_:"GET" ~url:(root ^ path) ~headers
                  ~body:None
              in
              (* None is a failed poll (previous overlay kept);
                 Some [] is a successful empty list (overlay
                 cleared), as in local.ts. *)
              let models =
                match provider_id with
                | "ollama" -> (
                    match get "/api/tags" with
                    | None -> None
                    | Some tags ->
                        Some
                          (
                        Provider_plugins.Ollama.decode ~tags
                          ~show:(fun model ->
                            discovery_http ~method_:"POST"
                              ~url:(root ^ "/api/show")
                              ~headers:
                                (("content-type", "application/json")
                                :: headers)
                              ~body:
                                (Some
                                   (Json.to_string
                                      (Json.Object
                                         [ ("model", Json.String model) ]))))))
                | "lmstudio" -> (
                    match get "/api/v1/models" with
                    | None -> None
                    | Some json ->
                        Some (Provider_plugins.Lmstudio.decode json))
                | _ -> (
                    match get "/v1/models" with
                    | None -> None
                    | Some json -> Some (Provider_plugins.Vllm.decode json))
              in
              match models with
              | None -> (catalog, provider_id :: failed)
              | Some [] -> (catalog, failed)
              | Some models ->
                let settings =
                  Json.Object
                    ([ ("baseURL", Json.String base_url);
                       ("provider", Json.String provider_id) ]
                    @ (match api_key with
                       | Some key -> [ ("apiKey", Json.String key) ]
                       | None -> []))
                in
                let updated =
                  {
                    snapshot with
                    Models_catalog.provider =
                      {
                        snapshot.provider with
                        name;
                        activation = Models_catalog.Enabled;
                        package = Provider_plugins.Local.package;
                        settings = Some settings;
                      };
                    models = List.map (discovery_model provider_id) models;
                  }
                in
                ( (if
                     List.exists
                       (fun (snap : Models_catalog.snapshot) ->
                         snap.provider.id = provider_id)
                       catalog
                   then
                     List.map
                       (fun (snap : Models_catalog.snapshot) ->
                         if snap.provider.id = provider_id then updated
                         else snap)
                       catalog
                   else catalog @ [ updated ]),
                  failed ))
      (catalog, []) locals
  in
  let discover_gateway catalog =
    let enabled =
      Server_seed.resolve_flags ~channel:app_channel config_entries
      |> List.assoc_opt "gateway_discovery"
      |> Option.map (fun (state : Server_seed.flag_state) -> state.enabled)
      |> Option.value ~default:false
    in
    if not enabled then (catalog, [])
    else
      let configured = Option.value config.providers ~default:[] in
      List.fold_left
        (fun (catalog, failed) (provider_id, (item : Config.provider)) ->
          match item.discovery with
          | None -> (catalog, failed)
          | Some discovery -> (
              let format =
                Option.bind (Json.find "format" discovery) Json.as_string
              in
              let path =
                Option.bind (Json.find "path" discovery) Json.as_string
              in
              match
                ( format,
                  List.find_opt
                    (fun (snap : Models_catalog.snapshot) ->
                      snap.provider.id = provider_id)
                    catalog )
              with
              | Some format, Some snapshot
                when List.mem format [ "openai"; "openrouter"; "litellm" ] -> (
                  let base_url =
                    Option.bind snapshot.provider.settings
                      (Models_catalog.field_string "baseURL")
                  in
                  match base_url with
                  | None -> (catalog, failed)
                  | Some base_url ->
                      let base_url =
                        Provider_plugins.strip_trailing_slashes
                          (String.trim base_url)
                      in
                      (* listURL: path on the base host, else base
                         path + /models (litellm: /v1/model/info). *)
                      let origin, base_path =
                        let scheme_end =
                          match String.index_opt base_url ':' with
                          | Some i -> i + 3
                          | None -> 0
                        in
                        match
                          String.index_from_opt base_url scheme_end '/'
                        with
                        | Some i ->
                            ( String.sub base_url 0 i,
                              String.sub base_url i
                                (String.length base_url - i) )
                        | None -> (base_url, "")
                      in
                      let list_path =
                        match path with
                        | Some path -> path
                        | None ->
                            if format = "litellm" then
                              let stripped =
                                if
                                  Provider_plugins.ends_with ~suffix:"/v1"
                                    base_path
                                then
                                  String.sub base_path 0
                                    (String.length base_path - 3)
                                else base_path
                              in
                              stripped ^ "/v1/model/info"
                            else base_path ^ "/models"
                      in
                      let api_key = discovery_api_key provider_id snapshot in
                      let headers =
                        ("accept", "application/json")
                        :: ("user-agent", user_agent ())
                        :: (match api_key with
                            | Some key ->
                                [ ("authorization", "Bearer " ^ key) ]
                            | None -> [])
                        @ Option.value snapshot.provider.headers ~default:[]
                      in
                      let rec pages url cursor acc count =
                        if count >= 50 then Some acc
                        else
                          let url =
                            match cursor with
                            | None -> url
                            | Some cursor ->
                                url
                                ^ (if String.contains url '?' then "&"
                                   else "?")
                                ^ (if format = "openrouter" then
                                     "page_token="
                                   else "after=")
                                ^ cursor
                          in
                          match
                            discovery_http ~method_:"GET" ~url ~headers
                              ~body:None
                          with
                          | None -> None
                          | Some json ->
                              let items =
                                match Json.find "data" json with
                                | Some (Json.Array items) -> items
                                | _ -> []
                              in
                              let ids =
                                items
                                |> List.filter_map (fun item ->
                                       let id =
                                         Option.bind (Json.find "id" item)
                                           Json.as_string
                                         |> Option.fold
                                              ~none:
                                                (Option.bind
                                                   (Json.find "model_name"
                                                      item)
                                                   Json.as_string)
                                              ~some:(fun id -> Some id)
                                       in
                                       match id with
                                       | Some id when id <> "" -> Some id
                                       | _ -> None)
                                |> List.filter (fun id ->
                                       not (List.mem id acc))
                              in
                              let acc = acc @ ids in
                              let next =
                                if format = "litellm" then None
                                else
                                  match
                                    Option.bind
                                      (Json.find
                                         (if format = "openrouter" then
                                            "next_page_token"
                                          else "last_id")
                                         json)
                                      Json.as_string
                                  with
                                  | Some next when next <> "" && ids <> [] ->
                                      Some next
                                  | _ -> None
                              in
                              (match next with
                               | None -> Some acc
                               | Some next -> pages url (Some next) acc (count + 1))
                      in
                      (* None: a page failed, keep the previous
                         overlay. Some []: the gateway listed no
                         models, clear it. The list fetch itself
                         rides the discovery state's SharedCache:
                         fresh for ten minutes after each response
                         (discovery.ts), a failed refresh keeps the
                         last good list, and a changed connection
                         (credential, key, headers, format, list
                         URL) refetches at once. *)
                      let credential_id =
                        Credential.all credentials
                        |> List.find_map (fun (entry : Credential.entry) ->
                               if entry.integration_id = provider_id then
                                 match entry.value with
                                 | Credential.Key { key; _ } when key <> "" ->
                                     Some entry.id
                                 | Credential.OAuth { access; _ }
                                   when access <> "" ->
                                     Some entry.id
                                 | _ -> None
                               else None)
                        |> Option.value ~default:""
                      in
                      let list_url = origin ^ list_path in
                      let key =
                        Provider_plugins.Gateway_plugin.discovery_cache_key
                          ~provider_id ~credential_id ~api_key ~headers
                          ~format ~list_url
                      in
                      let fetched =
                        Shared_cache.get discovery_state.gateway_cache ~key
                          ~interval_ms:Shared_cache.interval_ms
                          ~keep:(fun _ -> true)
                          ~load:(fun () ->
                            match pages list_url None [] 0 with
                            | Some ids -> Shared_cache.Success ids
                            | None -> Shared_cache.Failure ())
                          ()
                      in
                      match
                        (match fetched with
                         | Shared_cache.Success ids -> Some ids
                         | Shared_cache.Failure _ | Shared_cache.Die _
                         | Shared_cache.Interrupt ->
                             None)
                      with
                      | None -> (catalog, provider_id :: failed)
                      | Some [] -> (catalog, failed)
                      | Some ids ->
                        let known id =
                          List.find_opt
                            (fun (model : Models_catalog.model_info) ->
                              model.id = id)
                            snapshot.models
                        in
                        let models =
                          List.map
                            (fun id ->
                              match known id with
                              | Some model -> model
                              | None ->
                                  discovery_model provider_id
                                    {
                                      Provider_plugins.id;
                                      name = id;
                                      family = None;
                                      tools = true;
                                      vision = false;
                                      context = None;
                                      decision = false;
                                    })
                            ids
                        in
                        let updated =
                          {
                            snapshot with
                            Models_catalog.provider =
                              {
                                snapshot.provider with
                                activation = Models_catalog.Enabled;
                              };
                            models;
                          }
                        in
                        ( List.map
                            (fun (snap : Models_catalog.snapshot) ->
                              if snap.provider.id = provider_id then updated
                              else snap)
                            catalog,
                          failed ))
              | _ -> (catalog, failed)))
        (catalog, []) configured
  in
  (* Subscription discovery (github-copilot/digitalocean/litellm/
     google-ai-plan/gitlab/console): live model lists replace or
     extend the static catalog for connected accounts. *)
  let credential_for integration_id =
    Credential.all credentials
    |> List.find_opt (fun (e : Credential.entry) ->
           e.integration_id = integration_id)
  in
  let metadata_string metadata name =
    Option.bind metadata (List.assoc_opt name)
    |> Option.fold ~none:None ~some:Json.as_string
  in
  let replace_snapshot catalog (updated : Models_catalog.snapshot) =
    if
      List.exists
        (fun (s : Models_catalog.snapshot) -> s.provider.id = updated.provider.id)
        catalog
    then
      List.map
        (fun (s : Models_catalog.snapshot) ->
          if s.provider.id = updated.provider.id then updated else s)
        catalog
    else catalog @ [ updated ]
  in
  let find_snapshot catalog id =
    List.find_opt
      (fun (s : Models_catalog.snapshot) -> s.provider.id = id)
      catalog
  in
  let discover_copilot catalog =
    match find_snapshot catalog "github-copilot" with
    | None -> (catalog, [])
    | Some snapshot ->
        let token, metadata =
          match credential_for "github-copilot" with
          | Some { value = Credential.OAuth { refresh; metadata; _ }; _ } ->
              (Some refresh, metadata)
          | Some { value = Credential.Key { key; metadata }; _ } ->
              (Some key, metadata)
          | _ ->
              ( Sys.getenv_opt "COPILOT_GITHUB_TOKEN",
                None )
        in
        (match token with
         | None | Some "" -> (catalog, [])
         | Some token ->
             let enterprise = metadata_string metadata "enterpriseUrl" in
             let user_url =
               (match enterprise with
                | Some domain -> "https://api." ^ domain
                | None -> "https://api.github.com")
               ^ "/copilot_internal/user"
             in
             let endpoint =
               discovery_http ~method_:"GET" ~url:user_url
                 ~headers:
                   [
                     ("accept", "application/json");
                     ("authorization", "Bearer " ^ token);
                     ("user-agent", user_agent ());
                     ( "x-github-api-version",
                       Subscription_models.Copilot.user_api_version );
                   ]
                 ~body:None
               |> (fun result ->
                    match result with
                    | Some json -> (
                        match Json.find "endpoints" json with
                        | Some e ->
                            Option.bind (Json.find "api" e) Json.as_string
                        | None -> None)
                    | None -> None)
             in
             let root =
               match endpoint with
               | Some url when url <> "" ->
                   Provider_plugins.strip_trailing_slashes url
               | _ -> (
                   match metadata_string metadata "apiEndpoint" with
                   | Some url when url <> "" -> url
                   | _ -> (
                       match enterprise with
                       | Some domain -> "https://copilot-api." ^ domain
                       | None -> "https://api.githubcopilot.com"))
             in
             let headers =
               Option.value snapshot.provider.headers ~default:[]
               @ [
                   ("authorization", "Bearer " ^ token);
                   ("user-agent", user_agent ());
                   ( "x-github-api-version",
                     Subscription_models.Copilot.api_version );
                 ]
             in
             let models_json =
               discovery_http ~method_:"GET" ~url:(root ^ "/models")
                 ~headers ~body:None
             in
             let known_tiers =
               match
                 discovery_http ~method_:"GET" ~url:(root ^ "/meta")
                   ~headers ~body:None
               with
               | Some json ->
                   Some (Subscription_models.Copilot.decode_tiers json)
               | None -> None
             in
             let tiers =
               Option.value known_tiers
                 ~default:Subscription_models.Copilot.standard_tiers
             in
             (* A failed list keeps the previous overlay (the
                routed catalog below is only the no-previous
                fallback, github-copilot.ts transform); a
                successful empty list clears it. *)
             match models_json with
             | Some json -> (
                 let remotes =
                   Subscription_models.Copilot.decode_models json
                 in
                 if remotes = [] then (catalog, [])
                 else begin
                   copilot_discovered :=
                     Some (root, token, remotes, known_tiers);
                   ( replace_snapshot catalog
                       {
                         snapshot with
                         models =
                           Subscription_models.Copilot.derive ~root
                             remotes snapshot.models tiers;
                       },
                     [] )
                 end)
             | None ->
                 ( replace_snapshot catalog
                     {
                       snapshot with
                       models =
                         List.map
                           (Subscription_models.Copilot.route_catalog
                              ~root)
                           snapshot.models;
                     },
                   [ "github-copilot" ] ))
  in
  let discover_digitalocean catalog =
    match (find_snapshot catalog "digitalocean", credential_for "digitalocean") with
    | Some snapshot, Some { value = Credential.OAuth { access; expires; method_id = "browser"; _ }; _ }
      when expires = 0 || float_of_int expires > Unix.gettimeofday () *. 1000. ->
        (match
           discovery_http ~method_:"GET"
             ~url:"https://api.digitalocean.com/v2/gen-ai/models/routers"
             ~headers:
               [
                 ("accept", "application/json");
                 ("authorization", "Bearer " ^ access);
                 ("user-agent", user_agent ());
               ]
             ~body:None
         with
         | None -> (catalog, [ "digitalocean" ])
         | Some json ->
             let routers = Subscription_models.digitalocean_models json in
             let existing =
               List.filter
                 (fun (m : Models_catalog.model_info) ->
                   not
                     (List.exists
                        (fun (r : Models_catalog.model_info) -> r.id = m.id)
                        routers))
                 snapshot.models
             in
             ( replace_snapshot catalog
                 { snapshot with models = existing @ routers },
               [] ))
    | _ -> (catalog, [])
  in
  let discover_litellm catalog =
    match find_snapshot catalog "litellm" with
    | None -> (catalog, [])
    | Some snapshot ->
        let credential = credential_for "litellm" in
        let metadata =
          match credential with
          | Some { value = Credential.OAuth { metadata; _ }; _ } -> metadata
          | Some { value = Credential.Key { metadata; _ }; _ } -> metadata
          | _ -> None
        in
        let configured_base =
          Option.bind snapshot.provider.settings
            (Models_catalog.field_string "baseURL")
        in
        let root =
          [ configured_base; metadata_string metadata "baseURL";
            Sys.getenv_opt "LITELLM_BASE_URL";
            Sys.getenv_opt "LITELLM_PROXY_URL" ]
          |> List.find_map (fun v ->
                 Option.bind v (fun url ->
                     let url =
                       Provider_plugins.strip_trailing_slashes (String.trim url)
                     in
                     if url = "" then None
                     else if Provider_plugins.ends_with ~suffix:"/v1" url then
                       Some (String.sub url 0 (String.length url - 3))
                     else Some url))
        in
        (match root with
         | None -> (catalog, [])
         | Some root ->
             let api_key =
               match credential with
               | Some { value = Credential.Key { key; _ }; _ } -> Some key
               | Some { value = Credential.OAuth { access; _ }; _ } ->
                   Some access
               | _ ->
                   Option.fold
                     ~none:(Sys.getenv_opt "LITELLM_PROXY_API_KEY")
                     ~some:(fun k -> Some k)
                     (Sys.getenv_opt "LITELLM_API_KEY")
             in
             let headers =
               ("accept", "application/json")
               :: ("user-agent", user_agent ())
               :: (match api_key with
                   | Some key -> [ ("authorization", "Bearer " ^ key) ]
                   | None -> [])
               @ Option.value snapshot.provider.headers ~default:[]
             in
             (* None: both endpoints failed, keep the previous
                overlay. Some []: the proxy listed nothing,
                clear it (litellm.ts transform). *)
             let discovered =
               match
                 discovery_http ~method_:"GET" ~url:(root ^ "/v1/model/info")
                   ~headers ~body:None
               with
               | Some json ->
                   let items = Subscription_models.Litellm.decode_info json in
                   if items = [] then
                     match
                       discovery_http ~method_:"GET"
                         ~url:(root ^ "/v1/models") ~headers ~body:None
                     with
                     | Some listed ->
                         Some
                           (Subscription_models.Litellm.decode_listed
                              listed)
                     | None -> Some []
                   else Some items
               | None -> (
                   match
                     discovery_http ~method_:"GET" ~url:(root ^ "/v1/models")
                       ~headers ~body:None
                   with
                   | Some listed ->
                       Some
                         (Subscription_models.Litellm.decode_listed listed)
                   | None -> None)
             in
             match discovered with
             | None -> (catalog, [ "litellm" ])
             | Some [] -> (catalog, [])
             | Some discovered ->
               let configured =
                 Option.value config.providers ~default:[]
                 |> List.assoc_opt "litellm"
                 |> Option.fold ~none:[] ~some:(fun (p : Config.provider) ->
                        Option.value p.models ~default:[] |> List.map fst)
               in
               ( replace_snapshot catalog
                   {
                     snapshot with
                     provider =
                       {
                         snapshot.provider with
                         name = "LiteLLM";
                       activation = Models_catalog.Enabled;
                       package = "@opencode/ai/providers/openai-compatible";
                       settings =
                         Some
                           (Subscription_models.merge_settings
                              snapshot.provider.settings
                              [
                                ("baseURL", Json.String (root ^ "/v1"));
                                ("provider", Json.String "litellm");
                              ]);
                     };
                   models =
                     Subscription_models.Litellm.apply ~configured
                       snapshot.models discovered;
                 },
                 [] ))
  in
  let discover_google_plan catalog =
    match find_snapshot catalog "google" with
    | None -> catalog
    | Some google ->
        replace_snapshot catalog
          (Subscription_models.google_plan_snapshot google)
  in
  (* GitLab workflow discovery (gitlab.ts load): stored logins only,
     instance pinned by OAuth metadata, project from the origin
     remote, aiChatAvailableModels for its root namespace. Failure
     keeps the previous overlay (failed list). *)
  let discover_gitlab catalog =
    match find_snapshot catalog "gitlab" with
    | None -> (catalog, [])
    | Some snapshot -> (
        let credential = credential_for "gitlab" in
        let auth, credential_instance =
          match credential with
          | Some { value = Credential.OAuth { access; metadata; _ }; _ } ->
              ( Some (`Oauth access),
                metadata_string metadata "instanceUrl" )
          | Some { value = Credential.Key { key; _ }; _ } ->
              (Some (`Key key), None)
          | _ -> (None, None)
        in
        match auth with
        | None -> (catalog, [])
        | Some auth ->
            let provider_instance =
              Option.bind snapshot.provider.settings
                (Models_catalog.field_string "instanceUrl")
            in
            let instance =
              Subscription_models.Gitlab_discovery.instance_url
                ~credential_instance ~provider_instance
                ~env_instance:(Sys.getenv_opt "GITLAB_INSTANCE_URL")
            in
            let headers =
              Subscription_models.Gitlab_discovery.headers auth
              @ [ ("accept", "application/json");
                  ("user-agent", user_agent ()) ]
            in
            let encode_path path =
              let buffer = Buffer.create (String.length path * 3) in
              String.iter
                (fun ch ->
                  match ch with
                  | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.'
                  | '~' ->
                      Buffer.add_char buffer ch
                  | ch ->
                      Buffer.add_string buffer
                        (Printf.sprintf "%%%02X" (Char.code ch)))
                path;
              Buffer.contents buffer
            in
            let root_namespace =
              match Project_id.origin_normalized start with
              | None -> None
              | Some normalized -> (
                  match String.index_opt normalized '/' with
                  | None -> None
                  | Some slash ->
                      let path =
                        String.sub normalized (slash + 1)
                          (String.length normalized - slash - 1)
                      in
                      let path =
                        if
                          String.length path > 4
                          && String.sub path (String.length path - 4) 4
                             = ".git"
                        then String.sub path 0 (String.length path - 4)
                        else path
                      in
                      match
                        discovery_http ~method_:"GET"
                          ~url:
                            (instance ^ "/api/v4/projects/"
                            ^ encode_path path)
                          ~headers ~body:None
                      with
                      | None -> None
                      | Some project -> (
                          (* Root namespace is the first segment of
                             the project's full path. *)
                          let full_path =
                            Option.bind (Json.find "path_with_namespace" project)
                              Json.as_string
                          in
                          match full_path with
                          | None -> None
                          | Some full_path -> (
                              let root_segment =
                                match String.index_opt full_path '/' with
                                | Some i -> String.sub full_path 0 i
                                | None -> full_path
                              in
                              match
                                discovery_http ~method_:"GET"
                                  ~url:
                                    (instance ^ "/api/v4/groups/"
                                    ^ encode_path root_segment)
                                  ~headers ~body:None
                              with
                              | None -> None
                              | Some group -> (
                                  match Json.find "id" group with
                                  | Some (Json.Number id) ->
                                      Some ("gid://gitlab/Group/" ^ id)
                                  | _ -> None))))
            in
            (match root_namespace with
             | None -> (catalog, [ "gitlab" ])
             | Some root_namespace -> (
                 let body =
                   Json.Object
                     [
                       ( "query",
                         Json.String
                           Subscription_models.Gitlab_discovery.query );
                       ( "variables",
                         Json.Object
                           [
                             ( "rootNamespaceId",
                               Json.String root_namespace );
                           ] );
                     ]
                 in
                 match
                   discovery_http ~method_:"POST"
                     ~url:(instance ^ "/api/graphql")
                     ~headers:
                       (("content-type", "application/json") :: headers)
                     ~body:(Some (Json.to_string body))
                 with
                 | None -> (catalog, [ "gitlab" ])
                 | Some json ->
                     let discovered =
                       Subscription_models.Gitlab_discovery.decode json
                     in
                     if discovered = [] then (catalog, [])
                     else
                       ( replace_snapshot catalog
                           {
                             snapshot with
                             models =
                               Subscription_models.gitlab_apply
                                 snapshot.models discovered;
                           },
                         [] ))))
  in
  (* Watching starts when the console_watches flag is on and the
     Console's config says the workspace has event watches, and
     stops when either no longer holds (opencode.ts publish +
     syncWatches). Headers resolve on every use, so a refreshed
     token is the one sent. *)
  (* Lite: console watches cut; syncing is a no-op and the
     console_watch tools stay gated off. *)
  let sync_console_watches ~connection_id:_ ~server:_ ~metadata:_
      ~watching:_ =
    ()
  in
  let console_watches_flag () = false in
  let discover_console catalog =
    let credential =
      match Credential.active_entry credentials "opencode" with
      | Some _ as found -> found
      | None -> credential_for "opencode"
    in
    match credential with
    | None ->
        console_entry := None;
        console_connection := None;
        ();
        catalog
    | Some ({ id = connection_id; value; _ } : Credential.entry) -> (
        let access, metadata =
          match value with
          | Credential.OAuth { access; metadata; _ } -> (access, metadata)
          | Credential.Key { key; metadata } -> (key, metadata)
          | Credential.External _ -> ("", None)
        in
        if access = "" then begin
          console_entry := None;
          console_connection := None;
          ();
          catalog
        end
        else
          let server =
            Connect.console_server (Option.value metadata ~default:[])
          in
          (* A load that fails for the connection already in place
             keeps its last config: dropping it would lift
             organization policy while the credential keeps
             working. A different connection, a 404 (no document
             in the workspace) or a signed-out/SSO answer clears
             it (plugin/provider/opencode.ts). *)
          let keep_last () =
            if !console_connection = Some connection_id then
              match !console_entry with
              | Some entry -> (
                  match Config_load.entry_info entry with
                  | Some info ->
                      fst (Models_catalog.apply_config catalog info)
                  | None -> catalog)
              | None -> catalog
            else begin
              console_entry := None;
              console_connection := Some connection_id;
              ();
              catalog
            end
          in
          match
            Lite_stub.console_http_transport ~method_:"GET"
              ~url:(Connect.console_config_url ~server)
              ~headers:
                (("user-agent", user_agent ())
                :: ("accept", "application/json")
                :: Connect.console_headers ~access
                     ~metadata:(Option.value metadata ~default:[]))
              ~body:None ~timeout:15.
          with
          | Ok (404, _, _) | Ok (401, _, _) | Ok (403, _, _) ->
              console_entry := None;
              console_connection := Some connection_id;
              ();
              catalog
          | Ok (status, response_headers, body)
            when status >= 200 && status < 300 -> (
              match Json.parse body with
              | Ok remote -> (
                  (* ConfigIntegration.Remote + make: only the
                     allow-listed, sanitized keys enter config
                     entries; a strict-key malformation rejects
                     the document and keeps the last one. *)
                  match Config_load.remote_document remote with
                  | Some remote_config ->
                      let entry =
                        Config_load.Integration
                          {
                            integration_id = "opencode";
                            organization =
                              (match metadata with
                               | Some fields -> (
                                   match List.assoc_opt "orgName" fields with
                                   | Some (Json.String name) -> Some name
                                   | _ -> None)
                               | None -> None);
                            info = remote_config;
                          }
                      in
                      let denied =
                        Managed_policy.integration_denied
                          (lockdown_statements config_entries)
                          credentials "opencode"
                      in
                      let entry =
                        if denied then Config_load.withhold entry else entry
                      in
                      sync_console_watches ~connection_id ~server
                        ~metadata:(Option.value metadata ~default:[])
                        ~watching:
                          ((not denied)
                          && List.mem_assoc Lite_stub.console_header
                               response_headers
                          && console_watches_flag ());
                      console_entry := Some entry;
                      console_connection := Some connection_id;
                      let info =
                        Option.value (Config_load.entry_info entry)
                          ~default:Config.empty
                      in
                      fst (Models_catalog.apply_config catalog info)
                  | None -> keep_last ())
              | Error _ -> keep_last ())
          | _ -> keep_last ())
  in
  (* config.ts loadWellknown: each registered source whose auth
     credential is a key resolves its embedded + remote config
     (failure keeps the last resolved config; logging out drops
     it). Documents enter entries after the Console document;
     managed integration.use deny withholds all but policies. *)
  let discover_wellknown catalog =
    let service =
      wellknown_service_of_db (Option.map Store_wiring.db wired)
    in
    if Wellknown.origins service = [] then begin
      wellknown_entries := [];
      catalog
    end
    else
      let lockdown = lockdown_statements config_entries in
      let documents = ref [] in
      let catalog =
        List.fold_left
          (fun catalog (entry : Wellknown.entry) ->
            let variables =
              match entry.manifest.auth with
              | Some auth -> (
                  (* credentials.list(...).at(-1): the last, i.e.
                     active/newest, credential decides. *)
                  match
                    List.rev
                      (Credential.list credentials entry.integration_id)
                  with
                  | { Credential.value = Credential.Key { key; _ }; _ }
                    :: _ ->
                      Some [ (auth.Wellknown.env, key) ]
                  | _ -> None)
              | None -> None
            in
            match variables with
            | None ->
                Wellknown.clear_cached service entry.origin;
                catalog
            | Some variables ->
                let configs =
                  match
                    Wellknown.resolve_service service entry variables
                  with
                  | Ok configs -> configs
                  | Error _ -> Wellknown.cached service entry.origin
                in
                List.fold_left
                  (fun catalog config ->
                    match
                      Config_load.parse_document
                        ~getenv:(fun name ->
                          match List.assoc_opt name variables with
                          | Some _ as value -> value
                          | None -> Sys.getenv_opt name)
                        ~home:paths.home ~dir:entry.origin
                        ~source:entry.origin (Json.to_string config)
                    with
                    | Some info, _, _ ->
                        let document =
                          Config_load.Wellknown
                            { integration_id = entry.integration_id; info }
                        in
                        let document =
                          if
                            Managed_policy.denied lockdown
                              "integration.use" entry.integration_id
                          then Config_load.withhold document
                          else document
                        in
                        documents := !documents @ [ document ];
                        let info =
                          Option.value
                            (Config_load.entry_info document)
                            ~default:Config.empty
                        in
                        fst (Models_catalog.apply_config catalog info)
                    | None, _, _ -> catalog)
                  catalog configs)
          catalog
          (try Wellknown.entries service with _ -> [])
      in
      wellknown_entries := !documents;
      catalog
  in
  (* One background discovery pass over [base]: local, gateway,
     then subscription (copilot/digitalocean/litellm/console).
     Each stage reports the provider ids that failed so the poll
     merge keeps their previous overlay; the Console stage also
     reports its config entry as the notify key, since a Console
     document can move policies without moving provider
     snapshots. google-ai-plan is a pure catalog transform and
     well-known documents have their own reload/poll, so both
     stay inline in [discover_models]. *)
  (* Claude Agent catalog (provider.ts + claude/status.ts): the
     saved model list injects at once; when connected, a probe
     (never sends a message) refreshes models and login status.
     Remote environments skip the plugin in the original; this
     process is always local. *)
  let discover_claude catalog =
    let storage =
      Claude_agent.file_storage
        (Filename.concat paths.state "plugin-storage.json")
    in
    let saved, saved_price_source =
      Claude_agent.catalog_load_full storage
    in
    let catalog =
      Claude_agent.inject_catalog ?price_source:saved_price_source catalog
        saved
    in
    let connected =
      Credential.list credentials Claude_agent.provider_id <> []
    in
    if not connected then (catalog, [])
    else
      let snapshot =
        List.find_opt
          (fun (snap : Models_catalog.snapshot) ->
            snap.provider.id = Claude_agent.provider_id)
          catalog
      in
      let connection =
        match snapshot with
        | Some snapshot ->
            Claude_agent_proc.connection_env Sys.getenv_opt
              ~settings:snapshot.provider.settings
              ~headers:snapshot.provider.headers
              ~body:snapshot.provider.body
        | None -> []
      in
      let status =
        Claude_agent.refresh_status ~getenv:Sys.getenv_opt
          ~directory:start ~connection
      in
      claude_agent_status := status;
      (match status with
       | Claude_agent.Ready { probe; _ } ->
           let models =
             Claude_agent.catalog_from_probe probe.models saved
           in
           let base_url =
             match List.assoc_opt "ANTHROPIC_BASE_URL" connection with
             | Some _ as url -> url
             | None -> Sys.getenv_opt "ANTHROPIC_BASE_URL"
           in
           let price_source =
             Claude_agent.price_source_of_account probe.account base_url
           in
           Claude_agent.catalog_save_full storage ?price_source models;
           ( Claude_agent.inject_catalog ?price_source catalog models,
             [] )
       | _ -> (catalog, []))
  in
  let discover_pass base =
    let catalog, failed = discover_local base in
    let catalog, failed' = discover_gateway catalog in
    let catalog, failed'' = discover_copilot catalog in
    let catalog, failed''' = discover_digitalocean catalog in
    let catalog, failed'''' = discover_litellm catalog in
    let catalog, failed''''' = discover_gitlab catalog in
    let catalog, _failed_claude = discover_claude catalog in
    let catalog = discover_console catalog in
    let notify_key =
      match !console_entry with
      | None -> ""
      | Some entry ->
          Json.to_string
            (Json.Object
               [
                 ( "organization",
                   match entry with
                   | Config_load.Integration { organization; _ } ->
                       Option.fold ~none:Json.Null
                         ~some:(fun name -> Json.String name)
                         organization
                   | _ -> Json.Null );
                 ( "info",
                   match Config_load.entry_info entry with
                   | Some info -> Config.info_to_json info
                   | None -> Json.Null );
               ])
    in
    ( catalog,
      failed @ failed' @ failed'' @ failed''' @ failed'''' @ failed''''',
      notify_key )
  in
  (* [apply_discovery] only makes sure the poller is running
     against the newest base; the overlay itself folds over the
     catalog in [finalize_catalog], so clearing it restores the
     catalog snapshots instead of leaving discovered ones baked
     into the merged base. *)
  let discovery_signature =
    let providers =
      Option.value config.providers ~default:[]
      |> List.map (fun (id, (item : Config.provider)) ->
             id ^ "="
             ^ Json.to_string
                 (Json.Object
                    [
                      ( "settings",
                        Option.value item.settings ~default:Json.Null );
                      ( "discovery",
                        Option.value item.discovery ~default:Json.Null );
                    ]))
      |> String.concat ";"
    in
    providers ^ "|"
    ^ String.concat ","
        (List.map
           (fun (entry : Credential.entry) ->
             entry.integration_id ^ ":" ^ entry.id)
           (Credential.all credentials))
    ^ "|"
    ^ String.concat ","
        (List.map
           (fun name ->
             name ^ "="
             ^ (match Sys.getenv_opt name with
                | Some value when value <> "" ->
                    Digest.to_hex (Digest.string value)
                | _ -> ""))
           [
             "COPILOT_GITHUB_TOKEN";
             "LITELLM_BASE_URL";
             "LITELLM_PROXY_URL";
             "LITELLM_API_KEY";
             "LITELLM_PROXY_API_KEY";
           ])
  in
  let apply_discovery catalog =
    let kick =
      Mutex.lock discovery_mutex;
      Fun.protect
        ~finally:(fun () -> Mutex.unlock discovery_mutex)
        (fun () ->
          discovery_state.base <- catalog;
          discovery_state.fetch <- discover_pass;
          let changed = discovery_state.signature <> discovery_signature in
          if changed then begin
            discovery_state.signature <- discovery_signature;
            discovery_state.overlay <- []
          end;
          if not discovery_state.started then begin
            discovery_state.started <- true;
            `Start
          end
          else if changed then `Retry
          else `None)
    in
    (match kick with
     | `Start ->
         ignore
           (Thread.create
              (fun () ->
                let rec loop () =
                  (try discovery_poll discovery_state with _ -> ());
                  (* each pass re-runs the local/gateway probes
                     (child processes, connects) and allocates a
                     full discovered catalog; on a low-memory host
                     poll every 5 min instead of 30 s (config
                     changes still retry at once, below) *)
                  Thread.delay
                    (Gc_policy.by_tier ~full:30.0 ~t128:300.0 ~t64:600.0
                       ~t32:1800.0 ());
                  loop ()
                in
                loop ())
              ())
     | `Retry ->
         (* config.updated reload attempts at once instead of
            waiting out the poll interval. *)
         ignore
           (Thread.create
              (fun () -> try discovery_poll discovery_state with _ -> ())
              ())
     | `None -> ());
    catalog
  in
  let discover_models catalog =
    apply_discovery catalog |> discover_google_plan |> discover_wellknown
  in
  let connected_ids = ref (connected_ids_of ()) in
  let connected = ref (List.mem Free_models.provider_id !connected_ids) in
  (* Catalog: models.dev base through Catalog_fetch (populate /
     refresh / KV cache, offline falls back to cache or empty),
     prepared like the models-dev plugin, configured
     providers/models overlaid, then the free-model transforms so
     signed-out opencode free models are enabled with the public
     key and paid opencode models are disabled. *)
  let catalog_refresh_apply = ref (fun _raw -> ()) in
  let compute_catalog () =
    let started = Unix.gettimeofday () in
    let raw =
      load_catalog
        ~on_refresh:(fun raw -> !catalog_refresh_apply raw)
        paths
    in
    Tui_wiring.timing_log "catalog.fetch_decode" started;
    let started = Unix.gettimeofday () in
    let base = Models_catalog.prepare raw in
    Tui_wiring.timing_log "catalog.prepare" started;
    (* No synchronous Gc.compact here: it paused first frame for
       the whole major-heap compaction. The TUI startup thread
       compacts after the first frame lands (idle RSS returns
       the catalog parse pages then). *)
    let started = Unix.gettimeofday () in
    let overlaid, _configured =
      Models_catalog.apply_config base (live_config ())
    in
    Tui_wiring.timing_log "catalog.apply_config" started;
    let started = Unix.gettimeofday () in
    let overlaid = discover_models overlaid in
    Tui_wiring.timing_log "catalog.discovery" started;
    (* Claude Agent provider + saved models are present before
       the first discovery poll lands (provider.ts register). *)
    let saved, price_source =
      Claude_agent.catalog_load_full
        (Claude_agent.file_storage
           (Filename.concat paths.state "plugin-storage.json"))
    in
    Claude_agent.inject_catalog ?price_source overlaid saved
  in
  (* Lite: only usable providers are decoded (free + configured
     + connected + env-keyed), as --mem 32 did. The full catalog
     is ~10.5k models; retaining it after first use cost ~6.5 MiB
     anon at idle (measured stage3). The /connect list itself
     comes from known_provider_ids + configured + credentials, so
     the long tail stays listed (names fall back to ids); when a
     connection lands for a provider outside the decoded set,
     refresh_connected expands to the full catalog (see
     expand_catalog below) so its models appear without restart. *)
  begin
    let configured =
      List.map fst
        (Option.value (live_config ()).Config.providers ~default:[])
    in
    let env_set name =
      match Sys.getenv_opt name with Some v -> v <> "" | None -> false
    in
    Models_catalog.snapshot_filter :=
      Some
        (fun (snap : Models_catalog.snapshot) ->
          let id = snap.provider.id in
          id = Free_models.provider_id
          || id = Free_models.go_provider_id
          || List.mem id configured || List.mem id !connected_ids
          || (match snap.provider.integration_id with
              | Some i -> List.mem i !connected_ids
              | None -> false)
          || List.exists env_set snap.environment)
  end;
  (* pre-finalize catalog the plugin transforms load over *)
  let catalog_base = ref (if defer_catalog then [] else compute_catalog ()) in
  let agents =
    Agent.apply_documents ~home:paths.home
      (Agent.registry_of
         (Agent.builtins ~home:paths.home
            ~full_codemode:
              (Server_seed.resolve_flags ~channel:app_channel config_entries
               |> List.assoc_opt "full_codemode"
               |> Option.map (fun (state : Server_seed.flag_state) ->
                      state.enabled)
               |> Option.value ~default:false)
            ()))
      (agent_documents config_entries)
  in
  (* Plugin transform state: configured/discovered plugins load
     over the seeded registries and their agent/command/provider/
     model snapshots merge back (core/state.ts replay), before the
     free-model transforms run over the merged catalog. *)
  let plugin_entries, _diagnostics = Lite_stub.Plugin.entries_of_config config in
  (* plugin/module.ts: plugin.use deny blocks the load. *)
  let plugin_entries =
    let statements =
      Managed_policy.statements_of_entries (live_entries ())
    in
    List.filter
      (fun entry ->
        let spec = Lite_stub.Plugin.entry_target entry in
        let target =
          if Filename.is_relative spec then spec
          else
            (* resolve .. lexically like path.resolve *)
            let parts =
              List.fold_left
                (fun acc part ->
                  match (part, acc) with
                  | ("" | "."), _ -> acc
                  | "..", _ :: rest -> rest
                  | part, _ -> part :: acc)
                [] (String.split_on_char '/' spec)
            in
            "/" ^ String.concat "/" (List.rev parts)
        in
        not (Managed_policy.plugin_denied statements ~target ~spec))
      plugin_entries
  in
  let seed_commands =
    Server_seed.commands_with ~entries:config_entries ~mcp_prompts:[] config
    |> List.filter_map (fun command ->
           match Json.find "name" command with
           | Some (Json.String name) ->
               Some
                 ( name,
                   match Json.find "description" command with
                   | Some (Json.String description) -> Some description
                   | _ -> None )
           | _ -> None)
  in
  (* Attribution plugins (plugin/provider/attribution.ts): stamp
     gateway attribution headers on matching providers; llmgateway
     only for configured+active integrations. Then the free-model
     transforms over the merged catalog. *)
  let finalize_catalog catalog =
    (* Background discovery overlay (local/gateway/subscription)
       folds over the merged base here, non-destructively, so a
       cleared overlay restores the catalog snapshots. *)
    let catalog =
      Models_catalog.apply_discovery_overlay catalog discovery_state.overlay
    in
    (* config/plugin/policy.ts: provider.use / integration.use deny
       removes the provider from the catalog. *)
    let statements = Managed_policy.statements_of_entries config_entries in
    let catalog =
      List.filter
        (fun (snap : Models_catalog.snapshot) ->
          not (Managed_policy.denied statements "provider.use" snap.provider.id)
          && not
               (Managed_policy.integration_denied statements credentials
                  (Option.value snap.provider.integration_id
                     ~default:snap.provider.id)))
        catalog
    in
    let catalog =
      List.fold_left
        (fun catalog (rule : Provider_plugins.Attribution.rule) ->
          let configured =
            if rule.configured_only then Some !connected_ids else None
          in
          let providers =
            Provider_plugins.Attribution.apply ?configured rule
              (List.map
                 (fun (snap : Models_catalog.snapshot) -> snap.provider)
                 catalog)
          in
          List.map2
            (fun (snap : Models_catalog.snapshot) provider ->
              { snap with provider })
            catalog providers)
        catalog Provider_plugins.Attribution.rules
    in
    Free_models.prepare ~getenv:Sys.getenv_opt ~connected:!connected catalog
  in
  let load_server_plugins agents catalog =
    Cli_wire.load_plugins ~install:!plugin_install_hook
      ~config_directories:
        [ paths.config; Filename.concat start ".opencode" ]
      ~config_directory:paths.config ~entries:plugin_entries ~agents
      ~catalog ~commands:seed_commands
  in
  (* Pre-finalize catalog the free-model transforms run over;
     plugin transforms merge into it, catalog refresh replaces it.
     Kept so a connection change can re-finalize (paid opencode
     models enable on sign-in, disable on sign-out). *)
  let merged_base = ref !catalog_base in
  let ctx_ref = ref None in
  let expand_catalog_hook = ref (fun () -> ()) in
  let refresh_connected () =
    let ids = connected_ids_of () in
    if ids <> !connected_ids then begin
      connected_ids := ids;
      connected := List.mem Free_models.provider_id ids;
      (* a newly connected provider outside the snapshot-filtered
         decode: expand to the full catalog first, or its models
         stay missing until restart (lite stage3) *)
      if
        !Models_catalog.snapshot_filter <> None
        && List.exists
             (fun id ->
               not
                 (List.exists
                    (fun (snap : Models_catalog.snapshot) ->
                      snap.provider.id = id
                      || snap.provider.integration_id = Some id)
                    !merged_base))
             ids
      then (try !expand_catalog_hook () with _ -> ());
      match !ctx_ref with
      | Some ctx ->
          ctx.connected <- !connected;
          ctx.connected_ids <- ids;
          ctx.catalog <- finalize_catalog !merged_base
      | None -> ()
    end
  in
  let ctx =
    {
      config;
      config_entries = insert_console_entry config_entries;
      wired;
      store;
      credentials;
      catalog = finalize_catalog !catalog_base;
      connected = !connected;
      connected_ids = !connected_ids;
      refresh_connected;
      agents;
      formatter = Cli_wire.formatter_of_config ~directory:start config;
      identity_service = ref None;
      goal = ref None;
      plugin_commands = [];
      plugin_default_model = None;
      plugin_wiring = None;
      deferred_plugin_load = ref None;
      deferred_catalog_load = ref None;
      expand_catalog_load = ref None;
      catalog_plugins_wait = ref None;
      finalize_reloaded_catalog = ref None;
      catalog_mutex = Mutex.create ();
      deep;
      compaction_executor = ref None;
      compaction_model_override = Hashtbl.create 8;
      compaction_model_override_mutex = Mutex.create ();
      save_limits = Hashtbl.create 8;
      save_limits_mutex = Mutex.create ();
      save_limit_forced_model = Hashtbl.create 4;
      upstream_session_ids = Upstream_session.create ();
      config_wire;
    }
  in
  (match !plugin_host_hooks_register with
   | Some register -> (try register ctx with _ -> ())
   | None -> ());
  catalog_refresh_apply :=
    (fun raw ->
      let prepared = Models_catalog.prepare raw in
      Gc_policy.trace "refresh.apply.prepared";
      let configured =
        fst (Models_catalog.apply_config prepared (live_config ()))
      in
      Gc_policy.trace "refresh.apply.configured";
      let base = discover_models configured in
      Gc_policy.trace "refresh.apply.discovered";
      catalog_base := base;
      merged_base := base;
      ctx.config_entries <- insert_console_entry ctx.config_entries;
      ctx.catalog <- finalize_catalog base;
      Gc_policy.trace "refresh.apply.finalized");
  let refresh_agents () =
    ctx.agents <-
      Agent.apply_documents ~home:paths.home
        (Agent.registry_of
           (Agent.builtins ~home:paths.home
              ~full_codemode:
                (Server_seed.resolve_flags ~channel:app_channel
                   ctx.config_entries
                |> List.assoc_opt "full_codemode"
                |> Option.map (fun (state : Server_seed.flag_state) ->
                       state.enabled)
                |> Option.value ~default:false)
              ()))
        (agent_documents ctx.config_entries)
  in
  (* A background discovery poll that changes the overlay (or the
     Console entry behind it) reloads the live catalog, entries,
     and agents, like the original's provider reload. *)
  let applied_notify_key = ref discovery_state.notify_key in
  let apply_overlay _overlay =
    ctx.config_entries <- insert_remote_entries ctx.config_entries;
    ctx.catalog <- finalize_catalog !merged_base;
    if discovery_state.notify_key <> !applied_notify_key then begin
      applied_notify_key := discovery_state.notify_key;
      refresh_agents ()
    end
  in
  Mutex.lock discovery_mutex;
  (* Contexts are not unregistered on close; keep only the newest
     callbacks so repeated load_context calls cannot grow this
     without bound. *)
  discovery_state.callbacks <-
    apply_overlay
    :: (let rec take n = function
          | [] -> []
          | _ when n <= 0 -> []
          | head :: rest -> head :: take (n - 1) rest
        in
        take 15 discovery_state.callbacks);
  let landed = discovery_state.overlay in
  Mutex.unlock discovery_mutex;
  (* The first poll may have landed before this context
     registered; its overlay already folded in through
     [finalize_catalog], but the Console entry still needs
     inserting. *)
  if landed <> [] || !console_entry <> None then apply_overlay landed;
  ctx_ref := Some ctx;
  (* Config hot reload lands here: adopt the reloaded base as
     the merged/catalog base so deferred load, discovery
     overlay and connection refresh finalize over the new
     config instead of resurrecting the startup one. *)
  ctx.finalize_reloaded_catalog :=
    Some
      (fun overlaid ->
        catalog_base := overlaid;
        merged_base := overlaid;
        finalize_catalog overlaid);
  (* plugin/provider/opencode.ts ProviderRefresh.register: usage
     limits ask for a reload when Console starts reporting Go for
     the workspace, since the config fetched before the
     subscription still lacks its provider. A catalog that already
     lists Go needs nothing; otherwise one discovery pass re-reads
     the Console config now instead of at the next poll, and the
     overlay callbacks apply it when it changed. The newest
     context's registration wins, like the discovery callbacks. *)
  (let _unregister =
     Provider_refresh.register "opencode" (fun () ->
         if
           not
             (List.exists
                (fun (snap : Models_catalog.snapshot) ->
                  snap.provider.id = Free_models.go_provider_id)
                ctx.catalog)
         then discovery_poll discovery_state)
   in
   ());
  shell_notice_ctx := Some ctx;
  install_console_watch_host ctx;
  (* Lite: no console watches / browser attachments to notify
     on prompt or session move. *)
  (* Remote documents reload (config.ts): WellKnown.Event.Updated
     and the 10-minute well-known manifest poll re-resolve the
     well-known documents into entries/catalog/agents; a failed
     refresh keeps the last resolved config (discover_wellknown).
     The Console document rides the background discovery poll. *)
  let reload_remote () =
    let base = discover_wellknown !merged_base in
    merged_base := base;
    ctx.config_entries <- insert_remote_entries ctx.config_entries;
    ctx.catalog <- finalize_catalog base;
    refresh_agents ()
  in
  wellknown_reload_hook := Some reload_remote;
  Credential.subscribe_switched credentials
    (fun ~integration_id _ ->
      let service =
        wellknown_service_of_db (Option.map Store_wiring.db wired)
      in
      if List.mem integration_id (Wellknown.origins service) then
        (try reload_remote () with _ -> ());
      (* ProviderRefresh.onSwitch: a subscription account switch
         drops the previous account's overlay at once and retries
         discovery immediately instead of waiting out the poll. *)
      if
        List.mem integration_id
          [ "opencode"; "github-copilot"; "digitalocean"; "litellm" ]
      then begin
        Mutex.lock discovery_mutex;
        discovery_state.overlay <- [];
        discovery_state.notify_key <- "";
        let callbacks = discovery_state.callbacks in
        Mutex.unlock discovery_mutex;
        List.iter
          (fun apply -> try apply [] with _ -> ())
          callbacks;
        ignore
          (Thread.create
             (fun () -> try discovery_poll discovery_state with _ -> ())
             ())
      end);
  (let service =
     wellknown_service_of_db (Option.map Store_wiring.db wired)
   in
   if Wellknown.snapshot service <> [] && not !wellknown_polling then begin
     wellknown_polling := true;
     ignore
       (Thread.create
          (fun () ->
            let rec loop () =
              Thread.delay 600.0;
              if Wellknown.snapshot service = [] then
                wellknown_polling := false
              else begin
                (* refresh publishes Updated when manifests moved
                   (the hook reloads); unchanged still re-resolves
                   the remote configs, as in config.ts. *)
                let changed =
                  try Wellknown.refresh service with _ -> false
                in
                if not changed then
                  (match !wellknown_reload_hook with
                   | Some reload -> (try reload () with _ -> ())
                   | None -> ());
                loop ()
              end
            in
            loop ())
          ())
   end);
  let plugins_applied = ref false in
  let apply_server_plugins () =
    (* The deferred catalog load releases [catalog_base] once the
       base is retained in [merged_base]; a plugin load that runs
       after it (the --prompt / line-home startup thread ensures
       the catalog first) must transform that retained base, not
       the released empty one -- loading over [] clobbered
       ctx.catalog and the first turn settled provider.no-route
       for configured providers. *)
    let base = if !catalog_base <> [] then !catalog_base else !merged_base in
    let agents, catalog, plugin_commands, plugin_default_model, plugin_wiring =
      load_server_plugins agents base
    in
    ctx.agents <- agents;
    merged_base := catalog;
    ctx.catalog <- finalize_catalog catalog;
    ctx.plugin_commands <- plugin_commands;
    ctx.plugin_default_model <- plugin_default_model;
    ctx.plugin_wiring <- plugin_wiring;
    plugins_applied := true;
    integrations_activated := true
  in
  (* Expand the snapshot-filtered decode to the full catalog
     (lite stage3): clear the filter, drop any filtered pending/
     cached copies so populate re-decodes unfiltered, recompute
     and re-apply plugin transforms. Idempotent once expanded. *)
  let expand_catalog () =
    if !Models_catalog.snapshot_filter <> None then begin
      Models_catalog.snapshot_filter := None;
      let singleton = catalog_fetch_of paths in
      Catalog_fetch.release_transient singleton.fetch;
      Catalog_fetch.invalidate singleton.fetch;
      Catalog_fetch.release_decoded_copies singleton.fetch;
      let base = compute_catalog () in
      catalog_base := base;
      ctx.config_entries <- insert_console_entry ctx.config_entries;
      if !plugins_applied then apply_server_plugins ()
      else begin
        merged_base := base;
        ctx.catalog <- finalize_catalog base
      end;
      catalog_base := [];
      Gc_policy.request_compact ()
    end
  in
  expand_catalog_hook := expand_catalog;
  ctx.expand_catalog_load := Some expand_catalog;
  if defer_catalog then
    ctx.deferred_catalog_load :=
      Some
        (fun () ->
          let base = compute_catalog () in
          catalog_base := base;
          ctx.config_entries <- insert_console_entry ctx.config_entries;
          (* Publish the catalog (bundled/cache free models
             included) before the plugin transform re-apply:
             server plugins loaded over the empty pre-catalog
             base at startup, and re-running their transforms
             over the real base respawns every plugin host
             (the seed fingerprint changed), which held the
             first /models fill for tens of seconds behind a
             "No items available" empty state. The picker reads
             the published catalog now; plugin provider/model
             merges land in the background and re-feed the TUI
             (catalog_refreshed_hook), like the original's
             reactive model store. A turn waits the re-apply
             out (ensure_catalog_full). *)
          merged_base := base;
          ctx.catalog <- finalize_catalog base;
          catalog_base := [];
          (match !catalog_loaded_hook with
           | Some hook -> (try hook ctx with _ -> ())
           | None -> ());
          if !plugins_applied then begin
            let landed = ref false in
            let landed_mutex = Mutex.create () in
            let landed_cond = Condition.create () in
            ctx.catalog_plugins_wait :=
              Some
                (fun () ->
                  Mutex.lock landed_mutex;
                  while not !landed do
                    Condition.wait landed_cond landed_mutex
                  done;
                  Mutex.unlock landed_mutex);
            ignore
              (Thread.create
                 (fun () ->
                   let started = Unix.gettimeofday () in
                   (try apply_server_plugins () with _ -> ());
                   Tui_wiring.timing_log "catalog.plugins_reapply"
                     started;
                   (match !catalog_loaded_hook with
                    | Some hook -> (try hook ctx with _ -> ())
                    | None -> ());
                   Mutex.lock landed_mutex;
                   landed := true;
                   Condition.broadcast landed_cond;
                   Mutex.unlock landed_mutex;
                   ctx.catalog_plugins_wait := None;
                   match !catalog_refreshed_hook with
                   | Some hook -> (try hook () with _ -> ())
                   | None -> ())
                 ())
          end);
  if defer_plugins then
    (* Server plugins (npm install + JS host setup) load off the
       first frame; the startup thread runs this and the startup
       refresh re-feeds agents/models/commands/plugin failures. *)
    ctx.deferred_plugin_load := Some apply_server_plugins
  else apply_server_plugins ();
  ctx

(* Run a deferred server-plugin load exactly once (TUI startup
   thread); no-op when plugins already loaded synchronously. *)
let run_deferred_plugins ctx =
  match !(ctx.deferred_plugin_load) with
  | Some load ->
      ctx.deferred_plugin_load := None;
      (try load () with _ -> ())
  | None -> ()

(* Run a deferred catalog load exactly once; a turn submitted
   before the startup thread lands it waits here instead of
   routing against an empty catalog. *)
let ensure_catalog ctx =
  Mutex.lock ctx.catalog_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock ctx.catalog_mutex)
    (fun () ->
      match !(ctx.deferred_catalog_load) with
      | Some load ->
          ctx.deferred_catalog_load := None;
          (try load () with _ -> ())
      | None -> ())

(* Catalog published but plugin transforms still re-applying,
   or the deferred load has not run yet: the picker marks an
   empty list Loading instead of No items. *)
let catalog_models_pending ctx =
  !(ctx.deferred_catalog_load) <> None
  || !(ctx.catalog_plugins_wait) <> None

(* A turn routes over plugin providers too, so it waits the
   background plugin re-apply out; only the picker (and other
   catalog readers) take the published catalog as-is. *)
let ensure_catalog_full ctx =
  ensure_catalog ctx;
  match !(ctx.catalog_plugins_wait) with
  | Some wait -> wait ()
  | None -> ()

(* Bounded ensure for the /models + /connect refresh: the
   catalog fetch/decode itself (no bundled/cache fallthrough
   fetch, well-known resolve) must not hold the picker fill
   past [seconds]; on timeout the refresh serves the models
   already in state (cached/free rows stay, never clobbered
   by an empty list) and the load finishing in the background
   re-feeds the TUI through catalog_refreshed_hook. *)
let ensure_catalog_deadline ctx seconds =
  if !(ctx.deferred_catalog_load) = None then true
  else begin
    let done_ = ref false in
    let started = Unix.gettimeofday () in
    ignore
      (Thread.create
         (fun () ->
           ensure_catalog ctx;
           done_ := true;
           (* only a load that outlived the deadline needs the
              re-feed; an in-time load is served by the refresh
              that waited for it *)
           if Unix.gettimeofday () -. started > seconds then
             match !catalog_refreshed_hook with
             | Some hook -> (try hook () with _ -> ())
             | None -> ())
         ());
    let deadline = Unix.gettimeofday () +. seconds in
    while (not !done_) && Unix.gettimeofday () < deadline do
      Thread.delay 0.01
    done;
    !done_
  end

let close_context ctx =
  (match ctx.plugin_wiring with
   | Some wiring -> Lite_stub.Plugin_wiring.shutdown wiring
   | None -> ());
  match ctx.wired with Some wired -> Store_wiring.close wired | None -> ()

let project_id_of directory = Project_id.resolve directory

(* ProjectTable.worktree lookup for session.list subpath="" root
   rows (session/store.ts). *)
let project_worktree_of ctx project_id =
  match ctx.wired with
  | Some wired -> (
      match Sqlite_store.get_project (Store_wiring.db wired) project_id with
      | Ok (Some project) -> Some project.Sqlite_store.worktree
      | _ -> None)
  | None -> None

(* Persist is incremental (only new/changed messages rewrite),
   but two concurrent persists (title thread vs turn settle,
   compaction settle vs notice) could still interleave and the
   older snapshot would erase the newest messages. Serialize,
   and snapshot inside the lock. Failure is never swallowed:
   retry, then log -- a silently dropped settle persist is
   lost history on refresh. The incremental cache only
   advances on success, so the next persist retries the same
   messages. *)
let persist_mutex = Mutex.create ()

let persist_session ctx session =
  match ctx.wired with
  | None -> ()
  | Some wired ->
      Mutex.lock persist_mutex;
      Fun.protect
        ~finally:(fun () -> Mutex.unlock persist_mutex)
        (fun () ->
          let rec attempt n =
            match Store_wiring.put_session wired session with
            | Ok _ -> ()
            | Error error ->
                if n < 3 then begin
                  Thread.delay (0.05 *. float_of_int n);
                  attempt (n + 1)
                end
                else
                  append_log_line
                    (Printf.sprintf
                       "persist_session failed session=%s error=%s"
                       session.Session.id
                       (Store_wiring.error_to_string error))
          in
          attempt 1)

let recent_model ctx =
  Session_store.list ctx.store ~parent:Session_store.Root ~limit:50 ()
  |> List.find_map (fun (session : Session.t) -> session.model)

(* Free_models.default over the usable catalog: configured, then
   recent session model, then first available (preferred free when
   signed out). *)
let default_model_ref ctx : Message.model_ref option =
  let recent =
    Option.map
      (fun (ref : Message.model_ref) -> (ref.providerID, ref.id))
      (recent_model ctx)
  in
  Free_models.default_model ~getenv:Sys.getenv_opt ~connected:ctx.connected
    ~connected_ids:ctx.connected_ids
    ~configured:
      (match ctx.config.Config.model with
       | Some _ as configured -> configured
       | None -> ctx.plugin_default_model)
    ~recent ctx.catalog
  |> Option.map (fun (model : Models_catalog.model_info) ->
         {
           Message.id = model.model_id;
           providerID = model.provider_id;
           variant = None;
         })

(* The Oauth_exec env builder lives with the auth section below;
   runner_config (above it) reaches it through this hook, filled
   at module load before any command runs. *)
let oauth_env_hook : (context -> unit) option ref = ref None

(* Identity service / goal plugin builders live with the auth and
   turn sections below; load_context callers reach them through
   these hooks, filled at module load before any command runs. *)
let identity_service_hook : (context -> unit) option ref = ref None

let goal_hook : (context -> Goal_wire.t) option ref = ref None

(* The /connect executor builder lives with the auth section
   below (auth_client); the root TUI reaches it through this hook. *)
let connect_executor_hook : (context -> Connect_exec.t) option ref =
  ref None

(* plugins.tsx check/update executor lives with the plugin command
   section below; the root TUI reaches it through this hook. *)
let plugin_action_hook :
    (context ->
     string ->
     (Tui_feature.plugin_entry list option, string) result)
    option
    ref =
  ref None

(* External TUI plugin host lifecycle (startup auto-load, command
   table feed, keymap dispatch) lives with the plugin section. *)
let tui_plugin_startup_hook : (context -> unit) option ref = ref None

(* Video recovery sweep (restart.ts recoverVideoJob): the original
   sweeps on managed/embedded server boot, and the TUI autostarts
   that service. Our TUI/mini run in-process with no service boot
   behind them, so the frontend start runs the same sweep once
   (polling layer + pending rows) instead of leaving rows from a
   previous frontend session untouched until a serve/run. The
   configure half lives with generate ops below; the once-guard
   keeps frontend switches (frontend_loop re-entry) from
   re-tracking rows a live track thread already owns. *)
let video_recovery_hook : (context -> unit) option ref = ref None
let video_recovery_started = ref false
let video_recovery_mutex = Mutex.create ()

let claim_video_recovery () =
  Mutex.lock video_recovery_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock video_recovery_mutex)
    (fun () ->
      if !video_recovery_started then false
      else begin
        video_recovery_started := true;
        true
      end)

let start_video_recovery ctx =
  if claim_video_recovery () then
    ignore
      (Thread.create
         (fun () ->
           (* Lazy catalog: do not decode the catalog just to sweep
              for recoverable rows. The sweep's track callback
              ensures it only when a video row actually needs
              re-tracking (video_get must not route against an
              empty catalog and terminally fail the row). *)
           Option.iter (fun start -> try start ctx with _ -> ())
             !video_recovery_hook)
         ())

let tui_plugin_commands_hook :
    (unit -> Lite_stub.Tui_plugin_js.command list) option ref =
  ref None

let tui_plugin_slots_hook :
    (Lite_stub.Tui_plugin_js.slot_input ->
     (string * string * string) list * Lite_stub.Tui_plugin_js.panel_event list)
    option
    ref =
  ref None

let tui_plugin_panel_hook :
    (unit -> (string * string * string) option) option ref =
  ref None

let tui_plugin_panel_close_hook : (unit -> unit) option ref = ref None

let tui_plugin_pending_dialogs_hook :
    ((Lite_stub.Tui_plugin_js.dialog_request -> Json.t) ->
     bool * Lite_stub.Tui_plugin_js.toast list)
    option
    ref =
  ref None

let tui_plugin_dispatch_hook :
    ((Lite_stub.Tui_plugin_js.dialog_request -> Json.t) ->
     (Lite_stub.Tui_plugin_js.toast -> unit) ->
     string ->
     string option ->
     string ->
     Lite_stub.Tui_plugin_js.toast list * Json.t option * Json.t option
     * string option * string option * string option
     * string option)
    option
    ref =
  ref None

let identity_service_of _ctx = None

let goal_of ctx =
  (* config "-opencode.goal" (plugin supervisor remove) disables
     the builtin goal plugin: no command, hooks, rpc or sweep;
     re-adding it re-enables. Checked per call so config reload
     takes effect; disabling disposes timers + the loaded
     instance reachability, as scope disposal does. *)
  if not (Lite_stub.Plugin.builtin_enabled_of_config ctx.config Goal.plugin_id) then begin
    (match !(ctx.goal) with
     | Some goal -> Goal_wire.clear_current goal
     | None -> ());
    Cli_wire.disarm_all_timers ();
    None
  end
  else
    match !(ctx.goal) with
    | Some goal ->
        Goal_wire.set_current goal;
        Some goal
    | None -> (
        match !goal_hook with
        | None -> None
        | Some build ->
            let goal = build ctx in
            ctx.goal := Some goal;
            Some goal)

(* Code Mode catalog context (gates/mode/media/artifact) for the
   runner's system-prompt catalog; builders live below
   (namespace_gates/media_available), filled at module load. *)
let catalog_context_hook :
    (context ->
    Session.t option ->
    Tool_namespace.gates * Codemode.mode * bool * bool * string option)
    option
    ref =
  ref None

(* core/codemode catalog delta state per session: loaded from the
   instruction_entry rows on first use, persisted on every delta,
   so turn N+1 sends only the catalog change (instructions.ts). *)
let catalog_states : (string, (string * Json.t) list ref) Hashtbl.t =
  Hashtbl.create 8

(* session.instructions.updated publish (instruction-state.ts
   commit): the catalog persist below runs inside a turn, possibly
   before serve mounts its SSE producer, so publish goes through
   this hook like reference_publish_hook; serve installs it.
   Without a producer (run/TUI local) there is no bus. *)
let instructions_publish_hook :
    (session_id:string ->
    delta:Json.t ->
    text:string ->
    initial:bool ->
    unit)
    option
    ref =
  ref None

let catalog_state_for ctx session =
  match session with
  | None -> (None, None)
  | Some (session : Session.t) ->
      let state =
        match Hashtbl.find_opt catalog_states session.id with
        | Some state -> state
        | None ->
            let loaded =
              match ctx.wired with
              | Some wired -> (
                  match
                    Store_wiring.instruction_entries wired session.id
                  with
                  | Ok entries -> entries
                  | Error _ -> [])
              | None -> []
            in
            let state = ref loaded in
            Hashtbl.replace catalog_states session.id state;
            state
      in
      let persist delta hash_delta text initial =
        (match ctx.wired with
        | Some wired ->
            List.iter
              (fun (key, value) ->
                ignore
                  (Store_wiring.instruction_entry_put wired session.id key
                     value))
              delta;
            (* instruction-state commit + message-updater
               session.instructions.updated: a non-initial delta with
               rendered text appends a system notice whose metadata
               carries instructionDelta, so fork/revert can rebuild
               the state at any message (InstructionState.at). *)
            if (not initial) && delta <> [] && text <> "" then begin
              let sources = List.map fst hash_delta in
              let delta_json =
                Message.Object
                  (List.map
                     (fun (key, hash) ->
                       ( key,
                         match hash with
                         | Some hash -> Message.String hash
                         | None -> Message.Null ))
                     hash_delta)
              in
              ignore
                (Store_wiring.append_message wired session.id
                   (Message.system
                      ~metadata:
                        [
                          ("notice", Message.String "instructions");
                          ( "instructionSources",
                            Message.Array
                              (List.map
                                 (fun source -> Message.String source)
                                 sources) );
                          ("instructionDelta", delta_json);
                        ]
                      ~description:
                        ("Instructions updated: "
                        ^ String.concat ", " sources)
                      text))
            end
        | None -> ());
        (* instruction-state commit: initial baseline always
           publishes; a later empty delta publishes nothing. *)
        if initial || hash_delta <> [] then
          Option.iter
            (fun publish ->
              publish ~session_id:session.id
                ~delta:
                  (Json.Object
                     (List.map
                        (fun (key, hash) ->
                          ( key,
                            match hash with
                            | Some hash -> Json.String hash
                            | None -> Json.String "removed" ))
                        hash_delta))
                ~text ~initial)
            !instructions_publish_hook
      in
      (Some state, Some persist)

(* The directory a session's context assembles from: its own
   location, never the process cwd. A session switched/forked/
   childed into another project must not inherit the launching
   directory's instructions, tools cwd, or project identity
   (that is cross-project context bleed: the model answers about
   the wrong codebase). Falls back to cwd only when the recorded
   location no longer exists. *)
let session_directory (session : Session.t) =
  let directory = session.Session.location.directory in
  if directory <> "" && Sys.file_exists directory then directory
  else Sys.getcwd ()

(* The session's working directory (cd): the stored cwd when set
   and present, else the Location directory. *)
let session_cwd_directory (session : Session.t) =
  match Session.cwd session with
  | Some (absolute, "local")
    when absolute <> "" && Sys.file_exists absolute ->
      absolute
  | _ -> session_directory session

(* ---------- cxu save call limit registry ----------
   Per-session state in ctx.save_limits (Save_limit). All
   access under save_limits_mutex; the state record itself
   is mutated only under it (the trigger runs on the turn
   thread, counting on step threads, panel dispatch on the
   plugin thread). *)
let save_limit_state ctx session_id =
  Mutex.lock ctx.save_limits_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock ctx.save_limits_mutex)
    (fun () ->
      match Hashtbl.find_opt ctx.save_limits session_id with
      | Some state -> state
      | None ->
          let state = Save_limit.create () in
          Hashtbl.replace ctx.save_limits session_id state;
          state)

let save_limit_peek ctx session_id =
  Mutex.lock ctx.save_limits_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock ctx.save_limits_mutex)
    (fun () -> Hashtbl.find_opt ctx.save_limits session_id)

let save_limit_count_call ctx ~session_id ~(model : Message.model_ref) =
  if model.providerID <> "" && model.id <> "" then begin
    let state = save_limit_state ctx session_id in
    Mutex.lock ctx.save_limits_mutex;
    Fun.protect
      ~finally:(fun () -> Mutex.unlock ctx.save_limits_mutex)
      (fun () ->
        Save_limit.incr state
          (Save_limit.model_key model.providerID model.id))
  end

(* Upstream session id override for a session, when a
   plugin or host feature set/rotated one. *)
let save_limit_upstream_id ctx session_id =
  Upstream_session.get ctx.upstream_session_ids session_id

(* Turn-boundary trigger, installed below once the
   compaction executor exists (stream_turn runs above it). *)
let save_limit_turn_hook :
    (context -> Session.t -> Message.model_ref -> unit) option ref =
  ref None

let runner_config ?session ?tools ?kind ?output_cap ?verbatim_system
    ?native_safety ctx =
  let recent =
    Option.map
      (fun (ref : Message.model_ref) ->
        {
          Model_ref.provider_id = ref.providerID;
          model_id = ref.id;
          variant = ref.variant;
        })
      (recent_model ctx)
  in
  let state_dir = (Platform.Paths.current ()).state in
  (try Unix.mkdir state_dir 0o700 with _ -> ());
  let catalog_context =
    Option.map (fun build -> build ctx session) !catalog_context_hook
  in
  let catalog_field pick = Option.map pick catalog_context in
  Runner_provider.create ~catalog:ctx.catalog ~credentials:ctx.credentials
    ~getenv:Sys.getenv_opt ?tools
    ?oauth_env:(Option.map (fun build -> build ctx) !oauth_env_hook)
    ~credential_lock_dir:state_dir
    ~persist_credential:(fun id value ->
      match ctx.wired with
      | Some wired ->
          Store_wiring.credential_update wired id ~value ()
          |> Result.map_error Store_wiring.error_to_string
          |> Result.map ignore
      | None -> Ok ())
    ?identity_service:(identity_service_of ctx)
    ?configured_model:
      (match ctx.config.Config.model with
       | Some _ as configured -> configured
       | None -> ctx.plugin_default_model)
    ?recent_model:recent ~app_name:(app_name ()) ~app_version:version
    ~app_channel
    ~project_id:
      (project_id_of
         (match session with
          | Some session -> session_directory session
          | None -> Sys.getcwd ()))
    ?catalog_gates:(catalog_field (fun (gates, _, _, _, _) -> gates))
    ?catalog_mode:(catalog_field (fun (_, mode, _, _, _) -> mode))
    ?catalog_image:(catalog_field (fun (_, _, image, _, _) -> image))
    ?catalog_video:(catalog_field (fun (_, _, _, video, _) -> video))
    ?catalog_artifact_description:
      (Option.bind catalog_context
         (fun (_, _, _, _, description) -> description))
    ?catalog_state_on_change:(snd (catalog_state_for ctx session))
    ?parent_session_id:
      (Option.bind session (fun (session : Session.t) ->
           Option.map
             (fun parent ->
               Option.value (save_limit_upstream_id ctx parent)
                 ~default:parent)
             session.parentID))
    ?upstream_session_id:
      (Option.bind session (fun (session : Session.t) ->
           save_limit_upstream_id ctx session.id))
    ?fork_session_id:
      (Option.bind session (fun (session : Session.t) ->
           Option.map (fun (fork : Session.fork) -> fork.sessionID)
             session.fork))
    ?catalog_state:
      (match (session, ctx.wired) with
       | Some (session : Session.t), Some wired ->
           Some
             (ref
                (Sqlite_store.instruction_values_load
                   (Store_wiring.db wired) session.id))
       | _ -> None)
    ?on_catalog_state:
      (match (session, ctx.wired) with
       | Some (session : Session.t), Some wired ->
           Some
             (fun values ->
               Sqlite_store.instruction_values_save
                 (Store_wiring.db wired) session.id values)
       | _ -> None)
    ?request_kind:kind ?output_cap ?verbatim_system ?native_safety
    ~config_entries:ctx.config_entries
    ~directory:
      (match session with
       | Some session -> session_directory session
       | None -> Sys.getcwd ())
    ()

let agent_info ctx agent_id =
  match Agent.resolve ctx.agents (Some agent_id) with
  | Some agent -> agent
  | None -> (
      match Agent.selected_default ctx.agents with
      | Some agent -> agent
      | None -> Agent.default_info agent_id)

(* permission.ts configured: agent rules ++ session rules. *)
(* Agent.select(undefined): configured default_agent, else build,
   else first selectable. *)
let default_agent_id ctx = (Agent.select ctx.agents None).Agent.id

(* plugin-browser agent transform: ACCESS deny appended after every
   agent's configured rules, so the browser tools and their skill
   hide until an attachment's session grant (later rules) allows
   them. A configured agent deny still wins at call time through
   Browser_connection.denial, not through listing. *)
let policy_of (agent : Agent.info) (session : Session.t) =
  Permission.from_rules
    [
      agent.Agent.permissions;
      Lite_stub.browser_access_deny_rules;
      Permission.rules_of_json session.Session.permissions;
    ]

let agent_policy_of (agent : Agent.info) =
  Permission.from_rules
    [ agent.Agent.permissions; Lite_stub.browser_access_deny_rules ]


(* System prompt assembly (session/model-request.ts baseTranscript +
   session/context.ts instruction order): baseline prompt with tool
   guidance (or agent.system), then initial instructions in source
   order -- skills, discovery (AGENTS.md), builtins (date +
   environment), agent instructions last. Provider prompt
   optimization is applied by the runner once the model resolves. *)
(* Flag-gated tool registry (plugin/internal.ts): one registry per
   context, rebuilt once per changed flag snapshot; config reload
   edits that flip no gated flag keep the registered set. *)
let gated_registries : (context * Flag_service.registry) list ref = ref []

let gated_tools_of ctx =
  let flags =
    Server_seed.resolve_flags ~channel:app_channel ctx.config_entries
  in
  let registry =
    match
      List.find_map
        (fun (cached, registry) ->
          if cached == ctx then Some registry else None)
        !gated_registries
    with
    | Some registry -> registry
    | None ->
        let registry = Flag_service.make_registry flags in
        gated_registries := (ctx, registry) :: !gated_registries;
        registry
  in
  ignore (Flag_service.refresh_registry registry flags);
  Flag_service.registry_gated registry

(* Reference service (reference.ts + config/plugin/reference.ts):
   config references register once per context; Git sources
   materialize through RepositoryCache.ensure (daily throttle, KV
   attempt record) on a background thread, hourly polling while a
   Git reference exists. Failures log, never block the turn. *)
let reference_services : (context * string * Reference.service) list ref =
  ref []

(* reference.updated publish (reference.ts notify -> bus.publish
   Reference.Event.Updated {}): the service is created lazily per
   context, possibly before serve mounts its SSE producer, so
   publish goes through this hook; serve_with_events installs it
   and every later change reaches event.subscribe subscribers.
   Without a producer (run/TUI local) there is no bus to publish
   on, matching the original's per-location bus. *)
let reference_publish_hook : (unit -> unit) option ref = ref None

let reference_registrations :
    (context * string * (unit -> unit)) list ref =
  ref []

(* (Re)register the config references transform for [ctx]:
   config reload unregisters the previous transform and registers
   the reloaded entries, so a references edit replays through
   State.changes and publishes reference.updated like the
   original config plugin re-registration. *)
let register_reference_config ?directory ctx service =
  let directory = Option.value directory ~default:(Sys.getcwd ()) in
  (match
     List.find_map
       (fun (cached, dir, unregister) ->
         if cached == ctx && dir = directory then Some unregister else None)
       !reference_registrations
   with
  | Some unregister -> unregister ()
  | None -> ());
  let paths = Platform.Paths.current () in
  let infos =
    Server_seed.references ~directory ~home:paths.home
      ~repos:paths.repos ctx.config_entries
  in
  let unregister =
    Reference.transform_scoped service (fun editor ->
      List.iter
        (fun item ->
          let name =
            Option.bind (Json.find "name" item) Json.as_string
          in
          let source = Json.find "source" item in
          let field key =
            Option.bind source (fun source ->
                Option.bind (Json.find key source) Json.as_string)
          in
          let description = field "description" in
          let hidden =
            match
              Option.bind source (fun source ->
                  Json.find "hidden" source)
            with
            | Some (Json.Bool flag) -> Some flag
            | _ -> None
          in
          match (name, field "type") with
          | Some name, Some "local" -> (
              match field "path" with
              | Some path ->
                  editor.Reference.add name
                    (Reference.Local { path; description; hidden })
              | None -> ())
          | Some name, Some "git" -> (
              match field "repository" with
              | Some repository ->
                  editor.Reference.add name
                    (Reference.Git
                       {
                         repository;
                         branch = field "branch";
                         description;
                         hidden;
                       })
              | None -> ())
          | _ -> ())
        infos)
  in
  reference_registrations :=
    (ctx, directory, unregister)
    :: List.filter
         (fun (cached, dir, _) -> cached != ctx || dir <> directory)
         !reference_registrations

(* HomeMemoryPlugin (plugin/home-memory.ts): when the
   home_memory flag is on (off by default in release builds),
   every location gets the shared personal workspace as the
   "files" reference and an hourly maintenance tick (daily
   inside) runs while the location is active. Activation is
   once per context+directory, alongside the reference service
   that carries the description into the system prompt. *)
let home_memory_wake_hook : (context -> string -> unit) option ref = ref None

let home_memory_activated : (context * string) list ref = ref []

(* /memory runtime toggle (user addition): overrides the flag
   for this process; config persistence is separate. *)
let home_memory_override : bool option ref = ref None
let home_memory_unregisters : (unit -> unit) list ref = ref []

let home_memory_enabled ctx =
  Option.value !home_memory_override
    ~default:(flag_enabled ctx "home_memory")

let activate_home_memory ctx service =
  if home_memory_enabled ctx then begin
    let paths = Platform.Paths.current () in
    let directory = Platform.Paths.join paths.data "files" in
    let skills = Platform.Paths.join paths.config "skills" in
    Home_memory.ensure_dirs ~directory ~skills;
    let unregister =
      Reference.transform_scoped service (fun editor ->
        editor.Reference.add "files"
          (Reference.Local
             {
               path = directory;
               description =
                 Some (Home_memory.description ~directory ~skills);
               hidden = None;
             }))
    in
    home_memory_unregisters := unregister :: !home_memory_unregisters;
    let db = Option.map Store_wiring.db ctx.wired in
    let info_of (session : Session.t) : Home_memory.session_info =
      {
        id = session.id;
        title = session.title;
        directory = session.location.directory;
        updated_ms = session.time_updated;
        metadata = session.metadata;
        archived = session.time_archived <> None;
      }
    in
    let deps : Home_memory.deps =
      {
        storage_get =
          (fun key ->
            Option.bind db (fun db ->
                Kv.get db (Home_memory.storage_key key)));
        storage_set =
          (fun key value ->
            Option.iter
              (fun db -> Kv.set db (Home_memory.storage_key key) value)
              db);
        list_sessions =
          (fun () ->
            Session_store.list ctx.store ~parent:Session_store.Root
              ~limit:100 ()
            |> List.map info_of);
        context =
          (fun session_id ->
            Option.map Session.history
              (Session_store.get ctx.store session_id));
        get_session =
          (fun session_id ->
            Option.map info_of (Session_store.get ctx.store session_id));
        create_session =
          (fun ~title ~directory:home ~metadata ->
            match
              Session_store.create ctx.store ~title
                ~location:{ Session.directory = home; workspaceID = None }
                ~metadata ()
            with
            | Ok session ->
                persist_session ctx session;
                session.id
            | Error _ -> failwith "home-memory: session create failed");
        archive_session =
          (fun session_id ->
            match
              Session_store.update ctx.store session_id ~archived:true ()
            with
            | Ok session -> persist_session ctx session
            | Error _ -> ());
        prompt =
          (fun ~session_id ~text ->
            ignore
              (Session_deep.admit ctx.deep ~session_id
                 ~id:("msg_" ^ Message.Identifier.ascending ())
                 ~kind:"user"
                 ~payload:(Json.Object [ ("text", Json.String text) ])
                 ~delivery:"queue" ~admitted_after:0);
            Option.iter
              (fun wake -> wake ctx session_id)
              !home_memory_wake_hook);
      }
    in
    let rec tick () =
      (try
         if home_memory_enabled ctx then
           Home_memory.run_maintenance deps ~directory ~skills
             ~home:paths.home ~now_ms:(Message.now_ms ())
       with exn ->
         Logging.warn
           ("memory maintenance failed: " ^ Printexc.to_string exn));
      Thread.delay 3600.;
      tick ()
    in
    ignore (Thread.create tick ())
  end

(* /memory on|off|status: persist + apply now. On activates
   every known location; off unregisters the files reference
   and stops maintenance ticks. *)
let apply_memory_command ctx args =
  match Home_memory.parse_command args with
  | Home_memory.Usage -> Error Home_memory.usage
  | Home_memory.Status ->
      Tui_app.set_memory_indicator (home_memory_enabled ctx);
      Ok (Home_memory.status_message (home_memory_enabled ctx))
  | (Home_memory.On | Home_memory.Off) as command ->
      let enabled = command = Home_memory.On in
      (match Home_memory.set_enabled enabled with
       | Error message -> Error message
       | Ok _path ->
           home_memory_override := Some enabled;
           Tui_app.set_memory_indicator enabled;
           if enabled then
             List.iter
               (fun (cached, directory) ->
                 if cached == ctx then
                   match
                     List.find_map
                       (fun (c, dir, service) ->
                         if c == ctx && dir = directory then
                           Some service
                         else None)
                       !reference_services
                   with
                   | Some service -> activate_home_memory ctx service
                   | None -> ())
               !home_memory_activated
           else begin
             List.iter (fun unregister -> unregister ())
               !home_memory_unregisters;
             home_memory_unregisters := []
           end;
           Ok
             (Home_memory.status_message enabled
              ^ " Saved to global config."))

(* /fps on|off|status (user addition): persist debug.show_fps
   in cli.json and apply to the TUI overlay immediately. *)
let apply_fps_command args =
  match Tui_app.parse_fps_command args with
  | Tui_app.Fps_usage -> Error Tui_app.fps_usage
  | Tui_app.Fps_status ->
      Ok
        (Tui_app.fps_status_message
           (Tui_app.debug_fps_is_enabled ()))
  | (Tui_app.Fps_on | Tui_app.Fps_off) as command ->
      let enabled = command = Tui_app.Fps_on in
      let path =
        Filename.concat (Platform.Paths.current ()).config "cli.json"
      in
      let config = Tui_effects.load_config path in
      let _config, error =
        Tui_effects.update_config_result ~path config (fun current ->
            Tui_effects.set_path current [ "debug"; "show_fps" ]
              (Json.Bool enabled))
      in
      (match error with
       | Some message -> Error message
       | None ->
           Tui_app.set_debug_fps enabled;
           Ok
             (Tui_app.fps_status_message enabled
              ^ " Saved to cli config."))

let reference_service_of ?directory ctx =
  let directory = Option.value directory ~default:(Sys.getcwd ()) in
  match
    List.find_map
      (fun (cached, dir, service) ->
        if cached == ctx && dir = directory then Some service else None)
      !reference_services
  with
  | Some service -> service
  | None ->
      let paths = Platform.Paths.current () in
      let db = Option.map Store_wiring.db ctx.wired in
      let ensure (input : Reference.ensure_input) =
        ignore
          (Thread.create
             (fun () ->
               match
                 Repository_cache.ensure ~repos:paths.repos
                   ~kv_get:(fun key ->
                     Option.bind db (fun db -> Kv.get db key))
                   ~kv_set:(fun key value ->
                     Option.iter (fun db -> Kv.set db key value) db)
                   ?branch:input.branch
                   ~refresh:
                     (match input.refresh with
                      | "forced" -> Repository_cache.Forced
                      | "never" -> Repository_cache.Never
                      | _ -> Repository_cache.Daily)
                   input.reference
               with
               | Ok _ -> ()
               | Error error ->
                   Logging.warn
                     ("failed to materialize reference: "
                     ^ Repository_cache.error_message error))
             ())
      in
      let schedule delay_ms callback =
        let cancelled = ref false in
        ignore
          (Thread.create
             (fun () ->
               Thread.delay (float_of_int delay_ms /. 1000.);
               if not !cancelled then callback ())
             ());
        fun () -> cancelled := true
      in
      let service =
        Reference.make_service ~repos:paths.repos ~ensure
          ~publish:(fun () ->
            match !reference_publish_hook with
            | Some publish -> publish ()
            | None -> ())
          ~schedule
      in
      reference_services := (ctx, directory, service) :: !reference_services;
      register_reference_config ~directory ctx service;
      if
        not
          (List.exists
             (fun (cached, dir) -> cached == ctx && dir = directory)
             !home_memory_activated)
      then begin
        home_memory_activated := (ctx, directory) :: !home_memory_activated;
        activate_home_memory ctx service
      end;
      service

let namespace_mcp_registry : Lite_stub.Mcp_wiring.t option ref = ref None

(* ---------- skill resolution ---------- *)

(* MCP-origin skills (plugin/mcp-skill.ts) over the connected MCP
   registry, when one exists: listed skills register as
   server:name, confirmed ones resolve by SKILL.md URI. *)
(* Lite: no MCP-origin skills. *)
let mcp_skill_registry () = None

(* Builtin skills (plugin/skill.ts, codemode-agents.ts): registered
   first, config/MCP skills override by id keeping position. *)
let builtin_skills ctx =
  let paths = Platform.Paths.current () in
  let api = flag_enabled ctx "opencode_api" in
  let opencode_content =
    if not api then Skill_builtins.opencode_md
    else
      (* Replace ## [API] section up to ## [Client]. *)
      let content = Skill_builtins.opencode_md in
      let find needle =
        let n = String.length content and m = String.length needle in
        let rec go i =
          if i + m > n then None
          else if String.sub content i m = needle then Some i
          else go (i + 1)
        in
        go 0
      in
      match (find "## [API]", find "## [Client]") with
      | Some start, Some stop when stop > start ->
          String.sub content 0 start
          ^ Skill_builtins.opencode_api_md ^ "\n"
          ^ String.sub content stop (String.length content - stop)
      | _ -> content
  in
  let plugins =
    Option.value ctx.config.Config.plugins ~default:[]
    |> List.filter_map (function
         | Json.String name -> Some name
         | Json.Object fields -> (
             match List.assoc_opt "package" fields with
             | Some (Json.String name) -> Some name
             | _ -> None)
         | _ -> None)
    |> List.sort String.compare
  in
  let env name =
    match Sys.getenv_opt name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  let terminal =
    [ ("TERM_PROGRAM", env "TERM_PROGRAM"); ("TERM", env "TERM");
      ("COLORTERM", env "COLORTERM") ]
    |> List.filter_map (fun (name, value) ->
           Option.map (fun value -> name ^ "=" ^ value) value)
    |> function
    | [] -> "Unavailable: terminal environment variables are not set"
    | parts -> String.concat ", " parts
  in
  let shell =
    match env "SHELL" with
    | Some shell -> shell
    | None -> (
        match env "ComSpec" with
        | Some shell -> shell
        | None ->
            Option.value (env "COMSPEC")
              ~default:"Unavailable: shell environment variable is not set")
  in
  let uname args =
    Platform.uname_field
      (match args with "-m" -> 1 | "-r" -> 2 | _ -> 0)
  in
  let os_type = uname "-s" in
  let platform = Platform.node_platform in
  let arch = Platform.arch in
  let report_content =
    String.concat "\n"
      [
        Skill_builtins.report_md;
        "";
        "## Runtime Diagnostics Snapshot";
        "";
        "These values were captured when the built-in report skill was registered. Verify them before publishing.";
        "";
        "- opencode version: " ^ version;
        "- install/channel: " ^ app_channel;
        Printf.sprintf "- OS: %s %s (%s %s)" os_type (uname "-r") platform
          arch;
        "- Terminal: " ^ terminal;
        "- Shell: " ^ shell;
        "- Active plugins: "
        ^ (if plugins = [] then "None found in config"
           else String.concat ", " plugins);
        "- Log directory: " ^ paths.Platform.Paths.log;
      ]
  in
  let skill id name description content files : Instructions.skill =
    {
      id;
      name;
      description = Some description;
      autoinvoke = None;
      path = "skill://" ^ id ^ "/SKILL.md";
      content;
      files;
      origin_server = None;
    }
  in
  [
    skill "opencode" "OpenCode" Skill_builtins.opencode_description
      opencode_content
      (if api then Skill_builtins.opencode_api_files else []);
    skill "report" "Report" Skill_builtins.report_description
      report_content [];
    skill "browser" "Browser" Skill_builtins.browser_description
      Skill_builtins.browser_md [];
  ]
  @
  if flag_enabled ctx "codemode_agents" then
    [
      skill "codemode-agents" "Code Mode agents"
        Skill_builtins.codemode_agents_description
        Skill_builtins.codemode_agents_md [];
    ]
  else []

let skills_of ?directory ctx =
  let paths = Platform.Paths.current () in
  let directory = Option.value directory ~default:(Sys.getcwd ()) in
  (* config/discovery.ts sources: global, project .opencode
     ancestors root->cwd, managed system last; claude/agents roots
     global then ancestors. Project/claude disable switches gate
     the walk (OPENCODE_DISABLE_PROJECT_CONFIG,
     OPENCODE_DISABLE_CLAUDE_CODE_SKILLS). *)
  let discovered = discover_sources paths directory in
  let config_directories =
    (match discovered.Config_discovery.global with
     | Some dir -> [ dir ]
     | None -> [])
    @ List.map fst discovered.Config_discovery.project
    @ (match discovered.Config_discovery.system with
       | Some (dir, true) -> [ dir ]
       | _ -> [])
  in
  (* Configured skill sources come from the requested location's
     own config documents (config/plugin/skill.ts resolve over
     that location's entries). ctx.config is the cwd location's
     merged config; using it for every directory leaked the serve
     project's skills entries (url, ~/, glob) into plain, /tmp,
     and sibling-project locations (par182 dual-serve). *)
  let configured =
    let absolute = Platform.Paths.resolve_path (Sys.getcwd ()) directory in
    if absolute = Platform.Paths.resolve_path (Sys.getcwd ()) (Sys.getcwd ())
    then Option.value ctx.config.Config.skills ~default:[]
    else
      try
        let loaded =
          Config_load.load
            ?content:(Sys.getenv_opt "OPENCODE_CONFIG_CONTENT")
            ~paths ~sources:discovered ~start:directory ()
        in
        Option.value loaded.Config_load.config.Config.skills ~default:[]
      with _ -> Option.value ctx.config.Config.skills ~default:[]
  in
  let sources =
    Instructions.resolve_sources ~config_directories ~configured
      ~home:paths.home ~location:directory
  in
  (* Activation order: builtin, compatibility (.claude/.agents
     roots), config/discovered, MCP. Later sources override by id
     keeping the first position; MCP never overrides an existing
     id (mcp-skill.ts editor.get skip). *)
  let compat =
    Instructions.compatibility_directories
      ~claude:discovered.Config_discovery.claude
      ~agents:discovered.Config_discovery.agents
    |> List.concat_map Instructions.load_skill_directory
  in
  (* Plugin transform skills (ctx.skill.transform editor.add):
     registered over the seeded registry, so they override by id
     keeping the first position and append when new; MCP skills
     still never override an existing id. *)
  let plugin_skills =
    match ctx.plugin_wiring with
    | None -> []
    | Some wiring ->
        Lite_stub.Plugin_transform.registry_skills wiring.Lite_stub.Plugin_wiring.registry
        |> List.filter_map (fun (id, item) ->
               let string_field name =
                 match Json.find name item with
                 | Some (Json.String value) -> Some value
                 | _ -> None
               in
               Some
                 ({
                    Instructions.id;
                    name = Option.value (string_field "name") ~default:id;
                    description = string_field "description";
                    autoinvoke =
                      (match Json.find "autoinvoke" item with
                       | Some (Json.Bool value) -> Some value
                       | _ -> None);
                    path =
                      Option.value (string_field "path")
                        ~default:("skill://" ^ id ^ "/SKILL.md");
                    content =
                      Option.value (string_field "content") ~default:"";
                    files =
                      (match Json.find "files" item with
                       | Some (Json.Array files) ->
                           List.filter_map
                             (fun file ->
                               match file with
                               | Json.String name -> Some (name, "")
                               | Json.Object _ -> (
                                   match
                                     ( Json.find "name" file,
                                       Json.find "content" file )
                                   with
                                   | Some (Json.String name), Some (Json.String content) ->
                                       Some (name, content)
                                   | Some (Json.String name), _ ->
                                       Some (name, "")
                                   | _ -> None)
                               | _ -> None)
                             files
                       | Some (Json.Object fields) ->
                           List.filter_map
                             (fun (name, value) ->
                               match value with
                               | Json.String content -> Some (name, content)
                               | _ -> Some (name, ""))
                             fields
                       | _ -> []);
                    origin_server = None;
                  }
                   : Instructions.skill))
  in
  let local =
    Instructions.merge_skills
      [
        builtin_skills ctx;
        compat;
        Instructions.load_skills ~pull:Skill_discovery.pull_memoized sources;
        plugin_skills;
      ]
    |> List.filter (fun (skill : Instructions.skill) ->
           not
             (Managed_policy.denied
                (Managed_policy.statements_of_entries ctx.config_entries)
                "skill.use" skill.id))
  in
  local

let system_parts_for ?directory ?session ctx agent =
  let paths = Platform.Paths.current () in
  let directory = Option.value directory ~default:(Sys.getcwd ()) in
  (* skill/instructions.ts: guidance over the full registry
     (builtin, compat, config, MCP), deny-filtered by the
     agent+session policy. *)
  let skills =
    skills_of ~directory ctx
    |> Instructions.available
         (match session with
          | Some session -> policy_of agent session
          | None -> agent_policy_of agent)
  in
  (* mcp/instructions.ts: server instructions for servers with a
     reachable tool, first in session/context.ts order. The registry
     is the one the tool namespace connected; guidance never forces
     a connect of its own. *)
  let mcp_instructions =
    match !namespace_mcp_registry with
    | None -> []
    | Some registry -> (
        match
          Lite_stub.Mcp_wiring.guidance_summaries
            ~policy:
              (match session with
               | Some session -> policy_of agent session
               | None -> agent_policy_of agent)
            registry
        with
        | [] -> []
        | summaries -> [ Instructions.render_mcp_summaries summaries ])
  in
  (* reference/instructions.ts: described project references from
     config, ahead of skills (session/context.ts order). *)
  let reference_instructions =
    let infos = Reference.list (reference_service_of ~directory ctx) in
    match Instructions.reference_summaries infos with
    | [] -> []
    | summaries -> [ Instructions.render_reference_summaries summaries ]
  in
  let skill_instructions =
    if
      List.exists
        (fun (skill : Instructions.skill) ->
          skill.description <> None && skill.autoinvoke <> Some false)
        skills
    then [ Instructions.render_guidance skills ]
    else []
  in
  let discovery =
    match
      Instructions.load ~paths ~start:directory ~root:directory
        ~options:
          { Instructions.default_options with
            claude = claude_prompt_enabled () }
        ~configured:
          (Option.value ctx.config.Config.instructions ~default:[])
        ()
    with
    | Ok files when files <> [] -> [ Instructions.render files ]
    | _ -> []
  in
  let builtins =
    System_prompt.builtin_instructions ~directory
      ~project_directory:(System_prompt.project_directory directory)
      ~git:(System_prompt.is_git_directory directory) ~tmp:paths.tmp
  in
  let agent_instructions =
    match Agent.instruction_texts agent with
    | Some texts -> [ texts.Agent.active ]
    | None -> []
  in
  let parts =
    Agent.system_parts
      ~default_prompt:(System_prompt.make Tool_loop.names)
      agent
      ~initial_instructions:
        (mcp_instructions @ reference_instructions @ skill_instructions
         @ discovery @ builtins @ agent_instructions)
  in
  (* session/context plugin hook (hooks.ts): interface retained,
     but prompt rewriting is forbidden. The free-model gateway
     judges the exact shape of the system prompt and tool
     descriptions; changing even a little is treated as a
     violation and returns 429 FreeUsageLimitError (measured
     2026-12-21, legacy codex prompt state). A plugin returning
     the event unchanged is fine; any rewrite is rejected with
     an error and never reaches the model. See Prompt_guard. *)
  (match ctx.plugin_wiring with
   | Some wiring
     when Lite_stub.Plugin_wiring.has_hook_point wiring ~domain:"session"
            ~name:"context" ->
       let tools =
         List.map
           (fun (definition : Tool_loop.definition) ->
             (definition.name, definition.description))
           Tool_loop.registry
       in
       let event =
         Json.Object
           [
             ( "sessionID",
               match session with
               | Some session -> Json.String session.Session.id
               | None -> Json.Null );
             ("agent", Json.String agent.Agent.id);
             ( "system",
               Json.Array (List.map (fun part -> Json.String part) parts) );
             ( "tools",
               Json.Array
                 (List.map
                    (fun (name, description) ->
                      Json.Object
                        [
                          ("name", Json.String name);
                          ("description", Json.String description);
                        ])
                    tools) );
           ]
       in
       (match
          Lite_stub.Plugin_wiring.trigger wiring ~domain:"session" ~name:"context"
            event
        with
        | Error message -> failwith message
        | Ok edited -> (
            match Prompt_guard.validate ~system:parts ~tools edited with
            | Ok () -> ()
            | Error message -> failwith message))
   | _ -> ());
  parts

(* One provider turn through Runner_routing: model selection
   (explicit, agent, history, configured, free default), credential
   resolution, companion headers and the wire transport all live
   there, with Chat/Messages delegating to Runner_provider and
   Responses/Gemini/Bedrock/Vertex packages routed to their own
   adapters; callers keep their own event rendering/settlement.
   Run, root TUI and ACP all share this turn. *)
let empty_model_ref : Message.model_ref =
  { id = ""; providerID = ""; variant = None }

(* lite: Code Mode script execution is not included; the execute
   tool definition and catalog stay byte-identical, dispatch fails
   with the lite message. *)
let () =
  Session_deep.repl_forget_hook := (fun _session_id -> ());
  Session_deep.repl_cancel_hook := (fun _session_id -> ());
  Sqlite_store.repl_release_hook := (fun _session_id -> ());
  Tool_loop.execute_hook :=
    Some
      (fun _context call ->
        Tool_loop.failed call "tool.execution"
          (Lite_stub.unavailable "the execute (Code Mode) tool"))

(* worktree_wiring lives with the run command below; the namespace
   tool handler reaches it through this hook, filled at module
   load before any command runs. *)
let worktree_wiring_hook :
    (context -> directory:string -> Worktree_wire.wiring * Worktree.project)
    option
    ref =
  ref None

(* Compaction wiring hooks (runner/llm.ts advanceToStep boundary +
   runStep auto/overflow), filled where compaction_executor is
   defined below. Boundary consumes a manual compaction control;
   auto returns Error when the step must fail; overflow reports
   whether recovery compacted and the step should retry. *)
let compaction_boundary_hook : (context -> string -> unit) option ref =
  ref None

let compaction_auto_hook :
    (context -> string -> (unit, Message.error) result) option ref =
  ref None

let compaction_overflow_hook : (context -> string -> bool) option ref =
  ref None

(* precompute before the step and again at idle (with the cache
   window); resume takes a ready idle summary before the prompt
   is promoted. *)
let compaction_precompute_hook :
    (context -> string -> (int64 * string option) option -> unit)
    option ref =
  ref None

let compaction_resume_hook : (context -> string -> bool) option ref =
  ref None

(* ---------- host-hook tools wiring (question/subagent/websearch/
   skill/wait/cancel/request_secret) ----------

   The leaves live in Tool_task/Tool_web/Tool_hooks; this is the
   location composition: form ask over the session deep form state
   (terminal prompt on a tty, external client reply while serving,
   non-interactive cancellation otherwise), subagent child sessions
   run on a thread with background-result notice delivery, the
   websearch service over the five provider plugins, skill
   resolution from the configured sources, wait/cancel over the
   codemode job registry + child sessions + inbox, and the
   env-secret store (sqlite env_secret table when wired) with
   shell injection and output scrubbing. *)

let flag_of ctx key =
  Server_seed.resolve_flags ~channel:app_channel ctx.config_entries
  |> List.assoc_opt key
  |> Option.map (fun (state : Server_seed.flag_state) -> state.enabled)
  |> Option.value ~default:false

(* experimental.subagent_depth from the last config document
   that sets it (same read as media_setting); the error wording
   has always told users to raise it, so honor it everywhere a
   depth check runs. *)
let subagent_depth_limit ctx =
  let experimental =
    List.fold_left
      (fun acc entry ->
        match entry with
        | Config_load.Document { info; _ } -> (
            match List.assoc_opt "experimental" info.Config.extra with
            | Some (Json.Object fields as value)
              when List.mem_assoc "subagent_depth" fields ->
                Some value
            | _ -> acc)
        | Config_load.Integration { info; _ } -> (
            match List.assoc_opt "experimental" info.Config.extra with
            | Some (Json.Object fields as value)
              when List.mem_assoc "subagent_depth" fields ->
                Some value
            | _ -> acc)
        | Config_load.Wellknown { info; _ } -> (
            match List.assoc_opt "experimental" info.Config.extra with
            | Some (Json.Object fields as value)
              when List.mem_assoc "subagent_depth" fields ->
                Some value
            | _ -> acc)
        | Config_load.Directory _ -> acc)
      None ctx.config_entries
  in
  Tool_task.Subagent.depth_limit_of_experimental experimental

(* True while serving: form asks wait for an external client reply
   instead of prompting/cancelling locally. *)
let form_client_attached = ref false

(* Lite: the ACP server is cut (acp.ml not compiled in). The
   hooks below stay as never-installed seams so retained call
   sites keep their shape; [acp] itself answers with the explicit
   lite error. *)
let acp_child_sink :
    (root_session_id:string -> unit -> unit -> unit) option ref =
  ref None

let acp_child_of _ctx (_session : Session.t) = None

let acp_child_status _ctx ~child_id:_ _status _error = ()

let acp_child_emit_hook :
    (root_session_id:string ->
     unit ->
     cwd:string ->
     (Turn.event -> unit) option)
    option
    ref =
  ref None

let acp_elicit_hook :
    (session_id:string ->
     title:string ->
     metadata:Json.t ->
     fields:Json.t list ->
     (string * Json.t) list option)
    option
    ref =
  ref None

(* Background consumer seams (acp/turn.ts handoff): a turn woken
   by a background-result notice while the ACP server serves
   streams to the client and asks through it, instead of the
   serve publisher / wait_reply registry. *)
let acp_wake_emit_hook :
    (session_id:string -> cwd:string -> (Turn.event -> unit) option) option ref
    =
  ref None

let acp_ask_hook :
    (Permission.request -> Permission.reply * string option) option ref =
  ref None

(* ACP goal changed -> session_info_update _meta opencode/goal *)
let acp_goal_hook :
    (session_id:string -> Goal.state option -> unit) option ref =
  ref None

(* ACP session.renamed -> session_info_update title (sessions.ts) *)
let acp_title_hook :
    (session_id:string -> title:string -> unit) option ref =
  ref None

(* session.renamed funnel (session.ts rename + title.ts): every
   title write publishes to ACP (session_info_update) and serve
   SSE (session.renamed) alike; producers register here. *)
let title_event_producer : unit option ref = ref None

let notify_title_changed ~session_id ~title =
  (match !acp_title_hook with
   | Some hook -> hook ~session_id ~title
   | None -> ());
  ignore (!title_event_producer, session_id, title)

(* ACP slash command execution (turn.ts submit -> session.command):
   execute_server_command is defined with the serve section below;
   filled at module load. Returns Error message on failure. *)
let acp_command_hook :
    (context ->
     directory:string ->
     session_id:string ->
     name:string ->
     text:string ->
     (bool, string) result)
    option
    ref =
  ref None

(* TUI typed server command (prompt/index.tsx session.command):
   execute_server_command is defined with the serve section
   below; filled at module load. [None] = not a server command
   (typed text is an ordinary prompt); [Some (Ok text)] = the
   prompt text the command admits, [Ok None] = admitted
   elsewhere (subagent command). *)
let tui_server_command_hook :
    (context ->
     directory:string ->
     mcp_registry:Lite_stub.Mcp_wiring.t ->
     session_id:string ->
     name:string ->
     args:string ->
     (string option, string) result option)
    option
    ref =
  ref None

(* run (noninteractive.ts): forms are never shown on a TTY; a
   question cancels with feedback, any other input request cancels
   and fails the run. Set for the duration of [run]. *)
let noninteractive_forms = ref false

let question_cancelled_feedback =
  "This non-interactive run cannot ask the user questions, so the question \
   was cancelled. Continue without an answer; make reasonable assumptions \
   and state them."

(* Form.Field (schema/src/form.ts) as the presenter carries it:
   constraints, when conditions and external fields included, so
   the TUI validates and hides exactly like form.tsx and the
   core re-validates the same shape on reply. *)
type form_field = Form_present.field

let form_field_json (field : form_field) =
  let opt_string name = function
    | Some value -> [ (name, Json.String value) ]
    | None -> []
  in
  let opt_int name = function
    | Some value -> [ (name, Json.Number (string_of_int value)) ]
    | None -> []
  in
  let opt_float name = function
    | Some value -> [ (name, Json.Number (Json.js_number_text value)) ]
    | None -> []
  in
  Json.Object
    ([ ("key", Json.String field.key); ("type", Json.String field.type_) ]
    @ opt_string "title" field.title
    @ opt_string "description" field.description
    @ (if field.required then [ ("required", Json.Bool true) ] else [])
    @ (if field.hidden then [ ("hidden", Json.Bool true) ] else [])
    @ (match field.when_ with
       | [] -> []
       | conditions ->
           [
             ( "when",
               Json.Array
                 (List.map
                    (fun (condition : Form_present.when_condition) ->
                      Json.Object
                        [
                          ("key", Json.String condition.when_key);
                          ("op", Json.String condition.when_op);
                          ("value", condition.when_value);
                        ])
                    conditions) );
           ])
    @ opt_string "format" field.format
    @ opt_int "minLength" field.min_length
    @ opt_int "maxLength" field.max_length
    @ opt_string "pattern" field.pattern
    @ opt_string "placeholder" field.placeholder
    @ opt_float "minimum" field.minimum
    @ opt_float "maximum" field.maximum
    @ opt_int "minItems" field.min_items
    @ opt_int "maxItems" field.max_items
    @ (match field.default with
       | Some default -> [ ("default", default) ]
       | None -> [])
    @ (if field.custom then [ ("custom", Json.Bool true) ] else [])
    @ opt_string "url" field.url
    @
    if not field.has_options then []
    else
      [
        ( "options",
          Json.Array
            (List.map
               (fun (value, label, description) ->
                 Json.Object
                   ([
                      ("value", Json.String value);
                      ("label", Json.String label);
                    ]
                   @ opt_string "description" description))
               field.options) );
      ])

type form_outcome =
  | Form_answered of (string * Json.t) list
  | Form_cancelled of string option

let read_terminal_line () =
  try
    match input_line stdin with
    | line -> Some line
    | exception End_of_file -> None
  with _ -> None

(* Terminal form UI: numbered options, free text when custom,
   comma-separated numbers for multiselect, EOF cancels. *)
let terminal_form ~title fields =
  Printf.printf "%s\n%!" title;
  (* inactive when-fields are neither asked nor answered;
     external fields print their URL and wait for an enter
     acknowledgement; answers validate against the field
     constraints and re-ask on error (auth/form.ts) *)
  let rec go acc = function
    | [] -> Form_answered (List.rev acc)
    | (field : form_field) :: rest ->
        let view =
          {
            (Form_present.create_view ~title ~fields) with
            Form_present.answers = List.rev acc;
          }
        in
        if
          not
            (List.exists
               (fun (active : form_field) -> active.key = field.key)
               (Form_present.active_fields view))
        then go acc rest
        else if field.type_ = "external" then begin
          (match field.title with
           | Some title -> Printf.printf "%s\n%!" title
           | None -> ());
          (match field.description with
           | Some description -> Printf.printf "%s\n%!" description
           | None -> ());
          Printf.printf "%s\n%!"
            (Option.value field.url ~default:"");
          Printf.printf
            "Complete the external action, then press enter to confirm.\n> %!";
          match read_terminal_line () with
          | None -> Form_cancelled None
          | Some _ -> go ((field.key, Json.Bool true) :: acc) rest
        end
        else
          let rec ask () =
            (match field.title with
             | Some title -> Printf.printf "%s\n%!" title
             | None -> ());
            (match field.description with
             | Some description -> Printf.printf "%s\n%!" description
             | None -> ());
            if field.type_ = "boolean" then
              Printf.printf "  1. Yes\n  2. No\n%!"
            else
              List.iteri
                (fun index (_, label, description) ->
                  Printf.printf "  %d. %s%s\n%!" (index + 1) label
                    (match description with
                     | Some description -> " - " ^ description
                     | None -> ""))
                field.options;
            if field.custom && field.options <> [] then
              Printf.printf "  Type your own answer\n%!";
            Printf.printf "> %!";
            match read_terminal_line () with
            | None -> Form_cancelled None
            | Some line ->
                let line = String.trim line in
                let pick text =
                  match int_of_string_opt text with
                  | Some number
                    when number >= 1
                         && number <= List.length field.options ->
                      let value, _, _ =
                        List.nth field.options (number - 1)
                      in
                      Some value
                  | _ -> None
                in
                let answer =
                  if field.type_ = "multiselect" then
                    let values =
                      if line = "" then []
                      else
                        String.split_on_char ',' line
                        |> List.filter_map (fun part ->
                               let part = String.trim part in
                               match pick part with
                               | Some value -> Some value
                               | None ->
                                   if part = "" then None else Some part)
                    in
                    Json.Array
                      (List.map (fun value -> Json.String value) values)
                  else if field.type_ = "boolean" then
                    match String.lowercase_ascii line with
                    | "1" | "y" | "yes" | "true" -> Json.Bool true
                    | "2" | "n" | "no" | "false" -> Json.Bool false
                    | "" -> (
                        match field.default with
                        | Some default -> default
                        | None -> Json.Bool false)
                    | _ -> Json.String line
                  else if
                    field.type_ = "number" || field.type_ = "integer"
                  then
                    if line = "" then
                      Option.value field.default ~default:(Json.String "")
                    else
                      match float_of_string_opt line with
                      | Some number when Float.is_finite number ->
                          Json.Number (Json.js_number_text number)
                      | _ -> Json.String line
                  else
                    match pick line with
                    | Some value -> Json.String value
                    | None ->
                        if line = "" then
                          Option.value field.default
                            ~default:(Json.String "")
                        else Json.String line
                in
                let candidate =
                  {
                    view with
                    Form_present.answers =
                      (field.key, answer) :: view.answers;
                  }
                in
                (match Form_present.validate_field candidate field with
                 | Some error ->
                     Printf.printf "%s\n%!" error;
                     ask ()
                 | None -> go ((field.key, answer) :: acc) rest)
          in
          ask ()
  in
  go [] fields

(* Form.ask: register the form in the deep state (clients list /
   reply / cancel it through the server routes), then settle by
   surface. [timeout_ms] bounds the external wait (websearch
   provider selection: 1 minute). *)
let form_ask_deep deep ~session_id ~title ~metadata ~fields ?form_id
    ?timeout_ms ?cancel_message () =
  let entry =
    Session_deep.form_create deep ~id:form_id ~session_id ~title
      ~metadata:(Some metadata)
      ~fields:(List.map form_field_json fields)
  in
  match entry with
  | Error _ -> Form_cancelled cancel_message
  | Ok entry ->
      let settle outcome =
        (match outcome with
        | Form_answered answer ->
            ignore
              (Session_deep.form_reply deep ~id:entry.form_id ~answer)
        | Form_cancelled message ->
            ignore
              (Session_deep.form_cancel deep ~id:entry.form_id ~message));
        outcome
      in
      if !noninteractive_forms then
        settle
          (Form_cancelled
             (match Json.find "kind" metadata with
              | Some (Json.String "question") ->
                  Some question_cancelled_feedback
              | _ -> cancel_message))
      else
      match !acp_elicit_hook with
      | Some elicit -> (
          match
            elicit ~session_id ~title ~metadata
              ~fields:(List.map form_field_json fields)
          with
          | Some answer -> settle (Form_answered answer)
          | None ->
              settle
                (Form_cancelled
                   (match Json.find "kind" metadata with
                   | Some (Json.String "question") ->
                       Some Form_elicitation.unshown_question_message
                   | _ -> cancel_message)))
      | None -> (
          (* Attached TUI presenter (FormPrompt): the form renders
             as a dialog over the session. Without it the cooked
             terminal prompt below deadlocks against notty raw
             input, which is how websearch provider selection and
             question forms hung with no dialog shown. *)
          match
            Form_present.present ~session_id:(Some session_id) ~title
              ~message:
                (match Json.find "message" metadata with
                 | Some (Json.String message) -> Some message
                 | _ -> None)
              ~fields ~timeout_ms
          with
          | Some (Form_present.Answered answer) ->
              settle (Form_answered answer)
          | Some Form_present.Cancelled ->
              (* form.tsx esc: cancel without message -> dismissal
                 interrupts (question.ts CancelledError), not the
                 non-interactive feedback *) 
              settle (Form_cancelled None)
          | None ->
      if !form_client_attached then
        let deadline =
          Option.map
            (fun ms -> Unix.gettimeofday () +. (float_of_int ms /. 1000.))
            timeout_ms
        in
        let rec poll () =
          match Session_deep.form_get deep entry.form_id with
          | Some current -> (
              match Json.find "status" current.state with
              | Some (Json.String "answered") -> (
                  match Json.find "answer" current.state with
                  | Some (Json.Object answer) -> Form_answered answer
                  | _ -> Form_answered [])
              | Some (Json.String "cancelled") ->
                  Form_cancelled
                    (match Json.find "message" current.state with
                    | Some (Json.String message) -> Some message
                    | _ -> cancel_message)
              | _ ->
                  if
                    match deadline with
                    | Some deadline -> Unix.gettimeofday () >= deadline
                    | None -> false
                  then settle (Form_cancelled cancel_message)
                  else (
                    Thread.delay 0.05;
                    poll ()))
          | None -> Form_cancelled cancel_message
        in
        poll ()
      else if Unix.isatty Unix.stdin && Unix.isatty Unix.stdout then
        settle (terminal_form ~title fields)
      else settle (Form_cancelled cancel_message))

let form_ask ctx = form_ask_deep ctx.deep

(* MCP elicitation (index.ts): the form registers in the deep
   state and presents on the attached surface like any Form.ask
   -- the TUI FormPrompt (external URL fields included), the
   terminal prompt, or a server client poll. Without this the
   elicitation only registered and polled, so a TUI user never
   saw the URL/form request and the tool call hung. *)
let question_ask_of ctx =
  fun (request : Tool_task.Question.form_request) ->
    let fields =
      List.map
        (fun (field : Tool_task.Question.field) ->
          (* question.ts toField: not required, may submit unanswered *)
          Form_present.make_field ~key:field.key ~title:field.title
            ~description:field.description ~custom:field.custom
            ~has_options:true ~options:
              (List.map
                 (fun (value, label, description) ->
                   (value, label, Some description))
                 field.options)
            field.type_)
        request.fields
    in
    match
      form_ask ctx ~session_id:request.session_id ~title:request.title
        ~metadata:request.metadata ~fields
        ~cancel_message:question_cancelled_feedback ()
    with
    | Form_cancelled message -> Tool_task.Question.Cancelled message
    | Form_answered answer ->
        Tool_task.Question.Answered
          (List.map
             (fun (key, value) ->
               ( key,
                 match value with
                 | Json.Array values ->
                     Tool_task.Question.Multiple
                       (List.filter_map Json.as_string values)
                 | Json.String value -> Tool_task.Question.Single value
                 | other ->
                     Tool_task.Question.Single (Json.to_string other) ))
             answer)

(* ---------- subagent child sessions ---------- *)

(* Running/finished subagent children started by the subagent tool
   in this process: child id -> (parent id, agent, description,
   started ms, state). State: running | completed | error |
   cancelled, with the report body once settled. *)
type subagent_job = {
  parent_id : string;
  agent : string;
  description : string;
  started_ms : int;
  (* Durable background row key (job.notification_id), assigned
     at creation (subagent-job.ts jobs.start background:true);
     the report notice is admitted under this id. *)
  notification_id : string;
  mutable status : string;
  mutable completed_ms : int option;
  mutable body : string option;
  mutable claimed : bool;
  (* The durable row was completed (notice admitted) or
     quiet-cancelled away; a late settle must not resurrect
     it. *)
  mutable row_done : bool;
}

let subagent_jobs : (string, subagent_job) Hashtbl.t = Hashtbl.create 16
let subagent_jobs_mutex = Mutex.create ()

let with_subagent_jobs f =
  Mutex.lock subagent_jobs_mutex;
  let result = try f () with exn -> Mutex.unlock subagent_jobs_mutex; raise exn in
  Mutex.unlock subagent_jobs_mutex;
  result

(* schema/job.ts Subagent + job.ts Event.Updated: title is the
   description (tool/plugin/subagent.ts). The host installs the
   SSE publisher where serve_event_producer is defined. *)
let subagent_job_json child_id job =
  Json.Object
    [
      ("kind", Json.String "subagent");
      ("id", Json.String child_id);
      ("sessionID", Json.String job.parent_id);
      ("status", Json.String job.status);
      ("title", Json.String job.description);
      ( "time",
        Json.Object
          ([
             ("started", Json.Number (string_of_int job.started_ms));
           ]
          @
          match job.completed_ms with
          | Some at -> [ ("completed", Json.Number (string_of_int at)) ]
          | None -> []) );
      ("childSessionID", Json.String child_id);
      ("agent", Json.String job.agent);
      ("description", Json.String job.description);
    ]

let subagent_updated_hook : (Json.t -> unit) option ref = ref None

let notify_subagent_updated child_id job =
  Option.iter
    (fun hook -> try hook (subagent_job_json child_id job) with _ -> ())
    !subagent_updated_hook

(* job.ts persistBackground for a subagent job: upsert its
   durable row (running at creation, terminal at settle /
   caller-cancel) unless the row was already completed. *)
let persist_subagent_job child_id job =
  if not job.row_done then
    Job_recovery.persist_subagent_row
      ~notification_id:job.notification_id
      ~parent_session_id:job.parent_id ~child_session_id:child_id
      ~agent:job.agent ~description:job.description
      ~status:
        (match job.status with
         | "completed" -> Job_recovery.Completed
         | "error" -> Job_recovery.Error_status
         | "cancelled" -> Job_recovery.Cancelled
         | _ -> Job_recovery.Running)
      ~output:(if job.status = "completed" then job.body else None)
      ~error:(if job.status = "error" then job.body else None)
      ~started_ms:job.started_ms

(* completeBackground / quiet cancel: delete the row and keep
   a late settle from resurrecting it. *)
let complete_subagent_row job =
  job.row_done <- true;
  Job_recovery.delete_row job.notification_id

(* subagent-completion.ts text(): last assistant message only,
   text parts joined with a blank line, empty parts dropped *)
let last_assistant_text (session : Session.t) =
  Session.history session
  |> List.rev
  |> List.find_map (function
       | Message.Assistant message ->
           let texts =
             List.filter_map
               (function
                 | Message.Text { text; _ } when text <> "" -> Some text
                 | _ -> None)
               message.content
           in
           Some
             (match texts with
             | [] -> "Subagent completed without a text response."
             | _ -> String.concat "\n\n" texts)
       | _ -> None)

(* Wake an idle session after a background notice lands in its
   inbox (filled where wake_session is defined). *)
let notice_wake_hook : (context -> string -> unit) option ref = ref None


let wake_for_notice ctx session_id =
  (* synthetic.ts: admit + unconditional wake; an active drain
     coalesces into pendingWake and a successor drain runs after
     settle, so a notice landing in the final step is not lost. *)
  Option.iter (fun wake -> wake ctx session_id) !notice_wake_hook

(* background-result notice for a settled subagent
   (subagent-completion.ts deliver): admitted into the parent
   inbox (synthetic, steer) unless claimed. *)
let deliver_subagent_notice ctx job child_id =
  if job.row_done then ()
  else
  let state =
    match job.status with
    | "error" -> "error"
    | "cancelled" -> "cancelled"
    | _ -> "completed"
  in
  let body =
    Option.value job.body
      ~default:
        (match state with
        | "error" -> "Subagent failed"
        | "cancelled" -> "Subagent cancelled"
        | _ -> "Subagent completed without a text response.")
  in
  let text =
    Printf.sprintf
      "<background-result kind=\"subagent\" sessionID=\"%s\" state=\"%s\" description=\"%s\">\n%s\n</background-result>"
      child_id state job.description body
  in
  ignore
    (Session_deep.admit ctx.deep ~session_id:job.parent_id
       ~id:job.notification_id ~kind:"synthetic"
       ~payload:
         (Json.Object
            [
              ("text", Json.String text);
              ("description", Json.String job.description);
              ( "metadata",
                Json.Object
                  [
                    ("source", Json.String "subagent");
                    ("childID", Json.String child_id);
                    ("agent", Json.String job.agent);
                    ("state", Json.String state);
                  ] );
            ])
       ~delivery:"steer" ~admitted_after:0);
  (* Notice admitted: the durable row is complete
     (subagent-completion.ts completeBackground). *)
  complete_subagent_row job;
  wake_for_notice ctx job.parent_id

(* permission.assert for the subagent tool (tool/plugin/subagent.ts):
   action "subagent", resources [agent.id], save [agent.id]. Ask
   goes to the surface permission footer (TUI popup / serve pending
   / noninteractive reply), Always persists via on_save; only deny
   and reject settle as "Subagent denied: <id>" in the leaf. *)
let authorize_subagent ~policy ?(managed = []) ?managed_fn ~session_id ?scope
    ?tool_input
    ?(ask =
      fun request -> Permission.noninteractive_reply ~auto:false request)
    ?(saved = ref []) ?(on_save = fun _ _ -> ())
    (request : Tool_task.permission_request) =
  let permission_request =
    Permission.make_request ~session_id ~action:request.action
      ~resources:request.resources ?save:request.save ?scope
      ~tool_name:"subagent" ?tool_input ()
  in
  match Permission.decide ~managed:(match managed_fn with Some fn -> fn () | None -> managed) ~policy ~saved:!saved permission_request with
  | Permission.Allowed -> true
  | Permission.Denied blocked -> raise (Tool_loop.Blocked_call blocked)
  | Permission.Asking permission_request -> (
      match ask permission_request with
      | Permission.Once, _ -> true
      | Permission.Always, _ ->
          (match permission_request.save with
           | Some resources ->
               List.iter
                 (fun resource ->
                   if not (List.mem (permission_request.action, resource) !saved)
                   then begin
                     saved := !saved @ [ (permission_request.action, resource) ];
                     on_save permission_request.action resource
                   end)
                 resources
           | None -> ());
          true
      | Permission.Reject, Some feedback ->
          raise (Tool_loop.Corrected_call feedback)
      | Permission.Reject, None -> raise Tool_loop.Declined_call)

let subagent_handler_of ctx ~session ~agent ~emit ~run_child ?ask ?saved
    ?on_save () =
  fun (input, progress) ->
    let json = Tool_loop.json_of_message input in
    match Tool_task.Subagent.validate json with
    | Error issues ->
        Error
          (Tool_loop.host_failure
             (Tool_loop.invalid_arguments "subagent" issues input))
    | Ok tool_input ->
        let policy = policy_of agent session in
        let authorize =
          authorize_subagent ~policy
            ~managed_fn:(fun () ->
          Managed_policy.statements_of_entries ctx.config_entries)
            ~session_id:session.Session.id
            ~scope:(project_id_of (session_directory session))
            ~tool_input:input ?ask ?saved ?on_save
        in
        let wait =
          flag_of ctx "full_codemode" && flag_of ctx "codemode_wait"
          && not (flag_of ctx "subagent_join")
        in
        let join = flag_of ctx "subagent_join" in
        let is_running child_id =
          with_subagent_jobs (fun () ->
              match Hashtbl.find_opt subagent_jobs child_id with
              | Some job -> job.status = "running"
              | None -> false)
        in
        let start_job (recovery : Tool_task.Subagent.recovery) =
          (* Follow-up to a running child: the prompt is already
             appended to the child and its active drain reloads
             history each step (and re-runs on a trailing prompt
             below). Starting a second job/thread would coalesce
             to an instant Ok and misreport completion with the
             previous answer. *)
          let already_running =
            with_subagent_jobs (fun () ->
                match
                  Hashtbl.find_opt subagent_jobs
                    recovery.child_session_id
                with
                | Some job -> job.status = "running"
                | None -> false)
          in
          if already_running then ()
          else
          let job =
            {
              parent_id = recovery.parent_session_id;
              agent = recovery.agent;
              description = recovery.description;
              started_ms = int_of_float (Unix.gettimeofday () *. 1000.);
              notification_id = "msg_" ^ Message.Identifier.ascending ();
              status = "running";
              completed_ms = None;
              body = None;
              claimed = false;
              row_done = false;
            }
          in
          with_subagent_jobs (fun () ->
              Hashtbl.replace subagent_jobs recovery.child_session_id job);
          (* Background work is durable before its run forks
             (subagent-job.ts jobs.start background:true). *)
          Option.iter
            (fun wired -> Job_recovery.attach (Some (Store_wiring.db wired)))
            ctx.wired;
          persist_subagent_job recovery.child_session_id job;
          notify_subagent_updated recovery.child_session_id job;
          acp_child_status ctx ~child_id:recovery.child_session_id
            "created" None;
          acp_child_status ctx ~child_id:recovery.child_session_id
            "running" None;
          let _thread =
            Thread.create
              (fun () ->
                let rec run_until_settled () =
                  match
                    Session_store.get ctx.store recovery.child_session_id
                  with
                  | None -> Error "Subagent session not found"
                  | Some child -> (
                      match run_child child with
                      | Error _ as error -> error
                      | Ok () ->
                          (* A follow-up admitted after the final
                             step leaves a trailing user/synthetic
                             prompt: run another round instead of
                             reporting completion without it. *)
                          let trailing =
                            match List.rev (Session.history child) with
                            | (Message.User _ | Message.Synthetic _)
                              :: _ ->
                                true
                            | _ -> false
                          in
                          let cancelled =
                            with_subagent_jobs (fun () ->
                                job.status = "cancelled")
                          in
                          if trailing && not cancelled then
                            run_until_settled ()
                          else Ok ())
                in
                let outcome = run_until_settled () in
                let deliver =
                  with_subagent_jobs (fun () ->
                      if job.status = "cancelled" then false
                      else (
                        job.status <-
                          (match outcome with
                          | Ok () -> "completed"
                          | Error _ -> "error");
                        job.completed_ms <-
                          Some (int_of_float (Unix.gettimeofday () *. 1000.));
                        job.body <-
                          (match outcome with
                          | Error message -> Some message
                          | Ok () -> (
                              match
                                Session_store.get ctx.store
                                  recovery.child_session_id
                              with
                              | Some child -> last_assistant_text child
                              | None -> None));
                        not job.claimed))
                in
                (* Settle re-upserts the terminal row (a cancelled
                   job syncs its cancelled status unless its row
                   was already completed by the cancel path). *)
                persist_subagent_job recovery.child_session_id job;
                if job.status <> "cancelled" then
                  notify_subagent_updated recovery.child_session_id job;
                acp_child_status ctx
                  ~child_id:recovery.child_session_id
                  (match outcome with
                   | Ok () -> "completed"
                   | Error _ -> "failed")
                  (match outcome with
                   | Ok () -> None
                   | Error message -> Some ("unknown", message));
                (match
                   Session_store.get ctx.store recovery.child_session_id
                 with
                | Some child -> persist_session ctx child
                | None -> ());
                if deliver then
                  deliver_subagent_notice ctx job recovery.child_session_id)
              ()
          in
          ()
        in
        (match
           Tool_task.Subagent.execute_typed ~store:ctx.store
             ~agents:ctx.agents ~authorize
             ~parent_session_id:session.Session.id
             ~depth_limit:(subagent_depth_limit ctx) ~wait ~join
             ~resolve_model:(fun input ->
               Result.map Tool_task.Subagent.model_ref_of_agent
                 (Models_catalog.resolve_ref ctx.catalog input))
             ~is_running
             ~on_progress:(fun child_id ->
               progress
                 [
                   ("sessionID", Message.String child_id);
                   ("status", Message.String "running");
                 ])
             ~start_job tool_input
         with
        | Error failure ->
            Error
              (Tool_loop.host_failure ~type_:failure.type_ failure.message)
        | Ok result ->
            ignore emit;
            (match
               Session_store.get ctx.store result.output.session_id
             with
            | Some child -> persist_session ctx child
            | None -> ());
            Ok
              ( result.content,
                Some
                  (Message.Object
                     [
                       ("sessionID", Message.String result.output.session_id);
                       ("status", Message.String result.output.status);
                       ("output", Message.String result.output.output);
                     ]),
                Some
                  [
                    ("sessionID", Message.String result.output.session_id);
                    ("status", Message.String result.output.status);
                  ] ))

(* ---------- websearch ---------- *)

let websearch_transport ~url ~accept ~headers ~body =
  let headers =
    ("Accept", accept) :: ("Content-Type", "application/json") :: headers
  in
  let body_text = Json.to_string body in
  let curl_argv config =
    [
      "curl"; "-sS"; "-i"; "--max-time"; "25"; "-K"; config; "-X"; "POST";
      "--data-binary"; "@-"; url;
    ]
  in
  match
    Http_engine.request ~method_:"POST" ~url ~headers
      ~body:(Some body_text) ~redirects:0 ~curl_argv
      ~deadline:(Unix.gettimeofday () +. 25.0)
      ()
  with
  | Error message ->
      raise (Unix.Unix_error (Unix.ENOENT, "create_process", message))
  | Ok collected ->
      let output = collected.raw in
      let errors = collected.stderr in
      let status = collected.status in
  match status with
  | Unix.WEXITED 0 ->
      (* Skip intermediate header blocks (proxy CONNECT). *)
      let rec split_headers text =
        match String.index_opt text '\n' with
        | None -> (0, [], text)
        | Some _ -> (
            let separator =
              let rec find i =
                if i + 3 >= String.length text then None
                else if String.sub text i 4 = "\r\n\r\n" then Some (i, 4)
                else if String.sub text i 2 = "\n\n" then Some (i, 2)
                else find (i + 1)
              in
              find 0
            in
            match separator with
            | None -> (0, [], text)
            | Some (index, width) ->
                let block = String.sub text 0 index in
                let rest =
                  String.sub text (index + width)
                    (String.length text - index - width)
                in
                let lines =
                  String.split_on_char '\n' block
                  |> List.map String.trim
                  |> List.filter (fun line -> line <> "")
                in
                (match lines with
                | status_line :: header_lines ->
                    let code =
                      match String.split_on_char ' ' status_line with
                      | _ :: code :: _ ->
                          Option.value (int_of_string_opt code) ~default:0
                      | _ -> 0
                    in
                    if code >= 100 && code < 200 then split_headers rest
                    else
                      let headers =
                        List.filter_map
                          (fun line ->
                            match String.index_opt line ':' with
                            | Some colon ->
                                Some
                                  ( String.trim
                                      (String.sub line 0 colon),
                                    String.trim
                                      (String.sub line (colon + 1)
                                         (String.length line - colon - 1)) )
                            | None -> None)
                          header_lines
                      in
                      (code, headers, rest)
                | [] -> (0, [], rest)))
      in
      Ok (split_headers output)
  | Unix.WEXITED code ->
      Error
        (Printf.sprintf "Web search request failed (curl exit %d)%s" code
           (if String.trim errors = "" then ""
            else ": " ^ String.trim errors))
  | _ -> Error "Web search request failed"

(* Generic method/body transport over Http_engine (Console
   artifact calls): headers on stdin/config pipe, body on stdin,
   status + body out. *)
let http_method_transport ~method_ ~url ~headers ~body =
  let body_text = Option.value body ~default:"" in
  let curl_argv config =
    [
      "curl"; "-sS"; "-i"; "--max-time"; "25"; "-K"; config; "-X"; method_;
      "--data-binary"; "@-"; url;
    ]
  in
  match
    Http_engine.request ~method_ ~url ~headers ~body:(Some body_text)
      ~redirects:0 ~curl_argv
      ~deadline:(Unix.gettimeofday () +. 25.0)
      ()
  with
  | Error message -> Error message
  | Ok collected ->
      let output = collected.raw in
      let status = collected.status in
      (match status with
      | Unix.WEXITED 0 ->
          let rec split text =
            let separator =
              let rec find i =
                if i + 3 >= String.length text then None
                else if String.sub text i 4 = "\r\n\r\n" then Some (i, 4)
                else if String.sub text i 2 = "\n\n" then Some (i, 2)
                else find (i + 1)
              in
              find 0
            in
            match separator with
            | None -> (0, text)
            | Some (index, width) ->
                let block = String.sub text 0 index in
                let rest =
                  String.sub text (index + width)
                    (String.length text - index - width)
                in
                let code =
                  match String.split_on_char ' ' block with
                  | _ :: code :: _ ->
                      Option.value (int_of_string_opt (String.trim code))
                        ~default:0
                  | _ -> 0
                in
                if code >= 100 && code < 200 then split rest
                else (code, rest)
          in
          Ok (split output)
      | Unix.WEXITED code ->
          Error (Printf.sprintf "Console request failed (curl exit %d)" code)
      | _ -> Error "Console request failed")

let websearch_service ctx =
  let configured =
    match List.assoc_opt "websearch" ctx.config.Config.extra with
    | Some value -> Tool_hooks.Websearch.selection_of_config value
    | None -> None
  in
  let db = Option.map Store_wiring.db ctx.wired in
  let kv_get () =
    match db with
    | Some db -> Kv.get db Tool_hooks.Websearch.provider_key
    | None -> None
  in
  let kv_set value =
    match db with
    | Some db -> Kv.set db Tool_hooks.Websearch.provider_key value
    | None -> ()
  in
  let kv_remove () =
    match db with
    | Some db -> Kv.remove db Tool_hooks.Websearch.provider_key
    | None -> ()
  in
  (* Integration connection resolution: the active credential
     (key/OAuth/external), else the provider's env key method. *)
  let credential (provider : Tool_hooks.Websearch.provider) =
    match Credential.active_entry ctx.credentials provider.id with
    | Some entry -> Some entry.Credential.value
    | None ->
        Option.map
          (fun key -> Credential.Key { key; metadata = None })
          (Sys.getenv_opt provider.env)
  in
  (* Hosted OpenCode Web Search is offered only while the Console
     config selects it and a Console connection is active
     (plugin/provider/opencode.ts); the merged config selection and
     an active non-external opencode credential are that signal
     here. *)
  let hosted =
    configured = Some (Tool_hooks.Websearch.Provider "opencode")
    &&
    match Credential.active_entry ctx.credentials "opencode" with
    | Some { Credential.value = Credential.External _; _ } -> false
    | Some _ -> true
    | None -> Sys.getenv_opt "OPENCODE_API_KEY" <> None
  in
  (* Claude Agent web search is offered only while its
     integration is connected (claude-agent/websearch.ts); the
     selection reload on credential switch is the service cache
     below, rebuilt per context. *)
  let claude_connected =
    Credential.active_entry ctx.credentials Claude_agent.provider_id <> None
  in
  let providers =
    let all =
      Tool_hooks.Websearch.providers
      @ (if hosted then [ Tool_hooks.Websearch.hosted_provider ] else [])
      @ (if claude_connected then [ Tool_hooks.Websearch.claude_provider ]
         else [])
    in
    (* config/plugin/policy.ts: websearch.use / integration.use deny
       removes the provider (every builtin shares its integration). *)
    let statements = Managed_policy.statements_of_entries ctx.config_entries in
    List.filter
      (fun (provider : Tool_hooks.Websearch.provider) ->
        not (Managed_policy.denied statements "websearch.use" provider.id)
        && not
             (Managed_policy.integration_denied statements ctx.credentials
                provider.id))
      all
  in
  Tool_hooks.Websearch.make_service ~configured ~kv_get ~kv_set ~kv_remove
    ~providers
    ~execute:(fun provider ~query ->
      if provider.id = Claude_agent.provider_id then
        (* Searches go through the same connection as chats, on
           the account folder chats used last when it is still in
           the configured pool. *)
        let snapshot =
          List.find_opt
            (fun (snap : Models_catalog.snapshot) ->
              snap.provider.id = Claude_agent.provider_id)
            ctx.catalog
        in
        let settings =
          Option.bind snapshot (fun snap -> snap.provider.settings)
        in
        let connection =
          match snapshot with
          | Some snapshot ->
              Claude_agent_proc.connection_env Sys.getenv_opt
                ~settings:snapshot.provider.settings
                ~headers:snapshot.provider.headers
                ~body:snapshot.provider.body
          | None -> []
        in
        let storage = Claude_agent.default_storage () in
        let last =
          match storage.get Claude_agent.accounts_last_key with
          | Some (Json.String dir) -> Some dir
          | _ -> None
        in
        let dirs =
          Claude_agent_proc.config_dirs Sys.getenv_opt
            (Option.bind settings (Json.find "configDir"))
        in
        let connection =
          match last with
          | Some dir when List.mem dir dirs ->
              ("CLAUDE_CONFIG_DIR", dir)
              :: List.remove_assoc "CLAUDE_CONFIG_DIR" connection
          | _ -> connection
        in
        (try
           Ok
             (List.map
                (fun (hit : Claude_agent.search_result) ->
                  {
                    Tool_web.Websearch.url = hit.url;
                    title = Some hit.title;
                    content = hit.content;
                    published = None;
                  })
                (Claude_agent.web_search ~getenv:Sys.getenv_opt ~connection
                   ~query))
         with Claude_agent.Failure failure ->
           Error
             (Tool_hooks.Websearch.execute_error
                ?status:failure.status failure.message))
      else
        Tool_hooks.Websearch.execute_provider_credential websearch_transport
          ~user_agent:
            (Printf.sprintf "opencode/%s/%s/cli" app_channel version)
          ~credential:(credential provider) provider ~query)
    ()

let websearch_services : (context * Tool_hooks.Websearch.service) list ref =
  ref []

let websearch_service_of ctx =
  match
    List.find_map
      (fun (cached, service) -> if cached == ctx then Some service else None)
      !websearch_services
  with
  | Some service -> service
  | None ->
      let service = websearch_service ctx in
      websearch_services := (ctx, service) :: !websearch_services;
      service

let websearch_available ctx =
  Tool_hooks.Websearch.available (websearch_service_of ctx)

(* Provider selection consent (websearch.ts plugin): allow via the
   listed providers / choose another / disable. Serialized on one
   lock; inside it the stored selection is re-checked, so a call
   that waited behind another consent neither asks again nor
   persists "random" over the choice just made. The whole flow,
   lock wait included, caps at 1 minute. *)
let websearch_consent_lock = Mutex.create ()

let websearch_select_provider ctx ~session_id =
  let deadline = Unix.gettimeofday () +. 60. in
  let remaining_ms () =
    max 0 (int_of_float ((deadline -. Unix.gettimeofday ()) *. 1000.))
  in
  let rec acquire () =
    if Mutex.try_lock websearch_consent_lock then true
    else if Unix.gettimeofday () >= deadline then false
    else (
      Thread.delay 0.01;
      acquire ())
  in
  if not (acquire ()) then Ok Tool_web.Websearch.Cancelled
  else
    Fun.protect
      ~finally:(fun () -> Mutex.unlock websearch_consent_lock)
      (fun () ->
        let service = websearch_service_of ctx in
        match Tool_hooks.Websearch.default_provider service with
        | Ok (Some _) -> Ok Tool_web.Websearch.Already_selected
        | Error _ -> Ok Tool_web.Websearch.Already_selected
        | Ok None -> (
            let providers =
              Tool_hooks.Websearch.sort_providers service.providers
            in
            match providers with
            | [] -> Error "Unable to search the web"
            | _first :: _ -> (
                let fields =
                  [
                    Form_present.make_field ~key:"choice"
                      ~description:
                        "Allow OpenCode to search the web for up-to-date \
                         information?"
                      ~required:true
                      ~options:
                        [
                          ( "allow",
                            "Allow search via "
                            ^ String.concat ", "
                                (List.map
                                   (fun (p : Tool_hooks.Websearch.provider) ->
                                     p.name)
                                   providers),
                            None );
                          ("choose", "Choose another provider", None);
                          ("disable", "Disable web search", None);
                        ]
                      "string";
                  ]
                in
                match
                  form_ask ctx ~session_id ~title:"Web Search"
                    ~metadata:
                      (Json.Object
                         [ ("kind", Json.String "websearch.provider") ])
                    ~fields ~timeout_ms:(remaining_ms ()) ()
                with
                | Form_cancelled _ -> Ok Tool_web.Websearch.Cancelled
                | Form_answered answer -> (
                    match List.assoc_opt "choice" answer with
                    | Some (Json.String "disable") ->
                        Ok Tool_web.Websearch.Disable
                    | Some (Json.String "choose") -> (
                        let fields =
                          [
                            Form_present.make_field ~key:"provider"
                              ~description:
                                "Choose a provider for web search."
                              ~required:true
                              ~options:
                                (List.map
                                   (fun (p : Tool_hooks.Websearch.provider) ->
                                     (p.id, p.name, None))
                                   providers)
                              "string";
                          ]
                        in
                        match
                          form_ask ctx ~session_id
                            ~title:"Choose a web search provider"
                            ~metadata:
                              (Json.Object
                                 [ ("kind", Json.String "websearch.provider") ])
                            ~fields ~timeout_ms:(remaining_ms ()) ()
                        with
                        | Form_cancelled _ -> Ok Tool_web.Websearch.Cancelled
                        | Form_answered answer -> (
                            match List.assoc_opt "provider" answer with
                            | Some (Json.String id)
                              when List.exists
                                     (fun (p : Tool_hooks.Websearch.provider) ->
                                       p.id = id)
                                     providers ->
                                Ok (Tool_web.Websearch.Provider id)
                            | _ -> Error "Unable to search the web"))
                    | _ -> Ok Tool_web.Websearch.Random))))

let websearch_handler_of ctx ~session ~agent =
  fun (input, progress) ->
    let query =
      match input with
      | Message.Object fields -> (
          match List.assoc_opt "query" fields with
          | Some (Message.String query) -> query
          | _ -> "")
      | _ -> ""
    in
    let policy = policy_of agent session in
    let authorize (request : Tool_web.permission_request) =
      if
        (Permission.evaluate policy request.action (List.hd request.resources))
          .effect
        = Permission.Deny
      then Error ("Permission denied: " ^ request.action)
      else Ok ()
    in
    let service = websearch_service_of ctx in
    let search ?provider_id ~query () =
      Tool_hooks.Websearch.query service ?provider_id
        ~session_id:session.Session.id
        ~on_provider:(fun provider_id ->
          progress [ ("provider", Message.String provider_id) ])
        ~query ()
    in
    let select_provider () =
      websearch_select_provider ctx ~session_id:session.Session.id
    in
    let persist_selection selection =
      Tool_hooks.Websearch.select service
        (match selection with
        | Tool_web.Websearch.Random -> Tool_hooks.Websearch.Random
        | Tool_web.Websearch.Provider id ->
            Tool_hooks.Websearch.Provider id
        | Tool_web.Websearch.Disable -> Tool_hooks.Websearch.Disabled
        | Tool_web.Websearch.Cancelled | Tool_web.Websearch.Already_selected ->
            Tool_hooks.Websearch.Random)
    in
    match
      Tool_web.Websearch.execute_full ~authorize ~search ~select_provider
        ~persist_selection { Tool_web.Websearch.query }
    with
    | Error failure ->
        Error
          (Tool_loop.host_failure ~type_:failure.type_
             ?metadata:
               (Option.map
                  (fun provider -> [ ("provider", Message.String provider) ])
                  failure.provider)
             failure.message)
    | Ok result ->
        Ok
          ( result.content,
            Some
              (Message.Array
                 (List.map
                    (fun (hit : Tool_web.Websearch.search_result) ->
                      Message.Object
                        ([ ("url", Message.String hit.url) ]
                        @ (match hit.title with
                          | Some title -> [ ("title", Message.String title) ]
                          | None -> [])
                        @ (match hit.content with
                          | Some content ->
                              [ ("content", Message.String content) ]
                          | None -> [])
                        @
                        match hit.published with
                        | Some published ->
                            [ ("published", Message.Float published) ]
                        | None -> []))
                    result.output)),
            Some
              [ ("provider", Message.String result.metadata_provider) ] )

let skill_resolve_of ctx ~session =
  fun id ->
    match
      List.find_opt
        (fun (skill : Instructions.skill) -> skill.id = id)
        (skills_of ~directory:(session_directory session) ctx)
    with
    | Some _ as found -> Ok found
    | None -> (
        Ok None)

(* SessionInstructions.discover: after a successful read, nearby
   AGENTS.md/CLAUDE.md (below the cwd/location, already covered
   above it) are admitted as a durable synthetic steer with
   metadata {instruction:{paths}}, deduplicated against earlier
   synthetics in the session history.  No wake: the original
   publishes the synthetic directly, mid-turn. *)
let instruction_discover_claimed : (string, string list) Hashtbl.t =
  Hashtbl.create 16

let instruction_discover_of ctx ~session =
  fun (info : Tool_read.discover_info) ->
    let directory = session_directory session in
    let already_injected =
      Session.history session
      |> List.concat_map (fun message ->
             match message with
             | Message.Synthetic { base; _ } -> (
                 match base.Message.metadata with
                 | Some metadata -> (
                     match List.assoc_opt "instruction" metadata with
                     | Some (Message.Object fields) -> (
                         match List.assoc_opt "paths" fields with
                         | Some (Message.Array paths) ->
                             List.filter_map
                               (function
                                 | Message.String path -> Some path
                                 | _ -> None)
                               paths
                         | _ -> [])
                     | _ -> [])
                 | None -> [])
             | _ -> [])
    in
    (* In-flight claim: concurrent reads in one step must not
       admit the same instruction file twice before the synthetic
       lands in history. *)
    let claimed =
      Option.value
        (Hashtbl.find_opt instruction_discover_claimed session.Session.id)
        ~default:[]
    in
    let files =
      Instructions.discover_after_read ~cwd:directory ~location:directory
        ~target:info.absolute ~is_directory:info.is_directory
        ~external_:info.external_
        ~names:(Instructions.filenames ~claude:(claude_prompt_enabled ()))
        ~already_injected:(already_injected @ claimed)
    in
    if files <> [] then begin
      Hashtbl.replace instruction_discover_claimed session.Session.id
        (claimed
        @ List.map (fun (file : Instructions.file) -> file.path) files);
      let root = System_prompt.project_directory directory in
      let describe path =
        if
          String.length path > String.length root
          && String.sub path 0 (String.length root + 1) = root ^ "/"
        then
          String.sub path (String.length root + 1)
            (String.length path - String.length root - 1)
        else path
      in
      ignore
        (Session_deep.admit ctx.deep ~session_id:session.Session.id
           ~id:("msg_" ^ Message.Identifier.ascending ())
           ~kind:"synthetic"
           ~payload:
             (Json.Object
                [
                  ("text", Json.String (Instructions.render files));
                  ( "description",
                    Json.String
                      ("Loaded "
                      ^ String.concat ", "
                          (List.map
                             (fun (file : Instructions.file) ->
                               describe file.path)
                             files)) );
                  ( "metadata",
                    Json.Object
                      [
                        ( "instruction",
                          Json.Object
                            [
                              ( "paths",
                                Json.Array
                                  (List.map
                                     (fun (file : Instructions.file) ->
                                       Json.String file.path)
                                     files) );
                            ] );
                      ] );
                ])
           ~delivery:"steer" ~admitted_after:0)
    end

(* ---------- wait / cancel ---------- *)

let wait_jobs_of _ctx ~session =
  let codemode = [] in
  let subagents =
    with_subagent_jobs (fun () ->
        Hashtbl.fold
          (fun child_id job acc ->
            if job.parent_id = session.Session.id then
              Tool_hooks.Wait.job ~id:child_id
                ~session_id:session.Session.id ~kind:"subagent"
                ~status:job.status ~agent:job.agent
                ~description:job.description ~started_ms:job.started_ms
                ?completed_ms:job.completed_ms ()
              :: acc
            else acc)
          subagent_jobs [])
  in
  let background =
    Background_jobs.list session.Session.id
    |> List.filter (fun (job : Background_jobs.job) ->
           job.status = Running
           || (not job.claimed && not job.quiet_cancelled))
    |> List.map (fun (job : Background_jobs.job) ->
           Tool_hooks.Wait.job ~id:job.id ~session_id:session.Session.id
             ~kind:(Background_jobs.kind_to_string job.kind)
             ~status:(Background_jobs.status_to_string job.status)
             ~command:(Option.value job.command ~default:"")
             ~path:(Option.value job.path ~default:"")
             ~started_ms:(int_of_float (job.started_at *. 1000.))
             ?completed_ms:
               (Option.map
                  (fun at -> int_of_float (at *. 1000.))
                  job.completed_at)
             ())
  in
  codemode @ subagents @ background

let wait_inbox_of ctx ~session =
  Session_deep.inbox_list ctx.deep session.Session.id
  |> List.map (fun (item : Session_deep.inbox_item) ->
         let text =
           match Json.find "text" item.payload with
           | Some (Json.String text) -> text
           | _ -> ""
         in
         let metadata =
           match Json.find "metadata" item.payload with
           | Some (Json.Object fields) -> fields
           | _ -> []
         in
         {
           Tool_hooks.Wait.id = item.id;
           kind = item.kind;
           delivery = item.delivery;
           text;
           metadata;
         })

let wait_handler_of ctx ~session =
  fun () ->
    let jobs () = wait_jobs_of ctx ~session in
    let inbox () = wait_inbox_of ctx ~session in
    let cancel_inbox inbox_id =
      match Session_deep.find_inbox ctx.deep inbox_id with
      | Some item when item.session_id = session.Session.id ->
          Session_deep.remove_inbox ctx.deep inbox_id;
          true
      | _ -> false
    in
    let collect claimable running_ids cap_ms steer_check =
      (* Job.collect: claim only jobs already finished when the
         wait ends; still-running jobs keep their completion
         notice. *)
      let deadline =
        Unix.gettimeofday () +. (float_of_int cap_ms /. 1000.)
      in
      let rec poll () =
        match steer_check () with
        | Tool_hooks.Wait.Steer _ as reason -> reason
        | _ ->
            let settled =
              List.exists
                (fun id ->
                  match None with
                  | Some status -> status <> "running"
                  | None -> (
                      match Background_jobs.find session.Session.id id with
                      | Some job -> job.Background_jobs.status <> Running
                      | None ->
                      with_subagent_jobs (fun () ->
                          match Hashtbl.find_opt subagent_jobs id with
                          | Some job -> job.status <> "running"
                          | None -> false)))
                running_ids
            in
            if settled then Tool_hooks.Wait.Job_wake
            else if cap_ms <= 0 || Unix.gettimeofday () >= deadline then
              Tool_hooks.Wait.Timeout
            else (
              Thread.delay 0.05;
              poll ())
      in
      let woke_by = if cap_ms <= 0 then Tool_hooks.Wait.Timeout else poll () in
      let finished =
        (claimable
        |> List.filter_map (fun id ->
               match Background_jobs.find session.Session.id id with
               | Some job
                 when job.Background_jobs.status <> Running
                      && not job.claimed && not job.quiet_cancelled ->
                   Some
                     {
                       Tool_hooks.Wait.id = job.id;
                       status = Background_jobs.status_to_string job.status;
                       duration_ms =
                         Option.map
                           (fun at ->
                             max 0
                               (int_of_float
                                  ((at -. job.started_at) *. 1000.)))
                           job.completed_at;
                       body = Some job.body;
                       output_length = Some (String.length job.body);
                     }
               | _ -> None))
        @ []
      in
      List.iter
        (fun (entry : Tool_hooks.Wait.finished) ->
          match Background_jobs.find session.Session.id entry.id with
          | Some job -> Background_jobs.claim job
          | None -> ())
        finished;
      (woke_by, finished)
    in
    let get id =
      List.find_opt
        (fun (job : Tool_hooks.Wait.job) -> job.id = id)
        (jobs ())
    in
    let save text =
      let paths = Platform.Paths.current () in
      let directory =
        Filename.concat (Filename.concat paths.data "tool-output") ""
      in
      (try Unix.mkdir (Filename.concat paths.data "tool-output") 0o700
       with _ -> ());
      let path =
        Filename.concat directory
          ("tool_" ^ Message.Identifier.ascending () ^ ".txt")
      in
      try
        let channel = open_out_bin path in
        output_string channel text;
        close_out channel;
        Some path
      with _ -> None
    in
    Ok
      (Tool_hooks.Wait.execute ~session_id:session.Session.id
         ~cap_ms:Tool_hooks.Wait.max_wait_ms
         ~now_ms:(fun () -> int_of_float (Unix.gettimeofday () *. 1000.))
         ~jobs ~inbox ~cancel_inbox ~collect ~get ~save)

let cancel_handler_of ctx ~session =
  fun ids ->
    let outcome id =
      match None with
      | Some _ -> Tool_hooks.Cancel.Finished
      | None -> (
          match Background_jobs.cancel ~quiet:true session.Session.id id with
          | Background_jobs.Cancelled_now -> Tool_hooks.Cancel.Cancelled
          | Background_jobs.Already_finished -> Tool_hooks.Cancel.Finished
          | Background_jobs.Missing -> (
          (* Subagent child session of the caller. *)
          match Session_store.get ctx.store id with
          | Some child when child.Session.parentID = Some session.Session.id ->
              let reported =
                wait_inbox_of ctx ~session
                |> List.exists (fun (item : Tool_hooks.Wait.inbox_item) ->
                       item.kind = "synthetic"
                       && List.assoc_opt "childID" item.metadata
                          = Some (Json.String id))
              in
              let busy =
                with_subagent_jobs (fun () ->
                    match Hashtbl.find_opt subagent_jobs id with
                    | Some job -> job.status = "running"
                    | None -> false)
                || Session_deep.is_active ctx.deep id
                || List.exists
                     (fun (job : Background_jobs.job) ->
                       job.status = Running)
                     (Background_jobs.list id)
              in
              if not busy then
                if reported then Tool_hooks.Cancel.Finished
                else Tool_hooks.Cancel.Missing
              else (
                let cancelled_job =
                  with_subagent_jobs (fun () ->
                      match Hashtbl.find_opt subagent_jobs id with
                      | Some job when job.status = "running" ->
                          job.status <- "cancelled";
                          (* cancel tool is a quiet cancel: no
                             notice, dropped from job.list *)
                          job.claimed <- true;
                          job.completed_ms <-
                            Some
                              (int_of_float (Unix.gettimeofday () *. 1000.));
                          Some job
                      | _ -> None)
                in
                Option.iter (notify_subagent_updated id) cancelled_job;
                (* Quiet cancel deletes the durable row. *)
                Option.iter complete_subagent_row cancelled_job;
                Background_jobs.cancel_session id;
                ignore (Session_execution.interrupt id);
                if reported then Tool_hooks.Cancel.Finished
                else Tool_hooks.Cancel.Cancelled)
          | _ -> Tool_hooks.Cancel.Missing))
    in
    Ok (Tool_hooks.Cancel.execute ~outcome ids)

(* ---------- env-secret store ---------- *)

type env_secret_row = {
  name : string;
  scope : Tool_hooks.Env_secret.scope;
  value : string;
}

let env_secret_memory : env_secret_row list ref = ref []
let env_secret_retired : (string * string) list ref = ref []

let env_secret_project_id ?session _ctx =
  project_id_of
    (match session with
     | Some session -> session_directory session
     | None -> Sys.getcwd ())


(* permission/saved.ts: always rules persist per project in the
   permission table; loaded as fallback policy each turn. *)
let permission_saved_load ctx session =
  match ctx.wired with
  | None -> []
  | Some wired -> (
      let db = Store_wiring.db wired in
      let project_id = project_id_of (session_directory session) in
      match
        Sqlite_store.query db [ "action"; "resource" ]
          (Printf.sprintf
             "FROM permission WHERE project_id = %s ORDER BY time_created ASC"
             (Sqlite_store.sql_text project_id))
      with
      | Ok rows ->
          List.filter_map
            (function
              | [ Some action; Some resource ] -> Some (action, resource)
              | _ -> None)
            rows
      | Error _ -> [])

let permission_saved_persist ctx session action resource =
  match ctx.wired with
  | None -> ()
  | Some wired ->
      let db = Store_wiring.db wired in
      let project_id = project_id_of (session_directory session) in
      let now = int_of_float (Unix.gettimeofday () *. 1000.) in
      ignore
        (Sqlite_store.exec db
           (Printf.sprintf
              "INSERT OR IGNORE INTO permission (id, project_id, action, \
               resource, time_created, time_updated) VALUES (%s, %s, %s, %s, \
               %d, %d);"
              (Sqlite_store.sql_text
                 ("psv_" ^ Message.Identifier.ascending ()))
              (Sqlite_store.sql_text project_id)
              (Sqlite_store.sql_text action)
              (Sqlite_store.sql_text resource) now now))

(* A failed read is not an empty secret list (original
   EnvSecret.list/resolve orDie on DB error): surface it instead
   of letting callers conclude no secret is stored. The message
   carries no secret value. *)
let env_secret_rows ?session ctx =
  match ctx.wired with
  | None -> !env_secret_memory
  | Some wired -> (
      let db = Store_wiring.db wired in
      let project_id = env_secret_project_id ?session ctx in
      match
        Sqlite_store.query db [ "name"; "scope"; "value" ]
          (Printf.sprintf
             "FROM env_secret WHERE scope = 'global' OR project_id = %s \
              ORDER BY name ASC, scope ASC"
             (Sqlite_store.sql_text project_id))
      with
      | Ok rows ->
          List.filter_map
            (function
              | [ Some name; Some scope; Some value ] ->
                  Option.map
                    (fun scope ->
                      { name; scope; value })
                    (Tool_hooks.Env_secret.scope_of_string scope)
              | _ -> None)
            rows
      | Error error ->
          failwith
            ("failed to read stored secrets: "
            ^ Sqlite_store.error_to_string error))

let env_secret_summaries ?session ctx =
  List.map
    (fun row ->
      { Tool_hooks.Env_secret.name = row.name; scope = row.scope })
    (env_secret_rows ?session ctx)

(* resolve: project overrides global, reserved names excluded. *)
let env_secret_resolved ?session ctx =
  if not (flag_of ctx "env_secrets") then []
  else
    let rows = env_secret_rows ?session ctx in
    let names =
      List.sort_uniq String.compare (List.map (fun row -> row.name) rows)
    in
    List.filter_map
      (fun name ->
        if List.mem name Tool_hooks.Env_secret.reserved_names then None
        else
          let effective =
            match
              List.find_opt
                (fun row ->
                  row.name = name
                  && row.scope = Tool_hooks.Env_secret.Project)
                rows
            with
            | Some _ as row -> row
            | None -> List.find_opt (fun row -> row.name = name) rows
          in
          Option.map (fun row -> (row.name, row.value)) effective)
      names

(* env-secret.ts set/remove: validation, upsert preserving
   id/time_created, retired values kept for redaction, summaries
   only out. Entry points: TUI /secret masked prompt, server
   PUT/DELETE /api/experimental/secret (server_gap). *)
let env_secret_validate name value =
  if not (Tool_hooks.Env_secret.valid_name name) then
    Error ("Invalid secret name: " ^ name)
  else if List.mem name Tool_hooks.Env_secret.reserved_names then
    Error ("Environment variable name is reserved: " ^ name)
  else if value = "" || String.contains value '\x00' then
    Error "Secret value is invalid"
  else Ok ()

let env_secret_retire name value =
  if value <> "" then
    env_secret_retired := (name, value) :: !env_secret_retired

(* env-secret.ts set/remove: bus.publish(Event.Updated, {name,
   scope, projectID?}, {global: true}) after a successful write;
   remove publishes only when a row was actually deleted. The
   HTTP path (server_gap experimental.secret routes) records the same
   payload on the default state queue drained to SSE; the
   cli/TUI paths (TUI /secret entry, request_secret form flow)
   publish through the same queue so attached clients observe
   the update whichever entry point stored the secret. *)
let env_secret_publish_updated ?session:_ _ctx ~name:_ ~scope:_ = ()

let env_secret_set ?session ctx ~name ~scope ~value =
  match env_secret_validate name value with
  | Error _ as e -> e
  | Ok () ->
      let previous =
        List.find_opt
          (fun row -> row.name = name && row.scope = scope)
          (env_secret_rows ?session ctx)
      in
      (match previous with
       | Some row when row.value <> value -> env_secret_retire name row.value
       | _ -> ());
      (match ctx.wired with
       | None ->
           env_secret_memory :=
             { name; scope; value }
             :: List.filter
                  (fun row -> not (row.name = name && row.scope = scope))
                  !env_secret_memory;
           env_secret_publish_updated ?session ctx ~name ~scope;
           Ok { Tool_hooks.Env_secret.name; scope }
       | Some wired ->
           let db = Store_wiring.db wired in
           let project_id =
             match scope with
             | Tool_hooks.Env_secret.Project ->
                 Some (env_secret_project_id ?session ctx)
             | Global -> None
           in
           let scope_key =
             match project_id with
             | Some id -> "project:" ^ id
             | None -> "global"
           in
           let project_result =
             match project_id with
             | Some id ->
                 Sqlite_store.exec db
                   ("INSERT OR IGNORE INTO project (id, worktree, sandboxes, \
                     time_created, time_updated) VALUES ("
                   ^ Sqlite_store.sql_text id ^ ", "
                   ^ Sqlite_store.sql_text (Sys.getcwd ()) ^ ", '[]', "
                   ^ Int64.to_string (Message.now_ms ()) ^ ", "
                   ^ Int64.to_string (Message.now_ms ()) ^ ");")
                 |> Result.map ignore
             | None -> Ok ()
           in
           (match project_result with
            | Error error -> Error (Sqlite_store.error_to_string error)
            | Ok () ->
           let now = Int64.to_string (Message.now_ms ()) in
           let sql =
             "INSERT INTO env_secret (id, name, scope, scope_key, \
              project_id, value, time_created, time_updated) VALUES ("
             ^ String.concat ", "
                 [
                   Sqlite_store.sql_text ("sec_" ^ Message.Identifier.ascending ());
                   Sqlite_store.sql_text name;
                   Sqlite_store.sql_text
                     (Tool_hooks.Env_secret.scope_to_string scope);
                   Sqlite_store.sql_text scope_key;
                   (match project_id with
                    | Some id -> Sqlite_store.sql_text id
                    | None -> "NULL");
                   Sqlite_store.sql_text value;
                   now;
                   now;
                 ]
             ^ ") ON CONFLICT(scope_key, name) DO UPDATE SET \
                value = excluded.value, time_updated = excluded.time_updated;"
           in
            (match Sqlite_store.exec db sql with
             | Ok _ ->
                 env_secret_publish_updated ?session ctx ~name ~scope;
                 Ok { Tool_hooks.Env_secret.name; scope }
             | Error error -> Error (Sqlite_store.error_to_string error))))

let env_secret_remove ?session ctx ~name ~scope =
  let previous =
    List.find_opt
      (fun row -> row.name = name && row.scope = scope)
      (env_secret_rows ?session ctx)
  in
  (match previous with
   | Some row -> env_secret_retire name row.value
   | None -> ());
  let publish_if_deleted () =
    (* env-secret.ts remove: no row deleted, no event *)
    match previous with
    | Some _ -> env_secret_publish_updated ?session ctx ~name ~scope
    | None -> ()
  in
  match ctx.wired with
  | None ->
      env_secret_memory :=
        List.filter
          (fun row -> not (row.name = name && row.scope = scope))
          !env_secret_memory;
      publish_if_deleted ();
      Ok ()
  | Some wired ->
      let scope_key =
        match scope with
        | Tool_hooks.Env_secret.Project ->
            "project:" ^ env_secret_project_id ?session ctx
        | Global -> "global"
      in
      (match
         Sqlite_store.exec (Store_wiring.db wired)
           ("DELETE FROM env_secret WHERE scope_key = "
           ^ Sqlite_store.sql_text scope_key ^ " AND name = "
           ^ Sqlite_store.sql_text name ^ ";")
       with
       | Ok _ ->
           publish_if_deleted ();
           Ok ()
       | Error error -> Error (Sqlite_store.error_to_string error))

let env_secret_handler_of ctx ~session =
  fun (input : Tool_hooks.Env_secret.input) ->
    let ask (request : Tool_hooks.Env_secret.form_request) =
      let fields =
        [
          Form_present.make_field ~key:"status" ~title:"Status"
            ~description:
              (Printf.sprintf
                 "Choose Done once %s is added in OpenCode Secrets."
                 request.name)
            ~required:true
            ~options:
              [
                ("saved", "Done, it is added", None);
                ("skipped", "Not now", None);
              ]
            "string";
          Form_present.make_field ~key:"scope" ~title:"Scope"
            ~default:
              (Json.String
                 (Tool_hooks.Env_secret.scope_to_string
                    request.default_scope))
            ~options:
              [ ("project", "Project", None); ("global", "Global", None) ]
            "string";
        ]
      in
      let metadata =
        Json.Object
          ([
             ("kind", Json.String "env-secret");
             ("message", Json.String request.message);
             ("name", Json.String request.name);
           ]
          @ (match request.reason with
             | Some reason -> [ ("reason", Json.String reason) ]
             | None -> [])
          @ [
              ( "defaultScope",
                Json.String
                  (Tool_hooks.Env_secret.scope_to_string
                     request.default_scope) );
              ("projectID", Json.String (env_secret_project_id ~session ctx));
            ]
          @
          match !Tool_hooks.Env_secret.form_tool with
          | Some (message_id, id) ->
              [
                ( "tool",
                  Json.Object
                    [
                      ("messageID", Json.String message_id);
                      ("id", Json.String id);
                    ] );
              ]
          | None -> [])
      in
      match
        form_ask ctx ~session_id:session.Session.id ~title:request.title
          ~metadata ~fields ()
      with
      | Form_cancelled message -> Tool_hooks.Env_secret.Cancelled message
      | Form_answered answer ->
          let status =
            match List.assoc_opt "status" answer with
            | Some (Json.String status) -> status
            | _ -> "skipped"
          in
          let scope =
            match List.assoc_opt "scope" answer with
            | Some (Json.String scope) ->
                Tool_hooks.Env_secret.scope_of_string scope
            | _ -> None
          in
          Tool_hooks.Env_secret.Answered { status; scope }
    in
    match
      Tool_hooks.Env_secret.execute_with_metadata
        ~authorize:(fun _ -> true)
        ~list:(fun () -> env_secret_summaries ~session ctx)
        ~ask input
    with
    | Ok _ as ok -> ok
    | Error (message, metadata) ->
        Tool_hooks.Env_secret.last_error_metadata := metadata;
        Error message


(* ---------- namespace tools wiring (opencode.*/machine/
   automation) ----------

   Gates from the flag registry + config automations (plugin
   registration conditions); services are the location's session
   store/deep state, worktree wiring, catalog, server-gap
   artifact/automation/machine state and the MCP wiring. *)

let namespace_gates ?session_id:_ ctx =
  Tool_namespace_wire.gates_of ~machines:(flag_of ctx "machines")
    ~automations:(Option.value ctx.config.Config.automations ~default:true)
    ~artifacts:
      (List.mem "opencode_artifact_create"
         (gated_tools_of ctx).Flag_service.registered)
    ~session_search:(flag_of ctx "sqlite_fts")
    (* Lite: browser/console_watch gates can never open. *)
    ~browser:false ~console_watch:false
    ()

(* Artifact provider registry (artifact.ts + opencode-artifacts.ts):
   local always, Console while an opencode credential is active
   (the x-opencode-artifacts sync signal), Console default then. *)
let rec refresh_artifact_providers ctx =
  (* artifact.reload from a JS plugin refreshes the active
     registry immediately, not only on the next explicit refresh. *)
  Lite_stub.Plugin_wiring.on_artifact_reload (fun () ->
      ignore (refresh_artifact_providers ctx));
  let registry = Artifact_provider.create_registry () in
  let local : Artifact_provider.provider =
    {
      id = "local";
      name = "Local";
      capabilities = [ "static" ];
      audiences = [ "local" ];
      default_audience = "local";
      prompt = Artifact_provider.local_prompt;
      destination = (fun _target -> Ok "local");
      create =
        (fun input ->
          Ok
            {
              Artifact_provider.url =
                Some ("/api/experimental/artifacts/" ^ input.id ^ "/view/");
              receipt = None;
            });
      update =
        (fun id _input ->
          Ok
            {
              Artifact_provider.url =
                Some ("/api/experimental/artifacts/" ^ id ^ "/view/");
              receipt = None;
            });
      read = (fun _ _ -> Error "local artifacts read through the server");
      delete = (fun _ _ -> Ok ());
    }
  in
  Artifact_provider.add registry local;
  (match Credential.active_entry ctx.credentials "opencode" with
  | Some { Credential.value = Credential.External _; _ } -> ()
  | Some entry ->
      let credential () = Some entry.Credential.value in
      let metadata =
        Option.value
          (match entry.Credential.value with
          | Credential.Key { metadata; _ } -> metadata
          | Credential.OAuth { metadata; _ } -> metadata
          | Credential.External { metadata; _ } -> metadata)
          ~default:[]
      in
      let server = Connect.console_server metadata in
      let token =
        match entry.Credential.value with
        | Credential.OAuth { access; _ } -> access
        | Credential.Key { key; _ } -> key
        | Credential.External _ -> ""
      in
      let transport ~method_ ~path ~body =
        http_method_transport ~method_ ~url:(server ^ path)
          ~headers:
            (("Authorization", "Bearer " ^ token)
            :: ("Accept", "application/json")
            ::
            (match List.assoc_opt "orgID" metadata with
            | Some (Json.String org_id) -> [ ("x-org-id", org_id) ]
            | _ -> []))
          ~body
      in
      let db = Option.map Store_wiring.db ctx.wired in
      Artifact_provider.add registry
        (Artifact_provider.console_provider ~transport ~credential
           ~storage_get:(fun key ->
             match db with
             | Some db -> (
                 match Kv.get db key with
                 | Some (Json.String slug) -> Some slug
                 | _ -> None)
             | None -> None)
           ~storage_set:(fun key slug ->
             match db with
             | Some db -> Kv.set db key (Json.String slug)
             | None -> ())
           ~storage_remove:(fun key ->
             match db with
             | Some db -> Kv.remove db key
             | None -> ())
           ~wakes:false);
      Artifact_provider.set_default registry
        Artifact_provider.console_provider_id
  | None -> ());
  (* JS plugin experimental.artifact providers register over the
     built-ins; a plugin default.set wins over Console. *)
  (match ctx.plugin_wiring with
   | Some wiring ->
       List.iter (Artifact_provider.add registry)
         (Lite_stub.Plugin_wiring.artifact_providers wiring);
       Option.iter (Artifact_provider.set_default registry)
         (Lite_stub.Plugin_wiring.artifact_default wiring)
   | None -> ());
  Tool_namespace_wire.artifact_providers := registry;
  Artifact_provider.active := registry;
  registry

let artifact_description_of ctx =
  ignore (refresh_artifact_providers ctx);
  Tool_namespace_wire.artifact_create_description ()

let namespace_handler_of ctx ~session ~run_child =
  Tool_namespace_wire.search_db :=
    Option.map Store_wiring.db ctx.wired;
  Tool_namespace_wire.depth_limit := subagent_depth_limit ctx;
  Tool_namespace_wire.on_title_changed := Some notify_title_changed;
  let env : Tool_namespace_wire.env =
    {
      session_id = session.Session.id;
      store = ctx.store;
      deep = ctx.deep;
      agents = ctx.agents;
      catalog = ctx.catalog;
      project_id = session.Session.projectID;
      directory = session_directory session;
      home = (Platform.Paths.current ()).home;
      gates = namespace_gates ~session_id:session.Session.id ctx;
      persist = persist_session ctx;
      deliver_prompt =
        (fun ~session_id ~text ~delivery ~origin ->
          (* Admit only: promote_inbox lands it in history at the
             target's next step. Appending here too duplicated
             the prompt. *)
          ignore
            (Session_deep.admit ctx.deep ~session_id
               ~id:("msg_" ^ Message.Identifier.ascending ()) ~kind:"user"
               ~payload:
                 (Json.Object
                    [
                      ("text", Json.String text);
                      ( "metadata",
                        Json.Object
                          [
                            ( "sessionOrigin",
                              Json.Object
                                [ ("sessionID", Json.String origin) ] );
                          ] );
                    ])
               ~delivery ~admitted_after:0);
          if
            delivery = "steer"
            && not (Session_deep.is_active ctx.deep session_id)
          then
            match Session_store.get ctx.store session_id with
            | Some target ->
                ignore
                  (Thread.create
                     (fun () -> ignore (run_child target))
                     ())
            | None -> ());
      interrupt_session =
        (fun session_id ->
          let cancelled_job =
            with_subagent_jobs (fun () ->
                match Hashtbl.find_opt subagent_jobs session_id with
                | Some job when job.status = "running" ->
                    job.status <- "cancelled";
                    job.completed_ms <-
                      Some (int_of_float (Unix.gettimeofday () *. 1000.));
                    Some job
                | _ -> None)
          in
          Option.iter (notify_subagent_updated session_id) cancelled_job;
          (* Interrupt syncs the cancelled row; no notice is
             delivered on this path, so the row stays. *)
          Option.iter (persist_subagent_job session_id) cancelled_job;
          Background_jobs.cancel_session session_id;
          ignore (Session_execution.interrupt session_id);
          Background_jobs.cancel_session session_id;
          Session_deep.mark_active ctx.deep session_id false);
      worktree =
        (fun () ->
          match !worktree_wiring_hook with
          | Some wiring ->
              let wiring, project =
                wiring ctx ~directory:(session_directory session)
              in
              (wiring.Worktree_wire.service, project)
          | None ->
              let service =
                {
                  Worktree.store = Worktree.store_create ();
                  local = true;
                  load_settings =
                    (fun _ ->
                      Error
                        (Worktree.Operation
                           {
                             message = "Worktrees require a local environment";
                             force_required = None;
                           }));
                  on_updated = (fun _ -> ());
                }
              in
              ( service,
                {
                  Worktree.id = session.Session.projectID;
                  worktree = session_directory session;
                  start_command = None;
                } ));
      mcp =
        (fun () ->
          match !namespace_mcp_registry with
          | Some registry -> registry
          | None ->
              let registry =
                Lite_stub.Mcp_wiring.of_config
                  ~directory:(session_directory session) ~version
                  ~managed:
                    (Managed_policy.statements_of_entries ctx.config_entries)
                  ~apps:(flag_enabled ctx "mcp_apps")
                  ~form_state:ctx.deep
                  ?kv_db:(Option.map Store_wiring.db ctx.wired)
                  ?workspace_id:None (* local location: workspaceID undefined *)
                  ~credentials:ctx.credentials
                  ?identity_service:(identity_service_of ctx)
                  ~identities:[]
                  ctx.config
              in
              ignore (Lite_stub.Mcp_wiring.connect_all registry);
              namespace_mcp_registry := Some registry;
              registry);
    }
  in
  fun path input ->
    let local = session.Session.location.workspaceID = None in
    Tool_namespace_wire.local_environment := (local, local);
    Tool_namespace_wire.skill_virtual :=
      (fun id ->
        match
          List.find_opt
            (fun (skill : Instructions.skill) -> skill.id = id)
            (skills_of ~directory:(session_directory session) ctx)
        with
        | Some skill -> String.starts_with ~prefix:"skill://" skill.path
        | None -> false);
    Tool_namespace_wire.handler env path input

(* ---------- generate_image / generate_video ---------- *)

(* experimental.image_generate / video_generate from the last config
   document that sets the field (image-generate.ts setting()). *)
let media_setting ctx kind =
  let key = kind ^ "_generate" in
  let value =
    List.fold_left
      (fun acc entry ->
        match entry with
        | Config_load.Document { info; _ } -> (
            match List.assoc_opt "experimental" info.Config.extra with
            | Some (Json.Object experimental) -> (
                match List.assoc_opt key experimental with
                | Some _ as value -> value
                | None -> acc)
            | _ -> acc)
        | Config_load.Integration { info; _ } -> (
            match List.assoc_opt "experimental" info.Config.extra with
            | Some (Json.Object experimental) -> (
                match List.assoc_opt key experimental with
                | Some _ as value -> value
                | None -> acc)
            | _ -> acc)
        | Config_load.Wellknown { info; _ } -> (
            match List.assoc_opt "experimental" info.Config.extra with
            | Some (Json.Object experimental) -> (
                match List.assoc_opt key experimental with
                | Some _ as value -> value
                | None -> acc)
            | _ -> acc)
        | Config_load.Directory _ -> acc)
      None ctx.config_entries
  in
  Tool_media.setting_of_json value

(* Models.available([kind]) over connected providers, newest first. *)
let media_models ctx kind =
  Models_catalog.available_catalog ~getenv:Sys.getenv_opt
    ~connected_ids:ctx.connected_ids ctx.catalog
  |> fun catalog -> Models_catalog.available_of_types catalog [ kind ]

let media_available ctx kind =
  match media_setting ctx kind with
  | Tool_media.Disabled -> false
  | Tool_media.Enabled _ -> media_models ctx kind <> []

let () =
  catalog_context_hook :=
    Some
      (fun ctx session ->
        let mode : Codemode.mode =
          {
            full = flag_of ctx "full_codemode";
            agents = flag_of ctx "codemode_agents";
            repl = flag_of ctx "codemode_repl";
            subagent =
              (match session with
               | Some session -> session.Session.parentID <> None
               | None -> false);
          }
        in
        let gates =
          namespace_gates
            ?session_id:
              (Option.map (fun session -> session.Session.id) session)
            ctx
        in
        ( gates,
          mode,
          media_available ctx "image",
          media_available ctx "video",
          (* artifact description only feeds the catalog when the
             artifacts gate registers those tools; refreshing the
             provider registry otherwise is wasted churn. *)
          if gates.Tool_namespace.artifacts then
            Some (artifact_description_of ctx)
          else None ))

(* Lite: generate/voice/space ops are cut (generate_ops.ml,
   server_media.ml and friends not compiled in). The
   generate_image/generate_video tools keep their definitions and
   descriptions for tool shape and fail loudly at execution (see
   media_handler_of); pending video-recovery rows are left in
   place for a full build to resume, shell recovery below still
   runs. *)

(* Restart sweep for shell rows (restart.ts recoverShellJob):
   a running row whose shell this process still knows is watched
   again under its notification id; terminal rows replay their
   stored outcome and a lost running shell reports cancelled,
   both without waking the owner. *)
let sweep_shell_recovery ctx =
  let db = Option.map Store_wiring.db ctx.wired in
  Job_recovery.attach db;
  Job_recovery.sweep_shell ~db
    {
      Job_recovery.shell_session_exists =
        (fun session_id -> Session_store.get ctx.store session_id <> None);
      reattach =
        (fun record ->
          let recovery = record.Job_recovery.shell_recovery in
          match
            Background_jobs.find recovery.Job_recovery.shell_session_id
              recovery.Job_recovery.shell_id
          with
          | Some job when job.Background_jobs.backgrounded ->
              (* Already watched in this process. *)
              true
          | _ -> false);
      deliver_shell =
        (fun record ~state ~body ->
          let recovery = record.Job_recovery.shell_recovery in
          let session_id = recovery.Job_recovery.shell_session_id in
          match Session_store.get ctx.store session_id with
          | None -> `Session_gone
          | Some session ->
              let notice_id = record.Job_recovery.shell_notification_id in
              let already =
                match Session_deep.find_inbox ctx.deep notice_id with
                | Some item ->
                    if item.Session_deep.session_id = session_id then
                      `Delivered
                    else `Conflict
                | None ->
                    if
                      Session.history session
                      |> List.exists (fun message ->
                             Message.id message = notice_id)
                    then `Delivered
                    else `Fresh
              in
              (match already with
               | (`Delivered | `Conflict) as outcome -> outcome
               | `Fresh ->
                   let command = recovery.Job_recovery.command in
                   let text =
                     Printf.sprintf
                       "<background-result kind=\"shell\" id=\"%s\" state=\"%s\" command=\"%s\">\n%s\n</background-result>"
                       recovery.Job_recovery.shell_id state command body
                   in
                   ignore
                     (Session_deep.admit ctx.deep ~session_id
                        ~id:notice_id ~kind:"synthetic"
                        ~payload:
                          (Json.Object
                             [
                               ("text", Json.String text);
                               ("description", Json.String command);
                               ( "metadata",
                                 Json.Object
                                   [
                                     ("source", Json.String "shell");
                                     ( "shellID",
                                       Json.String
                                         recovery.Job_recovery.shell_id );
                                     ( "jobID",
                                       Json.String
                                         recovery.Job_recovery.shell_id );
                                     ("state", Json.String state);
                                   ] );
                             ])
                        ~delivery:"steer" ~admitted_after:0);
                   `Delivered));
    }

(* Codemode snapshot resume for the restart sweep
   (recoverCodeModeJob): [true] when this boot took the saved
   run over. Lite10 adaptation (q92 port): lite10 trims the
   codemode host wiring -- ensure_codemode below only resolves
   the mode/wait flags, there is no codemode_hosts registry or
   session handler to wait on a saved snapshot with -- so this
   hook is never filled here and every running codemode row
   takes the refused-resume path (discard the saved run, then
   the failJob notice), exactly mainline's flag-off/session-
   gone branch. The snapshot machinery itself
   (Codemode_exec.resume_job/discard_snapshot, the sweep ops)
   is ported in full and covered by test_par791; only the
   in-process host resume is non-portable to lite10. *)
let codemode_resume_hook :
    (context -> Session.t -> notification_id:string -> string -> bool)
    option
    ref =
  ref None

(* Restart sweep for image/codemode/subagent rows (restart.ts
   recoverToolJob / recoverCodeModeJob / recoverSubagent):
   terminal rows replay their notice resume:false and delete
   on admit, a running image row reports cancelled, a
   running codemode row resumes from its snapshot when this
   boot can wait on it again and otherwise reports cancelled
   (failJob), an invalid subagent row deletes silently, and
   a running subagent row rehydrates as a held registry job
   (its row stays; child execution resume is not swept
   here). A running codemode interruption wakes an idle
   owner when full_codemode is on (failJob), other notices
   do not. *)
let sweep_generic_recovery ctx =
  let db = Option.map Store_wiring.db ctx.wired in
  Job_recovery.attach db;
  let admit_notice ~session_id ~notice_id ~text ~description ~metadata
      ~wake =
    match Session_deep.find_inbox ctx.deep notice_id with
    | Some item ->
        if item.Session_deep.session_id = session_id then `Delivered
        else `Conflict
    | None ->
        let already_promoted =
          match Session_store.get ctx.store session_id with
          | Some session ->
              Session.history session
              |> List.exists (fun message ->
                     Message.id message = notice_id)
          | None -> false
        in
        if already_promoted then `Delivered
        else begin
          ignore
            (Session_deep.admit ctx.deep ~session_id ~id:notice_id
               ~kind:"synthetic"
               ~payload:
                 (Json.Object
                    [
                      ("text", Json.String text);
                      ("description", Json.String description);
                      ("metadata", metadata);
                    ])
               ~delivery:"steer" ~admitted_after:0);
          if wake then wake_for_notice ctx session_id;
          `Delivered
        end
  in
  Job_recovery.sweep_generic ~db
    {
      Job_recovery.deliver_generic =
        (fun record ~state ~body ->
          let open Job_recovery in
          match Session_store.get ctx.store record.g_session_id with
          | None -> `Session_gone
          | Some _ -> (
              match record.g_kind with
              | "image" ->
                  (* Lite: media generation is cut, so no
                     deliver_media_notice; admit the same notice
                     shape it would (resume:false, no wake). *)
                  (match
                     Background_jobs.find record.g_session_id record.g_id
                   with
                  | Some job
                    when job.Background_jobs.claimed
                         || job.Background_jobs.quiet_cancelled ->
                      `Delivered
                  | _ ->
                      admit_notice ~session_id:record.g_session_id
                        ~notice_id:record.g_notification_id
                        ~text:
                          (Tool_media.background_notice ~kind:"image"
                             ~id:record.g_id ~state body)
                        ~description:"Image generation"
                        ~metadata:
                          (Json.Object
                             ([ ("source", Json.String "generate_image");
                                ("jobID", Json.String record.g_id);
                                ("state", Json.String state) ]
                             @
                             match record.g_path with
                             | Some path -> [ ("path", Json.String path) ]
                             | None -> []))
                        ~wake:false)
              | "codemode" ->
                  admit_notice ~session_id:record.g_session_id
                    ~notice_id:record.g_notification_id
                    ~text:
                      (Printf.sprintf
                         "<background-result kind=\"codemode\" id=\"%s\" \
                          state=\"%s\">\n%s\n</background-result>"
                         record.g_id state body)
                    ~description:"Script"
                    ~metadata:
                      (Json.Object
                         [
                           ("source", Json.String "codemode");
                           ("jobID", Json.String record.g_id);
                           ("state", Json.String state);
                         ])
                    ~wake:
                      (record.g_status = Running
                      && flag_of ctx "full_codemode")
              | _ ->
                  (* subagent report to the parent *)
                  let child_id =
                    Option.value record.g_child_session_id
                      ~default:record.g_id
                  in
                  let description =
                    Option.value record.g_description ~default:""
                  in
                  admit_notice ~session_id:record.g_session_id
                    ~notice_id:record.g_notification_id
                    ~text:
                      (Printf.sprintf
                         "<background-result kind=\"subagent\" \
                          sessionID=\"%s\" state=\"%s\" \
                          description=\"%s\">\n%s\n</background-result>"
                         child_id state description body)
                    ~description
                    ~metadata:
                      (Json.Object
                         [
                           ("source", Json.String "subagent");
                           ("childID", Json.String child_id);
                           ( "agent",
                             Json.String
                               (Option.value record.g_agent ~default:"") );
                           ("state", Json.String state);
                         ])
                    ~wake:false));
      subagent_valid =
        (fun record ->
          let open Job_recovery in
          match record.g_child_session_id with
          | None -> false
          | Some child_id -> (
              match
                ( Session_store.get ctx.store child_id,
                  Session_store.get ctx.store record.g_session_id )
              with
              | Some child, Some _ ->
                  child.Session.parentID = Some record.g_session_id
              | _ -> false));
      live_running =
        (fun record ->
          let open Job_recovery in
          match record.g_kind with
          | "codemode" ->
              Codemode_exec.job_status record.g_id = Some "running"
          | "image" -> (
              match
                Background_jobs.find record.g_session_id record.g_id
              with
              | Some job ->
                  job.Background_jobs.status = Background_jobs.Running
              | None -> false)
          | _ ->
              with_subagent_jobs (fun () ->
                  match
                    Hashtbl.find_opt subagent_jobs record.g_id
                  with
                  | Some job -> job.status = "running"
                  | None -> false));
      rehydrate_subagent =
        (fun record ->
          let open Job_recovery in
          with_subagent_jobs (fun () ->
              if not (Hashtbl.mem subagent_jobs record.g_id) then
                Hashtbl.replace subagent_jobs record.g_id
                  {
                    parent_id = record.g_session_id;
                    agent = Option.value record.g_agent ~default:"";
                    description =
                      Option.value record.g_description ~default:"";
                    started_ms = Int64.to_int record.g_time_created;
                    notification_id = record.g_notification_id;
                    status = "running";
                    completed_ms = None;
                    body = None;
                    claimed = false;
                    row_done = false;
                  }));
      resume_codemode =
        (fun record ->
          let open Job_recovery in
          (* recoverCodeModeJob: resume only with full_codemode
             on, a live session, and its execute call still
             findable; anything else discards the saved run
             and takes the failJob notice path. *)
          let resumed =
            if not (flag_of ctx "full_codemode") then false
            else
              match Session_store.get ctx.store record.g_session_id with
              | None -> false
              | Some session -> (
                  match !codemode_resume_hook with
                  | None -> false
                  | Some resume ->
                      resume ctx session
                        ~notification_id:record.g_notification_id
                        record.g_id)
          in
          if not resumed then
            Codemode_exec.discard_snapshot
              ~session_id:record.g_session_id ~job_id:record.g_id;
          resumed);
    }

(* The step message currently settling tools, for codemode-inner
   media calls whose dispatch context carries no message id (the
   inner registry context is built before the step). Set around
   settle_turn in stream_turn; direct calls pass their own. *)
let active_tool_message_id : string option ref = ref None

let media_handler_of _ctx ~session:_ ~(agent : Agent.info) =
  ignore agent;
  fun ~message_id:_ ~call_id:_ name _input ->
    Error
      (Lite_stub.unavailable
         (if name = "generate_video" then "video generation"
          else "image generation"))

let cd_handler_of ctx ~session authorize path =
  let module Cd = Tool_cd_classify.Cd in
  match path with
  | None ->
      Session.set_cwd session None;
      persist_session ctx session;
      Ok
        ( Cd.reset_content,
          Some
            (Message.Object
               [ ("cwd", Message.Null); ("environment", Message.Null) ]),
          None )
  | Some trimmed -> (
      match Cd.classify trimmed with
      | Cd.Machine _ -> Error (Cd.unable (Some trimmed))
      | Cd.Refused message ->
          Error (Cd.unable (Some trimmed) ^ ": " ^ message)
      | Cd.Local raw ->
          let cwd = session_cwd_directory session in
          let location = session_directory session in
          let expanded =
            File_access.resolve_path
              ~home:(Option.value (Sys.getenv_opt "HOME") ~default:"")
              cwd raw
          in
          let access : File_access.context =
            {
              directory = cwd;
              project_directory =
                System_prompt.project_directory location;
              home = Option.value (Sys.getenv_opt "HOME") ~default:"";
              environment_id = "local";
              type_following =
                (fun path ->
                  try
                    match (Unix.stat path).Unix.st_kind with
                    | Unix.S_DIR -> Some File_access.Directory
                    | _ -> Some File_access.File
                  with _ -> None);
              exists = Sys.file_exists;
              ready = true;
            }
          in
          let target =
            File_access.resolve access ~kind:File_access.Directory expanded
          in
          let worktrees =
            match ctx.wired with
            | Some wired -> (
                match
                  Sqlite_store.worktree_list (Store_wiring.db wired)
                    ~project_id:session.Session.projectID
                with
                | Ok entries ->
                    List.map
                      (fun (entry : Sqlite_store.worktree_entry) ->
                        entry.directory)
                      entries
                | Error _ -> [])
            | None -> []
          in
          let authorized =
            match target.File_access.external_directory with
            | None -> Ok ()
            | Some _
              when List.exists
                     (fun worktree ->
                       File_access.contains worktree expanded)
                     worktrees ->
                Ok ()
            | Some external_ ->
                authorize ~action:"external_directory"
                  ~resources:[ external_.File_access.resource ]
                  ~save:
                    (Option.map (fun save -> [ save ])
                       external_.File_access.save)
                  ~metadata:[ ("cd", Message.Bool true) ]
          in
          (match authorized with
           | Error _ as error -> error
           | Ok () ->
               if not (Sys.file_exists expanded) then
                 Error (Cd.not_exist trimmed)
               else if not (Sys.is_directory expanded) then
                 Error (Cd.not_directory trimmed)
               else begin
                 Session.set_cwd session (Some (expanded, "local"));
                 persist_session ctx session;
                 Ok
                   ( Cd.set_content expanded,
                     Some
                       (Message.Object
                          [
                            ("cwd", Message.String expanded);
                            ("environment", Message.String "local");
                          ]),
                     None )
               end))

(* classify tool host (tool/plugin/classify.ts): resolve the
   decision model (session provider first, else first available),
   generate through Generate_ops, key answers by name. *)
let classify_handler_of ctx ~session payload =
  let module Classify = Tool_cd_classify.Classify in
  let models = media_models ctx "decision" in
  let field name =
    match payload with
    | Message.Object fields -> List.assoc_opt name fields
    | _ -> None
  in
  let resolve =
    match field "model" with
    | Some (Message.String input) when input <> "" -> (
        (* Model.Ref: provider/id with an optional #variant suffix
           that lookup ignores; the id may contain slashes. *)
        let input =
          match String.index_opt input '#' with
          | Some hash -> String.sub input 0 hash
          | None -> input
        in
        match String.index_opt input '/' with
        | None -> Error (Classify.invalid_model input)
        | Some i ->
            let provider = String.sub input 0 i in
            let id =
              String.sub input (i + 1) (String.length input - i - 1)
            in
            if provider = "" || id = "" then
              Error (Classify.invalid_model input)
            else
              match
                List.find_opt
                  (fun (m : Models_catalog.model_info) ->
                    m.provider_id = provider && m.model_id = id)
                  models
              with
              | Some model -> Ok model
              | None -> Error (Classify.unavailable_model provider id))
    | _ -> (
        let provider =
          Option.map
            (fun (model : Message.model_ref) -> model.providerID)
            session.Session.model
        in
        match
          List.find_opt
            (fun (m : Models_catalog.model_info) ->
              Some m.provider_id = provider)
            models
        with
        | Some model -> Ok model
        | None -> (
            match models with
            | model :: _ -> Ok model
            | [] -> Error Classify.no_model))
  in
  match resolve with
  | Error _ as e -> e
  | Ok _model ->
      Error (Lite_stub.unavailable "decision-model generation (classify)")


(* ---------- assembled hooks ---------- *)

let tool_hooks_of ctx ~session ~agent ~emit ~run_child ?ask ?saved
    ?on_save () : Session_runner.tool_hooks =
  {
    Session_runner.question_ask = Some (question_ask_of ctx);
    subagent_handler =
      Some
        (subagent_handler_of ctx ~session ~agent ~emit ~run_child ?ask
           ?saved ?on_save ());
    websearch_handler = Some (websearch_handler_of ctx ~session ~agent);
    skill_resolve = Some (skill_resolve_of ctx ~session);
    instruction_discover = Some (instruction_discover_of ctx ~session);
    wait_handler = Some (wait_handler_of ctx ~session);
    cancel_handler = Some (cancel_handler_of ctx ~session);
    env_secret_handler = Some (env_secret_handler_of ctx ~session);
    shell_env =
      (if flag_of ctx "env_secrets" then
         Some (fun () -> env_secret_resolved ~session ctx)
       else None);
    redactor =
      (if flag_of ctx "env_secrets" then
         Some
           (fun () ->
             Tool_hooks.Env_secret.create_redactor
               (env_secret_resolved ~session ctx) !env_secret_retired)
       else None);
    namespace_handler =
      Some (namespace_handler_of ctx ~session ~run_child);
    media_handler = Some (media_handler_of ctx ~session ~agent);
    cd_handler = Some (cd_handler_of ctx ~session);
    classify_handler = Some (classify_handler_of ctx ~session);
    todo_enabled = Some (flag_of ctx "todo");
    full_codemode = flag_of ctx "full_codemode";
  }


(* SessionExecution.wake registry: one drain per session at a
   time, process-global. Shared by serve session.prompt and
   codemode fetch opencode:// session.prompt (fetch.ts), so an
   admitted prompt actually runs its turn. *)

(* Inbox items admitted while their session's turn is running:
   promoted (session.inbox.delivered) by the next drain. *)
let wake_pending_inbox : (string, string list) Hashtbl.t =
  Hashtbl.create 16

let wake_mutex = Mutex.create ()

(* Compaction wake: codemode fetch reads it through these hooks.
   The ctx form is installed with the other compaction hooks
   below, so a session.compact admitted through fetch inside a
   TUI/run turn wakes the same executor serve uses, not only a
   serve-registered one. *)
let compaction_wake_hook : (string -> unit) option ref = ref None
let compaction_wake_ctx_hook : (context -> string -> unit) option ref =
  ref None

(* session/title.ts: beside the first turn of an untitled root
   session, the title agent names it (small model preferred,
   primary fallback); a rename meanwhile wins. *)
let title_in_flight : (string, unit) Hashtbl.t = Hashtbl.create 16
let title_mutex = Mutex.create ()

let maybe_generate_title ctx ?(regenerate = false) ~session ~model () =
  let untitled = Session.is_exact_root_fallback session in
  let captured_title = session.Session.title in
  let first_user =
    Session.history session
    |> List.find_map (function
         | Message.User _ as message ->
             Some (Message.id message, Message.text_of message)
         | _ -> None)
  in
  match (session.Session.parentID, untitled || regenerate, first_user) with
  | None, true, Some (first_id, first_text)
    when String.trim first_text <> "" ->
      Mutex.lock title_mutex;
      let already = Hashtbl.mem title_in_flight session.Session.id in
      if not already then
        Hashtbl.replace title_in_flight session.Session.id ();
      Mutex.unlock title_mutex;
      if not already then
        ignore
          (Thread.create
             (fun () ->
               (try
                  let agent = agent_info ctx "title" in
                  let primary = model in
                  let preferred =
                    match agent.Agent.model with
                    | Some (ref : Model_ref.t) ->
                        Some
                          {
                            Message.id = ref.model_id;
                            providerID = ref.provider_id;
                            variant = ref.variant;
                          }
                    | None -> (
                        match
                          Models_catalog.small_model ctx.catalog
                            primary.Message.providerID
                        with
                        | Some (info : Models_catalog.model_info) ->
                            Some
                              {
                                Message.id = info.id;
                                providerID = info.provider_id;
                                variant = None;
                              }
                        | None -> None)
                  in
                  (* session/title.ts generate: a titled session
                     regenerates from bounded conversation history
                     and must produce a different title *)
                  let prompt =
                    match (regenerate, captured_title) with
                    | true, Some current when not untitled ->
                        let head text limit =
                          if String.length text <= limit then text
                          else String.sub text 0 limit
                        in
                        let tail text limit =
                          if String.length text <= limit then text
                          else
                            String.sub text
                              (String.length text - limit)
                              limit
                        in
                        let original =
                          "Original request:\n" ^ head first_text 2000
                        in
                        let recent =
                          Session.history session
                          |> List.filter_map (function
                               | Message.User _ as message
                                 when Message.id message <> first_id ->
                                   Some
                                     ("User: "
                                     ^ String.trim
                                         (Message.text_of message))
                               | Message.Assistant _ as message ->
                                   let text =
                                     String.trim
                                       (Message.text_of message)
                                   in
                                   if text = "" then None
                                   else Some ("Assistant: " ^ text)
                               | _ -> None)
                          |> String.concat "\n\n"
                        in
                        let framing text =
                          "Here is the conversation so far:\n\n<conversation>\n"
                          ^ text
                          ^ "\n</conversation>\n\nCurrent title: "
                          ^ current
                          ^ "\nReply with only a different title."
                        in
                        if recent = "" then framing original
                        else
                          let prefix =
                            original ^ "\n\nRecent conversation:\n"
                          in
                          let budget =
                            8000 - String.length (framing "")
                            - String.length prefix
                          in
                          framing
                            (prefix ^ tail recent (max 0 budget))
                    | _ ->
                        "Here is the first message of the conversation:\n\n<message>\n"
                        ^ first_text
                        ^ "\n</message>\n\nReply with only the title."
                  in
                  let attempt model_ref =
                    let text = Buffer.create 128 in
                    let request : Session_runner.request =
                      {
                        session_id = session.Session.id;
                        agent;
                        model = model_ref;
                        step = 1;
                        attempt = 1;
                        last_step = false;
                        system =
                          (match agent.Agent.system with
                           | Some system -> [ system ]
                           | None -> []);
                        history = [ Message.user prompt ];
                      }
                    in
                    match
                      Runner_routing.stream
                        ~on_event:(function
                          | Turn.Text_delta { text = delta; _ } ->
                              Buffer.add_string text delta
                          | _ -> ())
                        (runner_config ~tools:[] ~kind:"title" ctx) request
                    with
                    | Ok _ ->
                        Buffer.contents text
                        |> String.split_on_char '\n'
                        |> List.map String.trim
                        |> List.find_opt (fun line -> line <> "")
                    | Error _ -> None
                  in
                  let once () =
                    match preferred with
                    | Some ref when ref <> primary -> (
                        match attempt ref with
                        | Some _ as title -> title
                        | None -> attempt primary)
                    | _ -> attempt primary
                  in
                  (* The free gateway refuses a second concurrent
                     request beside the turn (429 quota shape), so
                     a failed title attempt retries after the turn
                     settles instead of giving up untitled. *)
                  (* Total-duration cap: each attempt is up to two
                     provider calls, so the delay list alone does
                     not bound how long the title thread lives. *)
                  let deadline = Unix.gettimeofday () +. 60. in
                  let rec retry delays =
                    match once () with
                    | Some _ as title -> title
                    | None -> (
                        match delays with
                        | [] -> None
                        | delay :: rest ->
                            if Unix.gettimeofday () +. delay > deadline
                            then None
                            else begin
                              Unix.sleepf delay;
                              if session.Session.title <> captured_title
                              then None
                              else retry rest
                            end)
                  in
                  let title = retry [ 5.; 10.; 20. ] in
                  match title with
                  | Some raw ->
                      let title = Message.truncate_title (String.trim raw) in
                      let still_untitled =
                        session.Session.title = captured_title
                      in
                      (* The title thread outlives the turn: only
                         write back when this exact session object
                         is still the stored one, so a deleted or
                         replaced session is not resurrected by
                         persist. *)
                      let still_stored =
                        match Session_store.get ctx.store session.Session.id with
                        | Some stored -> stored == session
                        | None -> false
                      in
                      if title <> "" && still_untitled && still_stored then begin
                        session.Session.title <- Some title;
                        Session.touch session;
                        persist_session ctx session;
                        notify_title_changed ~session_id:session.Session.id
                          ~title
                      end
                  | None -> ()
                with _ -> ());
               Mutex.lock title_mutex;
               Hashtbl.remove title_in_flight session.Session.id;
               Mutex.unlock title_mutex)
             ())
  | _ -> ()

(* Serve SSE producer (set by serve_with_events): the whole serve
   turn publishes through it (execution/status/step/text/reasoning/
   tool events on the SSE bus, publish-stream-event.ts). *)
let serve_event_producer : unit option ref = ref None

(* Plugin event.publish (tui events): also fan out to serve SSE
   subscribers when a producer is mounted; the TUI mailbox
   half is delivered by Plugin_wiring itself. *)
let () =
  (* Lite10: no serve, no SSE producer; tui event fan-out is a no-op. *)
  Plugin_wiring.set_tui_event_publisher (fun _json -> ())

(* stream_turn's result is a bare message for its many surfaces;
   the structured SessionError (type/status/retryAfterMs) parks
   here per session for the surface that settles the turn: serve
   wake records it on the idle marker, run puts it in the json
   error line, TUI/mini settle the assistant message with it,
   ACP reports it as service-failure data. *)
let last_turn_errors : (string, Message.error) Hashtbl.t = Hashtbl.create 8

let session_error (error : Message.error) : Message.error =
  let starts prefix =
    String.length error.type_ >= String.length prefix
    && String.sub error.type_ 0 (String.length prefix) = prefix
  in
  if
    starts "provider." || starts "compaction." || starts "tool."
    || List.mem error.type_ [ "unknown"; "aborted" ]
  then error
  else
    { error with type_ = Runner_provider.session_error_type error.type_ }

let stash_turn_error session_id error =
  Hashtbl.replace last_turn_errors session_id (session_error error)

let take_turn_error session_id message =
  match Hashtbl.find_opt last_turn_errors session_id with
  | Some error when error.Message.message = message ->
      Hashtbl.remove last_turn_errors session_id;
      Some error
  | _ -> None

(* runner/retry.ts decide: the session.retry plugin hook sees
   every policy decision, proposed or not, and may refuse it,
   flip it, or override the delay. Shared by step retries and
   compaction deliver() retries (compaction.ts policy input:
   agent/model are the session context's). *)
(* Snowflake force-refresh failure is fatal in the original: it
   settles the turn with the refresh message instead of retrying.
   A dedicated exception, caught at both call sites, keeps it out
   of the generic Failure channel (thread-killing failwith). *)
exception Retry_refresh_failed of string

let retry_hook_decision ctx ~session_id ~agent_id ~model ~attempt ~error
    ?body ~retry ~delay_ms () =
  (* Built-in provider retry hooks (plugin/provider/*.ts), applied
     before external session.retry plugins as in the original
     registration order: Claude Agent never replays a turn;
     ChatGPT token-sharing refusal codes in the response body are
     terminal; Google AI Plan transient 503/504 gets exactly two
     retries at 2s/4s; Google/Snowflake 401 at the first retry
     force-refreshes the saved OAuth credential and replays once
     immediately (Snowflake refresh failure is fatal in the
     original, so it propagates; Google's is swallowed). *)
  let contains haystack needle =
    let h = String.length haystack and n = String.length needle in
    let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
    n = 0 || go 0
  in
  let active_oauth integration_id method_id =
    match Credential.active_entry ctx.credentials integration_id with
    | Some ({ Credential.value = Credential.OAuth { method_id = actual; _ }; _ } as entry)
      when actual = method_id ->
        Some entry
    | _ -> None
  in
  let force_refresh _integration_id _method_id ~fatal:_ =
    (* lite: OAuth refresh is not included; the stored OAuth
       credential fails in resolved_credential_value with the lite
       message before any request is sent. *)
    false
  in
  let provider_id = model.Message.providerID in
  let retry, delay_ms =
    if provider_id = "claude-agent" then (false, delay_ms)
    else if
      provider_id = "openai"
      && Option.is_some (active_oauth "openai" "chatgpt-token-sharing")
      &&
      match body with
      | Some body ->
          List.exists (contains body)
            [
              "subscription_sharing_usage_limit_exceeded";
              "subscription_sharing_workplace_individual_usage_limit_exceeded";
              "subscription_sharing_user_not_eligible";
              "subscription_sharing_unsupported_capability";
              "subscription_sharing_route_not_supported";
              "subscription_sharing_invalid_user";
              "chatpass_v2_scope_not_authorized";
              "chatpass_v2_invalid_authorization_context";
            ]
      | None -> false
    then (false, delay_ms)
    else if
      provider_id = "google-ai-plan" && retry
      && List.mem error.Message.status [ Some 503; Some 504 ]
    then
      if attempt > 3 then (false, delay_ms)
      else (true, 2000 lsl (attempt - 2))
    else if
      provider_id = "google-ai-plan" && error.Message.status = Some 401
      && attempt = 2
      && force_refresh "google-ai-plan" "google" ~fatal:false
    then (true, 0)
    else if
      provider_id = "snowflake-cortex" && error.Message.status = Some 401
      && attempt = 2
      && Sys.getenv_opt "SNOWFLAKE_CORTEX_TOKEN" = None
      && Sys.getenv_opt "SNOWFLAKE_CORTEX_PAT" = None
      && force_refresh "snowflake-cortex" "browser" ~fatal:true
    then (true, 0)
    else (retry, delay_ms)
  in
  let proposed = if retry then Some delay_ms else None in
  match ctx.plugin_wiring with
  | Some wiring
    when Lite_stub.Plugin_wiring.has_hook_point wiring ~domain:"session"
           ~name:"retry" -> (
      let event =
        Json.Object
          [
            ("sessionID", Json.String session_id);
            ("agent", Json.String agent_id);
            ( "model",
              Session_cmd.json_of_message_json
                (Message_json.model_ref_to_json model) );
            ( "error",
              let base =
                Session_cmd.json_of_message_json
                  (Message_json.error_to_json (session_error error))
              in
              match (base, body) with
              | Json.Object fields, Some body ->
                  Json.Object
                    (fields
                    @ [
                        ( "response",
                          Json.Object [ ("body", Json.String body) ] );
                      ])
              | _ -> base );
            ("attempt", Json.Number (string_of_int attempt));
            ( "decision",
              if retry then
                Json.Object
                  [
                    ("retry", Json.Bool true);
                    ("delay", Json.Number (string_of_int delay_ms));
                  ]
              else Json.Object [ ("retry", Json.Bool false) ] );
          ]
      in
      match
        Lite_stub.Plugin_wiring.trigger wiring ~domain:"session" ~name:"retry" event
      with
      | Error _ -> proposed
      | Ok edited -> (
          match Json.find "decision" edited with
          | Some decision -> (
              match Json.find "retry" decision with
              | Some (Json.Bool false) -> None
              | Some (Json.Bool true) ->
                  Session_runner.apply_retry_hook ~delay_ms
                    (Some
                       (match Json.find "delay" decision with
                        | Some (Json.Number text) ->
                            Option.value (float_of_string_opt text)
                              ~default:(float_of_int delay_ms)
                        | _ -> float_of_int delay_ms))
              | _ -> proposed)
          | None -> proposed))
  | _ -> proposed

(* Copilot Auto model resolution (github-copilot.ts
   experimental.model.resolve + route): the Auto pseudo-model is
   replaced by the router's pick for this session, cached until the
   session token nears expiry, compaction, a tier change or an
   account change. Without discovery the model is left alone. *)
let resolve_copilot_auto ctx ~session (model : Message.model_ref) =
  if model.providerID <> "github-copilot" || model.id <> "auto" then
    Ok model
  else
    match !copilot_discovered with
    | None -> Ok model
    | Some (root, token, remotes, known_tiers) -> (
        let tier =
          match model.variant with
          | None | Some "default" -> None
          | Some variant -> Some variant
        in
        match
          Subscription_models.Copilot_auto.tier_error ~tier ~known_tiers
        with
        | Some error -> Error error
        | None ->
            let now_ms = Unix.gettimeofday () *. 1000. in
            let cached =
              Subscription_models.Copilot_auto.get session.Session.id
            in
            let usable =
              Option.bind cached
                (Subscription_models.Copilot_auto.usable ~now_ms
                   ~account:token ~tier)
            in
            let route_result =
              match usable with
              | Some route when not route.reroute -> Ok route
              | _ ->
                  let last_user =
                    Session.history session
                    |> List.rev
                    |> List.find_map (function
                         | Message.User _ as message -> Some message
                         | _ -> None)
                  in
                  let prompt =
                    Option.fold last_user ~none:"" ~some:Message.text_of
                  in
                  let has_image =
                    match last_user with
                    | Some (Message.User user) ->
                        Option.value user.files ~default:[]
                        |> List.exists (fun file ->
                               match file with
                               | Message.Object fields -> (
                                   match List.assoc_opt "mime" fields with
                                   | Some (Message.String mime) ->
                                       String.length mime >= 6
                                       && String.sub mime 0 6 = "image/"
                                   | _ -> false)
                               | _ -> false)
                    | _ -> false
                  in
                  let body =
                    Subscription_models.Copilot_auto.request_body ~prompt
                      ~has_image ~tier
                  in
                  let headers =
                    [
                      ("authorization", "Bearer " ^ token);
                      ("user-agent", user_agent ());
                      ( "x-github-api-version",
                        Subscription_models.Copilot.api_version );
                      ("content-type", "application/json");
                    ]
                  in
                  let picked =
                    let curl_argv _config =
                      [ "curl"; "-fsSL"; "--max-time"; "5"; "-X"; "POST" ]
                      @ List.concat_map
                          (fun (name, value) ->
                            [ "-H"; name ^ ": " ^ value ])
                          headers
                      @ [ "--data-binary"; Json.to_string body; root ^ "/auto" ]
                    in
                    match
                      Http_engine.request ~method_:"POST"
                        ~url:(root ^ "/auto") ~headers
                        ~body:(Some (Json.to_string body)) ~redirects:0
                        ~curl_argv
                        ~deadline:(Unix.gettimeofday () +. 5.0)
                        ()
                    with
                    | Error _ -> None
                    | Ok collected -> (
                        let text =
                          match collected.engine with
                          | Sqrequest.Curl -> collected.raw
                          | Sqrequest.Sqrequest _ -> (
                              match Http_engine.split_head collected.raw with
                              | Some (code, _headers, body)
                                when code >= 200 && code < 300 ->
                                  body
                              | _ -> "")
                        in
                        match collected.status with
                        | Unix.WEXITED 0 -> (
                            match Json.parse text with
                            | Ok json ->
                                Subscription_models.Copilot_auto
                                .decode_picked json
                            | Error _ -> None)
                        | _ -> None)
                  in
                  Subscription_models.Copilot_auto.decide ~now_ms
                    ~account:token ~tier ~previous:usable ~picked
                    ~available:
                      (List.map
                         (fun (r : Subscription_models.Copilot.remote) -> r.id)
                         remotes)
                    ~remotes
            in
            match route_result with
            | Error _ as error -> error
            | Ok route ->
                Subscription_models.Copilot_auto.put ~now_ms
                  session.Session.id route;
                ignore ctx;
                Ok
                  {
                    Message.id = route.model;
                    providerID = "github-copilot";
                    variant = None;
                  })

(* Plugin-registered tools for this context's model surface
   (tool.ts transform): lite has no plugin host, so the surface
   and prompt shape stay plugin-free identical. *)
let plugin_surface_tools _ctx = []

let rec stream_turn ?ask ?on_retry ?(settle_final = false) ctx ~session
    ~agent_id ~model ~emit =
  (* One drain per session: a concurrent turn for the same
     session (background-child notice resume, goal synthetic,
     second surface) coalesces into the active drain instead of
     running a second turn over a divergent history snapshot.
     The admitted message is already in the session and the
     active drain reloads history each step, so it is seen, not
     lost. Re-entry on the owning thread (wake drain already
     registered) runs as before and does not finish the drain. *)
  let claim = Session_execution.claim_drain session.Session.id in
  if claim = Session_execution.Busy then Ok ()
  else
    (* Transport-level interrupt: the streaming read polls this
       check every 50ms and aborts the response, so serve/ACP/
       run interrupts land mid-stream, not only at step
       boundaries (the TUI registers its own flag; chain it). *)
    let previous_interrupt_check = Provider_transport.interrupt_check () in
    Provider_transport.set_interrupt_check
      (Some
         (fun () ->
           Session_execution.is_interrupted session.Session.id
           ||
           match previous_interrupt_check with
           | Some check -> check ()
           | None -> false));
    Fun.protect
      ~finally:(fun () ->
        Provider_transport.set_interrupt_check previous_interrupt_check;
        if claim = Session_execution.Owned then
          Session_execution.finish_drain session.Session.id)
      (fun () ->
        (* Identity: id-keyed lookups during the turn (compaction,
           goal, subagent) must resolve to this live object, the
           one carrying the admitted prompt -- not a store copy
           reloaded from DB. *)
        (match Session_store.get ctx.store session.Session.id with
         | Some recorded when recorded == session -> ()
         | _ -> ignore (Session_store.put ctx.store session));
        (* Admitted inbox items (background notices, resume:false
           prompts) land in history before the turn reads it. *)
        session.Session.time_busy <- Some (Message.now_ms ());
        if Session_deep.promote_inbox ~reach:`Input ctx.deep session > 0 then
          persist_session ctx session;
        (* cxu save call limit: turn-boundary trigger before
           the first model call of the turn (in-place
           compaction, optional upstream id rotation; the
           queued/steer inbox is untouched and this turn's
           prompt rides the kept tail). *)
        Option.iter
          (fun boundary -> boundary ctx session model)
          !save_limit_turn_hook;
        maybe_generate_title ctx ~session ~model ();
        let emit =
          match (!acp_child_emit_hook, acp_child_of ctx session) with
          | Some hook, Some (root_session_id, child) -> (
              match
                hook ~root_session_id child
                  ~cwd:session.Session.location.directory
              with
              | Some child_emit -> child_emit
              | None -> emit)
          | _ -> emit
        in
        (* Goal watchdog: execution events arm/disarm the wait
           timer and pause on failure; a child turn touches the
           parent goal's timer. *)
        let goal_event event =
          match goal_of ctx with
          | Some goal ->
              Goal_wire.on_event goal ~session_id:session.Session.id event
          | None -> ()
        in
        goal_event `Execution_started;
        goal_event `Step_started;
        (* Callers that do not fold events themselves (subagent
           child, notice resume) ask the turn to settle its final
           assistant into its own session; otherwise the child's
           answer never lands in child history and its events
           pollute the parent fold. *)
        let collected = ref [] in
        let emit event =
          if settle_final then collected := event :: !collected;
          emit event
        in
        let result =
          match resolve_copilot_auto ctx ~session model with
          | Error error -> Error error
          | Ok model ->
              stream_turn_depth ?ask ?on_retry ctx ~depth:0
                ~overflow_recovered:false ~session ~agent_id ~model ~emit
        in
        (match result with
         | (Ok () | Error "Step interrupted") when settle_final -> (
             match Turn.complete (Turn.fold (List.rev !collected)) with
             | Ok turn when turn.Turn.content <> [] ->
                 ignore
                   (Session.add_message session
                      (Message.assistant ~agent:agent_id ~model
                         ?error:
                           (match result with
                            | Error _ ->
                                Some
                                  {
                                    Message.type_ = "aborted";
                                    message = "Step interrupted";
                                    status = None;
                                    retryAfterMs = None; response_body = None;
                                  }
                            | Ok () -> None)
                         ?time_first_token:turn.Turn.time_first_token
                         ?time_streamed:turn.Turn.time_streamed
                         ~time_completed:(Message.now_ms ())
                         ~finish:
                           (Turn.finish_reason_to_string
                              turn.Turn.finish.reason)
                         ~tokens:turn.Turn.tokens turn.Turn.content));
                 persist_session ctx session
             | _ -> ())
         | _ -> ());
        goal_event `Step_ended;
        (match result with
         | Ok () -> goal_event `Execution_succeeded
         | Error _
           when Session_execution.is_interrupted session.Session.id ->
             goal_event (`Execution_interrupted "user")
         | Error message -> goal_event (`Execution_failed message));
        result)

(* Wake a session for an admitted prompt: run its turn beside the
   caller. A prompt admitted to the session whose turn is already
   running (codemode fetch from inside that turn) coalesces into
   the active drain, which reloads history each step. *)
and wake_session ctx ?current_session_id session_id =
  wake_session_ids ctx ?current_session_id ~inbox_ids:[] session_id

and wake_session_ids ctx ?current_session_id ~inbox_ids session_id =
  if current_session_id = Some session_id && inbox_ids = [] then ()
  else (
    let already = not (Session_execution.begin_drain session_id) in
    if already then begin
      Mutex.lock wake_mutex;
      let pending =
        Option.value (Hashtbl.find_opt wake_pending_inbox session_id)
          ~default:[]
      in
      Hashtbl.replace wake_pending_inbox session_id
        (pending @ if inbox_ids = [] then [ "" ] else inbox_ids);
      Mutex.unlock wake_mutex
    end;
    if not already then
      ignore
        (Thread.create
           (fun () ->
             let drain_continue = ref false in
             (try
                match Session_store.get ctx.store session_id with
                | None -> ()
                | Some session ->
                    let agent_id =
                      Option.value session.Session.agent
                        ~default:(default_agent_id ctx)
                    in
                    let model =
                      Option.value session.Session.model
                        ~default:
                          (Option.value (default_model_ref ctx)
                             ~default:empty_model_ref)
                    in
                    let events = ref [] in
                    (* assistantMessageID is known at step start in
                       the original; pre-generate it so the bus
                       frames name the message that settles below.
                       Later steps rotate it in the publisher. *)
                    let assistant_message_id = Message.create_id () in
                    let publisher = None
                    in
                    let acp_emit =
                      match !acp_wake_emit_hook with
                      | Some hook ->
                          hook ~session_id
                            ~cwd:session.Session.location.directory
                      | None -> None
                    in
                    let emit event =
                      events := event :: !events;
                      Option.iter (fun emit -> emit event) acp_emit;
                      ignore (publisher, event)
                    in
                    (match
                       stream_turn
                         ~ask:
                           (match !acp_ask_hook with
                            | Some ask -> ask
                            | None -> Permission.wait_reply)
                         ctx ~session ~agent_id ~model ~emit
                     with
                     | Ok () -> (
                         match
                           Turn.complete (Turn.fold (List.rev !events))
                         with
                         | Ok turn ->
                             let settled_snapshot, settled_raw_finish,
                                 settled_cost, settled_credential =
                               (None, None, None, None)
                             in
                             ignore
                               (Session.add_message session
                                  (Message.assistant
                                     ?time_first_token:turn.time_first_token
                                     ?time_streamed:turn.time_streamed
                                     ~id:assistant_message_id
                                     ~agent:agent_id ~model
                                     ~time_completed:(Message.now_ms ())
                                     ~finish:
                                       (Turn.finish_reason_to_string
                                          turn.finish.reason)
                                     ?snapshot:settled_snapshot
                                     ?rawFinish:settled_raw_finish
                                     ?cost:settled_cost
                                     ?credentialID:settled_credential
                                     ~tokens:turn.tokens turn.content));
                             (* SessionMessageIdle: the execution
                                end records the idle marker after
                                the assistant message (failure does
                                the same in record_turn_failure);
                                run's poll and finalError read it.
                                Input still waiting in the inbox
                                (queue, or a steer admitted after
                                the last step boundary) means the
                                drain continues with another turn,
                                so no idle marker yet. *)
                             if
                               Session_deep.has_pending_input ctx.deep
                                 session_id
                             then drain_continue := true
                             else begin
                               let idle_message =
                                 Message.idle "succeeded"
                               in
                               ignore
                                 (Session.add_message session
                                    idle_message);
                               Session_view.apply_execution session
                                 ~now:(Message.time_created idle_message)
                                 ~outcome:"succeeded" ~reason:"user"
                             end
                         | Error message ->
                             Session.record_turn_failure
                               ~agent:agent_id ~model session message)
                     | Error message ->
                         let typed_error =
                           take_turn_error session_id message
                         in
                         Session.record_turn_failure ~agent:agent_id ~model
                           ?error:typed_error session message);
                    persist_session ctx session
              with _ -> ());
             Session_execution.finish_drain session_id;
             Mutex.lock wake_mutex;
             let pending =
               Option.value
                 (Hashtbl.find_opt wake_pending_inbox session_id)
                 ~default:[]
             in
             Hashtbl.remove wake_pending_inbox session_id;
             Mutex.unlock wake_mutex;
             (* Drain loop: queued input (admitted resume:false,
                or queue delivery behind this turn) runs next, one
                queued item per turn; a failed turn leaves it
                parked because has_pending_input alone does not
                distinguish -- the pending wake list or a fresh
                admission is what re-wakes after failure. Success
                is tracked by the idle marker: no idle marker and
                input waiting means continue. *)
             let continue_drain = !drain_continue in
             if pending <> [] || continue_drain then
               wake_session_ids ctx ~inbox_ids:pending session_id)
           ()))

(* Code Mode execute host for this session: real agent()/llm() over
   child sessions (Codemode_agents_wire) and background-job notice
   delivery into the session, resuming it for another turn. *)
and ensure_codemode ?ask:_ ?saved:_ ctx (session : Session.t)
    ~agent_id:_ ~(model : Message.model_ref) ~emit:_ =
  ignore model;
  let flags =
    Server_seed.resolve_flags ~channel:app_channel ctx.config_entries
  in
  let flag key =
    match List.assoc_opt key flags with
    | Some state -> state.Server_seed.enabled
    | None -> false
  in
  let mode : Codemode.mode =
    {
      full = flag "full_codemode";
      agents = flag "codemode_agents";
      repl = flag "codemode_repl";
      subagent = session.parentID <> None;
    }
  in
  let wait =
    mode.full && flag "codemode_wait" && not (flag "subagent_join")
  in
  (mode, wait)

and stream_turn_depth ?ask ?on_retry ctx ~depth ~overflow_recovered ~session
    ~agent_id ~model ~emit =
  (* advanceToStep boundary: a compaction control admitted since
     the last step owns this boundary before the model runs. *)
  Option.iter
    (fun boundary -> boundary ctx session.Session.id)
    !compaction_boundary_hook;
  (* resume(): a ready idle summary is taken before promoting
     the next prompt; the history load below picks it up. *)
  ignore
    (Option.fold !compaction_resume_hook ~none:false
       ~some:(fun resume -> resume ctx session.Session.id));
  (* runStep auto check: compact when due before the step; a
     failed auto compaction fails the step, a completed one is
     picked up by the history load below. *)
  match
    Option.fold !compaction_auto_hook ~none:(Ok ())
      ~some:(fun auto -> auto ctx session.Session.id)
  with
  | Error error ->
      stash_turn_error session.Session.id error;
      Error error.Message.message
  | Ok () ->
  (* precompute: near the ceiling a background summary starts
     before the step runs. *)
  Option.iter
    (fun precompute -> precompute ctx session.Session.id None)
    !compaction_precompute_hook;
  let ask_fn =
    Option.value ask
      ~default:(fun request ->
        Permission.noninteractive_reply ~auto:false request)
  in
  let saved = ref (permission_saved_load ctx session) in
  let mode, wait =
    ensure_codemode ~ask:ask_fn ~saved ctx session ~agent_id ~model
      ~emit
  in
  let agent = agent_info ctx agent_id in
  (* Tool.snapshot definitions for this session: execute appended
     unless policy denies it; structured_output only for a schema
     agent() child (codemode_agents plugin context hook). *)
  let flags =
    Server_seed.resolve_flags ~channel:app_channel ctx.config_entries
  in
  let flag key =
    match List.assoc_opt key flags with
    | Some state -> state.Server_seed.enabled
    | None -> false
  in
  let policy = policy_of agent session in
  let simulated_snapshot, simulated_tools = simulated_tools_snapshot () in
  let tools =
    Runner_provider.model_tools ~mode ~wait ~simulated:simulated_tools
      ?model:
        (if model.Message.id = "" then None
         else
           (* model-policy.ts usesPatch reads the catalog model's id
              and modelID; fall back to the selected ref's id. *)
           match
             Models_catalog.find_model ctx.catalog model.providerID
               model.id
           with
           | Some info -> Some (info.id, info.model_id)
           | None -> Some (model.id, model.id))
      ~todo_enabled:(List.mem "todowrite" (gated_tools_of ctx).Flag_service.registered)
      ~websearch:(websearch_available ctx)
      ~env_secrets:(flag "env_secrets")
      ~subagent_join:(flag "subagent_join")
      ~subagent_description:
        (Tool_task.Subagent.available_description ~registry:ctx.agents
           ~selected:agent
           (Tool_task.Subagent.description ~wait
              ~join:(flag "subagent_join") ()))
      ~delegate:
        (not (Permission.is_action_denied policy "subagent")
        && Tool_task.Subagent.depth_reached ~store:ctx.store
             ~limit:(subagent_depth_limit ctx) session
           = None)
      ~denied_actions:
        (List.filter
           (Permission.is_action_denied policy)
           (List.map
              (fun (d : Tool_loop.definition) -> d.permission_action)
              (Tool_loop.registry
              @ List.map fst (plugin_surface_tools ctx))))
      ~plugin_tools:(plugin_surface_tools ctx)
      ?structured_schema:
None
      ~gates:(namespace_gates ~session_id:session.Session.id ctx)
      ~artifact_description:
        (artifact_description_of ctx)
      ~execute_denied:
        (Permission.is_action_denied
           (policy_of agent session)
           "execute")
      ~image:(media_available ctx "image")
      ~video:(media_available ctx "video")
      ~machines:(flag "machines")
      ~decision:(media_models ctx "decision" <> [])
      ~codemode_shell_timeout:(flag "codemode_shell_timeout")
      ~shell_name:
        (Platform.Shell.name
           (Platform.Shell.resolve_service ctx.config_wire.Config_wire.shell
              Platform.Shell.Compat))
      (* environment.local / local id: a workspace sandbox session
         (workspaceID set) registers neither move/worktree/
         cross-session nor machine/automation. *)
      ~local:(session.Session.location.workspaceID = None)
      ~local_id:(session.Session.location.workspaceID = None)
      ()
  in
  (* Plugin frontend only: dialogue tools the live frontend
     renderer injects for its session. [None] on every occ
     surface and for subagent children. *)
  let frontend_context = frontend_context_of session.Session.id in
  let tools =
    match frontend_context with
    | Some context -> tools @ context.definitions
    | None -> tools
  in
  (* tool.ts DirectOffers: the unlisted-tool resolver may reach a
     registry tool outside the execute inventory only while this
     request offers it direct. *)
  (* History is loaded fresh at every step (advanceToStep), not
     snapshotted at turn start: messages admitted mid-turn (steer
     prompt, background-child notice, goal synthetic, a landed
     compaction checkpoint) must reach the next step, and the
     intermediate assistant settled below is already in the
     session, so it appears exactly once. A snapshot made the
     model answer without the newest instruction. *)
  let load_history_count () =
    let promoted = Session_deep.promote_inbox ctx.deep session in
    (* runner/llm.ts loadContext: mode.repl + needsEmptyNotice +
       repl.isEmpty publishes the repl-reset synthetic once and
       reloads history with it. *)
    (* Window first, then the goal reminder: inserting the
       reminder into the full history put it before the
       compaction checkpoint, where the downstream window
       cut it -- after compaction the model forgot the goal. *)
    let windowed = Compaction.window_history (Session.history session) in
    ( (match goal_of ctx with
       | Some goal ->
           Goal_wire.context goal ~session_id:session.Session.id windowed
       | None -> windowed),
      promoted )
  in
  let load_history () = fst (load_history_count ()) in
  (* Multi-step tool loop (runner/llm.ts): each provider step's
     tool calls settle through Tool_loop (permission asks go to
     the surface [ask]: TUI footer, run noninteractive, serve
     pending reply), settled results emit as tool-result events
     and feed the next step's history until no continuation.
     Without this the turn ended at the first tool call and the
     UI sat on the running tool row forever. *)
  let hooks =
    tool_hooks_of ctx ~session ~agent ~emit
      ~run_child:(fun child ->
        stream_turn ~ask:ask_fn ~settle_final:true ctx ~session:child
          ~agent_id:
            (Option.value child.Session.agent ~default:"general")
          ~model:
            (Option.value child.Session.model ~default:empty_model_ref)
          ~emit:(fun _ -> ()))
      ~ask:ask_fn ~saved
      ~on_save:(permission_saved_persist ctx session) ()
  in
  let system =
    system_parts_for ~directory:(session_directory session) ~session ctx agent
  in
  (* Frontend instruction injection is prompt rewriting too:
     forbidden for the same free-gateway reason (Prompt_guard).
     Dialogue tools may still be injected; instructions may not. *)
  let system =
    match frontend_context with
    | Some { instruction = Some _; _ } ->
        failwith Prompt_guard.error_message
    | _ -> system
  in
  (* Whether the attempt that just failed had produced output;
     overflow recovery is barred once it has (step.ts). *)
  let last_attempt_output = ref false in
  let rec step_loop ?(boundary = false) step =
    (* A continuation entry means the previous step just settled
       into history (tool continuation, length/empty-stop rerun).
       Emit Step_start at the boundary, not lazily with the next
       provider event: the surface fold still holds the settled
       step, and until it resets the transcript paints history
       plus the same step again as the live tail -- the duplicate
       block that lingered for the whole next-step TTFT and then
       vanished (ghost duplicate, user screenshot 2026-12-24).
       The original creates the next step's assistant message at
       step start, so the boundary is its step-start point; the
       first step stays lazy so a model-resolution failure prints
       no header. *)
    if boundary then emit (Turn.Step_start { index = step });
    (* Step boundary after the first: a compaction control
       admitted during the previous step, and the auto check,
       own this boundary before the model runs again. *)
    let boundary_error =
      if Session_execution.is_interrupted session.Session.id then
        Some
          {
            Message.type_ = "aborted";
            message = "Step interrupted";
            status = None;
            retryAfterMs = None; response_body = None;
          }
      else if step = 1 then None
      else begin
        Option.iter
          (fun boundary -> boundary ctx session.Session.id)
          !compaction_boundary_hook;
        match
          Option.fold !compaction_auto_hook ~none:(Ok ())
            ~some:(fun auto -> auto ctx session.Session.id)
        with
        | Ok () -> None
        | Error error -> Some error
      end
    in
    match boundary_error with
    | Some error ->
        stash_turn_error session.Session.id error;
        Error (Session_runner.provider_error error)
    | None ->
    (* runner/llm.ts recordStep: the session.experimental.step hook
       runs before each model step, ahead of the input that step
       delivers (load_history_count promotes it below), and its
       messages are recorded straight into history as synthetic
       messages -- they skip the inbox, so they never wake the
       session or count as a prompt, and are hidden from transcripts
       unless described. [first] is the first step since new input
       started work after idle (step 1 of this turn; a steer batch
       resets the allowance below without making its step first, as
       in the original). The boundary auto-compaction above already
       ran, so this also covers the original's repeat after an
       in-step compaction. The goal reminder keeps riding
       session/context (Goal_wire.context in load_history_count);
       this hook is for external plugins. A hook failure keeps the
       step running with no messages (only tool execute.before may
       fail a call). *)
    (match ctx.plugin_wiring with
     | Some wiring
       when Lite_stub.Plugin_wiring.has_hook_point wiring ~domain:"session"
              ~name:"experimental.step" -> (
         let event =
           Json.Object
             ([
                ("sessionID", Json.String session.Session.id);
                ("first", Json.Bool (step = 1));
                ("messages", Json.Array []);
              ]
             (* generic: child sessions (subagent/swarm worker)
                name their parent so per-conversation plugins
                can tell a worker step from a main-session step *)
             @
             match session.Session.parentID with
             | Some parent -> [ ("parentID", Json.String parent) ]
             | None -> [])
         in
         match
           Lite_stub.Plugin_wiring.trigger wiring ~domain:"session"
             ~name:"experimental.step" event
         with
         | Error _ -> ()
         | Ok edited ->
             let recorded = Lite_stub.Plugin_wiring.step_messages edited in
             if recorded <> [] then begin
               List.iter
                 (fun message ->
                   ignore (Session.add_message session message))
                 recorded;
               persist_session ctx session
             end)
     | _ -> ());
    let history, promoted = load_history_count () in
    (* runner/llm.ts: promoting new input resets the step
       allowance (a steer batch resets it once). *)
    let step = if promoted > 0 && step > 1 then 1 else step in
    let last_step =
      match agent.Agent.steps with
      | Some max -> step >= max
      | None -> false
    in
    (* A frontend switch_model action lands on the session
       during a step; the next step of the same turn already
       uses the new model. *)
    let model =
      match frontend_context with
      | Some _ -> Option.value session.Session.model ~default:model
      | None -> model
    in
    let request : Session_runner.request =
      {
        session_id = session.Session.id;
        agent;
        model;
        step;
        attempt = 1;
        last_step;
        system;
        history =
          (if last_step then
             history
             @ [
                 Message.assistant_text ~agent:agent_id ~model
                   (match None with
                    | Some _ ->
                        "This is your last step: only structured_output \
                         will run. Call structured_output now with your \
                         result."
                    | None -> Tool_loop.max_steps_prompt);
               ]
           else history);
      }
    in
    let events = ref [] in
    (* Step_start is emitted lazily with the first provider event
       on the first step: a model that fails resolution (unknown
       provider/model) errors before any step starts, so run
       prints no "> agent · model" header for it, matching the
       original.  Continuation entries already emitted it at the
       boundary above. *)
    let step_started = ref boundary in
    let output_started = ref false in
    let emit_step event =
      (match event with
       | Turn.Text_start _ | Turn.Reasoning_start _
       | Turn.Tool_input_start _ | Turn.Tool_input_error _
       | Turn.Tool_call _ ->
           output_started := true
       | _ -> ());
      if not !step_started then begin
        step_started := true;
        emit (Turn.Step_start { index = step })
      end;
      events := event :: !events;
      emit event
    in
    (* runner/{step,retry}.ts: a retryable provider failure
       retries the step, RetryScheduled published before the
       wait. Before any output the same assistant message carries
       the retry; after output the partial assistant settles as
       failed and a fresh assistant takes the next attempt over
       history including the failed message. The session.retry
       plugin hook may refuse or override the delay
       (retry.ts decide). *)
    let retry_state : Session_runner.retry_state =
      Session_runner.fresh_retry_state ()
    in
    let retry_hook_decision ~attempt ~error ?body ~retry ~delay_ms () =
      retry_hook_decision ctx ~session_id:session.Session.id ~agent_id
        ~model ~attempt ~error ?body ~retry ~delay_ms ()
    in
    let rec attempt_loop attempt history =
      events := [];
      output_started := false;
      match
        (match
           (try
              Runner_routing.stream ~on_event:emit_step
                (runner_config ~session ~tools ctx)
                { request with attempt; history }
            with Provider_transport.Interrupted_stream ->
              Error
                (Session_runner.provider_error
                   {
                     Message.type_ = "aborted";
                     message = "Step interrupted";
                     status = None;
                     retryAfterMs = None; response_body = None;
                   }))
         with
         | Error _ as error -> error
         | Ok _ as ok -> (
             (* step.ts: a stream that ends without a terminal
                finish (or with an unknown finish) is an
                incomplete-stream provider failure inside the
                retry loop, not a success the caller settles
                unretried. Content-filter keeps its settle path
                below. *)
             match Turn.complete (Turn.fold (List.rev !events)) with
             | Error message ->
                 Error
                   (Session_runner.provider_error ~retryable:true
                      {
                        Message.type_ = "incomplete-stream";
                        message;
                        status = None;
                        retryAfterMs = None; response_body = None;
                      })
             | Ok turn when turn.finish.reason = Turn.Unknown ->
                 Error
                   (Session_runner.provider_error ~retryable:true
                      {
                        Message.type_ = "incomplete-stream";
                        message =
                          "The provider response ended with an unknown \
                           finish reason.";
                        status = None;
                        retryAfterMs = None; response_body = None;
                      })
             | Ok _ -> ok))
      with
      | Error error -> (
          last_attempt_output := !output_started;
          (* step.ts: retry proposed when retryable, or after
             output on an interrupted stream; context-overflow /
             payload / media failures never reach the hook. Every
             other failure advances the policy schedule and reaches
             the hook, which may flip an unproposed decision. *)
          let proposed =
            error.Session_runner.retryable
            || (!output_started
               && error.Session_runner.error.type_ = "incomplete-stream")
          in
          let excluded =
            List.mem error.Session_runner.error.type_
              [
                "context-overflow";
                "payload-too-large";
                "media-limit";
                "aborted";
              ]
          in
          if excluded then Error error
          else
            match
              Session_runner.retry_policy_decision retry_state
                { error with Session_runner.retryable = proposed }
            with
            | None -> Error error
            | Some decision -> (
                match
                  retry_hook_decision ~attempt:(attempt + 1)
                    ~error:error.Session_runner.error ?body:error.body
                    ~retry:decision.Session_runner.retry
                    ~delay_ms:decision.Session_runner.delay_ms ()
                with
                | exception Retry_refresh_failed message ->
                    Error
                      (Session_runner.provider_error
                         {
                           Message.type_ = "provider.auth";
                           message;
                           status = error.Session_runner.error.status;
                           retryAfterMs = None; response_body = None;
                         })
                | None -> Error error
                | Some delay_ms ->
                    let fresh_assistant = !output_started in
                    let history =
                      if fresh_assistant then begin
                        (* Settle the partial assistant as failed;
                           the surface fold splits on the
                           Step_finish/Step_start pair below. *)
                        let partial =
                          Message.assistant ~agent:agent_id ~model
                            ~time_completed:(Message.now_ms ())
                            ~finish:"error"
                            ~error:(session_error error.error)
                            (Message.fail_unsettled_tools
                               (Turn.content
                                  (Turn.fold (List.rev !events))))
                        in
                        ignore (Session.add_message session partial);
                        persist_session ctx session;
                        emit
                          (Turn.Step_finish
                             {
                               index = step;
                               finish =
                                 {
                                   Turn.reason = Turn.Error;
                                   detail =
                                     Some error.Session_runner.error.message;
                                   raw = None;
                                 };
                               usage = None;
                               native = None;
                             });
                        load_history ()
                      end
                      else history
                    in
                    Option.iter
                      (fun on_retry ->
                        on_retry ~attempt:(attempt + 1) ~delay_ms
                          ~error:(session_error error.error)
                          ~fresh_assistant)
                      on_retry;
                    (* Fresh-assistant retry: the partial step just
                       settled into history; start the fresh step
                       now (after on_retry rotated the publisher
                       assistant) so the surface fold resets before
                       the retry wait, instead of painting the
                       partial twice for the whole delay. *)
                    if fresh_assistant then begin
                      emit (Turn.Step_start { index = step });
                      step_started := true
                    end;
                    (* runner/llm.ts Retry wait: an interrupt during
                       the wait settles the step instead of running
                       the next attempt (a retry-after can be
                       minutes). *)
                    let rec wait remaining_ms =
                      if Session_execution.is_interrupted session.Session.id
                      then false
                      else if remaining_ms <= 0 then true
                      else begin
                        Thread.delay
                          (float_of_int (min 50 remaining_ms) /. 1000.);
                        wait (remaining_ms - 50)
                      end
                    in
                    if wait delay_ms then
                      attempt_loop (attempt + 1) history
                    else
                      Error
                        (Session_runner.provider_error
                           {
                             Message.type_ = "aborted";
                             message = "Step interrupted";
                             status = None;
                             retryAfterMs = None; response_body = None;
                           })))
      | result -> result
    in
    (* cxu save call limit counting: one count per chat
       step (one provider call; step retries not recounted),
       per session per model. *)
    save_limit_count_call ctx ~session_id:session.Session.id ~model;
    match attempt_loop 1 history with
    | Error _ as error -> error
    | Ok _ -> (
        match Turn.complete (Turn.fold (List.rev !events)) with
        | Error message ->
            (* step.ts: no terminal finish is an incomplete-stream
               provider failure, never a silent success. *)
            Error
              (Session_runner.provider_error ~retryable:true
                 {
                   Message.type_ = "incomplete-stream";
                   message;
                   status = None;
                   retryAfterMs = None; response_body = None;
                 })
        | Ok turn
          when turn.finish.reason = Turn.Content_filter
               || turn.finish.reason = Turn.Unknown ->
            (* step.ts: content-filter / unknown finish never run
               tools; unsettled calls settle interrupted and the
               step fails (unknown is incomplete-stream). *)
            let error : Message.error =
              if turn.finish.reason = Turn.Content_filter then
                {
                  type_ = "provider.content-filter";
                  message =
                    Option.value turn.finish.detail
                      ~default:"The provider response was filtered.";
                  status = None;
                  retryAfterMs = None; response_body = None;
                }
              else
                {
                  type_ = "incomplete-stream";
                  message =
                    "The provider response ended with an unknown finish \
                     reason.";
                  status = None;
                  retryAfterMs = None; response_body = None;
                }
            in
            ignore
              (Session.add_message session
                 (Message.assistant ~agent:agent_id ~model
                    ~time_completed:(Message.now_ms ()) ~finish:"error"
                    ~error:(session_error error)
                    (Message.fail_unsettled_tools turn.content)));
            persist_session ctx session;
            Error
              (Session_runner.provider_error
                 ~retryable:(turn.finish.reason = Turn.Unknown)
                 error)
        | Ok turn ->
            let structured : unit option = None in
            (* session.tool.progress: publish to the surface and
               keep the last metadata per call, so a failure
               settles with the progress snapshot merged under its
               own metadata (publish-stream-event failureSnapshot). *)
            let progress_by_id = Hashtbl.create 8 in
            let progress_mutex = Mutex.create () in
            (* Pre-allocated step message id: tool authorization
               context and the video recovery target name the
               assistant message the calls land in. *)
            let message_id = Message.create_id () in
            let context =
              Tool_loop.make_context ~message_id
                ~cwd:(session_cwd_directory session)
                ~location:(session_directory session)
                ~project_directory:
                  (System_prompt.project_directory
                     (session_directory session))
                ~subagent_join:(flag "subagent_join")
                ~codemode_shell_timeout:(flag "codemode_shell_timeout")
                ~wait_offered:wait
                ~session_id:session.Session.id
                ~permission_scope:(project_id_of (session_directory session))
                ~policy:
                  (policy_of agent session)
                ~managed_fn:(fun () ->
                  Managed_policy.statements_of_entries ctx.config_entries)
                ~saved ~ask:ask_fn ~last_step ~formatter:ctx.formatter
                ~on_save:(permission_saved_persist ctx session)
                ~progress:(fun ~id metadata ->
                  Mutex.lock progress_mutex;
                  Hashtbl.replace progress_by_id id metadata;
                  Mutex.unlock progress_mutex;
                  emit (Turn.Tool_progress { id; metadata }))
                ?question_ask:hooks.question_ask
                ?subagent_handler:hooks.subagent_handler
                ?websearch_handler:hooks.websearch_handler
                ?skill_resolve:hooks.skill_resolve
                ?instruction_discover:hooks.instruction_discover
                ?wait_handler:hooks.wait_handler
                ?cancel_handler:hooks.cancel_handler
                ?env_secret_handler:hooks.env_secret_handler
                ?shell_env:hooks.shell_env ?redactor:hooks.redactor
                ?namespace_handler:hooks.namespace_handler
                ?media_handler:hooks.media_handler
                ?cd_handler:hooks.cd_handler
                ?classify_handler:hooks.classify_handler
                ~todo_enabled:(flag_of ctx "todo")
                ~full_codemode:(flag_of ctx "full_codemode")
                ~tool_output:ctx.config_wire.Config_wire.tool_output
                ~shell_select:ctx.config_wire.Config_wire.shell
                ~agent_id:agent.Agent.id
                ~home:(Platform.Paths.current ()).home
                ~simulated_tools:
                  (simulated_permission_list simulated_tools)
                ?simulated_handler:
                  (simulated_handler_of simulated_snapshot
                     ~session_id:session.Session.id ~agent_id
                     ~message_id:""
                     ~progress:(fun metadata ->
                       emit
                         (Turn.Tool_progress
                            { id = "simulated"; metadata })))
                ~extra_tools:
                  (match frontend_context with
                   | Some context ->
                       List.map
                         (fun (tool : Provider_openai.tool) -> tool.name)
                         context.definitions
                   | None -> [])
                ?extra_handler:
                  (Option.map
                     (fun context -> context.handler)
                     frontend_context)
                ?ends_turn_tool:
                  (Option.map (fun _ -> "structured_output") structured)
                ?structured_output:
                  (Option.map
                     (fun _ _input ->
                       Error
                         (Lite_stub.unavailable
                            "structured_output (Code Mode agents)"))
                     structured)
                ()
            in
            active_tool_message_id := Some message_id;
            let result =
              Fun.protect
                ~finally:(fun () -> active_tool_message_id := None)
                (fun () ->
                  (* tool.ts snapshot.execute: plugin tools and
                     execute.before/after hooks wrap every direct
                     call in main and subagent turns alike; lite
                     has no plugin host, so the plain path keeps
                     settlement byte-identical. *)
                  Tool_loop.settle_turn context turn)
            in
            List.iter
              (fun (settled : Tool_loop.settled) ->
                emit
                  (Turn.Tool_result
                     {
                       id = settled.call.id;
                       name = settled.call.name;
                       namespace = None;
                       result =
                         (match
                            Tool_loop.tool_result_json settled
                          with
                          | Message.Object fields -> (
                              match List.assoc_opt "result" fields with
                              | Some result -> result
                              | None -> Message.Null)
                          | _ -> Message.Null);
                       providerExecuted = None;
                       native = None;
                       metadata =
                         (let own =
                            match settled.outcome with
                            | Tool_loop.Completed { metadata; _ } ->
                                metadata
                            | Tool_loop.Failed _ | Tool_loop.Declined ->
                                None
                          in
                          match
                            (Hashtbl.find_opt progress_by_id settled.call.id, own)
                          with
                          | None, own -> own
                          | Some progress, None -> Some progress
                          | Some progress, Some own ->
                              Some
                                (List.filter
                                   (fun (key, _) ->
                                     not (List.mem_assoc key own))
                                   progress
                                @ own));
                     }))
              result.settled;
            if result.declined then
              (* step.ts: a declined tool fails the step with
                 STEP_INTERRUPTED; the footer renders
                 "· interrupted" and suppresses the Error row. *)
              Error
                (Session_runner.provider_error
                   {
                     Message.type_ = "aborted";
                     message = "Step interrupted";
                     status = None;
                     retryAfterMs = None; response_body = None;
                   })
            else if result.needs_continuation then
              (* Consume settled results in order: duplicate call
                 ids in one step must not all take the first
                 result. *)
              let remaining_settled = ref result.settled in
              let settled_content =
                List.map
                  (function
                    | Message.Tool tool as content -> (
                        let rec take acc = function
                          | [] -> None
                          | (s : Tool_loop.settled) :: rest
                            when s.call.id = tool.id ->
                              remaining_settled := List.rev acc @ rest;
                              Some s
                          | s :: rest -> take (s :: acc) rest
                        in
                        match take [] !remaining_settled with
                        | Some s -> s.content
                        | None -> content)
                    | content -> content)
                  turn.content
              in
              let assistant =
                Message.assistant ~id:message_id ~agent:agent.id ~model
                  ?time_first_token:turn.time_first_token
                  ?time_streamed:turn.time_streamed
                  ~time_completed:(Message.now_ms ())
                  ~finish:
                    (Turn.finish_reason_to_string turn.finish.reason)
                  ~tokens:turn.tokens settled_content
              in
              (* Intermediate step settles into the session (and
                 the store) now, as the original runner persists
                 each step message; the surface fold holds only
                 the final step, which the caller settles. *)
              ignore (Session.add_message session assistant);
              persist_session ctx session;
              step_loop ~boundary:true (step + 1)
            else if turn.finish.reason = Turn.Length then
              (* runner/llm.ts OutputLimit: length without tool
                 continuation injects the synthetic continue prompt
                 and reruns the same step; three length finishes in
                 a row fail output-limit. *)
              let recent =
                Session.history session
                |> List.filter_map (function
                     | Message.User _ -> Some `User
                     | Message.Assistant { finish; _ } ->
                         Some (`Assistant finish)
                     | _ -> None)
                |> List.rev
              in
              let streak =
                match recent with
                | `Assistant (Some "length")
                  :: `Assistant (Some "length") :: _ -> 2
                | `Assistant (Some "length") :: _ -> 1
                | _ -> 0
              in
              if streak >= 2 then
                Error
                  (Session_runner.provider_error
                     {
                       Message.type_ = "output-limit";
                       message =
                         "Response still truncated after two output \
                          token limit continuations";
                       status = None;
                       retryAfterMs = None; response_body = None;
                     })
              else begin
                ignore
                  (Session.add_message session
                     (Message.assistant ~agent:agent.id ~model
                        ?time_first_token:turn.time_first_token
                        ?time_streamed:turn.time_streamed
                        ~time_completed:(Message.now_ms ())
                        ~finish:"length" ~tokens:turn.tokens
                        turn.content));
                ignore
                  (Session.add_message session
                     (Message.synthetic
                        "Your last response hit the output token limit \
                         (stop reason: length). Do not apologize, \
                         recap, or repeat yourself. Break the \
                         remaining work into smaller pieces."));
                persist_session ctx session;
                step_loop ~boundary:true step
              end
            else if
              turn.finish.reason = Turn.Stop
              && not (Session_runner.has_visible_output turn.content)
            then
              (* runner/llm.ts empty stop: no visible output
                 injects the synthetic continue prompt and reruns
                 the same step; the third empty stop in a row
                 (two already in history) fails empty-response. *)
              if Session_runner.empty_stop_streak (Session.history session) >= 2
              then
                Error
                  (Session_runner.provider_error
                     Session_runner.empty_response_error)
              else begin
                ignore
                  (Session.add_message session
                     (Message.assistant ~agent:agent.id ~model
                        ?time_first_token:turn.time_first_token
                        ?time_streamed:turn.time_streamed
                        ~time_completed:(Message.now_ms ()) ~finish:"stop"
                        ~tokens:turn.tokens turn.content));
                ignore
                  (Session.add_message session
                     (Message.synthetic Session_runner.empty_stop_text));
                persist_session ctx session;
                step_loop ~boundary:true step
              end
            else Ok ())
  in
  match step_loop 1 with
  | Error error
    when (error.Session_runner.error.type_ = "context-overflow"
         || error.Session_runner.error.type_ = "payload-too-large")
         && not !last_attempt_output
         && not overflow_recovered
         && Option.fold !compaction_overflow_hook ~none:false
              ~some:(fun recover -> recover ctx session.Session.id) ->
      (* step.ts recoverOverflow: context-overflow and
         payload-too-large (after media trimming) compact and
         retry the step once, only before any output. *)
      stream_turn_depth ?ask ?on_retry ctx ~depth ~overflow_recovered:true
        ~session
        ~agent_id ~model ~emit
  | Error error ->
      Claude_agent.idle session.Session.id;
      stash_turn_error session.Session.id error.Session_runner.error;
      Error error.Session_runner.error.message
  | Ok _ ->
      (* Claude Agent: execution ended, arm the idle retire timer
         for a parked process; a finished subagent retires now
         (index.ts experimental.idle; background check omitted). *)
      Claude_agent.idle session.Session.id;
      if session.Session.parentID <> None then
        Claude_agent.retire session.Session.id;
      (* Step boundary: consume a compaction control admitted
         during the step before going idle. *)
      Option.iter
        (fun boundary -> boundary ctx session.Session.id)
        !compaction_boundary_hook;
      (* Idle precompute: the session is about to go idle, which
         leaves the background summary time to finish; the cache
         window arms the idle timer. *)
      Option.iter
        (fun precompute ->
          precompute ctx session.Session.id
            (Some (Message.now_ms (), None)))
        !compaction_precompute_hook;
      (* Goal idle hook: judge the round; a synthetic continuation
         wakes the session for another turn, bounded by the goal
         round cap the judge loop itself enforces. *)
      (match goal_of ctx with
       | Some goal when depth < Goal.max_rounds ->
           let before = Session.count session in
           let background =
             (* experimental.idle background: own running
                shell/image/video jobs + own active child
                sessions (subagent); descendants excluded *)
             let jobs =
               Background_jobs.list session.Session.id
               |> List.filter_map
                    (fun (job : Background_jobs.job) ->
                      if job.status <> Background_jobs.Running then None
                      else
                        Some
                          {
                            Goal.kind =
                              (match job.kind with
                               | Background_jobs.Shell -> Goal.Shell
                               | Image -> Goal.Image
                               | Video -> Goal.Video);
                            session_id = session.Session.id;
                            command =
                              Option.value job.command ~default:"";
                          })
             in
             let children =
               Session_store.list ctx.store ~limit:500 ()
               |> List.filter_map (fun (child : Session.t) ->
                      if
                        child.parentID = Some session.Session.id
                        && (Session_execution.is_active child.id
                           || Session_deep.is_active ctx.deep child.id)
                      then
                        Some
                          {
                            Goal.kind = Goal.Subagent;
                            session_id = session.Session.id;
                            command = "";
                          }
                      else None)
             in
             let codemode = [] in
             jobs @ codemode @ children
           in
           let inbox_before =
             Session_deep.inbox_list ctx.deep session.Session.id
             |> List.map (fun item -> item.Session_deep.id)
           in
           Goal_wire.idle goal ~session_id:session.Session.id
             ~background;
           (* Only a goal continuation admitted by the idle hook
              recurses here. Input that was already waiting
              (queue delivery, steer after the last step) belongs
              to the execution drain's next turn, with its own
              assistant message -- promoting it here merged it
              into this turn. *)
           let continuation =
             Session_deep.inbox_list ctx.deep session.Session.id
             |> List.exists (fun item ->
                    not (List.mem item.Session_deep.id inbox_before))
           in
           let promoted =
             if continuation then
               Session_deep.promote_inbox ~reach:`Input ctx.deep session
             else 0
           in
           if promoted > 0 then persist_session ctx session;
           if promoted > 0 || Session.count session > before then
             stream_turn_depth ?ask ?on_retry ctx ~depth:(depth + 1)
              ~overflow_recovered:false ~session ~agent_id ~model ~emit
           else Ok ()
       | _ -> Ok ())

(* Goal plugin real ops: kv storage, synthetic/prompt admission
   into the session store, judge generate through the same runner
   (collecting text, overflow mapped to the goal layer's
   ContextOverflow convention), compaction admission, rpc changed
   onto the server event bus when serving. *)

(* ---------- generic plugin host hooks (session.*/quota) ----------

   docs/SWARM-HOOKS.md: core gains only generic reverse-RPC
   handlers; swarm semantics stay in the plugin. session.spawn
   creates a real child session (parent = coordinator when
   given), inherits the parent's session permission rules and
   the live prompt|autoaccept mode (never broader), runs its
   turn on a thread through stream_turn (settle_final, like a
   subagent child), and on settle wakes the coordinator: a
   background-result notice into the parent inbox plus a
   board.post on channel "swarm" kind "worker-done" addressed
   to the coordinator, so subscribers wake event-driven.
   quota.query aggregates real sources only: cxu.json
   quotaUsd/usedQuotaUsd per provider, cxu-requests.jsonl
   token/request/cost sums, and session-store token/cost sums
   by provider. No source = explicit unknown, never invented. *)

let swarm_child_jobs : (string, string) Hashtbl.t = Hashtbl.create 16
(* child session id -> running | done | error *)

let swarm_jobs_mutex = Mutex.create ()

let with_swarm_jobs f =
  Mutex.lock swarm_jobs_mutex;
  let result =
    try f () with exn -> Mutex.unlock swarm_jobs_mutex; raise exn
  in
  Mutex.unlock swarm_jobs_mutex;
  result

let json_string_field name json =
  match Json.find name json with
  | Some (Json.String value) when String.trim value <> "" -> Some value
  | _ -> None

let json_bool_field name json =
  match Json.find name json with Some (Json.Bool value) -> value | _ -> false

let path_within ~root path =
  let root = if String.ends_with ~suffix:"/" root then root else root ^ "/" in
  path = String.sub root 0 (String.length root - 1)
  || String.starts_with ~prefix:root path

let register_plugin_host_hooks ctx =
  let spawn params =
    let directory =
      Option.value (json_string_field "directory" params) ~default:""
    in
    let prompt =
      Option.value (json_string_field "prompt" params) ~default:""
    in
    if directory = "" || prompt = "" then
      Error "session.spawn needs directory and prompt"
    else if not (Sys.file_exists directory && Sys.is_directory directory)
    then Error ("session.spawn directory does not exist: " ^ directory)
    else
      let parent =
        match json_string_field "parentSessionID" params with
        | Some id -> Session_store.get ctx.store id
        | None -> None
      in
      (* Directory boundary: inside the parent session's
         directory tree, a sibling swarm worktree of it, or
         the process cwd tree. Anything else is refused, not
         silently widened. *)
      let roots =
        (match parent with
         | Some session -> [ session_directory session ]
         | None -> [])
        @ [ Sys.getcwd () ]
      in
      let sibling_worktree =
        List.exists
          (fun root ->
            path_within ~root:(Filename.dirname root) directory
            && String.starts_with
                 ~prefix:(Filename.basename root ^ "-swarm")
                 (Filename.basename (Filename.dirname directory)))
          roots
      in
      if
        not
          (List.exists (fun root -> path_within ~root directory) roots
          || sibling_worktree)
      then
        Error
          ("session.spawn directory is outside the workspace/worktree \
            roots: " ^ directory)
      else
        let agent_id =
          Option.value (json_string_field "agent" params)
            ~default:
              (match parent with
               | Some session ->
                   Option.value session.Session.agent
                     ~default:(default_agent_id ctx)
               | None -> default_agent_id ctx)
        in
        let model =
          match json_string_field "model" params with
          | Some raw -> (
              match String.index_opt raw '/' with
              | Some slash when slash > 0 ->
                  {
                    Message.providerID = String.sub raw 0 slash;
                    id =
                      String.sub raw (slash + 1)
                        (String.length raw - slash - 1);
                    variant = None;
                  }
              | _ ->
                  Option.value (default_model_ref ctx)
                    ~default:empty_model_ref)
          | None -> (
              match parent with
              | Some session ->
                  Option.value session.Session.model
                    ~default:
                      (Option.value (default_model_ref ctx)
                         ~default:empty_model_ref)
              | None ->
                  Option.value (default_model_ref ctx)
                    ~default:empty_model_ref)
        in
        let child =
          Session.create_new
            ?parentID:
              (Option.map (fun (s : Session.t) -> s.id) parent)
            ~agent:agent_id ~model
            ?title:(json_string_field "title" params)
            ~location:
              { Session.directory; workspaceID = None }
            (* Permission inheritance: the coordinator's session
               rules verbatim; mode inheritance via the ask
               closure below. Never broader. *)
            ?permissions:
              (match parent with
               | Some session -> session.Session.permissions
               | None -> None)
            ()
        in
        ignore (Session.add_message child (Message.user prompt));
        ignore (Session_store.put ctx.store child);
        persist_session ctx child;
        with_swarm_jobs (fun () ->
            Hashtbl.replace swarm_child_jobs child.Session.id "running");
        let ask request =
          Permission.noninteractive_reply
            ~auto:!plugin_permission_auto request
        in
        let run () =
          let outcome =
            try
              stream_turn ~ask ~settle_final:true ctx ~session:child
                ~agent_id ~model ~emit:(fun _ -> ())
            with exn -> Error (Printexc.to_string exn)
          in
          let state =
            match outcome with Ok () -> "done" | Error _ -> "error"
          in
          with_swarm_jobs (fun () ->
              Hashtbl.replace swarm_child_jobs child.Session.id state);
          persist_session ctx child;
          (* Wake the coordinator: parent inbox notice (steer)
             + board signal for subscribers. *)
          (match parent with
           | Some session ->
               let body =
                 match outcome with
                 | Ok () ->
                     Option.value (last_assistant_text child)
                       ~default:"Worker completed without a text response."
                 | Error message -> message
               in
               let text =
                 Printf.sprintf
                   "<background-result kind=\"swarm-worker\" \
                    sessionID=\"%s\" state=\"%s\">\n%s\n</background-result>"
                   child.Session.id state body
               in
               ignore
                 (Session_deep.admit ctx.deep
                    ~session_id:session.Session.id
                    ~id:("msg_" ^ Message.Identifier.ascending ())
                    ~kind:"synthetic"
                    ~payload:
                      (Json.Object
                         [
                           ("text", Json.String text);
                           ( "metadata",
                             Json.Object
                               [
                                 ("source", Json.String "swarm");
                                 ("childID", Json.String child.Session.id);
                                 ("state", Json.String state);
                               ] );
                         ])
                    ~delivery:"steer" ~admitted_after:0);
               wake_for_notice ctx session.Session.id
           | None -> ());
          ignore
            (Plugin_wiring.host_board_post ~channel:"swarm"
               ~kind:"worker-done"
               ~text:
                 (Printf.sprintf "worker %s %s" child.Session.id state)
               ~meta:
                 (Json.Object
                    [
                      ("to", Json.String "coordinator");
                      ("sessionID", Json.String child.Session.id);
                      ("state", Json.String state);
                    ])
               ());
          outcome
        in
        if json_bool_field "background" params then begin
          ignore (Thread.create (fun () -> ignore (run ())) ());
          Ok
            (Json.Object
               [
                 ("sessionID", Json.String child.Session.id);
                 ("state", Json.String "running");
               ])
        end
        else
          match run () with
          | Ok () ->
              Ok
                (Json.Object
                   [
                     ("sessionID", Json.String child.Session.id);
                     ("state", Json.String "done");
                     ( "output",
                       Json.String
                         (Option.value (last_assistant_text child)
                            ~default:"") );
                   ])
          | Error message -> Error message
  in
  let status params =
    match json_string_field "sessionID" params with
    | None -> Error "session.status needs sessionID"
    | Some id -> (
        match Session_store.get ctx.store id with
        | None -> Error ("session.status: unknown session " ^ id)
        | Some session ->
            let state =
              match
                with_swarm_jobs (fun () ->
                    Hashtbl.find_opt swarm_child_jobs id)
              with
              | Some state -> state
              | None ->
                  if session.Session.time_busy <> None
                     && session.Session.time_idle = None
                  then "running"
                  else "idle"
            in
            Ok
              (Json.Object
                 [
                   ("sessionID", Json.String id);
                   ("state", Json.String state);
                   ( "title",
                     match session.Session.title with
                     | Some title -> Json.String title
                     | None -> Json.Null );
                   ( "output",
                     Json.String
                       (Option.value (last_assistant_text session)
                          ~default:"") );
                   ( "updated",
                     Json.Number
                       (Int64.to_string session.Session.time_updated) );
                 ]))
  in
  let abort params =
    match json_string_field "sessionID" params with
    | None -> Error "session.abort needs sessionID"
    | Some id -> (
        match Session_store.get ctx.store id with
        | None -> Error ("session.abort: unknown session " ^ id)
        | Some _ ->
            ignore (Session_execution.interrupt id);
            with_swarm_jobs (fun () ->
                Hashtbl.replace swarm_child_jobs id "error");
            Ok
              (Json.Object
                 [
                   ("sessionID", Json.String id);
                   ("state", Json.String "error");
                 ]))
  in
  let list params =
    let directory = json_string_field "directory" params in
    let sessions =
      Session_store.list ctx.store ?directory ~limit:200 ()
    in
    Ok
      (Json.Array
         (List.map
            (fun (session : Session.t) ->
              Json.Object
                [
                  ("sessionID", Json.String session.id);
                  ( "title",
                    match session.title with
                    | Some title -> Json.String title
                    | None -> Json.Null );
                  ( "state",
                    Json.String
                      (match
                         with_swarm_jobs (fun () ->
                             Hashtbl.find_opt swarm_child_jobs session.id)
                       with
                       | Some state -> state
                       | None -> "idle") );
                  ("directory", Json.String session.location.directory);
                  ( "parentID",
                    match session.parentID with
                    | Some parent -> Json.String parent
                    | None -> Json.Null );
                ])
            sessions))
  in
  Plugin_wiring.set_session_handler { spawn; status; abort; list };
  (* quota.query: real aggregates only. *)
  let quota provider_id =
    let config_dir = (Platform.Paths.current ()).config in
    let read_json path =
      try
        let ic = open_in_bin path in
        let text = really_input_string ic (in_channel_length ic) in
        close_in ic;
        match Json.parse text with Ok json -> Some json | Error _ -> None
      with _ -> None
    in
    let float_field name json =
      match Json.find name json with
      | Some (Json.Number raw) -> float_of_string_opt raw
      | _ -> None
    in
    (* cxu providers: quotaUsd limit + usedQuotaUsd used *)
    let cxu_entries =
      match read_json (Filename.concat config_dir "cxu.json") with
      | None -> []
      | Some json -> (
          match Json.find "providers" json with
          | Some (Json.Array providers) ->
              List.filter_map
                (fun provider ->
                  match json_string_field "id" provider with
                  | None -> None
                  | Some id ->
                      Some
                        ( id,
                          float_field "usedQuotaUsd" provider,
                          float_field "quotaUsd" provider ))
                providers
          | _ -> [])
    in
    (* cxu gateway request log: tokens/requests/cost sums *)
    let stats_path =
      match Sys.getenv_opt "CXU_STATS" with
      | Some path when path <> "" -> path
      | _ -> Filename.concat config_dir "cxu-requests.jsonl"
    in
    let stats = Hashtbl.create 8 in
    (try
       let ic = open_in_bin stats_path in
       (try
          while true do
            let line = input_line ic in
            match Json.parse line with
            | Ok json ->
                let provider =
                  Option.value (json_string_field "provider" json)
                    ~default:"?"
                in
                let requests, tokens, cost =
                  Option.value (Hashtbl.find_opt stats provider)
                    ~default:(0, 0.0, 0.0)
                in
                let tok name =
                  Option.value (float_field name json) ~default:0.0
                in
                Hashtbl.replace stats provider
                  ( requests + 1,
                    tokens +. tok "inputTokens" +. tok "outputTokens",
                    cost +. Option.value (float_field "costUsd" json)
                              ~default:0.0 )
            | Error _ -> ()
          done
        with End_of_file -> ());
       close_in ic
     with _ -> ());
    (* session store usage by provider *)
    let session_usage = Hashtbl.create 8 in
    List.iter
      (fun (session : Session.t) ->
        match session.model with
        | None -> ()
        | Some model ->
            let tokens, cost =
              Option.value
                (Hashtbl.find_opt session_usage model.providerID)
                ~default:(0.0, 0.0)
            in
            let t = session.tokens in
            Hashtbl.replace session_usage model.providerID
              ( tokens
                +. float_of_int
                     (t.input + t.output + t.reasoning + t.cache_read
                    + t.cache_write),
                cost +. session.cost ))
      (Session_store.list ctx.store ~limit:1000 ());
    let ids =
      let all =
        List.map (fun (id, _, _) -> id) cxu_entries
        @ Hashtbl.fold (fun id _ acc -> id :: acc) stats []
        @ Hashtbl.fold (fun id _ acc -> id :: acc) session_usage []
      in
      List.sort_uniq String.compare all
      |> List.filter (fun id ->
             match provider_id with
             | None -> true
             | Some wanted -> id = wanted || ("cxu-" ^ id) = wanted)
    in
    if ids = [] then
      (* No real source: explicit unknown, never invented. *)
      Ok
        (Json.Array
           [
             Json.Object
               [
                 ( "providerID",
                   match provider_id with
                   | Some id -> Json.String id
                   | None -> Json.Null );
                 ("used", Json.Null);
                 ("limit", Json.Null);
                 ("resetsAt", Json.Null);
                 ("source", Json.String "unknown");
               ];
           ])
    else
      Ok
        (Json.Array
           (List.map
              (fun id ->
                let cxu =
                  List.find_opt (fun (entry_id, _, _) -> entry_id = id)
                    cxu_entries
                in
                let used, limit, source =
                  match cxu with
                  | Some (_, used, limit) -> (used, limit, "cxu")
                  | None -> (None, None, "usage")
                in
                let requests, stat_tokens, stat_cost =
                  Option.value (Hashtbl.find_opt stats id)
                    ~default:(0, 0.0, 0.0)
                in
                let sess_tokens, sess_cost =
                  Option.value (Hashtbl.find_opt session_usage id)
                    ~default:(0.0, 0.0)
                in
                let num value =
                  Json.Number (Printf.sprintf "%.6g" value)
                in
                Json.Object
                  [
                    ("providerID", Json.String id);
                    ( "used",
                      match used with
                      | Some value -> num value
                      | None -> Json.Null );
                    ( "limit",
                      match limit with
                      | Some value -> num value
                      | None -> Json.Null );
                    ("resetsAt", Json.Null);
                    ("source", Json.String source);
                    ("requests", Json.Number (string_of_int requests));
                    ("tokens", num (stat_tokens +. sess_tokens));
                    ("costUsd", num (stat_cost +. sess_cost));
                  ])
              ids))
  in
  Plugin_wiring.set_quota_handler quota;
  (* provider.exists: catalog snapshot/model provider ids and
     config provider entries -- the routes a user-typed
     provider/model can resolve through. *)
  Plugin_wiring.set_provider_exists_handler (fun provider_id ->
      let in_catalog =
        List.exists
          (fun (snapshot : Models_catalog.snapshot) ->
            snapshot.provider.id = provider_id
            || List.exists
                 (fun (model : Models_catalog.model_info) ->
                   model.provider_id = provider_id)
                 snapshot.models)
          ctx.catalog
      in
      let in_config =
        match ctx.config.Config.providers with
        | Some providers -> List.mem_assoc provider_id providers
        | None -> false
      in
      Ok
        (Json.Object
           [
             ("exists", Json.Bool (in_catalog || in_config));
             ( "source",
               Json.String
                 (if in_catalog then "catalog"
                  else if in_config then "config"
                  else "none") );
           ]))
  ;
  (* model.probe: minimal real call through the same routing
     a compaction summary takes (kind compaction, no tools,
     the session's own system prefix so the prompt shape is
     the one compaction will send; free-model shape risk is
     the caller's to surface, the error returns verbatim).
     Tiny prompt, output capped at 64 tokens, 30s bound. *)
  Plugin_wiring.set_model_probe_handler
    (fun provider_id model_id session_id ->
      let started = Unix.gettimeofday () in
      let latency_ms () =
        int_of_float ((Unix.gettimeofday () -. started) *. 1000.)
      in
      let session =
        Option.bind session_id (Session_store.get ctx.store)
      in
      let agent_id =
        Option.value
          (Option.bind session (fun session -> session.Session.agent))
          ~default:(default_agent_id ctx)
      in
      let request : Session_runner.request =
        {
          session_id = Option.value session_id ~default:"";
          agent = agent_info ctx agent_id;
          model =
            { Message.id = model_id; providerID = provider_id; variant = None };
          step = 1;
          attempt = 1;
          last_step = false;
          system =
            system_parts_for
              ?directory:(Option.map session_directory session)
              ?session ctx (agent_info ctx agent_id);
          history = [ Message.user "hi" ];
        }
      in
      let outcome = ref None in
      ignore
        (Thread.create
           (fun () ->
             let result =
               try
                 Runner_routing.stream ~on_event:(fun _ -> ())
                   (runner_config ?session ~tools:[] ~kind:"compaction"
                      ~output_cap:64 ctx)
                   request
               with exn ->
                 Error
                   (Session_runner.provider_error
                      {
                        Message.type_ = "probe.failed";
                        message = Printexc.to_string exn;
                        status = None;
                        retryAfterMs = None;
                        response_body = None;
                      })
             in
             outcome := Some result)
           ());
      let deadline = started +. 30. in
      while !outcome = None && Unix.gettimeofday () < deadline do
        Thread.delay 0.02
      done;
      Ok
        (Json.Object
           (match !outcome with
            | Some (Ok _) ->
                [
                  ("ok", Json.Bool true);
                  ("latencyMs", Json.Number (string_of_int (latency_ms ())));
                ]
            | Some (Error error) ->
                let message =
                  match error.Session_runner.body with
                  | Some body when body <> "" ->
                      error.Session_runner.error.Message.message
                      ^ "\n" ^ body
                  | _ -> error.Session_runner.error.Message.message
                in
                [
                  ("ok", Json.Bool false);
                  ("latencyMs", Json.Number (string_of_int (latency_ms ())));
                  ("error", Json.String message);
                  ( "errorType",
                    Json.String
                      error.Session_runner.error.Message.type_ );
                ]
                @
                (match error.Session_runner.error.Message.status with
                 | Some status ->
                     [ ("status", Json.Number (string_of_int status)) ]
                 | None -> [])
            | None ->
                [
                  ("ok", Json.Bool false);
                  ("latencyMs", Json.Number (string_of_int (latency_ms ())));
                  ( "error",
                    Json.String
                      "probe timed out after 30s (the request may                        still finish in the background)" );
                  ("errorType", Json.String "probe.timeout");
                ])));
  (* save.status: host truth for the cxu save call limit of
     one session -- current model count/limit, rotate switch,
     cheap summary model. The plugin mirrors it for the
     indicator and panel. *)
  Plugin_wiring.set_save_status_handler (fun session_id ->
      let session = Session_store.get ctx.store session_id in
      let model =
        Option.bind session (fun session -> session.Session.model)
      in
      let state = save_limit_peek ctx session_id in
      let count, limit, rotate =
        match state with
        | None -> (0, None, false)
        | Some state ->
            Mutex.lock ctx.save_limits_mutex;
            Fun.protect
              ~finally:(fun () -> Mutex.unlock ctx.save_limits_mutex)
              (fun () ->
                ( (match model with
                   | Some model ->
                       Save_limit.count_of state
                         (Save_limit.model_key model.providerID
                            model.id)
                   | None -> 0),
                  state.Save_limit.limit,
                  state.Save_limit.rotate ))
      in
      let save_model =
        Mutex.lock ctx.compaction_model_override_mutex;
        Fun.protect
          ~finally:(fun () ->
            Mutex.unlock ctx.compaction_model_override_mutex)
          (fun () ->
            Hashtbl.find_opt ctx.compaction_model_override session_id)
      in
      Ok
        (Json.Object
           [
             ("count", Json.Number (string_of_int count));
             ( "limit",
               match limit with
               | Some n -> Json.Number (string_of_int n)
               | None -> Json.Null );
             ("rotate", Json.Bool rotate);
             ( "saveModel",
               match save_model with
               | Some model ->
                   Json.String (model.providerID ^ "/" ^ model.id)
               | None -> Json.Null );
             ( "model",
               match model with
               | Some model ->
                   Json.String (model.providerID ^ "/" ^ model.id)
               | None -> Json.Null );
           ]));
  (* session.upstream_id: generic upstream session id
     override hook (SDK set/clear/rotate). Same registry the
     save-limit trigger rotates through. *)
  Plugin_wiring.set_upstream_session_handler
    (fun session_id action upstream_id ->
      let result upstream =
        Ok
          (Json.Object
             [
               ( "upstreamID",
                 match upstream with
                 | Some id -> Json.String id
                 | None -> Json.Null );
             ])
      in
      match action with
      | "set" ->
          Option.iter
            (fun upstream_id ->
              Upstream_session.set ctx.upstream_session_ids
                ~session_id ~upstream_id)
            upstream_id;
          result upstream_id
      | "clear" ->
          Upstream_session.clear ctx.upstream_session_ids session_id;
          result None
      | "rotate" ->
          result
            (Some
               (Upstream_session.rotate ctx.upstream_session_ids
                  session_id))
      | _ -> Error ("unknown action: " ^ action))

let () = plugin_host_hooks_register := Some register_plugin_host_hooks

let goal_event_producer : Server_events.t option ref = ref None

(* Compaction execution (session/compaction.ts): the summary call
   runs through the same runner routing as a turn. The request is
   the unchanged conversation window (same system prefix as a
   normal turn, so the prompt cache is reused) with the summary
   prompt appended, or the flattened transcript when deliver()
   shrinks; usage is recorded with SessionUsage.record against
   the selected model's catalog cost. Events publish on the
   server bus when serving. One executor per context so wake
   coalescing sees the active drain. *)
let rec compaction_executor ctx =
  match !(ctx.compaction_executor) with
  | Some executor -> executor
  | None ->
      let executor = build_compaction_executor ctx in
      ctx.compaction_executor := Some executor;
      executor

and build_compaction_executor ctx =
  (* selectModel: compaction agent's model when configured, else
     the session model, else the default model. *)
  let compaction_agent_model =
    match Agent.resolve ctx.agents (Some "compaction") with
    | Some agent ->
        Option.map
          (fun (model : Model_ref.t) ->
            {
              Message.id = model.model_id;
              providerID = model.provider_id;
              variant = model.variant;
            })
          agent.Agent.model
    | None -> None
  in
  let override_of session_id =
    Mutex.lock ctx.compaction_model_override_mutex;
    Fun.protect
      ~finally:(fun () ->
        Mutex.unlock ctx.compaction_model_override_mutex)
      (fun () ->
        Hashtbl.find_opt ctx.compaction_model_override session_id)
  in
  (* An override whose model vanished (relay group removed,
     model delisted everywhere) refuses compaction visibly
     instead of silently billing the paid model. Available =
     catalog knows the model, or config still carries the
     provider entry the route resolves through. *)
  let override_error_of session_id =
    match override_of session_id with
    | None -> None
    | Some model ->
        let in_catalog =
          List.exists
            (fun (snapshot : Models_catalog.snapshot) ->
              snapshot.provider.id = model.providerID
              || List.exists
                   (fun (info : Models_catalog.model_info) ->
                     info.provider_id = model.providerID)
                   snapshot.models)
            ctx.catalog
        in
        let in_config =
          match ctx.config.Config.providers with
          | Some providers -> List.mem_assoc model.providerID providers
          | None -> false
        in
        if in_catalog || in_config then None
        else
          Some
            {
              Message.type_ = "compaction.model-unavailable";
              message =
                Printf.sprintf
                  "Save-mode compaction model %s/%s is no longer                    available; compaction refused (not billed to                    the chat model). Pick another with /cxu-save,                    or /cxu-save off."
                  model.providerID model.id;
              status = None;
              retryAfterMs = None;
              response_body = None;
            }
  in
  let model_of session_id =
    match override_of session_id with
    | Some _ as model -> model
    | None -> (
        match compaction_agent_model with
        | Some _ as model -> model
        | None -> (
            match Session_store.get ctx.store session_id with
            | Some session -> session.Session.model
            | None -> None))
  in
  let limit_of (model : Message.model_ref) =
    let lookup provider_id model_id =
      Models_catalog.find_model ctx.catalog provider_id model_id
    in
    let info =
      if model.providerID <> "" && model.id <> "" then
        lookup model.providerID model.id
      else None
    in
    let info =
      match info with
      | Some _ as info -> info
      | None ->
          Option.bind (default_model_ref ctx) (fun default ->
              lookup default.providerID default.id)
    in
    match info with
    | Some info ->
        {
          Compaction.context = info.limit_context;
          input = Option.value info.limit_input ~default:0;
          output = info.limit_output;
        }
    | None -> { Compaction.context = 0; input = 0; output = 0 }
  in
  let output_cap : (string, int) Hashtbl.t = Hashtbl.create 8 in
  let summarize ~on_delta ~session_id ~messages =
    let session = Session_store.get ctx.store session_id in
    let agent_id =
      Option.value
        (Option.bind session (fun session -> session.Session.agent))
        ~default:(default_agent_id ctx)
    in
    let model =
      match
        Mutex.lock ctx.save_limits_mutex;
        Fun.protect
          ~finally:(fun () -> Mutex.unlock ctx.save_limits_mutex)
          (fun () ->
            Hashtbl.find_opt ctx.save_limit_forced_model session_id)
      with
      | Some model -> model
      | None -> (
          match model_of session_id with
          | Some model -> model
          | None -> (
              match default_model_ref ctx with
              | Some model -> model
              | None ->
                  { Message.id = ""; providerID = ""; variant = None }))
    in
    (* cxu save call limit: a summary call counts against
       the summary model. *)
    save_limit_count_call ctx ~session_id ~model;
    let text = Buffer.create 256 in
    let usage = ref None in
    let request : Session_runner.request =
      {
        session_id;
        agent = agent_info ctx agent_id;
        model;
        step = 1;
        attempt = 1;
        last_step = false;
        (* Same system prefix as the session's normal turn:
           the unchanged window then reuses the prompt cache. *)
        system =
          system_parts_for
            ?directory:(Option.map session_directory session)
            ?session ctx (agent_info ctx agent_id);
        history = messages;
      }
    in
    let recorded () =
      Option.map
        (fun (usage : Turn.usage) ->
          let costs =
            match
              Models_catalog.find_model ctx.catalog model.providerID
                model.id
            with
            | Some info ->
                List.map
                  (fun (cost : Models_catalog.cost) ->
                    {
                      Session_usage.tier_context_size =
                        Option.map float_of_int cost.tier_size;
                      input = cost.input;
                      output = cost.output;
                      cache_read = cost.cache_read;
                      cache_write = cost.cache_write;
                    })
                  info.cost
            | None -> []
          in
          Session_usage.record
            {
              Session_usage.non_cached_input_tokens =
                usage.nonCachedInputTokens;
              cache_read_input_tokens = usage.cacheReadInputTokens;
              cache_write_input_tokens = usage.cacheWriteInputTokens;
              output_tokens = usage.outputTokens;
              reasoning_tokens = usage.reasoningTokens;
              context_tokens = usage.contextTokens;
              cost_usd = usage.cost_usd;
              cost_source = usage.cost_source;
              native = [];
            }
            costs)
        !usage
    in
    (* Summary is a one-shot text request: no tools (a tool call
       reply would fail the template), compaction kind, and this
       session's fitOutput cap carried on the config only. *)
    let result =
      Runner_routing.stream
        ~on_event:(function
          | Turn.Text_delta { text = delta; _ } ->
              Buffer.add_string text delta;
              Option.iter (fun on_delta -> on_delta delta) on_delta
          | Turn.Step_finish { usage = reported; _ }
          | Turn.Finish { usage = reported; _ } ->
              Option.iter (fun reported -> usage := Some reported) reported
          | _ -> ())
        (runner_config ?session ~tools:[] ~kind:"compaction"
           ?output_cap:(Hashtbl.find_opt output_cap session_id)
           ctx)
        request
    in
    match result with
    | Ok _ ->
        Ok
          {
            Compaction_exec.text = Buffer.contents text;
            usage = recorded ();
          }
    | Error error -> Error (error, recorded ())
  in
  (* Resolved model settings (model-resolver prepare): provider
     settings overlaid with the model's compaction/cache/encoding
     settings, then the variant's (a variant can't change the
     prompt cache). *)
  let settings_of (model : Message.model_ref) =
    match
      List.find_opt
        (fun (snapshot : Models_catalog.snapshot) ->
          snapshot.provider.id = model.providerID)
        ctx.catalog
    with
    | None -> None
    | Some snapshot -> (
        match
          List.find_opt
            (fun (info : Models_catalog.model_info) -> info.id = model.id)
            snapshot.models
        with
        | None -> snapshot.provider.settings
        | Some info ->
            let variant_settings =
              Option.bind model.variant (fun variant_id ->
                  List.find_opt
                    (fun (variant : Models_catalog.variant) ->
                      variant.id = variant_id)
                    info.variants
                  |> Option.map (fun (variant : Models_catalog.variant) ->
                         Models_catalog.omit_settings [ "cache" ]
                           variant.settings))
            in
            Runner_provider.merge_json_options
              [ snapshot.provider.settings;
                Models_catalog.model_settings info.settings;
                Option.join variant_settings ])
  in
  let native_of model =
    match Runner_provider.json_field "compaction" (settings_of model) with
    | Some (Json.Object fields) ->
        List.assoc_opt "type" fields = Some (Json.String "native")
    | _ -> false
  in
  let cache_ttl_of model =
    match Runner_provider.json_field "cache" (settings_of model) with
    | Some (Json.Object fields) -> (
        match List.assoc_opt "ttl" fields with
        | Some (Json.String ttl) -> Some ttl
        | _ -> None)
    | _ -> None
  in
  (* compactNatively: the unchanged window through the session
     model's route; retained user messages within keep precede a
     trigger checkpoint (recentUserMessages). *)
  let native_compact ~session_id ~messages ~keep ~budget:_ =
    let session = Session_store.get ctx.store session_id in
    let agent_id =
      Option.value
        (Option.bind session (fun session -> session.Session.agent))
        ~default:(default_agent_id ctx)
    in
    let model =
      match Option.bind session (fun session -> session.Session.model) with
      | Some model -> model
      | None -> (
          match default_model_ref ctx with
          | Some model -> model
          | None -> { Message.id = ""; providerID = ""; variant = None })
    in
    let request : Session_runner.request =
      { session_id;
        agent = agent_info ctx agent_id;
        model;
        step = 1;
        attempt = 1;
        last_step = false;
        system =
          system_parts_for
            ?directory:(Option.map session_directory session)
            ?session ctx (agent_info ctx agent_id);
        history = messages }
    in
    (* recentUserMessages over the window: task inputs only,
       skills stripped, media parts retained, sized shaped. *)
    save_limit_count_call ctx ~session_id ~model;
    let retained =
      Compaction.retained_window_json
        (List.map Compaction.entry_of_message messages)
        keep
    in
    match
      Runner_routing.compact_native
        (runner_config ?session ~kind:"compaction" ctx) request
        ~retained
    with
    | Ok (native_messages, usage) ->
        let recorded =
          Option.map
            (fun (usage : Turn.usage) ->
              let costs =
                match
                  Models_catalog.find_model ctx.catalog model.providerID
                    model.id
                with
                | Some info ->
                    List.map
                      (fun (cost : Models_catalog.cost) ->
                        { Session_usage.tier_context_size =
                            Option.map float_of_int cost.tier_size;
                          input = cost.input;
                          output = cost.output;
                          cache_read = cost.cache_read;
                          cache_write = cost.cache_write })
                      info.cost
                | None -> []
              in
              Session_usage.record
                { Session_usage.non_cached_input_tokens =
                    usage.nonCachedInputTokens;
                  cache_read_input_tokens = usage.cacheReadInputTokens;
                  cache_write_input_tokens = usage.cacheWriteInputTokens;
                  output_tokens = usage.outputTokens;
                  reasoning_tokens = usage.reasoningTokens;
                  context_tokens = usage.contextTokens;
                  cost_usd = usage.cost_usd;
                  cost_source = usage.cost_source;
                  native = [] }
                costs)
            usage
        in
        Ok { Compaction_exec.native_messages; usage = recorded }
    | Error error -> Error (error, None)
  in
  Compaction_exec.create ~deep:ctx.deep ~store:ctx.store
    ~ops:
      {
        (Compaction_exec.default_ops ~summarize:(summarize ~on_delta:None)) with
        publish =
          (fun event ->
            (match event with
            | Compaction_exec.Compaction_ended { session_id; _ } -> (
                (* InstructionState.advanceEpoch on compaction end. *)
                match ctx.wired with
                | Some wired ->
                    ignore
                      (Sqlite_store.instruction_advance_epoch_current
                         (Store_wiring.db wired) session_id)
                | None -> ())
            | _ -> ());
            ignore (!goal_event_producer, event));
        persist = persist_session ctx;
        clear_media = Media_limit_wire.clear_session;
        settings = Compaction.settings_of_config ctx.config;
        model_of;
        override_of;
        override_error_of;
        limit_of;
        jobs = flag_of ctx "compaction_jobs";
        summarize_stream =
          Some
            (fun ~session_id ~messages ~on_delta ->
              summarize ~on_delta:(Some on_delta) ~session_id ~messages);
        native_of;
        native_compact;
        cache_ttl_of;
        credential_id_of =
          (fun model ->
            Runner_routing.credential_id_of (runner_config ctx)
              {
                Session_runner.session_id = "";
                agent = agent_info ctx (default_agent_id ctx);
                model;
                step = 1;
                attempt = 1;
                last_step = false;
                system = [];
                history = [];
              });
        idle_compaction = flag_of ctx "idle_compaction";
        system_of =
          (fun session_id ->
            let session = Session_store.get ctx.store session_id in
            let agent_id =
              match session with
              | Some session ->
                  Option.value session.Session.agent
                    ~default:(default_agent_id ctx)
              | None -> (default_agent_id ctx)
            in
            system_parts_for
              ?directory:(Option.map session_directory session)
              ?session ctx (agent_info ctx agent_id));
        tools_of =
          (fun _session_id ->
            (runner_config ctx).Runner_provider.tools
            |> List.map (fun (tool : Provider_openai.tool) ->
                   tool.name ^ tool.description
                   ^ Provider_openai.json_to_string tool.input_schema));
        output_cap;
        retry_hook =
          (fun ~session_id ~agent ~model ~attempt ~error ~body ~delay_ms ->
            (* compaction_exec encodes an unproposed decision as a
               negative delay (see its retry_decision). *)
            try
              retry_hook_decision ctx ~session_id ~agent_id:agent ~model
                ~attempt ~error ?body ~retry:(delay_ms >= 0)
                ~delay_ms:(abs delay_ms) ()
            with Retry_refresh_failed _ -> None);
        (* Job.runningBackground: codemode + shell/image/video +
           subagent jobs, as OutstandingItem shapes. *)
        running_background =
          (fun () ->
            let codemode = [] in
            let media_shell =
              Background_jobs.all_running ()
              |> List.map (fun (job : Background_jobs.job) ->
                     match job.kind with
                     | Background_jobs.Shell ->
                         Message.Object
                           [
                             ("kind", Message.String "shell");
                             ("sessionID", Message.String job.session_id);
                             ("shellID", Message.String job.id);
                             ( "command",
                               Message.String
                                 (Option.value job.command ~default:"") );
                           ]
                     | Background_jobs.Image ->
                         Message.Object
                           [
                             ("kind", Message.String "image");
                             ("sessionID", Message.String job.session_id);
                             ( "path",
                               Message.String
                                 (Option.value job.path ~default:"") );
                             ( "model",
                               Message.String
                                 (Option.value job.model ~default:"") );
                           ]
                     | Background_jobs.Video ->
                         Message.Object
                           [
                             ("kind", Message.String "video");
                             ("sessionID", Message.String job.session_id);
                             ( "path",
                               Message.String
                                 (Option.value job.path ~default:"") );
                           ])
            in
            let subagents =
              with_subagent_jobs (fun () ->
                  Hashtbl.fold
                    (fun child_id job acc ->
                      if job.status = "running" then
                        Message.Object
                          [
                            ("kind", Message.String "subagent");
                            ("sessionID", Message.String job.parent_id);
                            ("childSessionID", Message.String child_id);
                            ("agent", Message.String job.agent);
                            ("description", Message.String job.description);
                          ]
                        :: acc
                      else acc)
                    subagent_jobs [])
            in
            codemode @ media_shell @ subagents);
      }

let publish_job_updated _info = ()

let () =
  Background_jobs.updated_hook :=
    Some (fun _job -> ());
  subagent_updated_hook := Some publish_job_updated

(* cxu save call limit trigger (user 2026-12-29): at a turn
   boundary, when the current model's count in this session
   reaches limit-2, compact in place with the cheap save
   model (or the current model when no save model is set --
   never the compaction agent, never native), then continue
   this same turn in this same UI session. Rotate switch
   off (default): same upstream session id continues; the
   provider cap is per model, so if the main model still
   reports the limit, switching model continues. Rotate on:
   a fresh upstream session id is minted internally (headers
   + affinity + prompt_cache_key), UI session/conversation
   unchanged, every model tally resets. In-place resets
   only the current model's cycle tally. A failed summary
   is shown in the transcript, blocks re-triggering until a
   setting changes, and the turn proceeds with history
   intact -- nothing is dropped, no new UI session opens,
   queued/steer input is untouched. *)
let save_limit_turn_boundary ctx (session : Session.t)
    (model : Message.model_ref) =
  let session_id = session.Session.id in
  if session.Session.parentID = None && model.providerID <> ""
     && model.id <> ""
  then
    match save_limit_peek ctx session_id with
    | None -> ()
    | Some state ->
        let key = Save_limit.model_key model.providerID model.id in
        let due, limit, rotate, count =
          Mutex.lock ctx.save_limits_mutex;
          Fun.protect
            ~finally:(fun () -> Mutex.unlock ctx.save_limits_mutex)
            (fun () ->
              ( Save_limit.due state key,
                state.Save_limit.limit,
                state.Save_limit.rotate,
                Save_limit.count_of state key ))
        in
        if due then
          match limit with
          | None -> ()
          | Some limit ->
              let override =
                Mutex.lock ctx.compaction_model_override_mutex;
                Fun.protect
                  ~finally:(fun () ->
                    Mutex.unlock ctx.compaction_model_override_mutex)
                  (fun () ->
                    Hashtbl.find_opt ctx.compaction_model_override
                      session_id)
              in
              let summary_model, save_label =
                match override with
                | Some cheap -> (cheap, true)
                | None -> (model, false)
              in
              let notice text =
                ignore
                  (Session.add_message session
                     (Message.synthetic
                        ~metadata:
                          [ ("notice", Message.String "cxu-save-limit") ]
                        ~description:text text));
                persist_session ctx session
              in
              Mutex.lock ctx.save_limits_mutex;
              Hashtbl.replace ctx.save_limit_forced_model session_id
                summary_model;
              Mutex.unlock ctx.save_limits_mutex;
              let outcome =
                Fun.protect
                  ~finally:(fun () ->
                    Mutex.lock ctx.save_limits_mutex;
                    Hashtbl.remove ctx.save_limit_forced_model
                      session_id;
                    Mutex.unlock ctx.save_limits_mutex)
                  (fun () ->
                    try
                      Compaction_exec.compact_for_limit
                        (compaction_executor ctx) ~session_id
                        ~model:summary_model ~save_label
                    with exn ->
                      Compaction_exec.Failed
                        {
                          Message.type_ = "compaction.failed";
                          message = Printexc.to_string exn;
                          status = None;
                          retryAfterMs = None;
                          response_body = None;
                        })
              in
              (match outcome with
               | Compaction_exec.Completed _ ->
                   Mutex.lock ctx.save_limits_mutex;
                   Fun.protect
                     ~finally:(fun () ->
                       Mutex.unlock ctx.save_limits_mutex)
                     (fun () ->
                       if rotate then begin
                         ignore
                           (Upstream_session.rotate
                              ctx.upstream_session_ids session_id);
                         Save_limit.reset_all state
                       end
                       else Save_limit.reset_model state key);
                   if rotate then
                     notice
                       (Printf.sprintf
                          "[cxu-save] Call limit %d reached for %s                            (%d/%d): context compacted with %s/%s                            and the upstream session id rotated;                            same conversation continues, count                            reset."
                          limit key count limit
                          summary_model.providerID summary_model.id)
                   else
                     notice
                       (Printf.sprintf
                          "[cxu-save] Call limit %d reached for %s                            (%d/%d): context compacted in place                            with %s/%s; same session continues,                            count reset. The provider cap is per                            model -- if %s still reports the                            limit, switch model to continue, or                            enable \"rotate upstream session id\"                            in /cxu-save."
                          limit key count limit
                          summary_model.providerID summary_model.id
                          key)
               | Compaction_exec.Failed error
                 when error.Message.type_ = "aborted" ->
                   (* user interrupted the summary: no block, no
                      notice; the turn itself settles interrupted *)
                   ()
               | Compaction_exec.Failed error ->
                   Mutex.lock ctx.save_limits_mutex;
                   state.Save_limit.blocked <- true;
                   Mutex.unlock ctx.save_limits_mutex;
                   notice
                     (Printf.sprintf
                        "[cxu-save] Call limit %d reached for %s                          (%d/%d) but compaction failed: %s.                          Staying in this session with history                          intact; no rotation, count not reset.                          Fix the save model or the limit in                          /cxu-save, or switch model (the cap is                          per model) to continue."
                        limit key count limit error.Message.message)
               | Compaction_exec.Skipped
               | Compaction_exec.Nothing_to_compact ->
                   (* Nothing to summarize (e.g. one exchange):
                      rotation alone still resets the provider
                      tally; in-place just restarts the cycle. *)
                   Mutex.lock ctx.save_limits_mutex;
                   Fun.protect
                     ~finally:(fun () ->
                       Mutex.unlock ctx.save_limits_mutex)
                     (fun () ->
                       if rotate then begin
                         ignore
                           (Upstream_session.rotate
                              ctx.upstream_session_ids session_id);
                         Save_limit.reset_all state
                       end
                       else Save_limit.reset_model state key);
                   notice
                     (Printf.sprintf
                        "[cxu-save] Call limit %d reached for %s                          (%d/%d): nothing to compact; %s, count                          reset."
                        limit key count limit
                        (if rotate then
                           "the upstream session id rotated; same                             conversation continues"
                         else "same session continues")))

let () = save_limit_turn_hook := Some save_limit_turn_boundary

(* session.compact admission + wake, shared by the goal plugin,
   the TUI session.compact command, and mini /compact: one
   pending compaction inbox item (staged revert commits first),
   then the drain consumes it and runs the summary now. *)
let compact_session_now ctx session_id =
  Subscription_models.Copilot_auto.mark_reroute session_id;
  ignore
    (Cli_wire.compact_admission ~deep:ctx.deep ~store:ctx.store
       ~session_id);
  Compaction_exec.wake (compaction_executor ctx) ~session_id ();
  match Session_store.get ctx.store session_id with
  | Some session -> persist_session ctx session
  | None -> ()

(* TUI session.compact: optimistic queued divider is already on
   screen; admit first, busy turns drain at the steer boundary,
   idle wake runs off the UI thread so queued -> running shows. *)
let compact_session_tui ctx session_id =
  Subscription_models.Copilot_auto.mark_reroute session_id;
  ignore
    (Cli_wire.compact_admission ~deep:ctx.deep ~store:ctx.store
       ~session_id);
  if
    Session_deep.is_active ctx.deep session_id
    || Session_execution.is_active session_id
  then ()
  else
    ignore
      (Thread.create
         (fun () ->
           Compaction_exec.wake (compaction_executor ctx) ~session_id ();
           match Session_store.get ctx.store session_id with
           | Some session -> persist_session ctx session
           | None -> ())
         ())

let build_goal ctx =
  let generate ~session_id ~prompt =
    let session = Session_store.get ctx.store session_id in
    let agent_id =
      Option.value
        (Option.bind session (fun session -> session.Session.agent))
        ~default:(default_agent_id ctx)
    in
    let model =
      match Option.bind session (fun session -> session.Session.model) with
      | Some model -> model
      | None -> (
          match default_model_ref ctx with
          | Some model -> model
          | None -> { Message.id = ""; providerID = ""; variant = None })
    in
    let text = Buffer.create 256 in
    let request : Session_runner.request =
      {
        session_id;
        agent = agent_info ctx agent_id;
        model;
        step = 1;
        attempt = 1;
        last_step = false;
        system = [];
        (* session.generate semantics: the judge prompt rides on
           the session's own history -- the template judges
           "evidence in the conversation above", so sending the
           prompt alone made the reviewer blind (and the
           overflow->compaction->re-judge path unreachable). *)
        history =
          (match session with
           | Some session -> Session.history session
           | None -> [])
          @ [ Message.user prompt ];
      }
    in
    match
      Runner_routing.stream
        ~on_event:(function
          | Turn.Text_delta { text = delta; _ } ->
              Buffer.add_string text delta
          | _ -> ())
        (runner_config ?session ~tools:[] ~kind:"generate" ctx) request
    with
    | Ok _ -> Ok (Buffer.contents text)
    | Error error ->
        if error.Session_runner.error.type_ = "context-overflow" then
          Error "ContextOverflow"
        else Error error.Session_runner.error.message
  in
  Cli_wire.goal_create ~deep:ctx.deep
    ~wake:(fun ~session_id ~inbox_id ->
      (* synthetic.ts wake: a drain another thread owns coalesces
         the steer and a successor drain delivers it; idle/owner
         callers drive themselves (see Cli_wire.goal_ops) *)
      if
        Session_execution.is_active session_id
        && not (Session_execution.is_owner session_id)
      then wake_session_ids ctx ~inbox_ids:[ inbox_id ] session_id)
    ~on_enqueued:(fun ~session_id:_ ~inbox_id:_ ~item:_ -> ())
    ~on_title_changed:notify_title_changed ~store:ctx.store
    ~db:(Option.map Store_wiring.db ctx.wired)
    ~generate
    ~emit_changed:(fun ~session_id goal ->
      (match !acp_goal_hook with
       | Some hook -> hook ~session_id goal
       | None -> ());
      (* goal.tsx rpc changed: TUI footer/dialog update at once,
         not on the next data refresh *)
      Tui_app.notify_goal_changed ~session_id
        (Option.map
           (fun (state : Goal.state) ->
             {
               Tui_screens.goal_objective = state.Goal.objective;
               goal_status =
                 (match state.Goal.status with
                  | Goal.Active -> Tui_screens.Goal_active
                  | Goal.Paused -> Tui_screens.Goal_paused
                  | Goal.Complete -> Tui_screens.Goal_complete);
               goal_reason = state.Goal.reason;
             })
           goal);
      ignore (!goal_event_producer, session_id, goal))
    ~persist:(persist_session ctx)
    ~compact:(fun ~session_id -> compact_session_now ctx session_id) ()

let () = goal_hook := Some build_goal

(* Configured providers from config, plus every provider with a
   stored credential or a present known env var. No default
   provider/model is invented. *)
let known_provider_ids =
  [
    "opencode"; "anthropic"; "openai"; "google"; "google-vertex";
    "github-copilot"; "azure"; "amazon-bedrock"; "openrouter"; "groq";
    "mistral"; "xai"; "deepseek"; "bifrost"; "kong"; "litellm";
    "portkey"; "databricks"; "neon"; "cloudflare-workers-ai";
    "snowflake-cortex";
  ]

let configured_providers ctx =
  Option.value ctx.config.Config.providers ~default:[]

let provider_env_names ctx provider_id =
  let configured =
    match List.assoc_opt provider_id (configured_providers ctx) with
    | Some provider -> provider.Config.env
    | None -> None
  in
  Provider_env.env_names ?configured provider_id

let integrations ctx =
  let ids =
    List.sort_uniq String.compare
      (known_provider_ids
      @ List.map fst (configured_providers ctx)
      @ List.map
          (fun (entry : Credential.entry) -> entry.integration_id)
          (Credential.all ctx.credentials))
  in
  List.map
    (fun id ->
      let name =
        match List.assoc_opt id (configured_providers ctx) with
        | Some { Config.name = Some name; _ } -> name
        | _ -> (
            match
              List.find_map
                (fun (snapshot : Models_catalog.snapshot) ->
                  if snapshot.provider.id = id then
                    Some snapshot.provider.name
                  else None)
                ctx.catalog
            with
            | Some name -> name
            | None -> id)
      in
      Auth_models.integration_of_store ~store:ctx.credentials ~id ~name
        ~env_names:(provider_env_names ctx id) ~getenv:Sys.getenv_opt
        ~shared:
          []
        ())
    ids

(* Configured providers.<id>.models are listed alongside the
   usable catalog models (signed out, the opencode free models). *)
let configured_models ctx =
  List.concat_map
    (fun (provider_id, provider) ->
      match provider.Config.models with
      | None -> []
      | Some models ->
          List.map
            (fun (id, _) -> { Auth_models.provider_id; id })
            models)
    (configured_providers ctx)

(* --- run --- *)

let read_fd_all fd =
  let buf = Buffer.create 1024 in
  let chunk = Bytes.create 4096 in
  let rec go () =
    match Unix.read fd chunk 0 (Bytes.length chunk) with
    | 0 -> Buffer.contents buf
    | n ->
        Buffer.add_subbytes buf chunk 0 n;
        go ()
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> go ()
  in
  go ()

(* run.ts + util/io.ts readStdinIfReady: with a message argument,
   stdin is extra context, read only if it has data or ends within
   the 1000ms grace, otherwise left unread so the open, silent
   stdin that spawn's default stdio gives a child cannot hold the
   run. The original reads a FIFO/file in full however slow its
   producer, but a spawn pipe is indistinguishable from a shell
   pipe here, so the grace applies to pipes too; once data starts
   within the grace the input is still read in full, and a
   redirected file is always immediately readable. Without a
   message argument stdin is the message and is read in full. *)
let piped_input_grace_seconds = 1.0

let read_piped_input ?(grace = piped_input_grace_seconds) ~has_message fd =
  let some_of text = match text with "" -> None | text -> Some text in
  if not has_message then some_of (read_fd_all fd)
  else
    match Platform.Process.select [ fd ] [] [] grace with
    | [], _, _ -> None
    | _ -> some_of (read_fd_all fd)
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> None

(* Worktree wiring (session-target.ts + handlers/worktree.ts):
   service over the current project checkout, config worktree
   directory applied, stored inventory seeded with the root. *)
let worktree_wiring ctx ~directory =
  let paths = Platform.Paths.current () in
  let project_id = project_id_of directory in
  let checkout =
    match Worktree.git_discover directory with
    | Some (top, _) -> top
    | None -> directory
  in
  let project =
    Cli_wire.worktree_project
      ~db:(Option.map Store_wiring.db ctx.wired)
      ~id:project_id ~worktree:checkout
  in
  (* Resolve fresh on every call: a project.update of
     commands.start after serve startup must take effect on the
     next worktree.create, as the original reads the row each
     time. *)
  let resolve_project id =
    if id = project_id then
      Some
        (Cli_wire.worktree_project
           ~db:(Option.map Store_wiring.db ctx.wired)
           ~id:project_id ~worktree:checkout)
    else
      (* The original resolves any stored project row, not only
         the serve project: worktree list/create/refresh for
         another activated project (git or plain) operate on
         that project's checkout. *)
      match ctx.wired with
      | None -> None
      | Some wired -> (
          let db = Store_wiring.db wired in
          match Sqlite_store.get_project db id with
          | Ok (Some row) ->
              Some
                (Cli_wire.worktree_project ~db:(Some db) ~id
                   ~worktree:row.Sqlite_store.worktree)
          | _ -> None)
  in
  let wiring =
    match ctx.wired with
    | Some wired ->
        (* Stored inventory in the sqlite worktree table; the
           project row must exist first (worktree.project_id
           cascades from project). *)
        let db = Store_wiring.db wired in
        ignore
          (Sqlite_store.upsert_project db ~id:project_id
             ~worktree:checkout ());
        Worktree_wire.make_sqlite ~db ~data_dir:paths.data ~resolve_project
          ?config:(Worktree_wire.config_of ctx.config) ()
    | None ->
        Worktree_wire.make ~data_dir:paths.data ~resolve_project
          ?config:(Worktree_wire.config_of ctx.config) ()
  in
  Worktree_wire.seed_root wiring project;
  (wiring, project)

let () = worktree_wiring_hook := Some worktree_wiring

(* DialogWorkspaces project resolution by session projectID: the
   session directory may be gone (location recovery), so the
   checkout comes from the project row, not git discovery. *)
let workspace_wiring_for_session ctx (session : Session.t) =
  let paths = Platform.Paths.current () in
  let checkout =
    match ctx.wired with
    | Some wired -> (
        match
          Sqlite_store.get_project (Store_wiring.db wired)
            session.Session.projectID
        with
        | Ok (Some project) -> project.Sqlite_store.worktree
        | _ ->
            if
              Sys.file_exists session.Session.location.directory
              && Sys.is_directory session.Session.location.directory
            then
              match
                Worktree.git_discover session.Session.location.directory
              with
              | Some (top, _) -> top
              | None -> session.Session.location.directory
            else Sys.getcwd ())
    | None ->
        if
          Sys.file_exists session.Session.location.directory
          && Sys.is_directory session.Session.location.directory
        then session.Session.location.directory
        else Sys.getcwd ()
  in
  let project =
    Cli_wire.worktree_project
      ~db:(Option.map Store_wiring.db ctx.wired)
      ~id:session.Session.projectID ~worktree:checkout
  in
  let resolve_project id =
    if id = session.Session.projectID then
      Some
        (Cli_wire.worktree_project
           ~db:(Option.map Store_wiring.db ctx.wired)
           ~id:session.Session.projectID ~worktree:checkout)
    else None
  in
  let wiring =
    match ctx.wired with
    | Some wired ->
        let db = Store_wiring.db wired in
        ignore
          (Sqlite_store.upsert_project db ~id:session.Session.projectID
             ~worktree:checkout ());
        Worktree_wire.make_sqlite ~db ~data_dir:paths.data
          ~resolve_project
          ?config:(Worktree_wire.config_of ctx.config) ()
    | None ->
        Worktree_wire.make ~data_dir:paths.data ~resolve_project
          ?config:(Worktree_wire.config_of ctx.config) ()
  in
  if Sys.file_exists checkout && Sys.is_directory checkout then
    Worktree_wire.seed_root wiring project;
  (wiring, project)

(* session.move (handlers/session.ts move): idle or
   source-unavailable applies now, active takes inbox handoff,
   same-directory children follow. *)
let move_session_to ctx (session : Session.t) directory =
  (* session.cd / session.move resolve ~ against paths.home
     (Global.Path.home: OPENCODE_TEST_HOME, else os.homedir()),
     not $HOME alone -- on Windows $HOME is usually unset *)
  let home =
    match (Platform.Paths.current ()).Platform.Paths.home with
    | "" -> session.Session.location.directory
    | home -> home
  in
  match
    Session_deep.resolve_destination
      ~session_directory:session.Session.location.directory ~home
      directory
  with
  | Error (Session_deep.Destination_not_found directory) ->
      Error ("Directory does not exist: " ^ directory)
  | Error (Session_deep.Destination_not_directory directory) ->
      Error ("Not a directory: " ^ directory)
  | Ok destination ->
      let rec move_one (sess : Session.t) =
        let here = sess.Session.location.directory in
        let source_unavailable = not (Sys.file_exists here) in
        if
          source_unavailable
          || not (Session_deep.is_active ctx.deep sess.Session.id)
        then begin
          Session_deep.apply_move ctx.deep ~session_id:sess.Session.id
            destination;
          sess.Session.projectID <- destination.project_id;
          sess.Session.location <-
            {
              Session.directory = destination.directory;
              workspaceID = destination.workspace_id;
            };
          sess.Session.subpath <- destination.subpath;
          persist_session ctx sess
        end
        else
          ignore
            (Session_deep.admit ctx.deep ~session_id:sess.Session.id
               ~id:(Message.create_id ()) ~kind:"move"
               ~payload:(Session_deep.move_payload destination)
               ~delivery:"steer" ~admitted_after:(Session.count sess));
        Session_store.children ctx.store sess.Session.id
        |> List.iter (fun listed ->
               if listed.Session.location.directory = here then
                 let child =
                   Option.value
                     (Session_store.get ctx.store (Session.id listed))
                     ~default:listed
                 in
                 move_one child)
      in
      move_one session;
      Ok session

(* Self command for server children (standalone/managed):
   argv0, not Sys.executable_name. executable_name resolves
   symlinks, so a child spawned through it loses the directory
   the user actually invoked from -- where sqrequest sits next
   to the occ symlink -- and free models then fail to find
   sqrequest in the server process while the TUI (argv0 dir
   searched) works. Also hand the child the sqrequest this
   process discovered, so discovery survives any argv0 shape. *)
let self_executable () =
  (match Sys.getenv_opt "OPENCODE_SQREQUEST" with
   | Some value when value <> "" -> ()
   | _ -> (
       match Sqrequest.find () with
       | Some path -> Unix.putenv "OPENCODE_SQREQUEST" path
       | None -> ()));
  if Array.length Sys.argv > 0 && Sys.argv.(0) <> "" then Sys.argv.(0)
  else Sys.executable_name

(* run --server / standalone / managed (run.ts execute over the
   client + noninteractive.ts): the original run never executes
   in-process. ServerConnection.resolve({autostart:false}) uses
   the background service when it is already up and otherwise
   starts a private standalone server for this run alone
   (--standalone forces the private server, --server names an
   explicit one). Execution therefore always happens in a
   server process, with the same provider transport (sqrequest
   host) and companion requests as serve mode; the in-process
   path this replaced could diverge from serve (free-model
   429s in run while serve worked). Prompt admitted on the
   server session, permission asks auto-replied, question forms
   cancelled with feedback, messages polled until the idle
   marker after our prompt, then rendered (reconcile shape:
   step_start / text / reasoning / tool_use / step_finish). *)
let run_signal_exit = ref 0

let run_remote ~endpoint ~(options : Run_cmd.options) ~sink ~directory ~piped =
  let base =
    let url = endpoint.Service.url in
    if String.length url > 0 && url.[String.length url - 1] = '/' then
      String.sub url 0 (String.length url - 1)
    else url
  in
  let headers =
    Service.auth_headers endpoint
    @ [ ("content-type", "application/json");
        ("x-opencode-directory", directory) ]
  in
  let request ~method_ path body =
    let curl_argv _config =
      [ "curl"; "-sS"; "-i"; "--max-time"; "30"; "-X"; method_ ]
      @ List.concat_map
          (fun (name, value) -> [ "-H"; name ^ ": " ^ value ])
          headers
      @ (match body with
         | Some _ -> [ "--data-binary"; "@-" ]
         | None -> [])
      @ [ base ^ path ]
    in
    match
      Http_engine.request ~method_ ~url:(base ^ path) ~headers ~body
        ~redirects:0 ~curl_argv
        ~deadline:(Unix.gettimeofday () +. 30.0)
        ()
    with
    | Error message ->
        Debug_log.logf "run_remote %s %s error: %s" method_ path message;
        None
    | Ok collected -> (
        Debug_log.logf "run_remote %s %s raw_bytes=%d status=%d stderr=%s"
          method_ path (String.length collected.raw)
          (Http_engine.exit_code collected.status) collected.stderr;
        Debug_log.logf "run_remote raw=%S"
          (String.sub collected.raw 0
             (min 400 (String.length collected.raw)));
        match Http_engine.split_head collected.raw with
        | Some (code, _headers, text) -> Some (code, text)
        | None -> None)
  in
  let json_request ~method_ path body =
    match request ~method_ path body with
    | Some (code, text) when code >= 200 && code < 300 ->
        if String.trim text = "" then Some Json.Null
        else (match Json.parse text with Ok json -> Some json | Error _ -> None)
    | _ -> None
  in
  let data_of json =
    match Json.find "data" json with Some data -> data | None -> json
  in
  let error_message_of text =
    match Json.parse text with
    | Ok json -> (
        let find_message value =
          match Json.find "message" value with
          | Some (Json.String message) -> Some message
          | _ -> None
        in
        match find_message (data_of json) with
        | Some message -> message
        | None -> (
            match find_message json with
            | Some message -> message
            | None -> text))
    | Error _ -> text
  in
  (* A mutating call whose failure message must surface (session
     create/update, switchAgent/switchModel, fork). *)
  let call ~method_ path body =
    match request ~method_ path body with
    | Some (code, text) when code >= 200 && code < 300 ->
        if String.trim text = "" then Ok Json.Null
        else (
          match Json.parse text with
          | Ok json -> Ok (data_of json)
          | Error _ -> Ok Json.Null)
    | Some (_, text) -> Error (error_message_of text)
    | None -> Error "request failed"
  in
  let fail ?session_id ?error message =
    Run_cmd.report_error ~sink ~format:options.Run_cmd.format ?session_id
      ?error message;
    1
  in
  let string_field name json =
    match Json.find name json with
    | Some (Json.String value) -> Some value
    | _ -> None
  in
  match Run_cmd.prepare_message options piped with
  | Error message -> fail message
  | Ok message -> (
      match Run_cmd.prepare_files ~directory options.Run_cmd.files with
      | Error message -> fail message
      | Ok file_parts ->
          let prompt_text =
            String.concat "\n\n"
              (message
              :: List.filter_map
                   (function
                     | Run_cmd.Text_file text -> Some text
                     | Run_cmd.Attachment _ -> None)
                   file_parts)
          in
          let files =
            List.filter_map
              (function
                | Run_cmd.Attachment { uri; name } ->
                    Some
                      (Json.Object
                         [ ("uri", Json.String uri);
                           ("name", Json.String name) ])
                | Run_cmd.Text_file _ -> None)
              file_parts
          in
          let model_result =
            match options.Run_cmd.model with
            | None | Some "" -> Ok None
            | Some value -> (
                match Model_ref.parse value with
                | Ok ref -> Ok (Some ref)
                | Error message -> Error message)
          in
          match model_result with
          | Error message -> fail message
          | Ok model_ref ->
          let model_json =
            match model_ref with
            | None -> None
            | Some ref ->
                Some
                  (Json.Object
                     ([ ("providerID", Json.String ref.Model_ref.provider_id);
                        ("id", Json.String ref.Model_ref.model_id) ]
                     @
                     match ref.Model_ref.variant with
                     | Some variant -> [ ("variant", Json.String variant) ]
                     | None -> []))
          in
          (* session-target.ts resolveSessionTarget: --session
             resumes or creates with that id, --continue takes
             the newest root non-archived session in this
             directory, --fork copies the resolved session. *)
          let create_session ?id () =
            let payload =
              Json.Object
                ((match id with
                  | Some id -> [ ("id", Json.String id) ]
                  | None -> [])
                @ [ ("location",
                     Json.Object
                       [ ("directory", Json.String directory) ]) ]
                @ (match options.Run_cmd.agent with
                   | Some agent -> [ ("agent", Json.String agent) ]
                   | None -> [])
                @ (match model_json with
                   | Some model -> [ ("model", model) ]
                   | None -> []))
            in
            match
              call ~method_:"POST" "/api/session"
                (Some (Json.to_string payload))
            with
            | Ok json -> (
                match string_field "id" json with
                | Some id -> Ok (id, false)
                | None -> Error "Session not found")
            | Error message -> Error message
          in
          let get_session id =
            match json_request ~method_:"GET" ("/api/session/" ^ id) None with
            | Some json -> Some (data_of json)
            | None -> None
          in
          let fork_session id =
            match
              call ~method_:"POST" ("/api/session/" ^ id ^ "/fork")
                (Some "{}")
            with
            | Ok json -> (
                match string_field "id" json with
                | Some forked -> Ok (forked, true)
                | None -> Error "Session not found")
            | Error _ -> Error "Session not found"
          in
          let target_result =
            match options.Run_cmd.session with
            | Some session_id
              when String.length session_id < 3
                   || String.sub session_id 0 3 <> "ses" ->
                Error
                  (Printf.sprintf
                     "Expected a string starting with \"ses\"\n  at \
                      [\"%s\"]"
                     (if session_id = "" then "id" else "sessionID"))
            | Some session_id -> (
                match get_session session_id with
                | Some _ ->
                    if options.Run_cmd.fork then fork_session session_id
                    else Ok (session_id, true)
                | None ->
                    if options.Run_cmd.fork then Error "Session not found"
                    else create_session ~id:session_id ())
            | None ->
                if options.Run_cmd.continue_ then
                  let latest =
                    match
                      json_request ~method_:"GET"
                        "/api/session?limit=50&order=desc" None
                    with
                    | Some json -> (
                        match data_of json with
                        | Json.Array sessions ->
                            List.find_map
                              (fun session ->
                                let root =
                                  match Json.find "parentID" session with
                                  | None | Some Json.Null -> true
                                  | _ -> false
                                in
                                let archived =
                                  match Json.find "time" session with
                                  | Some time ->
                                      Json.find "archived" time <> None
                                      && Json.find "archived" time
                                         <> Some Json.Null
                                  | None -> false
                                in
                                let here =
                                  match Json.find "location" session with
                                  | Some location ->
                                      string_field "directory" location
                                      = Some directory
                                  | None -> false
                                in
                                if root && not archived && here then
                                  string_field "id" session
                                else None)
                              sessions
                        | _ -> None)
                    | None -> None
                  in
                  match latest with
                  | Some id ->
                      if options.Run_cmd.fork then fork_session id
                      else Ok (id, true)
                  | None -> create_session ()
                else create_session ()
          in
          match target_result with
          | Error message -> fail message
          | Ok (session_id, resume) ->
              (* run.ts: title only for a fresh session (empty
                 --title falls back to the message head), archived
                 for a fresh session or a fork, before the prompt. *)
              let title =
                Run_cmd.title_update options ~resume ~message
              in
              let archived =
                Run_cmd.archived_update options ~resume
              in
              let updated =
                if title = None && not archived then Ok ()
                else
                  let payload =
                    Json.Object
                      ((match title with
                        | Some title -> [ ("title", Json.String title) ]
                        | None -> [])
                      @ if archived then [ ("archived", Json.Bool true) ]
                        else [])
                  in
                  match
                    call ~method_:"PATCH" ("/api/session/" ^ session_id)
                      (Some (Json.to_string payload))
                  with
                  | Ok _ -> Ok ()
                  | Error message -> Error message
              in
              match updated with
              | Error message -> fail ~session_id message
              | Ok () ->
              let message_id = Message.create_id () in
              let payload =
                Json.Object
                  [ ("id", Json.String message_id);
                    ("text", Json.String prompt_text);
                    ("files", Json.Array files);
                    ("delivery", Json.String "steer") ]
              in
              (* noninteractive.ts lifecycle: switchAgent, then
                 switchModel, then admit the prompt. *)
              let switch path body =
                match call ~method_:"POST" path (Some (Json.to_string body)) with
                | Ok _ -> Ok ()
                | Error message -> Error message
              in
              let switched =
                match options.Run_cmd.agent with
                | Some agent ->
                    switch
                      ("/api/session/" ^ session_id ^ "/agent")
                      (Json.Object [ ("agent", Json.String agent) ])
                | None -> Ok ()
              in
              let switched =
                match (switched, model_json) with
                | Ok (), Some model ->
                    switch
                      ("/api/session/" ^ session_id ^ "/model")
                      (Json.Object [ ("model", model) ])
                | result, _ -> result
              in
              (match switched with
               | Error message -> fail ~session_id message
               | Ok () -> (
              match
                 json_request ~method_:"POST"
                   ("/api/session/" ^ session_id ^ "/prompt")
                   (Some (Json.to_string payload))
               with
               | None -> fail ~session_id "Prompt was not promoted"
               | Some admission ->
                   (* noninteractive.ts: jobs this prompt started are
                      those started at/after the admission time;
                      older ones belong to someone else. *)
                   let since_ms =
                     let admitted =
                       match
                         Option.bind
                           (Json.find "time" (data_of admission))
                           (Json.find "created")
                       with
                       | Some (Json.Number text) ->
                           float_of_string_opt text
                       | _ -> None
                     in
                     Option.value admitted
                       ~default:(Unix.gettimeofday () *. 1000.)
                   in
                   let replied = Hashtbl.create 8 in
                   let rendered = Hashtbl.create 8 in
                   let emit type_ timestamp data =
                     match options.Run_cmd.format with
                     | Run_cmd.Default -> false
                     | Run_cmd.Json ->
                         sink.Run_cmd.stdout
                           (Run_cmd.json_line
                              (("type", Json.String type_)
                              :: ("timestamp", Json.Number timestamp)
                              :: ("sessionID", Json.String session_id)
                              :: data));
                         true
                   in
                   let number_text = function
                     | Some (Json.Number text) -> text
                     | _ -> Int64.to_string (Message.now_ms ())
                   in
                   let part_id message_id suffix =
                     let base =
                       if
                         String.length message_id > 4
                         && String.sub message_id 0 4 = "msg_"
                       then
                         String.sub message_id 4
                           (String.length message_id - 4)
                       else message_id
                     in
                     "prt_" ^ base ^ "_" ^ suffix
                   in
                   (* noninteractive.ts renderer.reconcile over one
                      settled assistant message. *)
                   let render_message m =
                     let mid =
                       Option.value (string_field "id" m) ~default:""
                     in
                     if mid = "" || Hashtbl.mem rendered mid then ()
                     else begin
                       Hashtbl.replace rendered mid ();
                       let time = Json.find "time" m in
                       let created =
                         number_text
                           (Option.bind time (Json.find "created"))
                       in
                       let completed =
                         match Option.bind time (Json.find "completed") with
                         | Some _ as value -> number_text value
                         | None -> created
                       in
                       let snapshot_field key =
                         match Json.find "snapshot" m with
                         | Some snapshot -> (
                             match Json.find key snapshot with
                             | Some value -> [ ("snapshot", value) ]
                             | None -> [])
                         | None -> []
                       in
                       let step_start =
                         Json.Object
                           ([ ("id",
                               Json.String (part_id mid "step-start"));
                              ("sessionID", Json.String session_id);
                              ("messageID", Json.String mid);
                              ("type", Json.String "step-start") ]
                           @ snapshot_field "start")
                       in
                       if not (emit "step_start" created [ ("part", step_start) ])
                       then begin
                         let agent =
                           Option.value (string_field "agent" m)
                             ~default:
                               (Option.value options.Run_cmd.agent
                                  ~default:"build")
                         in
                         let model =
                           match Json.find "model" m with
                           | Some model ->
                               Option.value (string_field "id" model)
                                 ~default:""
                           | None -> (
                               match model_ref with
                               | Some ref -> ref.Model_ref.model_id
                               | None -> "")
                         in
                         sink.Run_cmd.stderr
                           ("\n> " ^ agent ^ " · " ^ model ^ "\n\n")
                       end;
                       let ordinals = Hashtbl.create 4 in
                       let next_ordinal kind =
                         let n =
                           Option.value (Hashtbl.find_opt ordinals kind)
                             ~default:0
                         in
                         Hashtbl.replace ordinals kind (n + 1);
                         n
                       in
                       let render_text kind item =
                         if kind = "reasoning" && not options.Run_cmd.thinking
                         then ()
                         else
                           let text =
                             Option.value (string_field "text" item)
                               ~default:""
                           in
                           let ordinal = next_ordinal kind in
                           if text = "" then ()
                           else
                             let part =
                               Json.Object
                                 ([ ("id",
                                     Json.String
                                       (part_id mid
                                          (kind ^ "-"
                                          ^ string_of_int ordinal)));
                                    ("sessionID", Json.String session_id);
                                    ("messageID", Json.String mid);
                                    ("type", Json.String kind);
                                    ("text", Json.String text) ]
                                 @ (if kind = "reasoning" then
                                      [ ("metadata",
                                         Option.value
                                           (Json.find "native" item)
                                           ~default:Json.Null) ]
                                    else [])
                                 @ [ ("time",
                                      Json.Object
                                        [ ("start", Json.Number created);
                                          ("end", Json.Number completed) ]) ])
                             in
                             if emit kind completed [ ("part", part) ] then ()
                             else
                               let trimmed = String.trim text in
                               if trimmed <> "" then
                                 let line =
                                   if kind = "text" then trimmed
                                   else "Thinking: " ^ trimmed
                                 in
                                 if not sink.Run_cmd.is_tty then
                                   sink.Run_cmd.stdout (line ^ "\n")
                                 else
                                   sink.Run_cmd.stderr
                                     ("\n"
                                     ^ (if kind = "text" then line
                                        else
                                          Run_cmd.text_dim ^ "\x1b[3m" ^ line
                                          ^ "\x1b[0m" ^ Run_cmd.text_normal)
                                     ^ "\n\n")
                       in
                       let render_tool item =
                         let tool_id =
                           Option.value (string_field "id" item) ~default:""
                         in
                         let name =
                           Option.value (string_field "name" item)
                             ~default:"tool"
                         in
                         let state =
                           Option.value (Json.find "state" item)
                             ~default:Json.Null
                         in
                         let status = string_field "status" state in
                         if status = Some "streaming" || status = Some "running"
                         then ()
                         else
                           let input =
                             Option.value (Json.find "input" state)
                               ~default:(Json.Object [])
                           in
                           let content =
                             Option.value (Json.find "content" state)
                               ~default:(Json.Array [])
                           in
                           let output =
                             match content with
                             | Json.Array parts ->
                                 String.concat "\n"
                                   (List.filter_map
                                      (fun part ->
                                        if
                                          string_field "type" part
                                          = Some "text"
                                        then string_field "text" part
                                        else None)
                                      parts)
                             | _ -> ""
                           in
                           let tool_time = Json.find "time" item in
                           let start =
                             match
                               Option.bind tool_time (Json.find "ran")
                             with
                             | Some _ as value -> number_text value
                             | None ->
                                 number_text
                                   (Option.bind tool_time
                                      (Json.find "created"))
                           in
                           let finish =
                             match
                               Option.bind tool_time (Json.find "completed")
                             with
                             | Some _ as value -> number_text value
                             | None -> completed
                           in
                           let time_json =
                             Json.Object
                               [ ("start", Json.Number start);
                                 ("end", Json.Number finish) ]
                           in
                           let metadata =
                             Json.Object
                               [ ("metadata",
                                  Option.value (Json.find "metadata" state)
                                    ~default:Json.Null);
                                 ("content", content) ]
                           in
                           let error_message =
                             match Json.find "error" state with
                             | Some error -> string_field "message" error
                             | None -> None
                           in
                           let state_json =
                             if status = Some "error" then
                               Json.Object
                                 [ ("status", Json.String "error");
                                   ("input", input);
                                   ("error",
                                    Json.String
                                      (Option.value error_message
                                         ~default:""));
                                   ("metadata", metadata);
                                   ("time", time_json) ]
                             else
                               Json.Object
                                 [ ("status", Json.String "completed");
                                   ("input", input);
                                   ("output", Json.String output);
                                   ("title", Json.String name);
                                   ("metadata", metadata);
                                   ("time", time_json) ]
                           in
                           let part =
                             Json.Object
                               [ ("partID",
                                  Json.String
                                    (part_id mid ("tool-" ^ tool_id)));
                                 ("sessionID", Json.String session_id);
                                 ("messageID", Json.String mid);
                                 ("type", Json.String "tool");
                                 ("id", Json.String tool_id);
                                 ("tool", Json.String name);
                                 ("state", state_json) ]
                           in
                           if emit "tool_use" finish [ ("part", part) ] then ()
                           else
                             match (status, error_message) with
                             | Some "error", Some message ->
                                 sink.Run_cmd.stderr
                                   (Run_cmd.text_normal ^ "✗ "
                                   ^ Run_cmd.text_normal ^ name
                                   ^ " failed\n");
                                 Run_cmd.report_error ~sink
                                   ~format:Run_cmd.Default message
                             | _ ->
                                 if name = "bash" || name = "shell" then begin
                                   let command =
                                     Option.value
                                       (string_field "command" input)
                                       ~default:""
                                   in
                                   sink.Run_cmd.stderr
                                     ("\n" ^ Run_cmd.text_normal ^ "$ "
                                     ^ Run_cmd.text_normal ^ command ^ "\n");
                                   if String.trim output <> "" then
                                     sink.Run_cmd.stderr (output ^ "\n");
                                   sink.Run_cmd.stderr "\n"
                                 end
                                 else
                                   sink.Run_cmd.stderr
                                     (Run_cmd.text_normal ^ "⚙ "
                                     ^ Run_cmd.text_normal ^ name ^ " "
                                     ^ Json.to_string input ^ "\n")
                       in
                       (match Json.find "content" m with
                        | Some (Json.Array parts) ->
                            List.iter
                              (fun item ->
                                match string_field "type" item with
                                | Some "text" -> render_text "text" item
                                | Some "reasoning" ->
                                    render_text "reasoning" item
                                | Some "tool" -> render_tool item
                                | _ -> ())
                              parts
                        | _ -> ());
                       match
                         (string_field "finish" m, Json.find "tokens" m)
                       with
                       | Some finish, Some tokens ->
                           let part =
                             Json.Object
                               ([ ("id",
                                   Json.String (part_id mid "step-finish"));
                                  ("sessionID", Json.String session_id);
                                  ("messageID", Json.String mid);
                                  ("type", Json.String "step-finish");
                                  ("reason", Json.String finish) ]
                               @ snapshot_field "end"
                               @ [ ("cost",
                                    Option.value (Json.find "cost" m)
                                      ~default:(Json.Number "0"));
                                   ("tokens", tokens) ])
                           in
                           ignore
                             (emit "step_finish" completed
                                [ ("part", part) ])
                       | _ -> ()
                     end
                   in
                   (* noninteractive.ts background(): the jobs this
                      prompt started, excluding persistent shells
                      (they outlive the task on purpose; waiting on
                      one would keep the run open forever), or a
                      queued/running wake in a tracked session.
                      Only tracked sessions wake the wait: an older
                      child may itself be waiting for this run to
                      exit, and other sessions on a shared server
                      are left alone. *)
                   let job_sessions = Hashtbl.create 8 in
                   Hashtbl.replace job_sessions session_id ();
                   let waited = ref false in
                   let shown = ref 0 in
                   let list_jobs () =
                     match
                       json_request ~method_:"GET"
                         ("/api/experimental/job?sessionID=" ^ session_id
                        ^ "&descendants=true")
                         None
                     with
                     | Some json -> (
                         match data_of json with
                         | Json.Array jobs -> jobs
                         | _ -> [])
                     | None -> []
                   in
                   let job_started job =
                     match
                       Option.bind (Json.find "time" job)
                         (Json.find "started")
                     with
                     | Some (Json.Number text) ->
                         Option.value (float_of_string_opt text)
                           ~default:0.
                     | _ -> 0.
                   in
                   let persistent_shell job =
                     string_field "kind" job = Some "shell"
                     && Json.find "persistent" job = Some (Json.Bool true)
                   in
                   (* Persistent shells outlive the turn by design;
                      stop this run's remaining ones before the
                      process exits, quiet so no cancellation
                      notice wakes the session (finally in the
                      original, every exit path). *)
                   let stop_persistent_shells () =
                     list_jobs ()
                     |> List.filter (fun job ->
                            job_started job >= since_ms
                            && persistent_shell job)
                     |> List.iter (fun job ->
                            match string_field "id" job with
                            | Some id ->
                                ignore
                                  (request ~method_:"POST"
                                     ("/api/experimental/job/" ^ id
                                    ^ "/cancel?quiet=true")
                                     (Some "{}"))
                            | None -> ())
                   in
                   let finish code =
                     stop_persistent_shells ();
                     code
                   in
                   let background_pending () =
                     let running =
                       list_jobs ()
                       |> List.filter (fun job ->
                              job_started job >= since_ms
                              && string_field "status" job
                                 = Some "running"
                              && not (persistent_shell job))
                     in
                     List.iter
                       (fun job ->
                         Option.iter
                           (fun id -> Hashtbl.replace job_sessions id ())
                           (string_field "sessionID" job);
                         if string_field "kind" job = Some "subagent"
                         then
                           Option.iter
                             (fun id ->
                               Hashtbl.replace job_sessions id ())
                             (string_field "childSessionID" job))
                       running;
                     if running <> [] then `Jobs running
                     else
                       let inbox_pending =
                         Hashtbl.fold
                           (fun id () acc ->
                             acc
                             ||
                             match
                               json_request ~method_:"GET"
                                 ("/api/session/" ^ id ^ "/inbox") None
                             with
                             | Some json -> (
                                 match data_of json with
                                 | Json.Array (_ :: _) -> true
                                 | _ -> false)
                             | None -> false)
                           job_sessions false
                       in
                       if inbox_pending then `Wake
                       else
                         match
                           json_request ~method_:"GET"
                             "/api/session/active" None
                         with
                         | Some json -> (
                             match data_of json with
                             | Json.Object fields
                               when List.exists
                                      (fun (id, _) ->
                                        Hashtbl.mem job_sessions id)
                                      fields ->
                                 `Wake
                             | _ -> `Done)
                         | None -> `Done
                   in
                   let rec poll () =
                     if !run_signal_exit <> 0 then begin
                       ignore
                         (request ~method_:"POST"
                            ("/api/session/" ^ session_id ^ "/interrupt")
                            (Some "{}"));
                       finish !run_signal_exit
                     end
                     else begin
                       (* permission asks: auto once / reject+warning *)
                       (match
                          json_request ~method_:"GET"
                            ("/api/session/" ^ session_id ^ "/permission")
                            None
                        with
                        | Some json -> (
                            match data_of json with
                            | Json.Array asks ->
                                List.iter
                                  (fun ask ->
                                    match Json.find "id" ask with
                                    | Some (Json.String id)
                                      when not (Hashtbl.mem replied id) ->
                                        Hashtbl.replace replied id ();
                                        let required =
                                          match Json.find "metadata" ask with
                                          | Some metadata ->
                                              Json.find "required" metadata
                                              = Some (Json.Bool true)
                                          | None -> false
                                        in
                                        let approve =
                                          options.Run_cmd.auto && not required
                                        in
                                        if not approve then begin
                                          let action =
                                            match Json.find "action" ask with
                                            | Some (Json.String a) -> a
                                            | _ -> ""
                                          in
                                          let resources =
                                            match Json.find "resources" ask with
                                            | Some (Json.Array items) ->
                                                String.concat ", "
                                                  (List.filter_map
                                                     Json.as_string items)
                                            | _ -> ""
                                          in
                                          sink.Run_cmd.stderr
                                            ("\x1b[93m\x1b[1m! \x1b[0mpermission \
                                              requested: "
                                            ^ action ^ " (" ^ resources
                                            ^ "); auto-rejecting\n")
                                        end;
                                        ignore
                                          (request ~method_:"POST"
                                             ("/api/session/" ^ session_id
                                             ^ "/permission/" ^ id ^ "/reply")
                                             (Some
                                                (Json.to_string
                                                   (Json.Object
                                                      ([ ("decision",
                                                           Json.String
                                                             (if approve
                                                              then "once"
                                                              else "reject")) ]
                                                      @
                                                      if approve then []
                                                      else
                                                        [ ("message",
                                                           Json.String
                                                             Permission
                                                             .permission_rejected_feedback)
                                                        ])))))
                                    | _ -> ())
                                  asks
                            | _ -> ())
                        | None -> ());
                       (* question forms: cancel with feedback *)
                       (match
                          json_request ~method_:"GET"
                            ("/api/session/" ^ session_id ^ "/form") None
                        with
                        | Some json -> (
                            match data_of json with
                            | Json.Array forms ->
                                List.iter
                                  (fun form ->
                                    match Json.find "id" form with
                                    | Some (Json.String id)
                                      when not (Hashtbl.mem replied id) ->
                                        Hashtbl.replace replied id ();
                                        let question =
                                          match Json.find "metadata" form with
                                          | Some metadata ->
                                              Json.find "kind" metadata
                                              = Some (Json.String "question")
                                          | None -> false
                                        in
                                        ignore
                                          (request ~method_:"DELETE"
                                             ("/api/session/" ^ session_id
                                             ^ "/form/" ^ id
                                             ^ if question then
                                                 "?message="
                                                 ^ question_cancelled_feedback
                                               else "")
                                             None)
                                    | _ -> ())
                                  forms
                            | _ -> ())
                        | None -> ());
                       match
                         json_request ~method_:"GET"
                           ("/api/session/" ^ session_id
                           ^ "/message?limit=200&order=asc")
                           None
                       with
                       | Some json -> (
                           match data_of json with
                           | Json.Array messages ->
                               let after =
                                 let rec go seen = function
                                   | [] -> []
                                   | m :: rest ->
                                       if seen then m :: go true rest
                                       else if
                                         Json.find "id" m
                                         = Some (Json.String message_id)
                                       then go true rest
                                       else go false rest
                                 in
                                 go false messages
                               in
                               let idles =
                                 List.filter
                                   (fun m ->
                                     Json.find "type" m
                                     = Some (Json.String "idle"))
                                   after
                               in
                               let idle =
                                 match idles with
                                 | first :: _ -> Some first
                                 | [] -> None
                               in
                               (* Settled steps render as they land;
                                  the idle marker reconciles the rest. *)
                               List.iter
                                 (fun m ->
                                   if
                                     Json.find "type" m
                                     = Some (Json.String "assistant")
                                     && (idle <> None
                                        || string_field "finish" m <> None)
                                   then render_message m)
                                 after;
                               (match idle with
                                | None ->
                                    Thread.delay 0.2;
                                    poll ()
                                | Some _ -> (
                                    match background_pending () with
                                    | `Jobs running ->
                                        waited := true;
                                        if List.length running <> !shown
                                        then begin
                                          shown := List.length running;
                                          let jobs =
                                            Json.Array
                                              (List.map
                                                 (fun job ->
                                                   Json.Object
                                                     (List.filter_map
                                                        (fun name ->
                                                          Option.map
                                                            (fun value ->
                                                              ( name,
                                                                Json.String
                                                                  value ))
                                                            (string_field
                                                               name job))
                                                        [ "id"; "kind";
                                                          "title" ]))
                                                 running)
                                          in
                                          if
                                            not
                                              (emit "background_wait"
                                                 (Int64.to_string
                                                    (Message.now_ms ()))
                                                 [ ("jobs", jobs) ])
                                          then
                                            sink.Run_cmd.stdout
                                              (Run_cmd.text_dim
                                              ^ Printf.sprintf
                                                  "waiting for %d \
                                                   background job%s"
                                                  (List.length running)
                                                  (if
                                                     List.length running
                                                     = 1
                                                   then ""
                                                   else "s")
                                              ^ Run_cmd.text_normal
                                              ^ "\n")
                                        end;
                                        Thread.delay 0.2;
                                        poll ()
                                    | `Wake ->
                                        waited := true;
                                        Thread.delay 0.2;
                                        poll ()
                                    | `Done ->
                                        (* finalError: the first idle
                                           closes this prompt's turn;
                                           later ones count only as
                                           replies woken by this
                                           prompt's background jobs. *)
                                        let turns =
                                          if !waited then idles
                                          else
                                            match idles with
                                            | first :: _ -> [ first ]
                                            | [] -> []
                                        in
                                        let outcome_of idle =
                                          match Json.find "outcome" idle with
                                          | Some (Json.String o) -> o
                                          | _ -> "succeeded"
                                        in
                                        let idle =
                                          match
                                            List.find_opt
                                              (fun idle ->
                                                outcome_of idle
                                                <> "succeeded")
                                              turns
                                          with
                                          | Some idle -> idle
                                          | None -> List.hd turns
                                        in
                                        let outcome = outcome_of idle in
                                        if outcome = "succeeded" then
                                          finish 0
                                        else begin
                                      let error_json = Json.find "error" idle in
                                      let message =
                                        match error_json with
                                        | Some error -> (
                                            match
                                              string_field "message" error
                                            with
                                            | Some m -> m
                                            | None -> "Session " ^ outcome)
                                        | None -> "Session " ^ outcome
                                      in
                                      let error =
                                        match error_json with
                                        | Some error ->
                                            Some
                                              {
                                                Message.type_ =
                                                  Option.value
                                                    (string_field "type" error)
                                                    ~default:"unknown";
                                                message;
                                                status =
                                                  (match
                                                     Json.find "status" error
                                                   with
                                                   | Some (Json.Number text) ->
                                                       int_of_string_opt text
                                                   | _ -> None);
                                                retryAfterMs =
                                                  (match
                                                     Json.find "retryAfterMs"
                                                       error
                                                   with
                                                   | Some (Json.Number text) ->
                                                       int_of_string_opt text
                                                   | _ -> None);
                                                response_body =
                                                  (match
                                                     Json.find "response"
                                                       error
                                                   with
                                                   | Some response ->
                                                       string_field "body"
                                                         response
                                                   | None -> None);
                                              }
                                        | None -> None
                                      in
                                      finish
                                        (fail ~session_id ?error message)
                                        end))
                           | _ ->
                               Thread.delay 0.2;
                               poll ())
                       | None ->
                           Thread.delay 0.2;
                           poll ()
                     end
                   in
                   poll ())))


(* Lite: run executes in-process (the standalone server is not
   included); --server still talks to a full build's server through
   run_remote. Dialogue + tools are the retained core. *)
let run_local ~(options : Run_cmd.options) ~(sink : Run_cmd.sink) ~directory ~piped =
  let fail message =
    Run_cmd.report_error ~sink ~format:options.Run_cmd.format message;
    1
  in
  match Run_cmd.prepare_message options piped with
  | Error message -> fail message
  | Ok message -> (
      match Run_cmd.prepare_files ~directory options.Run_cmd.files with
      | Error message -> fail message
      | Ok file_parts -> (
          let text =
            String.concat "\n\n"
              (message
              :: List.filter_map
                   (function
                     | Run_cmd.Text_file text -> Some text
                     | Run_cmd.Attachment _ -> None)
                   file_parts)
          in
          let files =
            List.filter_map
              (function
                | Run_cmd.Attachment { uri; name } ->
                    Some
                      (Json.Object
                         [ ("uri", Json.String uri);
                           ("name", Json.String name) ])
                | Run_cmd.Text_file _ -> None)
              file_parts
          in
          let model_result =
            match options.Run_cmd.model with
            | None | Some "" -> Ok None
            | Some value -> (
                match Model_ref.parse value with
                | Ok ref -> Ok (Some ref)
                | Error message -> Error message)
          in
          match model_result with
          | Error message -> fail message
          | Ok model_ref ->
              let previous = Sys.getcwd () in
              (try Sys.chdir directory with _ -> ());
              let ctx = load_context () in
              let model =
                match model_ref with
                | Some ref ->
                    {
                      Message.id = ref.Model_ref.model_id;
                      providerID = ref.Model_ref.provider_id;
                      variant = ref.Model_ref.variant;
                    }
                | None ->
                    Option.value (default_model_ref ctx)
                      ~default:empty_model_ref
              in
              let agent_id =
                Option.value options.Run_cmd.agent
                  ~default:(default_agent_id ctx)
              in
              let session_result =
                match options.Run_cmd.session with
                | Some session_id -> (
                    match Session_store.get ctx.store session_id with
                    | Some session -> Ok session
                    | None ->
                        if options.Run_cmd.fork then
                          Error "Session not found"
                        else
                          Session_store.create ctx.store ~id:session_id
                            ~agent:agent_id ~model
                            ~location:
                              { Session.directory; workspaceID = None }
                            ()
                          |> Result.map_error (fun _ ->
                                 "Session not found"))
                | None ->
                    if options.Run_cmd.continue_ then
                      match
                        Session_store.list ctx.store ~directory
                          ~limit:50 ()
                        |> List.find_opt (fun (session : Session.t) ->
                               session.parentID = None
                               && session.time_archived = None)
                      with
                      | Some session -> Ok session
                      | None ->
                          Session_store.create ctx.store ~agent:agent_id
                            ~model
                            ~location:
                              { Session.directory; workspaceID = None }
                            ()
                          |> Result.map_error (fun _ ->
                                 "Session create failed")
                    else
                      Session_store.create ctx.store ~agent:agent_id ~model
                        ~location:{ Session.directory; workspaceID = None }
                        ()
                      |> Result.map_error (fun _ ->
                             "Session create failed")
              in
              let outcome =
                match session_result with
                | Error message -> fail message
                | Ok session ->
                    let payload =
                      Json.Object
                        ([ ("text", Json.String text) ]
                        @
                        if files = [] then []
                        else [ ("files", Json.Array files) ])
                    in
                    ignore
                      (Session_deep.admit ctx.deep
                         ~session_id:session.id
                         ~id:(Message.create_id ()) ~kind:"user" ~payload
                         ~delivery:"steer"
                         ~admitted_after:(Session.count session));
                    begin                        let ask request =
                          Permission.noninteractive_reply
                            ~auto:options.Run_cmd.auto request
                        in
                        let emit event =
                          match event with
                          | Turn.Text_delta { text; _ } ->
                              sink.stdout text
                          | _ -> ()
                        in
                        ensure_catalog ctx;
                        (match
                           stream_turn ~ask ctx ~session ~agent_id ~model
                             ~emit
                         with
                        | Ok () ->
                            sink.stdout "\n";
                            0
                        | Error message -> fail message)
                    end
              in
              close_context ctx;
              (try Sys.chdir previous with _ -> ());
              outcome))

let run_command args =
  if has_help args then begin
    print_string run_help;
    0
  end
  else if has_version args then print_version ()
  else
    match Run_cmd.parse args with
    | Error message -> error_exit run_help message
    | Ok options ->
        let sink : Run_cmd.sink =
          {
            (* process.stdout.write per event: flush each write so
               json/text consumers see events during a long turn. *)
            stdout =
              (fun text ->
                print_string text;
                flush stdout);
            stderr = prerr_string;
            is_tty = Unix.isatty Unix.stdout;
          }
        in
        (* SIGINT/SIGTERM (index.ts + shutdown-deadline.ts):
           cancel the session, persist, exit 130/143, bounded by
           the client-service shutdown deadline; a second signal
           exits at once. SIGHUP forwards as SIGTERM only with a
           terminal. The remote poll interrupts the server
           session on signal. *)
        run_signal_exit := 0;
        Run_cmd.set_cancelled false;
        noninteractive_forms := true;
        let release_deadline =
          Shutdown_deadline.install
            ~on_first:(fun signum ->
              run_signal_exit := (if signum = Sys.sigint then 130 else 143);
              Run_cmd.set_cancelled true;
              List.iter
                (fun id -> ignore (Session_execution.interrupt id))
                (Session_execution.active ()))
            ()
        in
        let restore_signals () =
          release_deadline ();
          noninteractive_forms := false
        in
        (* run.ts validates fork/worktree before reading stdin: a
           bad combination must not block on an open pipe. *)
        match Run_cmd.validate options with
        | Error message ->
            Run_cmd.report_error ~sink ~format:options.Run_cmd.format
              message;
            restore_signals ();
            1
        | Ok () ->
        flush_deps_gate ();
        let piped =
          if Unix.isatty Unix.stdin then None
          else
            read_piped_input
              ~has_message:
                (String.concat " " options.Run_cmd.message <> "")
              Unix.stdin
        in
        let directory = Sys.getcwd () in
        (* run.ts order: fork/worktree validation, merged message,
           and file preparation all fail before execute() creates
           a worktree or resolves the session target; errors go
           through reportRunError (json line on stdout under
           --format json, red UI error otherwise). *)
        let preflight =
          match Run_cmd.validate options with
          | Error _ as error -> error
          | Ok () -> (
              match Run_cmd.prepare_message options piped with
              | Error _ as error -> error
              | Ok _ -> (
                  match
                    Run_cmd.prepare_files ~directory options.Run_cmd.files
                  with
                  | Error _ as error -> error
                  | Ok _ -> Ok ()))
        in
        let worktree_directory =
          match preflight with
          | Error _ as error -> error
          | Ok () -> (
              match options.Run_cmd.worktree with
          | None -> Ok directory
          | Some worktree ->
              (* Worktree creation still runs over the local
                 wiring; the context is closed before the server
                 child starts so the two never share the DB. *)
              let ctx = load_context () in
              let result =
                let wiring, project = worktree_wiring ctx ~directory in
                let name =
                  match worktree with
                  | Run_cmd.Unnamed -> None
                  | Run_cmd.Named name -> Some name
                in
                match
                  Worktree_wire.create_location wiring ~project ~directory
                    ?name ()
                with
                | Ok location ->
                    prerr_endline (Worktree_wire.run_line location.root);
                    Ok location.directory
                | Error error -> Error (Worktree.error_message error)
              in
              close_context ctx;
              result)
        in
        (* handlers/run.ts: ServerConnection.resolve({
             autostart: false }) -- the background service when
           already up, otherwise a private standalone server for
           this run alone; --standalone forces the private
           server, --server names an explicit one. Execution is
           never in-process, so run shares serve mode's provider
           transport exactly. *)
        let outcome =
          match worktree_directory with
          | Error message ->
              Run_cmd.report_error ~sink ~format:options.Run_cmd.format
                message;
              1
          | Ok directory ->
              if options.Run_cmd.server = None then
                run_local ~options ~sink ~directory ~piped
              else (
                match
                  Service.resolve_connection
                    ?server:
                      (Option.map
                         (fun url ->
                           match Service.infer_server_url url with
                           | Ok inferred -> inferred
                           | Error _ -> url)
                         options.Run_cmd.server)
                    ~standalone:false ~autostart:false ~mismatch:`Ignore
                    ~version
                    ~standalone_command:[ self_executable (); "serve" ]
                    ~command:[ self_executable (); "serve"; "--service" ]
                    (Platform.Paths.current ()) ()
                with
                | Error message ->
                    Run_cmd.report_error ~sink
                      ~format:options.Run_cmd.format message;
                    1
                | Ok connection ->
                    run_remote
                      ~endpoint:(Service.connection_endpoint connection)
                      ~options ~sink ~directory ~piped)
        in
        restore_signals ();
        if !run_signal_exit <> 0 then !run_signal_exit else outcome


(* --- mini / root TUI --- *)

(* Mini terminal loop over Mini_live's async engine: split-footer
   repaint (append-only settled scrollback, live entries +
   blocker/prompt footer repainted in place, no alternate
   screen) while the turn runs on its own thread, so the footer
   stays editable during a turn -- typing, steer/queue admits,
   esc interrupt, permission/form footer replies. Paint is
   mutex-serialized and seq-guarded against out-of-order frames
   from the turn thread; the cursor parks at the input insertion
   point after every paint. *)
let plugin_frontend_entry = ref false

(* Lite: mini / plugin frontends are not included. *)
let mini_command ?(plugin_frontend = false) ?layout:_ ?renderer_path:_ args =
  ignore plugin_frontend;
  if has_help args then begin
    print_string mini_help;
    0
  end
  else if has_version args then print_version ()
  else begin
    prerr_endline (Lite_stub.unavailable "the mini frontend");
    1
  end

let dedup_targets targets =
  List.fold_left
    (fun kept target -> if List.mem target kept then kept else kept @ [ target ])
    [] targets

(* Lite: only builtin plugin rows exist (external plugins are not
   loaded; configured ones are announced at load). *)
let plugins_of_ctx ctx =
  let entries, _diagnostics = Lite_stub.Plugin.entries_of_config ctx.config in
  let operations =
    List.filter_map
      (fun entry ->
        match Lite_stub.Plugin.operation_of_entry entry with
        | Ok operation -> Some operation
        | Error _ -> None)
      entries
  in
  let pre, post = Lite_stub.Plugin.builtin_infos_of_operations operations in
  pre @ post

let plugin_panel_lines ctx =
  List.filter_map
    (fun (info : Lite_stub.Plugin.info) -> info.id)
    (plugins_of_ctx ctx)

(* Terminal panel rows (terminals-tab.tsx): live pty terminals
   from the server registry; empty keeps the + New terminal
   empty state. *)
let terminal_panel_lines () = []

let config_watcher_hook :
    (context -> paths:Platform.Paths.t -> directory:string -> unit)
    option ref =
  ref None

(* location.reload (app.tsx): synchronous config reload over the
   same domain rebuild the watcher performs; installed where the
   watcher is defined below. *)
let config_reload_hook :
    (context -> paths:Platform.Paths.t -> directory:string ->
     (unit, string) result)
    option ref =
  ref None

(* Serve wiring installs this so a watcher/reload rebuild also
   refreshes the server context's config.get snapshot and flags
   (dual-serve par176: the watcher rebuilt ctx entries but
   config.get kept serving the startup snapshot). *)
let config_reloaded_hook : (unit -> unit) option ref = ref None

(* Credential changes during the session (connect/delete) must
   reach the model catalog immediately: connected() syncs
   integration/model/provider in the original. *)
let refresh_connected ctx =
  (* wired credential writes replace the store object; ctx held
     the load-time snapshot, so new sign-ins were invisible *)
  (match ctx.wired with
   | Some wired -> ctx.credentials <- Store_wiring.credentials wired
   | None -> ());
  ctx.connected_ids <-
    List.sort_uniq String.compare
      (List.map
         (fun (entry : Credential.entry) -> entry.integration_id)
         (Credential.all ctx.credentials));
  ctx.connected <- List.mem Free_models.provider_id ctx.connected_ids;
  (* the load-time free transform disabled paid opencode models
     while signed out; signing in/out mid-session flips them *)
  ctx.catalog <-
    if ctx.connected then
      List.map
        (fun (snapshot : Models_catalog.snapshot) ->
          if snapshot.provider.id = Free_models.provider_id then
            {
              snapshot with
              models =
                List.map
                  (fun (model : Models_catalog.model_info) ->
                    { model with enabled = true })
                  snapshot.models;
            }
          else snapshot)
        ctx.catalog
    else
      Free_models.prepare ~getenv:Sys.getenv_opt ~connected:false
        ctx.catalog

(* ServerConnection.resolve failure shape (services/server-connection.ts
   connectError + Cause.pretty), shared by api/reload handlers;
   chunk/definition frames differ per handler file. *)
let server_connection_error ?(handler_frames = true) ~handler ~chunk
    ~resolve_at ~definition_at message =
  let frames =
    Printf.sprintf
      "\n    at cli.server-connection.resolve (/$bunfs/root/%s:%s)\n    at cli.server-connection.resolve (definition) (/$bunfs/root/chunk-11a2388v.js:2:471)"
      chunk resolve_at
    ^
    if handler_frames then
      Printf.sprintf
        "\n    at cli.%s (/$bunfs/root/chunk-q3t3fa98.js:7:24446)\n    at cli.%s (definition) (/$bunfs/root/%s:%s)"
        handler handler chunk definition_at
    else ""
  in
  if message = "--server and --standalone cannot be combined" then
    Handler_pretty
      ( Fail,
        "Error: " ^ message
        ^ "\n    at <anonymous> (/$bunfs/root/chunk-11a2388v.js:2:651)"
        ^ frames )
  else if String.starts_with ~prefix:"Could not reach server at " message then
    let detail =
      "ECONNREFUSED: Unable to connect. Is the computer able to access the url?"
    in
    Handler_pretty
      ( Fail,
        "Error: "
        ^ (if
             String.length message >= String.length detail
             && String.sub message
                  (String.length message - String.length detail)
                  (String.length detail)
                = detail
           then message
           else message ^ ": " ^ detail)
        ^ frames
        ^ " {\n  [cause]: ClientError: Transport: " ^ detail
        ^ "\n      at <anonymous> (/$bunfs/root/chunk-yskkk1tv.js:2:1067)\n      at async <anonymous> (/$bunfs/root/chunk-yskkk1tv.js:2:1315) {\n    [cause]: TypeError: "
        ^ detail
        ^ "\n        at async <anonymous> (/$bunfs/root/chunk-yskkk1tv.js:2:1031)\n        at async <anonymous> (/$bunfs/root/chunk-yskkk1tv.js:2:1315)\n  }\n}" )
  else
    (* health/unauthorized/version classes (401 included): the
       resolve message carries the client reason after the colon
       and the encoded cause after \x00 (service.ml). *)
    let headline, cause =
      match String.index_opt message '\x00' with
      | Some i ->
          ( String.sub message 0 i,
            Some
              (String.sub message (i + 1)
                 (String.length message - i - 1)) )
      | None -> (message, None)
    in
    let cause_text =
      match cause with
      | Some encoded -> (
          match String.split_on_char '\x01' encoded with
          | [ text; status ] ->
              (* UnexpectedStatus *)
              "ClientError: "
              ^ String.sub text 13 (String.length text - 13)
              ^ "\n      at <anonymous> \
                 (/$bunfs/root/chunk-yskkk1tv.js:2:1215) {\n    \
                 [cause]: Error: {\"status\":" ^ status ^ "}\n  }"
          | _ ->
              if
                String.starts_with
                  ~prefix:"ClientError: UnsupportedContentType" encoded
              then
                encoded
                ^ "\n      at v \
                   (/$bunfs/root/chunk-yskkk1tv.js:13:41698)\n      \
                   at async <anonymous> \
                   (/$bunfs/root/chunk-yskkk1tv.js:2:1164)"
              else
                encoded
                ^ "\n      at k \
                   (/$bunfs/root/chunk-yskkk1tv.js:13:41998)\n      \
                   at <anonymous> \
                   (/$bunfs/root/chunk-yskkk1tv.js:2:1156)")
      | None ->
          let reason =
            match String.index_opt headline ':' with
            | Some i when String.starts_with ~prefix:"Server at " headline
              ->
                String.sub headline (i + 1)
                  (String.length headline - i - 1)
                |> String.trim
            | _ -> headline
          in
          "ClientError: " ^ reason
          ^ "\n      at <anonymous> \
             (/$bunfs/root/chunk-yskkk1tv.js:2:1067)\n      at async \
             <anonymous> (/$bunfs/root/chunk-yskkk1tv.js:2:1315)"
    in
    Handler_pretty
      (Fail, "Error: " ^ headline ^ frames ^ " {\n  [cause]: " ^ cause_text ^ "\n}")


(* Explicit --server for one-shot commands (models/session/auth/
   stats/mcp/plugin): resolve the connection like the original
   handlers (server-connection.ts) and talk to its HTTP API
   instead of silently reading local state. [None] means no
   explicit --server: the local path runs as before. *)
let explicit_server_endpoint parsed =
  match value_of parsed "--server" with
  | None -> Ok None
  | Some url -> (
      if has_bool parsed "--standalone" then
        Error "--server and --standalone cannot be combined"
      else
        match
          Service.resolve_connection (Platform.Paths.current ())
            ~server:
              (match Service.infer_server_url url with
               | Ok inferred -> inferred
               | Error _ -> url)
            ~standalone:false ~autostart:false ~mismatch:`Ignore ~version ()
        with
        | Ok connection -> Ok (Some (Service.connection_endpoint connection))
        | Error message -> Error message)

let remote_request endpoint ~method_ path body =
  let base =
    let url = endpoint.Service.url in
    if String.length url > 0 && url.[String.length url - 1] = '/' then
      String.sub url 0 (String.length url - 1)
    else url
  in
  let headers =
    Service.auth_headers endpoint
    @ [ ("content-type", "application/json");
        ("x-opencode-directory", Sys.getcwd ()) ]
  in
  let curl_argv _config =
    [ "curl"; "-sS"; "-i"; "--max-time"; "30"; "-X"; method_ ]
    @ List.concat_map
        (fun (name, value) -> [ "-H"; name ^ ": " ^ value ])
        headers
    @ (match body with Some _ -> [ "--data-binary"; "@-" ] | None -> [])
    @ [ base ^ path ]
  in
  match
    Http_engine.request ~method_ ~url:(base ^ path) ~headers ~body
      ~redirects:0 ~curl_argv
      ~deadline:(Unix.gettimeofday () +. 30.0)
      ()
  with
  | Error _ -> None
  | Ok collected -> (
      match Http_engine.split_head collected.raw with
      | Some (code, _headers, text) -> Some (code, text)
      | None -> None)

let remote_data endpoint ~method_ path body =
  match remote_request endpoint ~method_ path body with
  | Some (code, text) when code >= 200 && code < 300 -> (
      if String.trim text = "" then Ok Json.Null
      else
        match Json.parse text with
        | Ok json ->
            Ok (match Json.find "data" json with Some data -> data | None -> json)
        | Error _ -> Error "Invalid response from server")
  | Some (code, text) -> (
      match Json.parse text with
      | Ok json -> (
          match Json.find "message" json with
          | Some (Json.String message) -> Error message
          | _ -> Error (Printf.sprintf "HTTP %d" code))
      | Error _ -> Error (Printf.sprintf "HTTP %d" code))
  | None -> Error "Could not reach server"

let remote_location_query () =
  let encode value =
    let buf = Buffer.create (String.length value) in
    String.iter
      (fun c ->
        match c with
        | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.' | '~' ->
            Buffer.add_char buf c
        | c -> Printf.bprintf buf "%%%02X" (Char.code c))
      value;
    Buffer.contents buf
  in
  "directory=" ^ encode (Sys.getcwd ())

let remote_string json name =
  match Json.find name json with Some (Json.String v) -> Some v | _ -> None

let remote_int json name =
  match Json.find name json with
  | Some (Json.Number raw) -> int_of_string_opt raw
  | _ -> None

(* dialogs/automations/mod.rs client calls, in-process against
   the same handler the HTTP server mounts: list for the active
   directory, pause/resume/run/delete by id. Run executes inline
   server-side, so callers run these on a thread. *)
let automation_request ~automations_enabled:_ _operation ?query:_ ?params:_
    () =
  Error (Lite_stub.unavailable "automations")

let generate_for_session ctx ~session_id ~prompt ~payload =
  (* handlers/session.ts session.generate: the v2.5.1 payload is
     {prompt} only; excess keys (model/history/system/output/files/
     skills) are stripped by decode, never read here. Errors map to
     ServiceUnavailableError with error.message verbatim, so the
     raw provider message wins over session-error wording. *)
  ignore payload;
  match Session_store.get ctx.store session_id with
  | None -> Error ("Session not found: " ^ session_id)
  | Some session -> (
      let agent_id =
        Option.value session.agent ~default:(default_agent_id ctx)
      in
      match Agent.resolve ctx.agents (Some agent_id) with
      | None -> Error (Printf.sprintf "Agent not found: %S" agent_id)
      | Some agent ->
          let model =
            match session.model with
            | Some model -> model
            | None -> (
                match default_model_ref ctx with
                | Some model -> model
                | None ->
                    { Message.id = ""; providerID = ""; variant = None })
          in
          let request : Session_runner.request =
            {
              session_id;
              agent;
              model;
              step = 1;
              attempt = 1;
              last_step = false;
              system =
                system_parts_for
              ~directory:(session_directory session) ~session ctx agent;
              history =
                Compaction.window_history (Session.history session)
                @ [ Message.user prompt ];
            }
          in
          let text = Buffer.create 256 in
          let usage = ref None in
          match
            Runner_routing.stream
              ~on_event:(function
                | Turn.Text_delta { text = delta; _ } ->
                    Buffer.add_string text delta
                | Turn.Step_finish { usage = step_usage; _ }
                | Turn.Finish { usage = step_usage; _ } ->
                    if step_usage <> None then usage := step_usage
                | _ -> ())
              (runner_config ~session ~tools:[] ~kind:"generate" ctx) request
          with
          | Error error ->
              Error
                (Option.value error.Session_runner.raw_message
                   ~default:error.Session_runner.error.message)
          | Ok _ ->
              let tokens = Turn.tokens_of_usage !usage in
              let number value = Json.Number (Printf.sprintf "%g" value) in
              Ok
                (Json.Object
                   [
                     ("text", Json.String (Buffer.contents text));
                     ( "tokens",
                       Json.Object
                         [
                           ("input", number tokens.input);
                           ("output", number tokens.output);
                           ("reasoning", number tokens.reasoning);
                           ( "cache",
                             Json.Object
                               [
                                 ("read", number tokens.cache_read);
                                 ("write", number tokens.cache_write);
                               ] );
                         ] );
                     ("cost", Json.Number "0");
                   ]))


let root_tui ~server_endpoint ~auto ~directory ~prompt ~session_id ~continue_ =
  (* Permission mode (permission.ts): --auto/--yolo wins, else
     cli.json session.permissions ("prompt" | "autoaccept").
     A ref so a plugin permission-mode request can switch it
     mid-conversation; the ask closure below reads it live. *)
  let auto =
    ref
      (auto
      ||
      let path =
        Filename.concat (Platform.Paths.current ()).config "cli.json"
      in
      match
        (try
           let ic = open_in_bin path in
           let text = really_input_string ic (in_channel_length ic) in
           close_in ic;
           Json.parse text
         with _ -> Error { Json.message = ""; offset = 0; line = 0; column = 0 })
      with
      | Ok json -> (
          match Json.find "session" json with
          | Some session ->
              Json.find "permissions" session
              = Some (Json.String "autoaccept")
          | None -> false)
      | Error _ -> false)
  in
  plugin_permission_auto := !auto;
  Debug_log.logf "root_tui: enter stdin_tty=%b stdout_tty=%b"
    (Unix.isatty Unix.stdin) (Unix.isatty Unix.stdout);
  let ctx = load_context ~defer_plugins:true ~defer_catalog:true () in
  Debug_log.log "root_tui: context loaded";
  (* Local frontend: run the video recovery sweep the managed
     service boot would have run. A remote --server TUI leaves
     the rows to that server. *)
  (match server_endpoint with
   | None -> start_video_recovery ctx
   | Some _ -> ());
  (* plugin/context.tsx: external TUI plugins activate
     asynchronously after the first frame (plugin loading never
     blocks startup); the startup refresh below lands their
     commands and any setup failure in the home footer *)
  (match !config_watcher_hook with
   | Some start ->
       start ctx ~paths:(Platform.Paths.current ()) ~directory
   | None -> ());
  (* root --server: the TUI reads the remote server's sessions
     (directory-scoped) and drives prompts over its API, like
     the original root handler connected to that server. Seed
     remote session rows into the local store so tabs/session
     list render them; the transport below submits remotely. *)
  (match server_endpoint with
   | None -> ()
   | Some endpoint -> (
       match
         remote_data endpoint ~method_:"GET"
           ("/api/session?limit=100&order=desc&" ^ remote_location_query ())
           None
       with
       | Ok (Json.Array rows) ->
           List.iter
             (fun row ->
               match remote_string row "id" with
               | Some id when Session_store.get ctx.store id = None ->
                   let time name =
                     match Json.find "time" row with
                     | Some t -> (
                         match Json.find name t with
                         | Some (Json.Number raw) -> Int64.of_string_opt raw
                         | _ -> None)
                     | None -> None
                   in
                   ignore
                     (Session_store.put ctx.store
                        (Session.create
                           ~projectID:
                             (Option.value (remote_string row "projectID")
                                ~default:"global")
                           ?title:(remote_string row "title")
                           ?time_created:(time "created")
                           ?time_updated:(time "updated") id))
               | _ -> ())
             rows
       | _ -> ()));
  (* Startup resolving (handlers/default.ts + app.tsx): an explicit
     --session wins over --continue; a missing --session id is the
     newSessionID the first created session takes (not created up
     front); --continue lists limit 1 desc, root, non-archived, in
     this directory, and resolving to nothing lands on home with
     the startup prompt prefilled unsent. Locally the list is
     synchronous, so no resolving frame paints; the prompt mode
     still follows Startup_target. *)
  let existing_session =
    Option.bind session_id (Session_store.get ctx.store)
  in
  let continued_session =
    if Startup_target.should_continue ~continue_ ~session_id then
      match
        Session_store.list ctx.store ~parent:Session_store.Root
          ~directory ~archived:false ~limit:1 ()
      with
      | listed :: _ ->
          (* materialize with history; listed may be metadata *)
          Some
            (Option.value
               (Session_store.get ctx.store listed.Session.id)
               ~default:listed)
      | [] -> None
    else None
  in
  let startup =
    Startup_target.resolve ~session_id
      ~session_exists:(existing_session <> None) ~continue_
      ~continued_id:
        (Option.map (fun session -> session.Session.id) continued_session)
      ~prompt
  in
  let session =
    match startup.target with
    | Startup_target.Existing_session _ ->
        Option.value existing_session ~default:(Session.create_new ())
    | Startup_target.New_session_id id ->
        Session.create
          ~location:{ Session.directory; workspaceID = None }
          id
    | Startup_target.Continued_session _ ->
        Option.value continued_session ~default:(Session.create_new ())
    | Startup_target.Home -> Session.create_new ()
  in
  let initial_prompt =
    match (prompt, startup.prompt_mode) with
    | Some text, Startup_target.Auto_submit -> Some (text, true)
    | Some text, Startup_target.Unsent -> Some (text, false)
    | _ -> None
  in
  let model, provider, variant =
    match default_model_ref ctx with
    | Some ref -> (Some ref.Message.id, Some ref.providerID, ref.variant)
    | None -> (
        (* catalog still loading off the first frame: configured /
           recent / preferred-free selection needs no catalog; the
           startup refresh fills labels and corrects the default
           when none of these apply *)
        match ctx.config.Config.model with
        | Some ref ->
            (Some ref.Model_ref.model_id, Some ref.Model_ref.provider_id,
             ref.Model_ref.variant)
        | None -> (
            match recent_model ctx with
            | Some ref -> (Some ref.Message.id, Some ref.providerID, ref.variant)
            | None ->
                if
                  (not ctx.connected)
                  && not
                       (Free_models.disable_free ~getenv:Sys.getenv_opt)
                then
                  ( Some (List.hd Models_catalog.preferred_free),
                    Some Free_models.provider_id, None )
                else (None, None, None)))
  in
  (* live session follows session.new/session.clear/tab switches
     via on_session_changed; host state below must not keep reading
     the startup session *)
  let current_session = ref session in
  (* command-specific agent/model override (config command
     agent/model): session.command runs after the composer
     selection commit, so the override wins for the turn it
     admits; consumed by the next transport call for that
     session *)
  let command_override :
      (string * string option * Message.model_ref option) option ref =
    ref None
  in
  (* session.command prompt attachments (prompt/index.tsx):
     composer files plus file/reference mentions as files, agent
     and skill mentions as agents/skills; goal.ts forwards all
     three to the kickoff prompt when any is present *)
  let goal_attachments files mentions =
    let files =
      (match Prompt_attach.files_json files with
       | Some items -> items
       | None -> [])
      @ Prompt_attach.mention_files_json mentions
    in
    ( List.map Lite_stub.json_of_message files,
      List.map Lite_stub.json_of_message (Prompt_attach.agents_json mentions),
      List.map Lite_stub.json_of_message (Prompt_attach.skills_json mentions) )
  in
  Tui_app.set_goal_command_hook
    (fun ~session_id ~text ~files ~mentions ~delivery ->
      match goal_of ctx with
      | Some goal ->
          let files, agents, skills = goal_attachments files mentions in
          Goal_wire.execute_outcome goal ~session_id
            {
              Goal_wire.text;
              files;
              agents;
              skills;
              delivery =
                (match delivery with
                 | `Steer -> Session_runner.Steer
                 | `Queue -> Session_runner.Queue);
            }
      | None -> Error "Command not found: goal");
  let transport (request : Tui_live.request) emit ask =
    (* The turn runs against the session the prompt was admitted
       to: session.new/session.clear and tab switches replace the
       live session, and the user message was appended to that
       object. Running the startup-captured [session] instead
       sent the OLD history (without the new prompt) to the model
       after /clear. Register the live object so id-keyed lookups
       (goal/compaction/subagent) resolve to it, and record the
       retained agent/model selection on it like prompt admission. *)
    let session = request.session in
    current_session := session;
    (match Session_store.get ctx.store session.Session.id with
     | Some recorded when recorded == session -> ()
     | _ -> ignore (Session_store.put ctx.store session));
    session.agent <- Some request.agent;
    if request.model.Message.id <> "" then
      session.model <- Some request.model;
    let agent_id, model =
      match !command_override with
      | Some (session_id, agent, model)
        when session_id = session.Session.id ->
          command_override := None;
          (match agent with
           | Some agent_id -> session.agent <- Some agent_id
           | None -> ());
          (match model with
           | Some model -> session.model <- Some model
           | None -> ());
          ( Option.value agent ~default:request.agent,
            Option.value model ~default:request.model )
      | _ -> (request.agent, request.model)
    in
    (* /goal server command: execute against the goal plugin, then
       the kickoff/continuation synthetic drives the turn. *)
    let prompt = String.trim request.prompt in
    let goal_text =
      if prompt = "/goal" then Some ""
      else if
        String.length prompt > 6
        && String.sub prompt 0 5 = "/goal"
        && (prompt.[5] = ' ' || prompt.[5] = '\t' || prompt.[5] = '\n'
           || prompt.[5] = '\r')
      then Some (String.sub prompt 6 (String.length prompt - 6))
      else None
    in
    (* /goal command: pause/clear/status/error drive no model
       turn; create/resume synthetic drives it (goal.ts) *)
    let goal_outcome =
      match (goal_text, goal_of ctx) with
      | Some text, Some goal ->
          (* typed /goal composer attachments + delivery parked by
             submit/dequeue (goal.ts attached kickoff prompt) *)
          let files, mentions, delivery =
            Tui_app.take_goal_submit ~session_id:session.Session.id
          in
          let files, agents, skills = goal_attachments files mentions in
          Some
            (Goal_wire.execute_outcome goal
               ~session_id:session.Session.id
               {
                 Goal_wire.text;
                 files;
                 agents;
                 skills;
                 delivery =
                   (match delivery with
                    | `Steer -> Session_runner.Steer
                    | `Queue -> Session_runner.Queue);
               })
      | _ -> None
    in
    match goal_outcome with
    | Some (Error message) -> Error message
    | Some (Ok false) -> Ok ()
    | _ ->
    (* --auto auto-accepts non-required asks once; required asks
       still go through the permission footer. *)
    let ask request =
      if !auto then
        match Permission.auto_reply ~mode:Permission.Autoaccept request with
        | Some reply -> (reply, None)
        | None -> ask request
      else ask request
    in
    Tui_live.set_structured_error None;
    match server_endpoint with
    | Some endpoint ->
        (* Remote drive: admit the prompt on the server session
           (creating it with the local id when new), then poll
           its messages and emit assistant text as it lands. *)
        let session_id = session.Session.id in
        let ensure_remote () =
          match
            remote_request endpoint ~method_:"GET"
              ("/api/session/" ^ session_id) None
          with
          | Some (200, _) -> Ok ()
          | _ ->
              let payload =
                Json.Object
                  ([ ("id", Json.String session_id);
                     ( "location",
                       Json.Object
                         [ ("directory", Json.String directory) ] );
                     ("agent", Json.String agent_id) ]
                   @
                   if model.Message.id <> "" then
                     [ ( "model",
                         Json.Object
                           ([ ("providerID", Json.String model.providerID);
                              ("id", Json.String model.id) ]
                            @
                            match model.variant with
                            | Some variant ->
                                [ ("variant", Json.String variant) ]
                            | None -> []) ) ]
                   else [])
              in
              (match
                 remote_request endpoint ~method_:"POST" "/api/session"
                   (Some (Json.to_string payload))
               with
               | Some (code, _) when code >= 200 && code < 300 -> Ok ()
               | Some (code, _) ->
                   Error (Printf.sprintf "HTTP %d" code)
               | None -> Error "Could not reach server")
        in
        (match ensure_remote () with
         | Error message -> Error message
         | Ok () ->
             let message_id = Message.create_id () in
             let payload =
               Json.Object
                 [ ("id", Json.String message_id);
                   ("text", Json.String request.prompt);
                   ("delivery", Json.String "steer") ]
             in
             (match
                remote_request endpoint ~method_:"POST"
                  ("/api/session/" ^ session_id ^ "/prompt")
                  (Some (Json.to_string payload))
              with
              | Some (code, _) when code >= 200 && code < 300 ->
                  emit (Turn.Step_start { index = 1 });
                  let emitted = Hashtbl.create 8 in
                  let deadline = Unix.gettimeofday () +. 600. in
                  let rec poll () =
                    if Unix.gettimeofday () > deadline then
                      Error "Timed out waiting for the remote session"
                    else
                      match
                        remote_data endpoint ~method_:"GET"
                          ("/api/session/" ^ session_id
                           ^ "/message?limit=200&order=asc")
                          None
                      with
                      | Ok (Json.Array messages) ->
                          let after =
                            let rec go seen = function
                              | [] -> []
                              | m :: rest ->
                                  if seen then m :: go true rest
                                  else if
                                    Json.find "id" m
                                    = Some (Json.String message_id)
                                  then go true rest
                                  else go false rest
                            in
                            go false messages
                          in
                          List.iter
                            (fun m ->
                              if
                                Json.find "type" m
                                = Some (Json.String "assistant")
                              then
                                match
                                  (remote_string m "id", Json.find "content" m)
                                with
                                | Some mid, Some (Json.Array parts) ->
                                    let text =
                                      String.concat ""
                                        (List.filter_map
                                           (fun part ->
                                             match
                                               ( Json.find "type" part,
                                                 Json.find "text" part )
                                             with
                                             | Some (Json.String "text"),
                                               Some (Json.String text) ->
                                                 Some text
                                             | _ -> None)
                                           parts)
                                    in
                                    let already =
                                      Option.value
                                        (Hashtbl.find_opt emitted mid)
                                        ~default:0
                                    in
                                    if String.length text > already then begin
                                      if already = 0 then
                                        emit
                                          (Turn.Text_start
                                             { id = mid; native = None });
                                      emit
                                        (Turn.Text_delta
                                           {
                                             id = mid;
                                             text =
                                               String.sub text already
                                                 (String.length text - already);
                                             native = None;
                                           });
                                      Hashtbl.replace emitted mid
                                        (String.length text)
                                    end
                                | _ -> ())
                            after;
                          (match
                             List.find_opt
                               (fun m ->
                                 Json.find "type" m
                                 = Some (Json.String "idle"))
                               after
                           with
                           | None ->
                               Thread.delay 0.2;
                               poll ()
                           | Some idle ->
                               Hashtbl.iter
                                 (fun mid _ ->
                                   emit
                                     (Turn.Text_end
                                        { id = mid; text = None; native = None }))
                                 emitted;
                               let outcome =
                                 Option.value (remote_string idle "outcome")
                                   ~default:"succeeded"
                               in
                               if outcome = "succeeded" then Ok ()
                               else
                                 let message =
                                   match Json.find "error" idle with
                                   | Some error ->
                                       Option.value
                                         (remote_string error "message")
                                         ~default:("Session " ^ outcome)
                                   | None -> "Session " ^ outcome
                                 in
                                 Error message)
                      | _ ->
                          Thread.delay 0.2;
                          poll ()
                  in
                  poll ()
              | Some (code, _) -> Error (Printf.sprintf "HTTP %d" code)
              | None -> Error "Could not reach server"))
    | None ->
    ensure_catalog_full ctx;
    match
      stream_turn ~ask ctx ~session ~agent_id ~model ~emit
    with
    | Ok () -> Ok ()
    | Error message ->
        Tui_live.set_structured_error
          (take_turn_error session.Session.id message);
        Error message
  in
  let paths = Platform.Paths.current () in
  let tokens, cost, _, _, _ = Tui_wiring.usage_of_session session in
  (* component/usage.tsx useUsageLimits: limits load once and
     refresh (dialog mount, turn end) keeping the loaded ones
     meanwhile. Snapshots re-feed on those same beats, so the
     fetch returns the cached Info (or Null signed out) and
     reloads in the background at most once a minute; the first
     load reports Loading (None) instead of blocking a frame on
     the Console request. *)
  let usage_cache : Json.t option ref = ref None in
  let usage_loading = ref false in
  let usage_loaded_at = ref 0. in
  let usage_service =
    Usage_limits.make_service
      ~credential:(fun () ->
        (* usage-limits.ts get(): integrations.connection.active +
           resolve, so an expiring Console OAuth token refreshes
           (and persists) instead of reading budgets/Go with a
           stale access token. A resolution failure is
           Unavailable, not signed-out. *)
        match Credential.active_entry ctx.credentials "opencode" with
        | None -> Ok None
        | Some entry -> (
            match entry.value with
            | Credential.OAuth _ ->
                Error
                  (Lite_stub.unavailable
                     "OAuth credentials (use an API key, or the full build)")
            | value -> Ok (Some value)))
      ~http:Usage_limits.engine_http
      ~refresh:Provider_refresh.request
      ~now_ms:(fun () -> int_of_float (Unix.gettimeofday () *. 1000.))
  in
  let fetch_limits () =
    let now = Unix.gettimeofday () in
    if
      (not !usage_loading)
      && (!usage_cache = None || now -. !usage_loaded_at >= 60.)
    then begin
      usage_loading := true;
      ignore
        (Thread.create
           (fun () ->
             (try
                match Usage_limits.get usage_service with
                | Ok (Some info) ->
                    usage_cache := Some (Usage_limits.info_to_json info);
                    usage_loaded_at := Unix.gettimeofday ()
                | Ok None ->
                    usage_cache := Some Json.Null;
                    usage_loaded_at := Unix.gettimeofday ()
                | Error _ ->
                    (* load() swallows the failure; the next beat
                       retries after the same throttle *)
                    usage_loaded_at := Unix.gettimeofday ()
              with _ -> usage_loaded_at := Unix.gettimeofday ());
             usage_loading := false)
           ())
    end;
    !usage_cache
  in
  let console_signed_in () =
    Usage_limits.signed_in
      (Option.map
         (fun (entry : Credential.entry) -> entry.value)
         (Credential.active_entry ctx.credentials "opencode"))
  in
  let env : Tui_data.env =
    {
      paths;
      directory;
      version;
      channel = app_channel;
      store = ctx.store;
      deep = Some ctx.deep;
      current_session_id = Some session.id;
      server_urls =
        (match server_endpoint with
         | Some endpoint -> [ endpoint.Service.url ]
         | None -> Tui_data.server_urls ~port:0xc0de ());
      signed_in = console_signed_in ();
      fetch_limits;
      project_info =
        Option.map
          (fun wired project_id ->
            match
              Sqlite_store.get_project (Store_wiring.db wired) project_id
            with
            | Ok (Some project) ->
                Some (project.Sqlite_store.name, project.worktree)
            | _ -> None)
          ctx.wired;
      fetch_update = Tui_data.curl_fetch;
      model_name = model;
      tokens;
      cost;
    }
  in
  let connect_executor =
    Option.map (fun build -> build ctx) !connect_executor_hook
  in
  (* Panel/dialog snapshots re-feed after a turn, a shell command
     and on panel/dialog open (the original reads reactive
     stores); usage follows the live session. *)
  (* MCP sidebar/dialog feed: location load connects configured
     servers once; statuses then read from the registry *)
  let mcp_registry_cache = ref None in
  let mcp_connect_started = ref false in
  let mcp_connected = ref false in
  let mcp_servers () =
    let registry =
      match !mcp_registry_cache with
      | Some registry -> registry
      | None ->
          let registry =
            Lite_stub.Mcp_wiring.of_config
              ~directory ~version
              ~managed:(Managed_policy.statements_of_entries ctx.config_entries)
              ~apps:(flag_enabled ctx "mcp_apps") ~form_state:ctx.deep
              ?kv_db:(Option.map Store_wiring.db ctx.wired)
              ?workspace_id:None ~credentials:ctx.credentials
              ?identity_service:(identity_service_of ctx)
              ~identities:[]
              ctx.config
          in
          mcp_registry_cache := Some registry;
          (* location MCP connects off the first frame; the home
             footer/sidebar read configured rows now and connected
             statuses after the startup refresh *)
          if registry.Lite_stub.Mcp_wiring.servers <> [] && not !mcp_connect_started
          then begin
            mcp_connect_started := true;
            ignore
              (Thread.create
                 (fun () ->
                   (try ignore (Lite_stub.Mcp_wiring.connect_all registry)
                    with _ -> ());
                   mcp_connected := true)
                 ())
          end
          else mcp_connected := true;
          registry
    in
    List.map
      (fun (server : Lite_stub.Mcp_wiring.server_state) ->
        {
          Tui_dialogs.name = server.name;
          status = Lite_stub.Mcp.status_to_string server.status;
          error =
            (match server.status with
             | Lite_stub.Mcp.Failed error | Lite_stub.Mcp.Needs_auth error -> Some error
             | _ -> None);
          integration_id = server.integration_id;
        })
      registry.Lite_stub.Mcp_wiring.servers
  in
  (* typed server commands (/review, /init, /automation, config,
     MCP prompt, plugin transform) execute like session.command *)
  Tui_app.server_command_hook :=
    (fun ~session_id ~name ~args ->
      match !tui_server_command_hook with
      | None -> None
      | Some execute ->
          let session =
            match Session_store.get ctx.store session_id with
            | Some _ as found -> found
            | None
              when (!current_session).Session.id = session_id ->
                (* draft session: register the live object so
                   command execution resolves it, like transport *)
                ignore (Session_store.put ctx.store !current_session);
                Some !current_session
            | None -> None
          in
          let before_agent =
            Option.bind session (fun s -> s.Session.agent)
          in
          let before_model =
            Option.bind session (fun s -> s.Session.model)
          in
          ignore (mcp_servers ());
          let registry = Option.get !mcp_registry_cache in
          let directory =
            match session with
            | Some s -> s.Session.location.directory
            | None -> directory
          in
          let result =
            execute ctx ~directory ~mcp_registry:registry ~session_id
              ~name ~args
          in
          (match (result, session) with
           | Some (Ok (Some _)), Some s
             when s.Session.agent <> before_agent
                  || s.Session.model <> before_model ->
               command_override :=
                 Some
                   ( session_id,
                     (if s.Session.agent <> before_agent then
                        s.Session.agent
                      else None),
                     if s.Session.model <> before_model then
                       s.Session.model
                     else None )
           | _ -> ());
          result);
  let workspace_name () =
    match Credential.active_entry ctx.credentials "opencode" with
    | Some entry -> (
        let metadata =
          match entry.Credential.value with
          | Credential.Key { metadata; _ } -> metadata
          | Credential.OAuth { metadata; _ } -> metadata
          | Credential.External { metadata; _ } -> metadata
        in
        match metadata with
        | Some metadata -> (
            match
              ( List.assoc_opt "orgID" metadata,
                List.assoc_opt "orgName" metadata )
            with
            | Some (Json.String org_id), Some (Json.String name)
              when name <> "" && name <> org_id ->
                Some name
            | _, Some (Json.String name) when name <> "" -> Some name
            | _ -> None)
        | None -> None)
    | None -> None
  in
  (* build_data runs on the refresh/startup threads now; serialize
     it (plugin JS hooks, MCP registry cache, session reads are not
     safe for concurrent builds) *)
  let build_data_mutex = Mutex.create () in
  (* Plugin pipe exclusivity (slot_render vs dispatch on the
     same NDJSON pipe) is NOT build_data: sharing that mutex
     made every plugin panel wait for a whole refresh build
     (git scans/catalog, seconds on a real HOME) before its
     first frame, and held the build lock for the whole
     dialog session. Separate mutex: dispatch locks only
     this, slot poll try-locks it. *)
  let plugin_pipe_mutex = Mutex.create () in
  (* Picker seed cache: the last landed available-model rows,
     persisted small in the cache dir. Opening /model right at
     startup (before the lazy catalog + discovery + plugin
     re-apply land) shows these cached/free rows immediately
     and selectable; the background landing then updates the
     open picker in place. Without it the first frame had no
     rows at all and the fill waited out catalog decode +
     discovery + plugin respawn (seconds on a real HOME). *)
  let picker_cache_path =
    Filename.concat paths.cache "model-picker-cache.json"
  in
  let picker_entry_json (e : Tui_dialog.model_entry) =
    Json.Object
      [
        ("provider_id", Json.String e.provider_id);
        ("provider_name", Json.String e.provider_name);
        ("model_id", Json.String e.model_id);
        ("name", Json.String e.name);
        ("favorite", Json.Bool e.favorite);
        ( "favorite_rank",
          match e.favorite_rank with
          | Some rank -> Json.Number (string_of_int rank)
          | None -> Json.Null );
        ( "detail_text",
          match e.detail_text with
          | Some text -> Json.String text
          | None -> Json.Null );
        ( "recent_rank",
          match e.recent_rank with
          | Some rank -> Json.Number (string_of_int rank)
          | None -> Json.Null );
        ("free", Json.Bool e.free);
        ( "family",
          match e.family with
          | Some family -> Json.String family
          | None -> Json.Null );
        ( "variants",
          Json.Array (List.map (fun v -> Json.String v) e.variants) );
        ("facts_text", Json.String e.facts_text);
        ("deprecated", Json.Bool e.deprecated);
      ]
  in
  let picker_entry_of_json value : Tui_dialog.model_entry option =
    let str key = Option.bind (Json.find key value) Json.as_string in
    let int_opt key =
      match Json.find key value with
      | Some (Json.Number text) -> int_of_string_opt text
      | _ -> None
    in
    match (str "provider_id", str "model_id", str "name") with
    | Some provider_id, Some model_id, Some name ->
        Some
          {
            Tui_dialog.provider_id;
            provider_name =
              Option.value (str "provider_name") ~default:provider_id;
            model_id;
            name;
            favorite =
              Option.value
                (Option.bind (Json.find "favorite" value) Json.as_bool)
                ~default:false;
            favorite_rank = int_opt "favorite_rank";
            detail_text = str "detail_text";
            recent_rank = int_opt "recent_rank";
            free =
              Option.value
                (Option.bind (Json.find "free" value) Json.as_bool)
                ~default:false;
            family = str "family";
            variants =
              (match
                 Option.bind (Json.find "variants" value) Json.as_array
               with
               | Some items -> List.filter_map Json.as_string items
               | None -> []);
            facts_text = Option.value (str "facts_text") ~default:"";
            deprecated =
              Option.value
                (Option.bind (Json.find "deprecated" value) Json.as_bool)
                ~default:false;
          }
    | _ -> None
  in
  let picker_seed : Tui_dialog.model_entry list option ref = ref None in
  let load_picker_seed () =
    match !picker_seed with
    | Some seed -> seed
    | None ->
        let seed =
          try
            let channel = open_in_bin picker_cache_path in
            Fun.protect
              ~finally:(fun () -> close_in_noerr channel)
              (fun () ->
                let text =
                  really_input_string channel
                    (in_channel_length channel)
                in
                match Json.parse text with
                | Ok (Json.Array items) ->
                    List.filter_map picker_entry_of_json items
                | _ -> [])
          with _ -> []
        in
        picker_seed := Some seed;
        seed
  in
  (* Cached rows merge under whatever already landed (plugin
     startup rows can be present yet hold no selectable picker
     row, which flashed No items for a frame) *)
  let merge_picker_seed models =
    let present =
      List.map
        (fun (e : Tui_dialog.model_entry) -> (e.provider_id, e.model_id))
        models
    in
    models
    @ List.filter
        (fun (e : Tui_dialog.model_entry) ->
          not (List.mem (e.provider_id, e.model_id) present))
        (load_picker_seed ())
  in
  let picker_cache_digest = ref "" in
  let persist_picker_cache models =
    if models <> [] then begin
      let text =
        Json.to_string
          (Json.Array (List.map picker_entry_json models))
      in
      let digest = Digest.to_hex (Digest.string text) in
      if digest <> !picker_cache_digest then begin
        picker_cache_digest := digest;
        picker_seed := Some models;
        ignore
          (Thread.create
             (fun () ->
               try
                 let tmp = picker_cache_path ^ ".tmp" in
                 let channel = open_out_bin tmp in
                 output_string channel text;
                 close_out channel;
                 Sys.rename tmp picker_cache_path
               with _ -> ())
             ())
      end
    end
  in
  let last_plugin_slot_texts = ref [] in
  let build_data_inner ?(light = false) () =
    ctx.refresh_connected ();
    let started = Unix.gettimeofday () in
    let result =
    let tokens, cost, _, _, _ =
      Tui_wiring.usage_of_session !current_session
    in
    let env =
      { env with
        Tui_data.tokens;
        cost;
        signed_in = console_signed_in ();
        current_session_id = Some !current_session.Session.id;
      }
    in
    let directory =
      let current = !current_session.Session.location.directory in
      if current <> "" then current else directory
    in
    let available_catalog =
      Models_catalog.available_catalog ~getenv:Sys.getenv_opt
        ~connected_ids:ctx.connected_ids ctx.catalog
    in
    Tui_wiring.data_of ~light ~built_at:started ~directory
      ~project_id:!current_session.Session.projectID
      ?project_info:env.project_info
      ~goal_enabled:
        (Lite_stub.Plugin.builtin_enabled_of_config ctx.config Goal.plugin_id)
      ~automation_enabled:(ctx.config.Config.automations <> Some false)
      ~mcp_servers:(mcp_servers ())
      ~skills:
        (if light then Tui_dialogs.Loaded []
         else
           let paths = Platform.Paths.current () in
           let sources =
             Instructions.resolve_sources
               ~config_directories:
                 [ paths.config; Filename.concat directory ".opencode" ]
               ~configured:
                 (Option.value ctx.config.Config.skills ~default:[])
               ~home:paths.home ~location:directory
           in
           Tui_dialogs.Loaded
             (List.map
                (fun (skill : Instructions.skill) ->
                  {
                    Tui_dialogs.id = skill.id;
                    skill_name = skill.name;
                    description = skill.description;
                  })
                (Instructions.load_skills ~pull:Skill_discovery.pull_memoized sources)))
      ~references:
        (if light then []
         else
           let paths = Platform.Paths.current () in
           Server_seed.references ~directory ~home:paths.home
             ~repos:paths.repos ctx.config_entries
           |> List.filter_map (fun item ->
                  match
                    ( Option.bind (Json.find "name" item) Json.as_string,
                      Option.bind (Json.find "path" item) Json.as_string )
                  with
                  | Some name, Some path ->
                      let source = Json.find "source" item in
                      let field key =
                        Option.bind source (fun source ->
                            Option.bind (Json.find key source)
                              Json.as_string)
                      in
                      Some
                        {
                          Tui_wiring.ref_name = name;
                          ref_path = path;
                          ref_description =
                            Some
                              (" "
                              ^ Option.value
                                  (match field "type" with
                                   | Some "git" -> field "repository"
                                   | _ -> field "path")
                                  ~default:path);
                          ref_hidden =
                            (match Json.find "hidden" item with
                             | Some (Json.Bool flag) -> flag
                             | _ -> false);
                        }
                  | _ -> None))
      ?default_model:
        (Option.map
           (fun (ref : Message.model_ref) -> (ref.providerID, ref.id))
           (default_model_ref ctx))
      ?config_model:ctx.config.Config.model
      ?goal:
        (* goal.tsx createGoal: the goal loads async after the
           session shows (initial signal undefined, rpc get fills
           it, changed events keep it current) -- the first frame
           never waits on it. The light build is that first frame,
           so it must not trigger goal_of construction either:
           building runs the startup sweep (kv scan + per-goal
           session checks), which on a large HOME held the light
           build (and build_data_mutex) for seconds before TUI
           entry. Light reuses an already-built instance only;
           the startup thread's full build constructs it and the
           goal lands with that snapshot. *)
        (match
           if light then
             if Plugin.builtin_enabled_of_config ctx.config Goal.plugin_id
             then !(ctx.goal)
             else None
           else goal_of ctx
         with
         | Some goal -> (
             match
               Goal_wire.rpc_get goal !current_session.Session.id
             with
             | Some state ->
                 Some
                   {
                     Tui_screens.goal_objective = state.Goal.objective;
                     goal_status =
                       (match state.Goal.status with
                        | Goal.Active -> Tui_screens.Goal_active
                        | Goal.Paused -> Tui_screens.Goal_paused
                        | Goal.Complete -> Tui_screens.Goal_complete);
                     goal_reason = state.Goal.reason;
                   }
             | None -> None)
         | None -> None)
      ~plugin_commands:
        (match !tui_plugin_commands_hook with
         | Some commands -> commands ()
         | None -> [])
      ~server_commands:
        (Server_seed.commands_with ~plugin_commands:ctx.plugin_commands
           ~entries:ctx.config_entries
           ~mcp_prompts:
             (match !mcp_registry_cache with
              | Some registry -> Lite_stub.Mcp_wiring.prompts registry
              | None -> [])
           ctx.config
         |> List.filter_map (fun command ->
                match Json.find "name" command with
                | Some (Json.String name) ->
                    Some
                      ( name,
                        match Json.find "description" command with
                        | Some (Json.String description) ->
                            Some description
                        | _ -> None )
                | _ -> None))
      ~plugin_slot_texts:
        (* Never slot_render into a plugin pipe a dispatch is
           using: the plugin is blocked awaiting dialog_result
           and discards the slot_render line, so this build
           would wait out the 120s pipe deadline holding
           build_data_mutex while the panel's Esc answer
           queues behind it (config panel toggle -> Esc ->
           composer dead, toast frozen). Serve last texts
           while a dispatch holds the pipe, like the idle
           slot poll. *)
        (match !tui_plugin_slots_hook with
         | Some slots ->
             let texts =
               fst
                 (slots
                    {
                      Lite_stub.Tui_plugin_js.default_slot_input with
                      session_id = !current_session.Session.id;
                    })
             in
             last_plugin_slot_texts := texts;
             texts
         | None -> [])
      ?plugin_panel:
        (match !tui_plugin_panel_hook with
         | Some panel -> panel ()
         | None -> None)
      ?workspace_name:(workspace_name ())
      ~models_loading:(catalog_models_pending ctx)
      ~catalog:available_catalog
      ~agents:ctx.agents ~store:ctx.store
      ~screens:
        (let screens =
           Tui_data.screens_of_env ~light
             ~plugin_lines:(plugin_panel_lines ctx)
             ~plugin_infos:(plugins_of_ctx ctx)
             ~terminal_lines:(terminal_panel_lines ()) env
         in
         if light then screens
         else
           (* DialogWorkspaces data: stored inventory for the
              current session project (checkout resolved from the
              project row, so a gone session directory still
              lists its worktrees) + session bindings *)
           let wiring, project =
             workspace_wiring_for_session ctx !current_session
           in
           {
             screens with
             Tui_screens.workspace_roots =
               Worktree.list wiring.Worktree_wire.service project;
             workspace_sessions =
               Session_store.list ctx.store
                 ~project_id:!current_session.Session.projectID
                 ~limit:200 ()
               |> List.map (fun (sess : Session.t) ->
                      {
                        Worktree.session_id = sess.Session.id;
                        parent_id = sess.Session.parentID;
                        project_id = sess.Session.projectID;
                        directory = sess.Session.location.directory;
                        workspace_id =
                          sess.Session.location.workspaceID;
                        subpath = sess.Session.subpath;
                      });
             workspace_project_id =
               !current_session.Session.projectID;
             workspace_current_directory =
               Some !current_session.Session.location.directory;
           })
      ~usage_lines:
        (Tui_data.usage_lines_of_env ~catalog:available_catalog env)
      ~usage_view:
        (Tui_data.usage_view_of_env ~catalog:available_catalog env)
      ~settings_stored:(Tui_data.settings_stored_of_env env)
      ~integrations:
        (match connect_executor with
         | Some executor -> Connect_exec.integrations executor
         | None -> [])
      ~debug_entries:
        (* dialog-debug.tsx entries(): the snapshot rows; date,
           session and model refresh at open in Tui_app. Without
           this feed the Debug dialog rendered (and copied)
           empty. *)
        (Tui_dialogs.debug_entries ~version:env.version
           ~channel:env.channel ~date:(Tui_data.flock_iso_now ())
           ~os:
             (Tui_screens.describe_os ~platform:Platform.node_platform
                ~release:(Platform.uname_field 2) ~arch:Platform.arch
                ~processor_identifier:
                  (Sys.getenv_opt "PROCESSOR_IDENTIFIER"))
           ~terminal:(Tui_screens.describe_terminal ~env:Sys.getenv_opt)
           ~session_id:(Some !current_session.Session.id)
           ~model:
             (Option.map
                (fun (ref : Message.model_ref) ->
                  ref.providerID ^ "/" ^ ref.id)
                (default_model_ref ctx)))
      ()
    in
    Tui_wiring.timing_log
      (if light then "build_data.light" else "build_data.full") started;
    if catalog_models_pending ctx then
      {
        result with
        Tui_wiring.models = merge_picker_seed result.Tui_wiring.models;
        models_loading = true;
      }
    else begin
      if not result.Tui_wiring.models_loading then
        persist_picker_cache result.Tui_wiring.models;
      result
    end
  in
  let last_data : Tui_wiring.data option ref = ref None in
  let build_data ?light () =
    Mutex.lock build_data_mutex;
    Fun.protect
      ~finally:(fun () -> Mutex.unlock build_data_mutex)
      (fun () ->
        let data = build_data_inner ?light () in
        (match !last_data with
         | Some previous when previous.Tui_wiring.built_at > data.built_at ->
             ()
         | _ -> last_data := Some data);
        data)
  in
  (* Targeted /models + /connect snapshot: ensure the lazy
     catalog, then overlay only model/integration fields on the
     last snapshot. No build_data_mutex (a startup full build
     doing git diff over many untracked files held it for
     minutes and the dialog sat empty), no git/stats/skills
     scans. The original reads reactive provider/model stores
     the same way (dialog-model.tsx useData memos). *)
  let models_data () =
    ctx.refresh_connected ();
    let available_catalog =
      Models_catalog.available_catalog ~getenv:Sys.getenv_opt
        ~connected_ids:ctx.connected_ids ctx.catalog
    in
    let base =
      match !last_data with
      | Some data -> data
      | None -> build_data ~light:true ()
    in
    let catalog = ctx.catalog in
    let data =
      {
        base with
        Tui_wiring.models =
          Tui_wiring.models_of_catalog
            ?workspace_name:(workspace_name ()) available_catalog;
        models_loading = catalog_models_pending ctx;
        model_pref_lists = Tui_wiring.model_pref_lists ();
        provider_integrations =
          Tui_wiring.provider_integrations_of available_catalog;
        agents = Tui_wiring.agents_of_registry ctx.agents;
        primary_agents = Tui_wiring.primary_agents_of_registry ctx.agents;
        agent_colors = Tui_wiring.agent_colors_of_registry ctx.agents;
        agent_models = Tui_wiring.agent_models_of_registry ctx.agents;
        config_model = ctx.config.Config.model;
        integrations =
          (match connect_executor with
           | Some executor -> Connect_exec.integrations executor
           | None -> base.integrations);
        model_variants =
          List.concat_map
            (fun (snapshot : Models_catalog.snapshot) ->
              List.filter_map
                (fun (model : Models_catalog.model_info) ->
                  if model.variants = [] then None
                  else
                    Some
                      ( model.provider_id ^ "/" ^ model.model_id,
                        List.map
                          (fun (v : Models_catalog.variant) -> v.id)
                          model.variants ))
                snapshot.models)
            catalog;
        context_limits =
          List.concat_map
            (fun (snapshot : Models_catalog.snapshot) ->
              List.map
                (fun (model : Models_catalog.model_info) ->
                  ( model.provider_id ^ "/" ^ model.model_id,
                    model.limit_context ))
                snapshot.models)
            catalog;
        cache_support =
          List.concat_map
            (fun (snapshot : Models_catalog.snapshot) ->
              List.map
                (fun (model : Models_catalog.model_info) ->
                  ( model.provider_id ^ "/" ^ model.model_id,
                    Context_usage.cost_tiers_price_cache model.cost ))
                snapshot.models)
            catalog;
        workspace_name = workspace_name ();
        default_model =
          Option.map
            (fun (ref : Message.model_ref) -> (ref.providerID, ref.id))
            (default_model_ref ctx);
        built_at = Unix.gettimeofday ();
      }
    in
    let data =
      if catalog_models_pending ctx then
        {
          data with
          Tui_wiring.models =
            merge_picker_seed
              (match data.Tui_wiring.models with
               | [] -> base.Tui_wiring.models
               | rows -> rows);
          models_loading = true;
        }
      else data
    in
    if not data.Tui_wiring.models_loading then
      persist_picker_cache data.Tui_wiring.models;
    last_data := Some data;
    data
  in
  (* Targeted /diff snapshot: screens only (bounded untracked
     walk in Tui_data), no build_data_mutex, no stats/skills/
     catalog/plugin scans. Opening /diff queued behind the full
     startup build and sat empty for 60s+ in a large repo. *)
  let diff_data () =
    let base =
      match !last_data with
      | Some data -> data
      | None -> build_data ~light:true ()
    in
    let source = base.Tui_wiring.screens.Tui_screens.diff_source in
    let diff_files, diff_source_detail =
      if source = "turn" then
        match env.current_session_id with
        | Some id -> (
            match Session_store.get env.store id with
            | Some session ->
                Tui_data.turn_diff_files
                  ~history:(Session.history session)
                  ~active:
                    (match env.deep with
                     | Some deep -> Session_deep.is_active deep id
                     | None -> false)
                  ~snapshot:
                    (Option.bind env.deep Session_deep.snapshot_of)
                  ()
            | None -> ([], Some "Diff unavailable"))
        | None -> ([], Some "Diff unavailable")
      else
        Tui_data.diff_files_of_source ~directory:env.directory
          ~mode:source
          ?base:base.Tui_wiring.screens.Tui_screens.diff_base ()
    in
    let diff_branches =
      if base.Tui_wiring.screens.Tui_screens.diff_branches = [] then
        Tui_data.diff_branches_of env.directory
      else base.Tui_wiring.screens.Tui_screens.diff_branches
    in
    let data =
      {
        base with
        Tui_wiring.screens =
          {
            base.Tui_wiring.screens with
            Tui_screens.diff_files;
            diff_source_detail;
            diff_loading = false;
            diff_branches;
          };
        built_at = Unix.gettimeofday ();
      }
    in
    last_data := Some data;
    data
  in
  (* Targeted /stats snapshot: session-store scan only, never
     waits on the workspace git walk / full build. *)
  let stats_data () =
    let base =
      match !last_data with
      | Some data -> data
      | None -> build_data ~light:true ()
    in
    let data =
      {
        base with
        Tui_wiring.screens =
          {
            base.screens with
            Tui_screens.stats_input =
              Some (Tui_data.stats_input_of_store ctx.store);
            stats_lines = Tui_data.stats_lines_of ctx.store;
          };
        built_at = Unix.gettimeofday ();
      }
    in
    last_data := Some data;
    data
  in
  (* startup snapshots built on the startup thread, delivered on
     idle ticks: one after catalog+plugins land (model labels /
     dialog data), one after MCP/update settle *)
  let startup_data : Tui_wiring.data list ref = ref [] in
  let startup_data_mutex = Mutex.create () in
  let push_startup_data ?light () =
    let data = build_data ?light () in
    Mutex.lock startup_data_mutex;
    startup_data := !startup_data @ [ data ];
    Mutex.unlock startup_data_mutex
  in
  (* Config hot reload while the TUI runs (cxu sync writes a
     provider entry): the watcher rebuilt ctx.catalog; re-feed
     the TUI data on the idle tick so an open /model picker
     shows the new relay models without a restart, like the
     original's model.updated reactivity. build_data is
     mutex-serialized; this runs on the watcher thread. *)
  config_reloaded_hook := Some (fun () -> push_startup_data ());
  (* plugin models / a deadline-outlived catalog landing in the
     background re-feed the TUI; an open /models picker rebuilds
     in place (refresh_data), a closed one just gains the rows *)
  catalog_refreshed_hook := Some (fun () -> push_startup_data ());
  (* plugin/context.tsx reconcile starts on mount, gated on
     neither catalog nor server-plugin wiring: local TUI
     plugins (config + discovered, plugins_of_ctx needs no
     catalog) activate on their own thread so slot claims land
     on the first frames. The deferred thread below re-runs
     the hook for package plugins whose entrypoints only exist
     after deferred install; the hook is idempotent per id. *)
  (* lite stage3: with no TUI plugin startup hook installed the
     light push below only duplicated the main thread's light
     first-frame build (same data, extra heap/page churn); the
     deferred thread's full push is the one that lands new state *)
  (match !tui_plugin_startup_hook with
   | Some start ->
       ignore
         (Thread.create
            (fun () ->
              (try start ctx with _ -> ());
              push_startup_data ~light:true ())
            ())
   | None -> ());
  (* Lazy catalog (memory, all tiers): the catalog decode no
     longer runs on the startup thread. Idle TUI RSS stays at the
     pre-catalog level until first use -- first prompt send
     (transport ensure_catalog), opening the model/connect dialog
     (on_catalog_needed -> refresh ensure), or a --prompt startup
     (a send is already intended). Model selection before that
     rides the config/recent/preferred-free fallback above. *)
  let catalog_wanted = ref false in
  let start_lazy_startup () =
    ignore
      (Thread.create
         (fun () ->
           (* Settle delay first (a startup prompt still gets its
              catalog immediately): catalog decode is CPU-heavy
              and contended the first frame/composer when it ran
              ahead of the delay, which exists exactly to keep
              first frames and early keystrokes uncontended. *)
           let delay_ms =
             match Sys.getenv_opt "OPENCODE_PLUGIN_LAZY_DELAY_MS" with
             | Some text -> (
                 match int_of_string_opt (String.trim text) with
                 | Some ms when ms >= 0 -> ms
                 | _ -> 250)
             | None -> 250
           in
           if prompt = None && delay_ms > 0 then
             Thread.delay (float_of_int delay_ms /. 1000.);
           if prompt <> None || not (Gc_policy.tight ()) then
             ensure_catalog ctx;
           if prompt <> None && delay_ms > 0 then
             Thread.delay (float_of_int delay_ms /. 1000.);
           let started = Unix.gettimeofday () in
           (match !tui_plugin_startup_hook with
            | Some start -> (try start ctx with _ -> ())
            | None -> ());
           Tui_wiring.timing_log "plugins.tui_lazy_load" started;
           run_deferred_plugins ctx;
           (* package TUI plugins whose entrypoints only exist
              after deferred install; idempotent per id *)
           (match !tui_plugin_startup_hook with
            | Some start -> (try start ctx with _ -> ())
            | None -> ());
           (* trim startup churn promptly; the full-build wait below
              must not delay the idle compaction that returns those
              pages (measured: deferring it left RSS ~4 MiB higher
              at t=5 s) *)
           Gc_policy.request_compact ();
           (* lite stage3: the full build (skills/references/git
              scans/workspace inventory/update fetch) waits for an
              idle window instead of stacking on the first frames
              and the user's first keystrokes; a catalog request or
              the 60 s cap ends the wait, and any dialog refresh in
              the meantime builds full data on demand *)
           let wait_deadline = Unix.gettimeofday () +. 60. in
           while
             (not !catalog_wanted)
             && Gc_policy.idle_for_now () < 4.0
             && Unix.gettimeofday () < wait_deadline
           do
             Thread.delay 0.1
           done;
           push_startup_data ();
           (* wait for the MCP connect + update check started by
              the light first-frame build, bounded so a hung server
              still lands plugin state *)
           let deadline = Unix.gettimeofday () +. 10. in
           let was_pending =
             (not !mcp_connected) || Tui_data.update_pending ()
           in
           while
             (not !mcp_connected || Tui_data.update_pending ())
             && Unix.gettimeofday () < deadline
           do
             Thread.delay 0.05
           done;
           (* already settled before the wait: the push above
              already carries MCP/update state; a third full
              build_data was pure startup CPU/heap churn *)
           if was_pending then push_startup_data ();
           (* Startup churn (config/plugin/build_data) faulted in
              init-only text and heap pages. The catalog burst used
              to request the idle compaction that trims them; with
              the catalog lazy, request it here instead. idle_tick
              runs it only once the user has been quiet, so the
              pause never lands mid-keystroke. *)
           Gc_policy.request_compact ())
         ())
  in
  Debug_log.log "root_tui: building light data";
  let light_data = build_data ~light:true () in
  start_lazy_startup ();
  Tui_app.set_memory_indicator (home_memory_enabled ctx);
  Debug_log.log "root_tui: entering Tui_wiring.run";
  let code =
    Tui_wiring.run ?model ?provider ?variant ~auto:!auto ~directory
      ?initial_prompt
      ~data:light_data
      ~hooks:
        {
          (Tui_wiring.hooks_of_env env) with
          on_pending_admit =
            (fun (entry : Tui_app.pending_prompt) ->
              (* session.inbox admission: steer promotes before
                 the next model call, queue stays parked *)
              let rec json_of_message = function
                | Message.Null -> Json.Null
                | Message.Bool value -> Json.Bool value
                | Message.Int value -> Json.Number (string_of_int value)
                | Message.Float value ->
                    Json.Number (Printf.sprintf "%g" value)
                | Message.String value -> Json.String value
                | Message.Array items ->
                    Json.Array (List.map json_of_message items)
                | Message.Object fields ->
                    Json.Object
                      (List.map
                         (fun (key, value) ->
                           (key, json_of_message value))
                         fields)
              in
              let payload =
                Json.Object
                  ([ ("text", Json.String entry.pending_text) ]
                  @
                  match Prompt_attach.files_json entry.pending_files with
                  | Some files ->
                      [ ("files", Json.Array (List.map json_of_message files)) ]
                  | None -> [])
              in
              ignore
                (Session_deep.admit_at ctx.deep
                   ~time_created:entry.pending_admitted_at
                   ~session_id:entry.pending_session_id
                   ~id:entry.pending_id ~kind:"user" ~payload
                   ~delivery:
                     (match entry.pending_delivery with
                      | Tui_app.Steer -> "steer"
                      | Tui_app.Queue -> "queue")
                   ~admitted_after:0));
          on_pending_update =
            (fun session_id inbox_id action ->
              match action with
              | `Cancel ->
                  Session_deep.cancel_inbox ctx.deep ~session_id
                    ~inbox_id
              | `Steer ->
                  ignore
                    (Session_deep.change_delivery ctx.deep ~session_id
                       ~inbox_id ~delivery:"steer")
              | `Queue ->
                  ignore
                    (Session_deep.change_delivery ctx.deep ~session_id
                       ~inbox_id ~delivery:"queue"));
          on_shell =
            (fun command ->
              (* prompt shell mode -> session.shell: the original
                 sends async; the Shell message lands in history
                 at submit (running) in transcript order, then
                 settles in place, so a busy turn and the next
                 queued prompt both see it in context. *)
              let session = !current_session in
              let directory = session_directory session in
              let id = Message.create_id () in
              let shell_id = Message.create_id () in
              let created = Message.now_ms () in
              ignore
                (Session.add_message session
                   (Message.shell ~id ~time_created:created
                      ~shellID:shell_id ~command ~status:"running" ()));
              (match Session_store.get ctx.store session.Session.id with
               | Some recorded when recorded == session -> ()
               | _ -> ignore (Session_store.put ctx.store session));
              persist_session ctx session;
              (* Register in the shell store under the message's
                 shell ID (original session.shell): the footer
                 pill counts it, the dock Shell tab lists it,
                 and ShellDisplay polls its output file live.
                 Foreground job: read inline at settle, no
                 background-result notice. *)
              let output_path = Filename.temp_file "sh_" ".out" in
              let kill = ref (fun () -> ()) in
              let job =
                Background_jobs.register
                  ~session_id:session.Session.id
                  ~kind:Background_jobs.Shell ~id:shell_id
                  ~backgrounded:false ~command ~path:output_path
                  ~cancel:(fun () -> !kill ())
                  ()
              in
              ignore
                (Thread.create
                   (fun () ->
                     let result =
                       Lite_stub.run_shell_command ~directory
                         ~register_kill:(fun f -> kill := f)
                         ~output_path command
                     in
                     let output = result.Lite_stub.output in
                     let killed =
                       job.Background_jobs.status
                       = Background_jobs.Cancelled
                     in
                     Background_jobs.settle job
                       Background_jobs.Completed "";
                     Background_jobs.consume job;
                     ignore
                       (Session.replace_message session
                          (Message.shell ~id ~time_created:created
                             ~shellID:shell_id ~command
                             ~status:(if killed then "killed" else "exited")
                             ~exit:
                               (float_of_int result.Lite_stub.exit_code)
                             ~time_completed:(Message.now_ms ())
                             ~output:
                               {
                                 Message.output;
                                 cursor = String.length output;
                                 size = String.length output;
                                 truncated = false;
                               }
                             ()));
                     persist_session ctx session)
                   ());
              Ok ());
          on_turn_started =
            (fun session ->
              (* write-ahead: session + admitted user message
                 persisted and the durable claim recorded before
                 the turn runs, so another terminal sees the
                 active turn and a dead owner leaves a resumable
                 claim (original store.claim) *)
              (* another terminal may have driven this session
                 since we loaded it; merge its turns first or
                 our new message collides on seq and is lost *)
              ignore (Session_store.reload ctx.store session.Session.id);
              persist_session ctx session;
              match ctx.wired with
              | Some wired ->
                  ignore
                    (Sqlite_store.claim_session (Store_wiring.db wired)
                       session.Session.id)
              | None -> ());
          on_turn_settled = persist_session ctx;
          on_session_changed =
            (fun session ->
              current_session := session;
              (match Session_store.get ctx.store session.Session.id with
               | Some recorded when recorded == session -> ()
               | _ -> ignore (Session_store.put ctx.store session)));
          on_catalog_needed = (fun () -> catalog_wanted := true);
          on_refresh_data =
            (fun kind ->
              (* bounded: a slow catalog fetch/decode serves the
                 models already in state within 3s and re-feeds
                 when it lands, instead of holding the picker on
                 its empty state (keys already stay live: this
                 runs on the refresh lane) *)
              if !catalog_wanted then
                ignore (ensure_catalog_deadline ctx 3.0);
              Some
                (match kind with
                 | `Models -> models_data ()
                 | `Diff -> diff_data ()
                 | `Stats -> stats_data ()
                 | `Full -> build_data ()));
          on_startup_data =
            (fun () ->
              Mutex.lock startup_data_mutex;
              let data =
                match !startup_data with
                | [] -> None
                | data :: rest ->
                    startup_data := rest;
                    Some data
              in
              Mutex.unlock startup_data_mutex;
              data);
          on_rename_submit =
            (fun session_id title ->
              match Session_store.get ctx.store session_id with
              | None -> Error ("Session not found: " ^ session_id)
              | Some target ->
                  if title = "" then begin
                    (* /rename with no argument: title.generate
                       regenerates instead of storing an empty
                       title (routes/session rename run) *)
                    (match
                       match target.Session.model with
                       | Some _ as model -> model
                       | None -> (!current_session).Session.model
                     with
                     | Some model ->
                         maybe_generate_title ctx ~regenerate:true
                           ~session:target ~model ();
                         Ok ()
                     | None ->
                         Error
                           "no model available to generate a title")
                  end
                  else begin
                    target.Session.title <- Some title;
                    Session.touch target;
                    persist_session ctx target;
                    notify_title_changed ~session_id ~title;
                    Ok ()
                  end);
          on_session_delete =
            (fun session_id ->
              let result =
                match ctx.wired with
                | Some wired ->
                    Result.map_error Store_wiring.error_to_string
                      (Store_wiring.remove_session wired session_id)
                | None -> (
                    match Session_store.remove ctx.store session_id with
                    | Ok () -> Ok ()
                    | Error (Session_store.Not_found id) ->
                        Error ("Session not found: " ^ id))
              in
              (match result with
               | Ok () ->
                   (* upstream id override + save-limit state
                      die with the session (memory only) *)
                   Upstream_session.clear ctx.upstream_session_ids
                     session_id;
                   Mutex.lock ctx.save_limits_mutex;
                   Hashtbl.remove ctx.save_limits session_id;
                   Hashtbl.remove ctx.save_limit_forced_model
                     session_id;
                   Mutex.unlock ctx.save_limits_mutex;
                   Console_watch.on_session_deleted session_id;
                   Browser_tools.on_session_deleted session_id;
                   Goal_wire.notify_deleted session_id;
                   Claude_agent.remove ~getenv:Sys.getenv_opt
                     ~storage:(Claude_agent.default_storage ())
                     session_id;
                   Tui_wiring.save_pinned
                     (List.filter
                        (fun pinned -> pinned <> session_id)
                        (Tui_wiring.load_pinned ()))
               | Error _ -> ());
              result);
          on_connect_selected =
            (fun state _value ->
              (* provider.connect entry: return to the model
                 picker after sign-in, refresh the integration
                 snapshot the dialog just opened with *)
              (match connect_executor with
               | Some executor ->
                   Connect_exec.set_on_connected executor
                     (Some
                        (fun integration_id state ->
                          Tui_app.open_after_sign_in state integration_id));
                   Tui_app.set_integrations state
                     (Connect_exec.integrations executor)
                   |> fun state -> Tui_app.open_dialog state Tui_app.Connect
               | None -> state));
          on_connect_prompt_warning =
            (fun state ->
              (* promptModelWarning entry: DialogIntegration with
                 no onConnected return -- signing in just closes *)
              (match connect_executor with
               | Some executor ->
                   Connect_exec.set_on_connected executor None;
                   Tui_app.set_integrations state
                     (Connect_exec.integrations executor)
                   |> fun state -> Tui_app.open_dialog state Tui_app.Connect
               | None -> state));
          on_mcp_toggle =
            (fun name done_ ->
              (* dialogs/mcp.rs toggle: connected disconnects,
                 anything else (re)connects; async like the
                 original client call, done_ settles the loading
                 mark (finally) and carries the error to toast
                 (call.catch(toast.error)) *)
              ignore (mcp_servers ());
              match !mcp_registry_cache with
              | None -> done_ None
              | Some registry -> (
                  match Lite_stub.Mcp_wiring.find registry name with
                  | None -> done_ None
                  | Some server ->
                      let connected = server.Lite_stub.Mcp_wiring.status = Lite_stub.Mcp.Connected in
                      ignore
                        (Thread.create
                           (fun () ->
                             done_
                               (try
                                  if connected then begin
                                    ignore
                                      (Lite_stub.Mcp_wiring.disconnect_one registry
                                         name);
                                    None
                                  end
                                  else
                                    match
                                      Lite_stub.Mcp_wiring.connect_one registry name
                                    with
                                    | Ok () -> None
                                    | Error message -> Some message
                                with e -> Some (Printexc.to_string e)))
                           ())));
          on_mcp_sign_in =
            (fun state integration server ->
              match connect_executor with
              | Some executor ->
                  Connect_exec.set_on_connected executor
                    (Some
                       (fun _integration_id state ->
                         (* dialog-mcp.tsx: DialogMcp
                            initialServer=server.name *)
                         Tui_app.open_mcp_focused state server));
                  let state =
                    Tui_app.set_integrations state
                      (Connect_exec.integrations executor)
                  in
                  let state, action =
                    Tui_app.open_connect_auto state integration
                  in
                  (match action with
                   | Tui_app.Continue -> state
                   | action -> Connect_exec.handle executor state action)
              | None -> state);
          on_connect_action =
            (fun state action ->
              match connect_executor with
              | Some executor -> Connect_exec.handle executor state action
              | None -> state);
          on_connect_poll =
            (fun state ->
              match connect_executor with
              | Some executor -> Connect_exec.poll executor state
              | None -> (state, false));
          on_secret_submit =
            (fun name value ->
              match
                env_secret_set ~session:!current_session ctx ~name
                  ~scope:Tool_hooks.Env_secret.Project ~value
              with
              | Ok _ -> Ok ()
              | Error message -> Error message);
          on_secret_remove =
            (fun name ->
              env_secret_remove ~session:!current_session ctx ~name
                ~scope:Tool_hooks.Env_secret.Project);
          on_plugin_action =
            (fun command ->
              match !plugin_action_hook with
              | Some action -> action ctx command
              | None -> Ok None);
          on_plugin_pending_dialogs =
            (fun on_dialog ->
              match !tui_plugin_pending_dialogs_hook with
              | Some present -> present on_dialog
              | None -> (false, []));
          on_automations_fetch =
            (fun directory done_ ->
              ignore
                (Thread.create
                   (fun () ->
                     let creatable =
                       ctx.config.Config.automations <> Some false
                     in
                     let result =
                       match
                         automation_request
                           ~automations_enabled:creatable
                           "experimental.automation.list"
                           ~query:[ ("directory", directory) ] ()
                       with
                       | Ok (Some (Json.Array items)) ->
                           Ok
                             (List.map Tui_automations.row_of_json
                                items)
                       | Ok _ -> Ok []
                       | Error message -> Error message
                     in
                     done_ (result, creatable))
                   ()));
          on_automation_action =
            (fun id act done_ ->
              ignore
                (Thread.create
                   (fun () ->
                     let operation =
                       match act with
                       | `Pause -> "experimental.automation.pause"
                       | `Resume -> "experimental.automation.resume"
                       | `Run -> "experimental.automation.run"
                       | `Delete -> "experimental.automation.delete"
                     in
                     let result =
                       automation_request
                         ~automations_enabled:
                           (ctx.config.Config.automations <> Some false)
                         operation ~params:[ ("automationID", id) ] ()
                     in
                     done_
                       (match result with
                        | Ok data ->
                            ( Option.map Tui_automations.row_of_json
                                data,
                              None )
                        | Error message -> (None, Some message)))
                   ()));
          on_permission_mode =
            (fun permission ->
              auto := permission = "autoaccept";
              plugin_permission_auto := !auto);
          on_plugin_panel_close =
            (fun () ->
              match !tui_plugin_panel_close_hook with
              | Some close -> close ()
              | None -> ());
          on_plugin_slots =
            (fun input ->
              (* Idle-tick poll on the UI thread: a refresh thread
                 holds build_data_mutex for a whole full build
                 (git scans, catalog projections), and blocking
                 here queued keystrokes behind it -- the first-key
                 echo lag at startup. Serve the last texts while a
                 build is in flight; the next tick re-polls. *)
              (* Never unlock a mutex this thread did not
                 acquire: the old else-branch unlocked
                 build_data_mutex even when try_lock failed
                 because a refresh thread held it, breaking
                 its mutual exclusion (the mid-turn ticker
                 polls slots every 125ms, so the race is
                 routine while a build runs). *)
              if not (Mutex.try_lock build_data_mutex) then
                (!last_plugin_slot_texts, [])
              else if not (Mutex.try_lock plugin_pipe_mutex) then begin
                Mutex.unlock build_data_mutex;
                (!last_plugin_slot_texts, [])
              end
              else
                Fun.protect
                  ~finally:(fun () ->
                    Mutex.unlock plugin_pipe_mutex;
                    Mutex.unlock build_data_mutex)
                  (fun () ->
                    match !tui_plugin_slots_hook with
                    | Some slots ->
                        let texts, events = slots input in
                        last_plugin_slot_texts := texts;
                        (texts, events)
                    | None -> ([], [])));
          on_plugin_command =
            (fun on_dialog on_toast id input session_id ->
              Mutex.lock plugin_pipe_mutex;
              Fun.protect
                ~finally:(fun () -> Mutex.unlock plugin_pipe_mutex)
                (fun () ->
                  match !tui_plugin_dispatch_hook with
                  | Some dispatch ->
                      dispatch on_dialog on_toast id input session_id
                  | None -> ([], None, None, None, None, None, None)));
          on_service_restart =
            (fun () ->
              Error (Lite_stub.unavailable "the background server"));
          on_location_reload =
            (fun () ->
              match !config_reload_hook with
              | Some reload ->
                  reload ctx ~paths:(Platform.Paths.current ())
                    ~directory
              | None -> Ok ());
          on_workspace_delete =
            (fun directory ->
              let wiring, project =
                workspace_wiring_for_session ctx !current_session
              in
              ignore
                (Worktree.remove wiring.Worktree_wire.service project
                   {
                     Worktree.project_id =
                       !current_session.Session.projectID;
                     directory;
                     force = false;
                   }));
          on_workspace_refresh =
            (fun () ->
              let wiring, project =
                workspace_wiring_for_session ctx !current_session
              in
              ignore
                (Worktree.refresh wiring.Worktree_wire.service project));
          on_open_new_worktree =
            (fun project_id name ->
              (* dialog-open.tsx onConfirm: worktree.create then
                 navigate home at the created directory *)
              let wiring, _current =
                workspace_wiring_for_session ctx !current_session
              in
              let checkout =
                match ctx.wired with
                | Some wired -> (
                    match
                      Sqlite_store.get_project (Store_wiring.db wired)
                        project_id
                    with
                    | Ok (Some project) -> Some project.Sqlite_store.worktree
                    | _ -> None)
                | None -> None
              in
              match checkout with
              | None -> Error "Unable to determine project"
              | Some checkout ->
                  let project =
                    Cli_wire.worktree_project
                      ~db:(Option.map Store_wiring.db ctx.wired)
                      ~id:project_id ~worktree:checkout
                  in
                  (match
                     Worktree.create wiring.Worktree_wire.service project
                       {
                         Worktree.project_id;
                         from = Some checkout;
                         branch = None;
                         directory = None;
                         name;
                       }
                   with
                   | Error error -> Error (Worktree.error_message error)
                   | Ok created ->
                       let fresh =
                         Session.create_new ~projectID:project_id
                           ~location:
                             {
                               Session.directory = created.Worktree.directory;
                               workspaceID = None;
                             }
                           ()
                       in
                       ignore (Session_store.put ctx.store fresh);
                       persist_session ctx fresh;
                       current_session := fresh;
                       Ok fresh));
          on_workspace_move =
            (fun state mode selection ->
              let session = !current_session in
              let directory_result =
                match selection with
                | Worktree.Directory { directory; _ } -> Ok directory
                | Worktree.New name ->
                    let wiring, project =
                      workspace_wiring_for_session ctx session
                    in
                    (match
                       Worktree.create wiring.Worktree_wire.service
                         project
                         {
                           Worktree.project_id =
                             session.Session.projectID;
                           from = Some project.Worktree.worktree;
                           branch = None;
                           directory = None;
                           name =
                             (if String.trim name = "" then None
                              else Some (String.trim name));
                         }
                     with
                     | Ok created -> Ok created.Worktree.directory
                     | Error error ->
                         Error (Worktree.error_message error))
              in
              match directory_result with
              | Error _ as e -> e
              | Ok directory ->
                  if mode = `Move || state.Tui_app.workspace_recovery
                  then
                    match move_session_to ctx session directory with
                    | Ok moved ->
                        current_session := moved;
                        Ok moved
                    | Error _ as e -> e
                  else
                    (* ordinary Enter: navigate home at the
                       location (new empty session there) *)
                    let home =
                      match
                        (Platform.Paths.current ()).Platform.Paths.home
                      with
                      | "" -> directory
                      | home -> home
                    in
                    (match
                       Session_deep.resolve_destination
                         ~session_directory:
                           session.Session.location.directory
                         ~home directory
                     with
                     | Error
                         (Session_deep.Destination_not_found directory) ->
                         Error
                           ("Directory does not exist: " ^ directory)
                     | Error
                         (Session_deep.Destination_not_directory
                            directory) ->
                         Error ("Not a directory: " ^ directory)
                     | Ok destination ->
                         let fresh =
                           Session.create_new
                             ~projectID:destination.project_id
                             ~location:
                               {
                                 Session.directory =
                                   destination.directory;
                                 workspaceID =
                                   destination.workspace_id;
                               }
                             ?subpath:destination.subpath ()
                         in
                         ignore (Session_store.put ctx.store fresh);
                         persist_session ctx fresh;
                         current_session := fresh;
                         Ok fresh));
          on_cd_directory =
            (fun _state input ->
              (* prompt/index.tsx session.cd: session.move with
                 the raw input; on success the recent is touched
                 under the SOURCE project *)
              let session = !current_session in
              let source_project_id = session.Session.projectID in
              match move_session_to ctx session input with
              | Ok moved ->
                  current_session := moved;
                  Tui_wiring.directory_recents_touch source_project_id
                    moved.Session.location.directory;
                  Ok moved
              | Error _ as e -> e);
          on_directory_recent_remove =
            (fun directory ->
              Tui_wiring.directory_recents_remove
                !current_session.Session.projectID directory);
          on_command =
            (fun name ->
              if name = "session.compact" then begin
                (* Manual /compact must reach the session: admit
                   + wake on the live session, not just a toast. *)
                compact_session_tui ctx !current_session.Session.id;
                true
              end
              else if name = "goal" || String.starts_with ~prefix:"goal:" name
              then
                let goal_text =
                  if String.length name > 5 then
                    String.sub name 5 (String.length name - 5)
                  else ""
                in
                match goal_of ctx with
                | Some goal ->
                    ignore
                      (Goal_wire.execute goal
                         ~session_id:!current_session.Session.id
                         {
                           Goal_wire.text = goal_text;
                           files = [];
                           agents = [];
                           skills = [];
                           delivery = Session_runner.Steer;
                         });
                    true
                | None -> true
              else if String.starts_with ~prefix:"memory:" name then begin
                let args =
                  String.sub name 7 (String.length name - 7)
                in
                Tui_app.notify_memory_result
                  (apply_memory_command ctx args);
                true
              end
              else if String.starts_with ~prefix:"fps:" name then begin
                let args =
                  String.sub name 4 (String.length name - 4)
                in
                Tui_app.notify_memory_result (apply_fps_command args);
                true
              end
              else if String.starts_with ~prefix:"btw:" name then begin
                (* btw.tsx: session.generate with the side-question
                   instructions, off the UI thread; the result
                   mailbox opens the Answer dialog / error toast
                   and settles the pending spinner *)
                let question =
                  String.sub name 4 (String.length name - 4)
                in
                let session_id = !current_session.Session.id in
                ignore
                  (Thread.create
                     (fun () ->
                       let result =
                         try
                           match
                             generate_for_session ctx ~session_id
                               ~prompt:
                                 (Tui_app.btw_generate_prompt question)
                               ~payload:Json.Null
                           with
                           | Ok (Json.Object fields) -> (
                               match List.assoc_opt "text" fields with
                               | Some (Json.String text) -> Ok text
                               | _ -> Ok "")
                           | Ok _ -> Ok ""
                           | Error message -> Error message
                         with exn -> Error (Printexc.to_string exn)
                       in
                       Tui_app.notify_btw_result ~question result)
                     ());
                true
              end
              else true);
        }
      ~transport session
  in
  persist_session ctx !current_session;
  if !current_session != session then persist_session ctx session;
  let pending = Tui_wiring.take_pending_mode () in
  (match pending with
   | Some (mode, descriptor) ->
       pending_frontend :=
         Some (mode, !current_session.Session.id, descriptor)
   | None -> ());
  (* app.tsx epilogue banner, printed after the TUI closes (not
     when switching frontends on the same session) *)
  let epilogue = Tui_wiring.take_epilogue () in
  (match (epilogue, pending) with
   | Some (session_info, updated_version), None -> (
       match
         Tui.epilogue_text ?session:session_info ?updated_version ()
       with
       | Some text -> print_endline text
       | None -> ())
   | _ -> ());
  close_context ctx;
  code

(* --- auth / models --- *)

(* --- auth login/logout/export/import/switch execution ---
   Handlers mirror packages/cli/src/commands/handlers/auth/*.ts:
   login/logout/switch run the Auth_login flow with clack-shaped
   output (intro/log/spinner/outro, log.error + outro "Failed" and
   exit 1 on error, handlePromptErrors); export/import print plain
   JSON / summary with the error message on stderr and exit 1.
   Credentials persist through Store_wiring (SQLite) when wired. *)

let auth_interactive () = Unix.isatty Unix.stdin && Unix.isatty Unix.stdout

let clack_lines prefix message =
  String.split_on_char '\n' message
  |> List.iteri (fun index line ->
         if index = 0 then Printf.printf "%s  %s\n" prefix line
         else Printf.printf "\xe2\x94\x82  %s\n" line);
  flush stdout

(* Open [url] in the default browser, detached, output discarded.
   Windows uses explorer.exe, not [cmd /c start]: start re-parses the
   URL as shell syntax, so the [&] in an OAuth query string would
   split it into separate commands; explorer takes the URL as one
   argument and hands it to the default browser.  Unix keeps the
   historical xdg-open/open choice.  Spawn failure on Unix still
   exits 127 in the child (best effort, [Ok]); on Windows
   CreateProcess raises in the parent, reported as [Error]. *)
let open_url_detached url =
  match Platform.Open.argv url with
  | None -> Error "Could not open the browser"
  | Some argv -> (
      let program = argv.(0) in
      try
        let devnull =
          Unix.openfile Platform.Process.devnull_path [ Unix.O_CLOEXEC; Unix.O_WRONLY ]
            0o600
        in
        Fun.protect
          ~finally:(fun () -> try Unix.close devnull with _ -> ())
          (fun () ->
            ignore
              (Platform.Process.spawn ~prog:program ~argv
                 ~stdin:Unix.stdin ~stdout:devnull ~stderr:devnull ());
            Ok ())
      with _ -> Error "Could not open the browser")

let auth_emit = function
  | Auth_login.Intro message ->
      Printf.printf "\xe2\x94\x8c  %s\n" message;
      flush stdout
  | Auth_login.Outro message ->
      Printf.printf "\xe2\x94\x82\n\xe2\x94\x94  %s\n\n" message;
      flush stdout
  | Auth_login.Spinner_start message ->
      Printf.printf "\xe2\x97\x87  %s\n" message;
      flush stdout
  | Auth_login.Spinner_stop (message, code) ->
      clack_lines (if code = 0 then "\xe2\x97\x86" else "\xe2\x96\xa0")
        message
  | Auth_login.Log_info message -> clack_lines "\xe2\x97\x8f" message
  | Auth_login.Log_step message -> clack_lines "\xe2\x97\x86" message
  | Auth_login.Log_success message -> clack_lines "\xe2\x97\x86" message
  | Auth_login.Log_error message -> clack_lines "\xe2\x96\xa0" message
  | Auth_login.Log_message message -> clack_lines "\xe2\x94\x82" message
  | Auth_login.Open_url url ->
      (* ui/prompt.ts openUrl: best effort, URL already printed. *)
      ignore (open_url_detached url)

let auth_fail message =
  (* handlePromptErrors: log.error + outro "Failed", exit 1. The
     intro line is absent when the failure precedes intro (the
     requireInteractive checks), matching the original. *)
  Printf.printf "\xe2\x94\x82\n";
  clack_lines "\xe2\x96\xa0" message;
  Printf.printf "\xe2\x94\x82\n\xe2\x94\x94  Failed\n\n";
  flush stdout;
  1

let auth_connections ctx id =
  claude_agent_connection_status id
    (Auth_models.connections ~store:ctx.credentials ~integration_id:id
    ~env_names:(provider_env_names ctx id) ~getenv:Sys.getenv_opt
    ~shared:
      []
    ())

(* integration.list equivalent: built-in console/plan/plugin
   integrations, then catalog/configured/credential-only providers
   with key+env methods. Names prefer config, then catalog. *)
(* models-dev plugin activation registers catalog integrations
   (plugin/models-dev.ts integration.transform); before activation
   only builtin/configured/credential integrations exist, so e.g.
   anthropic is IntegrationNotFound until plugins load. *)
(* JS name.localeCompare approximation: case-insensitive, and
   punctuation weighs after letters (ICU variable weighting puts
   "ai&" after "AI/ML API", before "AIGROW"); map '&' to '`',
   between '/' and letters. *)
let locale_compare_name a b =
  let key name =
    String.map
      (fun c -> if c = '&' then '`' else Char.lowercase_ascii c)
      name
  in
  let by_key = String.compare (key a) (key b) in
  if by_key <> 0 then by_key else String.compare a b

let auth_integrations_of ~activated ~config ~entries ~catalog ~credentials :
    Auth_login.integration list =
  let configured = Option.value config.Config.providers ~default:[] in
  let snapshot_of id =
    List.find_opt
      (fun (snap : Models_catalog.snapshot) -> snap.provider.id = id)
      catalog
  in
  let env_names id =
    let configured_env =
      match List.assoc_opt id configured with
      | Some provider -> provider.Config.env
      | None -> None
    in
    match id with
    | "amazon-bedrock" -> [ "AWS_BEARER_TOKEN_BEDROCK" ]
    | "google-vertex" -> [ "GOOGLE_VERTEX_API_KEY" ]
    | _ -> (
        let known = Provider_env.env_names ?configured:configured_env id in
        if known <> [] then known
        else
          (* models-dev.ts: env names are the catalog environment *)
          match snapshot_of id with
          | Some snap -> snap.environment
          | None -> [])
  in
  let connections id =
    claude_agent_connection_status id
      (Auth_models.connections ~store:credentials ~integration_id:id
         ~env_names:(env_names id) ~getenv:Sys.getenv_opt ~shared:[]
         ())
  in
  let catalog_name id =
    List.find_map
      (fun (snapshot : Models_catalog.snapshot) ->
        if snapshot.provider.id = id then Some snapshot.provider.name
        else None)
      catalog
  in
  let name_of id =
    match List.assoc_opt id configured with
    | Some { Config.name = Some name; _ } -> name
    | _ -> (
        (* provider plugin integration transforms rename these *)
        match id with
        | "xai" -> "xAI"
        | "bifrost" -> "Bifrost"
        | "kong" -> "Kong AI Gateway"
        | "litellm" -> "LiteLLM"
        | "portkey" -> "Portkey"
        | _ -> Option.value (catalog_name id) ~default:id)
  in
  let builtin =
    Connect.builtin_integrations ~connections_of:connections
    |> List.map (fun item ->
           let item = Connect.to_auth_login item in
           if item.Auth_login.name = item.id then
             { item with Auth_login.name = name_of item.id }
           else item)
  in
  let known = List.map (fun item -> item.Auth_login.id) builtin in
  let extra_ids =
    List.sort_uniq String.compare
      ((if activated then
          known_provider_ids
          @ List.map
              (fun (snapshot : Models_catalog.snapshot) ->
                snapshot.provider.id)
              catalog
        else [])
      @ List.map fst configured
      (* credential-only providers stay listed before the catalog
         activates (lazy catalog): a connected integration must
         not vanish from /connect, or its key cannot be replaced
         through manage accounts until the decode lands. The
         original list always carries every catalog provider,
         connected or not (integrationOptions hides none). *)
      @ List.map
          (fun (entry : Credential.entry) -> entry.integration_id)
          (Credential.all credentials))
    |> List.filter (fun id -> not (List.mem id known))
  in
  (* models-dev.ts: every catalog provider with environment
     variables registers key + env methods; provider plugins then
     update/remove (github-copilot removes key, bedrock/vertex
     narrow env and add external, google renames to Gemini API
     key). Builtin plugin rows must not lose the catalog methods:
     OpenAI sign-in sat beside no API key entry before this. *)
  let merge_catalog_methods (item : Auth_login.integration) =
    let snapshot =
      List.find_opt
        (fun (snap : Models_catalog.snapshot) ->
          snap.provider.id = item.id)
        catalog
    in
    let has_key =
      List.exists
        (function Auth_login.Key_method _ -> true | _ -> false)
        item.methods
    in
    let has_env =
      List.exists
        (function Auth_login.Env_method _ -> true | _ -> false)
        item.methods
    in
    let methods =
      if item.id = "google" then
        List.map
          (function
            | Auth_login.Key_method key ->
                Auth_login.Key_method
                  { key with label = Some "Gemini API key" }
            | method_ -> method_)
          item.methods
      else item.methods
    in
    let methods =
      match snapshot with
      | Some snap when snap.environment <> [] && not has_key
                       && item.id <> "github-copilot" ->
          methods
          @ [
              Auth_login.Key_method
                {
                  label =
                    (match item.id with
                     | "google" -> Some "Gemini API key"
                     | "amazon-bedrock" -> Some "Bedrock API key"
                     | _ -> None);
                  form = None;
                };
            ]
      | _ -> methods
    in
    let methods =
      match snapshot with
      | Some snap when snap.environment <> [] && not has_env ->
          methods
          @ [
              Auth_login.Env_method
                {
                  names =
                    (match item.id with
                     | "amazon-bedrock" -> [ "AWS_BEARER_TOKEN_BEDROCK" ]
                     | "google-vertex" -> [ "GOOGLE_VERTEX_API_KEY" ]
                     | _ -> snap.environment);
                };
            ]
      | _ -> methods
    in
    let methods =
      match item.id with
      | "amazon-bedrock"
        when not
               (List.exists
                  (function
                    | Auth_login.External_method { id; _ } ->
                        id = "aws-profile"
                    | _ -> false)
                  methods) ->
          methods
          @ [
              Auth_login.External_method
                {
                  id = "aws-profile";
                  label = "AWS profile (SSO or named profile)";
                  form =
                    Some
                      [
                        Auth_login.form_field ~required:true
                          ~title:"AWS profile" ~custom:true
                          ~key:"profile" "string";
                      ];
                };
            ]
      | "google-vertex"
        when not
               (List.exists
                  (function
                    | Auth_login.External_method _ -> true | _ -> false)
                  methods) ->
          methods
          @ [
              Auth_login.External_method
                {
                  id = "adc";
                  label =
                    "Google Cloud credentials (gcloud auth or environment)";
                  form =
                    Some
                      [
                        Auth_login.form_field ~required:true
                          ~title:"Google Cloud project" ~custom:true
                          ~key:"project" "string";
                      ];
                };
            ]
      | _ -> methods
    in
    let name =
      if item.id = "google" then "Gemini API key" else item.name
    in
    { item with Auth_login.name; methods }
  in
  let extra_row id =
    let catalog_env =
      match snapshot_of id with
      | Some snap -> snap.environment
      | None -> []
    in
    let is_configured = List.mem_assoc id configured in
    let methods =
      if catalog_env <> [] then
        [
          Auth_login.Key_method { label = None; form = None };
          Auth_login.Env_method { names = env_names id };
        ]
      else if is_configured then
        (* config/plugin/provider.ts: configured providers get a
           manual key entry; env only when env is configured *)
        Auth_login.Key_method
          { label = Some "Manually enter API Key"; form = None }
        ::
        (match env_names id with
         | [] -> []
         | names -> [ Auth_login.Env_method { names } ])
      else
        [ Auth_login.Key_method { label = None; form = None } ]
    in
    {
      Auth_login.id;
      name = name_of id;
      metadata_source = None;
      experimental_status = None;
      methods;
      connections = connections id;
    }
  in
  (* plugin/websearch: five key+env integrations *)
  let websearch_rows =
    [
      ("exa", "Exa", "EXA_API_KEY");
      ("firecrawl", "Firecrawl", "FIRECRAWL_API_KEY");
      ("parallel", "Parallel", "PARALLEL_API_KEY");
      ("tavily", "Tavily", "TAVILY_API_KEY");
      ("tinyfish", "TinyFish", "TINYFISH_API_KEY");
    ]
    |> List.filter (fun (id, _, _) -> not (List.mem id known))
    |> List.map (fun (id, name, env_name) ->
           {
             Auth_login.id;
             name;
             metadata_source = None;
             experimental_status = None;
             methods =
               [
                 Auth_login.Key_method { label = None; form = None };
                 Auth_login.Env_method { names = [ env_name ] };
               ];
             connections =
               Auth_models.connections ~store:credentials
                 ~integration_id:id ~env_names:[ env_name ]
                 ~getenv:Sys.getenv_opt ();
           })
  in
  let rows =
    Cli_wire.auth_integrations ~entries ~credentials
      (List.map merge_catalog_methods
         (builtin @ List.map extra_row extra_ids @ websearch_rows))
  in
  (* v2.5.1 binary integration surface: gateway/local provider
     plugins (bifrost/kong/litellm/ollama/portkey/vllm) register no
     integration unless configured/credentialed; elevenlabs does.
     Method order is key, env, then oauth/external/command. *)
  let configured_ids = List.map fst configured in
  let credential_ids =
    List.map
      (fun (entry : Credential.entry) -> entry.integration_id)
      (Credential.all credentials)
  in
  let rows =
    List.filter
      (fun (row : Auth_login.integration) ->
        (not
           (List.mem row.id
              [ "bifrost"; "kong"; "litellm"; "ollama"; "portkey"; "vllm" ]))
        || List.mem row.id configured_ids
        || List.mem row.id credential_ids)
      rows
  in
  let rows =
    if List.exists (fun (r : Auth_login.integration) -> r.id = "elevenlabs") rows
    then rows
    else
      {
        Auth_login.id = "elevenlabs";
        name = "ElevenLabs";
        metadata_source = None;
        experimental_status = None;
        methods =
          [
            Auth_login.Key_method { label = None; form = None };
            Auth_login.Env_method { names = [ "ELEVENLABS_API_KEY" ] };
          ];
        connections = connections "elevenlabs";
      }
      :: rows
  in
  (* The gateway/Azure plugins drop their connect form when config
     or the environment already names the gateway/resource
     (Connect.gateway_base_url_preset / azure_resource_preset). *)
  let configured_setting id key =
    match List.assoc_opt id configured with
    | Some provider -> (
        match provider.Config.settings with
        | Some settings -> Json.find key settings
        | None -> None)
    | None -> None
  in
  (* amazon-bedrock.ts / google-vertex.ts read the local AWS /
     gcloud configuration names at plugin load so the external
     connect forms can offer them as options; unreadable files
     read as absent (readFileStringSafe). *)
  let read_opt path =
    try
      let channel = open_in_bin path in
      let text = really_input_string channel (in_channel_length channel) in
      close_in channel;
      Some text
    with _ -> None
  in
  let bedrock_profile_form () =
    let home = (Platform.Paths.current ()).Platform.Paths.home in
    let aws_file env_name name =
      match Sys.getenv_opt env_name with
      | Some path -> path
      | None -> Filename.concat (Filename.concat home ".aws") name
    in
    Connect.bedrock_profile_form
      (Connect.aws_profiles
         ~config:(read_opt (aws_file "AWS_CONFIG_FILE" "config"))
         ~credentials:
           (read_opt (aws_file "AWS_SHARED_CREDENTIALS_FILE" "credentials")))
  in
  let vertex_adc_form () =
    let home = (Platform.Paths.current ()).Platform.Paths.home in
    let gcloud =
      Connect.gcloud_dir ~getenv:Sys.getenv_opt ~home
        ~is_windows:Platform.is_windows
    in
    let configurations = Filename.concat gcloud "configurations" in
    let names =
      try Array.to_list (Sys.readdir configurations) with _ -> []
    in
    let ordered =
      Connect.gcloud_config_names
        ~active_config:(read_opt (Filename.concat gcloud "active_config"))
        ~names
    in
    let contents =
      List.filter_map
        (fun name -> read_opt (Filename.concat configurations name))
        ordered
    in
    let projects, locations =
      Connect.vertex_discovery
        ~config_project:(configured_setting "google-vertex" "project")
        ~config_location:(configured_setting "google-vertex" "location")
        ~getenv:Sys.getenv_opt ~config_contents:contents
        ~adc_quota_project:
          (Connect.adc_quota_project
             (read_opt
                (Filename.concat gcloud
                   "application_default_credentials.json")))
    in
    Connect.vertex_adc_form ~projects ~locations
  in
  let normalize (row : Auth_login.integration) =
    let gateway_preset =
      Connect.gateway_base_url_preset ~integration_id:row.id
        ~config_base_url:(configured_setting row.id "baseURL")
        ~getenv:Sys.getenv_opt
    in
    let azure_preset =
      row.id = "azure"
      && Connect.azure_resource_preset
           ~config_resource_name:
             (configured_setting "azure" "resourceName")
           ~config_base_url:(configured_setting "azure" "baseURL")
           ~getenv:Sys.getenv_opt
    in
    let methods =
      List.filter_map
        (fun method_ ->
          match (row.id, method_) with
          | "azure", Auth_login.External_method { id = "azure-cli"; _ } ->
              (* azure.ts registers the Entra ID method only
                 when which("az") finds the Azure CLI *)
              Connect.azure_cli_method
                ~available:(Platform.Which.which "az" <> None)
                ~preset:azure_preset
          | ( ("litellm" | "bifrost" | "portkey" | "kong"),
              Auth_login.Key_method key )
            when gateway_preset ->
              Some (Auth_login.Key_method { key with form = None })
          | "litellm", Auth_login.OAuth_method method_
            when gateway_preset ->
              Some (Auth_login.OAuth_method { method_ with form = None })
          | ( ("lmstudio" | "modal" | "openrouter"),
              Auth_login.Key_method key ) ->
              Some (Auth_login.Key_method { key with label = None })
          | "azure", Auth_login.Key_method key ->
              Some
                (Auth_login.Key_method
                   {
                     key with
                     form =
                       (if azure_preset then None
                        else
                          Some
                            [
                              Auth_login.form_field ~required:true
                                ~title:"Enter Azure Resource Name"
                                ~placeholder:"e.g. my-models"
                                ~key:"resourceName" "string";
                            ]);
                   })
          | "amazon-bedrock", Auth_login.Key_method key ->
              Some
                (Auth_login.Key_method
                   { key with label = Some "Bedrock API key" })
          | "amazon-bedrock", Auth_login.External_method ext ->
              (* amazon-bedrock.ts: profile options discovered
                 from the AWS config/credentials section names *)
              Some
                (Auth_login.External_method
                   { ext with form = Some (bedrock_profile_form ()) })
          | "google-vertex", Auth_login.External_method ext ->
              (* google-vertex.ts: project/location options
                 discovered from config, env and the gcloud
                 configuration, defaults leading *)
              Some
                (Auth_login.External_method
                   {
                     ext with
                     id = "google-adc";
                     form = Some (vertex_adc_form ());
                   })
          | "claude-agent", Auth_login.External_method ext ->
              Some
                (Auth_login.External_method
                   {
                     ext with
                     label = "Claude Code login (claude auth login)";
                   })
          | "alibaba", Auth_login.Env_method _ ->
              Some (Auth_login.Env_method { names = [ "DASHSCOPE_API_KEY" ] })
          | "meta", Auth_login.Env_method _ ->
              Some (Auth_login.Env_method { names = [ "META_MODEL_API_KEY" ] })
          | ( ("cloudflare-ai-gateway" | "cloudflare-workers-ai"),
              Auth_login.Key_method key ) ->
              (* cloudflare-*.ts: ask only for the ids config/env
                 do not already name, nothing under a configured
                 baseURL (Connect.cloudflare_key_form) *)
              let form =
                Connect.cloudflare_key_form ~integration_id:row.id
                  ~config_base_url:(configured_setting row.id "baseURL")
                  ~config_account_id:(configured_setting row.id "accountId")
                  ~config_gateway_id:(configured_setting row.id "gatewayId")
                  ~getenv:Sys.getenv_opt
              in
              Some (Auth_login.Key_method { key with form })
          | _ -> Some method_)
        row.methods
    in
    let rank = function
      | Auth_login.Key_method _ -> 0
      | Auth_login.Env_method _ -> 1
      | _ -> 2
    in
    {
      row with
      name =
        (if row.id = "claude-agent" then "Claude Agent" else row.name);
      methods =
        List.stable_sort
          (fun a b -> compare (rank a) (rank b))
          methods;
    }
  in
  let rows = List.map normalize rows in
  (* integration.ts list: name.localeCompare order *)
  List.stable_sort
    (fun (a : Auth_login.integration) (b : Auth_login.integration) ->
      locale_compare_name a.name b.name)
    rows

let auth_integrations ctx =
  refresh_connected ctx;
  let rows =
    auth_integrations_of ~activated:!integrations_activated ~config:ctx.config
      ~entries:ctx.config_entries ~catalog:ctx.catalog
      ~credentials:ctx.credentials
  in
  (* wellknown/plugin.ts rows join the integration list. *)
  let known = List.map (fun (row : Auth_login.integration) -> row.id) rows in
  let extra =
    List.filter
      (fun (row : Auth_login.integration) -> not (List.mem row.id known))
      (wellknown_integration_rows ctx)
  in
  if extra = [] then rows
  else
    List.stable_sort
      (fun (a : Auth_login.integration) (b : Auth_login.integration) ->
        locale_compare_name a.name b.name)
      (rows @ extra)

let auth_credential_create ctx ?label ?activate ~integration_id value =
  let label =
    match label with
    | Some _ as label -> label
    | None ->
        let base =
          match
            List.find_opt
              (fun (integration : Auth_login.integration) ->
                integration.id = integration_id)
              (auth_integrations ctx)
          with
          | Some integration -> integration.name
          | None -> integration_id
        in
        Some (Credential.unique_label ctx.credentials ~integration_id base)
  in
  match ctx.wired with
  | Some wired ->
      Store_wiring.credential_create wired ?label ?activate ~integration_id
        value
      |> Result.map_error Store_wiring.error_to_string
      |> Result.map ignore
  | None ->
      ignore
        (Credential.create ctx.credentials ?label ?activate ~integration_id
           value);
      Ok ()

(* Integration.connection.remove: revoke remotely first
   (best-effort), then remove the local credential; the wired
   store persists the removal to SQLite. Defined before
   oauth_env below, so it reaches it through oauth_env_hook. *)
let auth_credential_remove ctx id =
  (* Revoke remotely first (best-effort, as the original), then
     delete from SQLite, and only then from the in-memory store:
     a failed database delete must not leave the credential gone
     in memory but present (and resurrecting) on disk. *)
  match ctx.wired with
  | Some wired -> (
      match Store_wiring.credential_remove wired id with
      | Ok _ ->
          ignore (Credential.remove ctx.credentials id);
          Ok ()
      | Error error -> Error (Store_wiring.error_to_string error))
  | None ->
      ignore (Credential.remove ctx.credentials id);
      Ok ()

let auth_credential_activate ctx id =
  match ctx.wired with
  | Some wired ->
      Store_wiring.credential_activate wired id
      |> Result.map_error Store_wiring.error_to_string
      |> Result.map ignore
  | None ->
      ignore (Credential.activate ctx.credentials id);
      Ok ()

(* Interactive prompts (clack select/autocomplete/password/text
   shapes reduced to line input on the TTY; cancel = EOF). *)
let auth_read_line () =
  match input_line stdin with
  | line -> Ok (String.trim line)
  | exception End_of_file -> Error "Cancelled"

let auth_prompt_select message options =
  Printf.printf "\xe2\x94\x82\n\xe2\x97\x86  %s\n" message;
  List.iteri
    (fun index (_, label) ->
      Printf.printf "\xe2\x94\x82    %d. %s\n" (index + 1) label)
    options;
  Printf.printf "\xe2\x94\x82  > ";
  flush stdout;
  match auth_read_line () with
  | Error _ as error -> error
  | Ok answer -> (
      match int_of_string_opt answer with
      | Some number when number >= 1 && number <= List.length options ->
          Ok (fst (List.nth options (number - 1)))
      | _ -> (
          match
            List.find_opt
              (fun (value, label) ->
                String.lowercase_ascii value = String.lowercase_ascii answer
                || String.lowercase_ascii label
                   = String.lowercase_ascii answer)
              options
          with
          | Some (value, _) -> Ok value
          | None -> Error "Cancelled"))

let auth_prompt_secret message =
  Printf.printf "\xe2\x94\x82\n\xe2\x97\x86  %s\n\xe2\x94\x82  > " message;
  flush stdout;
  (* Windows: console echo off, line input kept (Enter submits
     the line; strip the CR input_line leaves).  POSIX: the
     exact echo-off termios.  A non-console stdin on Windows
     captures nothing and the prompt still reads a line. *)
  let term_mode =
    Platform.Terminal.create Unix.stdin ~windows:Platform.Terminal.Echo_off
      (fun original -> { original with Unix.c_echo = false })
  in
  Platform.Terminal.apply term_mode;
  let result =
    match input_line stdin with
    | line -> Ok (Platform.Terminal.strip_line_cr line)
    | exception End_of_file -> Error "Cancelled"
  in
  Platform.Terminal.restore term_mode;
  print_newline ();
  result

let auth_prompt_text message =
  Printf.printf "\xe2\x94\x82\n\xe2\x97\x86  %s\n\xe2\x94\x82  > " message;
  flush stdout;
  auth_read_line ()

(* Console device flow over Http_engine (connect.ml shapes); the
   attempt state lives in this closure. Non-console OAuth and
   command methods run through Oauth_exec. *)
(* Bodyless POST/PUT/PATCH must still send Content-Length: 0
   (fetch does; curl -X POST without data sends no length at all,
   which some servers treat as a dropped request, 2.6.1 #72112). *)
let bodyless_length_args method_ =
  match String.uppercase_ascii method_ with
  | "POST" | "PUT" | "PATCH" -> [ "-H"; "content-length: 0" ]
  | _ -> []

(* lite: OAuth/command/identity sign-in is not included; the
   /connect API-key path below is the retained core. *)
let lite_oauth_error () =
  Error
    (Lite_stub.unavailable
       "OAuth sign-in (use an API key, or the full build)")

let auth_client ctx : Auth_login.client =
  {
    Auth_login.load_integrations = (fun () -> Ok (auth_integrations ctx));
    wellknown_add =
      (fun url ->
        (* WellKnown.add: fetch + persist the manifest and source;
           the Updated publish reloads its config document, and
           the integration row (hostname + command login) joins
           load_integrations for resolution. *)
        match Wellknown.add (wellknown_service ctx) url with
        | Ok _entry -> Ok ()
        | Error message -> Error message);
    connect_key =
      (fun ~integration_id ~key ~answer ->
        let metadata =
          match answer with
          | Some fields when fields <> [] -> Some fields
          | _ -> None
        in
        auth_credential_create ctx ~integration_id
          (Credential.Key { key; metadata }));
    connect_external =
      (fun ~integration_id ~method_id ~answer ->
        let metadata =
          match answer with
          | Some fields when fields <> [] -> Some fields
          | _ -> None
        in
        auth_credential_create ctx ~integration_id
          (Credential.External { method_id; metadata }));
    oauth_connect =
      (fun ~integration_id:_ ~method_id:_ ~answer:_ ~label:_ ->
        lite_oauth_error ());
    oauth_status =
      (fun ~integration_id:_ ~attempt_id:_ -> lite_oauth_error ());
    oauth_complete =
      (fun ~integration_id:_ ~attempt_id:_ ~code:_ -> lite_oauth_error ());
    oauth_cancel = (fun ~integration_id:_ ~attempt_id:_ -> ());
    command_connect =
      (fun ~integration_id:_ ~method_id:_ ->
        Error
          (Lite_stub.unavailable
             "command sign-in (use an API key, or the full build)"));
    command_status =
      (fun ~integration_id:_ ~attempt_id:_ ->
        Error
          (Lite_stub.unavailable
             "command sign-in (use an API key, or the full build)"));
    command_cancel = (fun ~integration_id:_ ~attempt_id:_ -> ());
    select_integration =
      (fun choices ->
        auth_prompt_select "Select integration"
          (List.map
             (fun (choice : Auth_login.choice) ->
               (choice.value, choice.label))
             choices));
    select_method =
      (fun options -> auth_prompt_select "Select login method" options);
    prompt_secret = auth_prompt_secret;
    prompt_code = auth_prompt_text;
    prompt_field =
      (fun field ->
        let title = Option.value field.Auth_login.title ~default:field.key in
        match auth_prompt_text title with
        | Error _ as error -> error
        | Ok "" -> Ok None
        | Ok value -> Ok (Some (Json.String value)));
    sleep_ms = (fun ms -> Unix.sleepf (float_of_int ms /. 1000.));
    emit = auth_emit;
  }

(* /connect executor over the auth client: oauth/command/key/
   external attempts poll through the wiring loop, accounts
   activate/rename/remove persist through the credential store,
   connected opens the model picker (openAfterSignIn). *)
let auth_credential_rename ctx id label =
  match ctx.wired with
  | Some wired ->
      Store_wiring.credential_update wired id ~label ()
      |> Result.map_error Store_wiring.error_to_string
      |> Result.map ignore
  | None ->
      if Credential.update ctx.credentials id ~label () then Ok ()
      else Error "Credential not found"

let connect_open_url url = open_url_detached url

let build_connect_executor ctx =
  Connect_exec.create
    {
      Connect_exec.client = auth_client ctx;
      integrations =
        (fun () ->
          List.map Connect.of_auth_login (auth_integrations ctx));
      open_url = connect_open_url;
      copy = Tui_effects.copy_to_clipboard;
      rename_credential = auth_credential_rename ctx;
      remove_credential = auth_credential_remove ctx;
      activate_credential = auth_credential_activate ctx;
      on_connected =
        Some
          (fun integration_id state ->
            ctx.refresh_connected ();
            Tui_app.open_after_sign_in state integration_id);
      now_ms =
        (fun () -> int_of_float (Unix.gettimeofday () *. 1000.));
    }

let () = connect_executor_hook := Some build_connect_executor

let auth_parse_positionals ~help ~command ~value_flags args =
  if has_help args then begin
    print_string help;
    Error 0
  end
  else if has_version args then Error (print_version ())
  else
    match parse_spec ~command ~value_flags ~bool_flags:[] args with
    | Error message -> Error (error_exit help message)
    | Ok parsed -> Ok parsed

let auth_login_command ?(help = auth_login_help)
    ?(command = "opencode auth login") args =
  match
    auth_parse_positionals ~help ~command
      ~value_flags:[ ("--method", "--method"); ("--answer", "--answer") ]
      args
  with
  | Error code -> code
  | Ok parsed -> (
      match parsed.positionals with
      | [] | [ _ ] ->
          (* login.ts requireInteractive runs before intro/client
             creation: no target without a TTY fails immediately
             (even with a bogus --method), before context load. *)
          if parsed.positionals = [] && not (auth_interactive ()) then
            auth_fail
              "Pass an integration ID or name when running without an \
               interactive terminal"
          else
          let ctx = load_context () in
          let answers =
            List.filter_map
              (fun (name, value) ->
                if name = "--answer" then Some value else None)
              parsed.values
          in
          let result =
            Auth_login.login (auth_client ctx)
              {
                Auth_login.target =
                  (match parsed.positionals with
                   | [ target ] -> Some target
                   | _ -> None);
                method_target = value_of parsed "--method";
                answers;
                interactive = auth_interactive ();
              }
          in
          close_context ctx;
          (match result with Ok () -> 0 | Error message -> auth_fail message)
      | _ :: _extra :: _ ->
          error_exit help
            (unexpected_positionals (List.tl parsed.positionals)))

(* Interactive account picker (account.ts chooseIntegration /
   chooseCredential) runs before the flow when arguments are
   omitted on a TTY; non-interactive omission errors inside the
   flow with the original wording. *)
let auth_account_command ~kind args =
  let help, command =
    match kind with
    | `Logout -> (auth_logout_help, "opencode auth logout")
    | `Switch -> (auth_switch_help, "opencode auth switch")
  in
  match
    auth_parse_positionals ~help ~command ~value_flags:[] args
  with
  | Error code -> code
  | Ok parsed -> (
      match parsed.positionals with
      | [] | [ _ ] | [ _; _ ] ->
          (* switch.ts/logout.ts: requireInteractive runs before
             intro/client creation, so a non-TTY omission fails
             immediately instead of after context load. *)
          let interactive = auth_interactive () in
          if (not interactive) && parsed.positionals = [] then
            auth_fail
              "Pass an integration ID or name when running without an \
               interactive terminal"
          else if
            (not interactive)
            && (match parsed.positionals with [ _ ] -> true | _ -> false)
          then
            auth_fail
              "Pass a credential ID or label when running without an \
               interactive terminal"
          else
          let ctx = load_context () in
          let integrations =
            Auth_login.sort_integrations (auth_integrations ctx)
          in
          let target, credential =
            match parsed.positionals with
            | [ target; credential ] -> (Some target, Some credential)
            | [ target ] -> (Some target, None)
            | _ -> (None, None)
          in
          let pick () =
            if not interactive then Ok (target, credential)
            else
              let target_result =
                match target with
                | Some _ -> Ok target
                | None ->
                    let configured =
                      List.filter
                        (fun item ->
                          Auth_login.credential_connections item <> [])
                        integrations
                    in
                    if configured = [] then
                      Error "No stored credentials found"
                    else
                      Result.map Option.some
                        (auth_prompt_select "Select integration"
                           (List.map
                              (fun item ->
                                (item.Auth_login.id, item.Auth_login.name))
                              configured))
              in
              match target_result with
              | Error _ as error -> error
              | Ok None -> Ok (None, credential)
              | Ok (Some target_id) -> (
                  match credential with
                  | Some _ -> Ok (Some target_id, credential)
                  | None -> (
                      match
                        Auth_login.resolve_integration integrations target_id
                      with
                      | Error _ as error -> error
                      | Ok integration -> (
                          let credentials =
                            Auth_login.credential_connections integration
                          in
                          match credentials with
                          | [] -> Ok (Some target_id, None)
                          | _ ->
                              let action =
                                match kind with
                                | `Logout -> "log out"
                                | `Switch -> "switch to"
                              in
                              Result.map
                                (fun id -> (Some target_id, Some id))
                                (auth_prompt_select
                                   (Printf.sprintf
                                      "Select %s account to %s"
                                      integration.name action)
                                   (List.mapi
                                      (fun index (id, label) ->
                                        ( id,
                                          if index = 0 then
                                            label ^ " (active)"
                                          else label ))
                                      credentials)))))
          in
          let result =
            match pick () with
            | Error message -> Error message
            | Ok (target, credential) ->
                let input =
                  {
                    Auth_login.account_target = target;
                    credential_target = credential;
                    account_interactive = interactive;
                  }
                in
                (match kind with
                 | `Logout ->
                     Auth_login.logout
                       ~remove:(fun id ->
                         (* handlers/auth/logout.ts: credentials are
                            global, so removal runs in the global
                            config Location; waitForPlugins(client,
                            Global.Path.config) before
                            credential.remove so a sign-in method
                            can revoke remotely first. Here plugin
                            load is in-process and its config
                            directories include the global config
                            directory (load_server_plugins); run a
                            deferred load to completion before the
                            revoke in auth_credential_remove. *)
                         run_deferred_plugins ctx;
                         auth_credential_remove ctx id)
                       (auth_client ctx) input
                 | `Switch ->
                     Auth_login.switch
                       ~activate:(auth_credential_activate ctx)
                       (auth_client ctx) input)
          in
          close_context ctx;
          (match result with Ok () -> 0 | Error message -> auth_fail message)
      | _ :: _ :: _extra :: _ ->
          error_exit help
            (unexpected_positionals
               (List.filteri (fun i _ -> i >= 2) parsed.positionals)))

let auth_export_command args =
  match
    auth_parse_positionals ~help:auth_export_help
      ~command:"opencode auth export" ~value_flags:[] args
  with
  | Error code -> code
  | Ok parsed -> (
      match parsed.positionals with
      | [] | [ _ ] ->
          (* Export answers from the integration/credential lists
             only; the original resolves an unknown target
             immediately instead of waiting on a catalog refresh
             or plugin load, so build those lists lightweight
             (cached/bundled catalog, direct store open). *)
          let paths, config, entries = load_config_only () in
          let start = Sys.getcwd () in
          let wired =
            match
              Store_wiring.open_default
                ~location:(Store_wiring.default_location ~version start)
                ()
            with
            | Ok wired -> Some wired
            | Error error ->
                raise
                  (handler_die
                     (Printf.sprintf "cannot open database %s: %s" paths.db
                        (Store_wiring.error_to_string error))
                     [])
          in
          let credentials =
            match wired with
            | Some wired -> Store_wiring.credentials wired
            | None -> Credential.create_store ()
          in
          let catalog =
            let base = Models_catalog.prepare (load_catalog_cached paths) in
            fst (Models_catalog.apply_config base config)
          in
          let result =
            Auth_login.export_output ~tty:(Unix.isatty Unix.stdout)
              ~integrations:
                (auth_integrations_of ~activated:!integrations_activated ~config ~entries ~catalog
                   ~credentials)
              ~target:
                (match parsed.positionals with
                 | [ target ] -> Some target
                 | _ -> None)
              (Credential.all credentials)
          in
          (match wired with
           | Some wired -> Store_wiring.close wired
           | None -> ());
          (match result with
           | Ok (warning, text) ->
               (match warning with
                | Some warning -> prerr_endline warning
                | None -> ());
               print_string text;
               flush stdout;
               0
           | Error message ->
               prerr_endline message;
               1)
      | _ :: _extra :: _ ->
          error_exit auth_export_help
            (unexpected_positionals (List.tl parsed.positionals)))

let auth_import_command args =
  match
    auth_parse_positionals ~help:auth_import_help
      ~command:"opencode auth import" ~value_flags:[] args
  with
  | Error code -> code
  | Ok parsed -> (
      match parsed.positionals with
      | [] | [ _ ] ->
          let file =
            match parsed.positionals with [ file ] -> Some file | _ -> None
          in
          if file = None && Unix.isatty Unix.stdin then begin
            prerr_endline Auth_login.import_no_input_error;
            1
          end
          else
            let text_result =
              match file with
              | Some path -> (
                  match open_in_bin path with
                  | channel ->
                      let text = really_input_string channel
                          (in_channel_length channel) in
                      close_in channel;
                      Ok text
                  | exception Sys_error _ ->
                      Error
                        (Printf.sprintf
                           "ENOENT: no such file or directory, open '%s'"
                           path))
              | None -> Ok (read_fd_all Unix.stdin)
            in
            (match text_result with
             | Error message ->
                 prerr_endline message;
                 1
             | Ok text ->
                 let ctx = load_context () in
                 (* Import through the wired store when present so
                    rows persist; Auth_login.import_text drives the
                    in-memory store, then new rows write through. *)
                 let before =
                   List.map
                     (fun (entry : Credential.entry) -> entry.id)
                     (Credential.all ctx.credentials)
                 in
                 let result = Auth_login.import_text ctx.credentials text in
                 let result =
                   match (result, ctx.wired) with
                   | Ok summary, Some wired ->
                       let fresh =
                         List.filter
                           (fun (entry : Credential.entry) ->
                             not (List.mem entry.id before))
                           (Credential.all ctx.credentials)
                       in
                       let rec write = function
                         | [] -> Ok summary
                         | (entry : Credential.entry) :: rest -> (
                             match
                               Store_wiring.credential_create wired
                                 ~id:entry.id ~label:entry.label
                                 ~activate:entry.active
                                 ~integration_id:entry.integration_id
                                 entry.value
                             with
                             | Ok _ -> write rest
                             | Error error ->
                                 Error (Store_wiring.error_to_string error))
                       in
                       write fresh
                   | result, _ -> result
                 in
                 close_context ctx;
                 (match result with
                  | Ok summary ->
                      prerr_endline summary;
                      0
                  | Error message ->
                      prerr_endline message;
                      1))
      | _ :: _extra :: _ ->
          error_exit auth_import_help
            (unexpected_positionals (List.tl parsed.positionals)))

let auth_list_command args =
  if has_help args then begin
    print_string auth_list_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode auth list"
        ~value_flags:[ ("--format", "--format") ] ~bool_flags:[] args
    with
    | Error message ->
        let message =
          if message = "Missing value for flag --format" then
            "Missing value for flag --format. Expected: default | json"
          else message
        in
        error_exit auth_list_help message
    | Ok parsed -> (
        match value_of parsed "--format" with
        | None | Some "default" | Some "json" ->
            require_positionals ~help:auth_list_help ~max:0 parsed;
            let format =
              match value_of parsed "--format" with
              | Some "json" -> Auth_models.Json
              | _ -> Auth_models.Default
            in
            (match explicit_server_endpoint parsed with
            | Error message -> prerr_endline message; 1
            | Ok (Some endpoint) -> (
                match remote_data endpoint ~method_:"GET" "/api/integration" None with
                | Error message -> prerr_endline message; 1
                | Ok (Json.Array rows) ->
                    let integrations =
                      List.filter_map
                        (fun row ->
                          match (remote_string row "id", remote_string row "name") with
                          | Some id, Some name ->
                              let connections =
                                match Json.find "connections" row with
                                | Some (Json.Array conns) ->
                                    List.filter_map
                                      (fun conn ->
                                        match remote_string conn "type" with
                                        | Some "credential" -> (
                                            match
                                              ( remote_string conn "id",
                                                remote_string conn "label",
                                                remote_string conn "method" )
                                            with
                                            | Some cid, Some label, Some meth ->
                                                Some
                                                  (Auth_models.Credential_connection
                                                     {
                                                       id = cid;
                                                       label;
                                                       method_name = meth;
                                                       status = None;
                                                       identity = None;
                                                     })
                                            | _ -> None)
                                        | Some "env" -> (
                                            match remote_string conn "name" with
                                            | Some name ->
                                                Some
                                                  (Auth_models.Env_connection
                                                     { name; status = None })
                                            | None -> None)
                                        | _ -> None)
                                      conns
                                | _ -> []
                              in
                              Some { Auth_models.id; name; connections }
                          | _ -> None)
                        rows
                    in
                    print_string (Auth_models.auth_list_output ~format integrations);
                    0
                | Ok _ -> prerr_endline "Invalid response from server"; 1)
            | Ok None ->
            let ctx = load_context () in
            print_string
              (Auth_models.auth_list_output ~format (integrations ctx));
            close_context ctx;
            0)
        | Some other ->
            error_exit auth_list_help
              (Printf.sprintf
                 "Invalid value for flag --format: \"%s\". Expected: \"default\" | \"json\""
                 other))

let auth_command args =
  parent_dispatch ~help:auth_help ~command:"opencode auth"
    ~subs:
      [
        ("list", auth_list_help, auth_list_command);
        ("login", auth_login_help, fun args -> auth_login_command args);
        ("logout", auth_logout_help, auth_account_command ~kind:`Logout);
        ("export", auth_export_help, auth_export_command);
        ("import", auth_import_help, auth_import_command);
        ("switch", auth_switch_help, auth_account_command ~kind:`Switch);
      ]
    args

let models_command args =
  if has_help args then begin
    print_string models_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode models" ~value_flags:[] ~bool_flags:[]
        args
    with
    | Error message -> error_exit models_help message
    | Ok parsed ->
        if parsed.positionals <> [] then
          error_exit models_help
            (unexpected_positionals parsed.positionals)
        else
          match explicit_server_endpoint parsed with
          | Error message ->
              raise
                (server_connection_error ~handler:"models"
                   ~chunk:"chunk-bkn7n8f0.js" ~resolve_at:"2:1046"
                   ~definition_at:"2:1005" message)
          | Ok (Some endpoint) -> (
              match remote_data endpoint ~method_:"GET" "/api/model" None with
              | Error message -> prerr_endline message; 1
              | Ok (Json.Array rows) ->
                  (* commands/models.rs text(): a malformed row
                     still prints, as undefined/JSON fields *)
                  print_string (Auth_models.models_output_of_json rows);
                  0
              | Ok _ -> prerr_endline "Invalid response from server"; 1)
          | Ok None -> begin
          let ctx = load_context () in
          let available =
            Free_models.available_catalog ~getenv:Sys.getenv_opt
              ~connected:ctx.connected ~connected_ids:ctx.connected_ids
              ctx.catalog
            |> Models_catalog.available_models
            |> List.map (fun (model : Models_catalog.model_info) ->
                   {
                     Auth_models.provider_id = model.provider_id;
                     id = model.model_id;
                   })
          in
          let models =
            List.sort_uniq
              (fun a b ->
                compare
                  (a.Auth_models.provider_id, a.id)
                  (b.Auth_models.provider_id, b.id))
              (available @ configured_models ctx)
          in
          print_string (Auth_models.models_output models);
          close_context ctx;
          0
        end

(* --- session --- *)

let session_list_command args =
  if has_help args then begin
    print_string session_list_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode session list"
        ~value_flags:
          [ ("--max-count", "--max-count"); ("-n", "--max-count");
            ("--format", "--format") ]
        ~bool_flags:[] args
    with
    | Error message -> error_exit session_list_help message
    | Ok parsed -> (
        let format =
          match value_of parsed "--format" with
          | None | Some "table" -> Ok Session_cmd.Table
          | Some "json" -> Ok Session_cmd.Json
          | Some other ->
              Error
                (Printf.sprintf
                   "Invalid value for flag --format: \"%s\". Expected: \"table\" | \"json\""
                   other)
        in
        let max_count =
          match value_of parsed "--max-count" with
          | None -> Ok None
          | Some text ->
              Result.map Option.some (parse_int_flag "--max-count" text)
        in
        match (format, max_count) with
        | Error message, _ | _, Error message ->
            error_exit session_list_help message
        | Ok format, Ok max_count ->
            require_positionals ~help:session_list_help ~max:0 parsed;
            (match explicit_server_endpoint parsed with
             | Error message -> prerr_endline message; 1
             | Ok (Some endpoint) -> (
                 let limit = Option.value max_count ~default:100 in
                 match
                   remote_data endpoint ~method_:"GET"
                     (Printf.sprintf "/api/session?limit=%d&order=desc&%s" limit
                       (remote_location_query ()))
                     None
                 with
                 | Error message -> prerr_endline message; 1
                 | Ok (Json.Array rows) ->
                     let directory = Sys.getcwd () in
                     let entries =
                       List.filter_map
                         (fun row ->
                           match remote_string row "id" with
                           | None -> None
                           | Some id ->
                               let time name =
                                 match Json.find "time" row with
                                 | Some t -> (
                                     match Json.find name t with
                                     | Some (Json.Number raw) ->
                                         Int64.of_string_opt raw
                                     | _ -> None)
                                 | None -> None
                               in
                               let session =
                                 Session.create
                                   ~projectID:
                                     (Option.value
                                        (remote_string row "projectID")
                                        ~default:"global")
                                   ?title:(remote_string row "title")
                                   ?time_created:(time "created")
                                   ?time_updated:(time "updated") id
                               in
                               Some
                                 {
                                   Session_cmd.session;
                                   project_id =
                                     Option.value
                                       (remote_string row "projectID")
                                       ~default:"global";
                                   directory =
                                     (match Json.find "location" row with
                                      | Some loc ->
                                          Option.value
                                            (remote_string loc "directory")
                                            ~default:directory
                                      | None -> directory);
                                 })
                         rows
                     in
                     print_string (Session_cmd.list_output format entries);
                     0
                 | Ok _ -> prerr_endline "Invalid response from server"; 1)
             | Ok None ->
            let ctx = load_context () in
            let directory = Sys.getcwd () in
            print_string
              (Session_cmd.list ctx.store
                 ~project_id:(project_id_of directory) ~directory ?max_count
                 ~format ());
            close_context ctx;
            0))

let session_delete_command args =
  if has_help args then begin
    print_string session_delete_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode session delete" ~value_flags:[]
        ~bool_flags:[] args
    with
    | Error message -> error_exit session_delete_help message
    | Ok parsed -> (
        require_positionals ~help:session_delete_help ~max:1 parsed;
        match parsed.positionals with
        | [] ->
            error_exit session_delete_help
              "Missing required argument: sessionID"
        | session_id :: _ ->
            (* The sessionID schema (string starting with "ses")
               is validated by the server route before any lookup;
               an empty id never reaches it (empty path segment).
               Both error immediately, before context load. *)
            if session_id = "" then begin
              prerr_endline "UnsupportedContentType";
              1
            end
            else if
              String.length session_id < 3
              || String.sub session_id 0 3 <> "ses"
            then begin
              prerr_endline "Expected a string starting with \"ses\"";
              prerr_endline "  at [\"sessionID\"]";
              1
            end
            else
            match explicit_server_endpoint parsed with
            | Error message -> prerr_endline message; 1
            | Ok (Some endpoint) -> (
                match
                  remote_request endpoint ~method_:"DELETE"
                    ("/api/session/" ^ session_id) None
                with
                | Some (code, _) when code >= 200 && code < 300 ->
                    Printf.printf "Session %s deleted\n" session_id;
                    0
                | Some (404, _) ->
                    prerr_endline ("Session not found: " ^ session_id);
                    1
                | Some (code, _) ->
                    prerr_endline (Printf.sprintf "HTTP %d" code);
                    1
                | None -> prerr_endline "Could not reach server"; 1)
            | Ok None ->
            let ctx = load_context () in
            let result = Session_cmd.delete ctx.store session_id in
            (match result with
             | Ok output ->
                 (match ctx.wired with
                  | Some wired ->
                      ignore (Store_wiring.remove_session wired session_id)
                  | None -> ());
                 print_string output
             | Error message -> prerr_endline message);
            close_context ctx;
            (match result with Ok _ -> 0 | Error _ -> 1))

(* Export picker (handlers/session/export.ts clack select on
   stderr): typing filters, arrows move, Enter exports the
   focused session, Escape cancels with exit 130. *)
let export_picker sessions =
  let render filter index =
    let filtered =
      List.filter
        (fun (id, title, _updated) ->
          filter = ""
          || String.lowercase_ascii (title ^ " " ^ id)
             |> fun haystack ->
             let needle = String.lowercase_ascii filter in
             let rec go i =
               i + String.length needle <= String.length haystack
               && (String.sub haystack i (String.length needle) = needle
                   || go (i + 1))
             in
             go 0)
        sessions
    in
    let lines =
      [ "┌  Export session"; "│"; "◆  Select session to export"; "";
        "│  Search: " ^ filter ]
      @ List.mapi
          (fun i (id, title, updated) ->
            if i = index then
              let short =
                if String.length id > 8 then
                  String.sub id (String.length id - 8) 8
                else id
              in
              Printf.sprintf "│  ● %s (%s - %s)" title
                (Session_cmd.format_updated updated) short
            else "│  ○ " ^ title)
          filtered
      @ [ "│  ↑/↓ to select • Enter: confirm • Type: to search"; "└" ]
    in
    (filtered, lines)
  in
  let term_mode =
    Platform.Terminal.create Unix.stdin ~windows:Platform.Terminal.Raw_isig
      (fun original ->
        { original with Unix.c_icanon = false; c_echo = false; c_vmin = 1;
          c_vtime = 0 })
  in
  Platform.Terminal.apply term_mode;
  let restore () = Platform.Terminal.restore term_mode in
  let drawn = ref 0 in
  let draw lines =
    if !drawn > 0 then
      Printf.eprintf "\027[%dA" !drawn;
    List.iter
      (fun line -> Printf.eprintf "\r\027[2K%s\n" line)
      lines;
    flush stderr;
    drawn := List.length lines
  in
  let finish lines =
    let extra = max 0 (!drawn - List.length lines) in
    draw (lines @ List.init extra (fun _ -> ""));
    restore ()
  in
  let rec loop filter index =
    let filtered, _lines = render filter index in
    let index =
      if filtered = [] then 0 else min index (List.length filtered - 1)
    in
    let filtered, lines = render filter index in
    draw lines;
    let buf = Bytes.create 1 in
    match Unix.read Unix.stdin buf 0 1 with
    | 0 ->
        finish
          [ "┌  Export session"; "│"; "■  Select session to export";
            "│"; "└  Cancelled" ];
        None
    | _ -> (
        match Bytes.get buf 0 with
        | '\027' -> (
            (* arrow keys arrive as ESC [ A/B; a bare Escape cancels *)
            let ready, _, _ = Platform.Process.select [ Unix.stdin ] [] [] 0.05 in
            if ready = [] then begin
              finish
                [ "┌  Export session"; "│";
                  "■  Select session to export"; "│"; "└  Cancelled" ];
              None
            end
            else
              let seq = Bytes.create 2 in
              let n = Unix.read Unix.stdin seq 0 2 in
              if n = 2 && Bytes.get seq 0 = '[' && Bytes.get seq 1 = 'B'
              then
                loop filter
                  (min (index + 1) (max 0 (List.length filtered - 1)))
              else if
                n = 2 && Bytes.get seq 0 = '[' && Bytes.get seq 1 = 'A'
              then loop filter (max 0 (index - 1))
              else loop filter index)
        | '\003' ->
            finish
              [ "┌  Export session"; "│";
                "■  Select session to export"; "│"; "└  Cancelled" ];
            None
        | '\r' | '\n' -> (
            match List.nth_opt filtered index with
            | Some (id, _, _) ->
                finish
                  [ "┌  Export session"; "│";
                    "■  Select session to export"; "│";
                    "└  Exporting session..." ];
                Some id
            | None -> loop filter index)
        | '\127' | '\008' ->
            let filter =
              if filter = "" then filter
              else String.sub filter 0 (String.length filter - 1)
            in
            loop filter 0
        | c when c >= ' ' && c <= '~' -> loop (filter ^ String.make 1 c) 0
        | _ -> loop filter index)
  in
  match sessions with
  | [] ->
      Printf.eprintf
        "┌  Export session\n│\n■  No sessions found\n│\n└  Done\n";
      flush stderr;
      restore ();
      `Empty
  | _ -> (
      match loop "" 0 with Some id -> `Selected id | None -> `Cancelled)

let session_export_command args =
  if has_help args then begin
    print_string session_export_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode session export" ~value_flags:[]
        ~bool_flags:[ "--sanitize" ] args
    with
    | Error message -> error_exit session_export_help message
    | Ok parsed -> (
        require_positionals ~help:session_export_help ~max:1 parsed;
        let sanitize = has_bool parsed "--sanitize" in
        let export_remote endpoint session_id =
          let path =
            "/api/experimental/session/" ^ session_id ^ "/export"
            ^ if sanitize then "?sanitize=true" else ""
          in
          match remote_data endpoint ~method_:"GET" path None with
          | Ok data ->
              print_string (Json.to_string_pretty data ^ "\n");
              0
          | Error message ->
              prerr_endline message;
              1
        in
        let export_local session_id =
          let ctx = load_context () in
          let directory = Sys.getcwd () in
          let result =
            Session_cmd.export_by_id ctx.store
              ~project_id:(project_id_of directory) ~directory ~sanitize
              session_id
          in
          (match result with
           | Ok output -> print_string output
           | Error message -> prerr_endline message);
          close_context ctx;
          match result with Ok _ -> 0 | Error _ -> 1
        in
        match parsed.positionals with
        | session_id :: _ ->
            if
              String.length session_id < 3
              || String.sub session_id 0 3 <> "ses"
            then begin
              prerr_endline "Expected a string starting with \"ses\"";
              prerr_endline "  at [\"sessionID\"]";
              1
            end
            else (
              match explicit_server_endpoint parsed with
              | Error message ->
                  prerr_endline message;
                  1
              | Ok (Some endpoint) -> export_remote endpoint session_id
              | Ok None -> export_local session_id)
        | [] ->
            if not (Unix.isatty Unix.stdin && Unix.isatty Unix.stderr) then begin
              (* an explicit --server still resolves first, like
                 the original handler *)
              match explicit_server_endpoint parsed with
              | Error message ->
                  prerr_endline message;
                  1
              | Ok _ ->
                  prerr_endline Session_cmd.export_no_id_error;
                  1
            end
            else (
              match explicit_server_endpoint parsed with
              | Error message ->
                  prerr_endline message;
                  1
              | Ok endpoint ->
                  let sessions =
                    match endpoint with
                    | Some endpoint -> (
                        match
                          remote_data endpoint ~method_:"GET"
                            (Printf.sprintf
                               "/api/session?limit=%d&order=desc&parentID=null&%s"
                               Session_cmd.export_picker_limit
                               (remote_location_query ()))
                            None
                        with
                        | Ok (Json.Array rows) ->
                            List.filter_map
                              (fun row ->
                                match remote_string row "id" with
                                | None -> None
                                | Some id ->
                                    let updated =
                                      match Json.find "time" row with
                                      | Some t -> (
                                          match Json.find "updated" t with
                                          | Some (Json.Number raw) ->
                                              Option.value
                                                (Int64.of_string_opt raw)
                                                ~default:0L
                                          | _ -> 0L)
                                      | None -> 0L
                                    in
                                    Some
                                      ( id,
                                        Session_cmd.export_picker_label ~id
                                          (remote_string row "title"),
                                        updated ))
                              rows
                        | _ -> [])
                    | None ->
                        let ctx = load_context () in
                        let listed =
                          Session_store.list ctx.store
                            ~parent:Session_store.Root
                            ~directory:(Sys.getcwd ())
                            ~limit:Session_cmd.export_picker_limit ()
                        in
                        let sessions =
                          List.map
                            (fun session ->
                              ( session.Session.id,
                                Session_cmd.export_picker_label
                                  ~id:session.Session.id
                                  session.Session.title,
                                session.Session.time_updated ))
                            listed
                        in
                        close_context ctx;
                        sessions
                  in
                  match export_picker sessions with
                  | `Empty -> 0
                  | `Cancelled -> 130
                  | `Selected session_id -> (
                      match endpoint with
                      | Some endpoint -> export_remote endpoint session_id
                      | None -> export_local session_id)))

let read_file path =
  let channel = open_in_bin path in
  let text =
    Fun.protect
      ~finally:(fun () -> close_in channel)
      (fun () ->
        let buf = Buffer.create 4096 in
        (try
           while true do
             Buffer.add_channel buf channel 4096
           done
         with End_of_file -> ());
        Buffer.contents buf)
  in
  text

let session_import_command args =
  if has_help args then begin
    print_string session_import_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode session import"
        ~value_flags:[ ("--directory", "--directory") ] ~bool_flags:[] args
    with
    | Error message -> error_exit session_import_help message
    | Ok parsed -> (
        require_positionals ~help:session_import_help ~max:1 parsed;
        match parsed.positionals with
        | [] ->
            error_exit session_import_help "Missing required argument: file"
        | file :: _ -> (
            let text =
              if
                String.length file > 7
                && (String.sub file 0 7 = "http://"
                   || String.sub file 0 8 = "https://")
              then
                match Credential_chain.http ~meth:"GET" file with
                | Ok (status, body) when status >= 200 && status < 300 ->
                    Ok body
                | Ok (status, _) ->
                    Error
                      (Printf.sprintf
                         "Failed to read session data: Failed to fetch \
                          session data: %s"
                         (Lite_stub.Http.reason status))
                | Error message ->
                    Error ("Failed to read session data: " ^ message)
              else if is_directory file then
                Error
                  "Failed to read session data: Directories cannot be \
                   read like files"
              else
                try Ok (read_file file)
                with Sys_error _ ->
                  Error
                    (Printf.sprintf
                       "Failed to read session data: ENOENT: no such \
                        file or directory, open '%s'"
                       file)
            in
            match text with
            | Error message ->
                raise
                  (handler_fail message
                       [ "at cli.session.import \
                          (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
                         "at cli.session.import (definition) \
                          (/$bunfs/root/chunk-zmzz6gph.js:2:1538)" ])
            | Ok text ->
                let ctx = load_context () in
                let directory =
                  match value_of parsed "--directory" with
                  | Some dir when dir <> "" ->
                      if Filename.is_relative dir then
                        Filename.concat (Sys.getcwd ()) dir
                      else dir
                  | _ -> Sys.getcwd ()
                in
                let result =
                  Session_cmd.import_into ~directory
                    ~project_id:(project_id_of directory) ctx.store text
                in
                (match result with
                 | Ok (Session_cmd.Imported session_id) ->
                     (match Session_store.get ctx.store session_id with
                      | Some session -> persist_session ctx session
                      | None -> ());
                     print_string
                       (Session_cmd.import_output
                          (Session_cmd.Imported session_id))
                 | Ok Session_cmd.Already_exists ->
                     prerr_string
                       (Session_cmd.import_output Session_cmd.Already_exists)
                 | Error message -> prerr_endline message);
                close_context ctx;
                (match result with Ok _ -> 0 | Error _ -> 1)))

let session_command args =
  parent_dispatch ~help:session_help ~command:"opencode session"
    ~subs:
      [
        ("list", session_list_help, session_list_command);
        ("delete", session_delete_help, session_delete_command);
        ("export", session_export_help, session_export_command);
        ("import", session_import_help, session_import_command);
      ]
    args

(* --- acp --- *)

let acp_command args =
  if has_help args then begin
    print_string acp_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~server_flags:false ~command:"opencode acp" ~value_flags:[]
        ~bool_flags:[ "--login" ] args
    with
    | Error message -> error_exit acp_help message
    | Ok parsed ->
        if parsed.positionals <> [] then
          error_exit acp_help
            (unexpected_positionals parsed.positionals)
        else if has_bool parsed "--login" then auth_login_command []
        else error_exit acp_help (Lite_stub.unavailable "the ACP server")

let stats_of_store store options range : Stats_debug.stats =
  let in_range ms =
    let ms = Int64.to_float ms in
    ms < range.Stats_debug.to_ms
    && (match range.from_ms with None -> true | Some from -> ms >= from)
  in
  let sessions =
    Session_store.list store ~limit:100000 ()
    |> List.filter (fun (s : Session.t) -> in_range s.time_created)
  in
  let prompts = ref 0 and steps = ref 0 in
  let tokens = ref Stats_debug.zero_tokens in
  let cost = ref 0. in
  let models = Hashtbl.create 16 in
  let tools = Hashtbl.create 16 in
  let activity = Hashtbl.create 64 in
  let add_tokens (t : Message.tokens) =
    let cur = !tokens in
    tokens :=
      {
        Stats_debug.input = cur.input +. t.input;
        output = cur.output +. t.output;
        reasoning = cur.reasoning +. t.reasoning;
        cache_read = cur.cache_read +. t.cache_read;
        cache_write = cur.cache_write +. t.cache_write;
      }
  in
  List.iter
    (fun (listed : Session.t) ->
      (* listed may be metadata; scan history uncached, one
         session at a time, without pinning it in the store *)
      let session =
        Option.value
          (Session_store.load_uncached store listed.Session.id)
          ~default:listed
      in
      List.iter
        (fun message ->
          if in_range (Message.time_created message) then
            match message with
            | Message.User _ -> incr prompts
            | Message.Assistant m ->
                incr steps;
                let day =
                  let lt =
                    Unix.localtime
                      (Int64.to_float m.base.time_created /. 1000.)
                  in
                  Printf.sprintf "%04d-%02d-%02d" (lt.tm_year + 1900)
                    (lt.tm_mon + 1) lt.tm_mday
                in
                Hashtbl.replace activity day
                  (1 + Option.value (Hashtbl.find_opt activity day) ~default:0);
                (match m.tokens with Some t -> add_tokens t | None -> ());
                let mcost = Option.value m.cost ~default:0. in
                cost := !cost +. mcost;
                let key =
                  (m.model.providerID, m.model.id, m.model.variant)
                in
                let usage =
                  Option.value (Hashtbl.find_opt models key)
                    ~default:
                      {
                        Stats_debug.provider_id = m.model.providerID;
                        model_id = m.model.id;
                        variant = m.model.variant;
                        steps = 0;
                        tokens = Stats_debug.zero_tokens;
                        cost = 0.;
                      }
                in
                let mtokens =
                  match m.tokens with
                  | None -> usage.tokens
                  | Some t ->
                      {
                        Stats_debug.input = usage.tokens.input +. t.input;
                        output = usage.tokens.output +. t.output;
                        reasoning = usage.tokens.reasoning +. t.reasoning;
                        cache_read =
                          usage.tokens.cache_read +. t.cache_read;
                        cache_write =
                          usage.tokens.cache_write +. t.cache_write;
                      }
                in
                Hashtbl.replace models key
                  {
                    usage with
                    steps = usage.steps + 1;
                    tokens = mtokens;
                    cost = usage.cost +. mcost;
                  };
                List.iter
                  (function
                    | Message.Tool { name; state; _ } ->
                        let usage =
                          Option.value (Hashtbl.find_opt tools name)
                            ~default:
                              {
                                Stats_debug.name;
                                calls = 0;
                                succeeded = 0;
                                failed = 0;
                                unfinished = 0;
                                duration_p50 = None;
                              }
                        in
                        let usage =
                          match state with
                          | Message.Completed _ ->
                              {
                                usage with
                                calls = usage.calls + 1;
                                succeeded = usage.succeeded + 1;
                              }
                          | Message.Error _ ->
                              {
                                usage with
                                calls = usage.calls + 1;
                                failed = usage.failed + 1;
                              }
                          | Message.Streaming _ | Message.Running _ ->
                              {
                                usage with
                                calls = usage.calls + 1;
                                unfinished = usage.unfinished + 1;
                              }
                        in
                        Hashtbl.replace tools name usage
                    | Message.Text _ | Message.Reasoning _ | Message.Compaction_part _ -> ())
                  m.content
            | _ -> ())
        (Session.history session))
    sessions;
  let tool_list =
    Hashtbl.fold (fun _ usage acc -> usage :: acc) tools []
    |> List.sort (fun a b -> compare b.Stats_debug.calls a.calls)
  in
  let totals =
    List.fold_left
      (fun acc (u : Stats_debug.tool_usage) ->
        {
          Stats_debug.t_calls = acc.Stats_debug.t_calls + u.calls;
          t_succeeded = acc.t_succeeded + u.succeeded;
          t_failed = acc.t_failed + u.failed;
          t_unfinished = acc.t_unfinished + u.unfinished;
        })
      {
        Stats_debug.t_calls = 0;
        t_succeeded = 0;
        t_failed = 0;
        t_unfinished = 0;
      }
      tool_list
  in
  let activity_list =
    Hashtbl.fold
      (fun date steps acc -> { Stats_debug.date; steps } :: acc)
      activity []
    |> List.sort (fun a b -> String.compare a.Stats_debug.date b.date)
  in
  let streak =
    let today =
      let lt = Unix.localtime (Unix.gettimeofday ()) in
      Stats_debug.days_from_civil (lt.tm_year + 1900) (lt.tm_mon + 1)
        lt.tm_mday
    in
    let active =
      List.map
        (fun (a : Stats_debug.activity) ->
          match String.split_on_char '-' a.date with
          | [ y; m; d ] ->
              Stats_debug.days_from_civil (int_of_string y) (int_of_string m)
                (int_of_string d)
          | _ -> -1)
        activity_list
    in
    let rec go day count =
      if List.mem day active then go (day - 1) (count + 1) else count
    in
    if List.mem today active then go today 0 else go (today - 1) 0
  in
  {
    Stats_debug.range_from_ms =
      Option.value range.from_ms ~default:0.;
    range_to_ms = range.to_ms;
    sessions =
      List.length
        (List.filter
           (fun (s : Session.t) -> s.parentID = None)
           sessions);
    subagents =
      List.length
        (List.filter
           (fun (s : Session.t) -> s.parentID <> None)
           sessions);
    prompts = !prompts;
    steps = !steps;
    tokens = !tokens;
    cost = !cost;
    tools =
      (match Stats_debug.requested_tool_mode options with
       | Stats_debug.Mode_none -> Stats_debug.Tools_none
       | Mode_summary -> Tools_summary totals
       | Mode_detail -> Tools_detail (totals, tool_list));
    active_days = List.length activity_list;
    streak;
    activity = activity_list;
    models =
      Hashtbl.fold (fun _ usage acc -> usage :: acc) models []
      |> List.sort
           (fun (a : Stats_debug.model_usage) (b : Stats_debug.model_usage) ->
             compare b.steps a.steps);
  }

let stats_command args =
  if has_help args then begin
    print_string stats_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode stats"
        ~value_flags:
          [
            ("--days", "--days"); ("--year", "--year");
            ("--project", "--project"); ("--limit", "--limit");
          ]
        ~bool_flags:[ "--all"; "--models"; "--tools"; "--cost"; "--full"; "--json" ]
        args
    with
    | Error message -> error_exit stats_help message
    | Ok parsed -> (
        let int_flag name =
          match value_of parsed name with
          | None -> Ok None
          | Some text -> Result.map Option.some (parse_int_flag name text)
        in
        match (int_flag "--days", int_flag "--year", int_flag "--limit") with
        | Error message, _, _ | _, Error message, _ | _, _, Error message ->
            error_exit stats_help message
        | Ok days, Ok year, Ok limit -> (
            let options =
              {
                Stats_debug.days;
                year;
                all = has_bool parsed "--all";
                project = value_of parsed "--project";
                models = has_bool parsed "--models";
                tools = has_bool parsed "--tools";
                cost = has_bool parsed "--cost";
                full = has_bool parsed "--full";
                limit = Option.value limit ~default:5;
                json = has_bool parsed "--json";
              }
            in
            match Stats_debug.validate_stats_options options with
            | Error message ->
                (* handlers/stats.ts catches its own failure: bare
                   message on stderr, exitCode 1, no failed log. *)
                prerr_endline message;
                1
            | Ok options ->
                require_positionals ~help:stats_help ~max:0 parsed;
                let now_ms = Unix.gettimeofday () *. 1000. in
                let range = Stats_debug.stats_range ~now_ms options in
                let remote_stats =
                  match explicit_server_endpoint parsed with
                  | Error message -> `Error message
                  | Ok None -> `Local
                  | Ok (Some endpoint) ->
                      let tools_mode =
                        if options.tools || options.full then "detail"
                        else "summary"
                      in
                      let path =
                        Printf.sprintf
                          "/api/experimental/session/stats?tools=%s&to=%.0f%s"
                          tools_mode range.to_ms
                          (match range.from_ms with
                           | Some from_ms -> Printf.sprintf "&from=%.0f" from_ms
                           | None -> "")
                      in
                      (match remote_data endpoint ~method_:"GET" path None with
                       | Ok data -> `Remote (Stats_debug.stats_of_json data)
                       | Error message -> `Error message)
                in
                match remote_stats with
                | `Error message -> prerr_endline message; 1
                | (`Local | `Remote _) as source ->
                let ctx =
                  match source with `Local -> Some (load_context ()) | _ -> None
                in
                let stats =
                  match (source, ctx) with
                  | `Remote stats, _ -> stats
                  | _, Some ctx -> stats_of_store ctx.store options range
                  | _ -> assert false
                in
                let width =
                  match Sys.getenv_opt "COLUMNS" with
                  | Some text ->
                      Option.value (int_of_string_opt text) ~default:80
                  | None -> 80
                in
                let color =
                  Unix.isatty Unix.stdout && Sys.getenv_opt "NO_COLOR" = None
                in
                print_endline
                  (Stats_debug.stats_output stats options ~label:range.label
                     ~color ~width ~colorfgbg:(Sys.getenv_opt "COLORFGBG"));
                Option.iter close_context ctx;
                0))

(* --- service / serve --- *)

let service_command_line () =
  [ self_executable (); "serve"; "--service" ]

let service_simple_command name description action args =
  if has_help args then begin
    print_string (service_simple_help description name);
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~server_flags:false
        ~command:("opencode service " ^ name) ~value_flags:[] ~bool_flags:[]
        args
    with
    | Error message ->
        error_exit (service_simple_help description name) message
    | Ok parsed ->
        if parsed.positionals <> [] then
          error_exit (service_simple_help description name)
            (unexpected_positionals parsed.positionals)
        else action ()

let service_error_frames operation =
  match operation with
  | "get" ->
      [ "at w (/$bunfs/root/chunk-f5xmjx72.js:2:3621)";
        "at <anonymous> (/$bunfs/root/chunk-f5xmjx72.js:3:781)";
        "at cli.service-config.get (/$bunfs/root/chunk-sedvnsaa.js:2:904)";
        "at cli.service-config.get (definition) \
         (/$bunfs/root/chunk-f5xmjx72.js:3:618)";
        "at cli.service.get (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
        "at cli.service.get (definition) \
         (/$bunfs/root/chunk-sedvnsaa.js:2:840)" ]
  | "set" ->
      [ "at w (/$bunfs/root/chunk-f5xmjx72.js:2:3621)";
        "at <anonymous> (/$bunfs/root/chunk-f5xmjx72.js:3:1342)";
        "at cli.service-config.set (/$bunfs/root/chunk-et713jd9.js:2:911)";
        "at cli.service-config.set (definition) \
         (/$bunfs/root/chunk-f5xmjx72.js:3:1291)";
        "at cli.service.set (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
        "at cli.service.set (definition) \
         (/$bunfs/root/chunk-et713jd9.js:2:819)" ]
  | _ ->
      [ "at w (/$bunfs/root/chunk-f5xmjx72.js:2:3621)";
        "at <anonymous> (/$bunfs/root/chunk-f5xmjx72.js:3:2693)";
        "at cli.service-config.unset (/$bunfs/root/chunk-8r7yc2z4.js:2:861)";
        "at cli.service-config.unset (definition) \
         (/$bunfs/root/chunk-f5xmjx72.js:3:2642)";
        "at cli.service.unset (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
        "at cli.service.unset (definition) \
         (/$bunfs/root/chunk-8r7yc2z4.js:2:817)" ]

let service_result = function
  | Ok endpoint ->
      print_endline endpoint.Service.url;
      0
  | Error message ->
      prerr_endline message;
      1

let service_get_command args =
  if has_help args then begin
    print_string service_get_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~server_flags:false ~command:"opencode service get"
        ~value_flags:[] ~bool_flags:[] args
    with
    | Error message -> error_exit service_get_help message
    | Ok parsed -> (
        require_positionals ~help:service_get_help ~max:2 parsed;
        let key, name =
          match parsed.positionals with
          | [] -> (None, None)
          | [ key ] -> (Some key, None)
          | key :: name :: _ -> (Some key, Some name)
        in
        match
          Service.service_get (Platform.Paths.current ()) ?key ?name ()
        with
        | Ok output ->
            print_endline output;
            0
        | Error message ->
            raise (handler_die message (service_error_frames "get")))

let service_set_command args =
  if has_help args then begin
    print_string service_set_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~server_flags:false ~command:"opencode service set"
        ~value_flags:[] ~bool_flags:[] args
    with
    | Error message -> error_exit service_set_help message
    | Ok parsed -> (
        require_positionals ~help:service_set_help ~max:3 parsed;
        match parsed.positionals with
        | [] -> error_exit service_set_help "Missing required argument: key"
        | [ _ ] ->
            error_exit service_set_help "Missing required argument: value"
        | key :: value :: rest -> (
            let nested_value =
              match rest with [] -> None | v :: _ -> Some v
            in
            match
              Service.service_set (Platform.Paths.current ())
                ~stop_service:(fun () -> Service.stop ()) ~key ~value
                ?nested_value ()
            with
            | Ok () -> 0
            | Error message ->
                raise (handler_die message (service_error_frames "set"))))

let service_unset_command args =
  if has_help args then begin
    print_string service_unset_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~server_flags:false ~command:"opencode service unset"
        ~value_flags:[] ~bool_flags:[] args
    with
    | Error message -> error_exit service_unset_help message
    | Ok parsed -> (
        require_positionals ~help:service_unset_help ~max:2 parsed;
        match parsed.positionals with
        | [] -> error_exit service_unset_help "Missing required argument: key"
        | key :: rest -> (
            let name = match rest with [] -> None | n :: _ -> Some n in
            match
              Service.service_unset (Platform.Paths.current ())
                ~stop_service:(fun () -> Service.stop ()) ~key ?name ()
            with
            | Ok () -> 0
            | Error message ->
                raise
                  (handler_die message (service_error_frames "unset"))))

let service_command args =
  parent_dispatch ~help:service_help ~command:"opencode service"
    ~subs:
      [
        ( "start",
          service_simple_help "Start the background server" "start",
          service_simple_command "start" "Start the background server"
            (fun () ->
              prerr_endline (Lite_stub.unavailable "the background server");
              1) );
        ( "restart",
          service_simple_help "Restart the background server" "restart",
          service_simple_command "restart" "Restart the background server"
            (fun () ->
              prerr_endline (Lite_stub.unavailable "the background server");
              1) );
        ( "status",
          service_simple_help "Show background server status" "status",
          service_simple_command "status" "Show background server status"
            (fun () ->
              prerr_endline (Lite_stub.unavailable "the background server");
              1) );
        ( "stop",
          service_simple_help "Stop the background server" "stop",
          service_simple_command "stop" "Stop the background server"
            (fun () ->
              prerr_endline (Lite_stub.unavailable "the background server");
              1) );
        ("get", service_get_help, service_get_command);
        ("set", service_set_help, service_set_command);
        ("unset", service_unset_help, service_unset_command);
      ]
    args

(* Serve lifecycle identical to Service.run_serve (registration,
   password, listening line), but the accept loop is
   Server_events.serve_fd so event.subscribe streams stay open and
   observe mutations published by the wrapped handlers. The
   background service reaches this through [serve --service]. *)
(* Config watch (core/config.ts reconcileWatches + reload): poll
   the Config_watch.plan targets, debounce, and on an input change
   reload entries, reapply observers (Config_wire.reload) and
   publish config.updated. Polling stands in for the native
   watcher; plan/inputs semantics are the original's. *)
let reload_config_now ctx ~paths ~directory =
  (* Config hot reload (config.ts reload + provider.reload):
     rebuild config/catalog/agents over the reloaded entries so
     a provider written while running (cxu sync) reaches
     /model without a restart, like the original. Compute
     everything before assigning: a failed reload keeps the
     previous config/catalog live instead of half-applying.
     Plugin transforms are not re-run. *)
  try
    let next_sources = discover_sources paths directory in
    let loaded =
      Config_load.load
        ?content:(Sys.getenv_opt "OPENCODE_CONFIG_CONTENT") ~paths
        ~sources:next_sources ~start:directory ()
    in
    (* A malformed/rejected document keeps the previous
       config/catalog live (fail-closed): writing bad JSON must
       not empty the model list or crash the session; fixing
       the file reloads cleanly on the next watcher tick. *)
    (match
       List.find_opt
         (fun (item : Config_load.sourced_diagnostic) ->
           item.diagnostic.Config.kind = Config.Invalid
           && item.diagnostic.Config.path = [ "$" ])
         loaded.Config_load.diagnostics
     with
     | Some item ->
         failwith
           (Printf.sprintf "%s: %s" item.source
              item.diagnostic.Config.message)
     | None -> ());
    let config = loaded.Config_load.config in
    let entries = insert_remote_entries loaded.Config_load.entries in
    let base = Models_catalog.prepare (load_catalog paths) in
    let overlaid, _ = Models_catalog.apply_config base config in
    (* Assign config/entries before finalizing: the finalize
       closure reads live entries for the policy filter. *)
    let previous_config = ctx.config in
    let previous_entries = ctx.config_entries in
    let previous_catalog = ctx.catalog in
    let previous_agents = ctx.agents in
    (try
       ctx.config <- config;
       ctx.config_entries <- entries;
       let catalog =
         match !(ctx.finalize_reloaded_catalog) with
         | Some finalize -> finalize overlaid
         | None ->
             let catalog =
               List.fold_left
                 (fun catalog
                      (rule : Provider_plugins.Attribution.rule) ->
                   let configured =
                     if rule.configured_only then Some ctx.connected_ids
                     else None
                   in
                   let providers =
                     Provider_plugins.Attribution.apply ?configured rule
                       (List.map
                          (fun (snap : Models_catalog.snapshot) ->
                            snap.provider)
                          catalog)
                   in
                   List.map2
                     (fun (snap : Models_catalog.snapshot) provider ->
                       { snap with provider })
                     catalog providers)
                 overlaid Provider_plugins.Attribution.rules
             in
             Free_models.prepare ~getenv:Sys.getenv_opt
               ~connected:ctx.connected catalog
       in
       let agents =
         Agent.apply_documents ~home:paths.home
           (Agent.registry_of
              (Agent.builtins ~home:paths.home
                 ~full_codemode:(flag_of ctx "full_codemode") ()))
           (agent_documents entries)
       in
       ctx.catalog <- catalog;
       ctx.agents <- agents
     with e ->
       ctx.config <- previous_config;
       ctx.config_entries <- previous_entries;
       ctx.catalog <- previous_catalog;
       ctx.agents <- previous_agents;
       raise e);
    Config_wire.reload ctx.config_wire ctx.config_entries;
    List.iter
      (fun (cached, directory, service) ->
        if cached == ctx then
          register_reference_config ~directory ctx service)
      !reference_services;
    ignore !goal_event_producer;
    (match !config_reloaded_hook with
     | Some sync -> (try sync () with _ -> ())
     | None -> ());
    Debug_log.logf "config reload: providers=%d configured=%s"
      (List.length ctx.catalog)
      (String.concat ","
         (List.map fst
            (Option.value ctx.config.Config.providers ~default:[])));
    Ok ()
  with e ->
    Debug_log.logf "config reload failed: %s" (Printexc.to_string e);
    Error (Printexc.to_string e)

let start_config_watcher ctx ~paths ~directory =
  if not (filewatcher_enabled ()) then
    Debug_log.log "config watcher: disabled by env"
  else
  ignore
    (Thread.create
       (fun () ->
         let sources = ref (discover_sources paths directory) in
         let snapshot = ref (Config_watch.snapshot !sources) in
         Debug_log.logf "config watcher: started directory=%s files=%d"
           directory (List.length !snapshot);
         while true do
           Unix.sleepf 1.0;
           (try
              if Config_watch.unchanged !snapshot then ()
              else
              let next_sources = discover_sources paths directory in
              let next = Config_watch.snapshot next_sources in
              if next <> !snapshot then begin
                Debug_log.logf
                  "config watcher: change detected files=%d -> %d"
                  (List.length !snapshot) (List.length next);
                (* debounce 100ms like the original reload stream *)
                Unix.sleepf 0.1;
                sources := next_sources;
                snapshot := Config_watch.snapshot next_sources;
                ignore (reload_config_now ctx ~paths ~directory)
              end
            with e ->
              Debug_log.logf "config watcher: poll failed: %s"
                (Printexc.to_string e))
         done)
       ())

let () =
  config_watcher_hook := Some start_config_watcher;
  config_reload_hook := Some reload_config_now

(* Set when serve stops via SIGINT/SIGTERM: the original turns
   signals into interruption, cleans up (registration file,
   connections) and exits 130/143. *)
let configure_generate_ops ?(sweep = true) ctx =
  if sweep then begin
    sweep_shell_recovery ctx;
    sweep_generic_recovery ctx
  end

let () = video_recovery_hook := Some (configure_generate_ops)

let () =
  catalog_loaded_hook :=
    Some (fun ctx -> configure_generate_ops ~sweep:false ctx)

(* Seed the location list endpoints with real data (command /
   reference / skill / form / mcp / plugin / shell / pty /
   worktree / permission / integration, config policies and
   experimental flags) as the core services would hold them. *)
(* Server model/provider/agent lists (handlers/model.ts,
   provider.ts, agent.ts): models and available providers come
   from the available catalog; provider.get searches the full
   catalog. *)
let server_agent_json (agent : Agent.info) =
  let opt name value fields =
    match value with
    | Some value -> (name, value) :: fields
    | None -> fields
  in
  Json.Object
    ([
       ("id", Json.String agent.id);
       ("name", Json.String agent.name);
     ]
    @ opt "model"
        (Option.map
           (fun (ref : Model_ref.t) ->
             Json.Object
               ([
                  ("id", Json.String ref.model_id);
                  ("providerID", Json.String ref.provider_id);
                ]
               @
               match ref.variant with
               | Some variant -> [ ("variant", Json.String variant) ]
               | None -> []))
           agent.model)
        []
    @ [
       ( "request",
         Json.Object
           [
             ("settings", agent.request.settings);
             ( "headers",
               Json.Object
                 (List.map
                    (fun (key, value) -> (key, Json.String value))
                    agent.request.headers) );
             ("body", agent.request.body);
           ] );
     ]
    @ opt "system"
        (Option.map (fun value -> Json.String value) agent.system)
        []
    @ opt "instructions"
        (Option.map
           (function
             | Agent.Text text -> Json.String text
             | Agent.Selected_unselected { selected; unselected } ->
                 Json.Object
                   [
                     ("selected", Json.String selected);
                     ("unselected", Json.String unselected);
                   ])
           agent.instructions)
        []
    @ opt "description"
        (Option.map (fun value -> Json.String value) agent.description)
        []
    @ [
        ("mode", Json.String (Agent.mode_to_string agent.mode));
        ("hidden", Json.Bool agent.hidden);
      ]
    @ opt "color"
        (Option.map (fun value -> Json.String value) agent.color)
        []
    @ opt "steps"
        (Option.map
           (fun value -> Json.Number (string_of_int value))
           agent.steps)
        []
    @ [
        ( "permissions",
          Json.Array
            (List.map
               (fun (rule : Permission.rule) ->
                 Json.Object
                   [
                     ("action", Json.String rule.action);
                     ("resource", Json.String rule.resource);
                     ( "effect",
                       Json.String (Permission.effect_to_string rule.effect)
                     );
                   ])
               agent.permissions) );
      ])

let seed_server_lists ctx (_paths : Platform.Paths.t) directory =
  let mcp_registry =
    Lite_stub.Mcp_wiring.of_config
      ~directory ~version
      ~managed:(Managed_policy.statements_of_entries ctx.config_entries)
      ~apps:(flag_enabled ctx "mcp_apps") ~form_state:ctx.deep
      ?kv_db:(Option.map Store_wiring.db ctx.wired)
      ?workspace_id:None ~credentials:ctx.credentials
      ?identity_service:(identity_service_of ctx)
      ~identities:[]
      ctx.config
  in
  ignore (Lite_stub.Mcp_wiring.connect_all mcp_registry);
  namespace_mcp_registry := Some mcp_registry;
  mcp_registry

let command_initialize_template = "Create or update `AGENTS.md` for this repository.\n\nThe goal is a compact instruction file that helps future OpenCode sessions avoid mistakes and ramp up quickly. Every line should answer: \"Would an agent likely miss this without help?\" If not, leave it out.\n\nUser-provided focus or constraints (honor these):\n$ARGUMENTS\n\n## How to investigate\n\nRead the highest-value sources first:\n- `README*`, root manifests, workspace config, lockfiles\n- build, test, lint, formatter, typecheck, and codegen config\n- CI workflows and pre-commit / task runner config\n- existing instruction files (`AGENTS.md`, `CLAUDE.md`, `.cursor/rules/`, `.cursorrules`, `.github/copilot-instructions.md`)\n- repo-local OpenCode config such as `opencode.json`\n\nIf architecture is still unclear after reading config and docs, inspect a small number of representative code files to find the real entrypoints, package boundaries, and execution flow. Prefer reading the files that explain how the system is wired together over random leaf files.\n\nPrefer executable sources of truth over prose. If docs conflict with config or scripts, trust the executable source and only keep what you can verify.\n\n## What to extract\n\nLook for the highest-signal facts for an agent working in this repo:\n- exact developer commands, especially non-obvious ones\n- how to run a single test, a single package, or a focused verification step\n- required command order when it matters, such as `lint -> typecheck -> test`\n- monorepo or multi-package boundaries, ownership of major directories, and the real app/library entrypoints\n- framework or toolchain quirks: generated code, migrations, codegen, build artifacts, special env loading, dev servers, infra deploy flow\n- testing quirks: fixtures, integration test prerequisites, snapshot workflows, required services, flaky or expensive suites\n- important constraints from existing instruction files worth preserving\n\nGood `AGENTS.md` content is usually hard-earned context that took reading multiple files to infer.\n\n## Questions\n\nOnly ask the user questions if the repo cannot answer something important. Use the `question` tool for one short batch at most.\n\nGood questions:\n- undocumented team conventions\n- branch / PR / release expectations\n- missing setup or test prerequisites that are known but not written down\n\nDo not ask about anything the repo already makes clear.\n\n## Writing rules\n\nInclude only high-signal, repo-specific guidance such as:\n- exact commands and shortcuts the agent would otherwise guess wrong\n- architecture notes that are not obvious from filenames\n- conventions that differ from language or framework defaults\n- setup requirements, environment quirks, and operational gotchas\n- references to existing instruction sources that matter\n\nExclude:\n- generic software advice\n- long tutorials or exhaustive file trees\n- obvious language conventions\n- speculative claims or anything you could not verify\n- content better stored in another file referenced via `opencode.json` `instructions`\n\nWhen in doubt, omit.\n\nPrefer short sections and bullets. If the repo is simple, keep the file simple. If the repo is large, summarize the few structural facts that actually change how an agent should work.\n\nIf `AGENTS.md` already exists at `${path}`, improve it in place rather than rewriting blindly. Preserve verified useful guidance, delete fluff or stale claims, and reconcile it with the current codebase.\n"

let command_review_template = "You are a code reviewer. Your job is to review code changes and provide actionable feedback.\n\n---\n\nInput: $ARGUMENTS\n\n---\n\n## Determining What to Review\n\nBased on the input provided, determine which type of review to perform:\n\n1. **No arguments (default)**: Review all uncommitted changes\n   - Run: `git diff` for unstaged changes\n   - Run: `git diff --cached` for staged changes\n   - Run: `git status --short` to identify untracked (net new) files\n\n2. **Commit hash** (40-char SHA or short hash): Review that specific commit\n   - Run: `git show $ARGUMENTS`\n\n3. **Branch name**: Compare current branch to the specified branch\n   - Run: `git diff $ARGUMENTS...HEAD`\n\n4. **PR URL or number** (contains \"github.com\" or \"pull\" or looks like a PR number): Review the pull request\n   - Run: `gh pr view $ARGUMENTS` to get PR context\n   - Run: `gh pr diff $ARGUMENTS` to get the diff\n\nUse best judgement when processing input.\n\n---\n\n## Gathering Context\n\n**Diffs alone are not enough.** After getting the diff, read the entire file(s) being modified to understand the full context. Code that looks wrong in isolation may be correct given surrounding logic—and vice versa.\n\n- Use the diff to identify which files changed\n- Use `git status --short` to identify untracked files, then read their full contents\n- Read the full file to understand existing patterns, control flow, and error handling\n- Check for existing style guide or conventions files (CONVENTIONS.md, AGENTS.md, .editorconfig, etc.)\n\n---\n\n## What to Look For\n\n**Bugs** - Your primary focus.\n- Logic errors, off-by-one mistakes, incorrect conditionals\n- If-else guards: missing guards, incorrect branching, unreachable code paths\n- Edge cases: null/empty/undefined inputs, error conditions, race conditions\n- Security issues: injection, auth bypass, data exposure\n- Broken error handling that swallows failures, throws unexpectedly or returns error types that are not caught.\n\n**Structure** - Does the code fit the codebase?\n- Does it follow existing patterns and conventions?\n- Are there established abstractions it should use but doesn't?\n- Excessive nesting that could be flattened with early returns or extraction\n\n**Performance** - Only flag if obviously problematic.\n- O(n²) on unbounded data, N+1 queries, blocking I/O on hot paths\n\n**Behavior Changes** - If a behavioral change is introduced, raise it (especially if it's possibly unintentional).\n\n---\n\n## Before You Flag Something\n\n**Be certain.** If you're going to call something a bug, you need to be confident it actually is one.\n\n- Only review the changes - do not review pre-existing code that wasn't modified\n- Don't flag something as a bug if you're unsure - investigate first\n- Don't invent hypothetical problems - if an edge case matters, explain the realistic scenario where it breaks\n- If you need more context to be sure, use the tools below to get it\n\n**Don't be a zealot about style.** When checking code against conventions:\n\n- Verify the code is *actually* in violation. Don't complain about else statements if early returns are already being used correctly.\n- Some \"violations\" are acceptable when they're the simplest option. A `let` statement is fine if the alternative is convoluted.\n- Excessive nesting is a legitimate concern regardless of other style choices.\n\n---\n\n## Tools\n\nUse these to inform your review:\n\n- **Explore agent** - Find how existing code handles similar problems. Check patterns, conventions, and prior art before claiming something doesn't fit.\n- **Available documentation and code-search tools** - Verify correct usage of libraries/APIs before flagging something as wrong.\n- **Web Search** - Research best practices if you're unsure about a pattern.\n\nIf you're uncertain about something and can't verify it with these tools, say \"I'm not sure about X\" rather than flagging it as a definite issue.\n\n---\n\n## Output\n\n1. If there is a bug, be direct and clear about why it is a bug.\n2. Clearly communicate severity of issues. Do not overstate severity.\n3. Critiques should clearly and explicitly communicate the scenarios, environments, or inputs that are necessary for the bug to arise. The comment should immediately indicate that the issue's severity depends on these factors.\n4. Your tone should be matter-of-fact and not accusatory or overly positive. It should read as a helpful AI assistant suggestion without sounding too much like a human reviewer.\n5. Write so the reader can quickly understand the issue without reading too closely.\n6. AVOID flattery, do not give any comments that are not helpful to the reader.\n"

let json_string_field json key =
  match Json.find key json with
  | Some (Json.String value) -> Some value
  | _ -> None

let replace_all_text text needle replacement =
  let length = String.length text and needle_length = String.length needle in
  if needle_length = 0 then text
  else
    let buffer = Buffer.create length in
    let rec go index =
      if index >= length then ()
      else if
        index + needle_length <= length
        && String.sub text index needle_length = needle
      then begin
        Buffer.add_string buffer replacement;
        go (index + needle_length)
      end
      else begin
        Buffer.add_char buffer text.[index];
        go (index + 1)
      end
    in
    go 0;
    Buffer.contents buffer

type server_command =
  | Command_template of {
      template : string;
      agent : string option;
      model : Message.model_ref option;
      subagent : bool option;
      description : string option;
    }
  | Command_mcp_prompt of Lite_stub.Mcp.prompt
  | Command_plugin

let command_model_of_json value =
  match value with
  | Some (Json.String text) -> (
      match Model_ref.parse text with
      | Ok ref ->
          Some
            {
              Message.providerID = ref.provider_id;
              id = ref.model_id;
              variant = ref.variant;
            }
      | Error _ -> None)
  | Some (Json.Object _ as object_) -> (
      match (json_string_field object_ "providerID", json_string_field object_ "model") with
      | Some provider_id, Some model_id ->
          Some
            {
              Message.providerID = provider_id;
              id = model_id;
              variant = json_string_field object_ "variant";
            }
      | _ -> None)
  | _ -> None

let command_model_of_string text =
  Option.bind text (fun text -> command_model_of_json (Some (Json.String text)))

(* Command registry in registration order: config documents and
   markdown directories in entry order, then builtins init/review,
   MCP prompts, and plugin transform commands. Later registrations
   replace earlier ones (State editor map set). *)
(* tool/plugin/automation.ts PROMPT_AUTOMATION
   (plugin/command/automation.txt) *)
let command_automation_template =
  "Manage this project's automations.\n\nRequest: $ARGUMENTS\n\nUse \
   the `automation` tools: `tools.automation.create` to add one, and \
   `list`, `update`, `pause`, `resume` or `delete` to manage them \
   (find ids with `list`). Their descriptions explain triggers and \
   actions. If the request is empty, list the automations with \
   their name, trigger, status and next run.\n\nReply in one line: \
   what changed and when it runs.\n"

let server_command_registry ctx ~directory ~mcp_registry =
  let registry = ref [] in
  let add name command =
    registry :=
      (name, command)
      :: List.remove_assoc name !registry
  in
  add "init"
    (Command_template
       {
         template =
           replace_all_text command_initialize_template "${path}"
             directory;
         agent = None;
         model = None;
         subagent = None;
         description = Some "guided AGENTS.md setup";
       });
  add "review"
    (Command_template
       {
         template = command_review_template;
         agent = None;
         model = None;
         subagent = None;
         description =
           Some "review changes [commit|branch|pr], defaults to uncommitted";
       });
  if ctx.config.Config.automations <> Some false then
    add "automation"
      (Command_template
         {
           template = command_automation_template;
           agent = None;
           model = None;
           subagent = None;
           description =
             Some
               "create an automation, or list, update, pause, resume \
                and delete this project's automations";
         });
  List.iter
    (fun prompt ->
      add (Lite_stub.Mcp_wiring.prompt_command_name prompt) (Command_mcp_prompt prompt))
    (Lite_stub.Mcp_wiring.prompts mcp_registry);
  List.iter
    (function
      | Config_load.Document { info; _ } ->
          List.iter
            (fun (name, command) ->
              match json_string_field command "template" with
              | None -> ()
              | Some template ->
                  add name
                    (Command_template
                       {
                         template;
                         agent = json_string_field command "agent";
                         model =
                           command_model_of_json (Json.find "model" command);
                         subagent =
                           (match Json.find "subagent" command with
                           | Some (Json.Bool flag) -> Some flag
                           | _ -> (
                               match Json.find "subtask" command with
                               | Some (Json.Bool flag) -> Some flag
                               | _ -> None));
                         description = json_string_field command "description";
                       }))
            (Option.value info.Config.commands ~default:[])
      | Config_load.Integration { info; _ } ->
          List.iter
            (fun (name, command) ->
              match json_string_field command "template" with
              | None -> ()
              | Some template ->
                  add name
                    (Command_template
                       {
                         template;
                         agent = json_string_field command "agent";
                         model =
                           command_model_of_json (Json.find "model" command);
                         subagent =
                           (match Json.find "subagent" command with
                           | Some (Json.Bool flag) -> Some flag
                           | _ -> (
                               match Json.find "subtask" command with
                               | Some (Json.Bool flag) -> Some flag
                               | _ -> None));
                         description = json_string_field command "description";
                       }))
            (Option.value info.Config.commands ~default:[])
      | Config_load.Wellknown { info; _ } ->
          List.iter
            (fun (name, command) ->
              match json_string_field command "template" with
              | None -> ()
              | Some template ->
                  add name
                    (Command_template
                       {
                         template;
                         agent = json_string_field command "agent";
                         model =
                           command_model_of_json (Json.find "model" command);
                         subagent =
                           (match Json.find "subagent" command with
                           | Some (Json.Bool flag) -> Some flag
                           | _ -> (
                               match Json.find "subtask" command with
                               | Some (Json.Bool flag) -> Some flag
                               | _ -> None));
                         description = json_string_field command "description";
                       }))
            (Option.value info.Config.commands ~default:[])
      | Config_load.Directory path ->
          List.iter
            (fun (command : Server_seed.markdown_command) ->
              add command.name
                (Command_template
                   {
                     template = command.template;
                     agent = command.agent;
                     model = command_model_of_string command.model;
                     subagent = command.subagent;
                     description = command.description;
                   }))
            (Server_seed.scan_markdown_commands path))
    ctx.config_entries;
  (* ctx.plugin_commands is the plugin transform snapshot seeded
     with the builtin/config command list (seed_commands), so it
     echoes init/review/automation/goal and every config command
     back. Registering those as Command_plugin overwrote the
     templates above and, worse, made /goal expand its objective
     as a plain prompt instead of executing the goal plugin (no
     goal was ever created, so the footer ◎ goal never showed).
     Only genuinely new plugin commands register here; a config
     command named goal already sits in the registry as a
     template and keeps replacing the goal plugin, as in the
     original registration order. *)
  List.iter
    (fun (name, _description) ->
      if name <> "goal" && not (List.mem_assoc name !registry) then
        add name Command_plugin)
    ctx.plugin_commands;
  !registry

(* Extracted from server_handlers.ml: prompt file materialization
   for retained slash-command admission. *)
let max_attachment_bytes = 20 * 1024 * 1024

let attachment_mime_of_name name =
  let ext =
    match String.rindex_opt name '.' with
    | Some i ->
        String.lowercase_ascii (String.sub name i (String.length name - i))
    | None -> ""
  in
  match ext with
  | ".zip" -> Some "application/zip"
  | ".tar" -> Some "application/x-tar"
  | ".gz" -> Some "application/gzip"
  | ".bz2" -> Some "application/x-bzip2"
  | ".xz" -> Some "application/x-xz"
  | ".7z" -> Some "application/x-7z-compressed"
  | ".rar" -> Some "application/vnd.rar"
  | ".mp3" -> Some "audio/mpeg"
  | ".wav" -> Some "audio/wav"
  | ".ogg" -> Some "audio/ogg"
  | ".flac" -> Some "audio/flac"
  | ".mp4" -> Some "video/mp4"
  | ".mov" -> Some "video/quicktime"
  | ".webm" -> Some "video/webm"
  | ".doc" -> Some "application/msword"
  | ".docx" ->
      Some
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
  | ".xls" -> Some "application/vnd.ms-excel"
  | ".xlsx" ->
      Some "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  | ".ppt" -> Some "application/vnd.ms-powerpoint"
  | ".pptx" ->
      Some
        "application/vnd.openxmlformats-officedocument.presentationml.presentation"
  | ".bin" | ".exe" | ".dll" | ".so" | ".dylib" ->
      Some "application/octet-stream"
  | _ -> Prompt_attach.mime_of_path name

let attachment_is_textual mime =
  mime = ""
  || (String.length mime >= 5 && String.sub mime 0 5 = "text/")
  || mime = "application/json"
  || mime = "application/xml"
  || mime = "application/javascript"
  || mime = "application/x-javascript"
  ||
  let suffix s =
    String.length mime >= String.length s
    && String.sub mime (String.length mime - String.length s)
         (String.length s)
       = s
  in
  suffix "+json" || suffix "+xml"

let attachment_fallback_mime candidates =
  let rec go = function
    | [] -> "application/octet-stream"
    | Some mime :: _rest
      when mime <> ""
           && mime <> "application/octet-stream"
           && not
                (String.length mime >= 6 && String.sub mime 0 6 = "image/")
           && mime <> "application/pdf"
           && not (attachment_is_textual mime) ->
        mime
    | _ :: rest -> go rest
  in
  go candidates

let attachment_label item uri =
  match Option.bind (Json.find "name" item) Json.as_string with
  | Some name -> name
  | None ->
      if String.length uri >= 5 && String.sub uri 0 5 = "data:" then
        "inline attachment"
      else uri

let materialize_one_file item =
  let uri =
    Option.value (Option.bind (Json.find "uri" item) Json.as_string)
      ~default:""
  in
  let label = attachment_label item uri in
  let name_field =
    Option.bind (Json.find "name" item) Json.as_string
  in
  let finish ~bytes ~base64 ~source ~resolved_name ~declared ~start ~end_
      ~detected_mime =
    if String.length bytes > max_attachment_bytes then
      Error
        (Printf.sprintf "Attachment exceeds the %d byte limit: %s"
           max_attachment_bytes label)
    else
      let detected =
        Option.value detected_mime ~default:(Mime.detect bytes)
      in
      let file_name =
        match resolved_name with Some _ as n -> n | None -> name_field
      in
      let mime =
        if detected = "application/octet-stream" then
          attachment_fallback_mime
            [
              declared;
              Option.bind file_name attachment_mime_of_name;
            ]
        else detected
      in
      let content, base64 =
        if mime = "text/plain" && start <> None then
          let start = Option.get start in
          let lines = String.split_on_char '\n' bytes in
          let sliced =
            lines
            |> List.filteri (fun i _ ->
                   i >= start - 1
                   && (match end_ with None -> true | Some e -> i < e))
          in
          (String.concat "\n" sliced, None)
        else (bytes, base64)
      in
      let data =
        match base64 with
        | Some value -> value
        | None -> Image_resize.base64_encode content
      in
      let resizable =
        List.mem mime
          [ "image/png"; "image/jpeg"; "image/gif"; "image/webp";
            "image/bmp" ]
      in
      let normalized =
        if not resizable then Ok (data, mime)
        else
          match
            Image_resize.normalize ~limits:Image_resize.default_limits
              ~resource:label { Image_resize.mime; base64 = data }
          with
          | Ok result -> Ok (result.base64, result.mime)
          | Error Image_resize.Resizer_unavailable -> Ok (data, mime)
          | Error error -> Error (Image_resize.error_message error)
      in
      match normalized with
      | Error _ as error -> error
      | Ok (data, mime) ->
          Ok
            (Json.Object
               ([
                  ("data", Json.String data);
                  ("mime", Json.String mime);
                  ("source", source);
                ]
               @ (match
                    match name_field with
                    | Some _ as n -> n
                    | None -> resolved_name
                  with
                 | Some name -> [ ("name", Json.String name) ]
                 | None -> [])
               @ (match Json.find "description" item with
                 | Some value -> [ ("description", value) ]
                 | None -> [])
               @
               match Json.find "mention" item with
               | Some value -> [ ("mention", value) ]
               | None -> []))
  in
  let starts prefix =
    String.length uri >= String.length prefix
    && String.sub uri 0 (String.length prefix) = prefix
  in
  if starts "data:" then
    match String.index_opt uri ',' with
    | None -> Error ("Invalid attachment data URL: " ^ label)
    | Some comma ->
        let metadata = String.sub uri 5 (comma - 5) in
        let payload =
          String.sub uri (comma + 1) (String.length uri - comma - 1)
        in
        let declared =
          match String.split_on_char ';' metadata with
          | first :: _ ->
              Some (String.lowercase_ascii (String.trim first))
          | [] -> None
        in
        let is_base64 =
          String.split_on_char ';' metadata
          |> List.exists (fun part ->
                 String.lowercase_ascii (String.trim part) = "base64")
        in
        let decoded =
          if is_base64 then
            match Image_resize.base64_decode payload with
            | Some bytes
              when Image_resize.base64_encode bytes = payload ->
                Ok (bytes, Some payload)
            | _ -> Error ("Invalid attachment data URL: " ^ label)
          else
            (* decodeURIComponent: %XX only, '+' stays literal *)
            let buf = Buffer.create (String.length payload) in
            let rec go i =
              if i >= String.length payload then Ok (Buffer.contents buf)
              else if payload.[i] = '%' then
                if i + 2 < String.length payload then
                  match
                    int_of_string_opt
                      ("0x" ^ String.sub payload (i + 1) 2)
                  with
                  | Some value ->
                      Buffer.add_char buf (Char.chr value);
                      go (i + 3)
                  | None -> Error ()
                else Error ()
              else begin
                Buffer.add_char buf payload.[i];
                go (i + 1)
              end
            in
            match go 0 with
            | Ok bytes -> Ok (bytes, None)
            | Error () -> Error ("Invalid attachment data URL: " ^ label)
        in
        (match decoded with
        | Error _ as error -> error
        | Ok (bytes, base64) ->
            finish ~bytes ~base64
              ~source:
                (Option.value (Json.find "source" item)
                   ~default:
                     (Json.Object [ ("type", Json.String "inline") ]))
              ~resolved_name:None ~declared ~start:None ~end_:None
              ~detected_mime:None)
  else
    let media_ref =
      String.length uri = 70
      && starts "media:"
      &&
      let rec hex i =
        i >= 70
        || ((uri.[i] >= '0' && uri.[i] <= '9')
            || (uri.[i] >= 'a' && uri.[i] <= 'f'))
           && hex (i + 1)
      in
      hex 6
    in
    if media_ref then Error ("Attachment is no longer stored: " ^ uri)
    else
      let scheme =
        match String.index_opt uri ':' with
        | Some i when i > 0 ->
            let candidate = String.sub uri 0 i in
            let valid =
              let rec go j =
                j >= String.length candidate
                || ((candidate.[j] >= 'a' && candidate.[j] <= 'z')
                    || (candidate.[j] >= 'A' && candidate.[j] <= 'Z')
                    || (candidate.[j] >= '0' && candidate.[j] <= '9')
                    || candidate.[j] = '+' || candidate.[j] = '-'
                    || candidate.[j] = '.')
                   && go (j + 1)
              in
              (candidate.[0] >= 'a' && candidate.[0] <= 'z')
              || (candidate.[0] >= 'A' && candidate.[0] <= 'Z')
              && go 1
            in
            if valid then Some (String.lowercase_ascii candidate)
            else None
        | _ -> None
      in
      match scheme with
      | None -> Error ("Invalid attachment URI: " ^ uri)
      | Some scheme when scheme <> "file" ->
          Error ("Unsupported attachment URI: " ^ uri)
      | Some _ ->
          let rest =
            String.sub uri 5 (String.length uri - 5)
          in
          let path_part, query =
            match String.index_opt rest '?' with
            | Some i ->
                ( String.sub rest 0 i,
                  String.sub rest (i + 1) (String.length rest - i - 1) )
            | None -> (rest, "")
          in
          let path_part =
            match String.index_opt path_part '#' with
            | Some i -> String.sub path_part 0 i
            | None -> path_part
          in
          (* WHATWG file URL: a non-local host is an invalid file
             URI; a relative path (file:file.txt, file:., file:,
             file:./) resolves against the root, with dot segments
             normalized away (dual-serve v2.5.1, par178). *)
          let normalize_path path =
            let segments =
              String.split_on_char '/' path
              |> List.fold_left
                   (fun acc segment ->
                     match segment with
                     | "" | "." -> acc
                     | ".." -> (
                         match acc with _ :: rest -> rest | [] -> [])
                     | segment -> segment :: acc)
                   []
              |> List.rev
            in
            "/" ^ String.concat "/" segments
          in
          let target =
            if
              String.length path_part >= 2
              && String.sub path_part 0 2 = "//"
            then
              let after = String.sub path_part 2 (String.length path_part - 2) in
              match String.index_opt after '/' with
              | Some i ->
                  let host = String.sub after 0 i in
                  if host = "" || host = "localhost" then
                    Ok
                      (normalize_path
                         (Lite_stub.Http.percent_decode
                            (String.sub after i (String.length after - i))))
                  else Error ("Invalid file URI: " ^ uri)
              | None ->
                  if after = "" || after = "localhost" then Ok "/"
                  else Error ("Invalid file URI: " ^ uri)
            else
              Ok
                (normalize_path
                   (Lite_stub.Http.percent_decode ("/" ^ path_part)))
          in
          (match target with
          | Error _ as error -> error
          | Ok target -> (
              let positive_int key =
                query |> String.split_on_char '&'
                |> List.find_map (fun pair ->
                       match String.split_on_char '=' pair with
                       | [ k; v ] when k = key -> (
                           match float_of_string_opt v with
                           | Some value
                             when value = Float.floor value && value > 0. ->
                               Some (int_of_float value)
                           | _ -> None)
                       | _ -> None)
              in
              let start = positive_int "start" in
              let end_ = positive_int "end" in
              match Unix.stat target with
              | exception _ -> Error ("Unable to read attachment: " ^ uri)
              | st -> (
                  match st.Unix.st_kind with
                  | Unix.S_DIR -> (
                      match Sys.readdir target with
                      | exception _ ->
                          Error ("Unable to read attachment: " ^ uri)
                      | entries ->
                          let entries =
                            Array.to_list entries
                            |> List.filter_map (fun entry ->
                                   match
                                     Unix.lstat
                                       (Filename.concat target entry)
                                   with
                                   | { Unix.st_kind = Unix.S_REG; _ } ->
                                       Some (false, entry)
                                   | { Unix.st_kind = Unix.S_DIR; _ } ->
                                       Some (true, entry)
                                   | _ -> None
                                   | exception _ -> None)
                            |> List.sort (fun (a_dir, a) (b_dir, b) ->
                                   if a_dir = b_dir then
                                     Fuzzy.locale_compare a b
                                   else if a_dir then -1
                                   else 1)
                          in
                          let bytes =
                            entries
                            |> List.map (fun (is_dir, entry) ->
                                   entry ^ if is_dir then "/" else "")
                            |> String.concat "\n"
                          in
                          finish ~bytes ~base64:None
                            ~source:
                              (Json.Object
                                 [
                                   ("type", Json.String "uri");
                                   ("uri", Json.String uri);
                                 ])
                            ~resolved_name:
                              (Some
                                 (if target = "/" then ""
                                  else Filename.basename target))
                            ~declared:None ~start:None ~end_:None
                            ~detected_mime:
                              (Some "application/x-directory"))
                  | Unix.S_REG ->
                      if st.Unix.st_size > max_attachment_bytes then
                        Error
                          (Printf.sprintf
                             "Attachment exceeds the %d byte limit: %s"
                             max_attachment_bytes uri)
                      else
                        (match
                           let ic = open_in_bin target in
                           Fun.protect
                             ~finally:(fun () -> close_in_noerr ic)
                             (fun () ->
                               really_input_string ic st.Unix.st_size)
                         with
                        | exception _ ->
                            Error ("Unable to read attachment: " ^ uri)
                        | bytes ->
                            finish ~bytes ~base64:None
                              ~source:
                                (Json.Object
                                   [
                                     ("type", Json.String "uri");
                                     ("uri", Json.String uri);
                                   ])
                              ~resolved_name:
                                (Some (Filename.basename target))
                              ~declared:None ~start ~end_
                              ~detected_mime:None)
                  | _ -> Error ("Attachment is not a file: " ^ uri))))

(* Ok None: no files field. Error message: AttachmentError wording. *)
let materialize_prompt_files payload =
  match Json.find "files" payload with
  | Some (Json.Array items) ->
      let rec go acc = function
        | [] -> Ok (Some (Json.Array (List.rev acc)))
        | item :: rest -> (
            match materialize_one_file item with
            | Ok file -> go (file :: acc) rest
            | Error _ as error -> error)
      in
      go [] items
  | _ -> Ok None

let admit_command_prompt ctx ~session_id ~text ~payload =
  match Session_store.get ctx.store session_id with
  | None -> Error ("execution", "Session not found: " ^ session_id)
  | Some session -> (
      match materialize_prompt_files payload with
      | Error message -> Error ("execution", message)
      | Ok materialized_files ->
      let delivery =
        Option.value (json_string_field payload "delivery") ~default:"steer"
      in
      let message =
        Message.User
          {
            base =
              {
                Message.id =
                  Option.value (json_string_field payload "id")
                    ~default:(Message.create_id ());
                metadata = None;
                time_created = Message.now_ms ();
                extra =
                  (match payload with
                   | Json.Object fields ->
                       fields
                       |> List.filter (fun (name, _) ->
                              not
                                (List.mem name
                                   [
                                     "id";
                                     "text";
                                     "files";
                                     "agents";
                                     "skills";
                                     "delivery";
                                     "tui_expand";
                                     "metadata";
                                   ]))
                       |> List.map (fun (name, value) ->
                              ( name,
                                Session_cmd.message_json_of_json value ))
                   | _ -> []);
              };
            text;
            files =
              (match materialized_files with
              | Some (Json.Array items) ->
                  Some (List.map Session_cmd.message_json_of_json items)
              | _ -> None);
            agents =
              (match Json.find "agents" payload with
              | Some (Json.Array items) ->
                  Some (List.map Session_cmd.message_json_of_json items)
              | _ -> None);
            skills =
              (match Json.find "skills" payload with
              | Some (Json.Array items) ->
                  Some (List.map Session_cmd.message_json_of_json items)
              | _ -> None);
          }
      in
      ignore
        (Session_deep.commit_revert ctx.deep ctx.store ~session_id);
      (* TUI expand mode: the composer admits the returned text
         itself (idle turn / steer row / queued dock), so
         execution must not admit a second copy. *)
      if Json.find "tui_expand" payload = Some (Json.Bool true) then
        Ok (Some text)
      else begin
        (* session.ts command: like prompt, admission is into the
           inbox with the requested delivery; execution boundaries
           promote it (steer before the next model call, queue
           after current work). *)
        ignore
          (Session_deep.admit ctx.deep ~session_id
             ~id:(Message.id message) ~kind:"user"
             ~payload:
              (Json.Object
                 ([ ("text", Json.String text) ]
                 @ (match materialized_files with
                   | Some value -> [ ("files", value) ]
                   | None -> [])
                 @ (match Json.find "agents" payload with
                   | Some value -> [ ("agents", value) ]
                   | None -> [])
                 @
                 match Json.find "skills" payload with
                 | Some value -> [ ("skills", value) ]
                 | None -> []))
             ~delivery ~admitted_after:(Session.count session));
        Ok (Some text)
      end)

let execute_server_command ctx ~directory ~mcp_registry ~session_id ~name
    ~text ~payload =
  let registry = server_command_registry ctx ~directory ~mcp_registry in
  match List.assoc_opt name registry with
  | None -> Error ("not_found", "Command not found: " ^ name)
  | Some Command_plugin ->
      (* Plugin transform commands carry no execute definition in the
         host registry snapshot; admission is the observable part. *)
      admit_command_prompt ctx ~session_id ~text ~payload
  | Some (Command_mcp_prompt prompt) -> (
      let args = Lite_stub.Mcp_wiring.parse_arguments text in
      let missing =
        List.filteri
          (fun index (argument : Lite_stub.Mcp.prompt_argument) ->
            argument.required = Some true
            && List.nth_opt args index = None)
          prompt.arguments
      in
      if missing <> [] then
        Error
          ( "execution",
            Printf.sprintf "/%s needs %s. Usage: /%s %s" name
              (String.concat ", "
                 (List.map
                    (fun (argument : Lite_stub.Mcp.prompt_argument) -> argument.name)
                    missing))
              name
              (String.concat " "
                 (List.map
                    (fun (argument : Lite_stub.Mcp.prompt_argument) ->
                      if argument.required = Some true then
                        "<" ^ argument.name ^ ">"
                      else "[" ^ argument.name ^ "]")
                    prompt.arguments)) )
      else
        let supplied =
          List.filter_map
            (fun (index, (argument : Lite_stub.Mcp.prompt_argument)) ->
              Option.map
                (fun value -> (argument.name, value))
                (List.nth_opt args index))
            (List.mapi (fun index argument -> (index, argument))
               prompt.arguments)
        in
        match
          Lite_stub.Mcp_wiring.prompt mcp_registry ~server:prompt.server
            ~name:prompt.name ~args:supplied
        with
        | Error error ->
            Error
              ( "execution",
                Printf.sprintf "MCP prompt %s:%s failed: %s" prompt.server
                  prompt.name error )
        | Ok None ->
            Error
              ( "execution",
                Printf.sprintf "MCP prompt not found: %s:%s" prompt.server
                  prompt.name )
        | Ok (Some result) ->
            let text =
              result.messages
              |> List.map (fun (message : Lite_stub.Mcp.prompt_message) ->
                     match Json.find "type" message.content with
                     | Some (Json.String "text") ->
                         Option.value
                           (json_string_field message.content "text")
                           ~default:""
                     | Some (Json.String "resource") -> (
                         match Json.find "resource" message.content with
                         | Some resource ->
                             Option.value
                               (json_string_field resource "text")
                               ~default:""
                         | None -> "")
                     | _ -> "")
              |> String.concat "\n" |> String.trim
            in
            admit_command_prompt ctx ~session_id ~text ~payload)
  | Some (Command_template { template; agent; model; subagent; description })
    -> (
      match Session_store.get ctx.store session_id with
      | None -> Error ("execution", "Session not found: " ^ session_id)
      | Some session -> (
          (* Template shell interpolation (dual-serve v2.5.1,
             par178): the selected shell runs the command with
             stdout and stderr merged, output verbatim (no trim),
             and a non-zero exit still substitutes its output. *)
          let run_shell command =
            try
              let shell =
                let selected = Platform.Shell.environment () in
                try Unix.realpath selected with _ -> selected
              in
              let argv =
                shell :: Platform.Shell.args shell command
                |> List.map Filename.quote |> String.concat " "
              in
              let channel =
                Unix.open_process_in
                  (Printf.sprintf "cd %s && exec %s 2>&1"
                     (Filename.quote directory) argv)
              in
              let buffer = Buffer.create 256 in
              (try
                 while true do
                   Buffer.add_channel buffer channel 4096
                 done
               with End_of_file -> ());
              ignore (Unix.close_process_in channel);
              Ok (Buffer.contents buffer)
            with error -> Error (Printexc.to_string error)
          in
          match
            Server_seed.evaluate_template ~run_shell template text
          with
          | Error message -> Error ("execution", message)
          | Ok evaluated -> (
              match agent with
              | Some agent_id
                when Agent.resolve ctx.agents (Some agent_id) = None ->
                  Error ("execution", "Agent not found: " ^ agent_id)
              | _ ->
              let agent_mode_subagent =
                match agent with
                | Some agent_id -> (
                    match Agent.resolve ctx.agents (Some agent_id) with
                    | Some info -> info.Agent.mode = Agent.Subagent
                    | None -> false)
                | None -> false
              in
              if Option.value subagent ~default:agent_mode_subagent then begin
                let child_agent =
                  Option.value agent
                    ~default:
                      (Option.value session.agent
                         ~default:(default_agent_id ctx))
                in
                let child =
                  Session_store.create ctx.store ~parentID:session_id
                    ~agent:child_agent
                    ?model:
                      (match model with
                      | Some _ as model -> model
                      | None -> session.model)
                    ?title:description ()
                in
                match child with
                | Error (Session_store.Not_found id) ->
                    Error ("execution", "Session not found: " ^ id)
                | Ok child -> (
                    match
                      admit_command_prompt ctx ~session_id:child.id
                        ~text:
                          ("You are a subagent spawned by another \
                            session.\n"
                          ^ evaluated)
                        ~payload:
                          (Json.Object [ ("resume", Json.Bool false) ])
                    with
                    | Ok _ -> Ok None
                    | Error _ as error -> error)
              end
              else begin
                (match agent with
                | Some agent_id -> session.agent <- Some agent_id
                | None -> ());
                (match model with
                | Some model -> session.model <- Some model
                | None -> ());
                admit_command_prompt ctx ~session_id ~text:evaluated
                  ~payload
              end)))

let () =
  acp_command_hook :=
    Some
      (fun ctx ~directory ~session_id ~name ~text ->
        match
          execute_server_command ctx ~directory
            ~mcp_registry:
              (match !namespace_mcp_registry with
               | Some registry -> registry
               | None ->
                   Lite_stub.Mcp_wiring.of_config
                     ~directory ~version
                     ~managed:
                       (Managed_policy.statements_of_entries
                          ctx.config_entries)
                     ~apps:(flag_enabled ctx "mcp_apps") ~form_state:ctx.deep
                     ?kv_db:(Option.map Store_wiring.db ctx.wired)
                     ?workspace_id:None
                     ~credentials:ctx.credentials
                     ?identity_service:(identity_service_of ctx)
                     ~identities:[]
                     ctx.config)
            ~session_id ~name ~text
            ~payload:(Json.Object [ ("delivery", Json.String "steer") ])
        with
        | Ok _ -> Ok true
        | Error ("not_found", _) -> (
            (* builtin goal plugin command, as in serve *)
            ignore (goal_of ctx);
            match
              Goal_wire.execute_server_command ~session_id ~name ~text
                ~payload:
                  (Json.Object [ ("delivery", Json.String "steer") ])
            with
            | Some result -> result
            | None -> Error ("Command not found: " ^ name))
        | Error (_, message) -> Error message);
  tui_server_command_hook :=
    Some
      (fun ctx ~directory ~mcp_registry ~session_id ~name ~args ->
        match
          execute_server_command ctx ~directory ~mcp_registry
            ~session_id ~name ~text:args
            ~payload:
              (Json.Object
                 [
                   ("delivery", Json.String "steer");
                   ("tui_expand", Json.Bool true);
                 ])
        with
        | Ok expanded -> Some (Ok expanded)
        | Error ("not_found", _) -> None
        | Error (_, message) -> Some (Error message))

(* Automation watch re-authorization + MCP follow source +
   authorizing-agent lookup (automation.ts checkWatch /
   AutomationEvent.follow), fed from this context's store, agent
   registry and MCP registry. *)
let serve_command args =
  if has_help args then begin
    print_string serve_help;
    0
  end
  else if has_version args then print_version ()
  else begin
    prerr_endline (Lite_stub.unavailable "the server (serve)");
    1
  end

let mcp_lite_command help args =
  if has_help args then begin
    print_string help;
    0
  end
  else if has_version args then print_version ()
  else begin
    prerr_endline (Lite_stub.unavailable "MCP servers");
    1
  end

let mcp_list_command args = mcp_lite_command mcp_list_help args
let mcp_add_command args = mcp_lite_command mcp_add_help args
let mcp_auth_command args = mcp_lite_command mcp_auth_help args
let mcp_logout_command args = mcp_lite_command mcp_logout_help args

let mcp_command args =
  parent_dispatch ~help:mcp_help ~command:"opencode mcp"
    ~subs:
      [
        ("list", mcp_list_help, mcp_list_command);
        ("add", mcp_add_help, mcp_add_command);
        ("auth", mcp_auth_help, mcp_auth_command);
        ("logout", mcp_logout_help, mcp_logout_command);
      ]
    args

(* --- plugin --- *)

(* cli/src/config/config.ts Config.get, plugins field only:
   OPENCODE_CLI_CONFIG_CONTENT is parsed as a record and deep-merged
   over cli.json (mergeRecords), so its plugins array replaces the
   file's array wholesale (arrays are not records; an empty array
   clears the file list, a missing key keeps it). Content that
   fails the whole Info decode (any field, not just plugins) is
   ignored entirely, keeping the file list. An invalid cli.json
   fails the load and get() returns the service's last-good
   value (config.ts `last`, starting as merge(content)): within
   one process a file edited into invalidity keeps the plugins
   from the last successful load instead of dropping to the env
   content alone; a missing file loads as merge(content) and
   replaces last-good. No {env:} substitution happens on this
   path, unlike server config. *)
let plugin_lite_command help args =
  if has_help args then begin
    print_string help;
    0
  end
  else if has_version args then print_version ()
  else begin
    prerr_endline (Lite_stub.unavailable "plugins");
    1
  end

let plugin_list_command args = plugin_lite_command plugin_list_help args
let plugin_add_command args = plugin_lite_command plugin_add_help args
let plugin_check_command args = plugin_lite_command plugin_check_help args
let plugin_update_command args = plugin_lite_command plugin_update_help args
let plugin_remove_command args = plugin_lite_command plugin_remove_help args

let plugin_command args =
  parent_dispatch ~help:plugin_help ~command:"opencode plugin"
    ~subs:
      [
        ("list", plugin_list_help, plugin_list_command);
        ("add", plugin_add_help, plugin_add_command);
        ("check", plugin_check_help, plugin_check_command);
        ("update", plugin_update_help, plugin_update_command);
        ("remove", plugin_remove_help, plugin_remove_command);
      ]
    args

(* --- debug --- *)

let debug_paths_command args =
  if has_help args then begin
    print_string debug_paths_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode debug paths" ~value_flags:[]
        ~bool_flags:[] args
    with
    | Error message -> error_exit debug_paths_help message
    | Ok parsed ->
        let paths = Platform.Paths.current () in
        (match parsed.positionals with
         | [] ->
             List.iter
               (fun (key, value) -> Printf.printf "%-10s %s\n" key value)
               (Platform.Paths.entries paths);
             0
         | name :: extras -> (
             match Platform.Paths.get paths name with
             | Some value ->
                 if extras <> [] then
                   error_exit debug_paths_help
                     (unexpected_positionals extras)
                 else begin
                   print_endline value;
                   0
                 end
             | None ->
                 error_exit debug_paths_help
                   (Printf.sprintf
                      "Invalid value for argument <name>: \"%s\". Expected: \"db\" | \"home\" | \"data\" | \"config\" | \"cache\" | \"state\" | \"tmp\" | \"bin\" | \"log\" | \"repos\""
                      name)))

let debug_agents_command args =
  if has_help args then begin
    print_string debug_agents_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode debug agents" ~value_flags:[]
        ~bool_flags:[] args
    with
    | Error message -> error_exit debug_agents_help message
    | Ok parsed ->
        require_positionals ~help:debug_agents_help ~max:0 parsed;
        let ctx = load_context () in
        let registry = ctx.agents in
        print_endline
          (Stats_debug.debug_agents_output
             (Agent.list registry
              |> List.sort (fun (a : Agent.info) (b : Agent.info) ->
                     String.compare a.id b.id)
              |> List.map server_agent_json));
        close_context ctx;
        0

let config_entry_json = function
  | Config_load.Document { path; info } ->
      Json.Object
        ([ ("type", Json.String "document") ]
        @ (match path with
           | Some path -> [ ("path", Json.String path) ]
           | None -> [])
        @ [ ("info", Config.info_to_json info) ])
  | Config_load.Directory path ->
      Json.Object
        [ ("type", Json.String "directory"); ("path", Json.String path) ]
  | Config_load.Integration { info; _ } ->
      Json.Object
        [ ("type", Json.String "document");
          ("info", Config.info_to_json info) ]
  | Config_load.Wellknown { info; _ } ->
      Json.Object
        [ ("type", Json.String "document");
          ("info", Config.info_to_json info) ]

let debug_config_command args =
  if has_help args then begin
    print_string debug_config_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode debug config" ~value_flags:[]
        ~bool_flags:[] args
    with
    | Error message -> error_exit debug_config_help message
    | Ok parsed ->
        require_positionals ~help:debug_config_help ~max:0 parsed;
        let ctx = load_context () in
        print_endline
          (Stats_debug.debug_config_output
             (Json.Array (List.map config_entry_json ctx.config_entries)));
        close_context ctx;
        0

let debug_heap_dump_command args =
  if has_help args then begin
    print_string debug_heap_dump_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~server_flags:false ~command:"opencode debug heap-dump"
        ~value_flags:
          [ ("--directory", "--directory"); ("--server", "--server") ]
        ~bool_flags:[] args
    with
    | Error message -> error_exit debug_heap_dump_help message
    | Ok parsed -> (
        require_positionals ~help:debug_heap_dump_help ~max:0 parsed;
        match
          (match value_of parsed "--server" with
           | Some url -> Some { Service.url; password = None }
           | None -> Service.discover ())
        with
        | None ->
            prerr_endline Stats_debug.heap_dump_no_server_error;
            1
        | Some endpoint ->
            let directory =
              Stats_debug.heap_dump_directory ~cwd:(Sys.getcwd ())
                (value_of parsed "--directory")
            in
            let base =
              let url = endpoint.Service.url in
              if String.length url > 0 && url.[String.length url - 1] = '/'
              then String.sub url 0 (String.length url - 1)
              else url
            in
            let url =
              base ^ "/api/debug/heap-dump"
              ^ (match directory with
                 | Some dir ->
                     "?directory=" ^ Credential_chain.url_encode dir
                 | None -> "")
            in
            (match
               Credential_chain.http ~meth:"POST"
                 ~headers:(Service.auth_headers endpoint) url
             with
             | Ok (404, _) ->
                 prerr_endline
                   (Stats_debug.heap_dump_unsupported_error endpoint.url);
                 1
             | Ok (status, body) when status >= 200 && status < 300 -> (
                 match Json.parse body with
                 | Ok json -> (
                     match Json.find "path" json with
                     | Some (Json.String path) ->
                         if
                           Stats_debug.heap_dump_directory_ignored ~directory
                             ~snapshot_path:path
                         then
                           prerr_endline
                             Stats_debug.heap_dump_ignored_directory_warning;
                         print_endline path;
                         0
                     | _ ->
                         prerr_endline body;
                         1)
                 | Error _ ->
                     prerr_endline body;
                     1)
             | Ok (_, body) ->
                 let message =
                   match Json.parse body with
                   | Ok json -> (
                       match Json.find "message" json with
                       | Some (Json.String message) -> message
                       | _ -> body)
                   | Error _ -> body
                 in
                 prerr_endline message;
                 1
             | Error message ->
                 prerr_endline message;
                 1))

let debug_command args =
  parent_dispatch ~help:debug_help ~command:"opencode debug"
    ~subs:
      [
        ("paths", debug_paths_help, debug_paths_command);
        ("agents", debug_agents_help, debug_agents_command);
        ("config", debug_config_help, debug_config_command);
        ("heap-dump", debug_heap_dump_help, debug_heap_dump_command);
      ]
    args

(* --- upgrade / uninstall / api / reload / pair ---
   Real execution aligned with packages/cli/src/commands/handlers/
   {upgrade,uninstall,api,reload,pair}.ts and services/updater.ts,
   server-connection.ts, service-urls.ts. Clack intro/log/outro
   rendering matches the original binary's non-TTY output. *)

let clack_intro title = Printf.printf "┌  %s\n│\n%!" title
(* The trailing rail is deferred so a following spinner can put
   its hide-cursor escape before the rail, like clack does. *)
let clack_pending_rail = ref false
let clack_flush_rail () =
  if !clack_pending_rail then begin
    clack_pending_rail := false;
    Printf.printf "│\n%!"
  end
let clack_log symbol message =
  clack_flush_rail ();
  List.iter
    (fun line -> Printf.printf "%s  %s\n" symbol line)
    (String.split_on_char '\n' message);
  clack_pending_rail := true
let clack_info message = clack_log "●" message
let clack_warn message = clack_log "▲" message
let clack_error message = clack_log "■" message
let clack_message message =
  clack_flush_rail ();
  List.iter
    (fun line -> Printf.printf "│  %s\n" line)
    (String.split_on_char '\n' message);
  clack_pending_rail := true
let clack_outro message =
  clack_flush_rail ();
  Printf.printf "└  %s\n\n%!" message
let clack_fail message =
  clack_error message;
  clack_outro "Failed";
  1

(* Clack spinner (uninstall): start hides the cursor and prints
   the rail; stop prints the final diamond line and restores
   the cursor. Non-TTY output keeps both escape sequences
   (verified against the original binary). *)
let clack_spinner_start () =
  clack_pending_rail := false;
  Printf.printf "\027[?25l│\n%!"
let clack_spinner_stop message =
  Printf.printf "◇  %s\n\027[?25h│\n%!" message

let parse_command ~help ~command ?(server_flags = true) ~value_flags
    ~bool_flags args =
  if has_help args then begin
    print_string help;
    Error 0
  end
  else if has_version args then Error (print_version ())
  else
    match parse_spec ~server_flags ~command ~value_flags ~bool_flags args with
    | Error message -> Error (error_exit help message)
    | Ok parsed -> Ok parsed

(* Run a command capturing stdout/stderr; [None] on spawn failure. *)
let run_capture ?(timeout_s = 300) argv =
  match argv with
  | [] -> None
  | prog :: _ -> (
      try
        let out_r, out_w = Unix.pipe ~cloexec:true () in
        let err_r, err_w = Unix.pipe ~cloexec:true () in
        let pid =
          Platform.Process.create_process prog (Array.of_list argv) Unix.stdin out_w err_w
        in
        Unix.close out_w;
        Unix.close err_w;
        Platform.Process.set_nonblock out_r;
        Platform.Process.set_nonblock err_r;
        let out_buf = Buffer.create 4096 in
        let err_buf = Buffer.create 4096 in
        let chunk = Bytes.create 4096 in
        let deadline = Unix.gettimeofday () +. float_of_int timeout_s in
        let rec drain fds =
          match fds with
          | [] -> ()
          | _ ->
              let remaining = deadline -. Unix.gettimeofday () in
              if remaining <= 0.0 then begin
                (try Platform.Process.kill pid Platform.Process.Kill with _ -> ());
                List.iter Unix.close fds
              end
              else
                let readable, _, _ = Platform.Process.select fds [] [] (min remaining 1.0) in
                let next =
                  List.filter
                    (fun fd ->
                      if not (List.mem fd readable) then true
                      else
                        match Unix.read fd chunk 0 (Bytes.length chunk) with
                        | 0 ->
                            Unix.close fd;
                            false
                        | n ->
                            Buffer.add_subbytes
                              (if fd = out_r then out_buf else err_buf)
                              chunk 0 n;
                            true
                        | exception Unix.Unix_error (Unix.EAGAIN, _, _) -> true)
                    fds
                in
                drain next
        in
        drain [ out_r; err_r ];
        let _, status = Unix.waitpid [] pid in
        let code =
          match status with
          | Unix.WEXITED code -> code
          | Unix.WSIGNALED signal -> 128 + signal
          | Unix.WSTOPPED signal -> 128 + signal
        in
        Some (code, Buffer.contents out_buf, Buffer.contents err_buf)
      with Unix.Unix_error _ -> None)

let realpath path =
  try Unix.realpath path with Unix.Unix_error _ -> path

let file_exists path = try Sys.file_exists path with Sys_error _ -> false

let read_file_opt path =
  try
    let ic = open_in_bin path in
    let buf = Buffer.create 1024 in
    (try
       while true do
         Buffer.add_channel buf ic 4096
       done
     with End_of_file -> ());
    close_in ic;
    Some (Buffer.contents buf)
  with Sys_error _ -> None

let contains_sub haystack needle =
  let n = String.length needle and m = String.length haystack in
  let rec go i =
    i + n <= m && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

(* updater.ts install detection: executable identity, installed
   package manifest, formula/winget paths, Volta/mise ownership. *)
type install_info = {
  executable : string;
  installed_package : string option;
  installed_formula : string option;
  installed_winget : bool;
  owner : (string * string) option; (* name, command prefix *)
  npm : string;
  npm_prefix_args : string list;
}

let install_info (paths : Platform.Paths.t) =
  let executable = realpath Sys.executable_name in
  let package_dir = Filename.dirname (Filename.dirname executable) in
  let installed_package =
    match read_file_opt (Filename.concat package_dir "package.json") with
    | Some text -> (
        match Json.parse text with
        | Ok json -> (
            match Json.find "name" json with
            | Some (Json.String name)
              when List.mem name
                     [ "@opencode/cli"; "@opencode-ai/cli";
                       "@opencode/cli-node"; "@opencode-ai/cli-node" ] -> (
                match Json.find "bin" json with
                | Some (Json.Object fields) ->
                    if
                      List.exists
                        (function
                          | _, Json.String bin ->
                              realpath (Filename.concat package_dir bin)
                              = executable
                          | _ -> false)
                        fields
                    then Some name
                    else None
                | _ -> None)
            | _ -> None)
        | Error _ -> None)
    | None -> None
  in
  let installed_formula =
    List.find_opt
      (fun name -> contains_sub executable ("/Cellar/" ^ name ^ "/"))
      [ "opencode"; "opencode-beta"; "opencode-v2" ]
  in
  let lower = String.lowercase_ascii executable in
  let installed_winget =
    contains_sub lower "/winget/packages/anomaly.opencode_"
  in
  let owner =
    match installed_package with
    | None -> None
    | Some _ ->
        if contains_sub executable "/tools/image/packages/" then
          Some ("Volta", "volta install ")
        else if contains_sub executable "/installs/npm-" then
          Some ("mise", "mise use -g npm:")
        else None
  in
  let npm_prefix =
    match installed_package with
    | Some package when owner = None ->
        let suffix = "/lib/node_modules/" ^ package in
        if
          String.length package_dir > String.length suffix
          && String.sub package_dir
               (String.length package_dir - String.length suffix)
               (String.length suffix)
             = suffix
        then
          Some
            (String.sub package_dir 0
               (String.length package_dir - String.length suffix))
        else None
    | _ -> None
  in
  let npm =
    match npm_prefix with
    | Some prefix ->
        let candidate = Filename.concat (Filename.concat prefix "bin") "npm" in
        if file_exists candidate then candidate else "npm"
    | None -> "npm"
  in
  ignore paths;
  {
    executable;
    installed_package;
    installed_formula;
    installed_winget;
    owner;
    npm;
    npm_prefix_args =
      (match npm_prefix with Some prefix -> [ "--prefix"; prefix ] | None -> []);
  }

let detect_method paths info =
  let curl_path =
    Filename.concat
      (Filename.concat (Filename.concat paths.Platform.Paths.home ".opencode") "bin")
      "opencode"
  in
  if info.executable = realpath curl_path then Some Stats_debug.Curl
  else if info.installed_formula <> None then Some Stats_debug.Brew
  else if info.installed_winget then Some Stats_debug.Winget
  else
    match info.installed_package with
    | None -> None
    | Some _ when info.owner <> None -> None
    | Some package ->
        let checks =
          [
            ( Stats_debug.Npm,
              [ info.npm; "list"; "-g"; "--depth=0" ] @ info.npm_prefix_args
              @ [ package ] );
            (Stats_debug.Pnpm, [ "pnpm"; "list"; "-g"; "--depth=0"; package ]);
            (Stats_debug.Bun, [ "bun"; "pm"; "ls"; "-g" ]);
            (Stats_debug.Yarn, [ "yarn"; "global"; "list" ]);
            (Stats_debug.Vp, [ "vp"; "list"; "-g"; "--json"; package ]);
          ]
        in
        let parts =
          String.split_on_char '/' (String.lowercase_ascii info.executable)
          |> List.map (fun part ->
                 if String.length part > 0 && part.[0] = '.' then
                   String.sub part 1 (String.length part - 1)
                 else part)
        in
        let checks =
          List.stable_sort
            (fun (a, _) (b, _) ->
              compare
                (List.mem (Stats_debug.method_name b) parts)
                (List.mem (Stats_debug.method_name a) parts))
            checks
        in
        List.find_map
          (fun (method_, command) ->
            match run_capture ~timeout_s:30 command with
            | Some (_, stdout, _) ->
                let found =
                  if method_ = Stats_debug.Vp then
                    match Json.parse stdout with
                    | Ok (Json.Array items) ->
                        List.exists
                          (fun item ->
                            Json.find "name" item = Some (Json.String package))
                          items
                    | _ -> false
                  else contains_sub stdout package
                in
                if found then Some method_ else None
            | None -> None)
          checks

(* HTTP via Http_engine (sqrequest, curl fallback): status, body.
   Headers never carry secrets in argv beyond the service password
   the original also sends as a header; body goes through stdin. *)
let http_request ~method_ ~url ~headers ~body =
  let curl_argv _config =
    let header_args =
      List.concat_map (fun (name, value) -> [ "-H"; name ^ ": " ^ value ]) headers
    in
    let header_args =
      match body with
      | Some body ->
          header_args
          @ [ "-H"; "content-length: " ^ string_of_int (String.length body);
              "-H"; "expect:" ]
      | None -> header_args @ bodyless_length_args method_
    in
    [ "curl"; "-sS"; "-i"; "--max-time"; "30"; "-X"; method_ ] @ header_args
    @ (match body with Some _ -> [ "--data-binary"; "@-" ] | None -> [])
    @ [ url ]
  in
  try
    match
      Http_engine.request ~method_ ~url ~headers ~body ~redirects:0
        ~curl_argv
        ~deadline:(Unix.gettimeofday () +. 30.0)
        ()
    with
    | Error _ -> None
    | Ok collected ->
        let raw = collected.raw in
        let status = collected.status in
    match status with
    | Unix.WEXITED 0 -> (
        (* Skip intermediate header blocks (proxy CONNECT, 1xx). *)
        let rec parse raw =
          match String.index_opt raw '\n' with
          | None -> None
          | Some line_end -> (
              let line = String.trim (String.sub raw 0 line_end) in
              match String.split_on_char ' ' line with
              | _version :: code :: rest -> (
                  match int_of_string_opt code with
                  | Some status -> (
                      let header_end =
                        let rec find i =
                          if i + 4 <= String.length raw
                             && String.sub raw i 4 = "\r\n\r\n" then Some (i + 4)
                          else if i + 2 <= String.length raw
                                  && String.sub raw i 2 = "\n\n" then
                            Some (i + 2)
                          else if i < String.length raw then find (i + 1)
                          else None
                        in
                        find 0
                      in
                      match header_end with
                      | Some start ->
                          let body =
                            String.sub raw start (String.length raw - start)
                          in
                          if
                            (status >= 100 && status < 200)
                            || contains_sub line "Connection established"
                          then parse body
                          else
                            Some
                              ( status,
                                String.concat " " rest,
                                body )
                      | None -> Some (status, String.concat " " rest, ""))
                  | None -> None)
              | _ -> None)
        in
        parse raw)
    | _ -> None
  with Unix.Unix_error _ -> None

let endpoint_headers (endpoint : Service.endpoint) =
  Service.auth_headers endpoint

let resolve_endpoint parsed =
  let paths = Platform.Paths.current () in
  match
    Service.resolve_connection ?server:(value_of parsed "--server")
      ~standalone:(has_bool parsed "--standalone") ~mismatch:`Ignore
      ~version
      ~standalone_command:[ self_executable (); "serve" ]
      ~command:[ self_executable (); "serve"; "--service" ]
      paths ()
  with
  | Ok connection -> Ok (Service.connection_endpoint connection)
  | Error message -> Error message

let release_info method_ info =
  let brew_core =
    method_ = Stats_debug.Brew && info.installed_formula = Some "opencode"
  in
  let url =
    Stats_debug.release_url ~channel:app_channel ~artifact:"cli"
      ~method_:(Some method_) ~current:version ~brew_core
  in
  match http_request ~method_:"GET" ~url ~headers:[] ~body:None with
  | None ->
      Error
        {
          Stats_debug.title = "Could not check for OpenCode updates";
          detail = "The update service could not be reached.";
          command = None;
          retry = "Check your network, then run opencode upgrade again.";
        }
  | Some (status, _, _) when status < 200 || status >= 300 ->
      Error
        {
          Stats_debug.title = "Could not check for OpenCode updates";
          detail =
            Printf.sprintf "The update service returned HTTP %d." status;
          command = None;
          retry = "Try again in a few minutes.";
        }
  | Some (_, _, body) -> (
      match Json.parse body with
      | Ok json ->
          let version_field =
            if brew_core then
              match Json.find "versions" json with
              | Some versions -> Json.find "stable" versions
              | None -> None
            else Json.find "version" json
          in
          let package_field =
            if brew_core then Some (Json.String "opencode")
            else
              match Json.find "metadata" json with
              | Some metadata -> Json.find "package" metadata
              | None -> None
          in
          (match (version_field, package_field) with
           | Some (Json.String version), Some (Json.String package) ->
               Ok (package, version)
           | _ ->
               Error
                 {
                   Stats_debug.title =
                     "Could not read the OpenCode update information";
                   detail =
                     "The update service returned incomplete release information.";
                   command = None;
                   retry = "Try again in a few minutes.";
                 })
      | Error _ ->
          Error
            {
              Stats_debug.title =
                "Could not read the OpenCode update information";
              detail = "The update service returned invalid release information.";
              command = None;
              retry = "Try again in a few minutes.";
            })

(* services/updater.ts apply(version): detect the installation
   method, upgrade to the target version with it, and fail with
   the dialog wording when no method can be detected. Installed
   into Tui_wiring for the update dialog's Install action. *)
let update_apply version =
  let paths = Platform.Paths.current () in
  let info = install_info paths in
  let target_version = Stats_debug.normalize_version version in
  match detect_method paths info with
  | None -> (
      match info.owner with
      | Some (owner_name, owner_command) -> (
          match release_info Stats_debug.Npm info with
          | Error error ->
              Error (Stats_debug.format_upgrade_error ~width:80 error)
          | Ok (package, _) ->
              Error
                (Stats_debug.managed_message
                   (Stats_debug.managed_error ~owner_name ~owner_command
                      ~target:(package ^ "@" ^ target_version))))
      | None ->
          Error Stats_debug.could_not_detect_method_check_message)
  | Some method_ -> (
      let package =
        match method_ with
        | Stats_debug.Winget -> Ok Stats_debug.winget_package
        | Stats_debug.Brew when info.installed_formula = Some "opencode" ->
            Ok "opencode"
        | _ -> (
            match release_info method_ info with
            | Ok (package, _) -> Ok package
            | Error error -> Error error)
      in
      match package with
      | Error error ->
          Error (Stats_debug.format_upgrade_error ~width:80 error)
      | Ok package -> (
          match
            Stats_debug.upgrade_migration_error ~method_ ~package
              ~version:target_version
              ~installed_package:info.installed_package
          with
          | Some message -> Error message
          | None ->
              let cache_dir =
                Filename.concat paths.Platform.Paths.cache
                  ("update-" ^ string_of_int (Unix.getpid ()))
              in
              (try Unix.mkdir cache_dir 0o755 with _ -> ());
              let installer = Filename.concat cache_dir "install" in
              let commands =
                Stats_debug.upgrade_commands ~method_
                  ~version:target_version ~package
                  ~installed_package:info.installed_package
                  ~artifact:"cli" ~npm:info.npm
                  ~npm_prefix_args:info.npm_prefix_args ~bash:"bash"
                  ~installer ~cache_dir
              in
              let rec run = function
                | [] -> Ok ()
                | (command : Stats_debug.upgrade_command) :: rest -> (
                    match run_capture ~timeout_s:300 command.command with
                    | Some (0, _, _) -> run rest
                    | Some (code, stdout, stderr) ->
                        Error
                          (Stats_debug.result_detail ~code ~stdout
                             ~stderr)
                    | None ->
                        Error
                          ("Failed to update with "
                          ^ Stats_debug.method_name method_))
              in
              run commands))

let () = Tui_wiring.update_apply_hook := Some update_apply

let upgrade_command args =
  match
    parse_command ~help:upgrade_help ~command:"opencode upgrade"
      ~server_flags:false
      ~value_flags:[ ("--method", "--method"); ("-m", "--method") ]
      ~bool_flags:[] args
  with
  | Error code -> code
  | Ok parsed -> (
      match value_of parsed "--method" with
      | Some value when Stats_debug.method_of_string value = None ->
          error_exit upgrade_help
            (Printf.sprintf
               "Invalid value for flag --method: %S. Expected: \"curl\" | \"npm\" | \"pnpm\" | \"bun\" | \"yarn\" | \"vp\" | \"brew\" | \"winget\""
               value)
      | _ ->
          require_positionals ~help:upgrade_help ~max:1 parsed;
          clack_intro "Upgrade";
          let paths = Platform.Paths.current () in
          let info = install_info paths in
          let requested =
            Option.bind (value_of parsed "--method")
              Stats_debug.method_of_string
          in
          let target = List.nth_opt parsed.positionals 0 in
          match
            match requested with
            | Some _ -> requested
            | None -> detect_method paths info
          with
          | None -> (
              match info.owner with
              | Some (owner_name, owner_command) -> (
                  match release_info Stats_debug.Npm info with
                  | Error error ->
                      clack_fail
                        (Stats_debug.format_upgrade_error ~width:80 error)
                  | Ok (package, latest) ->
                      let version =
                        match target with
                        | Some target -> Stats_debug.normalize_version target
                        | None -> latest
                      in
                      let error =
                        Stats_debug.managed_error ~owner_name ~owner_command
                          ~target:(package ^ "@" ^ version)
                      in
                      clack_fail
                        (Stats_debug.format_upgrade_error ~width:80 error))
              | None ->
                  clack_fail Stats_debug.could_not_detect_method_error)
          | Some method_ ->
              clack_info
                ("Using method: " ^ Stats_debug.method_name method_);
              let latest =
                match target with
                | Some target -> Ok target
                | None -> (
                    match release_info method_ info with
                    | Ok (_, latest) -> Ok latest
                    | Error error -> Error error)
              in
              (match latest with
               | Error error ->
                   clack_fail
                     (Stats_debug.format_upgrade_error ~width:80 error)
               | Ok target ->
                   let target_version = Stats_debug.normalize_version target in
                   if target_version = version then begin
                     clack_warn
                       (Printf.sprintf
                          "OpenCode upgrade skipped: %s is already installed"
                          target_version);
                     clack_outro "Done";
                     0
                   end
                   else if
                     Stats_debug.parse_release_version target = None
                   then clack_fail ("Invalid version: " ^ target)
                   else begin
                     clack_info
                       (Printf.sprintf "From %s → %s" version target_version);
                     let package =
                       match method_ with
                       | Stats_debug.Winget -> Ok Stats_debug.winget_package
                       | Stats_debug.Brew
                         when info.installed_formula = Some "opencode" ->
                           Ok "opencode"
                       | _ -> (
                           match release_info method_ info with
                           | Ok (package, _) -> Ok package
                           | Error error -> Error error)
                     in
                     match package with
                     | Error error ->
                         clack_log "◇" "Upgrade failed";
                         clack_fail
                           (Stats_debug.format_upgrade_error ~width:80 error)
                     | Ok package -> (
                         match
                           Stats_debug.upgrade_migration_error ~method_
                             ~package ~version:target_version
                             ~installed_package:info.installed_package
                         with
                         | Some message -> clack_fail message
                         | None ->
                             let cache_dir =
                               Filename.concat paths.Platform.Paths.cache
                                 ("update-" ^ string_of_int (Unix.getpid ()))
                             in
                             (try Unix.mkdir cache_dir 0o755 with _ -> ());
                             let installer =
                               Filename.concat cache_dir "install"
                             in
                             let commands =
                               Stats_debug.upgrade_commands ~method_
                                 ~version:target_version ~package
                                 ~installed_package:info.installed_package
                                 ~artifact:"cli" ~npm:info.npm
                                 ~npm_prefix_args:info.npm_prefix_args
                                 ~bash:"bash" ~installer ~cache_dir
                             in
                             clack_log "◇" "Upgrading...";
                             let rec run = function
                               | [] -> Ok ()
                               | (command : Stats_debug.upgrade_command)
                                 :: rest -> (
                                   match
                                     run_capture ~timeout_s:300
                                       command.command
                                   with
                                   | Some (0, _, _) -> run rest
                                   | Some (code, stdout, stderr) ->
                                       Error
                                         {
                                           Stats_debug.title =
                                             Option.value command.title
                                               ~default:
                                                 (Stats_debug.install_name
                                                    method_
                                                 ^ " could not install OpenCode");
                                           detail =
                                             Stats_debug.result_detail ~code
                                               ~stdout ~stderr;
                                           command =
                                             Some
                                               (String.concat " "
                                                  command.display_command);
                                           retry =
                                             Option.value command.retry
                                               ~default:
                                                 "Fix the issue above, then run opencode upgrade again.";
                                         }
                                   | None ->
                                       Error
                                         {
                                           Stats_debug.title =
                                             Option.value command.title
                                               ~default:
                                                 (Stats_debug.install_name
                                                    method_
                                                 ^ " could not install OpenCode");
                                           detail =
                                             "Failed to update with "
                                             ^ Stats_debug.method_name method_;
                                           command =
                                             Some
                                               (String.concat " "
                                                  command.display_command);
                                           retry =
                                             Option.value command.retry
                                               ~default:
                                                 "Fix the issue above, then run opencode upgrade again.";
                                         })
                             in
                             (match run commands with
                              | Ok () ->
                                  clack_log "◇" "Upgrade complete";
                                  clack_outro "Done";
                                  0
                              | Error error ->
                                  clack_log "◇" "Upgrade failed";
                                  clack_fail
                                    (Stats_debug.format_upgrade_error
                                       ~width:80 error)))
                   end))

let remove_tree path =
  let rec go path =
    match Unix.lstat path with
    | { Unix.st_kind = Unix.S_DIR; _ } ->
        Array.iter
          (fun name -> go (Filename.concat path name))
          (Sys.readdir path);
        Unix.rmdir path
    | _ -> Unix.unlink path
    | exception Unix.Unix_error (Unix.ENOENT, _, _) -> ()
  in
  go path

let uninstall_command args =
  match
    parse_command ~help:uninstall_help ~command:"opencode uninstall"
      ~server_flags:false ~value_flags:[]
      ~bool_flags:[ "--dry-run"; "--force"; "-f" ] args
  with
  | Error code -> code
  | Ok parsed ->
      require_positionals ~help:uninstall_help ~max:0 parsed;
      clack_intro "Uninstall OpenCode";
      let paths = Platform.Paths.current () in
      let info = install_info paths in
      let method_ = detect_method paths info in
      let removal =
        Option.bind method_ (fun method_ ->
            Stats_debug.removal_command ~npm:info.npm
              ~npm_prefix_args:info.npm_prefix_args
              ~package:info.installed_package method_)
      in
      let services =
        if file_exists paths.Platform.Paths.state then
          Sys.readdir paths.Platform.Paths.state |> Array.to_list
          |> List.filter Stats_debug.is_service_registration
        else []
      in
      let shell_files =
        if method_ <> Some Stats_debug.Curl then []
        else
          let bin = Filename.dirname info.executable in
          let others =
            try
              Sys.readdir bin |> Array.to_list
              |> List.exists (fun name -> name <> Filename.basename info.executable)
            with Sys_error _ -> false
          in
          if others then []
          else
            let shell =
              match Sys.getenv_opt "SHELL" with
              | Some shell -> Filename.basename shell
              | None -> "bash"
            in
            Stats_debug.shell_config_candidates
              ~home:paths.Platform.Paths.home
              ~xdg_config:
                (match Sys.getenv_opt "XDG_CONFIG_HOME" with
                 | Some value when value <> "" -> value
                 | _ -> Filename.concat paths.Platform.Paths.home ".config")
              ~zdotdir:
                (match Sys.getenv_opt "ZDOTDIR" with
                 | Some value when value <> "" -> value
                 | _ -> paths.Platform.Paths.home)
              ~shell
            |> List.filter (fun file ->
                   match read_file_opt file with
                   | Some content ->
                       Stats_debug.clean_shell_config content <> content
                   | None -> false)
      in
      clack_info
        ("Installation method: "
        ^ match method_ with
          | Some method_ -> Stats_debug.method_name method_
          | None -> "unknown");
      clack_message
        "The following global files will be removed (shared by OpenCode versions and channels):";
      if file_exists paths.Platform.Paths.cache then
        clack_info ("  Cache: " ^ paths.Platform.Paths.cache);
      List.iter
        (fun name ->
          clack_info
            ("  Stop background service and persistent terminals: "
            ^ Filename.concat paths.Platform.Paths.state name))
        services;
      List.iter (fun file -> clack_info ("  Shell PATH: " ^ file)) shell_files;
      (match removal with
       | Some command -> clack_info ("  Package: " ^ String.concat " " command)
       | None -> ());
      if method_ = Some Stats_debug.Curl then
        clack_info ("  Binary (manual removal): " ^ info.executable);
      if method_ = None then
        clack_warn
          "Could not detect the installation method. Remove the installation manually after cleanup.";
      if has_bool parsed "--dry-run" then begin
        clack_warn "Dry run - no changes made";
        clack_outro "Done";
        0
      end
      else
        let confirmed =
          if has_bool parsed "--force" || has_bool parsed "-f" then Ok true
          else if not (Unix.isatty Unix.stdin && Unix.isatty Unix.stdout) then
            Error Stats_debug.uninstall_noninteractive_error
          else begin
            Printf.printf "◆  %s (y/N) %!"
              Stats_debug.uninstall_confirm_message;
            match read_line () with
            | answer ->
                Ok
                  (List.mem
                     (String.lowercase_ascii (String.trim answer))
                     [ "y"; "yes" ])
            | exception End_of_file -> Ok false
          end
        in
        (match confirmed with
         | Error message -> clack_fail message
         | Ok false ->
             clack_outro "Cancelled";
             0
         | Ok true ->
             let errors = ref [] in
             if services <> [] then begin
               clack_spinner_start ();
               List.iter
                 (fun name ->
                   ignore
                     (Service.stop
                        ~file:(Filename.concat paths.Platform.Paths.state name)
                        ()))
                 services;
               clack_spinner_stop "Background services stopped"
             end;
             clack_spinner_start ();
             (try
                remove_tree paths.Platform.Paths.cache;
                clack_spinner_stop "Removed Cache"
              with Unix.Unix_error (error, _, _) ->
                clack_spinner_stop "Failed to remove Cache";
                errors :=
                  ("Cache: " ^ Unix.error_message error) :: !errors);
             List.iter
               (fun file ->
                 match read_file_opt file with
                 | Some content -> (
                     try
                       let oc = open_out_bin file in
                       output_string oc
                         (Stats_debug.clean_shell_config content);
                       close_out oc
                     with Sys_error message ->
                       errors :=
                         Printf.sprintf "Shell config %s: %s" file message
                         :: !errors)
                 | None -> ())
               shell_files;
             (match removal with
              | Some command ->
                  clack_spinner_start ();
                  (match run_capture ~timeout_s:300 command with
                   | Some (0, _, _) -> clack_spinner_stop "Package removed"
                   | Some (code, stdout, stderr) ->
                       clack_spinner_stop
                         "Package manager uninstall failed";
                       errors :=
                         Stats_debug.result_detail ~code ~stdout ~stderr
                         :: !errors;
                       clack_warn
                         ("Run manually: " ^ String.concat " " command)
                   | None ->
                       clack_spinner_stop
                         "Package manager uninstall failed";
                       errors :=
                         ("Failed to run " ^ String.concat " " command)
                         :: !errors;
                       clack_warn
                         ("Run manually: " ^ String.concat " " command))
              | None -> ());
             if method_ = Some Stats_debug.Curl then
               List.iter clack_info
                 (Stats_debug.uninstall_binary_removal_lines info.executable);
             match List.rev !errors with
             | [] ->
                 clack_outro "Done";
                 0
             | errors -> clack_fail (String.concat "\n" errors))

(* Streaming variant of http_request for `api`: writes each chunk to
   stdout as it arrives (handlers/api.ts writeBody), so streaming
   responses such as /api/event show up before they end; stops when
   stdout closes. Returns (status, status_text) or None when the
   server cannot be reached. No overall timeout, like fetch. *)
let http_stream ~method_ ~url ~headers ~body =
  let curl_argv _config =
    let header_args =
      List.concat_map (fun (name, value) -> [ "-H"; name ^ ": " ^ value ]) headers
    in
    let header_args =
      match body with
      | Some body ->
          header_args
          @ [ "-H"; "content-length: " ^ string_of_int (String.length body);
              "-H"; "expect:" ]
      | None -> header_args @ bodyless_length_args method_
    in
    [ "curl"; "-sS"; "-i"; "-N"; "-X"; method_ ] @ header_args
    @ (match body with Some _ -> [ "--data-binary"; "@-" ] | None -> [])
    @ [ url ]
  in
  try
    let spawned =
      match
        Http_engine.spawn ~method_ ~url ~headers ~body ~redirects:0
          ~curl_argv ()
      with
      | Ok spawned -> spawned
      | Error message ->
          raise (Unix.Unix_error (Unix.ENOENT, "create_process", message))
    in
    let pid = spawned.pid in
    let stdout_r = spawned.out in
    let writer = spawned.writer in
    let chunk = Bytes.create 16384 in
    let pending = Buffer.create 4096 in
    let status = ref None in
    let last = ref None in
    let output_closed = ref false in
    let write_out text =
      if text <> "" && not !output_closed then
        try
          let rec write_all offset =
            if offset < String.length text then
              let written =
                Unix.write_substring Unix.stdout text offset
                  (String.length text - offset)
              in
              write_all (offset + written)
          in
          write_all 0;
          last := Some text.[String.length text - 1]
        with Unix.Unix_error (Unix.EPIPE, _, _) ->
          output_closed := true;
          (try Platform.Process.kill pid Platform.Process.Term with _ -> ())
    in
    (* Consume header blocks (skipping proxy CONNECT and 1xx) from
       [pending]; once the final block is consumed, flush the rest. *)
    let rec consume_headers () =
      let raw = Buffer.contents pending in
      let header_end =
        let rec find i =
          if i + 4 <= String.length raw && String.sub raw i 4 = "\r\n\r\n"
          then Some (i + 4)
          else if i + 2 <= String.length raw && String.sub raw i 2 = "\n\n"
          then Some (i + 2)
          else if i < String.length raw then find (i + 1)
          else None
        in
        find 0
      in
      match header_end with
      | None -> ()
      | Some start -> (
          let line =
            match String.index_opt raw '\n' with
            | Some line_end -> String.trim (String.sub raw 0 line_end)
            | None -> String.trim raw
          in
          match String.split_on_char ' ' line with
          | _version :: code :: rest -> (
              match int_of_string_opt code with
              | Some code ->
                  Buffer.clear pending;
                  Buffer.add_string pending
                    (String.sub raw start (String.length raw - start));
                  if
                    (code >= 100 && code < 200)
                    || contains_sub line "Connection established"
                  then consume_headers ()
                  else begin
                    status := Some (code, String.concat " " rest);
                    write_out (Buffer.contents pending);
                    Buffer.clear pending
                  end
              | None -> ())
          | _ -> ())
    in
    let rec loop () =
      match Unix.read stdout_r chunk 0 (Bytes.length chunk) with
      | 0 -> ()
      | n ->
          if !status = None then begin
            Buffer.add_subbytes pending chunk 0 n;
            consume_headers ()
          end
          else write_out (Bytes.sub_string chunk 0 n);
          if not !output_closed then loop ()
      | exception Unix.Unix_error (Unix.EINTR, _, _) -> loop ()
    in
    (try Sys.set_signal Sys.sigpipe Sys.Signal_ignore with Invalid_argument _ -> ());
    loop ();
    Thread.join writer;
    Unix.close spawned.err_fd;
    Unix.close stdout_r;
    let _, process_status = Unix.waitpid [] pid in
    match (!status, process_status) with
    | Some (code, text), _ ->
        (match !last with
         | Some last when last <> '\n' && not !output_closed ->
             write_out "\n"
         | _ -> ());
        Some (code, text)
    | None, _ -> None
  with Unix.Unix_error _ -> None

let url_hostname url =
  match Service.parse_http_url url with
  | Some (host, _, _) -> Some host
  | None -> None

(* services/service-urls.ts isLoopback *)
let is_loopback hostname =
  let normalized =
    if String.length hostname > 0
       && hostname.[String.length hostname - 1] = '.'
    then String.sub hostname 0 (String.length hostname - 1)
    else hostname
  in
  normalized = "localhost"
  || (String.length normalized > 10
      && String.sub normalized (String.length normalized - 10) 10
         = ".localhost")
  || normalized = "::1" || normalized = "[::1]"
  || (String.length normalized > 4
      && String.sub normalized 0 4 = "127."
      && String.for_all
           (fun c -> (c >= '0' && c <= '9') || c = '.')
           normalized)

(* services/remote-tunnel.ts hostname: the OpenTunnel identity is
   persisted under the XDG data directory once the certificate is
   ready, so this is None until then. *)
let tunnel_hostname paths route =
  let file =
    Filename.concat
      (Filename.concat
         (Filename.concat (Filename.dirname paths.Platform.Paths.data)
            "opentunnel")
         "default")
      "tunnel.json"
  in
  match read_file_opt file with
  | None -> None
  | Some contents -> (
      match Json.parse contents with
      | Ok json -> (
          match Json.find "hostname" json with
          | Some (Json.String hostname) -> Some (route ^ "." ^ hostname)
          | _ -> None)
      | Error _ -> None)

let api_methods =
  [ "delete"; "get"; "head"; "options"; "patch"; "post"; "put" ]

let percent_encode value =
  let buf = Buffer.create (String.length value) in
  String.iter
    (fun c ->
      match c with
      | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.' | '~' ->
          Buffer.add_char buf c
      | c -> Printf.bprintf buf "%%%02X" (Char.code c))
    value;
  Buffer.contents buf

let api_command args =
  match
    parse_command ~help:api_help ~command:"opencode api"
      ~value_flags:
        [
          ("--data", "--data"); ("-d", "--data"); ("--header", "--header");
          ("-H", "--header"); ("--param", "--param");
        ]
      ~bool_flags:[] args
  with
  | Error code -> code
  | Ok parsed -> (
      match parsed.positionals with
      | [] -> error_exit api_help "Missing required argument: operation | method path"
      | _ -> (
          require_positionals ~help:api_help ~max:2 parsed;
          (* handlers/api.ts: header shape and the operation/method
             shape are handler failures (Effect.fail + stack). *)
          List.iter
            (fun (name, value) ->
              if name = "--header" then
                match String.index_opt value ':' with
                | Some i when i >= 1 -> ()
                | _ ->
                    raise
                      (handler_fail
                         ("Invalid header, expected name:value: " ^ value)
                         [ "at <anonymous> \
                            (/$bunfs/root/chunk-x7nj3rpb.js:2:1246)";
                           "at cli.api \
                            (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
                           "at cli.api (definition) \
                            (/$bunfs/root/chunk-x7nj3rpb.js:2:1026)" ]))
            parsed.values;
          (match parsed.positionals with
           | [ _ ] -> ()
           | [ method_; path ]
             when List.mem (String.lowercase_ascii method_) api_methods
                  && String.length path > 0 && path.[0] = '/' -> ()
           | _ ->
               raise
                 (handler_fail
                    "Expected an operation name or an HTTP method and path"
                    [ "at y (/$bunfs/root/chunk-x7nj3rpb.js:2:2410)";
                      "at <anonymous> \
                       (/$bunfs/root/chunk-x7nj3rpb.js:2:1130)";
                      "at cli.api \
                       (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
                      "at cli.api (definition) \
                       (/$bunfs/root/chunk-x7nj3rpb.js:2:1026)" ]));
          match resolve_endpoint parsed with
          | Error message ->
              raise
                (server_connection_error ~handler:"api"
                   ~chunk:"chunk-x7nj3rpb.js" ~resolve_at:"2:1066"
                   ~definition_at:"2:1026" message)
          | Ok endpoint ->
              let params =
                parsed.values
                |> List.filter_map (fun (name, value) ->
                       if name <> "--param" then None
                       else
                         match String.index_opt value '=' with
                         | Some i ->
                             Some
                               ( String.sub value 0 i,
                                 String.sub value (i + 1)
                                   (String.length value - i - 1) )
                         | None -> Some (value, ""))
              in
              let request =
                match parsed.positionals with
                | [ method_; path ]
                  when List.mem (String.lowercase_ascii method_) api_methods
                       && String.length path > 0 && path.[0] = '/' ->
                    Ok (String.uppercase_ascii method_, path)
                | [ operation ] -> (
                    match
                      http_request ~method_:"GET"
                        ~url:(endpoint.Service.url ^ "/openapi.json")
                        ~headers:(endpoint_headers endpoint) ~body:None
                    with
                    | Some (status, _, _) when status < 200 || status >= 300 ->
                        Error
                          (Printf.sprintf
                             "Failed to load OpenAPI document: HTTP %d" status)
                    | Some (_, _, body) -> (
                        match Json.parse body with
                        | Ok json -> (
                            let found = ref None in
                            (match Json.find "paths" json with
                             | Some (Json.Object paths) ->
                                 List.iter
                                   (fun (path, operations) ->
                                     match operations with
                                     | Json.Object operations ->
                                         List.iter
                                           (fun (method_, op) ->
                                             if
                                               !found = None
                                               && List.mem method_ api_methods
                                               && Json.find "operationId" op
                                                  = Some (Json.String operation)
                                             then
                                               found :=
                                                 Some
                                                   ( String.uppercase_ascii
                                                       method_,
                                                     path ))
                                           operations
                                     | _ -> ())
                                   paths
                             | _ -> ());
                            match !found with
                            | None ->
                                Error ("Operation not found: " ^ operation)
                            | Some (method_, path) ->
                                let used = ref [] in
                                let missing = ref None in
                                let buf = Buffer.create (String.length path) in
                                let rec go i =
                                  if i < String.length path then
                                    if path.[i] = '{' then
                                      match String.index_from_opt path i '}' with
                                      | Some j ->
                                          let name =
                                            String.sub path (i + 1)
                                              (j - i - 1)
                                          in
                                          (match List.assoc_opt name params with
                                           | Some value ->
                                               used := name :: !used;
                                               Buffer.add_string buf
                                                 (percent_encode value)
                                           | None -> missing := Some name);
                                          go (j + 1)
                                      | None ->
                                          Buffer.add_char buf path.[i];
                                          go (i + 1)
                                    else begin
                                      Buffer.add_char buf path.[i];
                                      go (i + 1)
                                    end
                                in
                                go 0;
                                (match !missing with
                                 | Some name ->
                                     Error ("Missing path parameter: " ^ name)
                                 | None ->
                                     let query =
                                       params
                                       |> List.filter (fun (name, _) ->
                                              not (List.mem name !used))
                                       |> List.map (fun (name, value) ->
                                              percent_encode name ^ "="
                                              ^ percent_encode value)
                                       |> String.concat "&"
                                     in
                                     Ok
                                       ( method_,
                                         Buffer.contents buf
                                         ^ if query = "" then ""
                                           else "?" ^ query )))
                        | Error e ->
                            Error (Json.syntax_error_string body e))
                    | None ->
                        Error
                          ("Could not reach server at " ^ endpoint.Service.url))
                | _ ->
                    Error
                      "Expected an operation name or an HTTP method and path"
              in
              (match request with
               | Error message ->
                   (* handlers/api.ts runs the request in
                      Effect.tryPromise: failures surface as
                      UnknownError with the original as [cause]. *)
                   let cause_frames =
                     if String.starts_with ~prefix:"Operation not found: " message
                     then
                       [ "at g (/$bunfs/root/chunk-x7nj3rpb.js:2:2172)";
                         "at <anonymous> (/$bunfs/root/chunk-x7nj3rpb.js:2:2645)" ]
                     else if
                       String.starts_with ~prefix:"Missing path parameter: "
                         message
                     then
                       [ "at <anonymous> (/$bunfs/root/chunk-x7nj3rpb.js:2:2775)";
                         "at replaceAll (unknown)";
                         "at O (/$bunfs/root/chunk-x7nj3rpb.js:2:2715)";
                         "at g (/$bunfs/root/chunk-x7nj3rpb.js:2:2154)";
                         "at <anonymous> (/$bunfs/root/chunk-x7nj3rpb.js:2:2645)" ]
                     else if
                       String.starts_with
                         ~prefix:"Failed to load OpenAPI document: HTTP "
                         message
                     then
                       [ "at <anonymous> (/$bunfs/root/chunk-x7nj3rpb.js:2:2583)" ]
                     else if
                       String.starts_with ~prefix:"SyntaxError: " message
                     then
                       [ "at <parse> (:0)"; "at json (unknown)";
                         "at <anonymous> (/$bunfs/root/chunk-x7nj3rpb.js:2:2658)" ]
                     else if
                       String.starts_with ~prefix:"Could not reach server at "
                         message
                     then
                       [ "at async <anonymous> (/$bunfs/root/chunk-x7nj3rpb.js:2:2540)" ]
                     else
                       [ "at <anonymous> (/$bunfs/root/chunk-x7nj3rpb.js:2:2645)" ]
                   in
                   let cause_head =
                     if String.starts_with ~prefix:"SyntaxError: " message
                     then message
                     else if
                       String.starts_with ~prefix:"Could not reach server at "
                         message
                     then
                       "TypeError: ECONNREFUSED: Unable to connect. Is the computer able to access the url?"
                     else "Error: " ^ message
                   in
                   raise
                     (Handler_pretty
                        ( Fail,
                          "UnknownError: An error occurred in Effect.tryPromise\n"
                          ^ "    at <anonymous> (/$bunfs/root/chunk-ezvg65an.js:24:6451)\n"
                          ^ "    at cli.api (/$bunfs/root/chunk-q3t3fa98.js:7:24446)\n"
                          ^ "    at cli.api (definition) (/$bunfs/root/chunk-x7nj3rpb.js:2:1026) {\n"
                          ^ "  [cause]: " ^ cause_head ^ "\n"
                          ^ String.concat "\n"
                              (List.map (fun f -> "      " ^ f) cause_frames)
                          ^ "\n}" ))
               | Ok (method_, path) ->
                   let headers = ref (endpoint_headers endpoint) in
                   let invalid = ref None in
                   List.iter
                     (fun (name, value) ->
                       if name = "--header" then
                         match String.index_opt value ':' with
                         | Some i when i >= 1 ->
                             headers :=
                               ( String.trim (String.sub value 0 i),
                                 String.trim
                                   (String.sub value (i + 1)
                                      (String.length value - i - 1)) )
                               :: List.remove_assoc
                                    (String.trim (String.sub value 0 i))
                                    !headers
                         | _ ->
                             invalid :=
                               Some
                                 ("Invalid header, expected name:value: "
                                 ^ value))
                     parsed.values;
                   (match !invalid with
                    | Some message ->
                        Printf.eprintf "Error: %s\n%!" message;
                        1
                    | None ->
                        let body = value_of parsed "--data" in
                        let headers =
                          if
                            body <> None
                            && not
                                 (List.exists
                                    (fun (name, _) ->
                                      String.lowercase_ascii name
                                      = "content-type")
                                    !headers)
                          then ("content-type", "application/json") :: !headers
                          else !headers
                        in
                        (match
                           http_stream ~method_
                             ~url:(endpoint.Service.url ^ path) ~headers ~body
                         with
                         | None ->
                             raise
                               (Handler_pretty
                                  ( Fail,
                                    "UnknownError: An error occurred in Effect.tryPromise\n    at <anonymous> (/$bunfs/root/chunk-ezvg65an.js:24:6451)\n    at cli.api (/$bunfs/root/chunk-q3t3fa98.js:7:24446)\n    at cli.api (definition) (/$bunfs/root/chunk-x7nj3rpb.js:2:1026) {\n  [cause]: TypeError: ECONNREFUSED: Unable to connect. Is the computer able to access the url?\n      at async <anonymous> (/$bunfs/root/chunk-x7nj3rpb.js:2:1240)\n}" ))
                         | Some (status, status_text) ->
                             if status < 200 || status >= 300 then begin
                               Printf.eprintf "HTTP %d %s\n%!" status
                                 status_text;
                               1
                             end
                             else 0)))))

let reload_command args =
  match
    parse_command ~help:reload_help ~command:"opencode reload"
      ~value_flags:[] ~bool_flags:[] args
  with
  | Error code -> code
  | Ok parsed -> (
      require_positionals ~help:reload_help ~max:0 parsed;
      match resolve_endpoint parsed with
      | Error message ->
          raise
            (server_connection_error ~handler:"reload"
               ~chunk:"chunk-zx5wawdv.js" ~resolve_at:"2:999"
               ~definition_at:"2:958" message)
      | Ok endpoint -> (
          match
            http_request ~method_:"POST"
              ~url:(endpoint.Service.url ^ "/api/location/reload")
              ~headers:(endpoint_headers endpoint) ~body:None
          with
          | Some (204, _, _) ->
              print_endline "Configuration reloaded";
              0
          | Some (status, _, _) ->
              (* client.location.reload: non-204 is ClientError
                 UnexpectedStatus with {status} cause. *)
              raise
                (Handler_pretty
                   ( Fail,
                     Printf.sprintf
                       "ClientError: UnexpectedStatus: %d\n    at <anonymous> (/$bunfs/root/chunk-yskkk1tv.js:2:1215)\n    at cli.reload (/$bunfs/root/chunk-q3t3fa98.js:7:24446)\n    at cli.reload (definition) (/$bunfs/root/chunk-zx5wawdv.js:2:958) {\n  [cause]: Error: {\"status\":%d}\n}"
                       status status ))
          | None ->
              raise
                (Handler_pretty
                   ( Fail,
                     "ClientError: Transport: ECONNREFUSED: Unable to connect. Is the computer able to access the url?\n    at <anonymous> (/$bunfs/root/chunk-yskkk1tv.js:2:1067)\n    at cli.reload (/$bunfs/root/chunk-q3t3fa98.js:7:24446)\n    at cli.reload (definition) (/$bunfs/root/chunk-zx5wawdv.js:2:958) {\n  [cause]: TypeError: ECONNREFUSED: Unable to connect. Is the computer able to access the url?\n      at async <anonymous> (/$bunfs/root/chunk-yskkk1tv.js:2:1031)\n}" ))))

let pair_command args =
  match
    parse_command ~help:pair_help ~command:"opencode pair"
      ~server_flags:false ~value_flags:[ ("--url", "--url") ]
      ~bool_flags:[ "--remote"; "--yes"; "-y" ] args
  with
  | Error code -> code
  | Ok parsed ->
      (match value_of parsed "--url" with
       | Some "" ->
           raise
             (Cli_exit
                (error_exit pair_help
                   "Missing value for flag --url. Expected an HTTP(S) \
                    server URL without credentials, query parameters, or \
                    a fragment"))
       | Some url -> (
           match Service.parse_server_url url with
           | Ok _ -> ()
           | Error _ ->
               raise
                 (Cli_exit
                    (error_exit pair_help
                       (Printf.sprintf
                          "Invalid value for flag --url: %S. Expected an \
                           HTTP(S) server URL without credentials, query \
                           parameters, or a fragment"
                          url))))
       | None -> ());
      require_positionals ~help:pair_help ~max:0 parsed;
      let paths = Platform.Paths.current () in
      let config =
        match Service.read_config paths () with
        | Ok config -> config
        | Error _ -> Service.empty_config
      in
      let remote = has_bool parsed "--remote" in
      let url = value_of parsed "--url" in
      if config.Service.disabled = Some true then
        raise
          (handler_fail
             "Pairing requires the background service; run `opencode \
              service unset disabled` first"
             [ "at <anonymous> (/$bunfs/root/chunk-92shg3re.js:2:1070)";
               "at cli.pair (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
               "at cli.pair (definition) \
                (/$bunfs/root/chunk-92shg3re.js:2:988)" ])
      else if remote && url <> None then
        raise
          (handler_fail "--remote cannot be combined with --url"
             [ "at <anonymous> (/$bunfs/root/chunk-92shg3re.js:2:1203)";
               "at cli.pair (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
               "at cli.pair (definition) \
                (/$bunfs/root/chunk-92shg3re.js:2:988)" ])
      else
        let consent =
          if (not remote) || config.Service.remote_route <> None then Ok true
          else if config.Service.remote_accepted then Ok true
          else
            let yes = has_bool parsed "--yes" || has_bool parsed "-y" in
            if (not yes) && not (Unix.isatty Unix.stdin && Unix.isatty Unix.stdout)
            then begin
              Printf.eprintf
                "This will expose your OpenCode server to the internet.\nTraffic is end-to-end encrypted, and access requires your server password.\nTo pair locally instead, run `opencode pair` without the --remote flag.\nRun interactively or pass --yes to continue.\n%!";
              Error 1
            end
            else begin
              clack_warn
                "This will expose your OpenCode server to the internet.\nTraffic is end-to-end encrypted, and access requires your server password.\nTo pair locally instead, run `opencode pair` without the --remote flag.";
              if yes then Ok true
              else begin
                Printf.printf "◆  Expose your server to the internet? (Y/n) %!";
                match read_line () with
                | answer ->
                    let answer =
                      String.lowercase_ascii (String.trim answer)
                    in
                    if List.mem answer [ ""; "y"; "yes" ] then Ok true
                    else begin
                      clack_info
                        "Remote access was not enabled. To pair locally, run `opencode pair`.";
                      Ok false
                    end
                | exception End_of_file -> Ok false
              end
            end
        in
        (match consent with
         | Error code -> code
         | Ok false -> 0
         | Ok true ->
             if remote && config.Service.remote_route = None then
               ignore
                 (Service.service_set paths ~key:"remote" ~value:"true" ());
             (match
                Service.ensure ~version
                  ~command:[ self_executable (); "serve"; "--service" ]
                  ()
              with
              | Error message ->
                  raise (handler_fail message [ "at cli.pair (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
               "at cli.pair (definition) \
                (/$bunfs/root/chunk-92shg3re.js:2:988)" ])
              | Ok endpoint -> (
                  (* pairingURLs / remoteURL (handlers/pair.ts): remote
                     waits up to 3 minutes, retrying every second, for
                     the tunnel URL whose hostname matches the route. *)
                  let server_info_urls () =
                    match
                      http_request ~method_:"GET"
                        ~url:(endpoint.Service.url ^ "/api/info")
                        ~headers:(endpoint_headers endpoint) ~body:None
                    with
                    | Some (status, _, body)
                      when status >= 200 && status < 300 -> (
                        match Json.parse body with
                        | Ok json -> (
                            match Json.find "urls" json with
                            | Some (Json.Array items) ->
                                List.filter_map
                                  (function
                                    | Json.String url -> Some url | _ -> None)
                                  items
                            | _ -> [])
                        | Error _ -> [])
                    | _ -> []
                  in
                  let urls =
                    if remote then
                      let deadline = Unix.gettimeofday () +. 180.0 in
                      let rec wait () =
                        let route =
                          match Service.read_config paths () with
                          | Ok config -> config.Service.remote_route
                          | Error _ -> None
                        in
                        let hostname =
                          match route with
                          | Some route -> tunnel_hostname paths route
                          | None -> None
                        in
                        let found =
                          List.find_opt
                            (fun candidate ->
                              hostname <> None
                              && url_hostname candidate = hostname)
                            (server_info_urls ())
                        in
                        match found with
                        | Some url -> Ok [ url ]
                        | None ->
                            if Unix.gettimeofday () >= deadline then
                              Error
                                "Timed out waiting for the remote tunnel; \
                                 run `opencode pair --remote` again to \
                                 retry.\nBehind an HTTP proxy, give the \
                                 background service its address with \
                                 `opencode service set env HTTPS_PROXY \
                                 <url>` (and `NO_PROXY` for hosts to reach \
                                 directly)."
                            else begin
                              Unix.sleepf 1.0;
                              wait ()
                            end
                      in
                      wait ()
                    else
                      match url with
                      | Some url -> Ok [ url ]
                      | None -> Ok (server_info_urls ())
                  in
                  match urls with
                  | Error message ->
                      raise (handler_fail message [ "at cli.pair (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
               "at cli.pair (definition) \
                (/$bunfs/root/chunk-92shg3re.js:2:988)" ])
                  | Ok urls -> (
                      match
                        http_request ~method_:"POST"
                          ~url:(endpoint.Service.url ^ "/api/pair")
                          ~headers:(endpoint_headers endpoint) ~body:None
                      with
                      | Some (status, _, body)
                        when status >= 200 && status < 300 -> (
                          match Json.parse body with
                          | Ok json -> (
                              match
                                ( Json.find "code" json,
                                  Json.find "expires_in" json )
                              with
                              | Some (Json.String code), expires ->
                                  let expires_in =
                                    match expires with
                                    | Some (Json.Number n) ->
                                        int_of_float (float_of_string n)
                                    | _ -> 0
                                  in
                                  let links =
                                    List.map
                                      (fun url ->
                                        let base =
                                          if
                                            String.length url > 0
                                            && url.[String.length url - 1]
                                               = '/'
                                          then
                                            String.sub url 0
                                              (String.length url - 1)
                                          else url
                                        in
                                        base ^ "/auth/connect/" ^ code)
                                      urls
                                  in
                                  Printf.printf
                                    "\n  Open a link to connect. Links work once and expire in %d minutes.\n\n"
                                    (int_of_float
                                       (Float.round
                                          (float_of_int expires_in /. 60.0)));
                                  (match links with
                                   | [] -> print_endline "  (no server URLs)"
                                   | links ->
                                       List.iter
                                         (fun link ->
                                           print_endline ("  " ^ link))
                                         links);
                                  (* Loopback URLs are useless to the
                                     scanning device, so the QR code only
                                     carries reachable addresses. *)
                                  let remote_urls =
                                    List.filter
                                      (fun candidate ->
                                        match url_hostname candidate with
                                        | Some hostname ->
                                            not (is_loopback hostname)
                                        | None -> false)
                                      urls
                                  in
                                  (match remote_urls with
                                   | [] -> ()
                                   | _ ->
                                       let payload =
                                         Json.to_string
                                           (Json.Object
                                              [
                                                ("code", Json.String code);
                                                ( "urls",
                                                  Json.Array
                                                    (List.map
                                                       (fun url ->
                                                         Json.String url)
                                                       remote_urls) );
                                              ])
                                       in
                                       print_newline ();
                                       String.split_on_char '\n'
                                         (Qr.render_unicode_compact ~border:2
                                            payload)
                                       |> List.iter (fun line ->
                                              print_endline ("  " ^ line)));
                                  print_newline ();
                                  flush stdout;
                                  if remote || url <> None then 0
                                  else
                                    let host_port =
                                      match Service.parse_http_url endpoint.Service.url with
                                      | Some (host, port, _) -> Some (host, port)
                                      | None -> None
                                    in
                                    (match host_port with
                                     | Some (host, port)
                                       when List.mem host
                                              [ "localhost"; "127.0.0.1"; "::1" ] ->
                                         Printf.eprintf
                                           "  Over SSH? Forward the port, then open the link on your machine:\n  ssh -L %d:%s:%d <host>\n  If port %d is busy locally, forward another port and use it in the link.\n\n  To connect from other devices, run `opencode service set hostname 0.0.0.0`.\n\n%!"
                                           port host port port;
                                         0
                                     | _ -> 0)
                              | _ ->
                                  raise
                                    (handler_fail
                                       "Pairing response did not include a code"
                                       [ "at cli.pair (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
               "at cli.pair (definition) \
                (/$bunfs/root/chunk-92shg3re.js:2:988)" ]))
                          | Error _ ->
                              raise
                                (handler_fail
                                   "Pairing response was not valid JSON"
                                   [ "at cli.pair (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
               "at cli.pair (definition) \
                (/$bunfs/root/chunk-92shg3re.js:2:988)" ]))
                      | Some (status, status_text, _) ->
                          raise
                            (handler_fail
                               (Printf.sprintf "HTTP %d %s" status
                                  status_text)
                               [ "at cli.pair (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
               "at cli.pair (definition) \
                (/$bunfs/root/chunk-92shg3re.js:2:988)" ])
                      | None ->
                          raise
                            (handler_fail
                               ("Could not reach server at "
                               ^ endpoint.Service.url)
                               [ "at cli.pair (/$bunfs/root/chunk-q3t3fa98.js:7:24446)";
               "at cli.pair (definition) \
                (/$bunfs/root/chunk-92shg3re.js:2:988)" ])))))

(* --- machine execution (handlers/machine/*.ts) --- *)

(* Shared parse/validate for machine subcommands: help/version,
   unknown flags, --server/--url URL shapes, positional count. *)
let machine_parse ~help ~command ~value_flags ~bool_flags ~max_positionals
    ?required args =
  let invalid flag value expected =
    error_exit help
      (Printf.sprintf "Invalid value for flag %s: %s. %s" flag
         (Json.to_string (Json.String value)) expected)
  in
  if has_help args then begin
    print_string help;
    Error 0
  end
  else if has_version args then Error (print_version ())
  else
    match parse_spec ~command ~value_flags ~bool_flags args with
    | Error message -> Error (error_exit help message)
    | Ok parsed -> (
        match value_of parsed "--server" with
        | Some value -> (
            match Service.infer_server_url value with
            | Error _ ->
                Error
                  (invalid "--server" value
                     "Expected an http(s) server URL or a host such as \
                      example.com")
            | Ok inferred ->
                let parsed =
                  {
                    parsed with
                    values =
                      ("--server", inferred)
                      :: List.remove_assoc "--server" parsed.values;
                  }
                in
                Ok parsed)
        | None -> Ok parsed)
        |> (function
             | Error _ as error -> error
             | Ok parsed -> (
                 match value_of parsed "--url" with
                 | Some "" ->
                     Error
                       (error_exit help
                          "Missing value for flag --url. Expected an \
                           HTTP(S) server URL without credentials, query \
                           parameters, or a fragment")
                 | Some value -> (
                     match Service.parse_server_url value with
                     | Error _ ->
                         Error
                           (invalid "--url" value
                              "Expected an HTTP(S) server URL without \
                               credentials, query parameters, or a fragment")
                     | Ok url ->
                         Ok
                           {
                             parsed with
                             values =
                               ("--url", url)
                               :: List.remove_assoc "--url" parsed.values;
                           })
                 | None -> Ok parsed))
        |> function
        | Error _ as error -> error
        | Ok parsed -> (
            match (required, parsed.positionals) with
            | Some name, [] ->
                Error (error_exit help ("Missing required argument: " ^ name))
            | _ when List.length parsed.positionals > max_positionals ->
                Error
                  (error_exit help
                     (unexpected_positionals
                        (List.filteri
                           (fun i _ -> i >= max_positionals)
                           parsed.positionals)))
            | _ -> Ok parsed)

let machine_add_command args =
  match
    machine_parse ~help:machine_add_help ~command:"opencode machine add"
      ~value_flags:[ ("--url", "--url") ] ~bool_flags:[ "--replace" ]
      ~max_positionals:1 ~required:"name" args
  with
  | Error code -> code
  | Ok _parsed ->
      prerr_endline (Lite_stub.unavailable "machines");
      1

let machine_list_command args =
  match
    machine_parse ~help:machine_list_help ~command:"opencode machine list"
      ~value_flags:[] ~bool_flags:[] ~max_positionals:0 args
  with
  | Error code -> code
  | Ok _parsed ->
      prerr_endline (Lite_stub.unavailable "machines");
      1

let machine_remove_command args =
  match
    machine_parse ~help:machine_remove_help
      ~command:"opencode machine remove" ~value_flags:[] ~bool_flags:[]
      ~max_positionals:1 ~required:"name" args
  with
  | Error code -> code
  | Ok _parsed ->
      prerr_endline (Lite_stub.unavailable "machines");
      1

let machine_update_command args =
  match
    machine_parse ~help:machine_update_help
      ~command:"opencode machine update"
      ~value_flags:[ ("--to", "--to") ]
      ~bool_flags:[ "--all"; "--force"; "--wait" ] ~max_positionals:1 args
  with
  | Error code -> code
  | Ok _parsed ->
      prerr_endline (Lite_stub.unavailable "machines");
      1

let machine_command args =
  parent_dispatch ~help:machine_help ~command:"opencode machine"
    ~subs:
      [
        ("add", machine_add_help, machine_add_command);
        ("list", machine_list_help, machine_list_command);
        ("remove", machine_remove_help, machine_remove_command);
        ("update", machine_update_help, machine_update_command);
      ]
    args

(* --- root --- *)

(* --completions is a global flag: it wins over the command (even an
   unknown one), but --help wins over it and --version wins over a
   valid value. A missing/invalid value reports the invoked
   command's help + ERROR block, exit 1 (verified against the
   original binary). *)
let completions_help_for args =
  let args =
    match args with
    | parent :: rest
      when List.mem parent
             [ "auth"; "session"; "service"; "mcp"; "plugin"; "debug";
               "machine" ] ->
        let _, _, rest =
          scan_leading_flags
            ~value_flags:[ "--server"; "--log-level"; "--completions" ]
            ~bool_flags:[] rest
        in
        parent :: rest
    | _ -> args
  in
  match args with
  | "run" :: _ -> run_help
  | "mini" :: _ -> mini_help
  | "auth" :: "list" :: _ -> auth_list_help
  | "auth" :: "login" :: _ -> auth_login_help
  | "login" :: _ -> login_help
  | "auth" :: "logout" :: _ -> auth_logout_help
  | "auth" :: "export" :: _ -> auth_export_help
  | "auth" :: "import" :: _ -> auth_import_help
  | "auth" :: "switch" :: _ -> auth_switch_help
  | "auth" :: _ -> auth_help
  | "models" :: _ -> models_help
  | "session" :: "list" :: _ -> session_list_help
  | "session" :: "delete" :: _ -> session_delete_help
  | "session" :: "export" :: _ -> session_export_help
  | "session" :: "import" :: _ -> session_import_help
  | "session" :: _ -> session_help
  | "debug" :: "paths" :: _ -> debug_paths_help
  | "debug" :: "agents" :: _ -> debug_agents_help
  | "debug" :: "config" :: _ -> debug_config_help
  | "debug" :: "heap-dump" :: _ -> debug_heap_dump_help
  | "debug" :: _ -> debug_help
  | "acp" :: _ -> acp_help
  | "stats" :: _ -> stats_help
  | "service" :: "start" :: _ ->
      service_simple_help "Start the background server" "start"
  | "service" :: "restart" :: _ ->
      service_simple_help "Restart the background server" "restart"
  | "service" :: "status" :: _ ->
      service_simple_help "Show background server status" "status"
  | "service" :: "stop" :: _ ->
      service_simple_help "Stop the background server" "stop"
  | "service" :: "get" :: _ -> service_get_help
  | "service" :: "set" :: _ -> service_set_help
  | "service" :: "unset" :: _ -> service_unset_help
  | "service" :: _ -> service_help
  | "serve" :: _ -> serve_help
  | "mcp" :: "list" :: _ -> mcp_list_help
  | "mcp" :: "add" :: _ -> mcp_add_help
  | "mcp" :: "auth" :: _ -> mcp_auth_help
  | "mcp" :: "logout" :: _ -> mcp_logout_help
  | "mcp" :: _ -> mcp_help
  | "plugin" :: "list" :: _ -> plugin_list_help
  | "plugin" :: "add" :: _ -> plugin_add_help
  | "plugin" :: "check" :: _ -> plugin_check_help
  | "plugin" :: "update" :: _ -> plugin_update_help
  | "plugin" :: "remove" :: _ -> plugin_remove_help
  | "plugin" :: _ -> plugin_help
  | ("upgrade" | "update") :: _ -> upgrade_help
  | "uninstall" :: _ -> uninstall_help
  | "api" :: _ -> api_help
  | "reload" :: _ -> reload_help
  | "machine" :: "add" :: _ -> machine_add_help
  | "machine" :: "list" :: _ -> machine_list_help
  | "machine" :: "remove" :: _ -> machine_remove_help
  | "machine" :: "update" :: _ -> machine_update_help
  | "machine" :: _ -> machine_help
  | "pair" :: _ -> pair_help
  | _ -> root_help

(* Returns [Some exit_code] when --completions decides the
   invocation, [None] to dispatch normally. *)
let completions_command args =
  let rec scan occurrences = function
    | [] | "--" :: _ -> List.rev occurrences
    | "--completions" :: rest ->
        let value, rest =
          match rest with
          | value :: rest'
            when value = "-" || value = ""
                 || not (String.length value > 1 && value.[0] = '-') ->
              (Some value, rest')
          | _ -> (None, rest)
        in
        scan (value :: occurrences) rest
    | arg :: rest ->
        let prefix = "--completions=" in
        if
          String.length arg >= String.length prefix
          && String.sub arg 0 (String.length prefix) = prefix
        then
          let value =
            String.sub arg (String.length prefix)
              (String.length arg - String.length prefix)
          in
          scan (Some value :: occurrences) rest
        else scan occurrences rest
  in
  match scan [] args with
  | [] -> None
  | occurrences ->
      (* --help wins, unless it is the token right after a bare
         --completions (then the value is simply missing). *)
      let help_is_value_slot =
        let rec go = function
          | "--completions" :: ("--help" | "-h") :: _ -> true
          | _ :: rest -> go rest
          | [] -> false
        in
        go args
      in
      if has_help args && not help_is_value_slot then None
      else
        let help = completions_help_for args in
        (match occurrences with
         | _ :: _ :: _ ->
             Some
               (error_exit help
                  (Printf.sprintf
                     "Invalid value for flag --completions: \"%d \
                      occurrences\". Expected: at most 1 value"
                     (List.length occurrences)))
         | [ None ] -> Some (error_exit help Completions.missing_message)
         | [ Some "" ] ->
             Some
               (error_exit help
                  "Missing value for flag --completions. Expected: \
                   \"bash\" | \"zsh\" | \"fish\" | \"powershell\" | \"sh\" | \
                   \"pwsh\"")
         | [ Some value ] -> (
             match Completions.script value with
             | Some script ->
                 if has_version args then None
                 else begin
                   print_string script;
                   flush stdout;
                   Some 0
                 end
             | None ->
                 Some
                   (error_exit help (Completions.invalid_message value)))
         | [] -> None)

let root_command args =
  if has_help args then begin
    print_string root_help;
    0
  end
  else if has_version args then print_version ()
  else
    match
      parse_spec ~command:"opencode"
        ~value_flags:
          [
            ("--session", "--session"); ("-s", "--session");
            ("--prompt", "--prompt"); ("-p", "--prompt");
          ]
        ~bool_flags:
          [ "--auto"; "--yolo"; "--dangerously-skip-permissions";
            "--continue"; "-c" ] args
    with
    | Error message -> error_exit root_help message
    | Ok parsed -> (
        (* Session ID schema (starts with "ses") is checked after
           positional validation, before the TUI starts; an empty
           id reaches the server and fails there. *)
        let session_error =
          match value_of parsed "--session" with
          | Some "" -> Some "Error: UnexpectedStatus: 500"
          | Some id
            when String.length id < 3 || String.sub id 0 3 <> "ses" ->
              Some
                "Error: Expected a string starting with \"ses\"\n  at \
                 [\"sessionID\"]"
          | _ -> None
        in
        let start directory =
          (* --server connects (and fails) before the session
             schema check and the TUI, like the original root
             handler; the TUI then reads/drives that server. *)
          let server_endpoint =
          (match value_of parsed "--server" with
           | None -> None
           | Some url ->
               if has_bool parsed "--standalone" then
                 raise
                   (server_connection_error ~handler_frames:false
                      ~handler:"root" ~chunk:"chunk-2j4be997.js"
                      ~resolve_at:"3:6726" ~definition_at:"2:471"
                      "--server and --standalone cannot be combined")
               else
                 match
                   Service.resolve_connection
                     (Platform.Paths.current ())
                     ~server:
                       (match Service.infer_server_url url with
                        | Ok inferred -> inferred
                        | Error _ -> url)
                     ~standalone:false ~mismatch:`Ignore
                     ~version ()
                 with
                 | Ok connection ->
                     Some (Service.connection_endpoint connection)
                 | Error message ->
                     raise
                       (server_connection_error ~handler_frames:false
                          ~handler:"root" ~chunk:"chunk-2j4be997.js"
                          ~resolve_at:"3:6726" ~definition_at:"2:471"
                          message))
          in
          (* default.ts storageKey: explicit --server TUI storage
             (tabs/terminals) is per-server unless it names the
             registered service. Channel follows
             OPENCODE_TUI_CHANNEL. *)
          (match value_of parsed "--server" with
           | None -> ()
           | Some url ->
               let channel =
                 Option.value (Sys.getenv_opt "OPENCODE_TUI_CHANNEL")
                   ~default:app_channel
               in
               Tui_sidebar.set_server_storage_key
                 (Service.storage_key (Platform.Paths.current ()) ~channel
                    ~server:
                      (match Service.infer_server_url url with
                       | Ok inferred -> inferred
                       | Error _ -> url)));
          match session_error with
          | Some message ->
              prerr_endline message;
              1
          | None ->
              flush_deps_gate ();
              let auto =
                has_bool parsed "--auto" || has_bool parsed "--yolo"
                || has_bool parsed "--dangerously-skip-permissions"
              in
              let continue_ =
                has_bool parsed "--continue" || has_bool parsed "-c"
              in
              (* Lite line home (lib/lite_line_home.ml): a plain
                 interactive start lands on the cooked-mode line
                 prompt instead of the TUI home screen, so idle
                 never faults in Tui_app home/dialog pages or the
                 startup context.  The first submitted line
                 becomes the startup prompt and auto-submits into
                 the normal transcript.  Explicit session/
                 continue/prompt/server starts and non-tty stdio
                 keep the exact previous path. *)
              let line_home_prompt =
                if
                  server_endpoint = None
                  && value_of parsed "--session" = None
                  && value_of parsed "--prompt" = None
                  && not continue_
                  && Unix.isatty Unix.stdin
                  && Unix.isatty Unix.stdout
                  && Lite_line_home.enabled ()
                then
                  match Lite_line_home.run ~directory with
                  | None -> `Quit
                  | Some text -> `Prompt text
                else `Direct
              in
              (match line_home_prompt with
               | `Quit -> 0
               | `Direct ->
                   root_tui ~server_endpoint ~auto ~directory
                     ~prompt:(value_of parsed "--prompt")
                     ~session_id:(value_of parsed "--session")
                     ~continue_
               | `Prompt text ->
                   root_tui ~server_endpoint ~auto ~directory
                     ~prompt:(Some text) ~session_id:None
                     ~continue_:false)
        in
        match parsed.positionals with
        | [] -> start (Sys.getcwd ())
        | [ directory ] when is_directory directory ->
            Sys.chdir directory;
            start (Sys.getcwd ())
        | [ arg ] ->
            error_exit ~handler_log:true root_help
              (Printf.sprintf "No directory or command named \"%s\"" arg)
        | _ :: extras ->
            error_exit root_help (unexpected_positionals extras))
let known_commands =
  [ "run"; "mini"; "auth"; "login"; "models"; "session"; "debug"; "acp"; "stats";
    "service"; "serve"; "mcp"; "plugin"; "upgrade"; "update"; "uninstall";
    "api"; "reload"; "machine"; "pair" ]

(* Help/version precedence and global missing-value slots,
   verified against the original binary: invalid/duplicate help
   beats version, valid help beats invalid version and unknown
   flags, valid version beats unknown flags/extra positionals,
   but a bare --log-level/--completions (and --server inside a
   subcommand) followed by a help/version token reports the
   missing value instead. Flags before a known command are
   hoisted into it (--log-level info run, --prompt x run). *)
(* --wizard: interactive command builder (wizard.rs semantics).
   Spec is derived from the command's help text: FLAGS/ARGUMENTS are
   prompted (optional ones behind a Set? confirm), SUBCOMMANDS via
   a select, then "Run this command?" and exec of the built line.
   EOF/Ctrl-C cancels with exit 0. *)
exception Wizard_quit

let wizard_read_char () =
  let buf = Bytes.create 1 in
  match Unix.read Unix.stdin buf 0 1 with
  | 0 -> raise Wizard_quit
  | _ -> Bytes.get buf 0
  | exception Unix.Unix_error (Unix.EINTR, _, _) -> raise Wizard_quit

(* Arrow-key prompt rendering, following wizard/prompt.rs
   (Effect CLI prompts): hide cursor, ❯ pointer with underline
   primary title, paging arrows at 10 per page, ✔ … submitted
   line, beep on unhandled keys, Esc/Ctrl-C/Ctrl-D quit.
   Colors only when stdout is a terminal and NO_COLOR is unset
   or empty. Keys are read even from a pipe (no line-input
   fallback), as in the original. *)
let wizard_colors () =
  Unix.isatty Unix.stdout
  &&
  match Sys.getenv_opt "NO_COLOR" with
  | None | Some "" -> true
  | Some _ -> false

let wizard_annotate text styles =
  if wizard_colors () then String.concat "" styles ^ text ^ "\027[0m"
  else text

let wizard_bold = "\027[1m"
let wizard_italic = "\027[3m"
let wizard_underline = "\027[4m"
let wizard_red = "\027[31m"
let wizard_green = "\027[32m"
let wizard_magenta = "\027[35m"
let wizard_white = "\027[37m"
let wizard_muted = "\027[90m"
let wizard_primary = "\027[96m"

let wizard_write text =
  Printf.printf "%s%!" text

let wizard_columns () =
  match Notty_unix.winsize Unix.stdout with
  | Some (width, _) -> width
  | None -> 0

(* JavaScript string length, in UTF-16 units. *)
let wizard_utf16_length text =
  let rec go i acc =
    if i >= String.length text then acc
    else
      let lead = Char.code text.[i] in
      let size, units =
        if lead < 0x80 then (1, 1)
        else if lead >= 0xF0 then (4, 2)
        else if lead >= 0xE0 then (3, 1)
        else if lead >= 0xC0 then (2, 1)
        else (1, 1)
      in
      go (i + size) (acc + units)
  in
  go 0 0

let wizard_render_prompt ~value ~message ~leading ~trailing ~plain =
  let lines =
    String.split_on_char '\n' message
    |> List.map (fun line ->
           let line =
             if
               String.length line > 0
               && line.[String.length line - 1] = '\r'
             then String.sub line 0 (String.length line - 1)
             else line
           in
           if plain then line else wizard_annotate line [ wizard_bold ])
  in
  let output = if leading = "" then "" else leading ^ " " in
  let output = output ^ String.concat "\n" lines in
  let output =
    if trailing <> "" then output ^ " " ^ trailing else output
  in
  if value <> "" then output ^ " " ^ value
  else if trailing <> "" then output ^ " "
  else output

let wizard_symbol symbol styles =
  if symbol = "" then "" else wizard_annotate symbol styles

let wizard_active_symbols () =
  ( wizard_symbol "?" [ wizard_primary ],
    wizard_symbol "›" [ wizard_muted ] )

let wizard_submitted_symbols () =
  ( wizard_symbol "✔" [ wizard_green ],
    wizard_symbol "…" [ wizard_muted ] )

let wizard_erase_lines rows =
  let buf = Buffer.create 32 in
  for index = 0 to rows - 1 do
    Buffer.add_string buf "\027[2K";
    if index + 1 < rows then Buffer.add_string buf "\027[1A"
  done;
  if rows > 0 then Buffer.add_string buf "\027[G";
  Buffer.contents buf

let wizard_erase_text text columns =
  if columns = 0 then "\027[2K\027[1G"
  else
    let rows =
      String.split_on_char '\n' text
      |> List.fold_left
           (fun acc line ->
             acc + 1 + (max 0 (wizard_utf16_length line - 1) / columns))
           0
    in
    wizard_erase_lines rows

let wizard_entries_to_display cursor total max_per_page =
  let start =
    min (total - max_per_page) (cursor - (max_per_page / 2)) |> max 0
  in
  (start, min (start + max_per_page) total)

type wizard_key =
  | WUp
  | WDown
  | WLeft
  | WRight
  | WHome
  | WEnd
  | WDelete
  | WEnter
  | WTab
  | WBackspace
  | WCtrl_a
  | WCtrl_e
  | WCtrl_u
  | WChar of string
  | WOther

let wizard_read_key () =
  match wizard_read_char () with
  | '\003' | '\004' -> raise Wizard_quit
  | '\r' | '\n' -> WEnter
  | '\t' -> WTab
  | '\127' | '\008' -> WBackspace
  | '\001' -> WCtrl_a
  | '\005' -> WCtrl_e
  | '\021' -> WCtrl_u
  | '\027' -> (
      (* Esc alone quits; an escape sequence is an arrow etc.
         Sequences arrive in one read on a tty, so a short
         select separates them. *)
      match Platform.Process.select [ Unix.stdin ] [] [] 0.05 with
      | [], _, _ -> raise Wizard_quit
      | _ -> (
          match wizard_read_char () with
          | '[' -> (
              let rec params acc =
                match wizard_read_char () with
                | ('A' | 'B' | 'C' | 'D' | 'H' | 'F' | '~') as final ->
                    (acc, final)
                | c -> params (acc ^ String.make 1 c)
              in
              match params "" with
              | _, 'A' -> WUp
              | _, 'B' -> WDown
              | _, 'C' -> WRight
              | _, 'D' -> WLeft
              | _, 'H' -> WHome
              | _, 'F' -> WEnd
              | ("1" | "7"), '~' -> WHome
              | ("4" | "8"), '~' -> WEnd
              | "3", '~' -> WDelete
              | _ -> WOther)
          | 'O' -> (
              match wizard_read_char () with
              | 'A' -> WUp
              | 'B' -> WDown
              | 'C' -> WRight
              | 'D' -> WLeft
              | 'H' -> WHome
              | 'F' -> WEnd
              | _ -> WOther)
          | _ -> WOther)
      | exception Unix.Unix_error _ -> raise Wizard_quit)
  | c when Char.code c < 0x20 -> WOther
  | c ->
      let lead = Char.code c in
      let size =
        if lead >= 0xF0 then 3
        else if lead >= 0xE0 then 2
        else if lead >= 0xC0 then 1
        else 0
      in
      let buf = Buffer.create 4 in
      Buffer.add_char buf c;
      for _ = 1 to size do
        Buffer.add_char buf (wizard_read_char ())
      done;
      WChar (Buffer.contents buf)

(* Raw mode as Node setRawMode: no echo/canon/signals, CR kept. *)
let wizard_with_raw f =
  if not (Unix.isatty Unix.stdin) then
    Fun.protect ~finally:(fun () -> wizard_write "\027[?25h") f
  else
    let term_mode =
      Platform.Terminal.create Unix.stdin ~windows:Platform.Terminal.Raw_no_isig
        (fun saved ->
          {
            saved with
            Unix.c_icanon = false;
            c_echo = false;
            c_isig = false;
            c_icrnl = false;
            c_inlcr = false;
            c_igncr = false;
            c_ixon = false;
          })
    in
    Platform.Terminal.apply term_mode;
    Fun.protect
      ~finally:(fun () ->
        (try Platform.Terminal.restore term_mode with Unix.Unix_error _ -> ());
        wizard_write "\027[?25h")
      f

type ('state, 'output) wizard_action =
  | WBeep
  | WNext of 'state
  | WSubmit of 'output

(* runLoop: draw, read a key, clear + redraw, submit line. *)
let wizard_run_prompt ~initial ~frame ~submitted ~clear ~process =
  wizard_with_raw (fun () ->
      let state = ref initial in
      wizard_write (frame !state);
      let rec loop () =
        let key = wizard_read_key () in
        match process key !state with
        | WBeep ->
            wizard_write "\007";
            loop ()
        | WNext next ->
            let erase = clear !state (wizard_columns ()) in
            state := next;
            wizard_write (erase ^ frame !state);
            loop ()
        | WSubmit value ->
            let erase = clear !state (wizard_columns ()) in
            wizard_write (erase ^ submitted !state value);
            value
      in
      loop ())

let wizard_clear_of plain_text columns =
  wizard_erase_text plain_text columns ^ "\027[2K\027[G"

(* --- Select --- *)

let wizard_select_choices choices cursor plain =
  let total = List.length choices in
  let start, stop = wizard_entries_to_display cursor total 10 in
  let lines = ref [] in
  for index = stop - 1 downto start do
    let paging =
      if index = start && start > 0 then "↑"
      else if index + 1 = stop && stop < total then "↓"
      else " "
    in
    let selected = index = cursor in
    let prefix =
      if selected && plain then "❯" ^ paging
      else if selected then wizard_symbol "❯" [ wizard_primary ] ^ paging
      else paging ^ " "
    in
    let title, description = List.nth choices index in
    let title =
      if selected && not plain then
        wizard_annotate title [ wizard_underline; wizard_primary ]
      else title
    in
    let description =
      match description with
      | Some desc when selected ->
          let text = "- " ^ desc in
          if plain then text else wizard_annotate text [ wizard_muted ]
      | _ -> ""
    in
    lines := Printf.sprintf "%s%s %s" prefix title description :: !lines
  done;
  String.concat "\n" !lines

let wizard_select_frame message choices cursor =
  let leading, trailing = wizard_active_symbols () in
  "\027[?25l"
  ^ wizard_render_prompt ~value:"" ~message ~leading ~trailing
      ~plain:false
  ^ "\n" ^ wizard_select_choices choices cursor false

let wizard_select message choices =
  let total = List.length choices in
  wizard_run_prompt ~initial:0
      ~frame:(wizard_select_frame message choices)
      ~submitted:(fun cursor _ ->
        let leading, trailing = wizard_submitted_symbols () in
        wizard_render_prompt ~value:"" ~message ~leading ~trailing
          ~plain:false
        ^ " "
        ^ wizard_annotate (fst (List.nth choices cursor))
            [ wizard_white ]
        ^ "\n")
      ~clear:(fun cursor columns ->
        wizard_clear_of
          (wizard_render_prompt ~value:"" ~message ~leading:"?"
             ~trailing:"›" ~plain:true
          ^ "\n" ^ wizard_select_choices choices cursor true)
          columns)
      ~process:(fun key cursor ->
        match key with
        | WChar "k" | WUp ->
            WNext (if cursor = 0 then total - 1 else cursor - 1)
        | WChar "j" | WDown ->
            WNext (if cursor + 1 = total then 0 else cursor + 1)
        | WTab -> WNext ((cursor + 1) mod total)
        | WEnter -> WSubmit cursor
        | _ -> WBeep)

(* --- Confirm / Toggle --- *)

let wizard_confirm_frame message placeholders state =
  let leading, trailing = wizard_active_symbols () in
  let placeholder = if state then fst placeholders else snd placeholders in
  "\027[?25l"
  ^ wizard_render_prompt
      ~value:(wizard_annotate placeholder [ wizard_muted ])
      ~message ~leading ~trailing ~plain:false

let wizard_confirm_gen message labels placeholders =
  wizard_run_prompt ~initial:false
      ~frame:(wizard_confirm_frame message placeholders)
      ~submitted:(fun _ value ->
        let leading, trailing = wizard_submitted_symbols () in
        wizard_render_prompt
          ~value:(if value then fst labels else snd labels)
          ~message ~leading ~trailing ~plain:false
        ^ "\n")
      ~clear:(fun state columns ->
        wizard_clear_of
          (wizard_render_prompt
             ~value:(if state then fst placeholders else snd placeholders)
             ~message ~leading:"?" ~trailing:"›" ~plain:true)
          columns)
      ~process:(fun key state ->
        match key with
        | WEnter -> WSubmit state
        | WChar text ->
            let value = String.lowercase_ascii text in
            let starts c =
              String.length value > 0 && value.[0] = c
            in
            let ends c =
              String.length value > 0
              && value.[String.length value - 1] = c
            in
            if starts 'y' || ends 't' then WSubmit true
            else if starts 'n' || ends 'f' then WSubmit false
            else WBeep
        | _ -> WBeep)

let wizard_confirm message =
  wizard_confirm_gen message ("yes", "no") ("(Y/n)", "(y/N)")

let wizard_confirm_bool message =
  wizard_confirm_gen message ("true", "false") ("(T/f)", "(t/F)")

let wizard_toggle_text active inactive value submitted =
  let separator = wizard_symbol "/" [ wizard_muted ] in
  let selected =
    [ wizard_underline; if submitted then wizard_white else wizard_primary ]
  in
  let active, inactive =
    if value then (wizard_annotate active selected, inactive)
    else (active, wizard_annotate inactive selected)
  in
  Printf.sprintf "%s %s %s" active separator inactive

let wizard_toggle_frame message active inactive value =
  let leading, trailing = wizard_active_symbols () in
  "\027[?25l"
  ^ wizard_render_prompt
      ~value:(wizard_toggle_text active inactive value false)
      ~message ~leading ~trailing ~plain:false

let wizard_toggle message active inactive =
  wizard_run_prompt ~initial:true
      ~frame:(wizard_toggle_frame message active inactive)
      ~submitted:(fun state _ ->
        let leading, trailing = wizard_submitted_symbols () in
        wizard_render_prompt
          ~value:(wizard_toggle_text active inactive state true)
          ~message ~leading ~trailing ~plain:false
        ^ "\n")
      ~clear:(fun _ columns ->
        wizard_clear_of
          (wizard_render_prompt
             ~value:(Printf.sprintf "%s / %s" active inactive)
             ~message ~leading:"?" ~trailing:"›" ~plain:true)
          columns)
      ~process:(fun key _state ->
        match key with
        | WChar ("0" | "j") | WDelete | WRight | WDown -> WNext false
        | WChar ("1" | "k") | WLeft | WUp -> WNext true
        | WTab -> WNext (not _state)
        | WEnter -> WSubmit _state
        | _ -> WBeep)

(* --- Text / Int fields --- *)

type wizard_field = {
  wcursor : int;
  wvalue : string list;
  werror : string option;
}

let wizard_field_of_string value =
  let rec go i acc =
    if i >= String.length value then List.rev acc
    else
      let lead = Char.code value.[i] in
      let size =
        if lead >= 0xF0 then 4
        else if lead >= 0xE0 then 3
        else if lead >= 0xC0 then 2
        else 1
      in
      let size = min size (String.length value - i) in
      go (i + size) (String.sub value i size :: acc)
  in
  let chars = go 0 [] in
  { wcursor = List.length chars; wvalue = chars; werror = None }

let wizard_field_text field = String.concat "" field.wvalue

let wizard_render_error error plain =
  match error with
  | None -> ""
  | Some error ->
      if plain then "› " ^ error
      else
        "\027[s\n"
        ^ wizard_symbol "›" [ wizard_red ]
        ^ " "
        ^ wizard_annotate error [ wizard_italic; wizard_red ]
        ^ "\027[u"

let wizard_field_frame message field ~submitted =
  let leading, trailing =
    if submitted then wizard_submitted_symbols ()
    else wizard_active_symbols ()
  in
  let text = wizard_field_text field in
  let value =
    if text = "" then ""
    else if field.werror <> None && not submitted then
      wizard_annotate text [ wizard_red ]
    else if submitted then wizard_annotate text [ wizard_white ]
    else wizard_annotate text [ wizard_underline; wizard_primary ]
  in
  let output =
    wizard_render_prompt ~value ~message ~leading ~trailing
      ~plain:false
  in
  if submitted then output ^ "\n"
  else
    let offset = field.wcursor - List.length field.wvalue in
    let moved =
      if offset = 0 then ""
      else if offset > 0 then Printf.sprintf "\027[%dC" offset
      else Printf.sprintf "\027[%dD" (-offset)
    in
    output ^ wizard_render_error field.werror false ^ moved

let wizard_field_clear message field columns =
  let output =
    wizard_render_prompt ~value:(wizard_field_text field) ~message
      ~leading:"?" ~trailing:"›" ~plain:true
  in
  match field.werror with
  | None -> wizard_clear_of output columns
  | Some error ->
      let error_text = wizard_render_error (Some error) true in
      let lines =
        if columns = 0 then
          List.length (String.split_on_char '\n' error_text)
        else
          String.split_on_char '\n' error_text
          |> List.fold_left
               (fun acc line ->
                 acc
                 + max 1
                     ((wizard_utf16_length line + columns - 1)
                     / columns))
               0
      in
      Printf.sprintf "\027[%dB" lines
      ^ wizard_erase_text ("\n" ^ error_text) columns
      ^ wizard_erase_text output columns
      ^ "\027[2K\027[G"

let wizard_text message =
  wizard_run_prompt
      ~initial:(wizard_field_of_string "")
      ~frame:(fun field -> wizard_field_frame message field ~submitted:false)
      ~submitted:(fun field _ ->
        wizard_field_frame message field ~submitted:true)
      ~clear:(wizard_field_clear message)
      ~process:(fun key field ->
        let length = List.length field.wvalue in
        let at cursor = { field with wcursor = cursor; werror = None } in
        match key with
        | WCtrl_u -> WNext (wizard_field_of_string "")
        | WCtrl_a -> WNext (at 0)
        | WCtrl_e -> WNext (at length)
        | WBackspace ->
            if field.wcursor = 0 then WBeep
            else
              let rec remove i = function
                | [] -> []
                | _ :: rest when i = 0 -> rest
                | head :: rest -> head :: remove (i - 1) rest
              in
              WNext
                {
                  wcursor = field.wcursor - 1;
                  wvalue = remove (field.wcursor - 1) field.wvalue;
                  werror = None;
                }
        | WLeft ->
            if field.wcursor = 0 then WBeep
            else WNext (at (field.wcursor - 1))
        | WRight ->
            if field.wcursor >= length then WBeep
            else WNext (at (field.wcursor + 1))
        | WHome -> WNext (at 0)
        | WEnd -> WNext (at length)
        | WEnter -> WSubmit (wizard_field_text field)
        | WTab ->
            if field.wvalue = [] then WBeep else WNext (at length)
        | WChar text ->
            let before, after =
              let rec split i acc = function
                | rest when i = 0 -> (List.rev acc, rest)
                | head :: rest -> split (i - 1) (head :: acc) rest
                | [] -> (List.rev acc, [])
              in
              split field.wcursor [] field.wvalue
            in
            WNext
              {
                wcursor = field.wcursor + 1;
                wvalue = before @ [ text ] @ after;
                werror = None;
              }
        | _ -> WBeep)

(* JavaScript parseInt: optional sign, then leading digits. *)
let wizard_parse_int text =
  let text =
    let rec trim i =
      if i < String.length text && text.[i] = ' ' then trim (i + 1)
      else String.sub text i (String.length text - i)
    in
    trim 0
  in
  let sign, rest =
    if String.length text > 0 && text.[0] = '-' then
      ("-", String.sub text 1 (String.length text - 1))
    else if String.length text > 0 && text.[0] = '+' then
      ("", String.sub text 1 (String.length text - 1))
    else ("", text)
  in
  let rec digits i =
    if i < String.length rest && rest.[i] >= '0' && rest.[i] <= '9'
    then digits (i + 1)
    else i
  in
  let count = digits 0 in
  if count = 0 then None
  else int_of_string_opt (sign ^ String.sub rest 0 count)

let wizard_int ~message ~default ~min_value ~max_value =
  wizard_run_prompt
      ~initial:(wizard_field_of_string (string_of_int default))
      ~frame:(fun field -> wizard_field_frame message field ~submitted:false)
      ~submitted:(fun field _ ->
        wizard_field_frame message field ~submitted:true)
      ~clear:(wizard_field_clear message)
      ~process:(fun key field ->
        let text = wizard_field_text field in
        let with_text value =
          { (wizard_field_of_string value) with werror = None }
        in
        match key with
        | WCtrl_u -> WNext (wizard_field_of_string "")
        | WBackspace ->
            if text = "" then WBeep
            else
              WNext
                (with_text
                   (String.sub text 0 (String.length text - 1)))
        | WChar "k" | WUp ->
            WNext
              (with_text
                 (string_of_int
                    (match text with
                    | "" | "-" -> 1
                    | _ ->
                        Option.value (wizard_parse_int text) ~default:0
                        + 1)))
        | WChar "j" | WDown ->
            WNext
              (with_text
                 (string_of_int
                    (match text with
                    | "" | "-" -> -1
                    | _ ->
                        Option.value (wizard_parse_int text) ~default:0
                        - 1)))
        | WEnter -> (
            match wizard_parse_int text with
            | None ->
                WNext
                  { field with werror = Some "Must provide an integer value" }
            | Some value when value < min_value ->
                WNext
                  {
                    field with
                    werror =
                      Some
                        (Printf.sprintf
                           "%d must be greater than or equal to %d"
                           value min_value);
                  }
            | Some value
              when Option.value max_value ~default:max_int < value ->
                WNext
                  {
                    field with
                    werror =
                      Some
                        (Printf.sprintf
                           "%d must be less than or equal to %d" value
                           (Option.value max_value ~default:0));
                  }
            | Some value -> WSubmit value)
        | WChar input ->
            if text = "" && input = "-" then WNext (with_text "-")
            else begin
              match wizard_parse_int (text ^ input) with
              | Some value -> WNext (with_text (string_of_int value))
              | None -> WBeep
            end
        | WLeft | WRight | WHome | WEnd | WDelete | WTab | WCtrl_a
        | WCtrl_e | WOther ->
            WBeep)

type wizard_param = {
  wname : string;
  wdesc : string;
  wflag : bool;
  wtype : string option;
  wchoices : string list;
  woptional : bool;
  wvariadic : bool;
}

let wizard_parse_help help =
  let section = ref "" in
  let flags = ref [] in
  let args = ref [] in
  let subs = ref [] in
  let description = ref "" in
  let lines = String.split_on_char '\n' help in
  let starts s prefix =
    String.length s >= String.length prefix
    && String.sub s 0 (String.length prefix) = prefix
  in
  let contains s sub =
    let n = String.length s and m = String.length sub in
    let rec go i = i + m <= n && (String.sub s i m = sub || go (i + 1)) in
    m = 0 || go 0
  in
  let choices_of desc typ =
    let from_choices =
      match String.index_opt desc '(' with
      | Some i when contains desc "(choices:" ->
          let j = i + String.length "(choices:" in
          let k =
            match String.index_from_opt desc j ')' with
            | Some k -> k
            | None -> String.length desc
          in
          String.split_on_char ',' (String.sub desc j (k - j))
          |> List.map String.trim
      | _ -> []
    in
    if from_choices <> [] then from_choices
    else
      match typ with
      | Some t when starts t "<" ->
          String.sub t 1 (String.length t - 2)
          |> String.split_on_char '|' |> List.map String.trim
      | _ -> []
  in
  List.iter
    (fun line ->
      let trimmed = String.trim line in
      if
        List.mem trimmed
          [ "DESCRIPTION"; "USAGE"; "ARGUMENTS"; "FLAGS"; "GLOBAL FLAGS";
            "SUBCOMMANDS" ]
      then section := trimmed
      else if starts line "  " && trimmed <> "" then begin
        (* split name part / description on 2+ spaces *)
        let rec find_gap i =
          if i + 1 >= String.length line then None
          else if line.[i] = ' ' && line.[i + 1] = ' ' && i > 2 then Some i
          else find_gap (i + 1)
        in
        let name_part, desc =
          match find_gap 2 with
          | Some i ->
              ( String.trim (String.sub line 0 i),
                String.trim
                  (String.sub line i (String.length line - i)) )
          | None -> (trimmed, "")
        in
        match !section with
        | "DESCRIPTION" -> if !description = "" then description := trimmed
        | "FLAGS" when starts name_part "--" ->
            let tokens = String.split_on_char ' ' name_part in
            let flag =
              match tokens with
              | first :: _ ->
                  let first =
                    match String.index_opt first ',' with
                    | Some i -> String.sub first 0 i
                    | None -> first
                  in
                  String.sub first 2 (String.length first - 2)
              | [] -> ""
            in
            let typ =
              tokens
              |> List.filter (fun t ->
                     not (starts t "--") && not (starts t "-")
                     && t <> ",")
              |> (function [] -> None | t :: _ -> Some t)
            in
            flags :=
              {
                wname = flag;
                wdesc = desc;
                wflag = true;
                wtype = typ;
                wchoices = choices_of desc typ;
                woptional = true;
                wvariadic = contains name_part "...";
              }
              :: !flags
        | "ARGUMENTS" ->
            let tokens = String.split_on_char ' ' name_part in
            (match tokens with
            | name :: rest ->
                let typ = match rest with t :: _ -> Some t | [] -> None in
                args :=
                  {
                    wname = name;
                    wdesc = desc;
                    wflag = false;
                    wtype = typ;
                    wchoices = choices_of desc typ;
                    woptional =
                      contains desc "(optional)" || contains name "...";
                    wvariadic = contains name "...";
                  }
                  :: !args
            | [] -> ())
        | "SUBCOMMANDS" ->
            let name =
              match String.split_on_char ' ' name_part with
              | first :: _ -> (
                  match String.index_opt first ',' with
                  | Some i -> String.sub first 0 i
                  | None -> first)
              | [] -> ""
            in
            if name <> "" then subs := (name, desc) :: !subs
        | _ -> ()
      end)
    lines;
  ( !description,
    List.rev !flags,
    List.rev !args,
    List.rev !subs )

let wizard_label param =
  let desc =
    let desc = String.trim param.wdesc in
    let strip_suffix_marker marker desc =
      let rec find i =
        if i + String.length marker > String.length desc then None
        else if String.sub desc i (String.length marker) = marker then
          Some i
        else find (i + 1)
      in
      match find 0 with
      | Some i -> String.trim (String.sub desc 0 i)
      | None -> desc
    in
    desc |> strip_suffix_marker " (choices:" |> strip_suffix_marker " (optional)"
  in
  let base =
    if param.wflag && desc <> "" && String.length desc <= 32 then desc
    else
      let words =
        String.split_on_char '-' param.wname
        |> List.concat_map (String.split_on_char '_')
        |> List.filter (fun w -> w <> "")
      in
      match words with
      | [] -> param.wname
      | first :: rest ->
          String.capitalize_ascii first
          ^ (if rest = [] then "" else " " ^ String.concat " " rest)
  in
  if param.wflag then Printf.sprintf "%s (--%s)" base param.wname else base

let wizard_shell_word arg =
  let plain =
    arg <> ""
    && String.for_all
         (fun c ->
           (c >= 'a' && c <= 'z')
           || (c >= 'A' && c <= 'Z')
           || (c >= '0' && c <= '9')
           || String.contains "_./:@%+=,-" c)
         arg
  in
  if plain then arg
  else "'" ^ String.concat "'\"'\"'" (String.split_on_char '\'' arg) ^ "'"

(* wrapCommand: shell words on lines of at most 88 columns,
   continued with a backslash. *)
let wizard_wrap_command line =
  let width = 88 in
  let first = "  $ " in
  let continuation = "    " in
  let lines = ref [] in
  let current = ref first in
  List.iter
    (fun arg ->
      let arg = wizard_shell_word arg in
      let separator =
        if !current = first || !current = continuation then "" else " "
      in
      if
        wizard_utf16_length !current + String.length separator
        + wizard_utf16_length arg
        > width
        && !current <> first
      then begin
        lines := (!current ^ " \\") :: !lines;
        current := continuation ^ arg
      end
      else current := !current ^ separator ^ arg)
    line;
  if !current <> first then lines := !current :: !lines;
  List.rev !lines

let wizard_log_command ?(color = wizard_magenta)
    ?(label_color = wizard_white) label line =
  let lines =
    wizard_annotate label [ wizard_bold; label_color ]
    :: List.map
         (fun wrapped -> wizard_annotate wrapped [ color ])
         (wizard_wrap_command line)
    @ [ "" ]
  in
  Printf.printf "%s\n%!" (String.concat "\n" lines)

let rec wizard_prompt_command ~help_for path line =
  let help = help_for path in
  let _desc, flags, args, subs = wizard_parse_help help in
  let section =
    match List.rev path with [] -> "ROOT" | name :: _ -> String.uppercase_ascii name
  in
  let prompt_param param =
    let label = wizard_label param in
    if param.woptional && not (wizard_confirm (Printf.sprintf "Set %s?" label))
    then begin
      print_newline ();
      []
    end
    else begin
      let count =
        if param.wvariadic then
          wizard_int ~message:(Printf.sprintf "%s count" label)
            ~default:0 ~min_value:0 ~max_value:None
        else 1
      in
      let values =
        List.init count (fun _ ->
            if param.wchoices <> [] then begin
              let index =
                wizard_select label
                  (List.map (fun c -> (c, None)) param.wchoices)
              in
              List.nth param.wchoices index
            end
            else if param.wflag && param.wtype = None then
              if wizard_confirm_bool label then "true" else "false"
            else wizard_text label)
      in
      print_newline ();
      if not param.wflag then values
      else if param.wtype = None then
        (* boolean flag: only emit when true *)
        if values = [ "true" ] then [ "--" ^ param.wname ] else []
      else
        List.concat_map
          (fun value ->
            if String.length value > 1 && value.[0] = '-' then
              [ Printf.sprintf "--%s=%s" param.wname value ]
            else [ "--" ^ param.wname; value ])
          values
    end
  in
  let line = ref line in
  if subs = [] && flags <> [] then begin
    Printf.printf "%s %s %s\n%!" (wizard_annotate (String.uppercase_ascii section) [ wizard_bold; wizard_primary ]) (wizard_annotate "·" [ wizard_muted ]) (wizard_annotate "FLAGS" [ wizard_bold; wizard_white ]);
    List.iter (fun p -> line := !line @ prompt_param p) flags;
    if args <> [] then wizard_log_command "Current command" !line
  end;
  if subs = [] && args <> [] then begin
    Printf.printf "%s %s %s\n%!" (wizard_annotate (String.uppercase_ascii section) [ wizard_bold; wizard_primary ]) (wizard_annotate "·" [ wizard_muted ]) (wizard_annotate "ARGUMENTS" [ wizard_bold; wizard_white ]);
    List.iter (fun p -> line := !line @ prompt_param p) args
  end;
  if subs <> [] then begin
    let index =
      wizard_select "Command"
        (List.map (fun (name, desc) -> (name, Some desc)) subs)
    in
    print_newline ();
    let child, _ = List.nth subs index in
    line := !line @ [ child ];
    wizard_log_command "Current command" !line;
    line := wizard_prompt_command ~help_for (path @ [ child ]) !line
  end;
  !line

let wizard_run ~help_for args =
  let path =
    (* Only a known command path selects the wizard spec; extra
       positionals stay in the built line (run --wizard extra
       still shows RUN). The update alias canonicalizes to
       upgrade for the section title. *)
    let positional =
      List.filter
        (fun arg -> not (String.length arg > 0 && arg.[0] = '-'))
        args
    in
    match positional with
    | [] -> []
    | first :: rest ->
        let first = if first = "update" then "upgrade" else first in
        if not (List.mem first known_commands) then []
        else if
          List.mem first
            [ "auth"; "session"; "service"; "mcp"; "plugin"; "debug";
              "machine" ]
        then
          match rest with
          | second :: _
            when List.mem second
                   [ "list"; "login"; "logout"; "export"; "import";
                     "switch"; "delete"; "add"; "auth"; "check"; "update";
                     "remove"; "paths"; "agents"; "config"; "heap-dump";
                     "start"; "restart"; "status"; "stop"; "get"; "set";
                     "unset" ] ->
              [ first; second ]
          | _ -> [ first ]
        else [ first ]
  in
  let base_args =
    List.filter
      (fun arg ->
        arg <> "--wizard"
        && not
             (String.length arg >= 9
             && String.sub arg 0 9 = "--wizard="))
      args
  in
  (* Header description is always the root command's, even for
     a subcommand wizard (verified against the original). *)
  let description, _, _, _ = wizard_parse_help root_help in
  Printf.printf "%s %s %s\n"
    (wizard_annotate "opencode" [ wizard_bold; wizard_primary ])
    (wizard_annotate ("v" ^ version) [ wizard_white ])
    (wizard_annotate "· Command wizard" [ wizard_bold; wizard_white ]);
  if description <> "" then Printf.printf "%s\n" description;
  Printf.printf "%s\n\n%!"
    (wizard_annotate
       "Build a command interactively. Press Ctrl+C to cancel."
       [ wizard_muted ]);
  try
    let line = "opencode" :: base_args in
    wizard_log_command "Current command" line;
    let line = wizard_prompt_command ~help_for path line in
    wizard_log_command ~color:wizard_primary ~label_color:wizard_green "Command ready" line;
    let run = wizard_toggle "Run this command?" "yes" "no" in
    print_newline ();
    if not run then 0
    else begin
      let argv = Array.of_list (Sys.executable_name :: List.tl line) in
      Platform.Process.exec_self argv
    end
  with Wizard_quit ->
    Printf.printf "\n%s\n%!" (wizard_annotate "Wizard cancelled." [ wizard_red ]);
    0

let dispatch_with_precheck dispatch args =
  let leading, unknowns, rest =
    scan_leading_flags
      ~value_flags:
        [ "--server"; "--log-level"; "--completions"; "--session"; "-s";
          "--prompt"; "-p" ]
      ~bool_flags:
        [ "--auto"; "--yolo"; "--dangerously-skip-permissions";
          "--continue"; "-c" ] args
  in
  let hoisted, effective =
    match rest with
    | command :: command_rest when List.mem command known_commands ->
        (true, command :: (leading @ command_rest))
    | _ -> (false, args)
  in
  let help = completions_help_for effective in
  let in_subcommand =
    hoisted
    || (match args with
       | command :: _ -> List.mem command known_commands
       | [] -> false)
  in
  let is_help_version_token arg =
    help_version_token `Help arg <> `No
    || help_version_token `Version arg <> `No
  in
  let rec missing_slot = function
    | [] | "--" :: _ -> None
    | flag :: next :: _
      when List.mem flag [ "--log-level"; "--completions" ]
           && is_help_version_token next ->
        Some flag
    | "--server" :: next :: _
      when in_subcommand && is_help_version_token next ->
        Some "--server"
    | _ :: rest -> missing_slot rest
  in
  let help_valid, help_invalid = scan_help_version `Help args in
  let version_valid, version_invalid = scan_help_version `Version args in
  let duplicate flag count =
    Printf.sprintf
      "Invalid value for flag %s: \"%d occurrences\". Expected: at most 1 \
       value"
      flag count
  in
  match missing_slot args with
  | Some flag ->
      error_exit help
        (if flag = "--completions" then Completions.missing_message
         else missing_value_message ~command:"opencode" flag)
  | None ->
      if help_valid + List.length help_invalid > 1 then
        error_exit help
          (duplicate "--help" (help_valid + List.length help_invalid))
      else if help_invalid <> [] then
        error_exit help (format_errors help_invalid)
      else if
        help_valid = 0
        && version_valid + List.length version_invalid > 1
      then
        error_exit help
          (duplicate "--version"
             (version_valid + List.length version_invalid))
      else if help_valid = 0 && version_invalid <> [] then
        error_exit help (format_errors version_invalid)
      else
        match completions_command effective with
        | Some code -> code
        | None when help_valid = 0 && version_valid = 0 -> (
            (* Wizard presence (even --wizard=false / --no-wizard)
               starts the builder, but its bool value and
               occurrence count are validated first; help/version
               above win over both. Tokens after [--] do not
               count. *)
            let wizard_tokens =
              let rec take acc = function
                | [] | "--" :: _ -> List.rev acc
                | arg :: rest ->
                    let name, _ = split_eq arg in
                    if name = "--wizard" || name = "--no-wizard" then
                      take (arg :: acc) rest
                    else take acc rest
              in
              take [] effective
            in
            match wizard_tokens with
            | [] ->
                if help_valid = 0 && version_valid = 1 then
                  print_version ()
                else if hoisted && unknowns <> [] && help_valid = 0 then
                  error_exit help
                    (format_errors
                       (List.map
                          (unrecognized_flag ~command:"opencode"
                             ~candidates:
                               [ "--auto"; "--continue"; "-c";
                                 "--session"; "-s"; "--prompt"; "-p" ])
                          unknowns))
                else dispatch effective
            | _ :: _ :: _ ->
                error_exit help
                  (duplicate "--wizard" (List.length wizard_tokens))
            | [ token ] -> (
                let name, inline = split_eq token in
                match (name, inline) with
                | "--no-wizard", Some value ->
                    error_exit help
                      (Printf.sprintf
                         "Invalid value for flag --wizard: %S. \
                          Expected: omit the value and use \
                          --no-wizard=%s by itself to set --wizard to \
                          false"
                         value value)
                | "--wizard", Some "" ->
                    error_exit help
                      (Printf.sprintf
                         "Missing value for flag --wizard. Expected %s"
                         bool_expected)
                | "--wizard", Some value
                  when bool_of_string_opt value = None ->
                    error_exit help
                      (Printf.sprintf
                         "Invalid value for flag --wizard: %S. \
                          Expected %s"
                         value bool_expected)
                | _ -> wizard_run ~help_for:completions_help_for effective))
        | None ->
            if help_valid = 0 && version_valid = 1 then print_version ()
            else if hoisted && unknowns <> [] && help_valid = 0 then
              error_exit help
                (format_errors
                   (List.map
                      (unrecognized_flag ~command:"opencode"
                         ~candidates:
                           [ "--auto"; "--continue"; "-c"; "--session";
                             "-s"; "--prompt"; "-p" ])
                      unknowns))
            else dispatch effective

(* --proxy (opencode-fast addition; original v2.5.1 has no such
   flag): stripped from argv before dispatch, like --mem. Help /
   version / completions never trigger the proxy flow. *)
let proxy_prepare argv =
  match Array.to_list argv with
  | [] -> Ok argv
  | a0 :: args -> (
      match Proxy_flag.extract args with
      | Error _ as e -> e
      | Ok (args, None) -> Ok (Array.of_list (a0 :: args))
      | Ok (args, Some mode) ->
          let rec informational = function
            | [] | "--" :: _ -> false
            | arg :: _
              when List.mem arg
                     [ "--help"; "-h"; "--version"; "-v";
                       "--completions" ]
                   || (String.length arg > 14
                       && String.sub arg 0 14 = "--completions=") ->
                true
            | _ :: rest -> informational rest
          in
          if informational args then Ok (Array.of_list (a0 :: args))
          else
            match Proxy_flag.apply mode with
            | Ok () -> Ok (Array.of_list (a0 :: args))
            | Error _ as e -> e)

let rec run argv =
  Printexc.record_backtrace true;
  (* --clean-codex (opencode-fast addition): back up legacy
     codex plugin state and exit; never starts the TUI/server. *)
  (match Array.to_list argv with
   | _ :: args
     when List.exists
            (fun arg -> arg = "--clean-codex")
            (let rec before_dashdash = function
               | [] | "--" :: _ -> []
               | arg :: rest -> arg :: before_dashdash rest
             in
             before_dashdash args) ->
       List.iter print_endline (Codex_clean.run ());
       exit 0
   | _ -> ());
  let argv =
    match proxy_prepare argv with
    | Ok argv -> argv
    | Error message ->
        prerr_endline message;
        exit 1
  in
  (* index.ts: keep local-service requests off any proxy (merge
     both NO_PROXY spellings, force loopback entries) and never
     leak the OSC 7577 resume token to children. *)
  let no_proxy =
    let seen = Hashtbl.create 16 in
    [ Sys.getenv_opt "NO_PROXY"; Sys.getenv_opt "no_proxy";
      Some "127.0.0.1,localhost,::1" ]
    |> List.concat_map (fun value ->
           String.split_on_char ',' (Option.value value ~default:"")
           |> List.map String.trim
           |> List.filter (fun entry ->
                  entry <> "" && not (Hashtbl.mem seen entry)
                  && (Hashtbl.add seen entry (); true)))
    |> String.concat ","
  in
  Unix.putenv "NO_PROXY" no_proxy;
  Unix.putenv "no_proxy" no_proxy;
  (try Pty.unsetenv "OSC7577_TOKEN" with _ -> ());
  (* cli/index.ts: an uncaught handler failure prints Cause.pretty
     (message + stack) to stderr and exits 1; interrupts only are
     quiet. Parse errors keep their ERROR block shape above. *)
  let guard f =
    try f ()
    with
    | Cli_exit code -> code
    | Sys.Break -> 130
    | Handler_pretty (kind, text) ->
        print_logs_failed
          (Printf.sprintf "Cause([%s(%s)])"
             (match kind with Fail -> "Fail" | Die -> "Die")
             text);
        prerr_endline text;
        1
    | Handler_error (kind, message, frames) ->
        print_logs_failed
          (Printf.sprintf "Cause([%s(Error: %s)])"
             (match kind with Fail -> "Fail" | Die -> "Die")
             message);
        prerr_endline
          (String.concat "\n"
             (("Error: " ^ message)
              :: List.map (fun frame -> "    " ^ frame) frames));
        1
    | exn ->
        let message =
          match exn with
          | Failure message -> message
          | Invalid_argument message -> message
          | _ -> Printexc.to_string exn
        in
        print_logs_failed
          (Printf.sprintf "Cause([Die(Error: %s)])" message);
        prerr_endline
          (Cli_wire.handler_error_pretty exn
             (Printexc.get_backtrace ()));
        1
  in
  (* Arm the startup dependency gate; a real startup command
     flushes it after argument parsing (flush_deps_gate). *)
  deps_gate_pending := true;
  (match Array.to_list argv with
   | _ :: args ->
       (* global.ts acquire creates the global directories on
          every start, including --help/--version. *)
       Platform.Paths.ensure_dirs (Platform.Paths.current ());
       (* Diagnostic log file (OPENCODE_DEBUG_LOG=1 or
          --log-level debug|all): path printed to stderr. *)
       Debug_log.init ~args ~version ();
       print_logs_start args
   | [] -> ());
  match Array.to_list argv with
  | [] -> 1
  | [ _ ] -> guard (fun () -> frontend_loop (root_command []))
  | _ :: args -> guard (fun () -> dispatch_with_precheck dispatch args)

and ocmini_run argv =
  (* ocmini binary entry: same full core flow as mini (system
     prompt, tools, network assembly, mcp, plugin, catalog),
     entered through the installed ocmini plugin frontend.
     Args are mini's flags. The entry ref is only ever set
     here; occ never sets it, so occ mini behavior is
     unchanged. *)
  plugin_frontend_entry := true;
  match Array.to_list argv with
  | [] -> 1
  | a0 :: args -> run (Array.of_list (a0 :: "mini" :: args))

and frontend_loop code =
  match !pending_frontend with
  | None -> code
  | Some (mode, session_id, _descriptor) ->
      pending_frontend := None;
      if mode <> "opencode" then
        prerr_endline (Lite_stub.unavailable "plugin frontends");
      frontend_loop (root_command [ "--session"; session_id ])

and dispatch = function
  | "run" :: rest -> run_command rest
  | "mini" :: rest -> mini_command rest
  | "auth" :: rest -> auth_command rest
  | "login" :: rest ->
      auth_login_command ~help:login_help ~command:"opencode login" rest
  | "models" :: rest -> models_command rest
  | "session" :: rest -> session_command rest
  | "debug" :: rest -> debug_command rest
  | "acp" :: rest -> acp_command rest
  | "stats" :: rest -> stats_command rest
  | "service" :: rest -> service_command rest
  | "serve" :: rest -> serve_command rest
  | "mcp" :: rest -> mcp_command rest
  | "plugin" :: rest -> plugin_command rest
  | ("upgrade" | "update") :: rest -> upgrade_command rest
  | "uninstall" :: rest -> uninstall_command rest
  | "api" :: rest -> api_command rest
  | "reload" :: rest -> reload_command rest
  | "machine" :: rest -> machine_command rest
  | "pair" :: rest -> pair_command rest
  | rest -> frontend_loop (root_command rest)