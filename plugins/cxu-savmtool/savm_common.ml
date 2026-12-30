(* cxu SA-VM tool (savmtool): OCaml re-implementation of the
   cxu web SA-VM broker semantics (codex-react-ui
   SaVmPolicyConfig / SaVmToolsConfig / sa_vm_run single
   tool). No Bun, no TS, no Node: the execution engine is
   this module, compiled into the separate cxu-savm engine executable
   of the independent cxu-savmtool plugin (cxu untouched).

   Batch 1 actions: read_file, read_lines, read_file_tail,
   read_many, list_dir, find_files, grep_search, file_info,
   count_lines, exists, write_file, edit_file, apply_patch,
   add_import/insert_import,
   organize_imports/clean_unused_imports/sort_imports,
   rename_symbol/symbol_rename,
   copy_file, move_file, move_file_with_imports,
   extract_to_file,
   delete_file/safe_delete, ensure_dir/mkdir, plus parallel
   batches and no-action alias sniffing. Every other
   reference action returns an
   explicit unimplemented error (never fake success); see
   README for the gap list.

   Functional features first (user 2026-12-25): security /
   sandbox-policy enforcement (fs allowlists, symlink escape,
   write backups, trash delete, http/exec/env allowlists,
   accountability) is DEFERRED -- config fields keep the
   SaVmPolicyConfig shape and round-trip, but nothing here
   enforces them yet. Writes write directly, delete deletes.

   Master switch + category switches default OFF: native
   opencode tools stay open and the model tool surface is
   unchanged (the server part only registers sa_vm_run
   when the config was enabled at plugin load). *)

include Savm_config

(* ---------- path policy ---------- *)

let expand_vars ~workspace path =
  let path =
    if starts_with "${PROJECT}/" path then
      Filename.concat workspace
        (String.sub path 11 (String.length path - 11))
    else if path = "${PROJECT}" then workspace
    else if starts_with "~/" path then
      match Sys.getenv_opt "HOME" with
      | Some home ->
          Filename.concat home (String.sub path 2 (String.length path - 2))
      | None -> path
    else path
  in
  (* strip a trailing /** glob tail: it means the tree *)
  if ends_with "/**" path then
    String.sub path 0 (String.length path - 3)
  else path

let absolutize ~workspace path =
  let path = expand_vars ~workspace path in
  if Filename.is_relative path then Filename.concat workspace path
  else path

(* lexical normalization of . and .. *)
let normalize path =
  let absolute = not (Filename.is_relative path) in
  let parts = String.split_on_char '/' path in
  let rec go acc = function
    | [] -> List.rev acc
    | "" :: rest | "." :: rest -> go acc rest
    | ".." :: rest -> (
        match acc with
        | _ :: tail -> go tail rest
        | [] -> go (if absolute then [] else [ ".." ]) rest)
    | part :: rest -> go (part :: acc) rest
  in
  let parts = go [] parts in
  (if absolute then "/" else "") ^ String.concat "/" parts

(* canonical form resolving symlinks on the existing prefix,
   so a symlink inside the workspace pointing out is caught *)
let canonical ~workspace path =
  let abs = normalize (absolutize ~workspace path) in
  let rec resolve path =
    if Sys.file_exists path || (try ignore (Unix.lstat path); true with _ -> false)
    then
      try Unix.realpath path
      with Unix.Unix_error _ -> path
    else
      let parent = Filename.dirname path in
      if parent = path then path
      else Filename.concat (resolve parent) (Filename.basename path)
  in
  normalize (resolve abs)

let under root path =
  path = root || starts_with (root ^ "/") path

let glob_match pattern path =
  (* * = within segment, ** = across segments; enough for
     policy entries like src/** or *.ml *)
  let rec go p s =
    match (p, s) with
    | [], [] -> true
    | '*' :: '*' :: rest, _ ->
        go rest s
        || (match s with [] -> false | _ :: tail -> go p tail)
    | '*' :: rest, c :: tail ->
        go rest s || (c <> '/' && go p tail)
    | '*' :: rest, [] -> go rest []
    | '?' :: rest, d :: tail -> d <> '/' && go rest tail
    | c :: rest, d :: tail -> c = d && go rest tail
    | _ -> false
  in
  let chars s = List.init (String.length s) (String.get s) in
  go (chars pattern) (chars path)

let path_allowed ~workspace entries target =
  let target = canonical ~workspace target in
  List.exists
    (fun entry ->
      if entry = "**" then true
      else if contains entry "*" then
        let pattern = normalize (absolutize ~workspace entry) in
        glob_match pattern target
        || under (canonical ~workspace entry) target
      else under (canonical ~workspace entry) target)
    entries

(* policy enforcement deferred: paths resolve against the
   workspace, no allowlist check in this batch *)
let check_read _cfg ~workspace:_ _path = Ok ()

let check_write _cfg ~workspace:_ _path = Ok ()

(* write backups deferred (functional first); delete
   move-to-trash below is delete semantics, not backup *)
let backup_file _cfg ~workspace:_ _path = Ok None

let trash_file cfg ~workspace abs =
  let dir =
    match cfg.backup_dir with
    | Some dir -> absolutize ~workspace dir
    | None -> Filename.concat workspace ".codex-ultra/vm-trash"
  in
  mkdir_p dir;
  let stamp =
    let tm = Unix.localtime (Unix.gettimeofday ()) in
    Printf.sprintf "%04d%02d%02d-%02d%02d%02d-%d" (tm.Unix.tm_year + 1900)
      (tm.Unix.tm_mon + 1) tm.Unix.tm_mday tm.Unix.tm_hour tm.Unix.tm_min
      tm.Unix.tm_sec (Unix.getpid ())
  in
  let dest =
    Filename.concat dir (stamp ^ "-" ^ Filename.basename abs)
  in
  let dest =
    if Sys.file_exists dest then dest ^ "-1" else dest
  in
  (try Unix.rename abs dest
   with Unix.Unix_error _ ->
     write_preserving_perm dest (read_whole abs);
     Sys.remove abs);
  dest

(* Cross-process write lock for existing regular files:
   concurrent edit_file calls on the same file used to all
   report success while silently losing each other's edits
   (read-modify-write race). POSIX fcntl locks via lockf;
   the locked fd is handed to the caller so reads go
   through it -- opening/closing the same file by path
   inside the critical section would drop the lock. New
   files have nothing to lose yet and are not locked. *)
let read_all_fd fd =
  ignore (Unix.lseek fd 0 Unix.SEEK_SET);
  let buf = Buffer.create 4096 in
  let chunk = Bytes.create 8192 in
  let rec go () =
    let got = Unix.read fd chunk 0 8192 in
    if got > 0 then begin
      Buffer.add_subbytes buf chunk 0 got;
      go ()
    end
  in
  go ();
  Buffer.contents buf

let with_write_locks abs_paths f =
  let paths =
    abs_paths
    |> List.filter (fun abs ->
           try (Unix.stat abs).Unix.st_kind = Unix.S_REG with _ -> false)
    |> List.sort_uniq String.compare
  in
  let fds = ref [] in
  let close_all () =
    List.iter (fun (_, fd) -> try Unix.close fd with _ -> ()) !fds
  in
  try
    List.iter
      (fun abs ->
        (* Writers replace the file by rename, so while we
           wait on the lock the path may come to point at a
           NEW inode: the lock we then acquire is on the
           stale unlinked inode and reading through it loses
           the other writer's edit. Verify inode identity
           after locking and retry on mismatch. *)
        let rec acquire attempts =
          if attempts <= 0 then
            raise
              (Sys_error (abs ^ ": cannot lock (file keeps changing)"));
          let fd =
            try Unix.openfile abs [ Unix.O_RDWR ] 0
            with Unix.Unix_error (err, _, _) ->
              raise
                (Sys_error
                   (abs ^ ": cannot open for writing ("
                   ^ Unix.error_message err ^ ")"))
          in
          Unix.lockf fd Unix.F_LOCK 0;
          match try Some (Unix.stat abs) with _ -> None with
          | None ->
              (* deleted/renamed away while waiting: no lock,
                 the caller's read/write reports it *)
              Unix.close fd;
              None
          | Some path_stat ->
              let fd_stat = Unix.fstat fd in
              if
                path_stat.Unix.st_ino = fd_stat.Unix.st_ino
                && path_stat.Unix.st_dev = fd_stat.Unix.st_dev
              then Some fd
              else begin
                Unix.close fd;
                acquire (attempts - 1)
              end
        in
        match acquire 100 with
        | Some fd -> fds := (abs, fd) :: !fds
        | None -> ())
      paths;
    Fun.protect ~finally:close_all (fun () -> f !fds)
  with exn ->
    close_all ();
    raise exn

(* ---------- action input alias sniffing ---------- *)

(* Reference expandSaVmActionInput: no-action write/edit/patch
   intents must not degrade to read_file; parallel may arrive
   as a JSON string. *)
(* read-file / readFile / READ_FILE all mean read_file *)
let normalize_action action =
  let action = String.trim action in
  let buf = Buffer.create (String.length action + 4) in
  String.iteri
    (fun i c ->
      if c = '-' || c = ' ' then Buffer.add_char buf '_'
      else if c >= 'A' && c <= 'Z' then begin
        (* camelCase boundary, but READ_FILE stays read_file:
           underscore only after lowercase/digit, or before
           the last capital of an acronym (HTTPFetch) *)
        let prev_lower_or_digit =
          i > 0
          && ((action.[i - 1] >= 'a' && action.[i - 1] <= 'z')
              || (action.[i - 1] >= '0' && action.[i - 1] <= '9'))
        in
        let acronym_tail =
          i > 0
          && action.[i - 1] >= 'A' && action.[i - 1] <= 'Z'
          && i + 1 < String.length action
          && action.[i + 1] >= 'a' && action.[i + 1] <= 'z'
        in
        if prev_lower_or_digit || acronym_tail then
          Buffer.add_char buf '_';
        Buffer.add_char buf (Char.lowercase_ascii c)
      end
      else Buffer.add_char buf c)
    action;
  Buffer.contents buf

let sniff_action input =
  match get_string "action" input with
  | Some action when String.trim action <> "" ->
      normalize_action action
  | _ -> (
      let has key = get key input <> None in
      let has_string keys =
        List.exists
          (fun key ->
            match get key input with
            | Some (Json.String _) -> true
            | _ -> false)
          keys
      in
      match get_string "path" input with
      | Some path when String.trim path <> "" && not (has "source") ->
          if
            has_string
              [ "old_text"; "oldText"; "old_string"; "oldString"; "old" ]
          then "edit_file"
          else if has_string [ "patch"; "diff" ] then "apply_patch"
          else if
            has "content"
            || List.exists has [ "contents"; "text"; "body"; "data" ]
          then "write_file"
          else "read_file"
      | _ -> "")

let first_string keys input =
  List.find_map (fun key -> get_string key input) keys

(* reference extractRawFilePath aliases + file:// decode *)
let pick_path input =
  match
    List.find_map
      (fun key ->
        match get_string key input with
        | Some path when path <> "" -> Some path
        | _ -> None)
      [
        "path";
        "file";
        "target";
        "filePath";
        "file_path";
        "targetFile";
        "target_file";
        "filename";
        "fileName";
        "AbsolutePath";
        "absolute_path";
        "uri";
      ]
  with
  | Some path when starts_with "file://" path ->
      Some (String.sub path 7 (String.length path - 7))
  | other -> other

let clamp_limit value ~default ~max =
  match value with
  | Some n when n > 0 -> min n max
  | Some _ -> default
  | None -> default

let get_int_any keys input =
  List.find_map (fun key -> get_int key input) keys

(* SaVmRunResult-compatible envelope: ok/kind/exitCode/
   stdout/stderr alongside action/output detail fields.
   Detail fields must never duplicate envelope keys (JSON
   parsers disagree on first-vs-last, e.g. file_info kind
   vs envelope kind): stdout/stderr detail values replace
   the envelope ones (run_host raw streams), a saVmEvents
   detail array replaces the empty envelope one
   (add_import import_added), other envelope keys in detail
   fields are dropped. Every result carries output +
   truncated so consumers see one shape. *)
let envelope_keys =
  [ "ok"; "kind"; "exitCode"; "action"; "stdout"; "stderr";
    "saVmEvents"; "saVmViolation" ]

let result_json ~action fields =
  let detail_string key =
    match List.assoc_opt key fields with
    | Some (Json.String text) -> Some text
    | _ -> None
  in
  let output = Option.value (detail_string "output") ~default:"" in
  let stdout = Option.value (detail_string "stdout") ~default:output in
  let stderr = Option.value (detail_string "stderr") ~default:"" in
  let events =
    match List.assoc_opt "saVmEvents" fields with
    | Some (Json.Array _ as events) -> events
    | _ -> Json.Array []
  in
  let fields =
    List.filter (fun (key, _) -> not (List.mem key envelope_keys)) fields
  in
  let fields =
    if List.mem_assoc "output" fields then fields
    else fields @ [ ("output", Json.String output) ]
  in
  let fields =
    if List.mem_assoc "truncated" fields then fields
    else fields @ [ ("truncated", Json.Bool false) ]
  in

  Json.Object
    ([
       ("ok", Json.Bool true);
       ("kind", Json.String "success");
       ("exitCode", Json.Number "0");
       ("action", Json.String action);
       ("stdout", Json.String stdout);
       ("stderr", Json.String stderr);
       ("saVmEvents", events);
       ("saVmViolation", Json.Null);
     ]
    @ fields)

(* full error envelope, same shape as success plus error;
   used for parallel/read_many inner failures. Top-level
   failures must NOT carry "error" through the server part
   unless they are real tool errors (server converts). *)
let error_result_json ~action message =
  Json.Object
    [
      ("ok", Json.Bool false);
      ("kind", Json.String "sa_error");
      ("exitCode", Json.Number "1");
      ("action", Json.String action);
      ("stdout", Json.String "");
      ("stderr", Json.String message);
      ("saVmEvents", Json.Array []);
      ("saVmViolation", Json.Null);
      ("output", Json.String "");
      ("truncated", Json.Bool false);
      ("error", Json.String message);
    ]

(* flip a result_json envelope to failure with a stderr
   summary (parallel/read_many partial failure, run_host
   crash/timeout, http >= 400): ok/kind/exitCode change,
   stderr is set only when the result has none of its own *)
let mark_failed ?stderr json kind exit_code =
  match json with
  | Json.Object fields ->
      Json.Object
        (List.map
           (fun (key, value) ->
             if key = "ok" then (key, Json.Bool false)
             else if key = "kind" then (key, Json.String kind)
             else if key = "exitCode" then
               (key, Json.Number (string_of_int exit_code))
             else if key = "stderr" then
               match (value, stderr) with
               | Json.String "", Some summary -> (key, Json.String summary)
               | _ -> (key, value)
             else (key, value))
           fields)
  | other -> other

(* uniform truncation marker in model-visible output text *)
let json_type_name = function
  | Json.Null -> "null"
  | Json.Bool _ -> "boolean"
  | Json.Number _ -> "number"
  | Json.String _ -> "string"
  | Json.Array _ -> "array"
  | Json.Object _ -> "object"

let truncation_marker shown total =
  Printf.sprintf "\n[... truncated: showing %d of %d ...]" shown total

let with_marker output truncated shown total =
  if truncated then output ^ truncation_marker shown total else output

(* dir argument shared by search/AST actions: empty means
   workspace root; a nonexistent dir is an explicit error,
   never a silent empty result *)
let pick_dir input =
  match
    List.find_map
      (fun key ->
        match get_string key input with
        | Some dir when String.trim dir <> "" -> Some dir
        | _ -> None)
      [ "dir"; "path" ]
  with
  | Some dir -> dir
  | None -> "."

let check_dir_exists ~workspace dir =
  let abs = absolutize ~workspace dir in
  if
    try
      ignore (Unix.lstat abs);
      true
    with _ -> false
  then Ok ()
  else Error ("sa_vm_run: directory does not exist: " ^ dir)

(* ---------- filesystem actions ---------- *)

let max_read_bytes = 1024 * 1024

(* strip a UTF-8 BOM and per-line CR, matching the native
   read tool's TextDecoder semantics *)
let strip_bom text =
  if starts_with "\xef\xbb\xbf" text then
    String.sub text 3 (String.length text - 3)
  else text

let strip_cr line =
  let n = String.length line in
  if n > 0 && line.[n - 1] = '\r' then String.sub line 0 (n - 1)
  else line

(* when byte-truncating, back off to a UTF-8 boundary so
   the output never ends mid-character *)
let utf8_trim_end text =
  let n = String.length text in
  let rec go i =
    if i <= 0 then text
    else
      let byte = Char.code text.[i - 1] in
      if byte < 0x80 then String.sub text 0 i
      else if byte >= 0xc0 then String.sub text 0 (i - 1)
      else go (i - 1)
  in
  if n = 0 then text else go n

let kind_name = function
  | Unix.S_REG -> "file"
  | Unix.S_DIR -> "directory"
  | Unix.S_LNK -> "symlink"
  | Unix.S_FIFO -> "FIFO"
  | Unix.S_SOCK -> "socket"
  | Unix.S_BLK -> "block device"
  | Unix.S_CHR -> "character device"

(* chunked scan: total line count, plus the text from
   [start_line] onward capped at [max_collect] bytes.
   Used for read_file_tail (true line numbers, tail end
   preserved) and deep read_lines starts, where a head
   window would return the wrong slice. *)
let scan_lines abs ~start_line ~max_collect =
  let ic = open_in_bin abs in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () ->
      let chunk = Bytes.create 65536 in
      let collected = Buffer.create 8192 in
      let collect_truncated = ref false in
      let newlines = ref 0 in
      let last = ref '\n' in
      let seen_any = ref false in
      let first_chunk = ref "" in
      let rec go () =
        match Stdlib.input ic chunk 0 65536 with
        | 0 -> ()
        | got ->
            if not !seen_any then begin
              seen_any := true;
              first_chunk :=
                Bytes.sub_string chunk 0 (min 8192 got)
            end;
            last := Bytes.get chunk (got - 1);
            (* fast path: whole chunk before start_line *)
            let chunk_newlines =
              let count = ref 0 in
              for j = 0 to got - 1 do
                if Bytes.get chunk j = '\n' then incr count
              done;
              !count
            in
            if !newlines + chunk_newlines < start_line - 1 then begin
              newlines := !newlines + chunk_newlines;
              go ()
            end
            else
            (* collect the part of this chunk at/after
               start_line: line of byte i is newlines-before
               + 1 *)
            let rec collect i =
              if i < got then
                if !newlines + 1 >= start_line then begin
                  let room = max_collect - Buffer.length collected in
                  if room <= 0 then collect_truncated := true
                  else begin
                    let take = min room (got - i) in
                    Buffer.add_subbytes collected chunk i take;
                    if take < got - i then
                      collect_truncated := true
                  end;
                  (* still need the newline count for the
                     rest of the chunk *)
                  for j = i to got - 1 do
                    if Bytes.get chunk j = '\n' then incr newlines
                  done
                end
                else begin
                  if Bytes.get chunk i = '\n' then incr newlines;
                  collect (i + 1)
                end
            in
            collect 0;
            go ()
      in
      go ();
      let total =
        if not !seen_any then 0
        else if !last = '\n' then !newlines
        else !newlines + 1
      in
      (total, Buffer.contents collected, !collect_truncated,
       !first_chunk))

let read_action cfg ~workspace input action =
  match pick_path input with
  | None -> Error "sa_vm_run read_file: missing path"
  | Some path -> (
      match check_read cfg ~workspace path with
      | Error e -> Error e
      | Ok () -> (
          let abs = absolutize ~workspace path in

          (* distinguish missing from permission-denied etc:
             Sys.file_exists would report both as missing *)
          match
            try Ok (Unix.stat abs)
            with Unix.Unix_error (err, _, _) -> Error err
          with
          | Error (Unix.ENOENT | Unix.ENOTDIR) ->
              (* reference: missing file is exists:false success *)
              Ok
                (result_json ~action
                   [
                     ("path", Json.String path);
                     ("exists", Json.Bool false);
                     ( "output",
                       Json.String ("[File not found: " ^ path ^ "]") );
                   ])
          | Error err ->
              Error
                ("sa_vm_run: cannot read " ^ path ^ ": "
                ^ Unix.error_message err)
          | Ok stat -> (
              try
                if stat.Unix.st_kind = Unix.S_DIR then
                  Error
                    ("sa_vm_run: " ^ path
                   ^ " is a directory (use list_dir)")
                else if
                  (* opening a FIFO blocks forever; sockets and
                     block devices are not text either *)
                  List.mem stat.Unix.st_kind
                    [ Unix.S_FIFO; Unix.S_SOCK; Unix.S_BLK ]
                then
                  Error
                    ("sa_vm_run: " ^ path ^ " is a "
                    ^ kind_name stat.Unix.st_kind
                    ^ ", not a regular file; refusing to read")
                else
                  let limit =
                    clamp_limit
                      (get_int_any [ "max_bytes"; "maxBytes" ] input)
                      ~default:max_read_bytes ~max:(16 * 1024 * 1024)
                  in
                  let start_param =
                    max 1
                      (match
                         get_int_any [ "start_line"; "startLine" ] input
                       with
                       | Some n -> n
                       | None -> (
                           match get_int "offset" input with
                           | Some offset -> offset + 1
                           | None -> 1))
                  in
                  (* (text, first_line_number, total_lines,
                     byte_truncated, first_chunk_for_binary) *)
                  let text, first_line, total, truncated, first_chunk =
                    if action = "read_file_tail" then begin
                      let count =
                        clamp_limit
                          (get_int_any
                             [ "lines"; "tail_lines"; "count"; "limit" ]
                             input)
                          ~default:100 ~max:100000
                      in
                      let total, _, _, first_chunk =
                        scan_lines abs ~start_line:max_int
                          ~max_collect:0
                      in
                      let start = max 1 (total - count + 1) in
                      let _, text, trunc, _ =
                        scan_lines abs ~start_line:start
                          ~max_collect:limit
                      in
                      (text, start, total, trunc, first_chunk)
                    end
                    else if start_param > 1 then begin
                      let total, text, trunc, first_chunk =
                        scan_lines abs ~start_line:start_param
                          ~max_collect:limit
                      in
                      (text, start_param, total, trunc, first_chunk)
                    end
                    else begin
                      let ic = open_in_bin abs in
                      let text =
                        Fun.protect
                          ~finally:(fun () -> close_in_noerr ic)
                          (fun () ->
                            let buf = Buffer.create 8192 in
                            let chunk = Bytes.create 8192 in
                            let rec go () =
                              if Buffer.length buf <= limit then begin
                                let want =
                                  min 8192
                                    (limit + 1 - Buffer.length buf)
                                in
                                let got =
                                  Stdlib.input ic chunk 0 want
                                in
                                if got > 0 then begin
                                  Buffer.add_subbytes buf chunk 0 got;
                                  go ()
                                end
                              end
                            in
                            go ();
                            Buffer.contents buf)
                      in
                      let truncated = String.length text > limit in
                      let text =
                        if truncated then
                          utf8_trim_end (String.sub text 0 limit)
                        else text
                      in
                      ( text,
                        1,
                        List.length (split_lines (strip_bom text)),
                        truncated,
                        String.sub text 0
                          (min 8192 (String.length text)) )
                    end
                  in
                  if contains first_chunk "\000" then
                    Ok
                      (result_json ~action
                         [
                           ("path", Json.String path);
                           ("binary", Json.Bool true);
                           ( "output",
                             Json.String
                               (Printf.sprintf
                                  "[Binary file detected: %s (%d \
                                   bytes). Text viewing is disabled.]"
                                  path stat.Unix.st_size) );
                           ( "bytes",
                             Json.Number
                               (string_of_int stat.Unix.st_size) );
                           ("truncated", Json.Bool false);
                         ])
                  else
                    let text =
                      if truncated then utf8_trim_end text else text
                    in
                    let text =
                      if first_line = 1 then strip_bom text else text
                    in
                    let lines =
                      List.map strip_cr (split_lines text)
                    in
                    let numbered =
                      List.mapi
                        (fun i line -> (first_line + i, line))
                        lines
                    in
                    let slice, capped =
                      match action with
                      | "read_file_tail" -> (numbered, false)
                      | _ ->
                          let max_lines =
                            clamp_limit
                              (get_int_any
                                 [ "max_lines"; "limit"; "lines" ]
                                 input)
                              ~default:250 ~max:100000
                          in
                          let stop =
                            match
                              get_int_any [ "end_line"; "endLine" ]
                                input
                            with
                            | Some n when n >= start_param -> n
                            | _ -> start_param + max_lines - 1
                          in
                          let slice =
                            List.filter
                              (fun (n, _) ->
                                n >= start_param && n <= stop)
                              numbered
                          in
                          (slice, total > stop)
                    in
                    let output =
                      String.concat "\n"
                        (List.map
                           (fun (n, line) ->
                             Printf.sprintf "%d: %s" n line)
                           slice)
                      ^
                      if capped then
                        Printf.sprintf
                          "\n[... truncated at %d lines; continue \
                           with start_line=%d]"
                          (List.length slice)
                          (match List.rev slice with
                           | (n, _) :: _ -> n + 1
                           | [] -> 1)
                      else ""
                    in
                    Ok
                      (result_json ~action
                         [
                           ("path", Json.String path);
                           ("exists", Json.Bool true);
                           ("output", Json.String output);
                           ("lines", Json.Number (string_of_int total));
                           ( "lines_shown",
                             Json.Number
                               (string_of_int (List.length slice)) );
                           ( "bytes",
                             Json.Number
                               (string_of_int stat.Unix.st_size) );
                           ( "truncated",
                             Json.Bool (truncated || capped) );
                         ])
              with
              | Unix.Unix_error (err, _, _) ->
                  Error
                    ("sa_vm_run: cannot read " ^ path ^ ": "
                    ^ Unix.error_message err)
              | Sys_error message -> Error ("sa_vm_run: " ^ message))))

let list_dir_action cfg ~workspace input =
  let dir = pick_dir input in
  match check_dir_exists ~workspace dir with
  | Error e -> Error e
  | Ok () -> (
  match check_read cfg ~workspace dir with
  | Error e -> Error e
  | Ok () -> (
      let abs = absolutize ~workspace dir in
      try
        let all_entries =
          Sys.readdir abs |> Array.to_list |> List.sort String.compare
        in
        let limit =
          clamp_limit
            (get_int_any [ "max_entries"; "maxEntries"; "max_results"; "limit" ]
               input)
            ~default:200 ~max:100000
        in
        let entries = List.filteri (fun i _ -> i < limit) all_entries in
        let described =
          List.map
            (fun name ->
              let full = Filename.concat abs name in
              let kind, size =
                try
                  let stat = Unix.lstat full in
                  let kind =
                    match stat.Unix.st_kind with
                    | Unix.S_DIR -> "dir"
                    | Unix.S_LNK -> "symlink"
                    | _ -> "file"
                  in
                  (kind, stat.Unix.st_size)
                with Unix.Unix_error _ -> ("file", 0)
              in
              Json.Object
                [
                  ("name", Json.String name);
                  ("kind", Json.String kind);
                  ("size", Json.Number (string_of_int size));
                ])
            entries
        in
        Ok
          (result_json ~action:"list_dir"
             [
               ("path", Json.String dir);
               ( "output",
                 Json.String
                   (with_marker
                      (String.concat "\n"
                         (List.map
                            (fun name ->
                              let full = Filename.concat abs name in
                              if
                                try (Unix.lstat full).Unix.st_kind = Unix.S_DIR
                                with _ -> false
                              then name ^ "/"
                              else name)
                            entries))
                      (List.length all_entries > List.length entries)
                      (List.length entries) (List.length all_entries)) );
               ("entries", Json.Array described);
               ("count", Json.Number (string_of_int (List.length all_entries)));
               ( "truncated",
                 Json.Bool (List.length all_entries > List.length entries) );
             ])
      with Sys_error message -> Error ("sa_vm_run: " ^ message)))

(* recursive walk, skipping VCS/build noise like the
   reference find/grep defaults *)
let skip_dir name =
  List.mem name
    [ ".git"; "node_modules"; "_build"; ".hg"; ".svn"; "__pycache__"; ".codex-ultra" ]

let walk ?(max_files = 50000) ~workspace root =
  let acc = ref [] in
  let count = ref 0 in
  let rec go abs rel depth =
    (* symlinked dirs are not followed (lstat), so no loop
       risk; deep trees must not silently fall out of
       grep/find *)
    if depth <= 256 then
      match Sys.readdir abs with
      | exception Sys_error _ -> ()
      | entries ->
          (* deterministic order: readdir order is FS-defined,
             search/AST results must not shuffle between runs *)
          Array.sort String.compare entries;
          Array.iter
            (fun name ->
              let full = Filename.concat abs name in
              let rel = if rel = "" then name else rel ^ "/" ^ name in
              match (try Some (Unix.lstat full) with _ -> None) with
              | Some stat when stat.Unix.st_kind = Unix.S_DIR ->
                  if not (skip_dir name) then go full rel (depth + 1)
              | Some stat when stat.Unix.st_kind = Unix.S_REG ->
                  if !count < max_files then begin
                    incr count;
                    acc := (rel, full) :: !acc
                  end
              | _ -> ())
            entries
  in
  let abs = absolutize ~workspace root in
  (match try Some (Unix.lstat abs) with _ -> None with
   | Some stat when stat.Unix.st_kind = Unix.S_REG ->
       acc := [ (root, abs) ]
   | _ -> go abs "" 0);
  List.rev !acc

(* a missing search root is an explicit error, not an
   empty success the model reads as "no matches" *)
let check_walk_root ~workspace dir =
  let abs = absolutize ~workspace dir in
  match try Ok (Unix.stat abs) with Unix.Unix_error (err, _, _) -> Error err with
  | Ok _ -> Ok ()
  | Error err ->
      Error
        ("sa_vm_run: cannot search " ^ dir ^ ": "
        ^ Unix.error_message err)

let find_files_action cfg ~workspace input =
  let dir = pick_dir input in
  let pattern =
    Option.value (first_string [ "pattern"; "query"; "glob" ] input)
      ~default:"*"
  in
  match check_dir_exists ~workspace dir with
  | Error e -> Error e
  | Ok () -> (
  match check_read cfg ~workspace dir with
  | Error e -> Error e
  | Ok () -> (
      match check_walk_root ~workspace dir with
      | Error e -> Error e
      | Ok () ->
      let limit =
        clamp_limit
          (get_int_any
             [ "max_entries"; "max_results"; "max_matches"; "limit" ]
             input)
          ~default:100 ~max:100000
      in
      let max_depth =
        clamp_limit (get_int "max_depth" input) ~default:5 ~max:256
      in
      let depth_of rel =
        String.split_on_char '/' rel |> List.length
      in
      let lower = String.lowercase_ascii in
      let matches =
        walk ~workspace dir
        |> List.filter (fun (rel, _) ->
               depth_of rel <= max_depth
               && (glob_match (lower pattern) (lower rel)
                   || glob_match (lower pattern)
                        (lower (Filename.basename rel))
                   || contains (lower rel) (lower pattern)))
      in
      let shown = List.filteri (fun i _ -> i < limit) matches in
      let truncated = List.length matches > List.length shown in
      Ok
        (result_json ~action:"find_files"
           [
             ("pattern", Json.String pattern);
             ( "output",
               Json.String
                 (with_marker
                    (String.concat "\n" (List.map fst shown))
                    truncated (List.length shown)
                    (List.length matches)) );
             ("count", Json.Number (string_of_int (List.length matches)));

             ("truncated", Json.Bool truncated);
           ])))

let grep_action cfg ~workspace input =
  let dir = pick_dir input in
  match first_string [ "query"; "text" ] input with
  | None -> Error "sa_vm_run grep_search: missing query"
  | Some query when String.trim query = "" ->
      Error "sa_vm_run grep_search: query must not be empty"
  | Some query -> (
      match check_dir_exists ~workspace dir with
      | Error e -> Error e
      | Ok () -> (
      match check_read cfg ~workspace dir with
      | Error e -> Error e
      | Ok () -> (
          match check_walk_root ~workspace dir with
          | Error e -> Error e
          | Ok () ->
          let limit =
            clamp_limit
              (get_int_any [ "max_results"; "max_matches"; "limit" ] input)
              ~default:200 ~max:100000
          in
          (* translate common JS regex syntax to OCaml Str:
             \d \w \s classes, | alternation, + ? {n,m}
             quantifiers, ( ) grouping *)
          let js_to_str pattern =
            let buf = Buffer.create (String.length pattern + 16) in
            let rec go i in_class =
              if i < String.length pattern then
                match pattern.[i] with
                | '\\' when i + 1 < String.length pattern -> (
                    match pattern.[i + 1] with
                    | 'd' -> Buffer.add_string buf "[0-9]"; go (i + 2) in_class
                    | 'w' ->
                        Buffer.add_string buf "[A-Za-z0-9_]";
                        go (i + 2) in_class
                    | 's' -> Buffer.add_string buf "[ \t]"; go (i + 2) in_class
                    | 'b' -> Buffer.add_string buf "\\b"; go (i + 2) in_class
                    | c ->
                        Buffer.add_char buf '\\';
                        Buffer.add_char buf c;
                        go (i + 2) in_class)
                | '[' -> Buffer.add_char buf '['; go (i + 1) true
                | ']' -> Buffer.add_char buf ']'; go (i + 1) false
                | '|' when not in_class ->
                    Buffer.add_string buf "\\|"; go (i + 1) in_class
                | '+' when not in_class ->
                    Buffer.add_string buf "\\+"; go (i + 1) in_class
                | '?' when not in_class ->
                    Buffer.add_string buf "\\?"; go (i + 1) in_class
                | '(' when not in_class ->
                    (* (?:...) non-capturing -> plain group *)
                    if
                      i + 2 < String.length pattern
                      && pattern.[i + 1] = '?'
                      && pattern.[i + 2] = ':'
                    then begin
                      Buffer.add_string buf "\\(";
                      go (i + 3) in_class
                    end
                    else begin
                      Buffer.add_string buf "\\(";
                      go (i + 1) in_class
                    end
                | ')' when not in_class ->
                    Buffer.add_string buf "\\)"; go (i + 1) in_class
                | '{' when not in_class ->
                    Buffer.add_string buf "\\{"; go (i + 1) in_class
                | '}' when not in_class ->
                    Buffer.add_string buf "\\}"; go (i + 1) in_class
                | c -> Buffer.add_char buf c; go (i + 1) in_class
            in
            go 0 false;
            Buffer.contents buf
          in
          let regex_tokens =
            List.exists (contains query)
              [ "|"; "\\d"; "\\w"; "\\s"; ".*"; ".+"; "^"; "$"; "["; "(" ]
          in
          let use_regex =
            get_bool "is_regex" input = Some true
            || get_bool "regex" input = Some true
            || (get_bool "is_regex" input <> Some false
                && get_bool "regex" input <> Some false
                && regex_tokens)
          in
          let case_sensitive =
            get_bool "case_sensitive" input = Some true
          in
          let regex =
            if use_regex then
              try
                Some
                  (if case_sensitive then Str.regexp (js_to_str query)
                   else Str.regexp_case_fold (js_to_str query))
              with _ -> None
            else None
          in
          let line_matches line =
            match regex with
            | Some re -> (
                try
                  ignore (Str.search_forward re line 0);
                  true
                with Not_found -> false)
            | None ->
                if get_bool "case_sensitive" input = Some false then
                  contains
                    (String.lowercase_ascii line)
                    (String.lowercase_ascii query)
                else contains line query
          in
          let include_glob =
            match get_string "include" input with
            | Some _ as glob -> glob
            | None -> get_string "pattern" input
          in
          let hits = ref [] in
          let total_hits = ref 0 in
          List.iter
            (fun (rel, full) ->
              if true then
                match include_glob with
                | Some glob
                  when not
                         (glob_match glob rel
                         || glob_match glob (Filename.basename rel)) ->
                    ()
                | _ -> (
                    try
                      let size =
                        try (Unix.stat full).Unix.st_size with _ -> 0
                      in
                      let text =
                        if size > 4 * 1024 * 1024 then "" else read_whole full
                      in
                      if
                        size <= 4 * 1024 * 1024
                        && not
                             (contains
                                (String.sub text 0
                                   (min 8192 (String.length text)))
                                "\000")
                      then
                        List.iteri
                          (fun i line ->
                            if line_matches line then begin
                              incr total_hits;
                              if List.length !hits < limit then
                                let preview = String.trim line in
                                let preview =
                                  if String.length preview > 500 then
                                    String.sub preview 0 500 ^ "..."
                                  else preview
                                in
                                hits :=
                                  Printf.sprintf "%s:%d: %s" rel
                                    (i + 1) preview
                                  :: !hits
                            end)
                          (split_lines text)
                    with Sys_error _ -> ()))
            (walk ~workspace dir);
          let hits = List.rev !hits in
          let truncated = !total_hits > List.length hits in
          Ok
            (result_json ~action:"grep_search"
               [
                 ("query", Json.String query);
                 ( "output",
                   Json.String
                     (with_marker (String.concat "\n" hits) truncated
                        (List.length hits) !total_hits) );
                 ("count", Json.Number (string_of_int !total_hits));

                 ("truncated", Json.Bool truncated);
               ]))))

let file_info_action cfg ~workspace input =
  match pick_path input with
  | None -> Error "sa_vm_run file_info: missing path"
  | Some path -> (
      match check_read cfg ~workspace path with
      | Error e -> Error e
      | Ok () -> (
          let abs = absolutize ~workspace path in
          match try Some (Unix.lstat abs) with _ -> None with
          | None ->
              Ok
                (result_json ~action:"file_info"
                   [
                     ("path", Json.String path);
                     ("exists", Json.Bool false);
                     ("output", Json.String (path ^ ": does not exist"));
                   ])
          | Some stat ->
              let kind =
                match stat.Unix.st_kind with
                | Unix.S_DIR -> "dir"
                | Unix.S_LNK -> "symlink"
                | Unix.S_REG -> "file"
                | _ -> "other"
              in
              let lines =
                if kind = "file" && stat.Unix.st_size <= 4 * 1024 * 1024
                then
                  try
                    Some
                      (List.length (split_lines (read_whole abs)))
                  with Sys_error _ -> None
                else None
              in
              Ok
                (result_json ~action:"file_info"
                   ([
                      ("path", Json.String path);
                      ("exists", Json.Bool true);

                      (* not "kind": that is the envelope field *)
                      ("file_kind", Json.String kind);
                      ( "size",
                        Json.Number (string_of_int stat.Unix.st_size) );
                      ( "mtime",
                        Json.Number
                          (Printf.sprintf "%.0f" stat.Unix.st_mtime) );
                      ( "output",
                        Json.String
                          (Printf.sprintf "%s: %s, %d bytes" path kind
                             stat.Unix.st_size) );
                    ]
                   @
                   match lines with
                   | Some n -> [ ("lines", Json.Number (string_of_int n)) ]
                   | None -> []))))

let write_action cfg ~workspace input =
  match pick_path input with
  | None -> Error "sa_vm_run write_file: missing path"
  | Some path -> (
      let content =
        first_string [ "content"; "contents"; "text"; "body"; "data" ]
          input
      in
      match content with
      | None -> Error "sa_vm_run write_file: missing content"
      | Some content -> (
          match check_write cfg ~workspace path with
          | Error e -> Error e
          | Ok () -> (
              let abs = absolutize ~workspace path in
              match backup_file cfg ~workspace abs with
              | Error e -> Error e
              | Ok backup -> (
                  try
                    with_write_locks [ abs ] (fun _ ->
                        write_preserving_perm abs content);
                    Ok
                      (result_json ~action:"write_file"
                         ([
                            ("path", Json.String path);
                            ( "bytes",
                              Json.Number
                                (string_of_int (String.length content)) );
                            ( "output",
                              Json.String
                                (Printf.sprintf "wrote %s (%d bytes)"
                                   path (String.length content)) );
                          ]
                         @
                         match backup with
                         | Some dest ->
                             [ ("backup", Json.String dest) ]
                         | None -> []))
                  with exn ->
                    Error
                      ("sa_vm_run write_file: " ^ Printexc.to_string exn)))))

let count_occurrences haystack needle =
  if needle = "" then 0
  else
    let n = String.length needle and h = String.length haystack in
    let rec go i acc =
      if i + n > h then acc
      else if String.sub haystack i n = needle then go (i + n) (acc + 1)
      else go (i + 1) acc
    in
    go 0 0

let replace_all haystack needle replacement =
  if needle = "" then haystack
  else
    let buf = Buffer.create (String.length haystack) in
    let n = String.length needle and h = String.length haystack in
    let rec go i =
      if i + n <= h && String.sub haystack i n = needle then begin
        Buffer.add_string buf replacement;
        go (i + n)
      end
      else if i < h then begin
        Buffer.add_char buf haystack.[i];
        go (i + 1)
      end
    in
    go 0;
    Buffer.contents buf

let edit_action cfg ~workspace input =
  match pick_path input with
  | None -> Error "sa_vm_run edit_file: missing path"
  | Some path -> (
      let old_text =
        first_string
          [ "old_text"; "oldText"; "old_string"; "oldString"; "old" ]
          input
      in
      let new_text =
        first_string
          [ "new_text"; "newText"; "new_string"; "newString"; "new" ]
          input
      in
      match (old_text, new_text) with
      | None, _ -> Error "sa_vm_run edit_file: missing old_text"
      | Some "", _ ->
          Error
            "sa_vm_run edit_file: old_text is empty; give the \
             exact text to replace (use write_file to create \
             or overwrite a whole file)"
      | Some old_text, new_text ->
          (* reference: missing new_text deletes the fragment *)
          let new_text = Option.value new_text ~default:"" in
          (
          match check_write cfg ~workspace path with
          | Error e -> Error e
          | Ok () -> (
              let abs = absolutize ~workspace path in
              try
                with_write_locks [ abs ] (fun fds ->
                let raw_text =
                  match fds with
                  | [ (_, fd) ] -> read_all_fd fd
                  | _ -> read_whole abs
                in
                (* CRLF tolerance: match on LF-normalized text,
                   restore the file's line ending on write *)
                let crlf = contains raw_text "\r\n" in
                let normalize t =
                  let buf = Buffer.create (String.length t) in
                  String.iteri
                    (fun i c ->
                      if
                        c = '\r'
                        && i + 1 < String.length t
                        && t.[i + 1] = '\n'
                      then ()
                      else Buffer.add_char buf c)
                    t;
                  Buffer.contents buf
                in
                let text = normalize raw_text in
                let old_text = normalize old_text in
                let new_text = normalize new_text in
                let occurrences =
                  (* first/last check catches overlapping matches
                     ("aa" in "aaa") as ambiguous *)
                  let first =
                    try Some (Str.search_forward (Str.regexp_string old_text) text 0)
                    with Not_found -> None
                  in
                  match first with
                  | None -> 0
                  | Some first ->
                      let rec last_from pos acc =
                        try
                          let i =
                            Str.search_forward
                              (Str.regexp_string old_text) text pos
                          in
                          last_from (i + 1) i
                        with Not_found -> acc
                      in
                      if last_from (first + 1) first <> first then
                        max 2 (count_occurrences text old_text)
                      else 1
                in
                let replace_everywhere =
                  Option.value
                    (match get_bool "replace_all" input with
                     | Some b -> Some b
                     | None -> get_bool "replaceAll" input)
                    ~default:false
                in
                if occurrences = 0 then
                  Error
                    ("sa_vm_run edit_file: old_text not found in " ^ path)
                else if occurrences > 1 && not replace_everywhere then
                  Error
                    (Printf.sprintf
                       "sa_vm_run edit_file: old_text matches %d times \
                        in %s; add context to make it unique or pass \
                        replace_all=true"
                       occurrences path)
                else
                  match backup_file cfg ~workspace abs with
                  | Error e -> Error e
                  | Ok backup ->
                      let updated = replace_all text old_text new_text in
                      let updated =
                        if crlf then
                          let buf = Buffer.create (String.length updated) in
                          String.iter
                            (fun c ->
                              if c = '\n' then Buffer.add_string buf "\r\n"
                              else Buffer.add_char buf c)
                            updated;
                          Buffer.contents buf
                        else updated
                      in
                      write_preserving_perm abs updated;
                      Ok
                        (result_json ~action:"edit_file"
                           ([
                              ("path", Json.String path);
                              ( "replacements",
                                Json.Number (string_of_int occurrences) );
                              ( "output",
                                Json.String
                                  (Printf.sprintf
                                     "edited %s (%d replacement(s))"
                                     path occurrences) );
                            ]
                           @
                           match backup with
                           | Some dest -> [ ("backup", Json.String dest) ]
                           | None -> [])))
              with
              | Sys_error message -> Error ("sa_vm_run: " ^ message)
              | exn -> Error ("sa_vm_run edit_file: " ^ Printexc.to_string exn))))

(* add_import / insert_import: faithful port of the reference
   nativeAddImport + addImportToContent (saVmTool.ts /
   saVmTreeSitter.ts), minus policy gating (deferred like every
   other action here). The reference regexes are hand-scanned
   below, including their backtracking quirks:
   - statement symbol/module extraction tries the named form
     import {..} from '..' (optional type) over the whole
     statement first, then the default form import X from '..'
     (no type option there, so import type X from '..' does
     not parse and is inserted verbatim with no dedupe);
   - an existing-import line matches
     ^import\s+(type\s+)?(\{[^}]+\}|ident)?\s*from\s*['"]mod['"]
     on the trimmed line, so side-effect and namespace imports
     never count as already importing the module. *)
let ai_is_ws c =
  c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\x0b' || c = '\x0c'

let ai_is_ident c =
  (c >= 'a' && c <= 'z')
  || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9')
  || c = '_' || c = '$'

let ai_starts_at s i lit =
  i >= 0
  && i + String.length lit <= String.length s
  && String.sub s i (String.length lit) = lit

let ai_skip_ws s i =
  let rec go i =
    if i < String.length s && ai_is_ws s.[i] then go (i + 1) else i
  in
  go i

(* \s+ : at least one whitespace, greedy (the next token is
   never whitespace, so no backtracking is needed) *)
let ai_skip_ws1 s i =
  if i < String.length s && ai_is_ws s.[i] then Some (ai_skip_ws s i)
  else None

(* quoted module at i: either quote opens, the first quote
   of either kind closes, content nonempty and quote-free *)
let ai_quoted s i =
  if i < String.length s && (s.[i] = '\'' || s.[i] = '"') then
    let rec go j =
      if j >= String.length s then None
      else if s.[j] = '\'' || s.[j] = '"' then
        if j > i + 1 then
          Some (String.sub s (i + 1) (j - i - 1), j + 1)
        else None
      else go (j + 1)
    in
    go (i + 1)
  else None

(* positions after the optional (?:type\s+)? at i, greedy
   alternative first like the regex *)
let ai_type_positions s i =
  if ai_starts_at s i "type" then
    match ai_skip_ws1 s (i + 4) with
    | Some after -> [ after; i ]
    | None -> [ i ]
  else [ i ]

(* \{([^}]+)\} at i: content runs to the first closing brace *)
let ai_braced s i =
  if i < String.length s && s.[i] = '{' then
    let rec go j =
      if j >= String.length s then None
      else if s.[j] = '}' then
        if j > i + 1 then Some (String.sub s (i + 1) (j - i - 1), j + 1)
        else None
      else go (j + 1)
    in
    go (i + 1)
  else None

(* \s+from\s+['"]mod['"] at i *)
let ai_from_module s i =
  match ai_skip_ws1 s i with
  | Some j when ai_starts_at s j "from" -> (
      match ai_skip_ws1 s (j + 4) with
      | Some k -> ai_quoted s k
      | None -> None)
  | _ -> None

let ai_parse_named_at s i =
  (* i at the "import" literal *)
  match ai_skip_ws1 s (i + 6) with
  | None -> None
  | Some j ->
      List.find_map
        (fun pos ->
          match ai_braced s pos with
          | Some (symbols, after) -> (
              match ai_from_module s after with
              | Some (module_name, _) -> Some (symbols, module_name)
              | None -> None)
          | None -> None)
        (ai_type_positions s j)

let ai_parse_default_at s i =
  match ai_skip_ws1 s (i + 6) with
  | None -> None
  | Some j ->
      let rec ident_end k =
        if k < String.length s && ai_is_ident s.[k] then ident_end (k + 1)
        else k
      in
      let after = ident_end j in
      if after = j then None
      else
        match ai_from_module s after with
        | Some (module_name, _) ->
            Some (String.sub s j (after - j), module_name)
        | None -> None

let ai_parse_statement statement parse_at =
  let rec go i =
    if i + 6 > String.length statement then None
    else if ai_starts_at statement i "import" then
      match parse_at statement i with
      | Some _ as hit -> hit
      | None -> go (i + 1)
    else go (i + 1)
  in
  go 0

(* does this (untrimmed) line match the reference
   already-imported regex for [module_name]? *)
let ai_line_imports_module line module_name =
  let s = String.trim line in
  if not (ai_starts_at s 0 "import") then false
  else
    match ai_skip_ws1 s 6 with
    | None -> false
    | Some j ->
        let from_at pos =
          let pos = ai_skip_ws s pos in
          ai_starts_at s pos "from"
          &&
          let pos = ai_skip_ws s (pos + 4) in
          pos < String.length s
          && (s.[pos] = '\'' || s.[pos] = '"')
          && ai_starts_at s (pos + 1) module_name
          &&
          let after = pos + 1 + String.length module_name in
          after < String.length s && (s.[after] = '\'' || s.[after] = '"')
        in
        List.exists
          (fun pos ->
            (* group alternatives: \{[^}]+\}, ident (every
               prefix length: the regex backtracks, so
               import Xfrom "m" matches), or absent *)
            let group_ends =
              (match ai_braced s pos with
               | Some (_, after) -> [ after ]
               | None -> [])
              @ (let rec ident_ends k acc =
                   if k < String.length s && ai_is_ident s.[k] then
                     ident_ends (k + 1) ((k + 1) :: acc)
                   else acc
                 in
                 ident_ends pos [])
              @ [ pos ]
            in
            List.exists from_at group_ends)
          (ai_type_positions s j)

(* first \{([^}]+)\} anywhere in the line, as
   (start, after, content) *)
let ai_first_braced line =
  let rec go i =
    if i >= String.length line then None
    else if line.[i] = '{' then
      match ai_braced line i with
      | Some (content, after) -> Some (i, after, content)
      | None -> go (i + 1)
    else go (i + 1)
  in
  go 0

(* JS content.split(/\r?\n/): a \r is consumed only directly
   before a \n; trailing empty segment kept *)
let ai_split_lines content =
  let parts = String.split_on_char '\n' content in
  let last = List.length parts - 1 in
  List.mapi
    (fun i line ->
      if i < last && ends_with "\r" line then
        String.sub line 0 (String.length line - 1)
      else line)
    parts

let ai_insert_at idx items lines =
  let rec go i = function
    | rest when i = idx -> items @ rest
    | [] -> items
    | head :: rest -> head :: go (i + 1) rest
  in
  go 0 lines

(* returns (new_content, applied, message), reference wording *)
let add_import_to_content content ~statement ~symbol ~module_name ~is_type =
  let statement = ref (String.trim statement) in
  let symbol = ref (String.trim symbol) in
  let module_name = ref (String.trim module_name) in
  if !statement <> "" && (!module_name = "" || !symbol = "") then begin
    match ai_parse_statement !statement ai_parse_named_at with
    | Some (symbols, parsed_module) ->
        symbol := String.trim symbols;
        module_name := String.trim parsed_module
    | None -> (
        match ai_parse_statement !statement ai_parse_default_at with
        | Some (name, parsed_module) ->
            symbol := String.trim name;
            module_name := String.trim parsed_module
        | None -> ())
  end;
  if !statement = "" && !symbol <> "" && !module_name <> "" then
    statement :=
      Printf.sprintf "import { %s%s } from \"%s\";"
        (if is_type then "type " else "")
        !symbol !module_name;
  if !statement = "" then
    ( content,
      false,
      "Either 'statement' or 'symbol' + 'module' must be provided" )
  else
    let eol = if contains content "\r\n" then "\r\n" else "\n" in
    let lines = ai_split_lines content in
    let split_symbols text =
      String.split_on_char ',' text
      |> List.map String.trim
      |> List.filter (fun s -> s <> "")
    in
    (* merge into / dedupe against an existing import of the
       same module, first matching line with named braces *)
    let merged =
      if !module_name = "" then None
      else
        let rec go i = function
          | [] -> None
          | line :: rest ->
              if
                ai_line_imports_module line !module_name
                && !symbol <> ""
              then
                match ai_first_braced line with
                | Some (brace_start, brace_after, inner) ->
                    let existing = split_symbols inner in
                    let missing =
                      List.filter
                        (fun s -> not (List.mem s existing))
                        (split_symbols !symbol)
                    in
                    if missing = [] then
                      Some
                        ( content,
                          false,
                          Printf.sprintf
                            "Symbol(s) '%s' already imported from \
                             '%s' (no-op)."
                            !symbol !module_name )
                    else
                      let updated_line =
                        String.sub line 0 brace_start
                        ^ "{ "
                        ^ String.concat ", " (existing @ missing)
                        ^ " }"
                        ^ String.sub line brace_after
                            (String.length line - brace_after)
                      in
                      let updated =
                        List.mapi
                          (fun j l -> if j = i then updated_line else l)
                          lines
                      in
                      Some
                        ( String.concat eol updated,
                          true,
                          Printf.sprintf
                            "Merged '%s' into existing import from \
                             '%s' at line %d."
                            (String.concat ", " missing) !module_name
                            (i + 1) )
                | None -> go (i + 1) rest
              else go (i + 1) rest
        in
        go 0 lines
    in
    match merged with
    | Some result -> result
    | None ->
        (* after the last import/require line anywhere in the
           file, else after shebang/header comments/directives
           and leading blank lines, with a blank line after *)
        let last_import_idx =
          List.fold_left
            (fun acc (i, line) ->
              let l = String.trim line in
              if
                starts_with "import " l || starts_with "import{" l
                || (starts_with "const " l && contains l "require(")
              then i
              else acc)
            (-1)
            (List.mapi (fun i line -> (i, line)) lines)
        in
        if last_import_idx <> -1 then
          ( String.concat eol
              (ai_insert_at (last_import_idx + 1) [ !statement ] lines),
            true,
            Printf.sprintf "Inserted import after line %d."
              (last_import_idx + 1) )
        else
          let rec insert_idx i = function
            | [] -> i
            | line :: rest ->
                let l = String.trim line in
                if
                  starts_with "#!" l || starts_with "//" l
                  || starts_with "/*" l || starts_with "*" l
                  || ends_with "*/" l
                  || l = "\"use client\";" || l = "\"use strict\";"
                  || l = "'use client';" || l = "'use strict';"
                  || l = ""
                then insert_idx (i + 1) rest
                else i
          in
          let idx = insert_idx 0 lines in
          ( String.concat eol (ai_insert_at idx [ !statement; "" ] lines),
            true,
            Printf.sprintf "Inserted import at line %d." (idx + 1) )

let add_import_action cfg ~workspace input =
  let raw_path = Option.value (pick_path input) ~default:"" in
  (* reference: trim, backslashes become slashes *)
  let path =
    String.map (fun c -> if c = '\\' then '/' else c) (String.trim raw_path)
  in
  if path = "" then Error "path parameter is required for add_import"
  else
    match check_write cfg ~workspace path with
    | Error e -> Error e
    | Ok () -> (
        let abs = absolutize ~workspace path in
        if not (try ignore (Unix.lstat abs); true with _ -> false) then
          Error ("File does not exist: " ^ path)
        else
          try
            let stat = Unix.stat abs in
            if stat.Unix.st_kind <> Unix.S_REG then
              Error
                (Printf.sprintf
                   "sa_vm_run add_import: %s is not a regular file" path)
            else
              let statement =
                Option.value
                  (first_string
                     [ "statement"; "import_statement"; "importStatement" ]
                     input)
                  ~default:""
              in
              let symbol =
                Option.value
                  (first_string [ "symbol"; "name" ] input)
                  ~default:""
              in
              let module_name =
                Option.value (get_string "module" input) ~default:""
              in
              let bool_field snake camel =
                Option.value
                  (match get_bool snake input with
                   | Some b -> Some b
                   | None -> get_bool camel input)
                  ~default:false
              in
              let is_type = bool_field "is_type" "isType" in
              let dry_run = bool_field "dry_run" "dryRun" in
              let compute content =
                add_import_to_content content ~statement ~symbol
                  ~module_name ~is_type
              in
              (* read first unlocked: a dry-run or no-op must
                 succeed on a read-only file; only an actual
                 write takes the cross-process write lock, then
                 re-reads and recomputes under it *)
              let _, applied, message = compute (read_whole abs) in
              let outcome =
                if applied && not dry_run then
                  with_write_locks [ abs ] (fun fds ->
                      let current =
                        match fds with
                        | [ (_, fd) ] -> read_all_fd fd
                        | _ -> read_whole abs
                      in
                      let new_content, applied, message =
                        compute current
                      in
                      if not applied then Ok (applied, message, None)
                      else
                        match backup_file cfg ~workspace abs with
                        | Error e -> Error e
                        | Ok backup ->
                            write_preserving_perm abs new_content;
                            Ok (applied, message, backup))
                else Ok (applied, message, None)
              in
              match outcome with
              | Error e -> Error e
              | Ok (applied, message, backup) ->
                  let mode =
                    if dry_run then "DRY-RUN (preview only)"
                    else "APPLIED"
                  in
                  let output =
                    Printf.sprintf "[add_import] %s: %s" mode message
                  in
                  Ok
                    (result_json ~action:"add_import"
                       ([
                          ("path", Json.String path);
                          ("applied", Json.Bool applied);
                          ("dry_run", Json.Bool dry_run);
                          ("output", Json.String output);
                          ( "saVmEvents",
                            Json.Array
                              [
                                Json.Object
                                  [
                                    ( "timestamp",
                                      Json.Number
                                        (string_of_int
                                           (int_of_float
                                              (Unix.gettimeofday ()
                                              *. 1000.))) );
                                    ("type", Json.String "import_added");
                                    ("filePath", Json.String path);
                                    ("applied", Json.Bool applied);
                                    ("dryRun", Json.Bool dry_run);
                                  ];
                              ] );
                        ]
                       @
                       match backup with
                       | Some dest -> [ ("backup", Json.String dest) ]
                       | None -> []))
          with
          | Sys_error message -> Error ("sa_vm_run: " ^ message)
          | Unix.Unix_error (err, _, _) ->
              Error
                ("sa_vm_run add_import: " ^ path ^ ": "
                ^ Unix.error_message err)
          | exn ->
              Error
                ("sa_vm_run add_import: " ^ Printexc.to_string exn))

(* organize_imports / clean_unused_imports / sort_imports:
   faithful port of the reference nativeOrganizeImports +
   organizeImportsInContent (saVmTool.ts / saVmTreeSitter.ts),
   minus policy gating (deferred like every other action
   here; the reference organizeImports tool switch and write
   path check are NOT enforced). The reference parses with
   the TypeScript compiler AST; this port hand-lexes JS/TS
   (strings, comments, template literals, regexes and JSX
   in .tsx/.jsx) and reproduces the reference algorithm:
   top-level import declarations only, used-identifier
   collection from the other top-level statements with the
   reference exclusions (property-assignment keys, property
   accesses, method names, class property names), unused
   specifier removal (a fully unused import is dropped, not
   turned into a side-effect import; side-effect imports are
   always kept), duplicate-module merging for named-only
   imports (type-only and value imports merge separately;
   default/namespace/side-effect imports never merge),
   priority-group sorting (node builtins, external, @/ and
   @codex-ui/ aliases, parent, local, local styles) with
   localeCompare ordering, named specifiers always sorted
   (even with sort off), and the exact splice: everything
   between the first import start and the last import end is
   replaced by the rendered block plus a blank line. That
   splice reproduces the reference quirks: comments and any
   interleaved statements between imports are dropped,
   import attributes (with/assert) are dropped on render,
   and removing every import leaves the leading blank
   lines. JSX keeps React (classic runtime) and JSX
   attribute names count as used identifiers, as in the
   reference traversal. *)

type oi_tok_kind =
  | Oi_ident of string
  | Oi_string of string
  | Oi_punct of string
  | Oi_other

type oi_tok = { oi_kind : oi_tok_kind; oi_start : int; oi_stop : int }

let oi_lex ~jsx content =
  let n = String.length content in
  let pos = ref 0 in
  let toks : oi_tok list ref = ref [] in
  let has_jsx = ref false in
  let emit kind start stop =
    toks := { oi_kind = kind; oi_start = start; oi_stop = stop } :: !toks
  in
  let at i = if i < n then content.[i] else '\x00' in
  let starts_at i lit =
    i + String.length lit <= n
    && String.sub content i (String.length lit) = lit
  in
  let ident_start c =
    (c >= 'a' && c <= 'z')
    || (c >= 'A' && c <= 'Z')
    || c = '_' || c = '$' || Char.code c >= 0x80
  in
  let ident_char c = ident_start c || (c >= '0' && c <= '9') in
  let rec skip_trivia () =
    if !pos < n then
      let c = content.[!pos] in
      if c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\x0b'
         || c = '\x0c' || starts_with "\xef\xbb\xbf" (String.sub content !pos (min 3 (n - !pos)))
      then begin
        pos :=
          !pos
          + if Char.code c = 0xef then 3 else 1;
        skip_trivia ()
      end
      else if starts_at !pos "//" then begin
        while !pos < n && content.[!pos] <> '\n' do
          incr pos
        done;
        skip_trivia ()
      end
      else if starts_at !pos "/*" then begin
        pos := !pos + 2;
        while !pos < n && not (starts_at !pos "*/") do
          incr pos
        done;
        pos := min n (!pos + 2);
        skip_trivia ()
      end
  in
  let prev_kind () =
    match !toks with tok :: _ -> Some tok.oi_kind | [] -> None
  in
  let expr_keywords =
    [ "return"; "typeof"; "case"; "delete"; "void"; "in"; "of";
      "instanceof"; "new"; "throw"; "yield"; "await"; "else"; "do" ]
  in
  (* can a regex literal / JSX element start here? *)
  let regex_position () =
    match prev_kind () with
    | None -> true
    | Some (Oi_ident name) -> List.mem name expr_keywords
    | Some (Oi_punct p) ->
        not (List.mem p [ ")"; "]"; "}"; "++"; "--" ])
    | Some _ -> false
  in
  let jsx_position () =
    match prev_kind () with
    | None -> true
    | Some (Oi_ident name) -> List.mem name expr_keywords
    | Some (Oi_punct p) -> not (List.mem p [ ")"; "]"; "++"; "--" ])
    | Some _ -> false
  in
  let scan_string () =
    let quote = content.[!pos] in
    let start = !pos in
    incr pos;
    let buf = Buffer.create 16 in
    let hex i len =
      if i + len <= n then
        int_of_string_opt ("0x" ^ String.sub content i len)
      else None
    in
    let add_utf8 code =
      if code < 0x80 then Buffer.add_char buf (Char.chr code)
      else if code < 0x800 then begin
        Buffer.add_char buf (Char.chr (0xc0 lor (code lsr 6)));
        Buffer.add_char buf (Char.chr (0x80 lor (code land 0x3f)))
      end
      else if code < 0x10000 then begin
        Buffer.add_char buf (Char.chr (0xe0 lor (code lsr 12)));
        Buffer.add_char buf
          (Char.chr (0x80 lor ((code lsr 6) land 0x3f)));
        Buffer.add_char buf (Char.chr (0x80 lor (code land 0x3f)))
      end
      else begin
        Buffer.add_char buf (Char.chr (0xf0 lor (code lsr 18)));
        Buffer.add_char buf
          (Char.chr (0x80 lor ((code lsr 12) land 0x3f)));
        Buffer.add_char buf
          (Char.chr (0x80 lor ((code lsr 6) land 0x3f)));
        Buffer.add_char buf (Char.chr (0x80 lor (code land 0x3f)))
      end
    in
    let rec go () =
      if !pos < n then
        let c = content.[!pos] in
        if c = quote then incr pos
        else if c = '\n' then () (* unterminated: error recovery *)
        else if c = '\\' && !pos + 1 < n then begin
          let e = content.[!pos + 1] in
          pos := !pos + 2;
          (match e with
           | 'n' -> Buffer.add_char buf '\n'
           | 't' -> Buffer.add_char buf '\t'
           | 'r' -> Buffer.add_char buf '\r'
           | 'b' -> Buffer.add_char buf '\x08'
           | 'f' -> Buffer.add_char buf '\x0c'
           | 'v' -> Buffer.add_char buf '\x0b'
           | '0' -> Buffer.add_char buf '\x00'
           | '\n' -> ()
           | '\r' -> if at !pos = '\n' then incr pos
           | 'x' -> (
               match hex !pos 2 with
               | Some code ->
                   add_utf8 code;
                   pos := !pos + 2
               | None -> Buffer.add_char buf 'x')
           | 'u' -> (
               if at !pos = '{' then
                 match String.index_from_opt content !pos '}' with
                 | Some close -> (
                     match
                       int_of_string_opt
                         ("0x"
                         ^ String.sub content (!pos + 1)
                             (close - !pos - 1))
                     with
                     | Some code ->
                         add_utf8 code;
                         pos := close + 1
                     | None -> Buffer.add_char buf 'u')
                 | None -> Buffer.add_char buf 'u'
               else
                 match hex !pos 4 with
                 | Some code ->
                     add_utf8 code;
                     pos := !pos + 4
                 | None -> Buffer.add_char buf 'u')
           | other -> Buffer.add_char buf other);
          go ()
        end
        else begin
          Buffer.add_char buf c;
          incr pos;
          go ()
        end
    in
    go ();
    emit (Oi_string (Buffer.contents buf)) start !pos
  in
  let scan_regex () =
    (* at '/': succeeds only if a closing slash exists on
       this line; flags are consumed, not identifiers *)
    let start = !pos in
    let i = ref (!pos + 1) in
    let in_class = ref false in
    let closed = ref false in
    while !i < n && content.[!i] <> '\n' && not !closed do
      let c = content.[!i] in
      if c = '\\' then i := !i + 2
      else if c = '[' then begin
        in_class := true;
        incr i
      end
      else if c = ']' then begin
        in_class := false;
        incr i
      end
      else if c = '/' && not !in_class then begin
        closed := true;
        incr i
      end
      else incr i
    done;
    if not !closed then false
    else begin
      while !i < n && ident_char content.[!i] do
        incr i
      done;
      pos := !i;
      emit Oi_other start !pos;
      true
    end
  in
  let scan_number () =
    let start = !pos in
    while
      !pos < n
      &&
      let c = content.[!pos] in
      ident_char c
      || (c = '.' && at (!pos + 1) >= '0' && at (!pos + 1) <= '9')
    do
      incr pos
    done;
    emit Oi_other start !pos
  in
  let puncts =
    [ ">>>="; "..."; "==="; "!=="; ">>>"; "**="; "<<="; ">>=";
      "&&="; "||="; "??="; "=>"; "++"; "--"; "**"; "<<"; ">>";
      "&&"; "||"; "??"; "?.";
      "=="; "!="; "<="; ">="; "+="; "-="; "*="; "/="; "%=";
      "&="; "|="; "^=" ]
  in
  let rec scan_code ~stop_brace =
    let depth = ref 0 in
    let rec loop () =
      skip_trivia ();
      if !pos < n then begin
        let start = !pos in
        let c = content.[!pos] in
        if stop_brace && c = '}' && !depth = 0 then begin
          incr pos;
          emit (Oi_punct "}") start !pos
        end
        else begin
          (if ident_start c then begin
             while !pos < n && ident_char content.[!pos] do
               incr pos
             done;
             emit
               (Oi_ident (String.sub content start (!pos - start)))
               start !pos
           end
           else if
             (c >= '0' && c <= '9')
             || (c = '.' && at (!pos + 1) >= '0' && at (!pos + 1) <= '9')
           then scan_number ()
           else if c = '"' || c = '\'' then scan_string ()
           else if c = '`' then scan_template ()
           else if c = '#' && ident_start (at (!pos + 1)) then begin
             (* private identifier: not an Identifier node *)
             pos := !pos + 1;
             while !pos < n && ident_char content.[!pos] do
               incr pos
             done;
             emit Oi_other start !pos
           end
           else if
             c = '/' && regex_position () && scan_regex ()
           then ()
           else if
             jsx && c = '<' && jsx_position ()
             && (ident_start (at (!pos + 1)) || at (!pos + 1) = '>')
             && scan_jsx ()
           then ()
           else begin
             let multi =
               List.find_opt
                 (fun p ->
                   starts_at !pos p
                   && not (p = "?." && at (!pos + 2) >= '0'
                           && at (!pos + 2) <= '9'))
                 puncts
             in
             match multi with
             | Some p ->
                 pos := !pos + String.length p;
                 emit (Oi_punct p) start !pos
             | None ->
                 incr pos;
                 if c = '{' then incr depth
                 else if c = '}' then decr depth;
                 emit (Oi_punct (String.make 1 c)) start !pos
           end);
          loop ()
        end
      end
    in
    loop ()
  and scan_template () =
    let start = ref !pos in
    incr pos;
    let rec chunk () =
      if !pos >= n then emit Oi_other !start !pos
      else
        let c = content.[!pos] in
        if c = '\\' then begin
          pos := min n (!pos + 2);
          chunk ()
        end
        else if c = '`' then begin
          incr pos;
          emit Oi_other !start !pos
        end
        else if c = '$' && at (!pos + 1) = '{' then begin
          emit Oi_other !start !pos;
          emit (Oi_punct "{") !pos (!pos + 2);
          pos := !pos + 2;
          scan_code ~stop_brace:true;
          start := !pos;
          chunk ()
        end
        else begin
          incr pos;
          chunk ()
        end
    in
    chunk ()
  and scan_jsx () =
    (* attempt a JSX element at '<'; on any mismatch restore
       and return false so '<' lexes as an operator (generic
       arrow <T,> / <T extends X> in .tsx land here) *)
    let saved_pos = !pos in
    let saved_toks = !toks in
    let saved_jsx = !has_jsx in
    let bail () =
      pos := saved_pos;
      toks := saved_toks;
      has_jsx := saved_jsx;
      false
    in
    let scan_name ~allow_hyphen =
      (* one name segment, emitted as an identifier; JSX tag
         and attribute names count as used in the reference *)
      if ident_start (at !pos) then begin
        let start = !pos in
        while
          !pos < n
          && (ident_char content.[!pos]
              || (allow_hyphen && content.[!pos] = '-'))
        do
          incr pos
        done;
        emit
          (Oi_ident (String.sub content start (!pos - start)))
          start !pos;
        true
      end
      else false
    in
    let scan_tag_name () =
      (* Foo, Foo.Bar, ns:Tag, my-element *)
      if not (scan_name ~allow_hyphen:true) then false
      else
        let rec segments () =
          let c = at !pos in
          if (c = '.' || c = ':') && ident_start (at (!pos + 1))
          then begin
            emit (Oi_punct (String.make 1 c)) !pos (!pos + 1);
            incr pos;
            ignore (scan_name ~allow_hyphen:true);
            segments ()
          end
        in
        segments ();
        true
    in
    let rec element () =
      (* at '<', next is ident-start or '>' (fragment) *)
      let lt = !pos in
      incr pos;
      emit (Oi_punct "<") lt !pos;
      if at !pos = '>' then begin
        incr pos;
        emit (Oi_punct ">") (!pos - 1) !pos;
        has_jsx := true;
        children ()
      end
      else if not (scan_tag_name ()) then false
      else begin
        has_jsx := true;
        attributes ()
      end
    and attributes () =
      skip_trivia ();
      if starts_at !pos "/>" then begin
        emit (Oi_punct "/>") !pos (!pos + 2);
        pos := !pos + 2;
        true
      end
      else if at !pos = '>' then begin
        incr pos;
        emit (Oi_punct ">") (!pos - 1) !pos;
        children ()
      end
      else if at !pos = '{' then begin
        emit (Oi_punct "{") !pos (!pos + 1);
        incr pos;
        scan_code ~stop_brace:true;
        attributes ()
      end
      else if ident_start (at !pos) then begin
        (* attribute name; a leading extends means this was
           a generic parameter list, not JSX *)
        let name_start = !pos in
        if not (scan_name ~allow_hyphen:true) then false
        else if
          String.sub content name_start (!pos - name_start)
          = "extends"
        then false
        else begin
          if at !pos = ':' && ident_start (at (!pos + 1)) then begin
            emit (Oi_punct ":") !pos (!pos + 1);
            incr pos;
            ignore (scan_name ~allow_hyphen:true)
          end;
          skip_trivia ();
          if at !pos = '=' then begin
            emit (Oi_punct "=") !pos (!pos + 1);
            incr pos;
            skip_trivia ();
            let c = at !pos in
            if c = '"' || c = '\'' then begin
              scan_string ();
              attributes ()
            end
            else if c = '{' then begin
              emit (Oi_punct "{") !pos (!pos + 1);
              incr pos;
              scan_code ~stop_brace:true;
              attributes ()
            end
            else false
          end
          else attributes ()
        end
      end
      else false
    and children () =
      if !pos >= n then false
      else if starts_at !pos "</" then begin
        emit (Oi_punct "</") !pos (!pos + 2);
        pos := !pos + 2;
        if at !pos = '>' then begin
          incr pos;
          emit (Oi_punct ">") (!pos - 1) !pos;
          true
        end
        else if scan_tag_name () then begin
          skip_trivia ();
          if at !pos = '>' then begin
            incr pos;
            emit (Oi_punct ">") (!pos - 1) !pos;
            true
          end
          else false
        end
        else false
      end
      else if
        at !pos = '<'
        && (ident_start (at (!pos + 1)) || at (!pos + 1) = '>')
      then
        (* nested element; if it does not parse, the '<' is
           JSX text (reference would report a syntax error) *)
        if element () then children ()
        else begin
          incr pos;
          children ()
        end
      else if at !pos = '{' then begin
        emit (Oi_punct "{") !pos (!pos + 1);
        incr pos;
        scan_code ~stop_brace:true;
        children ()
      end
      else begin
        incr pos;
        children ()
      end
    in
    if element () then true else bail ()
  in
  if starts_at 0 "#!" then
    while !pos < n && content.[!pos] <> '\n' do
      incr pos
    done;
  scan_code ~stop_brace:false;
  (Array.of_list (List.rev !toks), !has_jsx)

type oi_named = {
  oi_name : string;
  oi_prop : string option;
  oi_is_type : bool;
}

type oi_import = {
  oi_module : string;
  oi_type_only : bool;
  mutable oi_default : string option;
  mutable oi_namespace : string option;
  mutable oi_named : oi_named list;
  oi_side_effect : bool;
  oi_tok_first : int;
  oi_tok_last : int;
  oi_byte_first : int;
  oi_byte_last : int;
}

(* JS String.localeCompare approximation: case-insensitive,
   punctuation-insensitive primary ordering (ICU), then
   case-insensitive full compare, lowercase before uppercase.
   Exact ICU tertiary order for near-equal names may differ. *)
let oi_collate a b =
  let primary s =
    let buf = Buffer.create (String.length s) in
    String.iter
      (fun c ->
        if
          (c >= 'a' && c <= 'z')
          || (c >= 'A' && c <= 'Z')
          || (c >= '0' && c <= '9')
          || Char.code c >= 0x80
        then Buffer.add_char buf (Char.lowercase_ascii c))
      s;
    Buffer.contents buf
  in
  match String.compare (primary a) (primary b) with
  | 0 -> (
      match
        String.compare
          (String.lowercase_ascii a)
          (String.lowercase_ascii b)
      with
      | 0 -> String.compare b a
      | c -> c)
  | c -> c

let oi_module_priority modu =
  if
    starts_with "node:" modu
    || List.mem modu
         [ "fs"; "path"; "os"; "crypto"; "http"; "https";
           "child_process"; "events"; "stream"; "util"; "url";
           "buffer" ]
  then 1
  else if not (starts_with "." modu) then
    if starts_with "@/" modu || starts_with "@codex-ui/" modu then 3
    else 2
  else if starts_with ".." modu then 4
  else if
    ends_with ".css" modu || ends_with ".scss" modu
    || ends_with ".less" modu
  then 6
  else 5

(* node path.extname semantics, lowercased *)
let oi_extension path =
  let base =
    match String.rindex_opt path '/' with
    | Some i -> String.sub path (i + 1) (String.length path - i - 1)
    | None -> path
  in
  match String.rindex_opt base '.' with
  | Some 0 | None -> ""
  | Some i ->
      String.lowercase_ascii
        (String.sub base i (String.length base - i))

(* returns (new_content, changed, removed, merged, summary),
   reference wording throughout *)
let organize_imports_in_content path content ~sort ~remove_unused
    ~merge_duplicates =
  let ext = oi_extension path in
  if
    not
      (List.mem ext
         [ ".ts"; ".tsx"; ".js"; ".jsx"; ".mts"; ".cts"; ".mjs";
           ".cjs" ])
  then
    ( content,
      false,
      0,
      0,
      Printf.sprintf
        "Skipped: %s is not a JavaScript/TypeScript file." path )
  else
    let jsx = ext = ".tsx" || ext = ".jsx" in
    let toks, has_jsx = oi_lex ~jsx content in
    let ntok = Array.length toks in
    let kind_at i =
      if i >= 0 && i < ntok then Some toks.(i).oi_kind else None
    in
    let ident_at i =
      match kind_at i with Some (Oi_ident name) -> Some name | _ -> None
    in
    let punct_at i p = kind_at i = Some (Oi_punct p) in
    (* parse one import declaration starting at token i
       (the import keyword); None means it is not one
       (dynamic import, import.meta, import-equals, or
       malformed -- the reference TS error recovery may
       still salvage partial declarations, this port does
       not) *)
    let parse_import i =
      let parse_named j type_only =
        (* j at '{'; returns (named, index after '}') *)
        let rec elements k acc =
          match kind_at k with
          | Some (Oi_punct "}") -> Some (List.rev acc, k + 1)
          | Some (Oi_punct ",") -> elements (k + 1) acc
          | Some (Oi_string prop) ->
              if ident_at (k + 1) = Some "as" then
                match ident_at (k + 2) with
                | Some name ->
                    elements (k + 3)
                      ({ oi_name = name;
                         oi_prop = Some prop;
                         oi_is_type = type_only }
                       :: acc)
                | None -> None
              else None
          | Some (Oi_ident "type") -> (
              match kind_at (k + 1) with
              | Some (Oi_ident name) when name <> "as" ->
                  if ident_at (k + 2) = Some "as" then
                    match ident_at (k + 3) with
                    | Some alias ->
                        elements (k + 4)
                          ({ oi_name = alias;
                             oi_prop = Some name;
                             oi_is_type = true }
                           :: acc)
                    | None -> None
                  else
                    elements (k + 2)
                      ({ oi_name = name;
                         oi_prop = None;
                         oi_is_type = true }
                       :: acc)
              | Some (Oi_string prop) ->
                  if ident_at (k + 2) = Some "as" then
                    match ident_at (k + 3) with
                    | Some name ->
                        elements (k + 4)
                          ({ oi_name = name;
                             oi_prop = Some prop;
                             oi_is_type = true }
                           :: acc)
                    | None -> None
                  else None
              | Some (Oi_ident "as") -> (
                  match ident_at (k + 2) with
                  | Some alias ->
                      elements (k + 3)
                        ({ oi_name = alias;
                           oi_prop = Some "type";
                           oi_is_type = type_only }
                         :: acc)
                  | None -> None)
              | _ ->
                  elements (k + 1)
                    ({ oi_name = "type";
                       oi_prop = None;
                       oi_is_type = type_only }
                     :: acc))
          | Some (Oi_ident name) ->
              if ident_at (k + 1) = Some "as" then
                match ident_at (k + 2) with
                | Some alias ->
                    elements (k + 3)
                      ({ oi_name = alias;
                         oi_prop = Some name;
                         oi_is_type = type_only }
                       :: acc)
                | None -> None
              else
                elements (k + 1)
                  ({ oi_name = name;
                     oi_prop = None;
                     oi_is_type = type_only }
                   :: acc)
          | _ -> None
        in
        elements (j + 1) []
      in
      let parse_bindings j type_only =
        (* '{' named or '* as ns' at j *)
        if punct_at j "{" then
          match parse_named j type_only with
          | Some (named, after) -> Some (None, named, after)
          | None -> None
        else if punct_at j "*" && ident_at (j + 1) = Some "as" then
          match ident_at (j + 2) with
          | Some ns -> Some (Some ns, [], j + 3)
          | None -> None
        else None
      in
      let parse_clause j =
        (* returns (type_only, default, namespace, named,
           next index) *)
        match kind_at j with
        | Some (Oi_punct "{") | Some (Oi_punct "*") -> (
            match parse_bindings j false with
            | Some (ns, named, after) ->
                Some (false, None, ns, named, after)
            | None -> None)
        | Some (Oi_ident "type") -> (
            match kind_at (j + 1) with
            | Some (Oi_punct "{") | Some (Oi_punct "*") -> (
                match parse_bindings (j + 1) true with
                | Some (ns, named, after) ->
                    Some (true, None, ns, named, after)
                | None -> None)
            | Some (Oi_ident name) when name <> "from" ->
                (* import type Foo [, {...}] from ... *)
                if punct_at (j + 2) "," then
                  match parse_bindings (j + 3) true with
                  | Some (ns, named, after) ->
                      Some (true, Some name, ns, named, after)
                  | None -> None
                else Some (true, Some name, None, [], j + 2)
            | _ ->
                (* import type from ... / import type, {...}:
                   default binding literally named type *)
                if punct_at (j + 1) "," then
                  match parse_bindings (j + 2) false with
                  | Some (ns, named, after) ->
                      Some (false, Some "type", ns, named, after)
                  | None -> None
                else Some (false, Some "type", None, [], j + 1))
        | Some (Oi_ident "from")
          when (match kind_at (j + 1) with
                | Some (Oi_string _) -> true
                | _ -> false) ->
            (* import  from "mod": the empty-clause form the
               reference render itself emits for a kept empty
               named import; accept it back as no bindings so
               a second organize drops it like the reference
               splice (default named from is import from,
               {...} / import from from "mod", handled below) *)
            Some (false, None, None, [], j)
        | Some (Oi_ident name) ->
            if punct_at (j + 1) "," then
              match parse_bindings (j + 2) false with
              | Some (ns, named, after) ->
                  Some (false, Some name, ns, named, after)
              | None -> None
            else Some (false, Some name, None, [], j + 1)
        | _ -> None
      in
      let finish type_only default ns named side_effect modu after =
        (* optional with/assert attributes (dropped on
           render, like the reference), optional semicolon *)
        let after =
          match ident_at after with
          | Some ("with" | "assert") when punct_at (after + 1) "{" ->
              let rec skip k depth =
                if k >= ntok then k
                else if punct_at k "{" then skip (k + 1) (depth + 1)
                else if punct_at k "}" then
                  if depth = 1 then k + 1 else skip (k + 1) (depth - 1)
                else skip (k + 1) depth
              in
              skip (after + 1) 0
          | _ -> after
        in
        let after =
          if punct_at after ";" then after + 1 else after
        in
        if after - 1 < i then None
        else
          Some
            { oi_module = modu;
              oi_type_only = type_only;
              oi_default = default;
              oi_namespace = ns;
              oi_named = named;
              oi_side_effect = side_effect;
              oi_tok_first = i;
              oi_tok_last = after - 1;
              oi_byte_first = toks.(i).oi_start;
              oi_byte_last = toks.(after - 1).oi_stop }
      in
      match kind_at (i + 1) with
      | Some (Oi_string modu) ->
          if modu = "" then None
          else finish false None None [] true modu (i + 2)
      | _ -> (
          match parse_clause (i + 1) with
          | Some (type_only, default, ns, named, after)
            when ident_at after = Some "from" -> (
              match kind_at (after + 1) with
              | Some (Oi_string modu) when modu <> "" ->
                  finish type_only default ns named false modu
                    (after + 2)
              | _ -> None)
          | _ -> None)
    in
    (* collect top-level import declarations *)
    let imports = ref [] in
    let in_import = Array.make ntok false in
    let brace = ref 0 and paren = ref 0 and bracket = ref 0 in
    let i = ref 0 in
    while !i < ntok do
      let parsed =
        if
          !brace = 0 && !paren = 0 && !bracket = 0
          && ident_at !i = Some "import"
          && not (punct_at (!i - 1) "." || punct_at (!i - 1) "?.")
          && ident_at (!i - 1) <> Some "export"
        then parse_import !i
        else None
      in
      match parsed with
      | Some imp ->
          imports := imp :: !imports;
          for k = imp.oi_tok_first to imp.oi_tok_last do
            in_import.(k) <- true
          done;
          i := imp.oi_tok_last + 1
      | None ->
          (match kind_at !i with
           | Some (Oi_punct "{") -> incr brace
           | Some (Oi_punct "}") -> decr brace
           | Some (Oi_punct "(") -> incr paren
           | Some (Oi_punct ")") -> decr paren
           | Some (Oi_punct "[") -> incr bracket
           | Some (Oi_punct "]") -> decr bracket
           | _ -> ());
          incr i
    done;
    let imports = List.rev !imports in
    if imports = [] then
      ( content,
        false,
        0,
        0,
        Printf.sprintf "No imports found in %s." path )
    else
      (* used identifiers from everything that is not a
         top-level import declaration, with the reference
         parent-based exclusions approximated by token
         context (object-literal keys/methods, property
         accesses, class property/method names). Type-literal
         property names after ':' in annotations may be
         misread as object keys; see README. *)
      let used = Hashtbl.create 64 in
      let hard_keywords =
        [ "break"; "case"; "catch"; "class"; "const"; "continue";
          "debugger"; "default"; "delete"; "do"; "else"; "enum";
          "export"; "extends"; "false"; "finally"; "for";
          "function"; "if"; "import"; "in"; "instanceof"; "new";
          "null"; "return"; "super"; "switch"; "this"; "throw";
          "true"; "try"; "typeof"; "var"; "void"; "while"; "with";
          "yield"; "let"; "await"; "implements"; "interface";
          "package"; "private"; "protected"; "public" ]
      in
      let modifiers =
        [ "async"; "get"; "set"; "static"; "private"; "public";
          "protected"; "readonly"; "abstract"; "declare";
          "override"; "accessor" ]
      in
      (* matching close paren index, for parameter lists *)
      let matching_paren open_i =
        let rec go k depth =
          if k >= ntok then ntok - 1
          else if punct_at k "(" then go (k + 1) (depth + 1)
          else if punct_at k ")" then
            if depth = 1 then k else go (k + 1) (depth - 1)
          else go (k + 1) depth
        in
        go open_i 0
      in
      let is_params open_i =
        let close_i = matching_paren open_i in
        let after = kind_at (close_i + 1) in
        match ident_at (open_i - 1) with
        | Some ("function" | "catch") -> true
        | Some ("if" | "for" | "while" | "switch" | "with") -> false
        | _ ->
            after = Some (Oi_punct "=>")
            || (after = Some (Oi_punct "{")
                && (match kind_at (open_i - 1) with
                    | Some (Oi_ident _) | Some (Oi_string _)
                    | Some Oi_other
                    | Some (Oi_punct (")" | "]" | ">")) -> true
                    | _ -> false))
            || ident_at (open_i - 2) = Some "function"
      in
      (* brace frames: object literal, class body, pattern,
         other; each with its brace depth *)
      let frames : (string * int) list ref = ref [] in
      let parens : bool list ref = ref [] in
      let depth = ref 0 in
      let paren_depth = ref 0 in
      let pending_class = ref (-1) in
      let pending_type = ref false in
      let frame_at_direct () =
        match !frames with
        | (frame, frame_depth) :: _ when frame_depth = !depth ->
            Some frame
        | _ -> None
      in
      for idx = 0 to ntok - 1 do
        let prev = kind_at (idx - 1) in
        let next = kind_at (idx + 1) in
        (match kind_at idx with
         | Some (Oi_punct "(") ->
             parens := is_params idx :: !parens;
             incr paren_depth
         | Some (Oi_punct ")") ->
             parens :=
               (match !parens with _ :: rest -> rest | [] -> []);
             decr paren_depth
         | Some (Oi_punct "{") ->
             incr depth;
             let frame =
               if !pending_class = !paren_depth then begin
                 pending_class := -1;
                 "class"
               end
               else if !pending_type then "other"
               else
                 match prev with
                 | Some (Oi_ident ("const" | "let" | "var")) ->
                     "pattern"
                 | Some (Oi_punct ("(" | ","))
                   when (match !parens with
                         | true :: _ -> true
                         | _ -> false) ->
                     "pattern"
                 | Some (Oi_punct ":")
                   when (match !frames with
                         | ("pattern", _) :: _ -> true
                         | _ -> false) ->
                     "pattern"
                 | Some
                     (Oi_punct
                        ("=" | "(" | "," | ":" | "?" | "[" | "!"
                        | "~" | "+" | "-" | "*" | "/" | "%" | "&"
                        | "|" | "^" | "<" | ">" | "==" | "==="
                        | "!=" | "!==" | "<=" | ">=" | "&&" | "||"
                        | "??" | "..." | "**" | "<<" | ">>" | ">>>"
                        | "+=" | "-=" | "*=" | "/=" | "%=" | "&="
                        | "|=" | "^=")) ->
                     "object"
                 | Some
                     (Oi_ident
                        ("return" | "case" | "typeof" | "void"
                        | "delete" | "new" | "in" | "of"
                        | "instanceof" | "yield" | "await" | "throw")) ->
                     "object"
                 | _ -> "other"
             in
             frames := (frame, !depth) :: !frames
         | Some (Oi_punct "}") ->
             frames :=
               (match !frames with _ :: rest -> rest | [] -> []);
             decr depth
         | Some (Oi_punct ";") ->
             if !depth = 0 then begin
               pending_class := -1;
               pending_type := false
             end
         | Some (Oi_ident "class")
           when prev <> Some (Oi_punct ".")
                && prev <> Some (Oi_punct "?.")
                && next <> Some (Oi_punct ":")
                && next <> Some (Oi_punct "(") ->
             pending_class := !paren_depth
         | Some (Oi_ident "type")
           when !depth = 0
                && (match prev with
                    | None | Some (Oi_punct (";" | "}"))
                    | Some (Oi_ident ("export" | "declare")) -> true
                    | _ -> false)
                && (match next with
                    | Some (Oi_ident _) -> true
                    | _ -> false) ->
             pending_type := true
         | Some (Oi_ident name)
           when not in_import.(idx)
                && not (List.mem name hard_keywords) ->
             let direct = frame_at_direct () in
             let member_start =
               match prev with
               | Some (Oi_punct ("{" | "}" | ";" | "*" | ",")) -> true
               | Some (Oi_ident m) -> List.mem m modifiers
               | _ -> false
             in
             let excluded =
               prev = Some (Oi_punct ".")
               || prev = Some (Oi_punct "?.")
               ||
               match direct with
               | Some "object" ->
                   (* { key: v } / { key() {} } / { async key() }
                      / { *key() }; accessors { get key() }
                      count, as in the reference *)
                   (member_start
                    && (next = Some (Oi_punct ":")
                        || next = Some (Oi_punct "("))
                    && prev <> Some (Oi_ident "get")
                    && prev <> Some (Oi_ident "set"))
                   || (List.mem name modifiers
                       && (match next with
                           | Some (Oi_ident _) -> true
                           | Some (Oi_punct ("*" | "[")) -> true
                           | _ -> false))
               | Some "class" ->
                   (member_start
                    && (match next with
                        | Some
                            (Oi_punct
                               ("=" | ":" | ";" | "?" | "!" | "("
                               | "<")) -> true
                        | _ -> false)
                    && prev <> Some (Oi_ident "get")
                    && prev <> Some (Oi_ident "set"))
                   || (List.mem name modifiers
                       && (match next with
                           | Some (Oi_ident _) -> true
                           | Some (Oi_punct ("*" | "[" | "{")) -> true
                           | _ -> false))
               | _ -> false
             in
             if not excluded then Hashtbl.replace used name ()
         | _ -> ())
      done;
      if has_jsx then Hashtbl.replace used "React" ();
      let is_used name = Hashtbl.mem used name in
      (* remove unused specifiers; a fully unused import is
         dropped entirely (side-effect imports always kept) *)
      let removed = ref 0 in
      let parsed =
        List.filter_map
          (fun imp ->
            if imp.oi_side_effect || not remove_unused then Some imp
            else begin
              (match imp.oi_default with
               | Some name when not (is_used name) ->
                   incr removed;
                   imp.oi_default <- None
               | _ -> ());
              (match imp.oi_namespace with
               | Some name when not (is_used name) ->
                   incr removed;
                   imp.oi_namespace <- None
               | _ -> ());
              let before = List.length imp.oi_named in
              imp.oi_named <-
                List.filter
                  (fun named -> is_used named.oi_name)
                  imp.oi_named;
              removed := !removed + (before - List.length imp.oi_named);
              if
                imp.oi_default = None && imp.oi_namespace = None
                && imp.oi_named = []
              then None
              else Some imp
            end)
          imports
      in
      (* merge duplicate named-only imports of one module,
         type-only and value separately, dedupe by local
         name, first occurrence keeps the position *)
      let merged = ref 0 in
      let final =
        let table : (string, oi_import) Hashtbl.t =
          Hashtbl.create 16
        in
        List.filter_map
          (fun imp ->
            if
              imp.oi_side_effect || imp.oi_namespace <> None
              || imp.oi_default <> None || not merge_duplicates
            then Some imp
            else
              let key =
                (if imp.oi_type_only then "type:" else "val:")
                ^ imp.oi_module
              in
              match Hashtbl.find_opt table key with
              | Some existing ->
                  incr merged;
                  List.iter
                    (fun named ->
                      if
                        not
                          (List.exists
                             (fun e -> e.oi_name = named.oi_name)
                             existing.oi_named)
                      then
                        existing.oi_named <-
                          existing.oi_named @ [ named ])
                    imp.oi_named;
                  None
              | None ->
                  Hashtbl.replace table key imp;
                  Some imp)
          parsed
      in
      let final =
        if sort then
          List.stable_sort
            (fun a b ->
              match
                compare
                  (oi_module_priority a.oi_module)
                  (oi_module_priority b.oi_module)
              with
              | 0 -> oi_collate a.oi_module b.oi_module
              | c -> c)
            final
        else final
      in
      let rendered =
        List.map
          (fun imp ->
            if imp.oi_side_effect then
              Printf.sprintf "import \"%s\";" imp.oi_module
            else
              let parts = ref [] in
              (match imp.oi_default with
               | Some name -> parts := name :: !parts
               | None -> ());
              (match imp.oi_namespace with
               | Some name -> parts := ("* as " ^ name) :: !parts
               | None -> ());
              if imp.oi_named <> [] then begin
                let named =
                  List.stable_sort
                    (fun a b -> oi_collate a.oi_name b.oi_name)
                    imp.oi_named
                in
                let strings =
                  List.map
                    (fun named ->
                      let type_prefix =
                        if named.oi_is_type && not imp.oi_type_only
                        then "type "
                        else ""
                      in
                      match named.oi_prop with
                      | Some prop when prop <> named.oi_name ->
                          Printf.sprintf "%s%s as %s" type_prefix prop
                            named.oi_name
                      | _ -> type_prefix ^ named.oi_name)
                    named
                in
                parts :=
                  ("{ " ^ String.concat ", " strings ^ " }") :: !parts
              end;
              Printf.sprintf "import %s%s from \"%s\";"
                (if imp.oi_type_only then "type " else "")
                (String.concat ", " (List.rev !parts))
                imp.oi_module)
          final
      in
      let eol = if contains content "\r\n" then "\r\n" else "\n" in
      let first = List.hd imports in
      let last = List.nth imports (List.length imports - 1) in
      let before =
        String.sub content 0 first.oi_byte_first
      in
      let after =
        String.sub content last.oi_byte_last
          (String.length content - last.oi_byte_last)
      in
      let after =
        if starts_with "\r\n" after then
          String.sub after 2 (String.length after - 2)
        else if starts_with "\n" after then
          String.sub after 1 (String.length after - 1)
        else after
      in
      (* JS trimStart: leading whitespace only *)
      let after =
        let rec lead i =
          if
            i < String.length after
            && List.mem after.[i]
                 [ ' '; '\t'; '\n'; '\r'; '\x0b'; '\x0c' ]
          then lead (i + 1)
          else i
        in
        let i = lead 0 in
        String.sub after i (String.length after - i)
      in
      let new_content =
        before ^ String.concat eol rendered ^ eol ^ eol ^ after
      in
      ( new_content,
        new_content <> content,
        !removed,
        !merged,
        Printf.sprintf
          "Organized imports in %s: removed %d unused \
           specifier(s), merged %d duplicate module(s)."
          path !removed !merged )

let organize_imports_action cfg ~workspace input =
  let raw_path = Option.value (pick_path input) ~default:"" in
  (* reference: trim, backslashes become slashes *)
  let path =
    String.map (fun c -> if c = '\\' then '/' else c) (String.trim raw_path)
  in
  if path = "" then
    Error "path parameter is required for organize_imports"
  else
    match check_write cfg ~workspace path with
    | Error e -> Error e
    | Ok () -> (
        let abs = absolutize ~workspace path in
        if not (try ignore (Unix.lstat abs); true with _ -> false) then
          Error ("File does not exist: " ^ path)
        else
          try
            let stat = Unix.stat abs in
            if stat.Unix.st_kind <> Unix.S_REG then
              Error
                (Printf.sprintf
                   "sa_vm_run organize_imports: %s is not a regular \
                    file"
                   path)
            else
              let bool_field snake camel default =
                Option.value
                  (match get_bool snake input with
                   | Some b -> Some b
                   | None -> get_bool camel input)
                  ~default
              in
              let sort = bool_field "sort" "sort" true in
              let remove_unused =
                bool_field "remove_unused" "removeUnused" true
              in
              let merge_duplicates =
                bool_field "merge_duplicates" "mergeDuplicates" true
              in
              let dry_run = bool_field "dry_run" "dryRun" false in
              let compute content =
                organize_imports_in_content path content ~sort
                  ~remove_unused ~merge_duplicates
              in
              (* read first unlocked: a dry-run or no-change
                 result must succeed on a read-only file; only
                 an actual write takes the cross-process write
                 lock, then re-reads and recomputes under it *)
              let _, changed, removed, merged, summary =
                compute (read_whole abs)
              in
              let outcome =
                if changed && not dry_run then
                  with_write_locks [ abs ] (fun fds ->
                      let current =
                        match fds with
                        | [ (_, fd) ] -> read_all_fd fd
                        | _ -> read_whole abs
                      in
                      let new_content, changed, removed, merged,
                          summary =
                        compute current
                      in
                      if not changed then
                        Ok (changed, removed, merged, summary, None)
                      else
                        match backup_file cfg ~workspace abs with
                        | Error e -> Error e
                        | Ok backup ->
                            write_preserving_perm abs new_content;
                            Ok
                              (changed, removed, merged, summary, backup))
                else Ok (changed, removed, merged, summary, None)
              in
              match outcome with
              | Error e -> Error e
              | Ok (changed, removed, merged, summary, backup) ->
                  let mode =
                    if dry_run then "DRY-RUN (preview only)"
                    else "APPLIED"
                  in
                  let output =
                    Printf.sprintf "[organize_imports] %s: %s" mode
                      summary
                  in
                  Ok
                    (result_json ~action:"organize_imports"
                       ([
                          ("path", Json.String path);
                          ("changed", Json.Bool changed);
                          ("dry_run", Json.Bool dry_run);
                          ( "removed_count",
                            Json.Number (string_of_int removed) );
                          ( "merged_count",
                            Json.Number (string_of_int merged) );
                          ("output", Json.String output);
                          ( "saVmEvents",
                            Json.Array
                              [
                                Json.Object
                                  [
                                    ( "timestamp",
                                      Json.Number
                                        (string_of_int
                                           (int_of_float
                                              (Unix.gettimeofday ()
                                              *. 1000.))) );
                                    ( "type",
                                      Json.String "imports_organized" );
                                    ("filePath", Json.String path);
                                    ("changed", Json.Bool changed);
                                    ( "removedCount",
                                      Json.Number
                                        (string_of_int removed) );
                                    ( "mergedCount",
                                      Json.Number
                                        (string_of_int merged) );
                                    ("dryRun", Json.Bool dry_run);
                                  ];
                              ] );
                        ]
                       @
                       match backup with
                       | Some dest -> [ ("backup", Json.String dest) ]
                       | None -> []))
          with
          | Sys_error message -> Error ("sa_vm_run: " ^ message)
          | Unix.Unix_error (err, _, _) ->
              Error
                ("sa_vm_run organize_imports: " ^ path ^ ": "
                ^ Unix.error_message err)
          | exn ->
              Error
                ("sa_vm_run organize_imports: "
                ^ Printexc.to_string exn))

(* unified diff apply: multi-file, context-verified hunks.
   Also accepts the Codex *** Begin Patch envelope by
   translating its file sections into the same hunk model. *)
type hunk = {
  old_start : int;
  old_count : int; (* -1 when unknown (Begin Patch) *)
  lines : (char * string) list; (* ' ', '+', '-' *)
}

type file_patch = {
  old_path : string option;
  new_path : string option;
  hunks : hunk list;
  add_content : string list option;
  delete : bool;
  copy : bool; (* copy from/to: keep the source *)
  new_mode : int option; (* git mode change / new file mode *)
}

let empty_file_patch =
  {
    old_path = None;
    new_path = None;
    hunks = [];
    add_content = None;
    delete = false;
    copy = false;
    new_mode = None;
  }

let strip_diff_prefix path =
  let path = String.trim path in
  let path =
    match String.index_opt path '\t' with
    | Some i -> String.sub path 0 i
    | None -> path
  in
  if starts_with "a/" path || starts_with "b/" path then
    String.sub path 2 (String.length path - 2)
  else path

(* Strict unified-diff parse. Returns (files, error): a
   corrupt hunk (bad header, truncated counts, stray lines
   after a completed hunk, invalid line prefix) or a binary
   diff is an explicit error for the WHOLE patch, never a
   silently partial apply. Git rename/copy/mode sections
   are understood, including pure renames with no hunks. *)
let parse_unified patch =
  let lines = split_lines patch in
  let files = ref [] in
  let current = ref None in
  let hunk_lines = ref [] in
  let hunk_start = ref 0 in
  let hunk_old_count = ref (-1) in
  let remaining_old = ref 0 in
  let remaining_new = ref 0 in
  let saw_hunk_header = ref false in
  let pending_diff = ref None in
  let parse_error = ref None in
  let set_error message =
    if !parse_error = None then parse_error := Some message
  in
  let flush_hunk () =
    match !current with
    | Some file when !hunk_lines <> [] ->
        current :=
          Some
            {
              file with
              hunks =
                file.hunks
                @ [
                    {
                      old_start = !hunk_start;
                      old_count = !hunk_old_count;
                      lines = List.rev !hunk_lines;
                    };
                  ];
            };
        hunk_lines := []
    | _ -> hunk_lines := []
  in
  let flush_file () =
    flush_hunk ();
    match !current with
    | Some file ->
        files := file :: !files;
        current := None
    | None -> ()
  in
  let ensure_current () =
    match !current with
    | Some file -> file
    | None ->
        let file =
          match !pending_diff with
          | Some (old_path, new_path) ->
              {
                empty_file_patch with
                old_path = Some old_path;
                new_path = Some new_path;
              }
          | None -> empty_file_patch
        in
        current := Some file;
        file
  in
  let parse_mode text =
    try Some (int_of_string ("0o" ^ String.trim text)) with _ -> None
  in
  List.iter
    (fun line ->
      if !remaining_old > 0 || !remaining_new > 0 then begin
        (* inside a hunk: ---/+++ lines are removed/added
           content, not file headers *)
        let kind, text =
          if line = "" then (' ', "")
          else (line.[0], String.sub line 1 (String.length line - 1))
        in
        (match kind with
         | ' ' -> decr remaining_old; decr remaining_new
         | '-' -> decr remaining_old
         | '+' -> decr remaining_new
         | '\\' -> () (* \ No newline at end of file *)
         | _ ->
             set_error
               ("sa_vm_run apply_patch: corrupt hunk line \
                 (expected ' ', '+' or '-'): " ^ line));
        if kind = ' ' || kind = '+' || kind = '-' then
          hunk_lines := (kind, text) :: !hunk_lines
      end
      else if starts_with "diff --git " line then begin
        flush_file ();
        saw_hunk_header := false;
        let rest = String.sub line 11 (String.length line - 11) in
        pending_diff :=
          (match
             let rec find_b i =
               if i + 3 <= String.length rest
                  && String.sub rest i 3 = " b/"
               then Some i
               else if i < String.length rest then find_b (i + 1)
               else None
             in
             find_b 0
           with
           | Some i ->
               Some
                 ( strip_diff_prefix (String.sub rest 0 i),
                   strip_diff_prefix
                     (String.sub rest (i + 1)
                        (String.length rest - i - 1)) )
           | None -> None)
      end
      else if
        starts_with "Binary files " line
        || starts_with "GIT binary patch" line
      then
        set_error
          "sa_vm_run apply_patch: binary diffs are not \
           supported (no file was changed); use write_file \
           for binary content"
      else if starts_with "rename from " line then begin
        let file = ensure_current () in
        current :=
          Some
            {
              file with
              old_path =
                Some
                  (String.trim
                     (String.sub line 12 (String.length line - 12)));
            }
      end
      else if starts_with "rename to " line then begin
        let file = ensure_current () in
        current :=
          Some
            {
              file with
              new_path =
                Some
                  (String.trim
                     (String.sub line 10 (String.length line - 10)));
            }
      end
      else if starts_with "copy from " line then begin
        let file = ensure_current () in
        current :=
          Some
            {
              file with
              copy = true;
              old_path =
                Some
                  (String.trim
                     (String.sub line 10 (String.length line - 10)));
            }
      end
      else if starts_with "copy to " line then begin
        let file = ensure_current () in
        current :=
          Some
            {
              file with
              copy = true;
              new_path =
                Some
                  (String.trim
                     (String.sub line 8 (String.length line - 8)));
            }
      end
      else if starts_with "old mode " line then begin
        ignore (ensure_current ())
      end
      else if starts_with "new mode " line then begin
        let file = ensure_current () in
        current :=
          Some
            {
              file with
              new_mode =
                parse_mode (String.sub line 9 (String.length line - 9));
            }
      end
      else if starts_with "new file mode " line then begin
        let file = ensure_current () in
        current :=
          Some
            {
              file with
              new_mode =
                parse_mode (String.sub line 14 (String.length line - 14));
            }
      end
      else if starts_with "--- " line then begin
        let path =
          strip_diff_prefix (String.sub line 4 (String.length line - 4))
        in
        (match !current with
         | Some file
           when file.hunks = [] && !hunk_lines = []
                && (file.old_path = Some path
                    || file.old_path = None
                    (* new file mode section: pending paths
                       came from diff --git, --- is /dev/null *)
                    || path = "/dev/null") ->
             (* rename/copy/mode section header for the same
                file: merge instead of splitting *)
             current :=
               Some
                 {
                   file with
                   old_path =
                     (if path = "/dev/null" then None else Some path);
                 }
         | _ ->
             flush_file ();
             saw_hunk_header := false;
             hunk_start := 0;
             hunk_old_count := -1;
             current :=
               Some
                 {
                   empty_file_patch with
                   old_path =
                     (if path = "/dev/null" then None else Some path);
                 })
      end
      else if starts_with "+++ " line then begin
        let path =
          strip_diff_prefix (String.sub line 4 (String.length line - 4))
        in
        match !current with
        | Some file ->
            current :=
              Some
                {
                  file with
                  new_path =
                    (if path = "/dev/null" then None else Some path);
                  delete = path = "/dev/null";
                }
        | None ->
            set_error
              ("sa_vm_run apply_patch: '+++ ' header without a \
                preceding '--- ' header: " ^ line)
      end
      else if starts_with "@@" line then begin
        flush_hunk ();
        (* @@ -a[,b] +c[,d] @@ -- anything else is corrupt *)
        let header =
          try
            let re =
              Str.regexp
                "^@@ -\\([0-9]+\\)\\(,\\([0-9]+\\)\\)? \
                 \\+\\([0-9]+\\)\\(,\\([0-9]+\\)\\)? @@"
            in
            if Str.string_match re line 0 then
              let group i default =
                try int_of_string (Str.matched_group i line)
                with _ -> default
              in
              Some (group 1 1, group 3 1, group 6 1)
            else None
          with _ -> None
        in
        match header with
        | None ->
            set_error
              ("sa_vm_run apply_patch: corrupt hunk header: " ^ line)
        | Some (start, old_count, new_count) ->
            saw_hunk_header := true;
            hunk_start := start;
            hunk_old_count := old_count;
            remaining_old := old_count;
            remaining_new := new_count
      end
      else if line = "" then
        (* blank separator between sections; a blank context
           line inside a counted hunk is handled above *)
        ()
      else if !current <> None && String.length line > 0 then
        match line.[0] with
        | ' ' | '+' | '-' ->
            if !saw_hunk_header then
              set_error
                ("sa_vm_run apply_patch: patch line outside a \
                  hunk (hunk counts already satisfied): " ^ line)
            else
              (* headerless section: ---/+++ then +/- lines *)
              hunk_lines :=
                (line.[0], String.sub line 1 (String.length line - 1))
                :: !hunk_lines
        | '\\' -> () (* \ No newline at end of file *)
        | _ -> ())
    lines;
  if !remaining_old > 0 || !remaining_new > 0 then
    set_error
      (Printf.sprintf
         "sa_vm_run apply_patch: truncated hunk (header \
          counts not satisfied: %d old / %d new line(s) \
          missing)"
         !remaining_old !remaining_new);
  flush_file ();
  (List.rev !files, !parse_error)

let parse_begin_patch patch =
  let lines = split_lines patch in
  let files = ref [] in
  let current = ref None in
  let hunk_lines = ref [] in
  let flush_hunk () =
    match !current with
    | Some file when !hunk_lines <> [] ->
        current :=
          Some
            {
              file with
              hunks =
                file.hunks
                @ [ { old_start = 0; old_count = -1; lines = List.rev !hunk_lines } ];
            };
        hunk_lines := []
    | _ -> hunk_lines := []
  in
  let flush_file () =
    flush_hunk ();
    match !current with
    | Some file ->
        files := file :: !files;
        current := None
    | None -> ()
  in
  List.iter
    (fun line ->
      if starts_with "*** Add File: " line then begin
        flush_file ();
        let path =
          String.trim (String.sub line 14 (String.length line - 14))
        in
        current :=
          Some
            {
              empty_file_patch with
              old_path = None;
              new_path = Some path;
              hunks = [];
              add_content = Some [];
              delete = false;
            }
      end
      else if starts_with "*** Update File: " line then begin
        flush_file ();
        let path =
          String.trim (String.sub line 17 (String.length line - 17))
        in
        current :=
          Some
            {
              empty_file_patch with
              old_path = Some path;
              new_path = Some path;
              hunks = [];
              add_content = None;
              delete = false;
            }
      end
      else if starts_with "*** Delete File: " line then begin
        flush_file ();
        let path =
          String.trim (String.sub line 17 (String.length line - 17))
        in
        current :=
          Some
            {
              empty_file_patch with
              old_path = Some path;
              new_path = None;
              hunks = [];
              add_content = None;
              delete = true;
            }
      end
      else if starts_with "*** Move to: " line then begin
        let path =
          String.trim (String.sub line 13 (String.length line - 13))
        in
        match !current with
        | Some file -> current := Some { file with new_path = Some path }
        | None -> ()
      end
      else if starts_with "@@" line then flush_hunk ()
      else if starts_with "*** " line then ()
      else
        match !current with
        | Some ({ add_content = Some content; _ } as file)
          when line = "" ->
            current :=
              Some { file with add_content = Some (content @ [ "" ]) }
        | Some ({ add_content = Some content; _ } as file)
          when String.length line > 0 && line.[0] = '+' ->
            current :=
              Some
                {
                  file with
                  add_content =
                    Some
                      (content
                      @ [ String.sub line 1 (String.length line - 1) ]);
                }
        | Some _ when line = "" ->
            hunk_lines := (' ', "") :: !hunk_lines
        | Some _ when String.length line > 0 -> (
            match line.[0] with
            | ' ' | '+' | '-' ->
                hunk_lines :=
                  (line.[0], String.sub line 1 (String.length line - 1))
                  :: !hunk_lines
            | _ -> ())
        | _ -> ())
    lines;
  flush_file ();
  List.rev !files

let apply_hunks path original hunks =
  let lines = Array.of_list (split_lines original) in
  let total = Array.length lines in
  (* try to match one hunk at [start]; returns new cursor
     and produced lines, or None *)
  let try_at hunk start =
    let cursor = ref start in
    let out = ref [] in
    let ok = ref true in
    List.iter
      (fun (kind, text) ->
        if !ok then
          match kind with
          | '+' -> out := text :: !out
          | ' ' | '-' ->
              if !cursor < total && lines.(!cursor) = text then begin
                if kind = ' ' then out := text :: !out;
                incr cursor
              end
              else ok := false
          | _ -> ())
      hunk.lines;
    if !ok then Some (!cursor, List.rev !out) else None
  in
  let out = ref [] in
  let cursor = ref 0 in
  let error = ref None in
  List.iter
    (fun hunk ->
      if !error = None then begin
        let has_old =
          List.exists (fun (kind, _) -> kind = ' ' || kind = '-') hunk.lines
        in
        if not has_old then begin
          (* pure insertion: @@ -N,0 +M @@ inserts AFTER line
             N (N=0 inserts at the top) *)
          let at =
            if hunk.old_count = 0 then min total hunk.old_start
            else if hunk.old_start > 0 then min total (hunk.old_start - 1)
            else !cursor
          in
          let at = max at !cursor in
          for i = !cursor to at - 1 do
            out := lines.(i) :: !out
          done;
          cursor := at;
          List.iter
            (fun (kind, text) ->
              if kind = '+' then out := text :: !out)
            hunk.lines
        end
        else begin
          let preferred =
            if hunk.old_start > 0 then hunk.old_start - 1 else !cursor
          in
          let candidates =
            let rec range i acc =
              if i > total then List.rev acc else range (i + 1) (i :: acc)
            in
            let all = range !cursor [] in
            if List.mem preferred all then
              preferred :: List.filter (fun i -> i <> preferred) all
            else all
          in
          match
            List.find_map
              (fun start ->
                Option.map (fun result -> (start, result)) (try_at hunk start))
              candidates
          with
          | None ->
              error :=
                Some
                  ("sa_vm_run apply_patch: hunk context not found in "
                  ^ path)
          | Some (start, (new_cursor, produced)) ->
              for i = !cursor to start - 1 do
                out := lines.(i) :: !out
              done;
              List.iter (fun line -> out := line :: !out) produced;
              cursor := new_cursor
        end
      end)
    hunks;
  match !error with
  | Some e -> Error e
  | None ->
      for i = !cursor to total - 1 do
        out := lines.(i) :: !out
      done;
      let body = String.concat "\n" (List.rev !out) in
      Ok (if body = "" || ends_with "\n" original then body ^ "\n" else body)

let patch_action cfg ~workspace input =
  match first_string [ "patch"; "diff"; "content" ] input with
  | None -> Error "sa_vm_run apply_patch: missing patch"
  | Some patch -> (
      let patch =
        (* normalize CRLF patch text *)
        let buf = Buffer.create (String.length patch) in
        String.iteri
          (fun i c ->
            if
              c = '\r'
              && i + 1 < String.length patch
              && patch.[i + 1] = '\n'
            then ()
            else Buffer.add_char buf c)
          patch;
        Buffer.contents buf
      in
      let begin_patch_error =
        if contains patch "*** Begin Patch" then
          let lines =
            split_lines patch
            |> List.filter (fun line -> String.trim line <> "")
          in
          match (lines, List.rev lines) with
          | first :: _, last :: _
            when String.trim first = "*** Begin Patch"
                 && String.trim last = "*** End Patch" ->
              let unknown =
                List.find_opt
                  (fun line ->
                    starts_with "*** " line
                    && not
                         (starts_with "*** Begin Patch" line
                          || starts_with "*** End Patch" line
                          || starts_with "*** Add File: " line
                          || starts_with "*** Update File: " line
                          || starts_with "*** Delete File: " line
                          || starts_with "*** Move to: " line))
                  lines
              in
              (match unknown with
               | Some line ->
                   Some ("sa_vm_run apply_patch: unknown directive: " ^ line)
               | None -> None)
          | _ ->
              Some
                "sa_vm_run apply_patch: Begin Patch envelope must                  start with *** Begin Patch and end with *** End Patch"
        else None
      in
      match begin_patch_error with
      | Some e -> Error e
      | None ->
      let files, parse_error =
        if contains patch "*** Begin Patch" then
          (parse_begin_patch patch, None)
        else parse_unified patch
      in
      match parse_error with
      | Some e -> Error e
      | None ->
      let empty_section =
        List.find_opt
          (fun file ->
            (match file.add_content with
             | Some [] -> true
             | _ -> false)
            || (file.add_content = None && not file.delete
                && file.hunks = [] && file.new_mode = None
                && file.old_path = file.new_path))
          files
      in
      match empty_section with
      | Some _ ->
          Error
            "sa_vm_run apply_patch: empty Add/Update section (no \
             content lines)"
      | None ->
      if files = [] then
        Error "sa_vm_run apply_patch: no file patches found in input"
      else
        (* validate every path against policy before touching
           anything: a denied file aborts the whole patch *)
        let check file =
          let paths =
            List.filter_map Fun.id [ file.old_path; file.new_path ]
          in
          List.fold_left
            (fun acc path ->
              match acc with
              | Error _ -> acc
              | Ok () -> check_write cfg ~workspace path)
            (Ok ()) paths
        in
        match
          List.fold_left
            (fun acc file ->
              match acc with Error _ -> acc | Ok () -> check file)
            (Ok ()) files
        with
        | Error e -> Error e
        | Ok () -> (
            (* Lock every existing target, then plan every file
               in memory (sections for the same file chain on
               the planned content, not the stale disk copy);
               only write once all files validate. A write
               failure mid-apply rolls every touched file back
               to its snapshot. *)
            let lock_paths =
              List.concat_map
                (fun file ->
                  List.filter_map
                    (fun path ->
                      Option.map (absolutize ~workspace) path)
                    [ file.old_path; file.new_path ])
                files
            in
            try
              with_write_locks lock_paths (fun fds ->
                  let read_disk abs =
                    match List.assoc_opt abs fds with
                    | Some fd -> read_all_fd fd
                    | None -> read_whole abs
                  in
                  (* planned state per abs path: Some content =
                     will exist with it, None = will be gone *)
                  let planned = ref [] in
                  let planned_state abs =
                    List.assoc_opt abs !planned
                  in
                  let exists_planned abs =
                    match planned_state abs with
                    | Some (Some _) -> true
                    | Some None -> false
                    | None -> Sys.file_exists abs
                  in
                  let content_planned abs =
                    match planned_state abs with
                    | Some (Some text) -> Some text
                    | Some None -> None
                    | None ->
                        if Sys.file_exists abs then
                          Some (read_disk abs)
                        else None
                  in
                  (* (path, abs, content, remove_old, mode);
                     content None = delete abs *)
                  let plans = ref [] in
                  let failure = ref None in
                  let add_plan path abs content remove_old mode =
                    plans :=
                      (path, abs, content, remove_old, mode) :: !plans;
                    planned := (abs, content) :: !planned;
                    Option.iter
                      (fun old -> planned := (old, None) :: !planned)
                      remove_old
                  in
                  List.iter
                    (fun file ->
                      if !failure = None then
                        try
                          match
                            (file.add_content, file.delete, file.new_path)
                          with
                          | Some content, _, Some path ->
                              let abs = absolutize ~workspace path in
                              if exists_planned abs then
                                failure :=
                                  Some
                                    ("sa_vm_run apply_patch: Add File \
                                      target already exists: " ^ path)
                              else
                                add_plan path abs
                                  (Some
                                     (String.concat "\n" content ^ "\n"))
                                  None file.new_mode
                          | _, true, _ -> (
                              match file.old_path with
                              | None ->
                                  failure :=
                                    Some "apply_patch: delete without path"
                              | Some path ->
                                  let abs = absolutize ~workspace path in
                                  if not (exists_planned abs) then
                                    failure :=
                                      Some
                                        ("sa_vm_run apply_patch: Delete \
                                          File target does not exist: "
                                        ^ path)
                                  else if
                                    file.hunks <> []
                                    &&
                                    match content_planned abs with
                                    | Some text -> (
                                        match
                                          apply_hunks path text file.hunks
                                        with
                                        | Ok ("" | "\n") -> false
                                        | _ -> true)
                                    | None -> true
                                  then
                                    failure :=
                                      Some
                                        ("sa_vm_run apply_patch: Delete \
                                          File hunks do not match the \
                                          current content of " ^ path
                                        ^ "; not deleting")
                                  else
                                    add_plan path abs None None None)
                          | _, _, Some new_path -> (
                              let old_path =
                                Option.value file.old_path
                                  ~default:new_path
                              in
                              let abs_old =
                                absolutize ~workspace old_path
                              in
                              let abs_new =
                                absolutize ~workspace new_path
                              in
                              let renaming =
                                abs_old <> abs_new && not file.copy
                              in
                              if
                                (abs_old <> abs_new
                                 || file.old_path = None)
                                && exists_planned abs_new
                              then
                                failure :=
                                  Some
                                    ("sa_vm_run apply_patch: rename/copy \
                                      or new-file target already exists: "
                                    ^ new_path)
                              else
                                let original =
                                  match content_planned abs_old with
                                  | Some text -> text
                                  | None ->
                                      if file.old_path = None then ""
                                      else
                                        raise
                                          (Sys_error
                                             ("apply_patch: " ^ old_path
                                            ^ " does not exist"))
                                in
                                match
                                  (if file.hunks = [] then Ok original
                                   else apply_hunks old_path original file.hunks)
                                with
                                | Error e -> failure := Some e
                                | Ok updated ->
                                    add_plan new_path abs_new
                                      (Some updated)
                                      (if renaming then Some abs_old
                                       else None)
                                      file.new_mode)
                          | _ ->
                              failure :=
                                Some
                                  "sa_vm_run apply_patch: file patch \
                                   without target"
                        with exn ->
                          failure :=
                            Some
                              ("sa_vm_run apply_patch: "
                              ^ Printexc.to_string exn))
                    files;
                  match !failure with
                  | Some e -> Error e
                  | None ->
                      let ordered = List.rev !plans in
                      (* snapshot every touched path for rollback;
                         locked files are read through their fd *)
                      let touched =
                        List.concat_map
                          (fun (_, abs, _, remove_old, _) ->
                            abs :: Option.to_list remove_old)
                          ordered
                        |> List.sort_uniq String.compare
                      in
                      let snapshots =
                        List.map
                          (fun abs ->
                            let perm =
                              try
                                (Unix.stat abs).Unix.st_perm land 0o777
                              with _ -> 0o644
                            in
                            let content =
                              if Sys.file_exists abs then
                                try Some (read_disk abs) with _ -> None
                              else None
                            in
                            (abs, content, perm))
                          touched
                      in
                      let applied = ref [] in
                      (try
                         List.iter
                           (fun (path, abs, content, remove_old, mode) ->
                             (match content with
                              | Some text ->
                                  write_preserving_perm abs text;
                                  Option.iter
                                    (fun mode ->
                                      Unix.chmod abs (mode land 0o777))
                                    mode
                              | None ->
                                  if Sys.file_exists abs then
                                    Sys.remove abs);
                             Option.iter
                               (fun old ->
                                 if Sys.file_exists old then
                                   Sys.remove old)
                               remove_old;
                             applied := path :: !applied)
                           ordered;
                         Ok
                           (result_json ~action:"apply_patch"
                              [
                                ( "output",
                                  Json.String
                                    ("patched: "
                                    ^ String.concat ", "
                                        (List.rev !applied)) );
                                ( "files",
                                  Json.Array
                                    (List.map
                                       (fun path -> Json.String path)
                                       (List.rev !applied)) );
                                ("backups", Json.Array []);
                              ])
                       with exn ->
                         (* roll back to snapshots, best effort,
                            and say exactly what happened *)
                         let rollback_errors = ref [] in
                         List.iter
                           (fun (abs, content, perm) ->
                             try
                               match content with
                               | Some text ->
                                   let current =
                                     if Sys.file_exists abs then
                                       try Some (read_whole abs)
                                       with _ -> None
                                     else None
                                   in
                                   if current <> Some text then begin
                                     (try Unix.chmod abs 0o600
                                      with _ -> ());
                                     write_atomic ~perm abs text
                                   end
                               | None ->
                                   if Sys.file_exists abs then
                                     Sys.remove abs
                             with rex ->
                               rollback_errors :=
                                 (abs ^ ": " ^ Printexc.to_string rex)
                                 :: !rollback_errors)
                           snapshots;
                         Error
                           (Printf.sprintf
                              "sa_vm_run apply_patch: write failed \
                               after %d file(s) applied (%s): %s; %s"
                              (List.length !applied)
                              (String.concat ", " (List.rev !applied))
                              (Printexc.to_string exn)
                              (if !rollback_errors = [] then
                                 "all files rolled back"
                               else
                                 "rollback incomplete: "
                                 ^ String.concat "; "
                                     (List.rev !rollback_errors)))))
            with Sys_error message -> Error ("sa_vm_run: " ^ message)))

(* Recursive directory copy for copy_file (reference fs.cp
   recursive semantics): contents merge into an existing
   destination directory, regular files overwrite, symlinks
   copy as symlinks, permissions preserved. Returns the
   number of regular files copied. *)
let copy_tree abs_from abs_to =
  let copied = ref 0 in
  let rec go src dst =
    let st = Unix.lstat src in
    match st.Unix.st_kind with
    | Unix.S_DIR ->
        (match (try Some (Unix.lstat dst) with _ -> None) with
         | Some dst_st when dst_st.Unix.st_kind <> Unix.S_DIR ->
             raise
               (Sys_error
                  ("copy_file: destination exists and is not a directory: "
                   ^ dst))
         | _ -> ());
        mkdir_p dst;
        Array.iter
          (fun name ->
            go (Filename.concat src name) (Filename.concat dst name))
          (Sys.readdir src);
        (try Unix.chmod dst (st.Unix.st_perm land 0o777) with _ -> ())
    | Unix.S_LNK ->
        let target = Unix.readlink src in
        mkdir_p (Filename.dirname dst);
        (match (try Some (Unix.lstat dst) with _ -> None) with
         | Some dst_st when dst_st.Unix.st_kind = Unix.S_DIR ->
             raise
               (Sys_error
                  ("copy_file: cannot overwrite directory with symlink: "
                   ^ dst))
         | Some _ -> Sys.remove dst
         | None -> ());
        Unix.symlink target dst
    | Unix.S_REG ->
        mkdir_p (Filename.dirname dst);
        write_preserving_perm dst (read_whole src);
        (try Unix.chmod dst (st.Unix.st_perm land 0o777) with _ -> ());
        incr copied
    | _ ->
        raise (Sys_error ("copy_file: unsupported file type: " ^ src))
  in
  go abs_from abs_to;
  !copied

let copy_move_action cfg ~workspace input action =
  let from = first_string [ "from"; "source"; "path" ] input in
  let to_ = first_string [ "to"; "dest"; "destination"; "target" ] input in
  match (from, to_) with
  | None, _ -> Error ("sa_vm_run " ^ action ^ ": missing from")
  | _, None -> Error ("sa_vm_run " ^ action ^ ": missing to")
  | Some from, Some to_ -> (
      match check_read cfg ~workspace from with
      | Error e -> Error e
      | Ok () -> (
          match check_write cfg ~workspace to_ with
          | Error e -> Error e
          | Ok () -> (
              let abs_from = absolutize ~workspace from in
              let abs_to = absolutize ~workspace to_ in
              try
                if abs_from = abs_to then
                  Ok
                    (result_json ~action
                       [
                         ("from", Json.String from);
                         ("to", Json.String to_);
                         ( "output",
                           Json.String (from ^ " is already " ^ to_) );
                       ])
                else if (Unix.stat abs_from).Unix.st_kind = Unix.S_DIR then
                  if action = "move_file" then begin
                    mkdir_p (Filename.dirname abs_to);
                    Unix.rename abs_from abs_to;
                    Ok
                      (result_json ~action
                         [
                           ("from", Json.String from);
                           ("to", Json.String to_);
                           ( "output",
                             Json.String ("moved " ^ from ^ " to " ^ to_) );
                         ])
                  end
                  else if
                    under (normalize abs_from) (normalize abs_to)
                  then
                    Error
                      ("sa_vm_run " ^ action
                     ^ ": cannot copy a directory into itself")
                  else
                    let copied = copy_tree abs_from abs_to in
                    Ok
                      (result_json ~action
                         [
                           ("from", Json.String from);
                           ("to", Json.String to_);
                           ( "files",
                             Json.Number (string_of_int copied) );
                           ( "output",
                             Json.String
                               (Printf.sprintf
                                  "copied %s -> %s (%d file(s))" from
                                  to_ copied) );
                         ])
                else
                  match backup_file cfg ~workspace abs_to with
                  | Error e -> Error e
                  | Ok backup ->
                      if action = "move_file" then begin
                        mkdir_p (Filename.dirname abs_to);
                        try Unix.rename abs_from abs_to
                        with Unix.Unix_error _ ->
                          write_preserving_perm abs_to
                            (read_whole abs_from);
                          Sys.remove abs_from
                      end
                      else
                        write_preserving_perm abs_to
                          (read_whole abs_from);
                      Ok
                        (result_json ~action
                           ([
                              ("from", Json.String from);
                              ("to", Json.String to_);
                              ( "output",
                                Json.String
                                  (Printf.sprintf "%s %s -> %s"
                                     (if action = "move_file" then "moved"
                                      else "copied")
                                     from to_) );
                            ]
                           @
                           match backup with
                           | Some dest -> [ ("backup", Json.String dest) ]
                           | None -> []))
              with
              | Unix.Unix_error (err, _, _) ->
                  Error
                    ("sa_vm_run " ^ action ^ ": " ^ Unix.error_message err)
              | Sys_error message -> Error ("sa_vm_run: " ^ message))))

(* move_file_with_imports: move one regular file and rewrite
   relative JS/TS module specifiers that resolve to it, plus
   the moved file's own relative specifiers. No reference
   text for this action exists in the repo (only its name in
   the README gap list), so the semantics here follow the
   action name and the existing savm conventions (copy_move
   input aliases, add_import/organize_imports/rename_symbol
   dry_run + result shape, walk skip dirs, write locks,
   explicit errors, rollback on failure) -- not a verified
   reference port. Specifier contexts: static import /
   export-from, side-effect import, require(), dynamic
   import() with a string literal. Bare specifiers (package
   names, aliases, absolute paths) are never touched.
   Extension style is preserved: extensionless stays
   extensionless, a .js-style specifier pointing at a .ts
   file keeps .js, /index and directory-index forms keep
   their form when the moved file is still an index file. *)

let mw_js_exts =
  [ ".js"; ".jsx"; ".ts"; ".tsx"; ".mjs"; ".cjs"; ".mts"; ".cts" ]

let mw_is_js path = List.mem (oi_extension path) mw_js_exts

let mw_strip_ext path =
  let ext = oi_extension path in
  if ext = "" then path
  else String.sub path 0 (String.length path - String.length ext)

let mw_stem path = Filename.basename (mw_strip_ext path)

(* relative specifier from a directory to a target path
   (both normalized absolute); "./" prefix when descending *)
let mw_rel_spec ~from_dir target =
  let parts path =
    String.split_on_char '/' path |> List.filter (fun p -> p <> "")
  in
  let from_parts = parts from_dir in
  let target_parts = parts target in
  let rec common a b =
    match (a, b) with
    | x :: xs, y :: ys when x = y -> 1 + common xs ys
    | _ -> 0
  in
  let shared = common from_parts target_parts in
  let ups = List.length from_parts - shared in
  let rest =
    List.filteri (fun i _ -> i >= shared) target_parts
  in
  let segments = List.init ups (fun _ -> "..") @ rest in
  match segments with
  | [] -> "."
  | ".." :: _ -> String.concat "/" segments
  | _ -> "./" ^ String.concat "/" segments

type mw_form =
  | Mw_exact of string (* specifier extension, kept/mapped *)
  | Mw_extless
  | Mw_index_extless (* ".../index" *)
  | Mw_dir_index of bool (* ".../dir" or ".../dir/" *)

let mw_is_relative_spec spec =
  starts_with "./" spec || starts_with "../" spec || spec = "."
  || spec = ".."

(* does [spec], written in a file in [importer_dir], resolve
   to [old_abs]? Returns the specifier form so the rewrite
   can preserve its style. Ambiguous extensionless/index
   resolution (another candidate file also exists) does not
   count as resolving to the moved file. *)
let mw_match_spec ~importer_dir ~old_abs spec =
  if not (mw_is_relative_spec spec) then None
  else
    let trailing_slash =
      String.length spec > 1 && ends_with "/" spec
    in
    let trimmed =
      if trailing_slash then
        String.sub spec 0 (String.length spec - 1)
      else spec
    in
    let resolved = normalize (importer_dir ^ "/" ^ trimmed) in
    let ext = oi_extension trimmed in
    let is_reg path =
      try (Unix.stat path).Unix.st_kind = Unix.S_REG with _ -> false
    in
    let mapped_exts =
      match ext with
      | ".js" -> [ ".ts"; ".tsx" ]
      | ".jsx" -> [ ".tsx" ]
      | ".mjs" -> [ ".mts" ]
      | ".cjs" -> [ ".cts" ]
      | _ -> []
    in
    if ext <> "" && resolved = old_abs then Some (Mw_exact ext)
    else if
      ext <> ""
      && List.exists
           (fun e -> mw_strip_ext resolved ^ e = old_abs)
           mapped_exts
    then Some (Mw_exact ext)
    else
      (* extensionless (or "./foo.test" style) and
         directory-index resolution *)
      let extless_match =
        List.exists (fun e -> resolved ^ e = old_abs) mw_js_exts
      in
      let index_match =
        List.exists
          (fun e -> resolved ^ "/index" ^ e = old_abs)
          mw_js_exts
      in
      if extless_match then
        let other_candidate =
          List.exists
            (fun e ->
              resolved ^ e <> old_abs && is_reg (resolved ^ e))
            mw_js_exts
          || List.exists
               (fun e -> is_reg (resolved ^ "/index" ^ e))
               mw_js_exts
        in
        if other_candidate then None
        else if Filename.basename resolved = "index" then
          Some Mw_index_extless
        else Some Mw_extless
      else if index_match && ext = "" then
        let shadowed =
          List.exists (fun e -> is_reg (resolved ^ e)) mw_js_exts
        in
        if shadowed then None
        else Some (Mw_dir_index trailing_slash)
      else None

let mw_new_spec ~importer_dir ~old_abs ~new_abs form =
  match form with
  | Mw_exact ext ->
      (* exact-extension specifier follows a renamed
         extension; a mapped one (.js -> .ts file) keeps
         its written extension *)
      let target =
        if ext = oi_extension old_abs then new_abs
        else mw_strip_ext new_abs ^ ext
      in
      mw_rel_spec ~from_dir:importer_dir target
  | Mw_extless ->
      mw_rel_spec ~from_dir:importer_dir (mw_strip_ext new_abs)
  | Mw_index_extless ->
      if mw_stem new_abs = "index" then
        mw_rel_spec ~from_dir:importer_dir
          (Filename.dirname new_abs ^ "/index")
      else mw_rel_spec ~from_dir:importer_dir (mw_strip_ext new_abs)
  | Mw_dir_index trailing_slash ->
      if mw_stem new_abs = "index" then
        let spec =
          mw_rel_spec ~from_dir:importer_dir
            (Filename.dirname new_abs)
        in
        if not trailing_slash then spec
        else if spec = "." then "./"
        else spec ^ "/"
      else mw_rel_spec ~from_dir:importer_dir (mw_strip_ext new_abs)

(* string-literal specifier tokens in import/export-from/
   require()/dynamic-import() position: (start, stop, spec)
   with start/stop covering the quotes. Reuses the
   organize_imports lexer, so comments, ordinary strings,
   templates and regexes never produce specifiers. *)
let mw_specifier_tokens ~jsx content =
  let toks, _has_jsx = oi_lex ~jsx content in
  let ntok = Array.length toks in
  let kind_at i =
    if i >= 0 && i < ntok then Some toks.(i).oi_kind else None
  in
  let ident_at i =
    match kind_at i with Some (Oi_ident name) -> Some name | _ -> None
  in
  let punct_at i p = kind_at i = Some (Oi_punct p) in
  let string_at i =
    match kind_at i with
    | Some (Oi_string spec) ->
        Some (toks.(i).oi_start, toks.(i).oi_stop, spec)
    | _ -> None
  in
  let found = Hashtbl.create 16 in
  let collect i =
    match string_at i with
    | Some entry -> Hashtbl.replace found i entry
    | None -> ()
  in
  (* import/export clause: the string after a depth-0
     [from]; stops at ;, a depth-0 =, or the next
     import/export statement (ASI) *)
  let scan_from_clause i =
    let rec go j depth =
      if j < ntok then
        match kind_at j with
        | Some (Oi_punct ";") when depth = 0 -> ()
        | Some (Oi_punct "=") when depth = 0 -> ()
        | Some (Oi_ident ("import" | "export")) when depth = 0 && j > i ->
            ()
        | Some (Oi_ident "from") when depth = 0 -> collect (j + 1)
        | Some (Oi_punct "{") -> go (j + 1) (depth + 1)
        | Some (Oi_punct "}") -> go (j + 1) (max 0 (depth - 1))
        | _ -> go (j + 1) depth
    in
    go (i + 1) 0
  in
  for i = 0 to ntok - 1 do
    let prev_is_dot = i > 0 && punct_at (i - 1) "." in
    if not prev_is_dot then
      match ident_at i with
      | Some "import" ->
          if punct_at (i + 1) "(" then collect (i + 2)
          else if punct_at (i + 1) "." then ()
          else if string_at (i + 1) <> None then collect (i + 1)
          else scan_from_clause i
      | Some "export" -> scan_from_clause i
      | Some "require" ->
          if punct_at (i + 1) "(" then collect (i + 2)
      | _ -> ()
  done;
  Hashtbl.fold (fun _ entry acc -> entry :: acc) found []
  |> List.sort (fun (a, _, _) (b, _, _) -> compare a b)

(* rewrite specifiers in one file. [own] is the moved file
   itself: specifiers that pointed at the old location
   (self-import) follow the move, and every other relative
   specifier is recomputed from the new directory so it
   still points at the same target path. *)
let mw_rewrite_content ~path ~importer_dir_old ~importer_dir_new
    ~old_abs ~new_abs ~own content =
  let jsx =
    let ext = oi_extension path in
    ext = ".tsx" || ext = ".jsx"
  in
  let edits =
    List.filter_map
      (fun (start, stop, spec) ->
        if not (mw_is_relative_spec spec) then None
        else
          let replacement =
            match
              mw_match_spec ~importer_dir:importer_dir_old ~old_abs
                spec
            with
            | Some form ->
                Some
                  (mw_new_spec ~importer_dir:importer_dir_new
                     ~old_abs ~new_abs form)
            | None when own && importer_dir_old <> importer_dir_new ->
                let trailing_slash =
                  String.length spec > 1 && ends_with "/" spec
                in
                let trimmed =
                  if trailing_slash then
                    String.sub spec 0 (String.length spec - 1)
                  else spec
                in
                let target =
                  normalize (importer_dir_old ^ "/" ^ trimmed)
                in
                let spec' =
                  mw_rel_spec ~from_dir:importer_dir_new target
                in
                let spec' =
                  if not trailing_slash then spec'
                  else if spec' = "." then "./"
                  else spec' ^ "/"
                in
                Some spec'
            | None -> None
          in
          match replacement with
          | Some spec' when spec' <> spec ->
              (* replace inside the quotes, keeping quote style *)
              Some (start + 1, stop - 1, spec')
          | _ -> None)
      (mw_specifier_tokens ~jsx content)
  in
  if edits = [] then (content, 0)
  else
    let buf = Buffer.create (String.length content + 64) in
    let pos = ref 0 in
    List.iter
      (fun (start, stop, spec') ->
        Buffer.add_substring buf content !pos (start - !pos);
        Buffer.add_string buf spec';
        pos := stop)
      edits;
    Buffer.add_substring buf content !pos
      (String.length content - !pos);
    (Buffer.contents buf, List.length edits)

type mw_plan = {
  mw_rel : string;
  mw_abs : string;
  mw_old : string;
  mw_new : string;
  mw_edits : int;
}

let move_file_with_imports_action cfg ~workspace input =
  let action = "move_file_with_imports" in
  let from = first_string [ "from"; "source"; "path" ] input in
  let to_ =
    first_string [ "to"; "dest"; "destination"; "target" ] input
  in
  match (from, to_) with
  | None, _ -> Error ("sa_vm_run " ^ action ^ ": missing from")
  | _, None -> Error ("sa_vm_run " ^ action ^ ": missing to")
  | Some from, Some to_ -> (
      match check_read cfg ~workspace from with
      | Error e -> Error e
      | Ok () -> (
          match check_write cfg ~workspace to_ with
          | Error e -> Error e
          | Ok () ->
              let dry_run =
                Option.value
                  (match get_bool "dry_run" input with
                   | Some b -> Some b
                   | None -> get_bool "dryRun" input)
                  ~default:false
              in
              let abs_from = absolutize ~workspace from in
              let abs_to = absolutize ~workspace to_ in
              let norm_from = normalize abs_from in
              let norm_to = normalize abs_to in
              let rel_of abs =
                let ws = normalize workspace in
                let abs = normalize abs in
                if starts_with (ws ^ "/") abs then
                  String.sub abs (String.length ws + 1)
                    (String.length abs - String.length ws - 1)
                else abs
              in
              let result_of plans own =
                let updated =
                  List.sort
                    (fun a b -> String.compare a.mw_rel b.mw_rel)
                    (plans @ Option.to_list own)
                in
                let total_edits =
                  List.fold_left
                    (fun acc plan -> acc + plan.mw_edits)
                    0 updated
                in
                let mode =
                  if dry_run then
                    "DRY-RUN (preview only, no files modified)"
                  else "APPLIED"
                in
                let lines =
                  Printf.sprintf
                    "[move_file_with_imports] %s: %s %s -> %s; \
                     updated %d file(s) with %d edit(s) total."
                    mode
                    (if dry_run then "would move" else "moved")
                    from to_ (List.length updated) total_edits
                  :: List.map
                       (fun plan ->
                         Printf.sprintf "- %s: %d edit(s)" plan.mw_rel
                           plan.mw_edits)
                       updated
                in
                result_json ~action
                  [
                    ("from", Json.String from);
                    ("to", Json.String to_);
                    ( "moved",
                      Json.Object
                        [
                          ("from", Json.String from);
                          ("to", Json.String to_);
                        ] );
                    ("dry_run", Json.Bool dry_run);
                    ("dryRun", Json.Bool dry_run);
                    ("changed", Json.Bool true);
                    ( "updated_files",
                      Json.Array
                        (List.map
                           (fun plan -> Json.String plan.mw_rel)
                           updated) );
                    ( "updated_count",
                      Json.Number
                        (string_of_int (List.length updated)) );
                    ( "file_count",
                      Json.Number
                        (string_of_int (List.length updated)) );
                    ( "total_edits",
                      Json.Number (string_of_int total_edits) );
                    ("output", Json.String (String.concat "\n" lines));
                  ]
              in
              try
                if norm_from = norm_to then
                  Ok
                    (result_json ~action
                       [
                         ("from", Json.String from);
                         ("to", Json.String to_);
                         ( "moved",
                           Json.Object
                             [
                               ("from", Json.String from);
                               ("to", Json.String to_);
                             ] );
                         ("dry_run", Json.Bool dry_run);
                         ("dryRun", Json.Bool dry_run);
                         ("changed", Json.Bool false);
                         ("updated_files", Json.Array []);
                         ("updated_count", Json.Number "0");
                         ("file_count", Json.Number "0");
                         ("total_edits", Json.Number "0");
                         ( "output",
                           Json.String
                             (Printf.sprintf
                                "[move_file_with_imports] %s is \
                                 already %s; no changes applied."
                                from to_) );
                       ])
                else begin
                  (* validate before touching anything *)
                  (match try Some (Unix.lstat abs_from) with _ -> None with
                   | None ->
                       raise
                         (Sys_error
                            (action ^ ": source does not exist: "
                           ^ from))
                   | Some _ -> ());
                  let source_stat =
                    try Unix.stat abs_from
                    with Unix.Unix_error (err, _, _) ->
                      raise
                        (Sys_error
                           (action ^ ": cannot stat source " ^ from
                          ^ ": " ^ Unix.error_message err))
                  in
                  if source_stat.Unix.st_kind = Unix.S_DIR then
                    raise
                      (Sys_error
                         (action
                        ^ ": source is a directory (only regular \
                           files can be moved with imports): "
                        ^ from));
                  if source_stat.Unix.st_kind <> Unix.S_REG then
                    raise
                      (Sys_error
                         (action ^ ": source is not a regular file: "
                        ^ from));
                  (match try Some (Unix.lstat abs_to) with _ -> None with
                   | Some _ ->
                       raise
                         (Sys_error
                            (action ^ ": destination already exists: "
                           ^ to_))
                   | None -> ());
                  (* nearest existing ancestor of the destination
                     must be a directory *)
                  let rec check_ancestor dir =
                    match try Some (Unix.stat dir) with _ -> None with
                    | Some stat ->
                        if stat.Unix.st_kind <> Unix.S_DIR then
                          raise
                            (Sys_error
                               (action ^ ": destination parent " ^ dir
                              ^ " is not a directory"))
                    | None ->
                        let parent = Filename.dirname dir in
                        if parent <> dir then check_ancestor parent
                  in
                  check_ancestor (Filename.dirname abs_to);
                  (* plan: referencing JS/TS files in the
                     workspace (walk skips node_modules/.git/
                     _build/...), plus the moved file itself *)
                  let plan_referencers read =
                    List.filter_map
                      (fun (rel, full) ->
                        if
                          (not (mw_is_js full))
                          || normalize full = norm_from
                        then None
                        else
                          let content = read rel full in
                          let dir = Filename.dirname (normalize full) in
                          let new_content, edits =
                            mw_rewrite_content ~path:full
                              ~importer_dir_old:dir
                              ~importer_dir_new:dir ~old_abs:norm_from
                              ~new_abs:norm_to ~own:false content
                          in
                          if edits = 0 then None
                          else
                            Some
                              {
                                mw_rel = rel;
                                mw_abs = full;
                                mw_old = content;
                                mw_new = new_content;
                                mw_edits = edits;
                              })
                      (walk ~workspace ".")
                  in
                  let plan_own content =
                    if not (mw_is_js abs_from) then None
                    else
                      let new_content, edits =
                        mw_rewrite_content ~path:abs_from
                          ~importer_dir_old:(Filename.dirname norm_from)
                          ~importer_dir_new:(Filename.dirname norm_to)
                          ~old_abs:norm_from ~new_abs:norm_to
                          ~own:true content
                      in
                      if edits = 0 then None
                      else
                        Some
                          {
                            mw_rel = rel_of norm_to;
                            mw_abs = abs_to;
                            mw_old = content;
                            mw_new = new_content;
                            mw_edits = edits;
                          }
                  in
                  let read_or_raise rel full =
                    try read_whole full
                    with Sys_error message ->
                      raise
                        (Sys_error
                           (action ^ ": cannot read " ^ rel ^ ": "
                          ^ message ^ "; no changes applied"))
                  in
                  if dry_run then
                    let plans = plan_referencers read_or_raise in
                    let own =
                      plan_own (read_or_raise from abs_from)
                    in
                    Ok (result_of plans own)
                  else
                    let initial_plans =
                      plan_referencers read_or_raise
                    in
                    let lock_paths =
                      abs_from
                      :: List.map (fun plan -> plan.mw_abs) initial_plans
                    in
                    Ok
                      (with_write_locks lock_paths (fun fds ->
                           let read_locked rel full =
                             match List.assoc_opt full fds with
                             | Some fd -> read_all_fd fd
                             | None -> read_or_raise rel full
                           in
                           (* re-validate and re-plan under the
                              locks so a concurrent edit is not
                              silently overwritten *)
                           (match
                              try Some (Unix.lstat abs_to)
                              with _ -> None
                            with
                            | Some _ ->
                                raise
                                  (Sys_error
                                     (action
                                    ^ ": destination already \
                                       exists: "
                                    ^ to_))
                            | None -> ());
                           let source_content =
                             read_locked from abs_from
                           in
                           let plans =
                             plan_referencers (fun rel full ->
                                 match List.assoc_opt full fds with
                                 | Some fd -> read_all_fd fd
                                 | None -> read_or_raise rel full)
                           in
                           let own = plan_own source_content in
                           (* read-only targets fail before the
                              move, not halfway through *)
                           let check_writable abs rel =
                             match
                               try Some (Unix.stat abs) with _ -> None
                             with
                             | Some stat
                               when stat.Unix.st_perm land 0o222 = 0 ->
                                 raise
                                   (Sys_error
                                      (action ^ ": " ^ rel
                                     ^ " is read-only (no write \
                                        permission bits); no \
                                        changes applied"))
                             | _ -> ()
                           in
                           List.iter
                             (fun plan ->
                               check_writable plan.mw_abs plan.mw_rel)
                             plans;
                           (match own with
                            | Some _ -> check_writable abs_from from
                            | None -> ());
                           let applied = ref [] in
                           let moved = ref false in
                           try
                             mkdir_p (Filename.dirname abs_to);
                             (try Unix.rename abs_from abs_to
                              with Unix.Unix_error _ ->
                                write_preserving_perm abs_to
                                  source_content;
                                Sys.remove abs_from);
                             moved := true;
                             (match own with
                              | Some plan ->
                                  write_preserving_perm abs_to
                                    plan.mw_new;
                                  applied :=
                                    (abs_to, plan.mw_old) :: !applied
                              | None -> ());
                             List.iter
                               (fun plan ->
                                 write_preserving_perm plan.mw_abs
                                   plan.mw_new;
                                 applied :=
                                   (plan.mw_abs, plan.mw_old)
                                   :: !applied)
                               plans;
                             result_of plans own
                           with exn ->
                             (* roll back: restore written files,
                                move the file back, restore its
                                original content; say exactly
                                what happened *)
                             let rollback_errors = ref [] in
                             let note message =
                               rollback_errors :=
                                 message :: !rollback_errors
                             in
                             List.iter
                               (fun (abs, old_content) ->
                                 if abs <> abs_to then
                                   try
                                     write_preserving_perm abs
                                       old_content
                                   with rex ->
                                     note
                                       (abs ^ ": "
                                       ^ Printexc.to_string rex))
                               !applied;
                             if !moved then begin
                               (try Unix.rename abs_to abs_from
                                with _ -> (
                                  try
                                    write_preserving_perm abs_from
                                      (read_whole abs_to);
                                    Sys.remove abs_to
                                  with rex ->
                                    note
                                      ("move back " ^ to_ ^ " -> "
                                     ^ from ^ ": "
                                     ^ Printexc.to_string rex)));
                               (match own with
                                | Some plan
                                  when List.mem_assoc abs_to !applied ->
                                    (try
                                       write_preserving_perm abs_from
                                         plan.mw_old
                                     with rex ->
                                       note
                                         (from ^ ": "
                                         ^ Printexc.to_string rex))
                                | _ -> ())
                             end;
                             raise
                               (Sys_error
                                  (Printf.sprintf
                                     "%s: move %s -> %s failed: %s; \
                                      %s"
                                     action from to_
                                     (Printexc.to_string exn)
                                     (if !rollback_errors = [] then
                                        "all changes rolled back"
                                      else
                                        "rollback incomplete: "
                                        ^ String.concat "; "
                                            (List.rev
                                               !rollback_errors))))))
                end
              with
              | Sys_error message -> Error ("sa_vm_run: " ^ message)
              | Unix.Unix_error (err, _, _) ->
                  Error
                    ("sa_vm_run " ^ action ^ ": "
                   ^ Unix.error_message err)))

(* extract_to_file: remove a 1-based inclusive line range
   from a source file into a destination file. No reference
   text for this action exists in the repo (only its name in
   the README gap list), so semantics follow the action name
   and existing savm conventions (copy_move from/to aliases,
   read_lines start_line/end_line, dry_run/result shape),
   not a verified reference port. Line segments are sliced
   as exact bytes (terminator included), so CRLF and mixed
   endings survive untouched on both sides; the extracted
   content always ends with a newline (the source's CRLF
   style when it has one). Destination must not exist
   unless append=true (append, newline-separated) or
   overwrite=true (replace); copy=true leaves the source
   unchanged. Same-file, empty/binary source, and
   out-of-range or reversed ranges are explicit errors.
   Destination parent directories are created, like
   write_file. Writes take the cross-process write lock,
   read-only targets fail before anything is touched, the
   destination is written before the source shrinks (a
   failure duplicates rather than loses content), and a
   source-write failure rolls the destination back. *)
let extract_to_file_action cfg ~workspace input =
  let action = "extract_to_file" in
  let nonempty = function
    | Some s when String.trim s <> "" -> Some s
    | _ -> None
  in
  let from =
    nonempty (first_string [ "from"; "source"; "path" ] input)
  in
  let to_ =
    nonempty
      (first_string
         [ "to"; "dest"; "destination"; "target"; "new_path"; "newPath" ]
         input)
  in
  let start_line =
    get_int_any [ "start_line"; "startLine"; "start" ] input
  in
  let end_line = get_int_any [ "end_line"; "endLine"; "end" ] input in
  let bool_flag names =
    Option.value
      (List.find_map (fun name -> get_bool name input) names)
      ~default:false
  in
  let dry_run = bool_flag [ "dry_run"; "dryRun" ] in
  let append = bool_flag [ "append" ] in
  let overwrite = bool_flag [ "overwrite" ] in
  let copy_mode = bool_flag [ "copy" ] in
  match (from, to_, start_line, end_line) with
  | None, _, _, _ ->
      Error ("sa_vm_run " ^ action ^ ": missing from (or source/path)")
  | _, None, _, _ ->
      Error
        ("sa_vm_run " ^ action
       ^ ": missing to (or dest/destination/target/new_path)")
  | _, _, None, _ ->
      Error ("sa_vm_run " ^ action ^ ": missing start_line")
  | _, _, _, None -> Error ("sa_vm_run " ^ action ^ ": missing end_line")
  | Some from, Some to_, Some start_line, Some end_line -> (
      if append && overwrite then
        Error
          ("sa_vm_run " ^ action
         ^ ": append and overwrite are mutually exclusive")
      else if start_line < 1 || end_line < 1 then
        Error
          (Printf.sprintf
             "sa_vm_run %s: start_line/end_line are 1-based (got \
              %d-%d)"
             action start_line end_line)
      else if end_line < start_line then
        Error
          (Printf.sprintf
             "sa_vm_run %s: end_line %d is before start_line %d"
             action end_line start_line)
      else
        match check_read cfg ~workspace from with
        | Error e -> Error e
        | Ok () -> (
            match check_write cfg ~workspace to_ with
            | Error e -> Error e
            | Ok () -> (
                match
                  if copy_mode then Ok ()
                  else check_write cfg ~workspace from
                with
                | Error e -> Error e
                | Ok () ->
                    let abs_from = absolutize ~workspace from in
                    let abs_to = absolutize ~workspace to_ in
                    let same_file () =
                      canonical ~workspace from
                      = canonical ~workspace to_
                      ||
                      match
                        ( (try Some (Unix.stat abs_from) with _ -> None),
                          try Some (Unix.stat abs_to) with _ -> None )
                      with
                      | Some a, Some b ->
                          a.Unix.st_dev = b.Unix.st_dev
                          && a.Unix.st_ino = b.Unix.st_ino
                      | _ -> false
                    in
                    let validate_source () =
                      match
                        try Some (Unix.lstat abs_from) with _ -> None
                      with
                      | None ->
                          raise
                            (Sys_error
                               (action ^ ": source does not exist: "
                              ^ from))
                      | Some _ -> (
                          let stat =
                            try Unix.stat abs_from
                            with Unix.Unix_error (err, _, _) ->
                              raise
                                (Sys_error
                                   (action ^ ": cannot stat source "
                                  ^ from ^ ": "
                                  ^ Unix.error_message err))
                          in
                          if stat.Unix.st_kind = Unix.S_DIR then
                            raise
                              (Sys_error
                                 (action
                                ^ ": source is a directory: " ^ from))
                          else if stat.Unix.st_kind <> Unix.S_REG then
                            raise
                              (Sys_error
                                 (action
                                ^ ": source is not a regular file: "
                                ^ from)))
                    in
                    (* existing destination content, or None;
                       raises on directory / non-regular /
                       dangling symlink / exists without
                       append or overwrite *)
                    let dest_existing read =
                      match
                        try Some (Unix.lstat abs_to) with _ -> None
                      with
                      | None -> None
                      | Some _ -> (
                          let stat =
                            try Unix.stat abs_to
                            with Unix.Unix_error (err, _, _) ->
                              raise
                                (Sys_error
                                   (action
                                  ^ ": destination exists but cannot \
                                     be stat'ed (dangling symlink?): "
                                  ^ to_ ^ ": "
                                  ^ Unix.error_message err))
                          in
                          if stat.Unix.st_kind = Unix.S_DIR then
                            raise
                              (Sys_error
                                 (action
                                ^ ": destination is a directory: "
                                ^ to_))
                          else if stat.Unix.st_kind <> Unix.S_REG then
                            raise
                              (Sys_error
                                 (action
                                ^ ": destination is not a regular \
                                   file: " ^ to_))
                          else if not (append || overwrite) then
                            raise
                              (Sys_error
                                 (action
                                ^ ": destination already exists: "
                                ^ to_
                                ^ " (pass append=true to append or \
                                   overwrite=true to replace)"))
                          else Some (read abs_to))
                    in
                    (* line segments with terminators kept, so
                       both sides keep their exact bytes *)
                    let segments_of text =
                      let n = String.length text in
                      let rec go start i acc =
                        if i >= n then
                          if start < n then
                            List.rev
                              (String.sub text start (n - start) :: acc)
                          else List.rev acc
                        else if text.[i] = '\n' then
                          go (i + 1) (i + 1)
                            (String.sub text start (i + 1 - start)
                            :: acc)
                        else go start (i + 1) acc
                      in
                      go 0 0 []
                    in
                    (* (extracted, remaining, dest_content,
                       source_total_lines, appended,
                       overwritten, created) *)
                    let plan source_content existing =
                      if source_content = "" then
                        raise
                          (Sys_error
                             (action ^ ": source is empty: " ^ from));
                      if contains source_content "\000" then
                        raise
                          (Sys_error
                             (action
                            ^ ": source appears to be binary: "
                            ^ from));
                      let segments = segments_of source_content in
                      let total = List.length segments in
                      if start_line > total || end_line > total then
                        raise
                          (Sys_error
                             (Printf.sprintf
                                "%s: line range %d-%d is out of \
                                 range: %s has %d line(s)"
                                action start_line end_line from total));
                      let extracted_raw =
                        segments
                        |> List.filteri (fun i _ ->
                               i + 1 >= start_line && i + 1 <= end_line)
                        |> String.concat ""
                      in
                      let remaining =
                        segments
                        |> List.filteri (fun i _ ->
                               i + 1 < start_line || i + 1 > end_line)
                        |> String.concat ""
                      in
                      let extracted =
                        if ends_with "\n" extracted_raw then
                          extracted_raw
                        else
                          extracted_raw
                          ^
                          if contains source_content "\r\n" then
                            "\r\n"
                          else "\n"
                      in
                      let dest_content, appended, overwritten, created =
                        match existing with
                        | None -> (extracted, false, false, true)
                        | Some old when append ->
                            let separator =
                              if old = "" || ends_with "\n" old then ""
                              else if contains old "\r\n" then "\r\n"
                              else "\n"
                            in
                            (old ^ separator ^ extracted, true, false, false)
                        | Some _ -> (extracted, false, true, false)
                      in
                      ( extracted,
                        remaining,
                        dest_content,
                        total,
                        appended,
                        overwritten,
                        created )
                    in
                    let result_of ~changed
                        ( extracted,
                          _remaining,
                          _dest_content,
                          total,
                          appended,
                          overwritten,
                          created ) =
                      let line_count = end_line - start_line + 1 in
                      let bytes = String.length extracted in
                      let preview, preview_truncated =
                        if bytes <= 4096 then (extracted, false)
                        else
                          ( utf8_trim_end (String.sub extracted 0 4096),
                            true )
                      in
                      let mode =
                        if dry_run then
                          "DRY-RUN (preview only, no files modified)"
                        else "APPLIED"
                      in
                      let verb =
                        match (dry_run, copy_mode) with
                        | true, true -> "would copy"
                        | true, false -> "would extract"
                        | false, true -> "copied"
                        | false, false -> "extracted"
                      in
                      let suffix =
                        if appended then
                          " (appended to existing destination)"
                        else if overwritten then
                          " (overwrote existing destination)"
                        else if created then " (created destination)"
                        else ""
                      in
                      result_json ~action
                        [
                          ("from", Json.String from);
                          ("path", Json.String from);
                          ("to", Json.String to_);
                          ("destination", Json.String to_);
                          ( "start_line",
                            Json.Number (string_of_int start_line) );
                          ( "end_line",
                            Json.Number (string_of_int end_line) );
                          ( "lines_extracted",
                            Json.Number (string_of_int line_count) );
                          ( "line_count",
                            Json.Number (string_of_int line_count) );
                          ("bytes", Json.Number (string_of_int bytes));
                          ( "source_lines",
                            Json.Number (string_of_int total) );
                          ("dry_run", Json.Bool dry_run);
                          ("dryRun", Json.Bool dry_run);
                          ("changed", Json.Bool changed);
                          ("copy", Json.Bool copy_mode);
                          ("appended", Json.Bool appended);
                          ("overwritten", Json.Bool overwritten);
                          ("created", Json.Bool created);
                          ("preview", Json.String preview);
                          ("preview_truncated", Json.Bool preview_truncated);
                          ( "output",
                            Json.String
                              (Printf.sprintf
                                 "[extract_to_file] %s: %s lines \
                                  %d-%d (%d line(s), %d bytes) from \
                                  %s to %s%s."
                                 mode verb start_line end_line
                                 line_count bytes from to_ suffix) );
                        ]
                    in
                    let check_readonly abs rel =
                      match try Some (Unix.stat abs) with _ -> None with
                      | Some stat
                        when stat.Unix.st_kind = Unix.S_REG
                             && stat.Unix.st_perm land 0o222 = 0 ->
                          raise
                            (Sys_error
                               (action ^ ": " ^ rel
                              ^ " is read-only (no write permission \
                                 bits); no changes applied"))
                      | _ -> ()
                    in
                    let check_same_file () =
                      if same_file () then
                        raise
                          (Sys_error
                             (action
                            ^ ": source and destination are the same \
                               file: " ^ from ^ " -> " ^ to_
                            ^ "; refusing"))
                    in
                    (try
                       check_same_file ();
                       validate_source ();
                       if dry_run then
                         let existing = dest_existing read_whole in
                         let source_content = read_whole abs_from in
                         Ok
                           (result_of ~changed:false
                              (plan source_content existing))
                       else begin
                         (* read-only targets fail before either
                            file is touched *)
                         if not copy_mode then
                           check_readonly abs_from from;
                         check_readonly abs_to to_;
                         Ok
                           (with_write_locks
                              ((if copy_mode then [] else [ abs_from ])
                              @ [ abs_to ])
                              (fun fds ->
                                let read_locked abs =
                                  match List.assoc_opt abs fds with
                                  | Some fd -> read_all_fd fd
                                  | None -> read_whole abs
                                in
                                (* re-validate under the locks so a
                                   concurrent edit/creation is not
                                   silently overwritten *)
                                check_same_file ();
                                validate_source ();
                                let existing =
                                  dest_existing read_locked
                                in
                                let source_content =
                                  read_locked abs_from
                                in
                                let ( ( _extracted,
                                        remaining,
                                        dest_content,
                                        _total,
                                        _appended,
                                        _overwritten,
                                        _created ) as planned ) =
                                  plan source_content existing
                                in
                                write_preserving_perm abs_to
                                  dest_content;
                                if not copy_mode then
                                  (try
                                     write_preserving_perm abs_from
                                       remaining
                                   with exn ->
                                     let rollback =
                                       try
                                         (match existing with
                                          | Some old ->
                                              write_preserving_perm
                                                abs_to old
                                          | None -> Sys.remove abs_to);
                                         "destination rolled back"
                                       with rex ->
                                         "rollback of destination \
                                          failed: "
                                         ^ Printexc.to_string rex
                                     in
                                     raise
                                       (Sys_error
                                          (Printf.sprintf
                                             "%s: writing source %s \
                                              failed: %s; %s"
                                             action from
                                             (Printexc.to_string exn)
                                             rollback)));
                                result_of ~changed:true planned))
                       end
                     with
                     | Sys_error message ->
                         Error ("sa_vm_run: " ^ message)
                     | Unix.Unix_error (err, _, _) ->
                         Error
                           ("sa_vm_run " ^ action ^ ": "
                          ^ Unix.error_message err)))))

let delete_action cfg ~workspace input action =
  match pick_path input with
  | None -> Error "sa_vm_run delete_file: missing path"
  | Some path -> (
      match check_write cfg ~workspace path with
      | Error e -> Error e
      | Ok () -> (
          let abs = absolutize ~workspace path in
          if
            not
              (try
                 ignore (Unix.lstat abs);
                 true
               with _ -> false)
          then Error ("sa_vm_run delete_file: " ^ path ^ " does not exist")
          else if
            (try (Unix.lstat abs).Unix.st_kind = Unix.S_DIR with _ -> false)
          then
            Error
              "sa_vm_run delete_file: recursive directory delete is \
               not implemented yet"
          else
            (* fs.delete semantics: safe_delete always moves to
               trash; delete_file follows config (move/rename =
               trash, deny = refuse, delete = direct) *)
            let mode =
              if action = "safe_delete" then "move" else cfg.fs_delete
            in
            let reference_block =
              if
                action = "safe_delete"
                && get_bool "force" input <> Some true
                && get_bool "check_references" input <> Some false
              then
                let base = Filename.basename path in
                let refs = ref [] in
                List.iter
                  (fun (rel, full) ->
                    if rel <> path && List.length !refs < 10 then
                      try
                        if
                          (Unix.stat full).Unix.st_size
                          <= 1024 * 1024
                          && contains (read_whole full) base
                        then refs := rel :: !refs
                      with _ -> ())
                  (walk ~workspace ".");
                if !refs = [] then None
                else
                  Some
                    ("sa_vm_run safe_delete: " ^ path
                    ^ " is referenced by: "
                    ^ String.concat ", " (List.rev !refs)
                    ^ " (pass force=true to delete anyway)")
              else None
            in
            match reference_block with
            | Some e -> Error e
            | None ->
            match mode with
            | "deny" ->
                Error
                  ("sa_vm_run delete_file: fs.delete=deny refuses to \
                    delete " ^ path)
            | "move" | "rename" -> (
                try
                  let dest = trash_file cfg ~workspace abs in
                  Ok
                    (result_json ~action
                       [
                         ("path", Json.String path);
                         ("trash", Json.String dest);
                         ( "output",
                           Json.String
                             ("moved " ^ path ^ " to trash " ^ dest) );
                       ])
                with exn ->
                  Error
                    ("sa_vm_run delete_file: " ^ Printexc.to_string exn))
            | _ ->
                Sys.remove abs;
                Ok
                  (result_json ~action
                     [
                       ("path", Json.String path);
                       ("output", Json.String ("deleted " ^ path));
                     ])))

let ensure_dir_action cfg ~workspace input =
  match first_string [ "path"; "dir" ] input with
  | None -> Error "sa_vm_run ensure_dir: missing path"
  | Some path -> (
      match check_write cfg ~workspace path with
      | Error e -> Error e
      | Ok () ->
          let abs = absolutize ~workspace path in
          if
            Sys.file_exists abs
            && (try (Unix.stat abs).Unix.st_kind <> Unix.S_DIR
                with _ -> false)
          then
            Error
              ("sa_vm_run ensure_dir: " ^ path
             ^ " exists and is not a directory")
          else begin
            mkdir_p abs;
            Ok
            (result_json ~action:"ensure_dir"
               [
                 ("path", Json.String path);
                 ("output", Json.String ("directory ready: " ^ path));
               ])
          end)


(* ---------- process / http / git actions (functional) ---------- *)

(* all descendants of [pid] via /proc (Linux); collected
   BEFORE killing so reparenting cannot hide grandchildren *)
let descendants_of pid =
  let ppid_of name =
    try
      let text = read_whole ("/proc/" ^ name ^ "/stat") in
      (* pid (comm) state ppid ...; comm may contain
         spaces/parens, so parse after the last ')' *)
      let close = String.rindex text ')' in
      let rest =
        String.sub text (close + 2) (String.length text - close - 2)
      in
      match String.split_on_char ' ' rest with
      | _state :: ppid :: _ -> Some (int_of_string name, int_of_string ppid)
      | _ -> None
    with _ -> None
  in
  let pairs =
    try
      Sys.readdir "/proc" |> Array.to_list
      |> List.filter_map (fun name ->
             if
               String.length name > 0
               && name.[0] >= '0' && name.[0] <= '9'
             then ppid_of name
             else None)
    with _ -> []
  in
  let rec collect frontier acc =
    let children =
      List.filter_map
        (fun (child, parent) ->
          if List.mem parent frontier && not (List.mem child acc) then
            Some child
          else None)
        pairs
    in
    if children = [] then acc else collect children (children @ acc)
  in
  collect [ pid ] []

(* argv spawn with timeout + captured output; no shell.
   Returns (exit_code, stdout, stderr, timed_out, signal,
   stdout_capped, stderr_capped): the 1MiB capture cap is
   reported, never silent. *)
let run_argv ?env ?stdin_text ~cwd ~timeout_ms argv =
  match argv with
  | [] -> Error "sa_vm_run: empty argv"
  | prog :: _ -> (
      let out_file = Filename.temp_file "savm-out" ".txt" in
      let err_file = Filename.temp_file "savm-err" ".txt" in
      let cleanup () =
        (try Sys.remove out_file with _ -> ());
        try Sys.remove err_file with _ -> ()
      in
      try
        if
          not
            (try (Unix.stat cwd).Unix.st_kind = Unix.S_DIR with _ -> false)
        then raise (Sys_error ("cwd does not exist: " ^ cwd));
        let timeout_ms = max 1 (min timeout_ms 3600000) in
        let out_fd =
          Unix.openfile out_file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600
        in
        let err_fd =
          Unix.openfile err_file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600
        in
        let in_fd =
          match stdin_text with
          | None -> Unix.openfile devnull_path [ Unix.O_RDONLY ] 0
          | Some text ->
              let stdin_file = Filename.temp_file "savm-in" ".txt" in
              let oc = open_out_bin stdin_file in
              output_string oc text;
              close_out oc;
              let fd = Unix.openfile stdin_file [ Unix.O_RDONLY ] 0 in
              (try Sys.remove stdin_file with _ -> ());
              fd
        in
        let old_cwd = Sys.getcwd () in
        let pid =
          Fun.protect
            ~finally:(fun () -> try Sys.chdir old_cwd with _ -> ())
            (fun () ->
              Sys.chdir cwd;
              (* credential prompts go to /dev/tty and would
                 write over the TUI composer while raw-mode
                 input eats the answer: force them off so a
                 missing credential is an explicit error *)
              let forced_env pairs =
                let forced = [ "GIT_TERMINAL_PROMPT"; "GCM_INTERACTIVE" ] in
                let base =
                  Unix.environment () |> Array.to_list
                  |> List.filter (fun entry ->
                         match String.index_opt entry '=' with
                         | Some i ->
                             let key = String.sub entry 0 i in
                             (not (List.mem key forced))
                             && not (List.mem_assoc key pairs)
                         | None -> true)
                in
                Array.of_list
                  (base
                  @ List.map (fun (k, v) -> k ^ "=" ^ v) pairs
                  @ [ "GIT_TERMINAL_PROMPT=0"; "GCM_INTERACTIVE=never" ])
              in
              match env with
              | None ->
                  Unix.create_process_env prog (Array.of_list argv)
                    (forced_env []) in_fd out_fd err_fd
              | Some pairs ->
                  (* an env PATH override must govern the exe
                     lookup too: create_process_env searches
                     the PARENT PATH, so resolve manually and
                     fail explicitly when not found there *)
                  let prog =
                    match List.assoc_opt "PATH" pairs with
                    | Some path when not (contains prog "/") -> (
                        let found =
                          String.split_on_char ':' path
                          |> List.find_map (fun dir ->
                                 let dir = if dir = "" then "." else dir in
                                 let candidate =
                                   Filename.concat dir prog
                                 in
                                 try
                                   Unix.access candidate [ Unix.X_OK ];
                                   if
                                     (Unix.stat candidate).Unix.st_kind
                                     = Unix.S_REG
                                   then Some candidate
                                   else None
                                 with _ -> None)
                        in
                        match found with
                        | Some candidate -> candidate
                        | None ->
                            raise
                              (Sys_error
                                 ("cannot spawn " ^ prog
                                ^ ": not found in env PATH=" ^ path)))
                    | _ -> prog
                  in
                  let env_array = forced_env pairs in
                  Unix.create_process_env prog (Array.of_list argv)
                    env_array in_fd out_fd err_fd)
        in
        Unix.close in_fd;
        Unix.close out_fd;
        Unix.close err_fd;
        let deadline =
          Unix.gettimeofday () +. (float_of_int timeout_ms /. 1000.0)
        in
        let rec wait timed_out =
          match Unix.waitpid [ Unix.WNOHANG ] pid with
          | 0, _ ->
              if Unix.gettimeofday () > deadline then begin
                (* kill the whole tree: killing only the
                   direct child orphans grandchildren. Kill
                   descendants first and give the child a
                   brief window to reap them before killing
                   it, otherwise killed grandchildren linger
                   as zombies reparented to init *)
                let reap_deadline = Unix.gettimeofday () +. 0.2 in
                let rec kill_tree () =
                  match descendants_of pid with
                  | [] -> ()
                  | tree ->
                      List.iter
                        (fun child ->
                          try Unix.kill child Sys.sigkill with _ -> ())
                        tree;
                      if Unix.gettimeofday () < reap_deadline then begin
                        Unix.sleepf 0.01;
                        kill_tree ()
                      end
                in
                kill_tree ();
                (try Unix.kill pid Sys.sigkill with _ -> ());
                let _, status = Unix.waitpid [] pid in
                (status, true)
              end
              else begin
                Unix.sleepf 0.02;
                wait timed_out
              end
          | _, status -> (status, timed_out)
        in
        let status, timed_out = wait false in
        (* WSIGNALED carries OCaml's negative pseudo signal
           numbers; map to OS numbers so exit_code follows
           the shell 128+signal convention (SEGV = 139) *)
        let os_signal signal =
          let table =
            [
              (Sys.sigabrt, 6); (Sys.sigalrm, 14); (Sys.sigfpe, 8);
              (Sys.sighup, 1); (Sys.sigill, 4); (Sys.sigint, 2);
              (Sys.sigkill, 9); (Sys.sigpipe, 13); (Sys.sigquit, 3);
              (Sys.sigsegv, 11); (Sys.sigterm, 15); (Sys.sigusr1, 10);
              (Sys.sigusr2, 12); (Sys.sigchld, 17); (Sys.sigcont, 18);
              (Sys.sigstop, 19); (Sys.sigtstp, 20); (Sys.sigttin, 21);
              (Sys.sigttou, 22); (Sys.sigvtalrm, 26); (Sys.sigprof, 27);
              (Sys.sigbus, 7); (Sys.sigpoll, 29); (Sys.sigsys, 31);
              (Sys.sigtrap, 5); (Sys.sigurg, 23); (Sys.sigxcpu, 24);
              (Sys.sigxfsz, 25);
            ]
          in
          Option.value (List.assoc_opt signal table) ~default:(abs signal)
        in
        let exit_code, signal =
          match status with
          | Unix.WEXITED code -> (code, None)
          | Unix.WSIGNALED signal ->
              let signal = os_signal signal in
              (128 + signal, Some signal)
          | Unix.WSTOPPED signal ->
              let signal = os_signal signal in
              (128 + signal, Some signal)
        in
        let read_capped path =
          try
            let ic = open_in_bin path in
            Fun.protect
              ~finally:(fun () -> close_in_noerr ic)
              (fun () ->
                let cap = 1024 * 1024 in
                let buf = Buffer.create 8192 in
                let chunk = Bytes.create 8192 in
                let rec go () =
                  (* read one byte past the cap so truncation
                     is detected and reported *)
                  if Buffer.length buf <= cap then begin
                    let got =
                      input ic chunk 0
                        (min 8192 (cap + 1 - Buffer.length buf))
                    in
                    if got > 0 then begin
                      Buffer.add_subbytes buf chunk 0 got;
                      go ()
                    end
                  end
                in
                go ();
                let text = Buffer.contents buf in
                if String.length text > cap then
                  (String.sub text 0 cap, true)
                else (text, false))
          with _ -> ("", false)
        in
        let stdout, stdout_capped = read_capped out_file in
        let stderr, stderr_capped = read_capped err_file in
        cleanup ();
        Ok
          ( exit_code,
            stdout,
            stderr,
            timed_out,
            signal,
            stdout_capped,
            stderr_capped )
      with
      | Unix.Unix_error (Unix.ENOENT, _, _)
        when not (contains prog "/") ->
          cleanup ();
          Error
            ("sa_vm_run: cannot spawn " ^ prog
           ^ ": not found in PATH. This is not a plugin \
              failure: the executable is not installed or its \
              directory (e.g. an opam switch bin) is not on \
              the PATH opencode was started with. Install it, \
              pass an absolute path as exe, or pass env PATH \
              including its directory.")
      | Unix.Unix_error (err, _, _) ->
          cleanup ();
          Error
            ("sa_vm_run: cannot spawn " ^ prog ^ ": "
            ^ Unix.error_message err)
      | exn ->
          cleanup ();
          Error ("sa_vm_run: spawn failed: " ^ Printexc.to_string exn))

let truncate_output input text =
  let max_bytes =
    clamp_limit (get_int_any [ "max_bytes"; "maxBytes" ] input)
      ~default:65536 ~max:(4 * 1024 * 1024)
  in
  let all_lines = split_lines text in
  let all_lines =
    match get_string "filter" input with
    | Some needle when needle <> "" ->
        List.filter (fun line -> contains line needle) all_lines
    | _ -> all_lines
  in
  let lines =
    match (get_int "head_lines" input, get_int "tail_lines" input) with
    | Some head, Some tail when head > 0 && tail > 0 ->
        let total = List.length all_lines in
        if total <= head + tail then all_lines
        else
          List.filteri (fun i _ -> i < head) all_lines
          @ [ Printf.sprintf "[... %d lines omitted ...]"
                (total - head - tail) ]
          @ List.filteri (fun i _ -> i >= total - tail) all_lines
    | Some head, _ when head > 0 ->
        List.filteri (fun i _ -> i < head) all_lines
    | _, Some tail when tail > 0 ->
        let total = List.length all_lines in
        List.filteri (fun i _ -> i >= total - tail) all_lines
    | _ -> all_lines
  in
  let cut_lines = List.length lines < List.length all_lines in
  let text = String.concat "\n" lines in
  if String.length text > max_bytes then
    (String.sub text 0 max_bytes, true)
  else (text, cut_lines)

let run_host_action cfg ~workspace input =
  if
    get "yield_time_ms" input <> None
    || get "yield_ms" input <> None
    || get "yieldTimeMs" input <> None
  then
    Error
      "sa_vm_run run_host: yield/session mode is not implemented; \
       run synchronously with timeout_ms"
  else
  let split_words text =
    (* plain word split; quoted shell syntax needs argv
       form (no shell is spawned) *)
    String.split_on_char ' ' text
    |> List.map String.trim
    |> List.filter (fun word -> word <> "")
  in
  let argv_of name =
    match get name input with
    | Some (Json.Array items) ->
        let rec go acc = function
          | [] -> Ok (List.rev acc)
          | Json.String value :: rest -> go (value :: acc) rest
          | Json.Number value :: rest -> go (value :: acc) rest
          | Json.Bool value :: rest ->
              go (string_of_bool value :: acc) rest
          | other :: _ ->
              Error
                (Printf.sprintf
                   "sa_vm_run run_host: '%s' items must be strings \
                    (got %s)"
                   name (json_type_name other))
        in
        go [] items
    | Some (Json.String text) -> Ok (split_words text)
    | _ -> Ok []
  in
  let argv_result =
    match get "argv" input with
    | Some (Json.Array _) | Some (Json.String _) -> argv_of "argv"
    | _ -> (
        match get_string "exe" input with
        | Some exe -> (
            match argv_of "args" with
            | Ok args -> Ok (exe :: args)
            | Error e -> Error e)
        | None -> (
            match get "command" input with
            | Some (Json.Array _) | Some (Json.String _) ->
                argv_of "command"
            | _ -> Ok []))
  in
  match argv_result with
  | Error e -> Error e
  | Ok [] -> Error "sa_vm_run run_host: missing exe/argv"
  | Ok argv ->
    let cwd =
      match get_string "cwd" input with
      | Some dir -> absolutize ~workspace dir
      | None -> workspace
    in
    let timeout_ms =
      (* reference: timeout <= 300 is seconds *)
      let raw =
        match get_int "timeout_ms" input with
        | Some n -> n
        | None -> (
            match get_int "timeout" input with
            | Some n when n <= 300 -> n * 1000
            | Some n -> n
            | None -> cfg.timeout_ms)
      in
      max 50 (min 3600000 raw)
    in
    let env_result =
      match get "env" input with
      | Some (Json.Object fields) ->
          let rec go acc = function
            | [] -> Ok (Some (List.rev acc))
            | (k, Json.String value) :: rest -> go ((k, value) :: acc) rest
            | (k, Json.Number value) :: rest -> go ((k, value) :: acc) rest
            | (k, Json.Bool value) :: rest ->
                go ((k, string_of_bool value) :: acc) rest
            | (k, other) :: _ ->
                Error
                  (Printf.sprintf
                     "sa_vm_run run_host: env '%s' must be a string \
                      (got %s)"
                     k (json_type_name other))
          in
          go [] fields
      | _ -> Ok None
    in
    let stdin_text = first_string [ "stdin"; "input" ] input in
    match env_result with
    | Error e -> Error e
    | Ok env -> (
    match run_argv ?env ?stdin_text ~cwd ~timeout_ms argv with
    | Error e -> Error e
    | Ok
        ( exit_code,
          stdout,
          stderr,
          timed_out,
          signal,
          stdout_capped,
          stderr_capped ) ->
        let stdout, truncated_out = truncate_output input stdout in
        let stderr, truncated_err = truncate_output input stderr in
        let truncated =
          truncated_out || truncated_err || stdout_capped || stderr_capped
        in
        let stderr =
          match (signal, stderr) with
          | Some signal, "" ->
              Printf.sprintf "terminated by signal %d" signal
          | _ -> stderr
        in
        let result =
          result_json ~action:"run_host"

             ([
                ("argv", strings_json argv);
                ("exit_code", Json.Number (string_of_int exit_code));
                ("timed_out", Json.Bool timed_out);
                ("truncated", Json.Bool truncated);
                ("stdout", Json.String stdout);
                ("stderr", Json.String stderr);
                ( "output",
                  Json.String
                    (stdout
                    ^ (if stderr = "" then ""
                       else "\n[stderr]\n" ^ stderr)
                    ^ if truncated then "\n[... truncated ...]"
                      else "") );
              ]
             @
             match signal with
             | Some signal ->
                 [ ("signal", Json.Number (string_of_int signal)) ]
             | None -> [])
        in
        Ok
          (if timed_out then
             mark_failed
               ~stderr:
                 (Printf.sprintf "timed out after %dms" timeout_ms)
               result "timeout" exit_code
           else if exit_code <> 0 then
             (* a plain nonzero exit (usage error, no match,
                missing package) is a normal command failure,
                not a crash; only signal death is "crashed" *)
             mark_failed
               ~stderr:
                 (Printf.sprintf
                    "command exited with code %d (no stderr)"
                    exit_code)
               result
               (if signal = None then "failed" else "crashed")
               exit_code
           else result))

let http_fetch_action cfg ~workspace input =
  match first_string [ "url"; "path" ] input with
  | None -> Error "sa_vm_run http_fetch: missing url"
  | Some url ->
      let method_ =
        Option.value (get_string "method" input) ~default:"GET"
        |> String.uppercase_ascii
      in
      let timeout_ms =
        clamp_limit
          (get_int_any [ "timeout_ms"; "timeout" ] input)
          ~default:cfg.timeout_ms ~max:3600000
      in
      let timeout_s = max 1 ((timeout_ms + 999) / 1000) in
      (* curl argv, same transport the cxu gateway fetch uses;
         no shell, no Bun/TS *)
      let argv =
        [
          "curl";
          "-sS";
          "-i";
          "-L";
          "--max-redirs";
          "10";
          "--max-time";
          string_of_int timeout_s;
        ]
        @ (if method_ = "HEAD" then [ "--head" ]
           else [ "-X"; method_ ])
        @ (match get "headers" input with
           | Some (Json.Object fields) ->
               List.concat_map
                 (fun (k, v) ->
                   match v with
                   | Json.String value -> [ "-H"; k ^ ": " ^ value ]
                   | _ -> [])
                 fields
           | Some (Json.Array items) ->
               List.concat_map
                 (function
                   | Json.String header -> [ "-H"; header ]
                   | Json.Object _ as item -> (
                       match
                         ( get_string "name" item,
                           get_string "value" item )
                       with
                       | Some name, Some value -> [ "-H"; name ^ ": " ^ value ]
                       | _ -> [])
                   | _ -> [])
                 items
           | _ -> [])
        @ (match first_string [ "body"; "content"; "data" ] input with
           | Some _ -> [ "--data-binary"; "@-" ]
           | None -> [])
        @ [ "--"; url ]
      in
      (match
         run_argv
           ?stdin_text:(first_string [ "body"; "content"; "data" ] input)
           ~cwd:workspace ~timeout_ms:(timeout_ms + 5000) argv
       with
       | Error e -> Error e
       | Ok (exit_code, stdout, stderr, timed_out, _, stdout_capped, _) ->
           if exit_code <> 0 then
             Error
               (Printf.sprintf
                  "sa_vm_run http_fetch: curl exit %d%s: %s" exit_code
                  (if timed_out then " (timed out)" else "")
                  (String.trim stderr))
           else
             let status, body =
               (* curl -i -L emits one header block per hop;
                  status/body come from the LAST block. A
                  file:// fetch has no header block at all. *)
               if not (starts_with "HTTP/" stdout) then (0, stdout)
               else
                 let rec last_block start status =
                   let line_end =
                     match String.index_from_opt stdout start '\n' with
                     | Some i -> i
                     | None -> String.length stdout
                   in
                   let first =
                     String.sub stdout start (line_end - start)
                   in
                   let status =
                     try
                       Scanf.sscanf first "HTTP/%s %d" (fun _ code -> code)
                     with _ -> status
                   in
                   let rec find_sep j =
                     if
                       j + 3 < String.length stdout
                       && String.sub stdout j 4 = "\r\n\r\n"
                     then Some (j + 4)
                     else if
                       j + 1 < String.length stdout
                       && String.sub stdout j 2 = "\n\n"
                     then Some (j + 2)
                     else if j < String.length stdout then find_sep (j + 1)
                     else None
                   in
                   match find_sep start with
                   | None -> (status, "")
                   | Some body_start ->
                       if
                         body_start + 5 <= String.length stdout
                         && String.sub stdout body_start 5 = "HTTP/"
                       then last_block body_start status
                       else
                         ( status,
                           String.sub stdout body_start
                             (String.length stdout - body_start) )
                 in
                 last_block 0 0
             in
             let body, truncated = truncate_output input body in
             let truncated = truncated || stdout_capped in
             let result =
               result_json ~action:"http_fetch"
                 ([
                    ("url", Json.String url);
                    ("status", Json.Number (string_of_int status));
                    ("truncated", Json.Bool truncated);
                    ( "output",
                      Json.String
                        (body
                        ^ if truncated then "\n[... truncated ...]"
                          else "") );
                  ]
                 @
                 if status >= 400 then
                   [
                     ( "stderr",
                       Json.String
                         (Printf.sprintf "HTTP %d" status) );
                   ]
                 else [])
             in
             Ok
               (if status >= 400 then mark_failed result "sa_error" 1
                else result))

let git_action cfg ~workspace input action =
  let workspace =
    match first_string [ "repo"; "dir"; "target" ] input with
    | Some dir -> absolutize ~workspace dir
    | None -> workspace
  in
  let args =
    match action with
    | "git_status" -> [ "status"; "--porcelain=v1"; "--branch"; "-uall" ]
    | "git_diff" ->
        [ "diff" ]
        @ (if get_bool "staged" input = Some true then [ "--cached" ]
           else [])
        @ (match get_int "diff_context" input with
           | Some n when n >= 0 -> [ "-U" ^ string_of_int (min n 100) ]
           | _ -> [])
        @ (if get_bool "stat_only" input = Some true then [ "--stat" ]
           else [])
        @ Option.to_list
            (first_string [ "revision"; "range" ] input)
        @ (match get_string "path" input with
           | Some path -> [ "--"; path ]
           | None -> [])
    | "git_log" ->
        let count =
          clamp_limit
            (get_int_any [ "count"; "max_count"; "maxCount"; "limit" ]
               input)
            ~default:20 ~max:1000
        in
        [ "log"; "--oneline"; "-n"; string_of_int count ]
        @ Option.to_list (first_string [ "revision"; "range" ] input)
        @ (match get_string "path" input with
           | Some path -> [ "--"; path ]
           | None -> [])
    | _ -> []
  in
  match
    run_argv ~cwd:workspace ~timeout_ms:cfg.timeout_ms ("git" :: args)
  with
  | Error e -> Error e
  | Ok (exit_code, stdout, stderr, timed_out, _, stdout_capped, _) ->
      if exit_code <> 0 then
        Error
          (Printf.sprintf "sa_vm_run %s: git exit %d%s: %s" action
             exit_code
             (if timed_out then " (timed out)" else "")
             (String.trim stderr))
      else
        let raw = stdout in
        let stdout, truncated = truncate_output input stdout in
        let truncated = truncated || stdout_capped in
        let structured =
          match action with
          | "git_status" ->
              let lines = split_lines raw in
              let branch =
                match lines with
                | first :: _ when starts_with "## " first ->
                    String.sub first 3 (String.length first - 3)
                | _ -> ""
              in
              let entries =
                List.filter_map
                  (fun line ->
                    if String.length line >= 4 && not (starts_with "##" line)
                    then
                      Some
                        (Json.Object
                           [
                             ( "status",
                               Json.String (String.sub line 0 2) );
                             ( "path",
                               Json.String
                                 (String.sub line 3
                                    (String.length line - 3)) );
                           ])
                    else None)
                  lines
              in
              [
                ("branch", Json.String branch);
                ("entries", Json.Array entries);
                ("count", Json.Number (string_of_int (List.length entries)));
              ]
          | "git_log" ->
              let commits =
                List.filter_map
                  (fun line ->
                    match String.index_opt line ' ' with
                    | Some i when i > 0 ->
                        Some
                          (Json.Object
                             [
                               ("hash", Json.String (String.sub line 0 i));
                               ( "subject",
                                 Json.String
                                   (String.sub line (i + 1)
                                      (String.length line - i - 1)) );
                             ])
                    | _ -> None)
                  (split_lines raw)
              in
              [ ("commits", Json.Array commits) ]
          | _ -> []
        in
        Ok
          (result_json ~action
             ([
                ("exit_code", Json.Number (string_of_int exit_code));
                ("truncated", Json.Bool truncated);
                ( "output",
                  Json.String
                    (stdout
                    ^ if truncated then "\n[... truncated ...]"
                      else "") );
              ]
             @ structured))

(* ---------- AST lookup (tree-sitter + lexer fallback) ---------- *)

let language_of_path path =
  let ext =
    match String.rindex_opt path '.' with
    | Some i ->
        String.lowercase_ascii
          (String.sub path (i + 1) (String.length path - i - 1))
    | None -> ""
  in
  match ext with
  | "ml" -> Some "ocaml"
  | "mli" -> Some "ocaml_interface"
  | "ts" | "mts" | "cts" -> Some "typescript"
  | "tsx" -> Some "tsx"
  | "jsx" -> Some "javascript"
  | "js" | "mjs" | "cjs" -> Some "javascript"
  | "py" | "pyi" | "pyw" -> Some "python"
  | "rs" -> Some "rust"
  | "go" -> Some "go"
  | "sh" | "bash" | "zsh" -> Some "bash"
  | "json" -> Some "json"
  | "toml" -> Some "toml"
  | "yaml" | "yml" -> Some "yaml"
  | "zig" -> Some "zig"
  | "c" | "h" -> Some "c"
  | "cpp" | "cc" | "cxx" | "hpp" | "hh" | "hxx" -> Some "cpp"
  | "java" -> Some "java"
  | "cs" -> Some "c_sharp"
  | _ -> None

type symbol = {
  s_name : string;
  s_kind : string;
  s_start : int;
  s_end : int;
  s_col : int;
  s_name_start_byte : int;
  s_name_end_byte : int;
  s_signature : string;
  s_children : symbol list;
}

let truncate_signature text =
  let single =
    text |> String.split_on_char '\n' |> List.hd |> String.trim
  in
  if String.length single <= 60 then single
  else
    let cut = ref 57 in
    while
      !cut > 0
      && Char.code single.[!cut] >= 0x80
      && Char.code single.[!cut] < 0xC0
    do
      decr cut
    done;
    String.sub single 0 !cut ^ "..."

(* AST node type -> OutlineSymbol kind (reference shape) *)
let decl_kind = function
  | "function_declaration" | "function_definition" | "function_item"
  | "generator_function_declaration" ->
      Some "function"
  | "function_signature_item" | "method_elem" -> Some "method"
  | "macro_definition" -> Some "macro"
  | "enum_variant" -> Some "variant"
  | "struct_declaration" | "union_declaration" | "opaque_declaration" ->
      Some "struct"
  | "error_set_declaration" -> Some "enum"
  | "test_declaration" -> Some "function"
  | "method_definition" | "method_declaration" | "method_signature"
  | "constructor_declaration" ->
      Some "method"
  | "class_declaration" | "class_definition" | "abstract_class_declaration"
  | "class_specifier" | "class" | "record_declaration"
  | "class_type_definition" ->
      Some "class"
  | "struct_item" | "struct_specifier" -> Some "struct"
  | "interface_declaration" -> Some "interface"
  | "enum_declaration" | "enum_item" | "enum_specifier" -> Some "enum"
  | "trait_item" -> Some "trait"
  | "impl_item" -> Some "impl"
  | "type_alias_declaration" | "type_item" | "type_definition"
  | "type_declaration" ->
      Some "type"
  | "mod_item" | "module_definition" | "module" | "internal_module"
  | "namespace_definition" | "namespace_declaration" ->
      Some "module"
  | "const_item" | "static_item" | "const_declaration" -> Some "constant"
  | "lexical_declaration" | "variable_declaration" | "var_declaration" ->
      Some "variable"
  | "value_definition" | "value_specification" -> Some "function"
  | "module_type_definition" -> Some "type"
  | "decorated_definition" -> None
  | "exception_definition" -> Some "variant"
  | "pair" | "block_mapping_pair" | "flow_pair" -> Some "variable"
  | "table" | "table_array_element" -> Some "module"
  | _ -> None

(* in priority order: a method's name node beats a string
   literal in its body, a plain identifier beats a type *)
let name_node_types =
  [
    "identifier";
    "value_name";
    "method_name";
    "constructor_name";
    "module_name";
    "module_type_name";
    "class_name";
    "type_constructor";
    "field_identifier";
    "property_identifier";
    "type_identifier";
    "constant";
    "plain_scalar";
    "single_quote_scalar";
    "double_quote_scalar";
    "bare_key";
    "dotted_key";
    "string";
  ]

let rec find_name_node (node : Savm_treesitter.node) =
  match
    List.find_opt
      (fun (child : Savm_treesitter.node) -> child.field = Some "name")
      node.children
  with
  | Some child -> Some child
  | None -> (
      (* declarator/binding wrappers first: a C++ template
         function's return type (type_identifier T) is a
         direct child and must not win over the declarator
         carrying the real name *)
      match
        List.find_map
          (fun (child : Savm_treesitter.node) ->
            if
              List.mem child.kind
                [
                  "let_binding";
                  "type_binding";
                  "module_binding";
                  "class_binding";
                  "type_spec";
                  "const_spec";
                  "var_spec";
                  "variable_declarator";
                  "pattern";
                  "value_pattern";
                  "exception_constructor";
                  "constructor_declaration";
                  "function_declarator";
                  "pointer_declarator";
                  "parenthesized_declarator";
                  "array_declarator";
                  "init_declarator";
                  "declaration";
                  "field_declaration";
                  "constructor_or_destructor_definition";
                  "qualified_identifier";
                  "template_declaration";
                  "linkage_specification";
                  "export_statement";
                  "decorated_definition";
                  "generic_type";
                  "scoped_type_identifier";
                  "flow_node";
                  "block_node";
                ]
            then find_name_node child
            else None)
          node.children
      with
      | Some child -> Some child
      | None ->
          List.find_map
            (fun kind ->
              List.find_opt
                (fun (child : Savm_treesitter.node) -> child.kind = kind)
                node.children)
            name_node_types)

let rec symbols_of_ast ?(language = "") ?(parent_kind = "") source
    (node : Savm_treesitter.node) =
  (* a decorator wrapper is transparent for parentage: a
     decorated method is still a method, and its range
     starts at the decorator *)
  let child_parent =
    if node.kind = "decorated_definition" then parent_kind else node.kind
  in
  let child_symbols =
    List.concat_map
      (symbols_of_ast ~language ~parent_kind:child_parent source)
      node.children
  in
  let child_symbols =
    if node.kind = "decorated_definition" then
      List.map
        (fun sym -> { sym with s_start = min sym.s_start node.start_line })
        child_symbols
    else child_symbols
  in
  let kind =
    if
      (node.kind = "pair" || node.kind = "block_mapping_pair"
       || node.kind = "flow_pair")
      && not (List.mem language [ "json"; "toml"; "yaml" ])
    then None
    else if
      (* locals inside a function body are not outline
         symbols (go var z, js const x, ...) *)
      List.mem node.kind
        [
          "lexical_declaration";
          "variable_declaration";
          "var_declaration";
          "const_declaration";
          "const_item";
          "static_item";
        ]
      && List.mem parent_kind
           [
             "block";
             "statement_block";
             "statement_list";
             "function_body";
             "compound_statement";
           ]
    then None
    else if
      node.kind = "constructor_declaration"
      && List.mem language [ "ocaml"; "ocaml_interface" ]
    then Some "variant"
    else if
      (node.kind = "function_definition" || node.kind = "function_item"
       || node.kind = "function_declaration")
      && (parent_kind = "class_definition"
          || parent_kind = "block"
          || parent_kind = "declaration_list"
          || parent_kind = "impl_item" || parent_kind = "trait_item"
          || parent_kind = "struct_declaration"
          || parent_kind = "container_field"
          || (parent_kind = "declaration" && language = "zig"))
      && List.mem language [ "python"; "rust"; "zig" ]
    then Some "method"
    else
      match decl_kind node.kind with
      | Some "variable" when node.kind = "lexical_declaration" ->
          let text = String.trim (Savm_treesitter.text_of source node) in
          if contains text "=>" || contains text "function" then
            Some "function"
          else if starts_with "const " text then Some "constant"
          else Some "variable"
      | Some "variable" when node.kind = "variable_declaration" ->
          (* zig: const Greeter = struct {...} is a struct,
             not a variable *)
          let text = String.trim (Savm_treesitter.text_of source node) in
          if contains text "= struct" || contains text "= packed struct"
          then Some "struct"
          else if contains text "= enum" then Some "enum"
          else if contains text "= union" then Some "struct"
          else if contains text "= error" then Some "enum"
          else if starts_with "const " text then Some "constant"
          else Some "variable"
      | Some "type" when node.kind = "type_declaration" ->
          let text = Savm_treesitter.text_of source node in
          if contains text "struct" then Some "struct"
          else if contains text "interface" then Some "interface"
          else Some "type"
      | other -> other
  in
  match kind with
  | None -> child_symbols
  | Some kind -> (
      let name_node =
        if node.kind = "impl_item" then
          (* impl<T> Trait<T> for Type<T>: the symbol is the
             implementing type (field "type"), not the trait *)
          match
            List.find_opt
              (fun (child : Savm_treesitter.node) ->
                child.field = Some "type")
              node.children
          with
          | Some child -> find_name_node child |> Option.fold ~none:(Some child) ~some:Option.some
          | None -> find_name_node node
        else find_name_node node
      in
      match name_node with
      | None -> child_symbols
      | Some name_node ->
          let name =
            Savm_treesitter.text_of source name_node
            |> String.trim
            |> fun text ->
            (* strip quotes for json/yaml keys *)
            let text =
              if
                String.length text >= 2
                && text.[0] = '"'
                && text.[String.length text - 1] = '"'
              then String.sub text 1 (String.length text - 2)
              else text
            in
            (* strip generic arguments: SqlRepo<T> -> SqlRepo *)
            match String.index_opt text '<' with
            | Some i when node.kind = "impl_item" ->
                String.sub text 0 i
            | _ -> text
          in
          if name = "" || contains name "\n" then child_symbols
          else
            (* typedef struct Point {...} Point; must not
               nest a duplicate struct Point under type Point *)
            let child_symbols =
              if
                node.kind = "type_definition"
                || node.kind = "exception_definition"
              then
                List.filter (fun sym -> sym.s_name <> name) child_symbols
              else child_symbols
            in
            [
              {
                s_name = name;
                s_kind = kind;
                s_start = node.start_line;
                s_end = node.end_line;
                s_col = name_node.start_col;
                s_name_start_byte = name_node.start_byte;
                s_name_end_byte = name_node.end_byte;
                s_signature =
                  truncate_signature (Savm_treesitter.text_of source node);
                s_children = child_symbols;
              };
            ])

let rec symbol_json sym =
  Json.Object
    ([
       ("name", Json.String sym.s_name);
       ("kind", Json.String sym.s_kind);
       ("startLine", Json.Number (string_of_int sym.s_start));
       ("endLine", Json.Number (string_of_int sym.s_end));
       ("signature", Json.String sym.s_signature);
     ]
    @
    if sym.s_children = [] then []
    else
      [
        ( "children",
          Json.Array (List.map symbol_json sym.s_children) );
      ])

let format_outline_tree path total_lines symbols =
  (* reversed accumulator: appending per symbol is O(n^2)
     and made a 20k-symbol outline take seconds *)
  let lines =
    ref
      [
        Printf.sprintf "[outline] %s (%d lines, %d top-level symbols)"
          path total_lines (List.length symbols);
      ]
  in
  if symbols = [] then
    lines := "  (no top-level structural declarations found)" :: !lines
  else begin
    let rec print prefix list =
      let total = List.length list in
      List.iteri
        (fun i sym ->
          let is_last = i = total - 1 in
          let branch = if is_last then "└── " else "├── " in
          let next_prefix = prefix ^ if is_last then "    " else "│   " in
          lines :=
            Printf.sprintf "%s%s%s %s [L%d-%d] (%s)" prefix branch
              sym.s_kind sym.s_name sym.s_start sym.s_end sym.s_signature
            :: !lines;
          print next_prefix sym.s_children)
        list
    in
    print "" symbols
  end;
  String.concat "\n" (List.rev !lines)


(* lexer fallback for languages without a grammar (or when
   the build degraded): declaration-line recognition only,
   labeled engine=lexer-fallback in results *)
let lexer_symbols source =
  let patterns =
    [
      ("function", "function ");
      ("function", "def ");
      ("function", "fn ");
      ("function", "func ");
      ("class", "class ");
      ("interface", "interface ");
      ("struct", "struct ");
      ("enum", "enum ");
      ("trait", "trait ");
      ("impl", "impl ");
      ("type", "type ");
      ("module", "module ");
      ("function", "let ");
      ("constant", "const ");
      ("constant", "val ");
    ]
  in
  split_lines source
  |> List.mapi (fun i line ->
         let line = String.trim line in
         (* strip export/pub/async prefixes, skip comments *)
         let rec strip line =
           List.fold_left
             (fun acc prefix ->
               if starts_with prefix acc then
                 String.trim
                   (String.sub acc (String.length prefix)
                      (String.length acc - String.length prefix))
               else acc)
             line
             [ "export default "; "export "; "pub "; "async "; "public " ]
           |> fun stripped ->
           if stripped = line then line else strip stripped
         in
         (i + 1, strip line))
  |> List.filter (fun (_, line) ->
         not
           (starts_with "//" line || starts_with "#" line
            || starts_with "/*" line || starts_with "*" line))
  |> List.filter_map (fun (lineno, line) ->
         List.find_map
           (fun (kind, prefix) ->
             if starts_with prefix line then
               let rest =
                 String.sub line (String.length prefix)
                   (String.length line - String.length prefix)
                 |> String.trim
               in
               let rest =
                 (* let rec f / let mut x: skip modifiers *)
                 List.fold_left
                   (fun acc modifier ->
                     if starts_with modifier acc then
                       String.trim
                         (String.sub acc (String.length modifier)
                            (String.length acc - String.length modifier))
                     else acc)
                   rest [ "rec "; "mut " ]
               in
               let name =
                 let buf = Buffer.create 16 in
                 let rec take j =
                   if j < String.length rest then
                     match rest.[j] with
                     | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '\''
                       ->
                         Buffer.add_char buf rest.[j];
                         take (j + 1)
                     | _ -> ()
                 in
                 take 0;
                 Buffer.contents buf
               in
               if name = "" then None
               else
                 Some
                   {
                     s_name = name;
                     s_kind = kind;
                     s_start = lineno;
                     s_end = lineno;
                     s_col = 1;
                     s_name_start_byte = 0;
                     s_name_end_byte = 0;
                     s_signature = truncate_signature line;
                     s_children = [];
                   }
             else None)
           patterns)

(* returns (engine, language, symbols, ast option) *)
let outline_of_source path source =
  match language_of_path path with
  | Some language
    when List.mem language (Savm_treesitter.available ()) -> (
      match Savm_treesitter.parse language source with
      | Some root ->
          ("tree-sitter", Some language, symbols_of_ast ~language source root, Some root)
      | None -> ("lexer-fallback", Some language, lexer_symbols source, None))
  | language -> ("lexer-fallback", language, lexer_symbols source, None)

let pick_symbol input =
  List.find_map
    (fun key ->
      match get_string key input with
      | Some symbol when String.trim symbol <> "" ->
          Some (String.trim symbol)
      | _ -> None)
    [ "symbol"; "name"; "query"; "target"; "old_name"; "new_name"; "content" ]

let file_outline_action _cfg ~workspace input =
  match pick_path input with
  | None -> Error "sa_vm_run file_outline: missing path"
  | Some path -> (
      let abs = absolutize ~workspace path in
      try
        let source = read_whole abs in
        let engine, language, symbols, ast =
          outline_of_source path source
        in
        (* syntax errors must be visible: tree-sitter ERROR
           nodes mean the outline may be partial/invented *)
        let parse_errors =
          match ast with
          | None -> 0
          | Some root ->
              let rec count (node : Savm_treesitter.node) =
                (if node.kind = "ERROR" || node.kind = "MISSING" then 1
                 else 0)
                + List.fold_left
                    (fun acc child -> acc + count child)
                    0 node.children
              in
              count root
        in
        let total = List.length (split_lines source) in

        let max_symbols =
          clamp_limit
            (get_int_any [ "max_symbols"; "max_results"; "limit" ] input)
            ~default:500 ~max:100000
        in
        let shown = List.filteri (fun i _ -> i < max_symbols) symbols in
        let truncated = List.length symbols > List.length shown in
        let output = format_outline_tree path total shown in
        let output =
          if parse_errors > 0 then
            output
            ^ Printf.sprintf
                "\n  [parse errors: %d ERROR node(s); outline may \
                 be partial]"
                parse_errors
          else output
        in
        Ok
          (result_json ~action:"file_outline"
             [
               ("filePath", Json.String path);
               ( "language",
                 match language with
                 | Some lang -> Json.String lang
                 | None -> Json.Null );
               ("engine", Json.String engine);
               ("totalLines", Json.Number (string_of_int total));

               ( "parseErrors",
                 Json.Number (string_of_int parse_errors) );
               ("count", Json.Number (string_of_int (List.length symbols)));
               ("truncated", Json.Bool truncated);
               ("symbols", Json.Array (List.map symbol_json shown));
               ( "output",
                 Json.String
                   (with_marker output truncated (List.length shown)
                      (List.length symbols)) );
             ])
      with Sys_error message -> Error ("sa_vm_run: " ^ message))

let ast_files ~workspace dir =
  walk ~workspace dir
  |> List.filter (fun (rel, _) -> language_of_path rel <> None)

let rec flatten_symbols symbols =
  List.concat_map
    (fun sym -> sym :: flatten_symbols sym.s_children)
    symbols

let find_definition_action _cfg ~workspace input =
  match pick_symbol input with
  | None -> Error "sa_vm_run find_definition: missing symbol"
  | Some symbol -> (
      let dir = pick_dir input in
      match check_dir_exists ~workspace dir with
      | Error e -> Error e
      | Ok () ->
      let limit =
        clamp_limit
          (get_int_any [ "max_results"; "limit" ] input)
          ~default:50 ~max:100000
      in
      let hits = ref [] in
      let total_hits = ref 0 in
      List.iter
        (fun (rel, full) ->
          if true then
            try
              let source = read_whole full in
              let engine, _, symbols, _ = outline_of_source rel source in
              List.iter
                (fun sym ->
                  if sym.s_name = symbol then begin
                    incr total_hits;
                    if List.length !hits < limit then
                    hits :=
                      Json.Object
                        [
                          ("file", Json.String rel);
                          ("line", Json.Number (string_of_int sym.s_start));
                          ("column", Json.Number (string_of_int sym.s_col));
                          ("kind", Json.String sym.s_kind);
                          ("engine", Json.String engine);
                          ("signature", Json.String sym.s_signature);
                        ]
                      :: !hits
                  end)
                (flatten_symbols symbols)
            with Sys_error _ -> ())
        (ast_files ~workspace dir);
      let hits = List.rev !hits in
      Ok
        (result_json ~action:"find_definition"
           [
             ("symbol", Json.String symbol);
             ("definitions", Json.Array hits);
             ("count", Json.Number (string_of_int !total_hits));
             ("truncated", Json.Bool (!total_hits > List.length hits));
             ( "output",
               Json.String
                 (with_marker
                    (String.concat "\n"
                       (List.map
                          (fun hit ->
                            Printf.sprintf "%s:%s %s %s"
                              (Option.value (get_string "file" hit)
                                 ~default:"")
                              (match get "line" hit with
                               | Some (Json.Number n) -> n
                               | _ -> "?")
                              (Option.value (get_string "kind" hit)
                                 ~default:"")
                              (Option.value (get_string "signature" hit)
                                 ~default:""))
                          hits))
                    (!total_hits > List.length hits)
                    (List.length hits) !total_hits) );
           ]))

let identifier_node_types =
  [
    "identifier";
    "type_identifier";
    "field_identifier";
    "property_identifier";
    "value_name";
    "type_constructor";
    "module_name";
    "class_name";
    "shorthand_property_identifier";
    "shorthand_property_identifier_pattern";
    "variable_name";
    "command_name";
    "constructor_name";
    "constant";
    "namespace_identifier";
    "nested_identifier";
    "field_name";
    "method_name";
    "module_type_name";
    "private_property_identifier";
    "shorthand_field_identifier";
    "bare_key";
    (* OCaml let f dup = ... : the parameter node itself is
       the binding leaf (other grammars' parameter text
       carries types, so exact-symbol match stays safe) *)
    "parameter";
  ]

let find_references_action _cfg ~workspace input =
  match pick_symbol input with
  | None -> Error "sa_vm_run find_references: missing symbol"
  | Some symbol -> (
      let dir = pick_dir input in
      match check_dir_exists ~workspace dir with
      | Error e -> Error e
      | Ok () ->
      let limit =
        clamp_limit
          (get_int_any [ "max_results"; "limit" ] input)
          ~default:50 ~max:100000
      in
      let hits = ref [] in
      let total_hits = ref 0 in
      List.iter
        (fun (rel, full) ->
          if true then
            try
              let source = read_whole full in
              let engine, language, symbols, ast =
                outline_of_source rel source
              in
              ignore language;
              let def_ranges =
                flatten_symbols symbols
                |> List.filter (fun sym -> sym.s_name = symbol)
                |> List.map (fun sym ->
                       (sym.s_name_start_byte, sym.s_name_end_byte))
              in
              let lines = split_lines source in
              let preview line =
                match List.nth_opt lines (line - 1) with
                | Some text ->
                    let text = String.trim text in
                    if String.length text > 500 then
                      String.sub text 0 500 ^ "..."
                    else text
                | None -> ""
              in
              (match ast with
               | Some root ->
                   let rec visit parent_kind (node : Savm_treesitter.node) =
                     if true then begin
                       if
                         List.mem node.kind identifier_node_types
                         && Savm_treesitter.text_of source node = symbol
                       then begin
                         incr total_hits;
                         if List.length !hits < limit then begin
                         let is_def =
                           List.exists
                             (fun (a, b) ->
                               node.start_byte >= a && node.end_byte <= b
                               && a <> b)
                             def_ranges
                           (* parameter bindings shadow outer
                              definitions: they define the local *)
                           || List.mem parent_kind
                                [
                                  "required_parameter";
                                  "optional_parameter";
                                  "parameters";
                                  "parameter";
                                  "formal_parameter";
                                  "typed_parameter";
                                  "default_parameter";
                                  "value_pattern";
                                ]
                           || node.kind = "parameter"
                         in
                         hits :=
                           Json.Object
                             [
                               ("file", Json.String rel);
                               ( "line",
                                 Json.Number
                                   (string_of_int node.start_line) );
                               ( "column",
                                 Json.Number
                                   (string_of_int node.start_col) );
                               ( "kind",
                                 Json.String
                                   (if is_def then "definition"
                                    else
                                      let line_text =
                                        String.lowercase_ascii
                                          (preview node.start_line)
                                      in
                                      if
                                        contains line_text "import"
                                        || contains line_text "require("
                                        || contains line_text "use "
                                        || contains line_text "from "
                                      then "import"
                                      else "use") );
                               ("engine", Json.String engine);
                               ( "preview",
                                 Json.String (preview node.start_line) );
                             ]
                           :: !hits
                         end
                       end;
                       List.iter (visit node.kind) node.children
                     end
                   in
                   visit "" root
               | None ->
                   (* lexer fallback: word-boundary text scan *)
                   List.iteri
                     (fun i line ->
                       if contains line symbol then begin
                         incr total_hits;
                         if List.length !hits < limit then
                         hits :=
                           Json.Object
                             [
                               ("file", Json.String rel);
                               ("line", Json.Number (string_of_int (i + 1)));
                               ("column", Json.Number "1");
                               ("kind", Json.String "use");
                               ("engine", Json.String engine);
                               ("preview", Json.String (String.trim line));
                             ]
                           :: !hits
                       end)
                     lines)
            with Sys_error _ -> ())
        (ast_files ~workspace dir);
      let hits = List.rev !hits in
      Ok
        (result_json ~action:"find_references"
           [
             ("symbol", Json.String symbol);
             ("references", Json.Array hits);
             ("count", Json.Number (string_of_int !total_hits));
             ("truncated", Json.Bool (!total_hits > List.length hits));
             ( "output",
               Json.String
                 (with_marker
                    (String.concat "\n"
                       (List.map
                          (fun hit ->
                            Printf.sprintf "%s:%s [%s] %s"
                              (Option.value (get_string "file" hit)
                                 ~default:"")
                              (match get "line" hit with
                               | Some (Json.Number n) -> n
                               | _ -> "?")
                              (Option.value (get_string "kind" hit)
                                 ~default:"")
                              (Option.value (get_string "preview" hit)
                                 ~default:""))
                          hits))
                    (!total_hits > List.length hits)
                    (List.length hits) !total_hits) );
           ]))

(* rename_symbol / symbol_rename (reference nativeRenameSymbol
   + renameSymbolInContent): identifier-node exact rename
   across files, strings/comments untouched. Policy gate
   (tools.renameSymbol) is enforcement and deferred by user
   order, like the other enhance switches. Added over the
   reference: new_name must be a valid identifier and must
   not already be defined in the target set (conflict), and
   the lexer fallback skips strings/comments instead of the
   reference bare word regex. *)
type rename_edit = {
  r_start : int;
  r_end : int;
  r_line : int;
  r_preview : string;
}

let rename_edits_in_content rel source symbol =
  let engine, _, symbols, ast = outline_of_source rel source in
  let lines = split_lines source in
  let preview line =
    match List.nth_opt lines (line - 1) with
    | Some text -> String.trim text
    | None -> ""
  in
  let edits = ref [] in
  (match ast with
   | Some root ->
       let seen = Hashtbl.create 64 in
       let rec visit (node : Savm_treesitter.node) =
         if
           List.mem node.kind identifier_node_types
           && Savm_treesitter.text_of source node = symbol
           && not (Hashtbl.mem seen (node.start_byte, node.end_byte))
         then begin
           Hashtbl.add seen (node.start_byte, node.end_byte) ();
           edits :=
             {
               r_start = node.start_byte;
               r_end = node.end_byte;
               r_line = node.start_line;
               r_preview = preview node.start_line;
             }
             :: !edits
         end;
         List.iter visit node.children
       in
       visit root
   | None ->
       (* lexer fallback: word-boundary scan that skips line/
          block comments and quoted strings (template literal
          interpolations are skipped whole, conservatively) *)
       let n = String.length source in
       let m = String.length symbol in
       let word_char c =
         (c >= 'a' && c <= 'z')
         || (c >= 'A' && c <= 'Z')
         || (c >= '0' && c <= '9')
         || c = '_' || c = '$' || Char.code c >= 128
       in
       let line_at pos =
         let rec count i acc =
           if i >= pos then acc
           else count (i + 1) (if source.[i] = '\n' then acc + 1 else acc)
         in
         count 0 1
       in
       let rec scan i =
         if i < n then
           let c = source.[i] in
           if c = '/' && i + 1 < n && source.[i + 1] = '/' then
             scan (skip_to_eol (i + 2))
           else if c = '/' && i + 1 < n && source.[i + 1] = '*' then
             scan (skip_block (i + 2))
           else if c = '#' && (i = 0 || source.[i - 1] = '\n') then
             scan (skip_to_eol (i + 1))
           else if c = '"' || c = '\'' || c = '`' then
             scan (skip_string c (i + 1))
           else begin
             if
               i + m <= n
               && String.sub source i m = symbol
               && (i = 0 || not (word_char source.[i - 1]))
               && (i + m >= n || not (word_char source.[i + m]))
             then begin
               let line = line_at i in
               edits :=
                 {
                   r_start = i;
                   r_end = i + m;
                   r_line = line;
                   r_preview = preview line;
                 }
                 :: !edits;
               scan (i + m)
             end
             else scan (i + 1)
           end
       and skip_to_eol i =
         if i >= n || source.[i] = '\n' then i else skip_to_eol (i + 1)
       and skip_block i =
         if i + 1 >= n then n
         else if source.[i] = '*' && source.[i + 1] = '/' then i + 2
         else skip_block (i + 1)
       and skip_string quote i =
         if i >= n then n
         else if source.[i] = '\\' then skip_string quote (i + 2)
         else if source.[i] = quote then i + 1
         else if source.[i] = '\n' && quote <> '`' then i
         else skip_string quote (i + 1)
       in
       scan 0);
  let edits =
    List.sort (fun a b -> compare a.r_start b.r_start) !edits
  in
  (engine, symbols, edits)

let apply_rename_edits source edits new_name =
  let buf = Buffer.create (String.length source + 64) in
  let pos = ref 0 in
  List.iter
    (fun edit ->
      Buffer.add_substring buf source !pos (edit.r_start - !pos);
      Buffer.add_string buf new_name;
      pos := edit.r_end)
    edits;
  Buffer.add_substring buf source !pos (String.length source - !pos);
  Buffer.contents buf

let valid_identifier name =
  let n = String.length name in
  n > 0
  &&
  let first = name.[0] in
  ((first >= 'a' && first <= 'z')
   || (first >= 'A' && first <= 'Z')
   || first = '_' || first = '$' || Char.code first >= 128)
  &&
  let rec go i =
    i >= n
    ||
    let c = name.[i] in
    ((c >= 'a' && c <= 'z')
     || (c >= 'A' && c <= 'Z')
     || (c >= '0' && c <= '9')
     || c = '_' || c = '$' || Char.code c >= 128)
    && go (i + 1)
  in
  go 1

let rename_symbol_action _cfg ~workspace input =
  let started = Unix.gettimeofday () in
  let symbol =
    Option.value
      (first_string [ "symbol"; "old_name"; "old_text" ] input)
      ~default:""
    |> String.trim
  in
  let new_name =
    Option.value
      (first_string [ "new_name"; "new_text" ] input)
      ~default:""
    |> String.trim
  in
  if symbol = "" then
    Error "symbol (or old_name) parameter is required for rename_symbol"
  else if new_name = "" then
    Error "new_name parameter is required for rename_symbol"
  else if symbol = new_name then
    Ok
      (result_json ~action:"rename_symbol"
         [
           ("symbol", Json.String symbol);
           ("new_name", Json.String new_name);
           ("changed", Json.Bool false);
           ( "output",
             Json.String
               (Printf.sprintf
                  "[rename_symbol] old name '%s' and new name '%s' \
                   are identical; no changes applied."
                  symbol new_name) );
         ])
  else if not (valid_identifier new_name) then
    Error
      (Printf.sprintf
         "sa_vm_run rename_symbol: new_name '%s' is not a valid \
          identifier"
         new_name)
  else
    let dry_run =
      Option.value
        (match get_bool "dry_run" input with
         | Some b -> Some b
         | None -> get_bool "dryRun" input)
        ~default:false
    in
    let detail =
      Option.value (get_bool "detail" input) ~default:true
    in
    let timeout_ms =
      match get_int_any [ "timeout_ms"; "timeout" ] input with
      | Some n when n > 0 -> n
      | _ -> 15000
    in
    let string_list key =
      match get key input with
      | Some (Json.Array items) ->
          List.filter_map
            (function
              | Json.String s when String.trim s <> "" ->
                  Some (String.trim s)
              | _ -> None)
            items
      | Some (Json.String s) when String.trim s <> "" ->
          [ String.trim s ]
      | _ -> []
    in
    let candidates =
      match string_list "candidate_files" with
      | [] -> string_list "files"
      | list -> list
    in
    let rel_of abs =
      let ws = normalize workspace in
      let abs = normalize abs in
      if starts_with (ws ^ "/") abs then
        String.sub abs (String.length ws + 1)
          (String.length abs - String.length ws - 1)
      else abs
    in
    let targets_result =
      if candidates <> [] then
        (* reference: nonexistent candidates are skipped *)
        Ok
          (List.concat_map
             (fun pat ->
               let abs = absolutize ~workspace pat in
               match try Some (Unix.stat abs) with _ -> None with
               | Some stat when stat.Unix.st_kind = Unix.S_REG ->
                   [ (rel_of abs, abs) ]
               | Some stat when stat.Unix.st_kind = Unix.S_DIR ->
                   ast_files ~workspace pat
                   |> List.map (fun (rel, full) ->
                          ( (if pat = "." then rel else pat ^ "/" ^ rel),
                            full ))
               | _ -> [])
             candidates)
      else
        match pick_path input with
        | Some path -> (
            let abs = absolutize ~workspace path in
            match try Some (Unix.stat abs) with _ -> None with
            | Some stat when stat.Unix.st_kind = Unix.S_REG ->
                Ok [ (rel_of abs, abs) ]
            | Some stat when stat.Unix.st_kind = Unix.S_DIR ->
                Ok
                  (ast_files ~workspace path
                  |> List.map (fun (rel, full) ->
                         ( (if path = "." then rel
                            else path ^ "/" ^ rel),
                           full )))
            | _ ->
                Error
                  ("sa_vm_run rename_symbol: path does not exist: "
                  ^ path))
        | None ->
            let dir =
              match get_string "dir" input with
              | Some dir when String.trim dir <> "" -> String.trim dir
              | _ -> "."
            in
            (match check_dir_exists ~workspace dir with
             | Error e -> Error e
             | Ok () ->
                 Ok
                   (ast_files ~workspace dir
                   |> List.map (fun (rel, full) ->
                          ( (if dir = "." then rel else dir ^ "/" ^ rel),
                            full ))))
    in
    match targets_result with
    | Error e -> Error e
    | Ok targets ->
        let targets =
          List.filteri (fun i _ -> i < 2000) targets
        in
        (* plan: edits + conflict scan over the target set *)
        let plans = ref [] in
        let conflicts = ref [] in
        List.iter
          (fun (rel, abs) ->
            if
              (Unix.gettimeofday () -. started) *. 1000.
              <= float_of_int timeout_ms
            then
              try
                let source = read_whole abs in
                if contains source symbol || contains source new_name
                then begin
                  let _engine, symbols, edits =
                    rename_edits_in_content rel source symbol
                  in
                  List.iter
                    (fun sym ->
                      if sym.s_name = new_name then
                        conflicts :=
                          Printf.sprintf "%s:%d" rel sym.s_start
                          :: !conflicts)
                    (flatten_symbols symbols);
                  if edits <> [] then
                    plans := (rel, abs, edits) :: !plans
                end
              with Sys_error _ -> ())
          targets;
        let plans = List.rev !plans in
        let conflicts = List.rev !conflicts in
        if conflicts <> [] && plans <> [] then
          Error
            (Printf.sprintf
               "sa_vm_run rename_symbol: conflict: '%s' is already \
                defined at %s; no changes applied"
               new_name (String.concat ", " conflicts))
        else
          let apply () =
            if dry_run || plans = [] then Ok plans
            else
              try
                Ok
                  (with_write_locks
                     (List.map (fun (_, abs, _) -> abs) plans)
                     (fun fds ->
                       List.filter_map
                         (fun (rel, abs, _edits) ->
                           let source =
                             match List.assoc_opt abs fds with
                             | Some fd -> read_all_fd fd
                             | None -> read_whole abs
                           in
                           let _engine, _symbols, edits =
                             rename_edits_in_content rel source symbol
                           in
                           if edits = [] then None
                           else begin
                             write_preserving_perm abs
                               (apply_rename_edits source edits new_name);
                             Some (rel, abs, edits)
                           end)
                         plans))
              with
              | Sys_error message -> Error ("sa_vm_run: " ^ message)
              | Unix.Unix_error (err, _, _) ->
                  Error
                    ("sa_vm_run rename_symbol: "
                    ^ Unix.error_message err)
          in
          (match apply () with
           | Error e -> Error e
           | Ok changed ->
               let total_edits =
                 List.fold_left
                   (fun acc (_, _, edits) -> acc + List.length edits)
                   0 changed
               in
               let mode =
                 if dry_run then
                   "DRY-RUN (preview only, no files modified)"
                 else "APPLIED"
               in
               let lines =
                 Printf.sprintf
                   "[rename_symbol] %s: Renamed '%s' -> '%s' across \
                    %d file(s) with %d edit(s) total."
                   mode symbol new_name (List.length changed)
                   total_edits
                 :: List.concat_map
                      (fun (rel, _abs, edits) ->
                        Printf.sprintf "- %s: %d edit(s)" rel
                          (List.length edits)
                        ::
                        if not detail then []
                        else
                          let shown =
                            List.filteri (fun i _ -> i < 5) edits
                          in
                          List.map
                            (fun edit ->
                              Printf.sprintf "    L%d: %s" edit.r_line
                                edit.r_preview)
                            shown
                          @
                          if List.length edits > 5 then
                            [
                              Printf.sprintf
                                "    ... (%d more edit(s))"
                                (List.length edits - 5);
                            ]
                          else [])
                      changed
               in
               Ok
                 (result_json ~action:"rename_symbol"
                    [
                      ("symbol", Json.String symbol);
                      ("new_name", Json.String new_name);
                      ("dry_run", Json.Bool dry_run);
                      ("changed", Json.Bool (changed <> []));
                      ( "file_count",
                        Json.Number
                          (string_of_int (List.length changed)) );
                      ( "total_edits",
                        Json.Number (string_of_int total_edits) );
                      ( "changed_files",
                        Json.Array
                          (List.map
                             (fun (rel, _abs, edits) ->
                               Json.Object
                                 [
                                   ("path", Json.String rel);
                                   ( "edits",
                                     Json.Number
                                       (string_of_int
                                          (List.length edits)) );
                                   ( "preview",
                                     Json.Array
                                       (List.map
                                          (fun edit ->
                                            Json.String
                                              (Printf.sprintf "L%d: %s"
                                                 edit.r_line
                                                 edit.r_preview))
                                          (List.filteri
                                             (fun i _ -> i < 5)
                                             edits)) );
                                 ])
                             changed) );
                      ("output", Json.String (String.concat "\n" lines));
                      ( "saVmEvents",
                        Json.Array
                          [
                            Json.Object
                              [
                                ( "timestamp",
                                  Json.Number
                                    (string_of_int
                                       (int_of_float
                                          (Unix.gettimeofday ()
                                          *. 1000.))) );
                                ("type", Json.String "symbol_renamed");
                                ("symbol", Json.String symbol);
                                ("newName", Json.String new_name);
                                ( "files",
                                  Json.Number
                                    (string_of_int
                                       (List.length changed)) );
                                ( "edits",
                                  Json.Number
                                    (string_of_int total_edits) );
                                ("dryRun", Json.Bool dry_run);
                              ];
                          ] );
                    ]))

let workspace_outline_action ?(repo_map = false) _cfg ~workspace input =
  let dir = pick_dir input in
  match check_dir_exists ~workspace dir with
  | Error e -> Error e
  | Ok () ->
  let max_files =
    clamp_limit
      (get_int_any [ "max_files"; "limit" ] input)
      ~default:(if repo_map then 200 else 20) ~max:100000
  in
  let files = ast_files ~workspace dir in
  let shown = List.filteri (fun i _ -> i < max_files) files in
  let outlines =
    List.filter_map
      (fun (rel, full) ->
        try
          let source = read_whole full in
          let engine, language, symbols, _ = outline_of_source rel source in
          if symbols = [] then None
          else
            Some
              (Json.Object
                 [
                   ("filePath", Json.String rel);
                   ( "language",
                     match language with
                     | Some lang -> Json.String lang
                     | None -> Json.Null );
                   ("engine", Json.String engine);
                   ( "totalLines",
                     Json.Number
                       (string_of_int (List.length (split_lines source))) );
                   ("symbols", Json.Array (List.map symbol_json symbols));
                 ])
        with Sys_error _ -> None)
      shown
  in
  Ok
    (result_json
       ~action:(if repo_map then "repo_map" else "workspace_outline")
       [
         ("files", Json.Array outlines);
         ("entries", Json.Array outlines);
         ("count", Json.Number (string_of_int (List.length outlines)));
         ("total_files", Json.Number (string_of_int (List.length files)));
         ( "truncated",
           Json.Bool (List.length files > List.length shown) );
         ( "output",
           Json.String
             (with_marker
                (String.concat "\n"
                   (List.map
                      (fun outline ->
                        let path =
                          Option.value (get_string "filePath" outline)
                            ~default:""
                        in
                        let names =
                          match get "symbols" outline with
                          | Some (Json.Array syms) ->
                              List.filter_map
                                (fun sym -> get_string "name" sym)
                                syms
                          | _ -> []
                        in
                        path ^ ": " ^ String.concat ", " names)
                      outlines))
                (List.length files > List.length shown)
                (List.length shown) (List.length files)) );
       ])

(* basic implementations: rust impl blocks, TS/JS class
   implements/extends, OCaml module type ascription targets *)
let find_implementations_action _cfg ~workspace input =
  match pick_symbol input with
  | None -> Error "sa_vm_run find_implementations: missing symbol"
  | Some symbol -> (
      let dir = pick_dir input in
      match check_dir_exists ~workspace dir with
      | Error e -> Error e
      | Ok () ->
      let limit =
        clamp_limit
          (get_int_any [ "max_results"; "limit" ] input)
          ~default:50 ~max:100000
      in
      let hits = ref [] in
      let total_hits = ref 0 in
      List.iter
        (fun (rel, full) ->
          try
            let source = read_whole full in
            let engine, _, _, ast = outline_of_source rel source in
            match ast with
            | None -> ()
            | Some root ->
                let word_present text word =
                  let is_word_char c =
                    (c >= 'a' && c <= 'z')
                    || (c >= 'A' && c <= 'Z')
                    || (c >= '0' && c <= '9')
                    || c = '_'
                  in
                  let rec go i =
                    if i + String.length word > String.length text then
                      false
                    else if
                      String.sub text i (String.length word) = word
                      && (i = 0 || not (is_word_char text.[i - 1]))
                      && (i + String.length word = String.length text
                          || not
                               (is_word_char
                                  text.[i + String.length word]))
                    then true
                    else go (i + 1)
                  in
                  word <> "" && go 0
                in
                let rec visit (node : Savm_treesitter.node) =
                  let full_text = Savm_treesitter.text_of source node in
                  let header_text =
                    String.sub full_text 0
                      (min 500 (String.length full_text))
                  in
                  let header = truncate_signature full_text in
                  let is_impl =
                    (node.kind = "impl_item"
                     || node.kind = "class_declaration"
                     || node.kind = "abstract_class_declaration"
                     || node.kind = "record_declaration"
                     || node.kind = "struct_specifier")
                    && word_present header_text symbol
                    && (contains header_text "impl"
                        || contains header_text "implements"
                        || contains header_text "extends"
                        || contains header_text (": " ^ symbol)
                        || contains header_text ("<" ^ symbol))
                  in
                  if is_impl then begin
                    incr total_hits;
                    if List.length !hits < limit then
                    hits :=
                      Json.Object
                        [
                          ("file", Json.String rel);
                          ( "line",
                            Json.Number (string_of_int node.start_line) );
                          ("kind", Json.String node.kind);
                          ("engine", Json.String engine);
                          ("signature", Json.String header);
                        ]
                      :: !hits
                  end;
                  List.iter visit node.children
                in
                visit root
          with Sys_error _ -> ())
        (ast_files ~workspace dir);
      let hits = List.rev !hits in
      Ok
        (result_json ~action:"find_implementations"
           [
             ("symbol", Json.String symbol);
             ("implementations", Json.Array hits);
             ("count", Json.Number (string_of_int !total_hits));
             ("truncated", Json.Bool (!total_hits > List.length hits));
             ( "output",
               Json.String
                 (with_marker
                    (String.concat "\n"
                       (List.map
                          (fun hit ->
                            Printf.sprintf "%s:%s %s"
                              (Option.value (get_string "file" hit)
                                 ~default:"")
                              (match get "line" hit with
                               | Some (Json.Number n) -> n
                               | _ -> "?")
                              (Option.value (get_string "signature" hit)
                                 ~default:""))
                          hits))
                    (!total_hits > List.length hits)
                    (List.length hits) !total_hits) );
           ]))


(* analyze_scope (no reference text for this action exists
   in the repo -- only its name in the README gap list -- so
   its semantics follow the action name and the existing
   savm conventions, not a verified reference port): scope
   structure of one file, built from the same outline
   symbols as file_outline (tree-sitter, or the labeled
   lexer fallback). The file itself is the root scope; a
   declaration is a nested scope when its kind is
   scope-forming (function/method/class/interface/struct/
   enum/trait/impl/module) or it has outline children.
   Declarations listed per scope are the outline symbols
   declared directly in it, so locals inside a function
   body (excluded from the outline) are not listed -- the
   result note says so, and the lexer fallback only knows
   declaration lines, so its scopes have no real extent or
   nesting. Optional symbol (symbol > name) reports where
   it is defined in the file (ok with defined=false when
   it is not, like find_definition) plus its identifier
   references in the file; optional line (line >
   line_number > lineNumber, 1-based) reports the
   enclosing scope chain for that line. *)
type scope = {
  sc_name : string;
  sc_kind : string;
  sc_start : int;
  sc_end : int;
  sc_depth : int;
  sc_parent : string option;
  sc_signature : string;
  sc_decls : symbol list;
  sc_children : scope list;
}

let scope_forming_kinds =
  [
    "function"; "method"; "class"; "interface"; "struct"; "enum";
    "trait"; "impl"; "module";
  ]

let is_scope_symbol sym =
  List.mem sym.s_kind scope_forming_kinds || sym.s_children <> []

let rec scope_of_symbol depth parent sym =
  {
    sc_name = sym.s_name;
    sc_kind = sym.s_kind;
    sc_start = sym.s_start;
    sc_end = sym.s_end;
    sc_depth = depth;
    sc_parent = parent;
    sc_signature = sym.s_signature;
    sc_decls = sym.s_children;
    sc_children =
      List.filter_map
        (fun child ->
          if is_scope_symbol child then
            Some (scope_of_symbol (depth + 1) (Some sym.s_name) child)
          else None)
        sym.s_children;
  }

let rec flatten_scopes scope =
  scope :: List.concat_map flatten_scopes scope.sc_children

let decl_json sym =
  Json.Object
    [
      ("name", Json.String sym.s_name);
      ("kind", Json.String sym.s_kind);
      ("startLine", Json.Number (string_of_int sym.s_start));
      ("endLine", Json.Number (string_of_int sym.s_end));
      ("signature", Json.String sym.s_signature);
    ]

let scope_summary_json scope =
  Json.Object
    [
      ("name", Json.String scope.sc_name);
      ("kind", Json.String scope.sc_kind);
      ("startLine", Json.Number (string_of_int scope.sc_start));
      ("endLine", Json.Number (string_of_int scope.sc_end));
      ("depth", Json.Number (string_of_int scope.sc_depth));
    ]

let scope_json scope =
  Json.Object
    [
      ("name", Json.String scope.sc_name);
      ("kind", Json.String scope.sc_kind);
      ("startLine", Json.Number (string_of_int scope.sc_start));
      ("endLine", Json.Number (string_of_int scope.sc_end));
      ("depth", Json.Number (string_of_int scope.sc_depth));
      ( "parent",
        match scope.sc_parent with
        | Some parent -> Json.String parent
        | None -> Json.Null );
      ("signature", Json.String scope.sc_signature);
      ( "declarations",
        Json.Array (List.map decl_json scope.sc_decls) );
    ]

(* innermost-last chain of scopes containing [line]; when
   sibling scopes overlap, the smallest containing range
   wins (ties keep document order) *)
let chain_for_line root line =
  let rec descend scope =
    let containing =
      List.filter
        (fun child -> child.sc_start <= line && line <= child.sc_end)
        scope.sc_children
    in
    match containing with
    | [] -> [ scope ]
    | first :: rest ->
        let best =
          List.fold_left
            (fun best child ->
              if child.sc_end - child.sc_start
                 < best.sc_end - best.sc_start
              then child
              else best)
            first rest
        in
        scope :: descend best
  in
  descend root

let analyze_scope_action _cfg ~workspace input =
  match pick_path input with
  | None -> Error "sa_vm_run analyze_scope: missing path"
  | Some path -> (
      let symbol =
        List.find_map
          (fun key ->
            match get_string key input with
            | Some symbol when String.trim symbol <> "" ->
                Some (String.trim symbol)
            | _ -> None)
          [ "symbol"; "name" ]
      in
      let line =
        get_int_any [ "line"; "line_number"; "lineNumber" ] input
      in
      let abs = absolutize ~workspace path in
      match
        try Some (Unix.stat abs) with Unix.Unix_error _ -> None
      with
      | None ->
          Error
            ("sa_vm_run analyze_scope: file does not exist: " ^ path)
      | Some stat when stat.Unix.st_kind = Unix.S_DIR ->
          Error ("sa_vm_run analyze_scope: " ^ path ^ " is a directory")
      | Some _ -> (
          try
            let source = read_whole abs in
            let engine, language, symbols, ast =
              outline_of_source path source
            in
            let parse_errors =
              match ast with
              | None -> 0
              | Some root ->
                  let rec count (node : Savm_treesitter.node) =
                    (if node.kind = "ERROR" || node.kind = "MISSING"
                     then 1
                     else 0)
                    + List.fold_left
                        (fun acc child -> acc + count child)
                        0 node.children
                  in
                  count root
            in
            let total_lines = List.length (split_lines source) in
            match line with
            | Some line when line < 1 ->
                Error
                  "sa_vm_run analyze_scope: line is 1-based (got \
                   a line below 1)"
            | Some line when line > total_lines ->
                Error
                  (Printf.sprintf
                     "sa_vm_run analyze_scope: line %d out of \
                      range (%s has %d lines)"
                     line path total_lines)
            | _ ->
                let root =
                  {
                    sc_name = Filename.basename path;
                    sc_kind = "file";
                    sc_start = 1;
                    sc_end = max 1 total_lines;
                    sc_depth = 0;
                    sc_parent = None;
                    sc_signature = path;
                    sc_decls = symbols;
                    sc_children =
                      List.filter_map
                        (fun sym ->
                          if is_scope_symbol sym then
                            Some
                              (scope_of_symbol 1
                                 (Some (Filename.basename path))
                                 sym)
                          else None)
                        symbols;
                  }
                in
                let all_scopes = flatten_scopes root in
                let max_scopes =
                  clamp_limit
                    (get_int_any [ "max_scopes"; "max_symbols" ] input)
                    ~default:500 ~max:100000
                in
                let shown_scopes =
                  List.filteri (fun i _ -> i < max_scopes) all_scopes
                in
                let scopes_truncated =
                  List.length all_scopes > List.length shown_scopes
                in
                (* definitions of the symbol in this file, each
                   with the scope chain enclosing it *)
                let definitions =
                  match symbol with
                  | None -> []
                  | Some symbol ->
                      let rec search ancestors syms =
                        List.concat_map
                          (fun sym ->
                            let here =
                              if sym.s_name = symbol then
                                [ (sym, ancestors) ]
                              else []
                            in
                            here
                            @ search (ancestors @ [ sym ])
                                sym.s_children)
                          syms
                      in
                      search [] symbols
                in
                let chain_of_ancestors ancestors =
                  root
                  :: List.map
                       (fun sym ->
                         scope_of_symbol 0 None sym)
                       ancestors
                  |> List.mapi (fun depth scope ->
                         { scope with sc_depth = depth })
                in
                let limit =
                  clamp_limit
                    (get_int_any [ "max_results"; "limit" ] input)
                    ~default:50 ~max:100000
                in
                let shown_definitions =
                  List.filteri
                    (fun i _ -> i < limit)
                    definitions
                in
                let definitions_truncated =
                  List.length definitions
                  > List.length shown_definitions
                in
                (* identifier references in the file: the same
                   scan rename_symbol uses (tree-sitter
                   identifier nodes, lexer fallback skips
                   strings/comments) *)
                let references =
                  match symbol with
                  | None -> []
                  | Some symbol ->
                      let _, _, edits =
                        rename_edits_in_content path source symbol
                      in
                      let line_offsets =
                        let offsets = ref [ 0 ] in
                        String.iteri
                          (fun i c ->
                            if c = '\n' then
                              offsets := (i + 1) :: !offsets)
                          source;
                        Array.of_list (List.rev !offsets)
                      in
                      List.map
                        (fun edit ->
                          let is_definition =
                            List.exists
                              (fun (sym, _) ->
                                (sym.s_name_start_byte
                                 <> sym.s_name_end_byte
                                 && edit.r_start
                                    >= sym.s_name_start_byte
                                 && edit.r_end <= sym.s_name_end_byte)
                                || (engine = "lexer-fallback"
                                    && edit.r_line = sym.s_start))
                              definitions
                          in
                          let column =
                            if
                              edit.r_line >= 1
                              && edit.r_line
                                 <= Array.length line_offsets
                            then
                              edit.r_start
                              - line_offsets.(edit.r_line - 1)
                              + 1
                            else 1
                          in
                          Json.Object
                            [
                              ( "line",
                                Json.Number
                                  (string_of_int edit.r_line) );
                              ( "column",
                                Json.Number (string_of_int column) );
                              ( "kind",
                                Json.String
                                  (if is_definition then "definition"
                                   else "use") );
                              ("preview", Json.String edit.r_preview);
                            ])
                        edits
                in
                let shown_references =
                  List.filteri (fun i _ -> i < limit) references
                in
                let references_truncated =
                  List.length references
                  > List.length shown_references
                in
                let chain =
                  match line with
                  | Some line -> chain_for_line root line
                  | None -> (
                      match definitions with
                      | (_, ancestors) :: _ ->
                          chain_of_ancestors ancestors
                      | [] -> [])
                in
                let visible =
                  let effective =
                    if chain = [] then [ root ] else chain
                  in
                  List.concat_map
                    (fun scope ->
                      List.map
                        (fun sym ->
                          Json.Object
                            [
                              ("name", Json.String sym.s_name);
                              ("kind", Json.String sym.s_kind);
                              ( "startLine",
                                Json.Number
                                  (string_of_int sym.s_start) );
                              ("scope", Json.String scope.sc_name);
                            ])
                        scope.sc_decls)
                    effective
                in
                let truncated =
                  scopes_truncated || definitions_truncated
                  || references_truncated
                in
                let notes =
                  (if engine = "lexer-fallback" then
                     [
                       "lexer-fallback: declaration lines only; \
                        scope extents and nesting are not known";
                     ]
                   else
                     [
                       "declarations are outline symbols; locals \
                        inside a function body are not listed";
                     ])
                  @ (match symbol with
                     | Some symbol when definitions = [] ->
                         [
                           Printf.sprintf
                             "symbol '%s' is not defined in this \
                              file"
                             symbol;
                         ]
                     | _ -> [])
                  @
                  if parse_errors > 0 then
                    [
                      Printf.sprintf
                        "%d parse error node(s); scopes may be \
                         partial"
                        parse_errors;
                    ]
                  else []
                in
                let output_lines =
                  ref
                    [
                      Printf.sprintf
                        "[analyze_scope] %s (%d lines, %d \
                         scope(s), %s)"
                        path total_lines
                        (List.length all_scopes) engine;
                    ]
                in
                let push text =
                  output_lines := text :: !output_lines
                in
                List.iter
                  (fun scope ->
                    let indent =
                      String.make (scope.sc_depth * 2) ' '
                    in
                    push
                      (Printf.sprintf "%s%s %s [L%d-%d]%s" indent
                         scope.sc_kind scope.sc_name scope.sc_start
                         scope.sc_end
                         (match scope.sc_decls with
                          | [] -> ""
                          | decls ->
                              " declares: "
                              ^ String.concat ", "
                                  (List.map
                                     (fun sym ->
                                       sym.s_kind ^ " " ^ sym.s_name)
                                     decls))))
                  shown_scopes;
                (match line with
                 | Some line ->
                     push
                       (Printf.sprintf
                          "line %d enclosing: %s" line
                          (String.concat " > "
                             (List.map
                                (fun scope ->
                                  scope.sc_kind ^ " " ^ scope.sc_name)
                                chain)))
                 | None -> ());
                (match symbol with
                 | Some symbol ->
                     push
                       (match definitions with
                        | [] ->
                            Printf.sprintf
                              "symbol %s: not defined in this \
                               file, %d reference(s)"
                              symbol (List.length references)
                        | (sym, ancestors) :: _ ->
                            Printf.sprintf
                              "symbol %s: %s defined at L%d \
                               enclosing: %s, %d reference(s)"
                              symbol sym.s_kind sym.s_start
                              (String.concat " > "
                                 (List.map
                                    (fun scope ->
                                      scope.sc_kind ^ " "
                                      ^ scope.sc_name)
                                    (chain_of_ancestors ancestors)))
                              (List.length references))
                 | None -> ());
                List.iter (fun note -> push ("  [" ^ note ^ "]")) notes;
                let output =
                  String.concat "\n" (List.rev !output_lines)
                in
                let output =
                  output
                  ^ (if scopes_truncated then
                       truncation_marker
                         (List.length shown_scopes)
                         (List.length all_scopes)
                     else "")
                  ^ (if references_truncated then
                       truncation_marker
                         (List.length shown_references)
                         (List.length references)
                     else "")
                in
                Ok
                  (result_json ~action:"analyze_scope"
                     ([
                        ("filePath", Json.String path);
                        ( "language",
                          match language with
                          | Some lang -> Json.String lang
                          | None -> Json.Null );
                        ("engine", Json.String engine);
                        ( "totalLines",
                          Json.Number (string_of_int total_lines) );
                        ( "parseErrors",
                          Json.Number (string_of_int parse_errors) );
                        ( "count",
                          Json.Number
                            (string_of_int
                               (List.length all_scopes)) );
                        ("truncated", Json.Bool truncated);
                        ( "scopes",
                          Json.Array
                            (List.map scope_json shown_scopes) );
                        ( "enclosingChain",
                          Json.Array
                            (List.map scope_summary_json chain) );
                        ( "innermostScope",
                          match List.rev chain with
                          | innermost :: _ ->
                              scope_summary_json innermost
                          | [] -> Json.Null );
                        ( "visibleDeclarations",
                          Json.Array visible );
                        ( "note",
                          Json.String (String.concat "; " notes) );
                        ("output", Json.String output);
                      ]
                     @ (match line with
                        | Some line ->
                            [
                              ( "line",
                                Json.Number (string_of_int line) );
                            ]
                        | None -> [])
                     @
                     match symbol with
                     | None -> []
                     | Some symbol ->
                         [
                           ("symbol", Json.String symbol);
                           ( "defined",
                             Json.Bool (definitions <> []) );
                           ( "definitionCount",
                             Json.Number
                               (string_of_int
                                  (List.length definitions)) );
                           ( "definitions",
                             Json.Array
                               (List.map
                                  (fun (sym, ancestors) ->
                                    Json.Object
                                      [
                                        ( "name",
                                          Json.String sym.s_name );
                                        ( "kind",
                                          Json.String sym.s_kind );
                                        ( "line",
                                          Json.Number
                                            (string_of_int
                                               sym.s_start) );
                                        ( "startLine",
                                          Json.Number
                                            (string_of_int
                                               sym.s_start) );
                                        ( "endLine",
                                          Json.Number
                                            (string_of_int sym.s_end)
                                        );
                                        ( "column",
                                          Json.Number
                                            (string_of_int sym.s_col)
                                        );
                                        ( "signature",
                                          Json.String
                                            sym.s_signature );
                                        ( "enclosingChain",
                                          Json.Array
                                            (List.map
                                               scope_summary_json
                                               (chain_of_ancestors
                                                  ancestors)) );
                                      ])
                                  shown_definitions) );
                           ( "referenceCount",
                             Json.Number
                               (string_of_int
                                  (List.length references)) );
                           ( "references",
                             Json.Array shown_references );
                         ]))
          with Sys_error message -> Error ("sa_vm_run: " ^ message)))

(* reference SaVmActionType aliases for implemented actions *)
let canonical_action = function
  | "read" | "vm_read" -> "read_file"
  | "tail" | "tail_file" -> "read_file_tail"
  | "read_files" -> "read_many"
  | "find" | "list_files" -> "find_files"
  | "write" -> "write_file"
  | "edit" -> "edit_file"
  | "insert_import" -> "add_import"
  | "symbol_rename" -> "rename_symbol"
  | "clean_unused_imports" | "sort_imports" -> "organize_imports"
  | "patch" -> "apply_patch"
  | "delete" | "remove_file" -> "delete_file"
  | "move" | "rename" | "rename_file" -> "move_file"
  | "copy" -> "copy_file"
  | "stat" -> "file_info"
  | "test_path" | "file_exists" -> "exists"
  | "line_count" -> "count_lines"
  | "grep" | "grep_async" | "grep_search_async" | "async_grep" ->
      "grep_search"
  | "fetch" -> "http_fetch"
  | "outline" -> "file_outline"
  | "def" | "goto_definition" -> "find_definition"
  | "find_all_references" -> "find_references"
  | "find_impl" | "implementations" -> "find_implementations"
  | "outline_many" | "project_outline" -> "workspace_outline"
  | "exec_host" | "host" -> "run_host"
  | other -> other


(* ---------- input type validation (round 18) ----------
   Wrong-typed known fields must fail explicitly instead of
   being silently ignored (pattern=42 used to fall back to
   "*", start_line="2" used to read from line 1, action=123
   used to sniff a read). Numeric strings and "true"/"false"
   strings coerce via get_int/get_bool. Null means absent.
   Unknown extra fields stay ignored (additionalProperties). *)
let validate_input input =
  match input with
  | Json.Object _ -> (
      let string_fields =
        [
          "action"; "path"; "file"; "target"; "filePath"; "file_path";
          "targetFile"; "target_file"; "filename"; "fileName";
          "AbsolutePath"; "absolute_path"; "uri"; "dir"; "query";
          "text"; "pattern"; "glob"; "include"; "symbol"; "name";
          "old_name"; "new_name"; "content"; "contents"; "body"; "data"; "patch";
          "diff"; "old_text"; "oldText"; "old_string"; "oldString";
          "old"; "new_text"; "newText"; "new_string"; "newString";
          "new"; "from"; "source"; "to"; "dest"; "destination"; "new_path";
          "newPath";
          "exe"; "cwd"; "stdin"; "filter"; "url"; "method"; "repo";
          "revision"; "range"; "statement"; "import_statement";
          "importStatement"; "module";
        ]
      in
      let int_fields =
        [
          "start_line"; "startLine"; "end_line"; "endLine"; "start"; "end";
          "offset";
          "lines"; "tail_lines"; "head_lines"; "count"; "limit";
          "max_lines"; "max_bytes"; "maxBytes"; "max_entries";
          "maxEntries"; "max_results"; "max_matches"; "max_files";
          "max_symbols"; "max_scopes"; "max_depth"; "max_count";
          "maxCount"; "line"; "line_number"; "lineNumber";
          "timeout_ms"; "timeout"; "diff_context"; "yield_time_ms";
          "yield_ms"; "yieldTimeMs"; "concurrency";
          "parallel_concurrency"; "parallelConcurrency";
        ]
      in
      let bool_fields =
        [
          "replace_all"; "replaceAll"; "staged"; "stat_only";
          "force"; "check_references"; "is_regex"; "regex";
          "case_sensitive"; "is_type"; "isType"; "dry_run"; "dryRun";
          "sort"; "remove_unused"; "removeUnused";
          "merge_duplicates"; "mergeDuplicates"; "detail"; "append";
          "overwrite"; "copy";
        ]
      in
      let array_or_string_fields =
        [ "paths"; "files"; "candidate_files"; "filenames"; "file_list";
          "fileList";
          "argv"; "args"; "command" ]
      in
      let check fields ok expected =
        List.find_map
          (fun name ->
            match get name input with
            | None | Some Json.Null -> None
            | Some value when ok value -> None
            | Some value ->
                Some
                  (Printf.sprintf
                     "sa_vm_run: field '%s' must be %s (got %s)" name
                     expected (json_type_name value)))
          fields
      in
      let is_number_or_numeric_string = function
        | Json.Number _ -> true
        | Json.String s ->
            let s = String.trim s in
            int_of_string_opt s <> None
            || float_of_string_opt s <> None
        | _ -> false
      in
      let is_bool_or_bool_string = function
        | Json.Bool _ -> true
        | Json.String s ->
            List.mem
              (String.lowercase_ascii (String.trim s))
              [ "true"; "false" ]
        | _ -> false
      in
      match
        check string_fields
          (function Json.String _ -> true | _ -> false)
          "a string"
      with
      | Some e -> Error e
      | None -> (
          match
            check int_fields is_number_or_numeric_string "an integer"
          with
          | Some e -> Error e
          | None -> (
              match
                check bool_fields is_bool_or_bool_string "a boolean"
              with
              | Some e -> Error e
              | None -> (
                  match
                    check array_or_string_fields
                      (function
                        | Json.Array _ | Json.String _ -> true
                        | _ -> false)
                      "an array or string"
                  with
                  | Some e -> Error e
                  | None -> (
                      match
                        check [ "env" ]
                          (function Json.Object _ -> true | _ -> false)
                          "an object"
                      with
                      | Some e -> Error e
                      | None -> (
                          match
                            check [ "headers" ]
                              (function
                                | Json.Object _ | Json.Array _ -> true
                                | _ -> false)
                              "an object or array"
                          with
                          | Some e -> Error e
                          | None -> Ok ()))))))
  | _ -> Error "sa_vm_run: input must be an object"

let rec execute_at depth cfg ~workspace input =
  match validate_input input with
  | Error e -> Error e
  | Ok () -> (
  (* parallel batch: array, or JSON string of an array;
     null parallel means absent, like other null fields *)
  let parallel =
    match get "parallel" input with
    | None | Some Json.Null -> None
    | Some (Json.Array items) -> Some (Ok items)
    | Some (Json.Object _ as item) -> Some (Ok [ item ])
    | Some (Json.String text) -> (
        match Json.parse text with
        | Ok (Json.Array items) -> Some (Ok items)
        | Ok (Json.Object _ as item) -> Some (Ok [ item ])
        | _ ->
            Some
              (Error
                 "sa_vm_run: parallel must be a JSON array of tasks"))
    | Some _ ->
        Some (Error "sa_vm_run: parallel must be an array of tasks")
  in
  match parallel with
  | Some (Error e) -> Error e
  | Some (Ok items) ->
      let named_action =
        match get_string "action" input with
        | Some action when String.trim action <> "" ->
            normalize_action action
        | _ -> ""
      in
      let mode =
        match get_string "mode" input with
        | Some m -> String.lowercase_ascii (String.trim m)
        | None -> (
            match get_string "parallelMode" cfg.raw with
            | Some m -> String.lowercase_ascii (String.trim m)
            | None -> "parallel")
      in
      if named_action <> "" && named_action <> "parallel" then
        Error
          (Printf.sprintf
             "sa_vm_run: both action '%s' and parallel given; \
              send one or the other"
             named_action)
      else if depth > 0 then
        Error "sa_vm_run: nested parallel is not supported"
      else if items = [] then
        Error "sa_vm_run: parallel requires 1-32 tasks"
      else if List.length items > 32 then
        Error "sa_vm_run: parallel batch exceeds 32 tasks"
      else if mode <> "parallel" && mode <> "serial" then
        Error
          (Printf.sprintf
             "sa_vm_run: parallel mode must be 'parallel' or 'serial', got '%s'"
             mode)
      else
        (* True concurrency (user 2026-12-26): a bounded
           thread pool runs the batch, results keep input
           order, partial-failure semantics unchanged.
           Cap: input concurrency > env
           OPENCODE_SAVM_PARALLEL_CONCURRENCY > config
           parallelConcurrency > default 8, clamped 1-32
           (concurrency:1 or mode:"serial" restores serial
           execution; default is concurrent, mode:"parallel"
           is the explicit concurrent form).
           Same-path write protection: the cross-process
           write lock is POSIX lockf, which does NOT
           exclude threads of one process, so mutating
           tasks take an in-process per-path mutex here;
           mutating tasks whose target paths cannot be
           extracted (apply_patch, rename_symbol, ...)
           take one global write mutex instead. Locks are
           acquired in sorted order, so no deadlock. *)
        let concurrency =
          let clamp n = max 1 (min 32 n) in
          if mode = "serial" then 1
          else
          match
            get_int_any
              [ "concurrency"; "parallel_concurrency";
                "parallelConcurrency" ]
              input
          with
          | Some n -> clamp n
          | None -> (
              match
                Sys.getenv_opt "OPENCODE_SAVM_PARALLEL_CONCURRENCY"
              with
              | Some text -> (
                  match int_of_string_opt (String.trim text) with
                  | Some n -> clamp n
                  | None -> 8)
              | None -> (
                  match get_int "parallelConcurrency" cfg.raw with
                  | Some n -> clamp n
                  | None -> 8))
        in
        let mutating = function
          | "write_file" | "edit_file" | "apply_patch" | "copy_file"
          | "move_file" | "move_file_with_imports" | "delete_file"
          | "safe_delete" | "ensure_dir" | "mkdir" | "add_import"
          | "organize_imports" | "rename_symbol" | "extract_to_file" ->
              true
          | _ -> false
        in
        let write_lock_keys item =
          let action = canonical_action (sniff_action item) in
          if not (mutating action) then []
          else
            let paths =
              [
                "path"; "file"; "target"; "filePath"; "file_path";
                "targetFile"; "target_file"; "filename"; "fileName";
                "from"; "source"; "to"; "dest"; "destination";
                "new_path"; "newPath"; "dir";
              ]
              |> List.filter_map (fun key -> get_string key item)
              |> List.filter (fun p -> String.trim p <> "")
              |> List.map (fun p ->
                     normalize (absolutize ~workspace p))
              |> List.sort_uniq String.compare
            in
            (* apply_patch/rename_symbol targets live inside
               patch text / workspace-wide references: be
               conservative and serialize against all writes *)
            if paths = [] || action = "apply_patch"
               || action = "rename_symbol"
            then [ "*" ]
            else paths
        in
        (* RW-style write gate: per-path writers run
           concurrently on disjoint paths, serialize on a
           shared path; a "*" writer (unknown targets)
           excludes every other writer. *)
        let gate_mu = Mutex.create () in
        let gate_cond = Condition.create () in
        let active_paths : (string, int) Hashtbl.t =
          Hashtbl.create 16
        in
        let global_active = ref false in
        let acquire_write keys =
          if keys <> [] then begin
            Mutex.lock gate_mu;
            let rec wait () =
              let blocked =
                if keys = [ "*" ] then
                  !global_active
                  || Hashtbl.fold (fun _ c acc -> acc || c > 0)
                       active_paths false
                else
                  !global_active
                  || List.exists
                       (fun k ->
                         Option.value (Hashtbl.find_opt active_paths k)
                           ~default:0
                         > 0)
                       keys
              in
              if blocked then begin
                Condition.wait gate_cond gate_mu;
                wait ()
              end
            in
            wait ();
            if keys = [ "*" ] then global_active := true
            else
              List.iter
                (fun k ->
                  Hashtbl.replace active_paths k
                    (Option.value (Hashtbl.find_opt active_paths k)
                       ~default:0
                    + 1))
                keys;
            Mutex.unlock gate_mu
          end
        in
        let release_write keys =
          if keys <> [] then begin
            Mutex.lock gate_mu;
            if keys = [ "*" ] then global_active := false
            else
              List.iter
                (fun k ->
                  Hashtbl.replace active_paths k
                    (max 0
                       (Option.value (Hashtbl.find_opt active_paths k)
                          ~default:0
                       - 1)))
                keys;
            Condition.broadcast gate_cond;
            Mutex.unlock gate_mu
          end
        in
        let run_item item =
          match item with
          | Json.Object _ ->
              let keys = write_lock_keys item in
              acquire_write keys;
              Fun.protect
                ~finally:(fun () -> release_write keys)
                (fun () ->
                  match execute_at (depth + 1) cfg ~workspace item with
                  | Ok json -> json
                  | Error message ->
                      error_result_json
                        ~action:(canonical_action (sniff_action item))
                        message)
          | _ ->
              error_result_json ~action:""
                "sa_vm_run: parallel task must be an object"
        in
        let results =
          let n = List.length items in
          let slots = Array.make n None in
          let items_arr = Array.of_list items in
          let next = ref 0 in
          let next_mu = Mutex.create () in
          let worker () =
            let rec loop () =
              Mutex.lock next_mu;
              let i = !next in
              if i < n then incr next;
              Mutex.unlock next_mu;
              if i < n then begin
                slots.(i) <-
                  Some
                    (try run_item items_arr.(i)
                     with exn ->
                       error_result_json
                         ~action:
                           (canonical_action
                              (sniff_action items_arr.(i)))
                         ("sa_vm_run: parallel task raised: "
                          ^ Printexc.to_string exn));
                loop ()
              end
            in
            loop ()
          in
          let threads =
            List.init (min concurrency n) (fun _ ->
                Thread.create worker ())
          in
          List.iter Thread.join threads;
          Array.to_list slots
          |> List.map (function
               | Some json -> json
               | None ->
                   error_result_json ~action:"parallel"
                     "sa_vm_run: parallel task did not run")
        in
        let failed =
          List.length
            (List.filter
               (fun json -> get_bool "ok" json = Some false)
               results)
        in
        let segments =
          List.mapi
            (fun i json ->
              Printf.sprintf "[parallel:%d] %s" i
                (match get_string "error" json with
                 | Some message -> "ERROR: " ^ message
                 | None ->
                     Option.value (get_string "output" json)
                       ~default:""))
            results
        in
        let any_truncated =
          List.exists
            (fun json -> get_bool "truncated" json = Some true)
            results
        in
        let base =
          result_json ~action:"parallel"
            [
              ("results", Json.Array results);
              ("count", Json.Number (string_of_int (List.length items)));
              ("mode",
               Json.String
                 (if concurrency <= 1 then "serial" else "parallel"));
              ("concurrency",
               Json.Number (string_of_int concurrency));
              ("failed", Json.Number (string_of_int failed));
              ("truncated", Json.Bool any_truncated);
              ("output", Json.String (String.concat "\n" segments));
            ]
        in
        Ok
          (if failed = 0 then base
           else
             let first_error =
               List.find_map (fun json -> get_string "error" json) results
               |> Option.value ~default:"failed"
             in
             mark_failed
               ~stderr:
                 (Printf.sprintf "%d of %d parallel tasks failed: %s"
                    failed (List.length items) first_error)
               base "sa_error" 1)
  | _ -> (
      let action = canonical_action (sniff_action input) in
      match action with
      | "" ->
          Error
            ("sa_vm_run: missing action (batch 1 actions: "
            ^ String.concat ", " batch1_actions
            ^ "; SLA source execution is not implemented yet)")
      | "read_file" | "read_lines" | "read_file_tail" ->
          read_action cfg ~workspace input action
      | "read_many" | "read_files" ->
          let parse_paths value =
            let of_items items =
              let rec go acc = function
                | [] -> Ok (List.rev acc)
                | Json.String path :: rest -> go (path :: acc) rest
                | other :: _ ->
                    Error
                      (Printf.sprintf
                         "sa_vm_run read_many: paths items must be \
                          strings (got %s)"
                         (json_type_name other))
              in
              go [] items
            in
            match value with
            | Some (Json.Array items) -> of_items items
            | Some (Json.String text) -> (
                let text = String.trim text in
                match Json.parse text with
                | Ok (Json.Array items) -> of_items items
                | _ ->
                    Ok
                      (String.split_on_char ',' text
                      |> List.map String.trim
                      |> List.filter (fun path -> path <> "")))
            | _ -> Ok []
          in
          let paths_result =
            let rec go = function
              | [] -> Ok (Option.to_list (pick_path input))
              | name :: rest -> (
                  match parse_paths (get name input) with
                  | Error e -> Error e
                  | Ok [] -> go rest
                  | Ok paths -> Ok paths)
            in
            go [ "paths"; "files"; "filenames"; "file_list"; "fileList" ]
          in
          (match paths_result with
           | Error e -> Error e
           | Ok [] -> Error "sa_vm_run read_many: missing paths"
           | Ok all_paths ->
            let paths = List.filteri (fun i _ -> i < 10) all_paths in
            let truncated = List.length all_paths > List.length paths in
            let results =
              List.map
                (fun path ->
                  let single =
                    Json.Object
                      (("path", Json.String path)
                      :: List.remove_assoc "paths" (fields_of input))
                  in
                  match read_action cfg ~workspace single "read_file" with
                  | Ok json -> json
                  | Error message -> (
                      match
                        error_result_json ~action:"read_file" message
                      with
                      | Json.Object fields ->
                          Json.Object
                            (fields @ [ ("path", Json.String path) ])
                      | other -> other))
                paths
            in
            let failed =
              List.length
                (List.filter
                   (fun json -> get_bool "ok" json = Some false)
                   results)
            in
            let output =
              String.concat "\n"
                (List.map
                   (fun json ->
                     let path =
                       Option.value (get_string "path" json)
                         ~default:"?"
                     in
                     "=== " ^ path ^ " ===\n"
                     ^
                     match get_string "error" json with
                     | Some message -> "ERROR: " ^ message
                     | None ->
                         Option.value (get_string "output" json)
                           ~default:"")
                   results)
            in
            let base =
              result_json ~action:"read_many"
                [
                  ("results", Json.Array results);
                  ("count", Json.Number (string_of_int (List.length all_paths)));
                  ("failed", Json.Number (string_of_int failed));
                  ("truncated", Json.Bool truncated);
                  ( "output",
                    Json.String
                      (with_marker output truncated
                         (List.length paths)
                         (List.length all_paths)) );
                ]
            in
            (* partial failure is failure, like parallel:
               never report ok=true with failed>0 *)
            Ok
              (if failed = 0 then base
               else
                 let first_error =
                   List.find_map
                     (fun json -> get_string "error" json)
                     results
                   |> Option.value ~default:"failed"
                 in
                 mark_failed
                   ~stderr:
                     (Printf.sprintf
                        "%d of %d read_many files failed: %s" failed
                        (List.length paths) first_error)
                   base "sa_error" 1))
      | "list_dir" -> list_dir_action cfg ~workspace input
      | "find_files" -> find_files_action cfg ~workspace input
      | "grep_search" -> grep_action cfg ~workspace input
      | "file_info" -> file_info_action cfg ~workspace input
      | "count_lines" -> (
          match pick_path input with
          | None -> Error "sa_vm_run count_lines: missing path"
          | Some path -> (
              match check_read cfg ~workspace path with
              | Error e -> Error e
              | Ok () -> (
                  try
                    let abs = absolutize ~workspace path in
                    let stat = Unix.stat abs in
                    if stat.Unix.st_kind = Unix.S_DIR then
                      raise (Sys_error (path ^ " is a directory"));
                    if
                      List.mem stat.Unix.st_kind
                        [ Unix.S_FIFO; Unix.S_SOCK; Unix.S_BLK ]
                    then
                      raise
                        (Sys_error
                           (path ^ " is a "
                           ^ kind_name stat.Unix.st_kind
                           ^ ", not a regular file"));
                    let ic = open_in_bin abs in
                    let n =
                      Fun.protect
                        ~finally:(fun () -> close_in_noerr ic)
                        (fun () ->
                          let chunk = Bytes.create 65536 in
                          let newlines = ref 0 in
                          let last = ref '\n' in
                          let rec go () =
                            match Stdlib.input ic chunk 0 65536 with
                            | 0 -> ()
                            | got ->
                                for i = 0 to got - 1 do
                                  if Bytes.get chunk i = '\n' then
                                    incr newlines
                                done;
                                last := Bytes.get chunk (got - 1);
                                go ()
                          in
                          go ();
                          if !newlines = 0 && !last = '\n' then 0
                          else if !last = '\n' then !newlines
                          else !newlines + 1)
                    in
                    Ok
                      (result_json ~action:"count_lines"
                         [
                           ("path", Json.String path);
                           ("lines", Json.Number (string_of_int n));
                           ( "output",
                             Json.String
                               (Printf.sprintf "%s: %d lines" path n) );
                         ])
                  with
                  | Sys_error message ->
                      Error ("sa_vm_run: " ^ message)
                  | Unix.Unix_error (err, _, _) ->
                      Error

                        ("sa_vm_run count_lines: " ^ path ^ ": "
                        ^ Unix.error_message err))))
      | "exists" -> (
          match pick_path input with
          | None -> Error "sa_vm_run exists: missing path"
          | Some path ->
              let exists =
                try
                  ignore (Unix.lstat (absolutize ~workspace path));
                  true
                with _ -> false
              in
              Ok
                (result_json ~action:"exists"
                   [
                     ("path", Json.String path);
                     ("exists", Json.Bool exists);
                     ( "output",
                       Json.String
                         (path ^ if exists then ": exists"
                          else ": does not exist") );
                   ]))
      | "write_file" -> write_action cfg ~workspace input
      | "edit_file" -> edit_action cfg ~workspace input
      | "add_import" -> add_import_action cfg ~workspace input
      | "organize_imports" ->
          organize_imports_action cfg ~workspace input
      | "rename_symbol" -> rename_symbol_action cfg ~workspace input
      | "apply_patch" -> patch_action cfg ~workspace input
      | "copy_file" -> copy_move_action cfg ~workspace input "copy_file"
      | "move_file" -> copy_move_action cfg ~workspace input "move_file"
      | "move_file_with_imports" ->
          move_file_with_imports_action cfg ~workspace input
      | "extract_to_file" ->
          extract_to_file_action cfg ~workspace input
      | ("delete_file" | "safe_delete") as action ->
          delete_action cfg ~workspace input action
      | "ensure_dir" | "mkdir" -> ensure_dir_action cfg ~workspace input
      | "run_host" -> run_host_action cfg ~workspace input
      | "http_fetch" -> http_fetch_action cfg ~workspace input
      | ("git_status" | "git_diff" | "git_log") as action ->
          git_action cfg ~workspace input action
      | "file_outline" -> file_outline_action cfg ~workspace input
      | "find_definition" -> find_definition_action cfg ~workspace input
      | "find_references" -> find_references_action cfg ~workspace input
      | "workspace_outline" -> workspace_outline_action cfg ~workspace input
      | "repo_map" ->
          workspace_outline_action ~repo_map:true cfg ~workspace input
      | "find_implementations" ->
          find_implementations_action cfg ~workspace input
      | "analyze_scope" -> analyze_scope_action cfg ~workspace input
      | other when starts_with "jev_" other ->
          Error
            ("sa_vm_run: jev_* actions are not copied into \
              cxu-savmtool; opencode core already provides the \
              TypeSafe Jev decision model through the classify \
              tool, which the model calls automatically")
      | ("run_bun" | "run_bun_profile" | "run_project_check"
        | "project_check" | "run_js" | "exec_js") as other ->
          Error
            (Printf.sprintf
               "sa_vm_run: action '%s' is not implemented: \
                cxu-savmtool does not introduce Bun/TS/JS. Use \
                run_host with an explicit argv instead."
               other)
      | other ->
          Error
            (Printf.sprintf
               "sa_vm_run: action '%s' is not implemented in the OCaml \
                cxu-savmtool yet (implemented: %s). No fake \
                success: use a native tool if its category is not \
                replaced, or wait for a later batch."
               other (String.concat ", " batch1_actions))))

let execute cfg ~workspace input =
  try execute_at 0 cfg ~workspace input
  with exn ->
    Error ("sa_vm_run: internal error: " ^ Printexc.to_string exn)

