(* cxu-savmtool config + category blocking: the thin part
   linked into cxu server/tui. No engine, no tree-sitter:
   off state must not change tool surface, startup or RSS.
   The execution engine lives in the separate cxu-savm
   executable, spawned on demand only when sa_vm_run is
   actually called. *)

(* ---------- small helpers ---------- *)

let fields_of = function Json.Object fields -> fields | _ -> []
let get name json = List.assoc_opt name (fields_of json)

let get_string name json =
  match get name json with Some (Json.String s) -> Some s | _ -> None

let get_bool name json =
  match get name json with Some (Json.Bool b) -> Some b | _ -> None

let get_int name json =
  match get name json with
  | Some (Json.Number n) -> (
      match int_of_string_opt n with
      | Some _ as value -> value
      | None ->
          (* JSON numbers may arrive as 30000.0 / 3e4 *)
          Option.map int_of_float (float_of_string_opt n))
  | _ -> None

let get_strings name json =
  match get name json with
  | Some (Json.Array items) ->
      List.filter_map (function Json.String s -> Some s | _ -> None) items
  | _ -> []

let starts_with prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let ends_with suffix s =
  String.length s >= String.length suffix
  && String.sub s (String.length s - String.length suffix)
       (String.length suffix)
     = suffix

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let split_lines text =
  (* keep no trailing empty line for a final newline *)
  let lines = String.split_on_char '\n' text in
  match List.rev lines with
  | "" :: rest -> List.rev rest
  | _ -> lines

let mkdir_p dir =
  let rec go path =
    if path <> "" && path <> "/" && path <> "."
       && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

let read_whole path =
  let ic = open_in_bin path in
  let buf = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buf ic 4096
     done
   with End_of_file -> ());
  close_in ic;
  Buffer.contents buf

(* atomic write: random O_EXCL temp in target dir + rename,
   same discipline as Cxu_common.write_file *)
let write_atomic ~perm path text =
  let path =
    (* writing through a symlinked config must update the
       target, not replace the link *)
    try Unix.realpath path with Unix.Unix_error _ -> path
  in
  mkdir_p (Filename.dirname path);
  let tmp, oc =
    Filename.open_temp_file ~mode:[ Open_wronly ]
      ~temp_dir:(Filename.dirname path) ".cxu-savm-" ".tmp"
  in
  Fun.protect
    ~finally:(fun () ->
      (try close_out oc with Sys_error _ -> ());
      try Sys.remove tmp with Sys_error _ -> ())
    (fun () ->
      Unix.chmod tmp perm;
      output_string oc text;
      flush oc;
      (try Unix.fsync (Unix.descr_of_out_channel oc) with _ -> ());
      close_out oc;
      Unix.rename tmp path;
      (try
         let dir_fd =
           Unix.openfile (Filename.dirname path) [ Unix.O_RDONLY ] 0
         in
         Fun.protect
           ~finally:(fun () -> Unix.close dir_fd)
           (fun () -> Unix.fsync dir_fd)
       with _ -> ());
      try Unix.chmod path perm with Unix.Unix_error _ -> ())

(* write preserving an existing file's permission bits
   (overwriting a script must not strip +x) *)
let write_preserving_perm path text =
  let perm =
    try (Unix.stat path).Unix.st_perm land 0o777 with _ -> 0o644
  in
  write_atomic ~perm path text

(* ---------- config (SaVmPolicyConfig shape) ---------- *)

type config = {
  enabled : bool;
  engine : string;
  timeout_ms : int;
  fs_read : string list;
  fs_write : string list;
  fs_transfer : string list;
  fs_delete : string; (* "move" | "rename" | "deny" | "delete" *)
  backup_dir : string option;
  http_allow : string list; (* hosts *)
  env_allow : string list;
  process_spawn : bool;
  process_exec : string list; (* allowed exe paths/names *)
  replace_read : bool;
  replace_write : bool;
  replace_apply_patch : bool;
  replace_exec : bool;
  raw : Json.t; (* preserved unknown/web fields *)
}

let default_config =
  {
    enabled = false;
    (* reference createDefaultSaVmPolicyConfig: engine
       "native" (native actions), permissive fs/http/env/
       process defaults; replace switches stay off per
       vm.tools.* locale (native tools open by default) *)
    engine = "native";
    timeout_ms = 30000;
    fs_read = [ "**" ];
    fs_write = [ "**" ];
    fs_transfer = [ "**" ];
    fs_delete = "move";
    backup_dir = Some "${PROJECT}/.codex-ultra/vm-trash/**";
    http_allow = [ "*" ];
    env_allow = [ "*" ];
    process_spawn = true;
    process_exec = [ "*" ];
    replace_read = false;
    replace_write = false;
    replace_apply_patch = false;
    replace_exec = false;
    raw = Json.Object [];
  }

(* own copy of the host config-dir resolution (same rules
   as the cxu plugin) so the savm modules stay movable to a
   standalone cxu-savmtool plugin without Cxu_common *)
let config_dir () =
  let env name =
    match Sys.getenv_opt name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  match env "OPENCODE_CONFIG_DIR" with
  | Some dir -> dir
  | None -> (
      match env "XDG_CONFIG_HOME" with
      | Some dir -> Filename.concat dir "opencode"
      | None ->
          if Sys.os_type = "Win32" then
            match env "APPDATA" with
            | Some dir -> Filename.concat dir "opencode"
            | None -> (
                match env "USERPROFILE" with
                | Some home ->
                    Filename.concat
                      (Filename.concat
                         (Filename.concat home "AppData")
                         "Roaming")
                      "opencode"
                | None -> (
                    match env "HOME" with
                    | Some home ->
                        Filename.concat
                          (Filename.concat home ".config")
                          "opencode"
                    | None -> ".config/opencode"))
          else
            match env "HOME" with
            | Some home ->
                Filename.concat
                  (Filename.concat home ".config")
                  "opencode"
            | None -> ".config/opencode")

let config_path () =
  match Sys.getenv_opt "CXU_SAVMTOOL_CONFIG" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "cxu-savmtool.json"

let config_of_json json =
  let fs = Option.value (get "fs" json) ~default:(Json.Object []) in
  let http = Option.value (get "http" json) ~default:(Json.Object []) in
  let env = Option.value (get "env" json) ~default:(Json.Object []) in
  let process =
    Option.value (get "process" json) ~default:(Json.Object [])
  in
  let tools = Option.value (get "tools" json) ~default:(Json.Object []) in
  let strings_or name obj fallback =
    match get name obj with
    | Some (Json.Array _) -> get_strings name obj
    | _ -> fallback
  in
  {
    enabled = Option.value (get_bool "enabled" json) ~default:false;
    engine =
      (match get_string "engine" json with
       | Some ("native" | "vm" as engine) -> engine
       | _ -> default_config.engine);
    timeout_ms =
      (match get_int "timeoutMs" json with
       | Some ms when ms > 0 -> min ms 3600000
       | _ -> default_config.timeout_ms);
    fs_read =
      (match get "read" fs with
       | Some (Json.Array _) -> get_strings "read" fs
       | _ -> (
           match get "entries" fs with
           | Some (Json.Array items) ->
               List.filter_map
                 (fun item ->
                   match get_string "access" item with
                   | Some ("read" | "write") -> get_string "path" item
                   | _ -> None)
                 items
           | _ -> default_config.fs_read));
    fs_write =
      (match get "write" fs with
       | Some (Json.Array _) -> get_strings "write" fs
       | _ -> (
           match get "entries" fs with
           | Some (Json.Array items) ->
               List.filter_map
                 (fun item ->
                   match get_string "access" item with
                   | Some "write" -> get_string "path" item
                   | _ -> None)
                 items
           | _ -> default_config.fs_write));
    fs_transfer = strings_or "transfer" fs default_config.fs_transfer;
    fs_delete =
      (match get_string "delete" fs with
       | Some ("move" | "rename" | "deny" | "delete" as mode) -> mode
       | _ -> default_config.fs_delete);
    backup_dir =
      (match get "backupDir" fs with
       | Some (Json.String s) -> Some s
       | Some Json.Null -> None
       | _ -> default_config.backup_dir);
    http_allow =
      (match get "allow" http with
       | Some (Json.Array items) ->
           List.filter_map
             (fun item ->
               match item with
               | Json.String host -> Some host
               | Json.Object _ -> get_string "host" item
               | _ -> None)
             items
       | _ -> default_config.http_allow);
    env_allow =
      (match get "allow" env with
       | Some (Json.Array _) -> get_strings "allow" env
       | _ -> default_config.env_allow);
    process_spawn =
      Option.value (get_bool "spawn" process)
        ~default:default_config.process_spawn;
    process_exec =
      (match get "exec" process with
       | Some (Json.Array items) ->
           List.filter_map
             (fun item ->
               match item with
               | Json.String path -> Some path
               | Json.Object _ -> get_string "path" item
               | _ -> None)
             items
       | _ -> default_config.process_exec);
    replace_read =
      Option.value (get_bool "replaceRead" tools) ~default:false;
    replace_write =
      Option.value (get_bool "replaceWrite" tools) ~default:false;
    replace_apply_patch =
      Option.value (get_bool "replaceApplyPatch" tools) ~default:false;
    replace_exec =
      Option.value (get_bool "replaceExec" tools) ~default:false;
    raw = json;
  }

let set_field name value fields =
  (name, value) :: List.remove_assoc name fields

let merge_section raw name updates =
  let base =
    match List.assoc_opt name raw with
    | Some (Json.Object fields) -> fields
    | _ -> []
  in
  Json.Object
    (List.fold_left (fun acc (k, v) -> set_field k v acc) base updates)

let strings_json items =
  Json.Array (List.map (fun s -> Json.String s) items)

let json_of_config cfg =
  let raw = fields_of cfg.raw in
  let entries =
    (* panel never edits fs: keep web entries verbatim
       (deny/transfer/custom access kinds survive) *)
    match get "entries" (Option.value (get "fs" cfg.raw) ~default:Json.Null) with
    | Some (Json.Array _ as raw_entries) -> raw_entries
    | _ ->
        Json.Array
          (List.map
             (fun path ->
               Json.Object
                 [
                   ("path", Json.String path);
                   ("access", Json.String "read");
                 ])
             cfg.fs_read
          @ List.map
              (fun path ->
                Json.Object
                  [
                    ("path", Json.String path);
                    ("access", Json.String "write");
                  ])
              cfg.fs_write)
  in
  let fs =
    merge_section raw "fs"
      [
        ("entries", entries);
        ("read", strings_json cfg.fs_read);
        ("write", strings_json cfg.fs_write);
        ("transfer", strings_json cfg.fs_transfer);
        ("delete", Json.String cfg.fs_delete);
        ( "backupDir",
          match cfg.backup_dir with
          | Some dir -> Json.String dir
          | None -> Json.Null );
      ]
  in
  let preserve_objects section key_field values =
    match get "allow" (Option.value (get section cfg.raw) ~default:Json.Null) with
    | Some (Json.Array items as raw_items)
      when List.filter_map (fun item -> get_string key_field item) items
           = values ->
        raw_items
    | _ ->
        Json.Array
          (List.map
             (fun value -> Json.Object [ (key_field, Json.String value) ])
             values)
  in
  let http =
    merge_section raw "http"
      [ ("allow", preserve_objects "http" "host" cfg.http_allow) ]
  in
  let env =
    merge_section raw "env" [ ("allow", strings_json cfg.env_allow) ]
  in
  let process =
    merge_section raw "process"
      [
        ("spawn", Json.Bool cfg.process_spawn);
        ( "exec",
          match
            get "exec"
              (Option.value (get "process" cfg.raw) ~default:Json.Null)
          with
          | Some (Json.Array items as raw_items)
            when List.filter_map
                   (fun item ->
                     match item with
                     | Json.String path -> Some path
                     | _ -> get_string "path" item)
                   items
                 = cfg.process_exec ->
              raw_items
          | _ ->
              Json.Array
                (List.map
                   (fun path ->
                     Json.Object [ ("path", Json.String path) ])
                   cfg.process_exec) );
      ]
  in
  let tools =
    merge_section raw "tools"
      [
        ("replaceRead", Json.Bool cfg.replace_read);
        ("replaceWrite", Json.Bool cfg.replace_write);
        ("replaceApplyPatch", Json.Bool cfg.replace_apply_patch);
        ("replaceExec", Json.Bool cfg.replace_exec);
      ]
  in
  (* sections the web config carries; preserved from raw when
     present, materialized with reference defaults when absent
     so the file is recognizable to the web UI *)
  let section_or name default =
    match List.assoc_opt name raw with
    | Some value -> value
    | None -> default
  in
  let execution =
    section_or "execution"
      (Json.Object
         [ ("javascript", Json.Bool false); ("python", Json.Bool false) ])
  in
  let context_savings =
    section_or "contextSavings"
      (Json.Object
         [
           ("locateBeforeRead", Json.Bool false);
           ("grepCircuitBreaker", Json.Bool false);
           ("slimRunnerOutput", Json.Bool false);
           ("parallelBudget", Json.Bool false);
           ("parallelDeduplication", Json.Bool false);
           ("tieredSkillInjection", Json.Bool false);
           ("foldWaterfallEvents", Json.Bool false);
           ("foldHistoryReadSummaries", Json.Bool false);
         ])
  in
  let accountability =
    section_or "accountability"
      (Json.Object
         [
           ("enabled", Json.Bool false);
           ("autoPenalize", Json.Bool true);
           ("reputationThresholdRed", Json.Number "50");
           ("reputationThresholdYellow", Json.Number "80");
         ])
  in
  let fields =
    List.fold_left
      (fun acc (k, v) -> set_field k v acc)
      raw
      [
        ("enabled", Json.Bool cfg.enabled);
        ("engine", Json.String cfg.engine);
        ("timeoutMs", Json.Number (string_of_int cfg.timeout_ms));
        ("fs", fs);
        ("http", http);
        ("env", env);
        ("process", process);
        ("execution", execution);
        ("tools", tools);
        ("contextSavings", context_savings);
        ("accountability", accountability);
      ]
  in
  Json.Object fields

(* (config, corrupt?) -- corrupt includes unparseable,
   non-object, unreadable, or known sections of the wrong
   shape; callers must surface it instead of silently
   failing open to defaults *)
let load_config_state () =
  let path = config_path () in
  if not (Sys.file_exists path) then (default_config, false)
  else
    try
      match Json.parse (read_whole path) with
      | Ok (Json.Object _ as json) ->
          let section_bad name =
            match get name json with
            | None | Some (Json.Object _) -> false
            | Some _ -> true
          in
          let corrupt =
            List.exists section_bad
              [ "fs"; "http"; "env"; "process"; "tools"; "execution";
                "contextSavings"; "accountability" ]
          in
          (config_of_json json, corrupt)
      | Ok _ -> (default_config, true)
      | Error _ -> (default_config, true)
    with _ -> (default_config, true)

let load_config () = fst (load_config_state ())

let save_config cfg =
  let path = config_path () in
  (* never silently destroy a corrupt config: load falls
     back to defaults, so preserve the original bytes
     beside it before the first overwrite *)
  (if Sys.file_exists path then
     let _, corrupt = load_config_state () in
     if corrupt then
       let backup =
         Printf.sprintf "%s.corrupt-%d-%d" path
           (int_of_float (Unix.gettimeofday ()))
           (Unix.getpid ())
       in
       write_atomic ~perm:0o600 backup (read_whole path));
  write_atomic ~perm:0o600 path
    (Json.to_string_pretty (json_of_config cfg) ^ "\n")

(* mtime-cached load for the per-call hook path *)
let cache : (string * float * int * config) option ref = ref None

let load_config_cached () =
  let path = config_path () in
  let mtime, size =
    try
      let stat = Unix.stat path in
      (stat.Unix.st_mtime, stat.Unix.st_size)
    with Unix.Unix_error _ -> (0.0, -1)
  in
  match !cache with
  | Some (seen_path, seen_mtime, seen_size, cfg)
    when seen_path = path && seen_mtime = mtime && seen_size = size ->
      cfg
  | _ ->
      let cfg = load_config () in
      cache := Some (path, mtime, size, cfg);
      cfg

(* ---------- native-tool category blocking (pure) ---------- *)

(* Actual opencode native tool names (lib/tool_wire.ml /
   lib/tool_loop.ml registry): read glob grep edit write
   patch shell question skill webfetch websearch execute.
   Category mapping follows vm.tools.* semantics. *)
let category_of_native_tool = function
  | "read" | "glob" | "grep" | "skill" | "webfetch" | "websearch"
  | "opencode_artifact_read" | "opencode_session_read"
  | "opencode_session_search" | "opencode_read_mcp_resource"
  | "opencode_list_mcp_resources" ->
      Some "read"
  | "write" | "edit" | "opencode_artifact_create"
  | "opencode_artifact_update" | "opencode_artifact_delete"
  | "machine_copy" | "machine_move" | "generate_image"
  | "generate_video" ->
      Some "write"
  (* apply_patch/bash are not opencode native names; kept so
     same-named MCP/plugin tools are replaced too *)
  | "patch" | "apply_patch" -> Some "patch"
  | "shell" | "bash" -> Some "exec"
  | _ -> None

let blocked_category cfg tool_name =
  if not cfg.enabled then None
  else if
    (* codemode execute: inner tool calls hit this hook, but
       its file/http extensions do not, so any category
       replacement must block execute itself *)
    tool_name = "execute"
    && (cfg.replace_read || cfg.replace_write
       || cfg.replace_apply_patch || cfg.replace_exec)
  then Some "exec"
  else
    match category_of_native_tool tool_name with
    | Some "read" when cfg.replace_read -> Some "read"
    | Some "write" when cfg.replace_write -> Some "write"
    | Some "patch" when cfg.replace_apply_patch -> Some "patch"
    | Some "exec" when cfg.replace_exec -> Some "exec"
    | _ -> None

let block_message category tool_name =
  let switch =
    match category with
    | "read" -> "replaceRead"
    | "write" -> "replaceWrite"
    | "patch" -> "replaceApplyPatch"
    | "exec" -> "replaceExec"
    | other -> "replace" ^ String.capitalize_ascii other
  in
  Printf.sprintf
    "cxu-savmtool: native %s tool '%s' is replaced by SA-VM \
     (%s is on). Use the sa_vm_run tool instead (e.g. action \
     read_file/read_lines/grep_search/find_files for reads, \
     write_file/edit_file for writes, apply_patch for \
     patches, run_host for commands). Turn it off with \
     /cxu-savmtool off or /cxu-savmtool-config."
    category tool_name switch


let batch1_actions =
  [
    "read_file";
    "read_lines";
    "read_file_tail";
    "read_many";
    "list_dir";
    "find_files";
    "grep_search";
    "file_info";
    "count_lines";
    "exists";
    "write_file";
    "edit_file";
    "apply_patch";
    "copy_file";
    "move_file";
    "delete_file";
    "safe_delete";
    "ensure_dir";
    "mkdir";
    "run_host";
    "http_fetch";
    "git_status";
    "git_diff";
    "git_log";
    "file_outline";
    "find_definition";
    "find_references";
    "workspace_outline";
    "repo_map";
    "find_implementations";
  ]

(* tool definition advertised to the model when enabled *)
let tool_description =
  "Run file, process and AST operations through the cxu \
   SA-VM tool (OCaml engine). Pass action + path: read_file, \
   read_lines (start_line/end_line), read_file_tail, \
   read_many (paths/files), list_dir, find_files (pattern), \
   grep_search (query), file_info, count_lines, exists, \
   write_file (content), edit_file (old_text/new_text, unique \
   unless replace_all), apply_patch (unified diff or *** \
   Begin Patch), copy_file/move_file (from/to), \
   delete_file, ensure_dir, run_host (exe+args or argv, \
   timeout_ms, head_lines/tail_lines/max_bytes truncation), \
   http_fetch (url, method, headers, body), \
   git_status/git_diff (staged, path)/git_log (count), \
   file_outline (AST symbols), find_definition (symbol), \
   find_references (symbol), find_implementations (symbol), \
   workspace_outline/repo_map. Or parallel: \
   [ {action,...}, ... ] for a batch (max 32). Unimplemented \
   reference actions return an explicit error, never fake \
   success."

let tool_input_schema =
  Json.Object
    [
      ("type", Json.String "object");
      ("additionalProperties", Json.Bool true);
      ( "properties",
        Json.Object
          [
            ( "action",
              Json.Object
                [
                  ("type", Json.String "string");
                  ( "enum",
                    Json.Array
                      (List.map
                         (fun a -> Json.String a)
                         batch1_actions) );
                ] );
            ("path", Json.Object [ ("type", Json.String "string") ]);
            ("paths", Json.Object [ ("type", Json.String "array") ]);
            ("content", Json.Object [ ("type", Json.String "string") ]);
            ("patch", Json.Object [ ("type", Json.String "string") ]);
            ("old_text", Json.Object [ ("type", Json.String "string") ]);
            ("new_text", Json.Object [ ("type", Json.String "string") ]);
            ("replace_all", Json.Object [ ("type", Json.String "boolean") ]);
            ("from", Json.Object [ ("type", Json.String "string") ]);
            ("to", Json.Object [ ("type", Json.String "string") ]);
            ("dir", Json.Object [ ("type", Json.String "string") ]);
            ("query", Json.Object [ ("type", Json.String "string") ]);
            ("pattern", Json.Object [ ("type", Json.String "string") ]);
            ("start_line", Json.Object [ ("type", Json.String "integer") ]);
            ("end_line", Json.Object [ ("type", Json.String "integer") ]);
            ("max_results", Json.Object [ ("type", Json.String "integer") ]);
            ("max_bytes", Json.Object [ ("type", Json.String "integer") ]);
            ("file", Json.Object [ ("type", Json.String "string") ]);
            ("files", Json.Object [ ("type", Json.String "array") ]);
            ("symbol", Json.Object [ ("type", Json.String "string") ]);
            ("name", Json.Object [ ("type", Json.String "string") ]);
            ("url", Json.Object [ ("type", Json.String "string") ]);
            ("method", Json.Object [ ("type", Json.String "string") ]);
            ("headers", Json.Object [ ("type", Json.String "object") ]);
            ("body", Json.Object [ ("type", Json.String "string") ]);
            ("exe", Json.Object [ ("type", Json.String "string") ]);
            ("args", Json.Object [ ("type", Json.String "array") ]);
            ("argv", Json.Object [ ("type", Json.String "array") ]);
            ("command", Json.Object [ ("type", Json.String "array") ]);
            ("cwd", Json.Object [ ("type", Json.String "string") ]);
            ("env", Json.Object [ ("type", Json.String "object") ]);
            ("timeout_ms", Json.Object [ ("type", Json.String "integer") ]);
            ("head_lines", Json.Object [ ("type", Json.String "integer") ]);
            ("tail_lines", Json.Object [ ("type", Json.String "integer") ]);
            ("lines", Json.Object [ ("type", Json.String "integer") ]);
            ("include", Json.Object [ ("type", Json.String "string") ]);
            ("limit", Json.Object [ ("type", Json.String "integer") ]);
            ("offset", Json.Object [ ("type", Json.String "integer") ]);
            ("startLine", Json.Object [ ("type", Json.String "integer") ]);
            ("endLine", Json.Object [ ("type", Json.String "integer") ]);
            ("max_files", Json.Object [ ("type", Json.String "integer") ]);
            ("staged", Json.Object [ ("type", Json.String "boolean") ]);
            ("count", Json.Object [ ("type", Json.String "integer") ]);
            ("revision", Json.Object [ ("type", Json.String "string") ]);
            ("diff", Json.Object [ ("type", Json.String "string") ]);
            ("parallel", Json.Object [ ("type", Json.String "array") ]);
          ] );
    ]

let status_lines cfg =
  let _, corrupt = load_config_state () in
  let on_off b = if b then "on" else "off" in
  [
    "cxu-savmtool: " ^ on_off cfg.enabled;
    "engine: " ^ cfg.engine
    ^ " (round-trip only; execution is the OCaml engine)";
    "replaceRead: " ^ on_off cfg.replace_read;
    "replaceWrite: " ^ on_off cfg.replace_write;
    "replaceApplyPatch: " ^ on_off cfg.replace_apply_patch;
    "replaceExec: " ^ on_off cfg.replace_exec;
    "fs.read: " ^ String.concat ", " cfg.fs_read;
    "fs.write: " ^ String.concat ", " cfg.fs_write;
    "fs.delete: " ^ cfg.fs_delete;
    "backupDir: " ^ Option.value cfg.backup_dir ~default:"(none)";
    "http.allow: "
    ^ (if cfg.http_allow = [] then "(none)"
       else String.concat ", " cfg.http_allow);
    "process.spawn: " ^ on_off cfg.process_spawn;
    "process.exec: "
    ^ (if cfg.process_exec = [] then "(none)"
       else String.concat ", " cfg.process_exec);
    "timeoutMs: " ^ string_of_int cfg.timeout_ms;
    "policy enforcement: deferred (functional first; fs/http/\
     process fields round-trip only)";
    "config: " ^ config_path ();
  ]
  @ (if corrupt then
       [
         "WARNING: config file is corrupt/unreadable; showing \
          defaults, original bytes are backed up on next save";
       ]
     else [])
  @
  let binary =
    Filename.concat (Filename.dirname Sys.executable_name) "cxu-savm"
  in
  if Sys.file_exists binary then []
  else
    [
      "WARNING: cxu-savm engine executable not found beside this \
       plugin (" ^ binary ^ "); sa_vm_run cannot execute";
    ]
