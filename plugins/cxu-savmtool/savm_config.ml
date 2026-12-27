(* cxu-savmtool config + category blocking: the thin part
   linked into cxu server/tui. No engine, no tree-sitter:
   off state must not change tool surface, startup or RSS.
   The execution engine lives in the separate cxu-savm
   executable, spawned on demand only when sa_vm_run is
   actually called. *)

(* ---------- small helpers ---------- *)

(* Null device spelling is platform-specific: opening
   "/dev/null" on native Windows fails (same caliber as
   lib/platform.ml devnull_path and swarm_common).  Only
   Win32 maps to NUL; Cygwin keeps POSIX paths.  Defined
   here (the thin config module savm_common includes) so
   the engine and the config parts share one spelling. *)
let devnull_path_for os_type =
  if os_type = "Win32" then "NUL" else "/dev/null"

let devnull_path = devnull_path_for Sys.os_type

let fields_of = function Json.Object fields -> fields | _ -> []
let get name json = List.assoc_opt name (fields_of json)

let get_string name json =
  match get name json with Some (Json.String s) -> Some s | _ -> None

let get_bool name json =
  match get name json with
  | Some (Json.Bool b) -> Some b
  | Some (Json.String s) -> (
      (* models sometimes send "true"/"false" strings;
         coerce instead of silently ignoring the flag *)
      match String.lowercase_ascii (String.trim s) with
      | "true" -> Some true
      | "false" -> Some false
      | _ -> None)
  | _ -> None

let get_int name json =
  match get name json with
  | Some (Json.Number n) -> (
      match int_of_string_opt n with
      | Some _ as value -> value
      | None ->
          (* JSON numbers may arrive as 30000.0 / 3e4 *)
          Option.map int_of_float (float_of_string_opt n))
  | Some (Json.String s) ->
      (* numeric strings coerce; anything else is None and
         rejected by input type validation in the engine *)
      let s = String.trim s in
      (match int_of_string_opt s with
       | Some _ as value -> value
       | None -> Option.map int_of_float (float_of_string_opt s))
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

(* resolve a write target through symlinks, including a
   dangling final link: writing through a symlinked config
   must update (or create) the target, never replace the
   link itself. Loop-capped; unresolvable loops fall back
   to the literal path so the write errors explicitly. *)
let resolve_write_path path =
  let rec go depth path =
    if depth > 40 then path
    else
      match try Some (Unix.lstat path) with _ -> None with
      | Some stat when stat.Unix.st_kind = Unix.S_LNK -> (
          match try Some (Unix.readlink path) with _ -> None with
          | Some target ->
              let target =
                if Filename.is_relative target then
                  Filename.concat (Filename.dirname path) target
                else target
              in
              go (depth + 1) target
          | None -> path)
      | _ -> path
  in
  go 0 path

(* atomic write: random O_EXCL temp in target dir + rename,
   same discipline as Cxu_common.write_file *)
let write_atomic ~perm path text =
  let path = resolve_write_path path in
  (* refuse to defeat a read-only file by rename-over: the
     caller must chmod first if overwriting is intended *)
  (match try Some (Unix.stat path) with _ -> None with
   | Some stat when stat.Unix.st_kind = Unix.S_DIR ->
       raise (Sys_error (path ^ " is a directory"))
   | Some stat
     when stat.Unix.st_kind = Unix.S_REG
          && stat.Unix.st_perm land 0o222 = 0 ->
       raise
         (Sys_error
            (path ^ " is read-only (no write permission bits); \
                     chmod it writable before overwriting"))
   | _ -> ());
  (* a parent component that is a regular file can never
     become a directory: say so instead of leaking the temp
     path of a doomed open *)
  let rec check_parent dir =
    if dir <> "" && dir <> "/" && dir <> "." then
      match try Some (Unix.stat dir) with _ -> None with
      | Some stat when stat.Unix.st_kind <> Unix.S_DIR ->
          raise (Sys_error (dir ^ " is not a directory"))
      | Some _ -> ()
      | None -> check_parent (Filename.dirname dir)
  in
  check_parent (Filename.dirname path);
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
    (* fs.entries is the web shape and wins when present;
       read/write arrays are our materialization of it, so a
       hand-edited read/write beside entries must not make
       the two views diverge *)
    fs_read =
      (match get "entries" fs with
       | Some (Json.Array items) ->
           List.filter_map
             (fun item ->
               match get_string "access" item with
               | Some ("read" | "write") -> get_string "path" item
               | _ -> None)
             items
       | _ -> (
           match get "read" fs with
           | Some (Json.Array _) -> get_strings "read" fs
           | _ -> default_config.fs_read));
    fs_write =
      (match get "entries" fs with
       | Some (Json.Array items) ->
           List.filter_map
             (fun item ->
               match get_string "access" item with
               | Some "write" -> get_string "path" item
               | _ -> None)
             items
       | _ -> (
           match get "write" fs with
           | Some (Json.Array _) -> get_strings "write" fs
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

(* a config is a small policy file; anything bigger is
   treated as corrupt instead of being read whole into
   memory on every plugin load / hook cache miss *)
let max_config_bytes = 8 * 1024 * 1024

(* known fields with the wrong type or an unknown enum
   value: config_of_json falls back to defaults for them,
   and save would silently rewrite (destroy) the original
   value, so flag corrupt -- status warns and save backs
   the original bytes up first. Fields save preserves
   verbatim (unknown keys, entries items, execution /
   contextSavings / accountability sections) are NOT
   flagged: flagging them would re-back-up on every save. *)
let config_shape_corrupt json =
  let section name =
    Option.value (get name json) ~default:(Json.Object [])
  in
  let fs = section "fs" in
  let http = section "http" in
  let env = section "env" in
  let process = section "process" in
  let tools = section "tools" in
  let bad_bool obj name =
    match get name obj with
    | None | Some (Json.Bool _) -> false
    | Some _ -> true
  in
  let bad_strings obj name =
    match get name obj with
    | None -> false
    | Some (Json.Array items) ->
        List.exists
          (function Json.String _ -> false | _ -> true)
          items
    | Some _ -> true
  in
  let bad_allow obj key_field =
    match get "allow" obj with
    | None -> false
    | Some (Json.Array items) ->
        List.exists
          (function
            | Json.String _ -> false
            | Json.Object _ as item -> get_string key_field item = None
            | _ -> true)
          items
    | Some _ -> true
  in
  let section_bad name =
    match get name json with
    | None | Some (Json.Object _) -> false
    | Some _ -> true
  in
  List.exists section_bad [ "fs"; "http"; "env"; "process"; "tools" ]
  || bad_bool json "enabled"
  || (match get "engine" json with
      | None | Some (Json.String ("native" | "vm")) -> false
      | Some _ -> true)
  || (match get "timeoutMs" json with
      | None -> false
      | Some (Json.Number _) -> (
          match get_int "timeoutMs" json with
          | Some ms -> ms <= 0 || ms > 3600000
          | None -> true)
      | Some _ -> true)
  || (match get "entries" fs with
      | None | Some (Json.Array _) -> false
      | Some _ -> true)
  || bad_strings fs "read" || bad_strings fs "write"
  || bad_strings fs "transfer"
  || (match get "delete" fs with
      | None
      | Some (Json.String ("move" | "rename" | "deny" | "delete")) ->
          false
      | Some _ -> true)
  || (match get "backupDir" fs with
      | None | Some (Json.String _) | Some Json.Null -> false
      | Some _ -> true)
  || bad_allow http "host" || bad_strings env "allow"
  || bad_bool process "spawn"
  || (match get "exec" process with
      | None -> false
      | Some (Json.Array items) ->
          List.exists
            (function
              | Json.String _ -> false
              | Json.Object _ as item -> get_string "path" item = None
              | _ -> true)
            items
      | Some _ -> true)
  || bad_bool tools "replaceRead" || bad_bool tools "replaceWrite"
  || bad_bool tools "replaceApplyPatch" || bad_bool tools "replaceExec"

(* (config, corrupt?) -- corrupt includes unparseable,
   non-object, unreadable, oversized, non-regular (a FIFO
   config must never hang plugin load), or known fields of
   the wrong shape; callers must surface it instead of
   silently failing open to defaults *)
let load_config_state () =
  let path = config_path () in
  match try Some (Unix.stat path) with _ -> None with
  | None ->
      (* missing (or dangling symlink): defaults, not corrupt *)
      (default_config, false)
  | Some stat ->
      if stat.Unix.st_kind <> Unix.S_REG then (default_config, true)
      else if stat.Unix.st_size > max_config_bytes then
        (default_config, true)
      else
        try
          let ic = open_in_bin path in
          let text =
            Fun.protect
              ~finally:(fun () -> close_in_noerr ic)
              (fun () ->
                let buf = Buffer.create 4096 in
                let chunk = Bytes.create 8192 in
                let rec go () =
                  if Buffer.length buf <= max_config_bytes then begin
                    let want =
                      min 8192 (max_config_bytes + 1 - Buffer.length buf)
                    in
                    let got = Stdlib.input ic chunk 0 want in
                    if got > 0 then begin
                      Buffer.add_subbytes buf chunk 0 got;
                      go ()
                    end
                  end
                in
                go ();
                Buffer.contents buf)
          in
          if String.length text > max_config_bytes then
            (default_config, true)
          else
            match Json.parse text with
            | Ok (Json.Object _ as json) ->
                (config_of_json json, config_shape_corrupt json)
            | Ok _ -> (default_config, true)
            | Error _ -> (default_config, true)
        with _ -> (default_config, true)

let load_config () = fst (load_config_state ())

(* chunked copy for the corrupt backup: the original may
   be oversized, never read it whole *)
let copy_file_chunked ~perm src dst =
  let dst = resolve_write_path dst in
  mkdir_p (Filename.dirname dst);
  let ic = open_in_bin src in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () ->
      let tmp, oc =
        Filename.open_temp_file ~mode:[ Open_wronly ]
          ~temp_dir:(Filename.dirname dst) ".cxu-savm-" ".tmp"
      in
      Fun.protect
        ~finally:(fun () ->
          (try close_out oc with Sys_error _ -> ());
          try Sys.remove tmp with Sys_error _ -> ())
        (fun () ->
          Unix.chmod tmp perm;
          let chunk = Bytes.create 65536 in
          let rec go () =
            match Stdlib.input ic chunk 0 65536 with
            | 0 -> ()
            | got ->
                output oc chunk 0 got;
                go ()
          in
          go ();
          flush oc;
          (try Unix.fsync (Unix.descr_of_out_channel oc) with _ -> ());
          close_out oc;
          Unix.rename tmp dst))

let save_config cfg =
  let path = config_path () in
  try
    (* a directory / FIFO / device at the config path (or
       through its symlink) is an explicit error, never a
       silent replace of the node *)
    (match
       try Some (Unix.stat (resolve_write_path path)) with _ -> None
     with
     | Some stat when stat.Unix.st_kind <> Unix.S_REG ->
         raise
           (Sys_error
              (path
              ^ ": not a regular file (refusing to overwrite)"))
     | _ -> ());
    (* never silently destroy a corrupt config: load falls
       back to defaults, so preserve the original bytes
       beside it before the first overwrite *)
    (match try Some (Unix.stat path) with _ -> None with
     | Some stat when stat.Unix.st_kind = Unix.S_REG ->
         let _, corrupt = load_config_state () in
         if corrupt then
           let backup =
             Printf.sprintf "%s.corrupt-%d-%d" path
               (int_of_float (Unix.gettimeofday ()))
               (Unix.getpid ())
           in
           copy_file_chunked ~perm:0o600 (resolve_write_path path) backup
     | _ -> ());
    write_atomic ~perm:0o600 path
      (Json.to_string_pretty (json_of_config cfg) ^ "\n");
    Ok ()
  with
  | Sys_error message ->
      Error ("cxu-savmtool: cannot save config " ^ path ^ ": " ^ message)
  | Unix.Unix_error (err, _, _) ->
      Error
        ("cxu-savmtool: cannot save config " ^ path ^ ": "
        ^ Unix.error_message err)

(* stat-keyed cache for the per-call hook path. The key
   includes inode + ctime, not just mtime+size: an
   in-place same-size edit with the mtime restored
   (cp -p, touch -r) must still be seen, or OFF would not
   apply immediately. *)
let cache :
    (string * int * float * float * int * config) option ref =
  ref None

let load_config_cached () =
  let path = config_path () in
  let key =
    try
      let stat = Unix.stat path in
      ( stat.Unix.st_ino,
        stat.Unix.st_mtime,
        stat.Unix.st_ctime,
        stat.Unix.st_size )
    with Unix.Unix_error _ -> (0, 0.0, 0.0, -1)
  in
  let ino, mtime, ctime, size = key in
  match !cache with
  | Some (seen_path, seen_ino, seen_mtime, seen_ctime, seen_size, cfg)
    when seen_path = path && seen_ino = ino && seen_mtime = mtime
         && seen_ctime = ctime && seen_size = size ->
      cfg
  | _ ->
      let cfg = load_config () in
      cache := Some (path, ino, mtime, ctime, size, cfg);
      cfg

(* Engine executable beside this plugin part; Win32 packages
   ship [cxu-savm.exe] (Windows only launches executables
   with their extension). *)
let engine_binary () =
  Filename.concat
    (Filename.dirname Sys.executable_name)
    (if Sys.os_type = "Win32" then "cxu-savm.exe" else "cxu-savm")

(* the engine must be a regular executable file; a present
   but non-executable path (or a directory) must not let
   the hook block native tools the model cannot replace *)
let engine_usable path =
  try
    let stat = Unix.stat path in
    stat.Unix.st_kind = Unix.S_REG
    &&
    try
      Unix.access path [ Unix.X_OK ];
      true
    with Unix.Unix_error _ -> false
  with Unix.Unix_error _ -> false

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

let block_message cfg category tool_name =
  let reason =
    if tool_name = "execute" then
      (* execute is blocked by ANY category replacement
         (its file/http extensions bypass the hook); name
         the switches that are actually on *)
      let on =
        List.filter_map
          (fun (switch, enabled) -> if enabled then Some switch else None)
          [
            ("replaceRead", cfg.replace_read);
            ("replaceWrite", cfg.replace_write);
            ("replaceApplyPatch", cfg.replace_apply_patch);
            ("replaceExec", cfg.replace_exec);
          ]
      in
      Printf.sprintf
        "SA-VM category replacement is on (%s), and execute's \
         file/http extensions would bypass it"
        (String.concat ", " on)
    else
      let switch =
        match category with
        | "read" -> "replaceRead"
        | "write" -> "replaceWrite"
        | "patch" -> "replaceApplyPatch"
        | "exec" -> "replaceExec"
        | other -> "replace" ^ String.capitalize_ascii other
      in
      Printf.sprintf "native %s tool '%s' is replaced by SA-VM (%s is on)"
        category tool_name switch
  in
  Printf.sprintf
    "cxu-savmtool: %s. Use the sa_vm_run tool instead (e.g. \
     action read_file/read_lines/grep_search/find_files for \
     reads, write_file/edit_file for writes, apply_patch for \
     patches, run_host for commands). Turn it off with \
     /cxu-savmtool off or /cxu-savmtool-config."
    reason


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
    "add_import";
    "organize_imports";
    "rename_symbol";
    "apply_patch";
    "copy_file";
    "move_file";
    "move_file_with_imports";
    "extract_to_file";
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
    "analyze_scope";
  ]

(* tool definition advertised to the model when enabled *)
let tool_description =
  "Preferred for single-task file, process and AST work: run \
   operations through the cxu SA-VM tool (OCaml engine). \
   Multi-task parallel work goes through the swarm tool \
   first when present; each swarm worker then prefers this \
   tool inside its worktree. Pass action + path: read_file, \
   read_lines (start_line/end_line), read_file_tail, \
   read_many (paths/files), list_dir, find_files (pattern), \
   grep_search (query), file_info, count_lines, exists, \
   write_file (content), edit_file (old_text/new_text, unique \
   unless replace_all), add_import/insert_import (statement, \
   or symbol+module with is_type; dry_run previews; merges \
   into an existing named import of the same module), \
   organize_imports/clean_unused_imports/sort_imports \
   (sort/remove_unused/merge_duplicates default true; \
   dry_run previews; JS/TS files only), \
   rename_symbol (symbol/old_name + new_name; path, dir or \
   candidate_files/files scope; dry_run previews; conflict \
   when new_name is already defined), \
   apply_patch (unified diff or *** \
   Begin Patch), copy_file/move_file (from/to), \
   move_file_with_imports (from/to or path/destination; \
   moves one regular file and rewrites relative JS/TS \
   import/export-from/require/dynamic-import specifiers \
   that resolve to it plus its own relative specifiers; \
   dry_run previews), \
   extract_to_file (from/to or path/destination, \
   start_line/end_line 1-based inclusive; removes that \
   line range from the source into the destination, \
   append/overwrite for an existing destination, \
   copy=true keeps the source; dry_run previews), \
   delete_file, ensure_dir, run_host (exe+args or argv, \
   timeout_ms, head_lines/tail_lines/max_bytes truncation), \
   http_fetch (url, method, headers, body), \
   git_status/git_diff (staged, path)/git_log (count), \
   file_outline (AST symbols), find_definition (symbol), \
   find_references (symbol), find_implementations (symbol), \
   analyze_scope (path, optional symbol and/or 1-based line; \
   scope tree with direct declarations, enclosing chain, \
   symbol definition + references in the file), \
   workspace_outline/repo_map. Or parallel: \
   [ {action,...}, ... ] for a batch (max 32), executed \
   concurrently by default (thread pool, concurrency \
   1-32, default 8; mode=serial or concurrency=1 for \
   serial execution; results keep input order, same-path \
   writes serialize). Unimplemented \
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
            ("line", Json.Object [ ("type", Json.String "integer") ]);
            ("statement", Json.Object [ ("type", Json.String "string") ]);
            ("module", Json.Object [ ("type", Json.String "string") ]);
            ("is_type", Json.Object [ ("type", Json.String "boolean") ]);
            ("dry_run", Json.Object [ ("type", Json.String "boolean") ]);
            ("sort", Json.Object [ ("type", Json.String "boolean") ]);
            ( "remove_unused",
              Json.Object [ ("type", Json.String "boolean") ] );
            ( "merge_duplicates",
              Json.Object [ ("type", Json.String "boolean") ] );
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
          defaults (next save backs up the original bytes, or \
          refuses a non-regular config path)";
       ]
     else [])
  @
  let binary = engine_binary () in
  if engine_usable binary then []
  else
    [
      "WARNING: cxu-savm engine executable missing or not \
       executable beside this plugin (" ^ binary
      ^ "); sa_vm_run cannot execute and native tools stay open";
    ]
