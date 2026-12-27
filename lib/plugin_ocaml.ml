(* OCaml plugin processes (0.1.13: remove Bun/Node).

   A plugin is a compiled OCaml executable speaking the same
   NDJSON RPC of the original plugin API, so the hook/tool registration
   surface (Plugin_js.loaded, trigger_hook, call_tool, ...) is
   unchanged: only the process on the other end of the pipe
   differs. Server plugins answer {id, method, params} requests
   (load/hook/tool/command_execute/artifact_call/vcs_call/
   worktree_call/rpc_call/emit_event/dispose/ping) with
   {id, result|error} replies and may issue reverse requests
   {reverse_id, method, params}. TUI plugins emit a
   {type:"ready",...} line, then answer dispatch/slot_render/
   cleanup lines. See docs/PLUGIN-OCAML.md.

   Entry conventions: a directory plugin ships an executable
   [server] (server part) and/or [tui] (TUI part); [index] is
   accepted as the server entry. A standalone executable file
   in a plugin/ discovery directory is a server plugin. On
   native Windows (mingw, Sys.os_type = "Win32") the entries
   carry the [.exe] suffix ([server.exe] / [tui.exe]): Windows
   only launches executables with their extension, and
   [Unix.access X_OK] there only proves existence, so an
   extensionless sibling must never shadow the [.exe] entry
   (same caliber as sqrequest discovery). The plugin packages
   are platform-parameterized to match (package.sh
   <version> [platform]).

   Package identity: release tarballs carry a [VERSION] file
   (the package version, one line) and a [manifest.json]
   ({name, version, platform, server, tui}) at the plugin
   directory root, written by each plugin's package.sh from
   its <version> argument. Before this, the version existed
   only in the tarball filename and was lost on extraction.
   [read_version] is the host-side reader; a missing or empty
   VERSION (older packages) yields [None], never an error.

   JS/TS entries are never silently skipped and never spawn
   Bun/Node: they fail with an explicit migration error. There
   is no legacy JS runtime and no escape hatch. *)

(* Always false: kept only so the TUI plugin loader (a parallel
   line removing its own JS host) still compiles against this
   module; delete once that line lands. *)

let js_extensions =
  [ ".js"; ".mjs"; ".cjs"; ".jsx"; ".ts"; ".tsx"; ".mts"; ".cts" ]

let has_js_extension path =
  List.exists
    (fun suffix -> String.ends_with ~suffix (String.lowercase_ascii path))
    js_extensions

let is_executable_file path =
  try
    (Unix.stat path).Unix.st_kind = Unix.S_REG
    && (Unix.access path [ Unix.X_OK ]; true)
  with Unix.Unix_error _ -> false

type entry_kind =
  | Ocaml_executable
  | Js_entry
  | Ocaml_source
  | Other

let has_exe_suffix path =
  String.ends_with ~suffix:".exe" (String.lowercase_ascii path)

(* On Win32 only a [.exe] file can be launched (see the entry
   convention above), so an extensionless standalone file is
   [Other] there, not a spawnable OCaml executable. *)
let classify_for ~os_type path =
  if has_js_extension path then Js_entry
  else if String.ends_with ~suffix:".ml" path then Ocaml_source
  else if
    is_executable_file path && (os_type <> "Win32" || has_exe_suffix path)
  then Ocaml_executable
  else Other

let classify path = classify_for ~os_type:Sys.os_type path

let migration_error path =
  Printf.sprintf
    "JS/TS plugin %s is not supported: opencode-fast 0.1.13 removed \
     the Bun/Node plugin runtime. Migrate the plugin to OCaml: ship \
     a compiled OCaml executable named \"server\" (and/or \"tui\") in \
     the plugin directory speaking the NDJSON plugin protocol (see \
     docs/PLUGIN-OCAML.md)."
    path

(* TUI variant: there is no legacy JS host for TUI plugins, so
   no OPENCODE_PLUGIN_RUNTIME escape hatch is offered. *)
let tui_migration_error path =
  "JS/TS TUI plugin " ^ path
  ^ " is not supported: opencode-fast 0.1.13 removed the Bun/Node "
  ^ "plugin runtime. Migrate the plugin to OCaml: ship a compiled "
  ^ "OCaml executable named \"tui\" in the plugin directory speaking "
  ^ "the NDJSON TUI plugin protocol (see docs/PLUGIN-OCAML.md)."

let source_error path =
  Printf.sprintf
    "OCaml plugin source %s must be compiled first: build it with \
     ocamlopt/dune and ship the executable as \"server\" (and/or \
     \"tui\") in the plugin directory (see docs/PLUGIN-OCAML.md)."
    path

(* Directory entry resolution for OCaml plugins. The
   [~os_type] seam lets Linux tests pin the Win32 [.exe]
   caliber without a Windows runner: Win32 candidates are
   [base ^ ".exe"] only (an extensionless file there cannot
   be launched by CreateProcess and must not shadow the real
   entry); every other OS keeps the extensionless name. *)
let entry_suffix_for os_type = if os_type = "Win32" then ".exe" else ""

let entry_candidates_for ~os_type directory bases =
  List.map
    (fun base ->
      Filename.concat directory (base ^ entry_suffix_for os_type))
    bases

let resolve_entry_for ~os_type directory bases =
  List.find_map
    (fun candidate ->
      if is_executable_file candidate then Some candidate else None)
    (entry_candidates_for ~os_type directory bases)

let resolve_entry directory bases =
  resolve_entry_for ~os_type:Sys.os_type directory bases

let resolve_server_entry directory =
  resolve_entry directory [ "server"; "index"; "plugin" ]

let resolve_tui_entry directory = resolve_entry directory [ "tui" ]

(* Sibling executable shipped beside a plugin part (cxu
   [frontend], cxu-savmtool [cxu-savm]): same suffix caliber
   as the entries above. *)
let sibling_executable_for ~os_type directory base =
  Filename.concat directory (base ^ entry_suffix_for os_type)

let sibling_executable directory base =
  sibling_executable_for ~os_type:Sys.os_type directory base

(* Package version from <directory>/VERSION, trimmed.
   None when the file is missing, empty, or unreadable
   (packages built before VERSION was shipped). *)
let read_version directory =
  let path = Filename.concat directory "VERSION" in
  try
    let channel = open_in_bin path in
    let content =
      Fun.protect
        ~finally:(fun () -> close_in_noerr channel)
        (fun () -> really_input_string channel (in_channel_length channel))
    in
    let version = String.trim content in
    if version = "" then None else Some version
  with Sys_error _ | End_of_file -> None
