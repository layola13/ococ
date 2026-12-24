(* cxu-explorer core: workspace file tree / search / mutations /
   open-edit-save, mirroring codex-react-ui (cxu) WorkspaceExplorerPanel
   + useWorkspaceFileMutations semantics:
   - entries sorted directories first, then name (localeCompare)
   - hidden = name starts with "."; hidden toggle off by default
   - search matches path substring (case-insensitive), max 100 results
     (cxu searches loaded directories only; here the walk covers the
     workspace, capped, which is a superset with the same shape)
   - create file opens it; create folder expands parent + new folder
   - rename (F2) / delete (confirm, cannot be undone) / copy+paste /
     move; invalid names (empty, ".", "..", containing "..") rejected
   - editor tabs with dirty dot, Saved/Unsaved + line count + language
   All paths are confined to the workspace root (cwd, or
   CXU_EXPLORER_ROOT): escapes via ".." or absolute paths outside the
   root are rejected. No hooks anywhere: this plugin never touches
   the system prompt or tool descriptions. *)

type entry = { name : string; rel : string; is_dir : bool }

let root () =
  match Sys.getenv_opt "CXU_EXPLORER_ROOT" with
  | Some dir when String.trim dir <> "" -> String.trim dir
  | _ -> Sys.getcwd ()

let is_hidden_name name = String.length name > 0 && name.[0] = '.'

let split_path path =
  String.split_on_char '/' path
  |> List.concat_map (String.split_on_char '\\')
  |> List.filter (fun part -> part <> "" && part <> ".")

(* Lexically resolve [path] against the root; returns the
   root-relative path ("" = root) or an error. *)
let resolve_rel path =
  let path = String.trim path in
  let root = root () in
  let rel_parts =
    if path = "" || path = "." then Ok []
    else if Filename.is_relative path then Ok (split_path path)
    else
      (* absolute: must be the root or under it *)
      let root_parts = split_path root in
      let parts = split_path path in
      let rec strip prefix parts =
        match (prefix, parts) with
        | [], rest -> Some rest
        | p :: prefix, x :: rest when p = x -> strip prefix rest
        | _ -> None
      in
      (match strip root_parts parts with
       | Some rest -> Ok rest
       | None -> Error ("path escapes workspace root: " ^ path))
  in
  match rel_parts with
  | Error _ as error -> error
  | Ok parts ->
      let rec fold acc = function
        | [] -> Ok (List.rev acc)
        | ".." :: rest -> (
            match acc with
            | [] -> Error ("path escapes workspace root: " ^ path)
            | _ :: acc -> fold acc rest)
        | part :: rest -> fold (part :: acc) rest
      in
      (match fold [] parts with
       | Ok parts -> Ok (String.concat "/" parts)
       | Error _ as error -> error)

let abs_of_rel rel =
  if rel = "" then root () else Filename.concat (root ()) rel

let rel_of_abs abs =
  match resolve_rel abs with Ok rel -> rel | Error _ -> abs

let parent_rel rel =
  match String.rindex_opt rel '/' with
  | Some index -> String.sub rel 0 index
  | None -> ""

let base_name rel =
  match String.rindex_opt rel '/' with
  | Some index -> String.sub rel (index + 1) (String.length rel - index - 1)
  | None -> if rel = "" then Filename.basename (root ()) else rel

(* [rel] is [ancestor] itself or lives underneath it. The root
   ("") is an ancestor of everything. *)
let is_same_or_descendant ~ancestor rel =
  ancestor = "" || rel = ancestor
  || (String.length rel > String.length ancestor
     && String.sub rel 0 (String.length ancestor + 1) = ancestor ^ "/")

(* Copy/move/rename must never target the source itself or a
   directory inside it: copying a tree into its own subtree
   recurses without bound, and renaming a directory into itself
   is meaningless. *)
let check_not_into_self rel destination =
  if rel <> "" && is_same_or_descendant ~ancestor:rel destination then
    Error
      (Printf.sprintf "cannot copy or move %s into itself or its subtree (%s)"
         rel destination)
  else Ok ()

let compare_entries a b =
  if a.is_dir <> b.is_dir then if a.is_dir then -1 else 1
  else
    String.compare
      (String.lowercase_ascii a.name)
      (String.lowercase_ascii b.name)

let list_dir ~hidden rel =
  let abs = abs_of_rel rel in
  match Sys.readdir abs with
  | exception Sys_error message -> Error message
  | names ->
      let entries =
        Array.to_list names
        |> List.filter (fun name -> hidden || not (is_hidden_name name))
        |> List.map (fun name ->
               let child_rel = if rel = "" then name else rel ^ "/" ^ name in
               let is_dir =
                 try Sys.is_directory (Filename.concat abs name)
                 with Sys_error _ -> false
               in
               { name; rel = child_rel; is_dir })
        |> List.sort compare_entries
      in
      Ok entries

let tree_lines ~hidden ~max_depth rel =
  let lines = ref [] in
  let count = ref 0 in
  let rec walk depth rel =
    if depth > max_depth || !count >= 500 then ()
    else
      match list_dir ~hidden rel with
      | Error message ->
          lines := (String.make (depth * 2) ' ' ^ "! " ^ message) :: !lines
      | Ok [] ->
          lines :=
            (String.make (depth * 2) ' ' ^ "This folder is empty.") :: !lines
      | Ok entries ->
          List.iter
            (fun entry ->
              if !count < 500 then begin
                incr count;
                let marker =
                  if entry.is_dir then "▸ " else "  "
                in
                lines :=
                  (String.make (depth * 2) ' ' ^ marker ^ entry.name
                  ^ if entry.is_dir then "/" else "")
                  :: !lines;
                if entry.is_dir then walk (depth + 1) entry.rel
              end)
            entries
  in
  walk 0 rel;
  List.rev !lines

let contains_substring haystack needle =
  let haystack = String.lowercase_ascii haystack in
  let needle = String.lowercase_ascii needle in
  let hlen = String.length haystack and nlen = String.length needle in
  if nlen = 0 then true
  else
    let rec go i =
      if i + nlen > hlen then false
      else if String.sub haystack i nlen = needle then true
      else go (i + 1)
    in
    go 0

(* cxu: searchResults over loaded entries, path includes query,
   hidden filtered, compareEntries sort, slice 100. The .git
   directory is never walked (its internals are not workspace
   files and would swamp the result cap). Truncation (result
   cap or walk cap) is reported as a note, never silent. *)
let search_with_status ~hidden query =
  let query = String.trim query in
  if query = "" then Ok ([], None)
  else
    let results = ref [] in
    let visited = ref 0 in
    let walk_capped = ref false in
    let rec walk rel =
      if !visited >= 20000 then walk_capped := true
      else
        match list_dir ~hidden rel with
        | Error _ -> ()
        | Ok entries ->
            List.iter
              (fun entry ->
                if entry.name = ".git" then ()
                else begin
                  incr visited;
                  if contains_substring entry.rel query then
                    results := entry :: !results;
                  if entry.is_dir then walk entry.rel
                end)
              entries
    in
    walk "";
    let sorted = List.sort compare_entries !results in
    let total = List.length sorted in
    let note =
      if total > 100 then
        Some
          (Printf.sprintf
             "... search truncated: showing first 100 of %d matches \
              (refine the query)"
             total)
      else if !walk_capped then
        Some
          "... search truncated: workspace walk limit reached \
           (refine the query)"
      else None
    in
    Ok (List.filteri (fun i _ -> i < 100) sorted, note)

let search ~hidden query =
  match search_with_status ~hidden query with
  | Ok (results, _) -> Ok results
  | Error _ as error -> error

let language_of_path path =
  let extension =
    match String.rindex_opt path '.' with
    | Some index ->
        String.lowercase_ascii
          (String.sub path (index + 1) (String.length path - index - 1))
    | None -> ""
  in
  match extension with
  | "ts" | "tsx" -> "TypeScript"
  | "js" | "jsx" | "mjs" | "cjs" -> "JavaScript"
  | "json" -> "JSON"
  | "md" -> "Markdown"
  | "css" -> "CSS"
  | "html" -> "HTML"
  | "yml" | "yaml" -> "YAML"
  | "toml" -> "TOML"
  | "sh" -> "Shell"
  | "py" -> "Python"
  | "rs" -> "Rust"
  | "go" -> "Go"
  | "java" -> "Java"
  | "xml" -> "XML"
  | "ml" | "mli" -> "OCaml"
  | _ -> "Plain Text"

let max_file_bytes = 8 * 1024 * 1024

(* Internal read distinguishing binary content, so the editor
   path can refuse it while the preview path shows a hint line
   instead of an error. *)
let read_file_raw rel =
  let abs = abs_of_rel rel in
  try
    let lstat = Unix.lstat abs in
    let stat =
      if lstat.Unix.st_kind = Unix.S_LNK then Unix.stat abs else lstat
    in
    match stat.Unix.st_kind with
    | Unix.S_DIR -> Error (`Message ("is a directory: " ^ rel))
    | Unix.S_REG ->
        if stat.Unix.st_size > max_file_bytes then
          Error
            (`Message
               (Printf.sprintf
                  "file too large to edit (%d bytes, limit %d): %s"
                  stat.Unix.st_size max_file_bytes rel))
        else
          let channel = open_in_bin abs in
          let content =
            Fun.protect
              ~finally:(fun () -> close_in_noerr channel)
              (fun () ->
                (* read to EOF in chunks: the file may shrink or
                   grow after stat, and the cap is enforced on
                   bytes actually read *)
                let buffer = Buffer.create 65536 in
                let chunk = Bytes.create 65536 in
                let rec loop () =
                  let count = input channel chunk 0 (Bytes.length chunk) in
                  if count = 0 then Buffer.contents buffer
                  else begin
                    Buffer.add_subbytes buffer chunk 0 count;
                    if Buffer.length buffer > max_file_bytes then
                      raise
                        (Failure
                           (Printf.sprintf
                              "file too large to edit (over %d bytes): %s"
                              max_file_bytes rel));
                    loop ()
                  end
                in
                loop ())
          in
          if String.contains content '\000' then
            Error (`Binary stat.Unix.st_size)
          else Ok content
    | Unix.S_FIFO ->
        Error (`Message ("not a regular file (FIFO): " ^ rel))
    | _ -> Error (`Message ("not a regular file: " ^ rel))
  with
  | Failure message -> Error (`Message message)
  | Sys_error message -> Error (`Message message)
  | Unix.Unix_error (error, _, _) -> Error (`Message (Unix.error_message error))

let read_file rel =
  match read_file_raw rel with
  | Ok content -> Ok content
  | Error (`Binary _) -> Error ("binary file, not editable: " ^ rel)
  | Error (`Message message) -> Error message

(* Preview lines for cxu-explorer-open: binary content is a
   hint line, not an error; output is capped at 200 lines with
   an explicit truncation line. *)
let preview_lines rel =
  match read_file_raw rel with
  | Error (`Binary size) ->
      Ok
        [
          Printf.sprintf "%s · Binary file (%d bytes) — preview not shown"
            rel size;
        ]
  | Error (`Message message) -> Error message
  | Ok content ->
      let lines = String.split_on_char '\n' content in
      let total = List.length lines in
      Ok
        ((Printf.sprintf "%s · Saved · %d lines · %s" rel total
            (language_of_path rel))
         :: List.mapi
              (fun i line -> Printf.sprintf "%4d %s" (i + 1) line)
              (List.filteri (fun i _ -> i < 200) lines)
         @
         if total > 200 then
           [
             Printf.sprintf
               "... truncated: showing first 200 of %d lines" total;
           ]
         else [])

(* Follow a symlink chain to the file a save must actually
   write: renaming a temp over a symlink would replace the link
   itself with a regular file, silently breaking it. Returns the
   final target path and its mode if it already exists. *)
let resolve_write_target abs =
  let rec follow depth path =
    if depth > 40 then Error ("too many levels of symbolic links: " ^ abs)
    else
      match Unix.lstat path with
      | exception Unix.Unix_error (Unix.ENOENT, _, _) -> Ok (path, None)
      | exception Unix.Unix_error (error, _, _) ->
          Error (Unix.error_message error)
      | stat -> (
          match stat.Unix.st_kind with
          | Unix.S_LNK ->
              let target = Unix.readlink path in
              let target =
                if Filename.is_relative target then
                  Filename.concat (Filename.dirname path) target
                else target
              in
              follow (depth + 1) target
          | Unix.S_REG -> Ok (path, Some stat.Unix.st_perm)
          | Unix.S_DIR -> Error ("is a directory: " ^ path)
          | _ -> Error ("not a regular file: " ^ path))
  in
  follow 0 abs

let write_tmp_counter = ref 0

(* Atomic save: write a uniquely-named temp beside the target
   (O_EXCL, so a pre-planted temp symlink is never followed and
   concurrent saves never share a temp), copy the existing
   file's mode onto it, then rename over the target. A symlink
   target is written through to the file it points at, keeping
   the link intact. *)
let write_file rel content =
  let abs = abs_of_rel rel in
  match resolve_write_target abs with
  | Error _ as error -> error
  | Ok (target, existing_mode) ->
      let rec open_tmp attempts =
        incr write_tmp_counter;
        let tmp =
          Printf.sprintf "%s.cxu-explorer-tmp.%d.%d" target (Unix.getpid ())
            !write_tmp_counter
        in
        match
          Unix.openfile tmp
            [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ]
            0o600
        with
        | fd -> Ok (tmp, fd)
        | exception Unix.Unix_error (Unix.EEXIST, _, _) when attempts > 0 ->
            open_tmp (attempts - 1)
        | exception Unix.Unix_error (error, _, _) ->
            Error (Unix.error_message error)
      in
      (match open_tmp 100 with
       | Error _ as error -> error
       | Ok (tmp, fd) -> (
           try
             let channel = Unix.out_channel_of_descr fd in
             Fun.protect
               ~finally:(fun () -> close_out_noerr channel)
               (fun () -> output_string channel content);
             Unix.chmod tmp
               (match existing_mode with Some mode -> mode | None -> 0o644);
             Unix.rename tmp target;
             Ok ()
           with
           | Sys_error message ->
               (try Sys.remove tmp with Sys_error _ -> ());
               Error message
           | Unix.Unix_error (error, _, _) ->
               (try Sys.remove tmp with Sys_error _ -> ());
               Error (Unix.error_message error)))

let rec mkdir_p abs =
  if abs = "" || abs = "/" || Sys.file_exists abs then Ok ()
  else
    match mkdir_p (Filename.dirname abs) with
    | Error _ as error -> error
    | Ok () -> (
        try
          Unix.mkdir abs 0o755;
          Ok ()
        with Unix.Unix_error (Unix.EEXIST, _, _) -> Ok ()
        | Unix.Unix_error (error, _, _) -> Error (Unix.error_message error))

(* cxu joinChildPath: trimmed name, ".", ".." or containing ".."
   is invalid. Nested a/b names are allowed segment-wise. *)
let validate_name name =
  let name = String.trim name in
  let trimmed =
    let rec strip s =
      if s <> "" && (s.[String.length s - 1] = '/' || s.[String.length s - 1] = '\\')
      then strip (String.sub s 0 (String.length s - 1))
      else s
    in
    strip name
  in
  if trimmed = "" || trimmed = "." || trimmed = ".."
     || contains_substring trimmed ".."
  then Error ("Invalid name: " ^ name)
  else
    let segments = split_path trimmed in
    if segments = [] then Error ("Invalid name: " ^ name)
    else Ok (String.concat "/" segments)

let join_rel parent name =
  if parent = "" then name else parent ^ "/" ^ name

let create_file parent_rel name =
  match validate_name name with
  | Error _ as error -> error
  | Ok name -> (
      let rel = join_rel parent_rel name in
      let abs = abs_of_rel rel in
      if Sys.file_exists abs then Error ("already exists: " ^ rel)
      else
        match mkdir_p (Filename.dirname abs) with
        | Error _ as error -> error
        | Ok () -> (
            match write_file rel "" with
            | Ok () -> Ok rel
            | Error _ as error -> error))

let create_folder parent_rel name =
  match validate_name name with
  | Error _ as error -> error
  | Ok name -> (
      let rel = join_rel parent_rel name in
      let abs = abs_of_rel rel in
      if Sys.file_exists abs then Error ("already exists: " ^ rel)
      else
        match mkdir_p abs with
        | Ok () -> Ok rel
        | Error _ as error -> error)

let rec delete_abs abs =
  try
    (* lstat: deleting a symlink removes the link, never
       follows it into the target (web rm recursive) *)
    if (Unix.lstat abs).Unix.st_kind = Unix.S_DIR then begin
      Array.iter
        (fun name -> ignore (delete_abs (Filename.concat abs name)))
        (Sys.readdir abs);
      Unix.rmdir abs
    end
    else Sys.remove abs;
    Ok ()
  with
  | Sys_error message -> Error message
  | Unix.Unix_error (error, _, _) -> Error (Unix.error_message error)

let delete_path rel =
  if rel = "" then Error "refusing to delete the workspace root"
  else delete_abs (abs_of_rel rel)

let rename_path rel new_name =
  if rel = "" then Error "refusing to rename the workspace root"
  else
    match validate_name new_name with
    | Error _ as error -> error
    | Ok name ->
        let destination = join_rel (parent_rel rel) name in
        if destination = rel then Ok rel
        else
          match check_not_into_self rel destination with
          | Error _ as error -> error
          | Ok () ->
              if Sys.file_exists (abs_of_rel destination) then
                Error ("already exists: " ^ destination)
              else
                (* nested new names (a/b/c) create parent dirs *)
                match mkdir_p (Filename.dirname (abs_of_rel destination)) with
                | Error _ as error -> error
                | Ok () -> (
                    try
                      Unix.rename (abs_of_rel rel) (abs_of_rel destination);
                      Ok destination
                    with Unix.Unix_error (error, _, _) ->
                      Error (Unix.error_message error))

let copy_abs source destination =
  if
    destination = source
    || (String.length destination > String.length source
       && String.sub destination 0 (String.length source + 1) = source ^ "/")
  then
    Error
      (Printf.sprintf "cannot copy %s into itself or its subtree (%s)" source
         destination)
  else
    let copy_file source destination perm =
      (* O_EXCL: never write through a pre-planted destination
         symlink; chunked so large files are not loaded whole *)
      match
        Unix.openfile destination
          [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ]
          0o600
      with
      | exception Unix.Unix_error (error, _, _) ->
          Error (Unix.error_message error)
      | out_fd -> (
          try
            let channel = open_in_bin source in
            Fun.protect
              ~finally:(fun () -> close_in_noerr channel)
              (fun () ->
                let out = Unix.out_channel_of_descr out_fd in
                Fun.protect
                  ~finally:(fun () -> close_out_noerr out)
                  (fun () ->
                    let chunk = Bytes.create 65536 in
                    let rec loop () =
                      let count =
                        input channel chunk 0 (Bytes.length chunk)
                      in
                      if count > 0 then begin
                        output out chunk 0 count;
                        loop ()
                      end
                    in
                    loop ()));
            Unix.chmod destination perm;
            Ok ()
          with
          | Sys_error message ->
              (try Sys.remove destination with Sys_error _ -> ());
              Error message
          | Unix.Unix_error (error, _, _) ->
              (try Sys.remove destination with Sys_error _ -> ());
              Error (Unix.error_message error))
    in
    let rec go visited source destination =
      try
        let lstat = Unix.lstat source in
        let stat =
          if lstat.Unix.st_kind = Unix.S_LNK then Unix.stat source
          else lstat
        in
        match stat.Unix.st_kind with
        | Unix.S_DIR ->
            let real = Unix.realpath source in
            if List.mem real visited then
              Error ("symlink cycle while copying: " ^ source)
            else (
              match mkdir_p destination with
              | Error _ as error -> error
              | Ok () ->
                  let result = ref (Ok ()) in
                  Array.iter
                    (fun name ->
                      match !result with
                      | Error _ -> ()
                      | Ok () ->
                          result :=
                            go (real :: visited)
                              (Filename.concat source name)
                              (Filename.concat destination name))
                    (Sys.readdir source);
                  (match !result with
                   | Ok () ->
                       (try Unix.chmod destination stat.Unix.st_perm
                        with Unix.Unix_error _ -> ())
                   | Error _ -> ());
                  !result)
        | Unix.S_REG -> copy_file source destination stat.Unix.st_perm
        | Unix.S_FIFO -> Error ("not a regular file (FIFO): " ^ source)
        | _ -> Error ("not a regular file: " ^ source)
      with
      | Sys_error message -> Error message
      | Unix.Unix_error (error, _, _) ->
          Error (Unix.error_message error)
    in
    go [] source destination

(* cxu copy/paste: destination is the target directory; the copy
   keeps the source base name. *)
let copy_into rel destination_dir_rel =
  if rel = "" then Error "refusing to copy the workspace root"
  else
    let destination = join_rel destination_dir_rel (base_name rel) in
    if destination = rel then Error "source and destination are the same"
    else
      match check_not_into_self rel destination_dir_rel with
      | Error _ as error -> error
      | Ok () -> (
          match check_not_into_self rel destination with
          | Error _ as error -> error
          | Ok () ->
              if Sys.file_exists (abs_of_rel destination) then
                Error ("already exists: " ^ destination)
              else
                match copy_abs (abs_of_rel rel) (abs_of_rel destination) with
                | Ok () -> Ok destination
                | Error _ as error -> error)

let move_into rel destination_dir_rel =
  if rel = "" then Error "refusing to move the workspace root"
  else
    let destination = join_rel destination_dir_rel (base_name rel) in
    if destination = rel then Ok rel
    else
      match check_not_into_self rel destination_dir_rel with
      | Error _ as error -> error
      | Ok () -> (
          match check_not_into_self rel destination with
          | Error _ as error -> error
          | Ok () ->
              if Sys.file_exists (abs_of_rel destination) then
                Error ("already exists: " ^ destination)
              else
                try
                  Unix.rename (abs_of_rel rel) (abs_of_rel destination);
                  Ok destination
                with Unix.Unix_error (error, _, _) ->
                  Error (Unix.error_message error))

(* Clipboard for copy/cut + paste. A successful paste clears
   the clipboard (pasting twice must not silently duplicate);
   a failed paste keeps it so the user can retry elsewhere. *)
let clipboard : (string * bool) option ref = ref None

let set_clipboard rel ~cut = clipboard := Some (rel, cut)

let clear_clipboard () = clipboard := None

let clipboard_contents () = !clipboard

let paste_into destination_dir_rel =
  match !clipboard with
  | None -> Error "clipboard is empty: copy or cut a file first"
  | Some (source, cut) -> (
      let result =
        if cut then move_into source destination_dir_rel
        else copy_into source destination_dir_rel
      in
      match result with
      | Ok destination ->
          clipboard := None;
          Ok destination
      | Error _ as error -> error)

let help_text =
  String.concat "\n"
    [
      "cxu-explorer — workspace file tree, search and editor (cxu semantics)";
      "/cxu-explorer [path] [--hidden]   open the explorer frontend";
      "/cxu-explorer-tree [path] [--hidden]   file tree";
      "/cxu-explorer-search <query> [--hidden]   search by path (max 100)";
      "/cxu-explorer-open <path>   preview file with line numbers (200 max)";
      "/cxu-explorer-new-file <path>   create file (parent dirs created)";
      "/cxu-explorer-new-folder <path>   create folder";
      "/cxu-explorer-rename <path> <new-name>   rename (nested names ok)";
      "/cxu-explorer-delete <path> --yes   delete (cannot be undone)";
      "/cxu-explorer-copy <path> <dest-dir>   copy into directory";
      "/cxu-explorer-move <path> <dest-dir>   move into directory";
      "/cxu-explorer-paste [dest-dir]   paste clipboard here (clears it)";
      "/cxu-explorer-help   this help";
      "frontend keys: ctrl+e explorer keys on/off; j/k move; enter";
      "expand/open; h collapse; / search; . hidden; n new file;";
      "N new folder; F2 rename; D delete (confirm); y copy; p paste;";
      "m move here; r refresh; c code view; tab next editor tab;";
      "in editor: type to edit, ctrl+s save, esc back to tree.";
      "/opencode switches back, same session.";
    ]

let command_names =
  [
    ("cxu-explorer", "Open the workspace explorer");
    ("cxu-explorer-tree", "File tree");
    ("cxu-explorer-search", "Search loaded files by path");
    ("cxu-explorer-open", "Open a file");
    ("cxu-explorer-new-file", "New file");
    ("cxu-explorer-new-folder", "New folder");
    ("cxu-explorer-rename", "Rename (F2)");
    ("cxu-explorer-delete", "Delete (cannot be undone)");
    ("cxu-explorer-copy", "Copy into directory");
    ("cxu-explorer-move", "Move into directory");
    ("cxu-explorer-paste", "Paste clipboard into directory");
    ("cxu-explorer-help", "Explorer help");
  ]

let split_args input =
  String.split_on_char ' ' (String.trim input)
  |> List.filter (fun part -> part <> "")

(* Single-path commands take the whole input as the path, so
   paths containing spaces are never truncated to their first
   word; only known flag tokens are peeled off the ends. *)
let strip_token input token =
  let input = String.trim input in
  let has_prefix prefix =
    String.length input > String.length prefix
    && String.sub input 0 (String.length prefix) = prefix
  in
  let has_suffix suffix =
    String.length input > String.length suffix
    && String.sub input
         (String.length input - String.length suffix)
         (String.length suffix)
       = suffix
  in
  if input = token then ("", true)
  else if has_prefix (token ^ " ") then
    (String.trim
       (String.sub input (String.length token + 1)
          (String.length input - String.length token - 1)),
     true)
  else if has_suffix (" " ^ token) then
    (String.trim
       (String.sub input 0 (String.length input - String.length token - 1)),
     true)
  else (input, false)

let with_rel path f =
  match resolve_rel path with
  | Error _ as error -> error
  | Ok rel -> f rel

let exec name input =
  let input = String.trim input in
  let args = split_args input in
  match name with
  | "cxu-explorer" | "cxu-explorer-tree" ->
      let path, hidden = strip_token input "--hidden" in
      with_rel path (fun rel ->
          Ok
            (("Explorer · " ^ root ()
              ^ if hidden then " · Hidden on" else "")
             :: tree_lines ~hidden ~max_depth:3 rel))
  | "cxu-explorer-search" ->
      let query, hidden = strip_token input "--hidden" in
      if query = "" then Error "usage: /cxu-explorer-search <query>"
      else
        (match search_with_status ~hidden query with
         | Error _ as error -> error
         | Ok ([], _) -> Ok [ "No matching loaded files." ]
         | Ok (results, note) ->
             Ok
               (List.map
                  (fun entry ->
                    (if entry.is_dir then "▸ " else "  ") ^ entry.rel
                    ^ if entry.is_dir then "/" else "")
                  results
                @ (match note with Some note -> [ note ] | None -> [])))
  | "cxu-explorer-open" ->
      if input = "" then Error "usage: /cxu-explorer-open <path>"
      else with_rel input (fun rel -> preview_lines rel)
  | "cxu-explorer-new-file" ->
      if input = "" then Error "usage: /cxu-explorer-new-file <path>"
      else
        with_rel (parent_rel input) (fun parent ->
            match create_file parent (base_name input) with
            | Ok rel -> Ok [ "created file " ^ rel ]
            | Error _ as error -> error)
  | "cxu-explorer-new-folder" ->
      if input = "" then Error "usage: /cxu-explorer-new-folder <path>"
      else
        with_rel (parent_rel input) (fun parent ->
            match create_folder parent (base_name input) with
            | Ok rel -> Ok [ "created folder " ^ rel ]
            | Error _ as error -> error)
  | "cxu-explorer-rename" -> (
      match args with
      | [ path; new_name ] ->
          with_rel path (fun rel ->
              match rename_path rel new_name with
              | Ok destination -> Ok [ "renamed to " ^ destination ]
              | Error _ as error -> error)
      | _ -> Error "usage: /cxu-explorer-rename <path> <new-name>")
  | "cxu-explorer-delete" ->
      let path, confirmed = strip_token input "--yes" in
      if path = "" then Error "usage: /cxu-explorer-delete <path> --yes"
      else if not confirmed then
        Error
          (Printf.sprintf
             "Delete %s? This cannot be undone. Re-run with --yes." path)
      else
        with_rel path (fun rel ->
            match delete_path rel with
            | Ok () -> Ok [ "deleted " ^ rel ]
            | Error _ as error -> error)
  | "cxu-explorer-copy" -> (
      match args with
      | [ path; destination ] ->
          with_rel path (fun rel ->
              with_rel destination (fun destination_rel ->
                  match copy_into rel destination_rel with
                  | Ok copied -> Ok [ "copied to " ^ copied ]
                  | Error _ as error -> error))
      | _ -> Error "usage: /cxu-explorer-copy <path> <dest-dir>")
  | "cxu-explorer-move" -> (
      match args with
      | [ path; destination ] ->
          with_rel path (fun rel ->
              with_rel destination (fun destination_rel ->
                  match move_into rel destination_rel with
                  | Ok moved -> Ok [ "moved to " ^ moved ]
                  | Error _ as error -> error))
      | _ -> Error "usage: /cxu-explorer-move <path> <dest-dir>")
  | "cxu-explorer-paste" ->
      with_rel input (fun destination_rel ->
          match paste_into destination_rel with
          | Ok pasted -> Ok [ "pasted to " ^ pasted ]
          | Error _ as error -> error)
  | "cxu-explorer-help" -> Ok [ help_text ]
  | _ -> Error ("unknown explorer command: " ^ name)

(* argv form: two-path commands keep spaces in each path. *)
let exec_args name args =
  match (name, args) with
  | "cxu-explorer-rename", [ path; new_name ] ->
      with_rel path (fun rel ->
          match rename_path rel new_name with
          | Ok destination -> Ok [ "renamed to " ^ destination ]
          | Error _ as error -> error)
  | "cxu-explorer-copy", [ path; destination ] ->
      with_rel path (fun rel ->
          with_rel destination (fun destination_rel ->
              match copy_into rel destination_rel with
              | Ok copied -> Ok [ "copied to " ^ copied ]
              | Error _ as error -> error))
  | "cxu-explorer-move", [ path; destination ] ->
      with_rel path (fun rel ->
          with_rel destination (fun destination_rel ->
              match move_into rel destination_rel with
              | Ok moved -> Ok [ "moved to " ^ moved ]
              | Error _ as error -> error))
  | _ -> exec name (String.concat " " args)
