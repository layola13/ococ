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
  | Some (Json.Number n) -> int_of_string_opt n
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
      close_out oc;
      Unix.rename tmp path;
      try Unix.chmod path perm with Unix.Unix_error _ -> ())

(* ---------- config (SaVmPolicyConfig shape) ---------- *)

type config = {
  enabled : bool;
  engine : string;
  timeout_ms : int;
  fs_read : string list;
  fs_write : string list;
  fs_transfer : string list;
  fs_delete : string; (* "move" | "delete" | "deny" *)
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
    engine = "vm";
    timeout_ms = 30000;
    fs_read = [ "." ];
    fs_write = [ "." ];
    fs_transfer = [ "." ];
    fs_delete = "move";
    backup_dir = Some "${PROJECT}/.codex-ultra/vm-trash";
    http_allow = [];
    env_allow = [];
    process_spawn = false;
    process_exec = [];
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
      Option.value (get_string "engine" json) ~default:default_config.engine;
    timeout_ms =
      Option.value (get_int "timeoutMs" json)
        ~default:default_config.timeout_ms;
    fs_read = strings_or "read" fs default_config.fs_read;
    fs_write = strings_or "write" fs default_config.fs_write;
    fs_transfer = strings_or "transfer" fs default_config.fs_transfer;
    fs_delete =
      Option.value (get_string "delete" fs) ~default:default_config.fs_delete;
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
       | _ -> []);
    env_allow = get_strings "allow" env;
    process_spawn =
      Option.value (get_bool "spawn" process) ~default:false;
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
       | _ -> []);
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
    Json.Array
      (List.map
         (fun path ->
           Json.Object
             [ ("path", Json.String path); ("access", Json.String "read") ])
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
  let http =
    merge_section raw "http"
      [
        ( "allow",
          Json.Array
            (List.map
               (fun host -> Json.Object [ ("host", Json.String host) ])
               cfg.http_allow) );
      ]
  in
  let env =
    merge_section raw "env" [ ("allow", strings_json cfg.env_allow) ]
  in
  let process =
    merge_section raw "process"
      [
        ("spawn", Json.Bool cfg.process_spawn);
        ( "exec",
          Json.Array
            (List.map
               (fun path -> Json.Object [ ("path", Json.String path) ])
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

let load_config () =
  let path = config_path () in
  if Sys.file_exists path then
    match Json.parse (read_whole path) with
    | Ok json -> config_of_json json
    | Error _ -> default_config
  else default_config

let save_config cfg =
  write_atomic ~perm:0o600 (config_path ())
    (Json.to_string_pretty (json_of_config cfg) ^ "\n")

(* mtime-cached load for the per-call hook path *)
let cache : (float * config) option ref = ref None

let load_config_cached () =
  let path = config_path () in
  let mtime =
    try (Unix.stat path).Unix.st_mtime with Unix.Unix_error _ -> 0.0
  in
  match !cache with
  | Some (seen, cfg) when seen = mtime -> cfg
  | _ ->
      let cfg = load_config () in
      cache := Some (mtime, cfg);
      cfg

(* ---------- native-tool category blocking (pure) ---------- *)

(* Actual opencode native tool names (lib/tool_wire.ml /
   lib/tool_loop.ml registry): read glob grep edit write
   patch shell question skill webfetch websearch execute.
   Category mapping follows vm.tools.* semantics. *)
let category_of_native_tool = function
  | "read" | "glob" | "grep" -> Some "read"
  | "write" | "edit" -> Some "write"
  | "patch" | "apply_patch" -> Some "patch"
  | "shell" | "bash" -> Some "exec"
  | _ -> None

let blocked_category cfg tool_name =
  if not cfg.enabled then None
  else
    match category_of_native_tool tool_name with
    | Some "read" when cfg.replace_read -> Some "read"
    | Some "write" when cfg.replace_write -> Some "write"
    | Some "patch" when cfg.replace_apply_patch -> Some "patch"
    | Some "exec" when cfg.replace_exec -> Some "exec"
    | _ -> None

let block_message category tool_name =
  Printf.sprintf
    "cxu-savmtool: native %s tool '%s' is replaced by the SA-VM \
     sandbox (replace%s is on). Use the sa_vm_run tool instead \
     (e.g. action read_file/read_lines/grep_search/find_files \
     for reads, write_file/edit_file for writes, apply_patch \
     for patches; host shell is blocked while replaceExec is \
     on). Turn it off with /cxu-savmtool off."
    category tool_name
    (String.capitalize_ascii category)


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
  "Run file operations inside the cxu SA-VM sandbox policy \
   (OCaml engine, no shell). Pass action + path: read_file, \
   read_lines (start_line/end_line), read_file_tail, \
   read_many (paths), list_dir, find_files (pattern), \
   grep_search (query), file_info, count_lines, exists, \
   write_file (content), edit_file (old_text/new_text, unique \
   unless replace_all), apply_patch (unified diff or *** \
   Begin Patch), copy_file/move_file (from/to), \
   delete_file, ensure_dir, run_host (exe+args or argv, \
   timeout, head/tail truncation), http_fetch (url), \
   git_status/git_diff/git_log. Or parallel: \
   [ {action,...}, ... ] for a batch. SLA source and the \
   remaining reference actions are not in batch 1 and \
   return an explicit error."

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
            ("parallel", Json.Object [ ("type", Json.String "array") ]);
          ] );
    ]

let status_lines cfg =
  let on_off b = if b then "on" else "off" in
  [
    "cxu-savmtool: " ^ on_off cfg.enabled;
    "engine: " ^ cfg.engine ^ " (OCaml, no Bun/TS)";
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
    "config: " ^ config_path ();
  ]
