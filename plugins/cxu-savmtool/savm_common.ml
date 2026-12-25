(* cxu SA-VM tool (savmtool): OCaml re-implementation of the
   cxu web SA-VM broker semantics (codex-react-ui
   SaVmPolicyConfig / SaVmToolsConfig / sa_vm_run single
   tool). No Bun, no TS, no Node: the execution engine is
   this module, compiled into the cxu server/tui plugin
   executables like every other cxu common.

   Batch 1 actions: read_file, read_lines, read_file_tail,
   read_many, list_dir, find_files, grep_search, file_info,
   count_lines, exists, write_file, edit_file, apply_patch,
   copy_file, move_file, delete_file/safe_delete,
   ensure_dir/mkdir, plus parallel batches and no-action
   alias sniffing. Every other reference action returns an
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

(* safety backup before overwrite/delete: copy into
   backupDir/<timestamp>-<basename>, return backup path *)
let backup_file _cfg ~workspace:_ _path = Ok None

(* ---------- action input alias sniffing ---------- *)

(* Reference expandSaVmActionInput: no-action write/edit/patch
   intents must not degrade to read_file; parallel may arrive
   as a JSON string. *)
let sniff_action input =
  match get_string "action" input with
  | Some action when String.trim action <> "" ->
      String.lowercase_ascii (String.trim action)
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

let result_json ~action fields =
  Json.Object
    ([ ("ok", Json.Bool true); ("action", Json.String action) ] @ fields)

(* ---------- filesystem actions ---------- *)

let max_read_bytes = 1024 * 1024

let read_action cfg ~workspace input action =
  match first_string [ "path"; "file" ] input with
  | None -> Error "sa_vm_run read_file: missing path"
  | Some path -> (
      match check_read cfg ~workspace path with
      | Error e -> Error e
      | Ok () -> (
          let abs = absolutize ~workspace path in
          try
            let stat = Unix.stat abs in
            if stat.Unix.st_kind = Unix.S_DIR then
              Error ("sa_vm_run: " ^ path ^ " is a directory (use list_dir)")
            else
              let limit =
                Option.value (get_int "max_bytes" input)
                  ~default:max_read_bytes
              in
              let text = read_whole abs in
              let truncated = String.length text > limit in
              let text =
                if truncated then String.sub text 0 limit else text
              in
              let lines = split_lines text in
              let total = List.length lines in
              let slice =
                match action with
                | "read_lines" ->
                    let start =
                      max 1 (Option.value (get_int "start_line" input) ~default:1)
                    in
                    let stop =
                      Option.value (get_int "end_line" input)
                        ~default:(start + 100)
                    in
                    lines
                    |> List.mapi (fun i line -> (i + 1, line))
                    |> List.filter (fun (n, _) -> n >= start && n <= stop)
                | "read_file_tail" ->
                    let count =
                      Option.value
                        (match get_int "lines" input with
                         | Some n -> Some n
                         | None -> get_int "tail_lines" input)
                        ~default:100
                    in
                    let start = max 1 (total - count + 1) in
                    lines
                    |> List.mapi (fun i line -> (i + 1, line))
                    |> List.filter (fun (n, _) -> n >= start)
                | _ -> List.mapi (fun i line -> (i + 1, line)) lines
              in
              let output =
                String.concat "\n"
                  (List.map
                     (fun (n, line) -> Printf.sprintf "%d: %s" n line)
                     slice)
              in
              Ok
                (result_json ~action
                   [
                     ("path", Json.String path);
                     ("output", Json.String output);
                     ("lines", Json.Number (string_of_int total));
                     ("bytes", Json.Number (string_of_int stat.Unix.st_size));
                     ("truncated", Json.Bool truncated);
                   ])
          with
          | Unix.Unix_error (err, _, _) ->
              Error
                ("sa_vm_run: cannot read " ^ path ^ ": "
                ^ Unix.error_message err)
          | Sys_error message -> Error ("sa_vm_run: " ^ message)))

let list_dir_action cfg ~workspace input =
  let dir =
    Option.value (first_string [ "dir"; "path" ] input) ~default:"."
  in
  match check_read cfg ~workspace dir with
  | Error e -> Error e
  | Ok () -> (
      let abs = absolutize ~workspace dir in
      try
        let entries =
          Sys.readdir abs |> Array.to_list |> List.sort String.compare
        in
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
                   (String.concat "\n"
                      (List.map
                         (fun name ->
                           let full = Filename.concat abs name in
                           if
                             try (Unix.lstat full).Unix.st_kind = Unix.S_DIR
                             with _ -> false
                           then name ^ "/"
                           else name)
                         entries)) );
               ("entries", Json.Array described);
             ])
      with Sys_error message -> Error ("sa_vm_run: " ^ message))

(* recursive walk, skipping VCS/build noise like the
   reference find/grep defaults *)
let skip_dir name =
  List.mem name
    [ ".git"; "node_modules"; "_build"; ".hg"; ".svn"; "__pycache__" ]

let walk ~workspace root =
  let acc = ref [] in
  let rec go abs rel depth =
    if depth <= 32 then
      match Sys.readdir abs with
      | exception Sys_error _ -> ()
      | entries ->
          Array.iter
            (fun name ->
              let full = Filename.concat abs name in
              let rel = if rel = "" then name else rel ^ "/" ^ name in
              match (try Some (Unix.lstat full) with _ -> None) with
              | Some stat when stat.Unix.st_kind = Unix.S_DIR ->
                  if not (skip_dir name) then go full rel (depth + 1)
              | Some stat when stat.Unix.st_kind = Unix.S_REG ->
                  acc := (rel, full) :: !acc
              | _ -> ())
            entries
  in
  let abs = absolutize ~workspace root in
  (match try Some (Unix.lstat abs) with _ -> None with
   | Some stat when stat.Unix.st_kind = Unix.S_REG ->
       acc := [ (root, abs) ]
   | _ -> go abs "" 0);
  List.rev !acc

let find_files_action cfg ~workspace input =
  let dir =
    Option.value (first_string [ "dir"; "path" ] input) ~default:"."
  in
  let pattern =
    Option.value (first_string [ "pattern"; "query"; "glob" ] input)
      ~default:"*"
  in
  match check_read cfg ~workspace dir with
  | Error e -> Error e
  | Ok () ->
      let limit =
        Option.value (get_int "max_results" input) ~default:200
      in
      let matches =
        walk ~workspace dir
        |> List.filter (fun (rel, _) ->
               glob_match pattern rel
               || glob_match pattern (Filename.basename rel)
               || contains rel pattern)
      in
      let shown = List.filteri (fun i _ -> i < limit) matches in
      Ok
        (result_json ~action:"find_files"
           [
             ("pattern", Json.String pattern);
             ( "output",
               Json.String
                 (String.concat "\n" (List.map fst shown)) );
             ("count", Json.Number (string_of_int (List.length matches)));
             ( "truncated",
               Json.Bool (List.length matches > List.length shown) );
           ])

let grep_action cfg ~workspace input =
  let dir =
    Option.value (first_string [ "dir"; "path" ] input) ~default:"."
  in
  match first_string [ "query"; "pattern"; "text" ] input with
  | None -> Error "sa_vm_run grep_search: missing query"
  | Some query -> (
      match check_read cfg ~workspace dir with
      | Error e -> Error e
      | Ok () ->
          let limit =
            Option.value (get_int "max_results" input) ~default:200
          in
          let regex =
            try Some (Str.regexp query) with _ -> None
          in
          let line_matches line =
            match regex with
            | Some re -> (
                try
                  ignore (Str.search_forward re line 0);
                  true
                with Not_found -> contains line query)
            | None -> contains line query
          in
          let include_glob = get_string "include" input in
          let hits = ref [] in
          List.iter
            (fun (rel, full) ->
              if List.length !hits < limit then
                match include_glob with
                | Some glob
                  when not
                         (glob_match glob rel
                         || glob_match glob (Filename.basename rel)) ->
                    ()
                | _ -> (
                    try
                      let text = read_whole full in
                      if not (contains text "\000") then
                        List.iteri
                          (fun i line ->
                            if
                              List.length !hits < limit
                              && line_matches line
                            then
                              hits :=
                                Printf.sprintf "%s:%d: %s" rel (i + 1)
                                  (String.trim line)
                                :: !hits)
                          (split_lines text)
                    with Sys_error _ -> ()))
            (walk ~workspace dir);
          let hits = List.rev !hits in
          Ok
            (result_json ~action:"grep_search"
               [
                 ("query", Json.String query);
                 ("output", Json.String (String.concat "\n" hits));
                 ("count", Json.Number (string_of_int (List.length hits)));
               ]))

let file_info_action cfg ~workspace input =
  match first_string [ "path"; "file" ] input with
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
                if kind = "file" then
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
                      ("kind", Json.String kind);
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
  match first_string [ "path"; "file" ] input with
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
                    write_atomic ~perm:0o644 abs content;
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
  match first_string [ "path"; "file" ] input with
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
      | _, None -> Error "sa_vm_run edit_file: missing new_text"
      | Some old_text, Some new_text -> (
          match check_write cfg ~workspace path with
          | Error e -> Error e
          | Ok () -> (
              let abs = absolutize ~workspace path in
              try
                let text = read_whole abs in
                let occurrences = count_occurrences text old_text in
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
                      write_atomic ~perm:0o644 abs
                        (replace_all text old_text new_text);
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
                           | None -> []))
              with
              | Sys_error message -> Error ("sa_vm_run: " ^ message)
              | exn -> Error ("sa_vm_run edit_file: " ^ Printexc.to_string exn))))

(* unified diff apply: multi-file, context-verified hunks.
   Also accepts the Codex *** Begin Patch envelope by
   translating its file sections into the same hunk model. *)
type hunk = {
  old_start : int;
  lines : (char * string) list; (* ' ', '+', '-' *)
}

type file_patch = {
  old_path : string option;
  new_path : string option;
  hunks : hunk list;
  add_content : string list option;
  delete : bool;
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

let parse_unified patch =
  let lines = split_lines patch in
  let files = ref [] in
  let current = ref None in
  let hunk_lines = ref [] in
  let hunk_start = ref 0 in
  let flush_hunk () =
    match !current with
    | Some file when !hunk_lines <> [] ->
        current :=
          Some
            {
              file with
              hunks =
                file.hunks
                @ [ { old_start = !hunk_start; lines = List.rev !hunk_lines } ];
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
      if starts_with "--- " line then begin
        flush_file ();
        let path = strip_diff_prefix (String.sub line 4 (String.length line - 4)) in
        current :=
          Some
            {
              old_path = (if path = "/dev/null" then None else Some path);
              new_path = None;
              hunks = [];
              add_content = None;
              delete = false;
            }
      end
      else if starts_with "+++ " line then begin
        let path = strip_diff_prefix (String.sub line 4 (String.length line - 4)) in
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
        | None -> ()
      end
      else if starts_with "@@ " line || starts_with "@@-" line then begin
        flush_hunk ();
        (* @@ -a,b +c,d @@ *)
        let start =
          try
            let dash = String.index line '-' in
            let rest =
              String.sub line (dash + 1) (String.length line - dash - 1)
            in
            let digits =
              let buf = Buffer.create 8 in
              let rec take i =
                if i < String.length rest
                   && rest.[i] >= '0' && rest.[i] <= '9'
                then begin
                  Buffer.add_char buf rest.[i];
                  take (i + 1)
                end
              in
              take 0;
              Buffer.contents buf
            in
            int_of_string digits
          with _ -> 1
        in
        hunk_start := start
      end
      else if !current <> None && String.length line > 0 then
        match line.[0] with
        | ' ' | '+' | '-' ->
            hunk_lines :=
              (line.[0], String.sub line 1 (String.length line - 1))
              :: !hunk_lines
        | '\\' -> () (* \ No newline at end of file *)
        | _ -> ())
    lines;
  flush_file ();
  List.rev !files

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
                @ [ { old_start = 0; lines = List.rev !hunk_lines } ];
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
  let out = ref [] in
  let cursor = ref 0 in
  (* 0-based index into lines *)
  let error = ref None in
  List.iter
    (fun hunk ->
      if !error = None then begin
        let expected_start =
          if hunk.old_start > 0 then hunk.old_start - 1 else !cursor
        in
        (* copy untouched lines up to the hunk; if the stated
           start does not match context, search forward for
           the first context/removal line *)
        let first_old =
          List.find_map
            (fun (kind, text) ->
              if kind = ' ' || kind = '-' then Some text else None)
            hunk.lines
        in
        let start =
          match first_old with
          | None -> expected_start
          | Some text ->
              if
                expected_start < Array.length lines
                && lines.(expected_start) = text
              then expected_start
              else
                let rec search i =
                  if i >= Array.length lines then -1
                  else if lines.(i) = text then i
                  else search (i + 1)
                in
                search !cursor
        in
        if start < !cursor then
          error :=
            Some
              ("sa_vm_run apply_patch: hunk context not found in " ^ path)
        else begin
          for i = !cursor to start - 1 do
            out := lines.(i) :: !out
          done;
          cursor := start;
          List.iter
            (fun (kind, text) ->
              if !error = None then
                match kind with
                | '+' -> out := text :: !out
                | ' ' ->
                    if
                      !cursor < Array.length lines
                      && lines.(!cursor) = text
                    then begin
                      out := text :: !out;
                      incr cursor
                    end
                    else
                      error :=
                        Some
                          (Printf.sprintf
                             "sa_vm_run apply_patch: context mismatch \
                              in %s at line %d (expected %S)"
                             path (!cursor + 1) text)
                | '-' ->
                    if
                      !cursor < Array.length lines
                      && lines.(!cursor) = text
                    then incr cursor
                    else
                      error :=
                        Some
                          (Printf.sprintf
                             "sa_vm_run apply_patch: removal mismatch \
                              in %s at line %d (expected %S)"
                             path (!cursor + 1) text)
                | _ -> ())
            hunk.lines
        end
      end)
    hunks;
  match !error with
  | Some e -> Error e
  | None ->
      for i = !cursor to Array.length lines - 1 do
        out := lines.(i) :: !out
      done;
      let body = String.concat "\n" (List.rev !out) in
      Ok (if body = "" || ends_with "\n" original then body ^ "\n" else body)

let patch_action cfg ~workspace input =
  match first_string [ "patch"; "diff"; "content" ] input with
  | None -> Error "sa_vm_run apply_patch: missing patch"
  | Some patch -> (
      let files =
        if contains patch "*** Begin Patch" then parse_begin_patch patch
        else parse_unified patch
      in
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
            let applied = ref [] in
            let backups = ref [] in
            let failure = ref None in
            List.iter
              (fun file ->
                if !failure = None then
                  try
                    match (file.add_content, file.delete, file.new_path) with
                    | Some content, _, Some path ->
                        let abs = absolutize ~workspace path in
                        (match backup_file cfg ~workspace abs with
                         | Ok (Some dest) -> backups := dest :: !backups
                         | Ok None -> ()
                         | Error e -> failure := Some e);
                        if !failure = None then begin
                          write_atomic ~perm:0o644 abs
                            (String.concat "\n" content ^ "\n");
                          applied := path :: !applied
                        end
                    | _, true, _ -> (
                        match file.old_path with
                        | None -> failure := Some "apply_patch: delete without path"
                        | Some path ->
                            let abs = absolutize ~workspace path in
                            (match backup_file cfg ~workspace abs with
                             | Ok (Some dest) -> backups := dest :: !backups
                             | Ok None -> ()
                             | Error e -> failure := Some e);
                            if !failure = None then begin
                              if Sys.file_exists abs then Sys.remove abs;
                              applied := path :: !applied
                            end)
                    | _, _, Some new_path -> (
                        let old_path =
                          Option.value file.old_path ~default:new_path
                        in
                        let abs_old = absolutize ~workspace old_path in
                        let abs_new = absolutize ~workspace new_path in
                        let original =
                          if Sys.file_exists abs_old then
                            read_whole abs_old
                          else ""
                        in
                        match apply_hunks old_path original file.hunks with
                        | Error e -> failure := Some e
                        | Ok updated -> (
                            match backup_file cfg ~workspace abs_old with
                            | Error e -> failure := Some e
                            | Ok backup ->
                                Option.iter
                                  (fun dest -> backups := dest :: !backups)
                                  backup;
                                write_atomic ~perm:0o644 abs_new updated;
                                if abs_old <> abs_new
                                   && Sys.file_exists abs_old
                                then Sys.remove abs_old;
                                applied := new_path :: !applied))
                    | _ ->
                        failure :=
                          Some "sa_vm_run apply_patch: file patch without target"
                  with exn ->
                    failure :=
                      Some
                        ("sa_vm_run apply_patch: " ^ Printexc.to_string exn))
              files;
            match !failure with
            | Some e -> Error e
            | None ->
                Ok
                  (result_json ~action:"apply_patch"
                     [
                       ( "output",
                         Json.String
                           ("patched: "
                           ^ String.concat ", " (List.rev !applied)) );
                       ( "files",
                         Json.Array
                           (List.map
                              (fun path -> Json.String path)
                              (List.rev !applied)) );
                       ( "backups",
                         Json.Array
                           (List.map
                              (fun path -> Json.String path)
                              (List.rev !backups)) );
                     ])))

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
                if (Unix.stat abs_from).Unix.st_kind = Unix.S_DIR then
                  Error
                    ("sa_vm_run " ^ action
                   ^ ": directories are not supported in batch 1")
                else
                  match backup_file cfg ~workspace abs_to with
                  | Error e -> Error e
                  | Ok backup ->
                      write_atomic ~perm:0o644 abs_to (read_whole abs_from);
                      if action = "move_file" then Sys.remove abs_from;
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

let delete_action cfg ~workspace input =
  match first_string [ "path"; "file" ] input with
  | None -> Error "sa_vm_run delete_file: missing path"
  | Some path -> (
      match check_write cfg ~workspace path with
      | Error e -> Error e
      | Ok () -> (
          let abs = absolutize ~workspace path in
          if not (Sys.file_exists abs) then
            Error ("sa_vm_run delete_file: " ^ path ^ " does not exist")
          else if
            (try (Unix.lstat abs).Unix.st_kind = Unix.S_DIR
             with _ -> false)
          then
            Error
              "sa_vm_run delete_file: directories are not supported \
               in batch 1"
          else begin
            Sys.remove abs;
            Ok
              (result_json ~action:"delete_file"
                 [
                   ("path", Json.String path);
                   ("output", Json.String ("deleted " ^ path));
                 ])
          end))

let ensure_dir_action cfg ~workspace input =
  match first_string [ "path"; "dir" ] input with
  | None -> Error "sa_vm_run ensure_dir: missing path"
  | Some path -> (
      match check_write cfg ~workspace path with
      | Error e -> Error e
      | Ok () ->
          let abs = absolutize ~workspace path in
          mkdir_p abs;
          Ok
            (result_json ~action:"ensure_dir"
               [
                 ("path", Json.String path);
                 ("output", Json.String ("directory ready: " ^ path));
               ]))


(* ---------- process / http / git actions (functional) ---------- *)

(* argv spawn with timeout + captured output; no shell *)
let run_argv ~cwd ~timeout_ms argv =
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
        let out_fd =
          Unix.openfile out_file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600
        in
        let err_fd =
          Unix.openfile err_file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600
        in
        let in_fd = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
        let old_cwd = Sys.getcwd () in
        let pid =
          Fun.protect
            ~finally:(fun () -> try Sys.chdir old_cwd with _ -> ())
            (fun () ->
              (try Sys.chdir cwd with _ -> ());
              Unix.create_process prog (Array.of_list argv) in_fd out_fd
                err_fd)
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
        let exit_code =
          match status with
          | Unix.WEXITED code -> code
          | Unix.WSIGNALED signal -> 128 + signal
          | Unix.WSTOPPED signal -> 128 + signal
        in
        let stdout = try read_whole out_file with _ -> "" in
        let stderr = try read_whole err_file with _ -> "" in
        cleanup ();
        Ok (exit_code, stdout, stderr, timed_out)
      with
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
    Option.value (get_int "max_bytes" input) ~default:65536
  in
  let lines = split_lines text in
  let lines =
    match get_int "head_lines" input with
    | Some n -> List.filteri (fun i _ -> i < n) lines
    | None -> lines
  in
  let lines =
    match get_int "tail_lines" input with
    | Some n ->
        let total = List.length lines in
        List.filteri (fun i _ -> i >= total - n) lines
    | None -> lines
  in
  let text = String.concat "\n" lines in
  if String.length text > max_bytes then
    (String.sub text 0 max_bytes, true)
  else (text, false)

let run_host_action cfg ~workspace input =
  let argv =
    match get "argv" input with
    | Some (Json.Array _) -> get_strings "argv" input
    | _ -> (
        match get_string "exe" input with
        | Some exe -> exe :: get_strings "args" input
        | None -> get_strings "command" input)
  in
  if argv = [] then
    Error "sa_vm_run run_host: missing exe/argv"
  else
    let cwd =
      match get_string "cwd" input with
      | Some dir -> absolutize ~workspace dir
      | None -> workspace
    in
    let timeout_ms =
      Option.value
        (match get_int "timeout_ms" input with
         | Some n -> Some n
         | None -> get_int "timeout" input)
        ~default:cfg.timeout_ms
    in
    match run_argv ~cwd ~timeout_ms argv with
    | Error e -> Error e
    | Ok (exit_code, stdout, stderr, timed_out) ->
        let stdout, truncated = truncate_output input stdout in
        let stderr, _ = truncate_output input stderr in
        Ok
          (result_json ~action:"run_host"
             [
               ("argv", strings_json argv);
               ("exit_code", Json.Number (string_of_int exit_code));
               ("timed_out", Json.Bool timed_out);
               ("truncated", Json.Bool truncated);
               ("stdout", Json.String stdout);
               ("stderr", Json.String stderr);
               ( "output",
                 Json.String
                   (stdout
                   ^ if stderr = "" then ""
                     else "\n[stderr]\n" ^ stderr) );
             ])

let http_fetch_action cfg ~workspace input =
  match first_string [ "url" ] input with
  | None -> Error "sa_vm_run http_fetch: missing url"
  | Some url ->
      let method_ =
        Option.value (get_string "method" input) ~default:"GET"
        |> String.uppercase_ascii
      in
      let timeout_s =
        max 1 (cfg.timeout_ms / 1000)
      in
      (* curl argv, same transport the cxu gateway fetch uses;
         no shell, no Bun/TS *)
      let argv =
        [
          "curl";
          "-sS";
          "-i";
          "--max-time";
          string_of_int timeout_s;
          "-X";
          method_;
        ]
        @ (match get "headers" input with
           | Some (Json.Object fields) ->
               List.concat_map
                 (fun (k, v) ->
                   match v with
                   | Json.String value -> [ "-H"; k ^ ": " ^ value ]
                   | _ -> [])
                 fields
           | _ -> [])
        @ (match first_string [ "body"; "content"; "data" ] input with
           | Some body -> [ "--data-binary"; body ]
           | None -> [])
        @ [ url ]
      in
      (match run_argv ~cwd:workspace ~timeout_ms:(cfg.timeout_ms + 5000) argv with
       | Error e -> Error e
       | Ok (exit_code, stdout, stderr, timed_out) ->
           if exit_code <> 0 then
             Error
               (Printf.sprintf
                  "sa_vm_run http_fetch: curl exit %d%s: %s" exit_code
                  (if timed_out then " (timed out)" else "")
                  (String.trim stderr))
           else
             let status, body =
               (* split status line / headers from body *)
               match String.index_opt stdout '\n' with
               | Some i ->
                   let first = String.sub stdout 0 i in
                   let status =
                     try
                       Scanf.sscanf first "HTTP/%s %d" (fun _ code -> code)
                     with _ -> 0
                   in
                   let body =
                     let rec find_sep j =
                       if j + 3 < String.length stdout
                          && String.sub stdout j 4 = "\r\n\r\n"
                       then String.sub stdout (j + 4)
                              (String.length stdout - j - 4)
                       else if j + 1 < String.length stdout
                               && String.sub stdout j 2 = "\n\n"
                       then String.sub stdout (j + 2)
                              (String.length stdout - j - 2)
                       else if j < String.length stdout then find_sep (j + 1)
                       else ""
                     in
                     find_sep 0
                   in
                   (status, body)
               | None -> (0, stdout)
             in
             let body, truncated = truncate_output input body in
             Ok
               (result_json ~action:"http_fetch"
                  [
                    ("url", Json.String url);
                    ("status", Json.Number (string_of_int status));
                    ("truncated", Json.Bool truncated);
                    ("output", Json.String body);
                  ]))

let git_action cfg ~workspace input action =
  let args =
    match action with
    | "git_status" -> [ "status"; "--porcelain=v1"; "--branch"; "-uall" ]
    | "git_diff" ->
        [ "diff" ]
        @ (if get_bool "staged" input = Some true then [ "--cached" ]
           else [])
        @ Option.to_list (get_string "path" input)
    | "git_log" ->
        let count =
          Option.value (get_int "count" input) ~default:20
        in
        [ "log"; "--oneline"; "-n"; string_of_int count ]
    | _ -> []
  in
  match
    run_argv ~cwd:workspace ~timeout_ms:cfg.timeout_ms ("git" :: args)
  with
  | Error e -> Error e
  | Ok (exit_code, stdout, stderr, timed_out) ->
      if exit_code <> 0 then
        Error
          (Printf.sprintf "sa_vm_run %s: git exit %d%s: %s" action
             exit_code
             (if timed_out then " (timed out)" else "")
             (String.trim stderr))
      else
        let stdout, truncated = truncate_output input stdout in
        Ok
          (result_json ~action
             [
               ("exit_code", Json.Number (string_of_int exit_code));
               ("truncated", Json.Bool truncated);
               ("output", Json.String stdout);
             ])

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
  | "tsx" | "jsx" -> Some "tsx"
  | "js" | "mjs" | "cjs" -> Some "javascript"
  | "py" | "pyi" -> Some "python"
  | "rs" -> Some "rust"
  | "go" -> Some "go"
  | "sh" | "bash" | "zsh" -> Some "bash"
  | "json" -> Some "json"
  | "toml" -> Some "toml"
  | "yaml" | "yml" -> Some "yaml"
  | "zig" -> Some "zig"
  | "c" | "h" -> Some "c"
  | "cpp" | "cc" | "cxx" | "hpp" | "hh" -> Some "cpp"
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
  else String.sub single 0 57 ^ "..."

(* AST node type -> OutlineSymbol kind (reference shape) *)
let decl_kind = function
  | "function_declaration" | "function_definition" | "function_item"
  | "generator_function_declaration" | "arrow_function" ->
      Some "function"
  | "method_definition" | "method_declaration" | "method_signature"
  | "constructor_declaration" ->
      Some "method"
  | "class_declaration" | "class_definition" | "abstract_class_declaration"
  | "class_specifier" | "class" ->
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
  | "const_item" | "static_item" | "lexical_declaration"
  | "variable_declaration" ->
      Some "constant"
  | "value_definition" | "value_specification" -> Some "function"
  | "exception_definition" -> Some "variant"
  | "pair" -> Some "variable"
  | "table" | "table_array_element" -> Some "module"
  | "FnProto" | "Decl" -> Some "function"
  | _ -> None

let name_node_types =
  [
    "identifier";
    "type_identifier";
    "field_identifier";
    "property_identifier";
    "value_name";
    "type_constructor";
    "module_name";
    "class_name";
    "constant";
    "string";
    "bare_key";
    "dotted_key";
  ]

let rec find_name_node (node : Savm_treesitter.node) =
  match
    List.find_opt
      (fun (child : Savm_treesitter.node) -> child.field = Some "name")
      node.children
  with
  | Some child -> Some child
  | None -> (
      match
        List.find_opt
          (fun (child : Savm_treesitter.node) ->
            List.mem child.kind name_node_types)
          node.children
      with
      | Some child -> Some child
      | None ->
          (* OCaml let_binding / type_binding wrappers, Go
             type_spec, TS variable_declarator, etc. *)
          List.find_map
            (fun (child : Savm_treesitter.node) ->
              if
                List.mem child.kind
                  [
                    "let_binding";
                    "type_binding";
                    "module_binding";
                    "type_spec";
                    "variable_declarator";
                    "pattern";
                    "value_pattern";
                    "exception_constructor";
                  ]
              then find_name_node child
              else None)
            node.children)

let rec symbols_of_ast source (node : Savm_treesitter.node) =
  let child_symbols =
    List.concat_map (symbols_of_ast source) node.children
  in
  match decl_kind node.kind with
  | None -> child_symbols
  | Some kind -> (
      match find_name_node node with
      | None -> child_symbols
      | Some name_node ->
          let name =
            Savm_treesitter.text_of source name_node
            |> String.trim
            |> fun text ->
            (* strip quotes for json/yaml keys *)
            if
              String.length text >= 2
              && text.[0] = '"'
              && text.[String.length text - 1] = '"'
            then String.sub text 1 (String.length text - 2)
            else text
          in
          if name = "" || contains name "\n" then child_symbols
          else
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
                  truncate_signature
                    (Savm_treesitter.text_of source node);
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
  let lines =
    ref
      [
        Printf.sprintf "[outline] %s (%d lines, %d top-level symbols)"
          path total_lines (List.length symbols);
      ]
  in
  if symbols = [] then
    lines :=
      !lines @ [ "  (no top-level structural declarations found)" ]
  else begin
    let rec print prefix list =
      List.iteri
        (fun i sym ->
          let is_last = i = List.length list - 1 in
          let branch = if is_last then "└── " else "├── " in
          let next_prefix = prefix ^ if is_last then "    " else "│   " in
          lines :=
            !lines
            @ [
                Printf.sprintf "%s%s%s %s [L%d-%d] (%s)" prefix branch
                  sym.s_kind sym.s_name sym.s_start sym.s_end
                  sym.s_signature;
              ];
          print next_prefix sym.s_children)
        list
    in
    print "" symbols
  end;
  String.concat "\n" !lines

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
  |> List.mapi (fun i line -> (i + 1, String.trim line))
  |> List.filter_map (fun (lineno, line) ->
         List.find_map
           (fun (kind, prefix) ->
             if starts_with prefix line then
               let rest =
                 String.sub line (String.length prefix)
                   (String.length line - String.length prefix)
                 |> String.trim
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
          ("tree-sitter", Some language, symbols_of_ast source root, Some root)
      | None -> ("lexer-fallback", Some language, lexer_symbols source, None))
  | language -> ("lexer-fallback", language, lexer_symbols source, None)

let file_outline_action _cfg ~workspace input =
  match first_string [ "path"; "file" ] input with
  | None -> Error "sa_vm_run file_outline: missing path"
  | Some path -> (
      let abs = absolutize ~workspace path in
      try
        let source = read_whole abs in
        let engine, language, symbols, _ = outline_of_source path source in
        let total = List.length (split_lines source) in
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
               ("symbols", Json.Array (List.map symbol_json symbols));
               ( "output",
                 Json.String (format_outline_tree path total symbols) );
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
  match first_string [ "symbol"; "name"; "query" ] input with
  | None -> Error "sa_vm_run find_definition: missing symbol"
  | Some symbol ->
      let dir =
        Option.value (first_string [ "dir"; "path" ] input) ~default:"."
      in
      let limit =
        Option.value (get_int "max_results" input) ~default:50
      in
      let hits = ref [] in
      List.iter
        (fun (rel, full) ->
          if List.length !hits < limit then
            try
              let source = read_whole full in
              let engine, _, symbols, _ = outline_of_source rel source in
              List.iter
                (fun sym ->
                  if sym.s_name = symbol && List.length !hits < limit
                  then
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
                      :: !hits)
                (flatten_symbols symbols)
            with Sys_error _ -> ())
        (ast_files ~workspace dir);
      let hits = List.rev !hits in
      Ok
        (result_json ~action:"find_definition"
           [
             ("symbol", Json.String symbol);
             ("definitions", Json.Array hits);
             ("count", Json.Number (string_of_int (List.length hits)));
             ( "output",
               Json.String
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
                       hits)) );
           ])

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
  ]

let find_references_action _cfg ~workspace input =
  match first_string [ "symbol"; "name"; "query" ] input with
  | None -> Error "sa_vm_run find_references: missing symbol"
  | Some symbol ->
      let dir =
        Option.value (first_string [ "dir"; "path" ] input) ~default:"."
      in
      let limit =
        Option.value (get_int "max_results" input) ~default:200
      in
      let hits = ref [] in
      List.iter
        (fun (rel, full) ->
          if List.length !hits < limit then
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
                | Some text -> String.trim text
                | None -> ""
              in
              (match ast with
               | Some root ->
                   let rec visit (node : Savm_treesitter.node) =
                     if List.length !hits < limit then begin
                       if
                         List.mem node.kind identifier_node_types
                         && Savm_treesitter.text_of source node = symbol
                       then begin
                         let is_def =
                           List.exists
                             (fun (a, b) ->
                               node.start_byte >= a && node.end_byte <= b
                               && a <> b)
                             def_ranges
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
                                   (if is_def then "definition" else "use") );
                               ("engine", Json.String engine);
                               ( "preview",
                                 Json.String (preview node.start_line) );
                             ]
                           :: !hits
                       end;
                       List.iter visit node.children
                     end
                   in
                   visit root
               | None ->
                   (* lexer fallback: word-boundary text scan *)
                   List.iteri
                     (fun i line ->
                       if
                         List.length !hits < limit
                         && contains line symbol
                       then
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
                           :: !hits)
                     lines)
            with Sys_error _ -> ())
        (ast_files ~workspace dir);
      let hits = List.rev !hits in
      Ok
        (result_json ~action:"find_references"
           [
             ("symbol", Json.String symbol);
             ("references", Json.Array hits);
             ("count", Json.Number (string_of_int (List.length hits)));
             ( "output",
               Json.String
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
                       hits)) );
           ])

let workspace_outline_action _cfg ~workspace input =
  let dir =
    Option.value (first_string [ "dir"; "path" ] input) ~default:"."
  in
  let max_files =
    Option.value (get_int "max_files" input) ~default:100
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
    (result_json ~action:"workspace_outline"
       [
         ("files", Json.Array outlines);
         ("count", Json.Number (string_of_int (List.length outlines)));
         ( "truncated",
           Json.Bool (List.length files > List.length shown) );
         ( "output",
           Json.String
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
                   outlines)) );
       ])

(* basic implementations: rust impl blocks, TS/JS class
   implements/extends, OCaml module type ascription targets *)
let find_implementations_action _cfg ~workspace input =
  match first_string [ "symbol"; "name"; "query" ] input with
  | None -> Error "sa_vm_run find_implementations: missing symbol"
  | Some symbol ->
      let dir =
        Option.value (first_string [ "dir"; "path" ] input) ~default:"."
      in
      let hits = ref [] in
      List.iter
        (fun (rel, full) ->
          try
            let source = read_whole full in
            let engine, _, _, ast = outline_of_source rel source in
            match ast with
            | None -> ()
            | Some root ->
                let rec visit (node : Savm_treesitter.node) =
                  let header =
                    truncate_signature
                      (Savm_treesitter.text_of source node)
                  in
                  let is_impl =
                    (node.kind = "impl_item"
                     || node.kind = "class_declaration"
                     || node.kind = "abstract_class_declaration")
                    && contains header symbol
                    && (contains header "impl"
                        || contains header "implements"
                        || contains header "extends")
                  in
                  if is_impl then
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
                      :: !hits;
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
             ("count", Json.Number (string_of_int (List.length hits)));
             ( "output",
               Json.String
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
                       hits)) );
           ])


let rec execute cfg ~workspace input =
  (* parallel batch: array, or JSON string of an array *)
  let parallel =
    match get "parallel" input with
    | Some (Json.Array items) -> Some items
    | Some (Json.String text) -> (
        match Json.parse text with
        | Ok (Json.Array items) -> Some items
        | _ -> None)
    | _ -> None
  in
  match parallel with
  | Some items when sniff_action input = "" ->
      if List.length items > 32 then
        Error "sa_vm_run: parallel batch exceeds 32 tasks"
      else
        let results =
          List.map
            (fun item ->
              match execute cfg ~workspace item with
              | Ok json -> json
              | Error message ->
                  Json.Object
                    [
                      ("ok", Json.Bool false);
                      ("action", Json.String (sniff_action item));
                      ("error", Json.String message);
                    ])
            items
        in
        Ok
          (result_json ~action:"parallel"
             [
               ("results", Json.Array results);
               ( "output",
                 Json.String
                   (Printf.sprintf "%d parallel task(s) executed"
                      (List.length items)) );
             ])
  | _ -> (
      let action = sniff_action input in
      match action with
      | "" ->
          Error
            ("sa_vm_run: missing action (batch 1 actions: "
            ^ String.concat ", " batch1_actions
            ^ "; SLA source execution is not implemented yet)")
      | "read_file" | "read_lines" | "read_file_tail" ->
          read_action cfg ~workspace input action
      | "read_many" | "read_files" ->
          let paths =
            match get "paths" input with
            | Some (Json.Array _) -> get_strings "paths" input
            | _ -> (
                match get "files" input with
                | Some (Json.Array _) -> get_strings "files" input
                | _ ->
                    Option.to_list (get_string "path" input))
          in
          if paths = [] then Error "sa_vm_run read_many: missing paths"
          else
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
                  | Error message ->
                      Json.Object
                        [
                          ("ok", Json.Bool false);
                          ("path", Json.String path);
                          ("error", Json.String message);
                        ])
                paths
            in
            Ok
              (result_json ~action:"read_many"
                 [
                   ("results", Json.Array results);
                   ( "output",
                     Json.String
                       (String.concat "\n"
                          (List.filter_map
                             (fun json -> get_string "output" json)
                             results)) );
                 ])
      | "list_dir" -> list_dir_action cfg ~workspace input
      | "find_files" -> find_files_action cfg ~workspace input
      | "grep_search" -> grep_action cfg ~workspace input
      | "file_info" -> file_info_action cfg ~workspace input
      | "count_lines" -> (
          match first_string [ "path"; "file" ] input with
          | None -> Error "sa_vm_run count_lines: missing path"
          | Some path -> (
              match check_read cfg ~workspace path with
              | Error e -> Error e
              | Ok () -> (
                  try
                    let n =
                      List.length
                        (split_lines
                           (read_whole (absolutize ~workspace path)))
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
                  with Sys_error message ->
                    Error ("sa_vm_run: " ^ message))))
      | "exists" -> (
          match first_string [ "path"; "file" ] input with
          | None -> Error "sa_vm_run exists: missing path"
          | Some path ->
              let exists =
                Sys.file_exists (absolutize ~workspace path)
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
      | "apply_patch" -> patch_action cfg ~workspace input
      | "copy_file" -> copy_move_action cfg ~workspace input "copy_file"
      | "move_file" -> copy_move_action cfg ~workspace input "move_file"
      | "delete_file" | "safe_delete" -> delete_action cfg ~workspace input
      | "ensure_dir" | "mkdir" -> ensure_dir_action cfg ~workspace input
      | "run_host" -> run_host_action cfg ~workspace input
      | "http_fetch" -> http_fetch_action cfg ~workspace input
      | ("git_status" | "git_diff" | "git_log") as action ->
          git_action cfg ~workspace input action
      | "file_outline" -> file_outline_action cfg ~workspace input
      | "find_definition" -> find_definition_action cfg ~workspace input
      | "find_references" -> find_references_action cfg ~workspace input
      | "workspace_outline" | "repo_map" ->
          workspace_outline_action cfg ~workspace input
      | "find_implementations" ->
          find_implementations_action cfg ~workspace input
      | other ->
          Error
            (Printf.sprintf
               "sa_vm_run: action '%s' is not implemented in the OCaml \
                cxu-savmtool batch 1 (implemented: %s). No fake \
                success: use a native tool if its category is not \
                replaced, or wait for a later batch."
               other (String.concat ", " batch1_actions)))

