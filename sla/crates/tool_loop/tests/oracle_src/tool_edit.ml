(* Narrow face of lib/tool_edit.ml: registry constants, status
   wording and the edit/write refusal wordings verbatim; execute
   runs against a scripted file set (a.txt, b.txt with two "one"
   lines, dir, /ext paths) with exact-match replacement, a simplified
   prefix/suffix file_diff, and the already-applied miss hint. *)

type status = Added | Deleted | Modified

let status_to_string = function
  | Added -> "added"
  | Deleted -> "deleted"
  | Modified -> "modified"

type file_diff = {
  file : string;
  patch : string;
  additions : int;
  deletions : int;
  status : status;
}

type permission_request = {
  action : string;
  resources : string list;
  save : string list;
  files : file_diff list option;
  metadata : (string * string) list option;
}

let lines_of text =
  if text = "" then []
  else
    let parts = String.split_on_char '\n' text in
    match List.rev parts with
    | "" :: rest -> List.rev rest
    | _ -> parts

let file_diff ?(status = Modified) file before after =
  let old_lines = lines_of before in
  let new_lines = lines_of after in
  let rec common_prefix a b =
    match (a, b) with
    | x :: xs, y :: ys when x = y -> 1 + common_prefix xs ys
    | _ -> 0
  in
  let prefix = common_prefix old_lines new_lines in
  let drop n l = List.filteri (fun i _ -> i >= n) l in
  let old_rest = drop prefix old_lines in
  let new_rest = drop prefix new_lines in
  let rec common_suffix a b =
    match (List.rev a, List.rev b) with
    | x :: xs, y :: ys when x = y -> 1 + common_suffix (List.rev xs) (List.rev ys)
    | _ -> 0
  in
  let suffix =
    min (common_suffix old_rest new_rest)
      (min (List.length old_rest) (List.length new_rest))
  in
  let take n l = List.filteri (fun i _ -> i < n) l in
  let old_mid = take (List.length old_rest - suffix) old_rest in
  let new_mid = take (List.length new_rest - suffix) new_rest in
  let patch =
    String.concat ""
      (List.map (fun l -> "- " ^ l ^ "\n") old_mid
      @ List.map (fun l -> "+ " ^ l ^ "\n") new_mid)
  in
  {
    file;
    patch;
    additions = List.length new_mid;
    deletions = List.length old_mid;
    status;
  }

type target = { absolute : string; resource : string; external_ : bool }

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let resolve_target ~cwd ?project_directory ?home path =
  ignore project_directory;
  ignore home;
  let absolute =
    if starts_with path "/" then path else cwd ^ "/" ^ path
  in
  { absolute; resource = path; external_ = starts_with path "/ext/" }

let external_request ?metadata target =
  if target.external_ then
    Some
      {
        action = "external_directory";
        resources = [ "/ext" ];
        save = [ "/ext" ];
        files = None;
        metadata;
      }
  else None

let edit_request target preview =
  {
    action = "edit";
    resources = [ target.resource ];
    save = [ "*" ];
    files = Option.map (fun diff -> [ diff ]) preview;
    metadata = None;
  }

let permission_requests ~cwd path preview =
  let target = resolve_target ~cwd path in
  (match external_request target with Some r -> [ r ] | None -> [])
  @ [ edit_request target preview ]

let denied request = Error ("Permission denied: " ^ request.action)

(* scripted file set *)
let scripted_files =
  [
    ("a.txt", "hello needle\nsecond\n");
    ("b.txt", "one\none\n");
    ("/ext/a.txt", "hello needle\nsecond\n");
  ]

let scripted_dirs = [ "dir"; "/ext/dir" ]

let find_occurrences source needle =
  let n = String.length source and m = String.length needle in
  let rec go i acc =
    if m = 0 || i + m > n then List.rev acc
    else if String.sub source i m = needle then go (i + m) (i :: acc)
    else go (i + 1) acc
  in
  go 0 []

let replace_at source starts old_string new_string =
  let buf = Buffer.create (String.length source) in
  let cursor = ref 0 in
  List.iter
    (fun start ->
      Buffer.add_substring buf source !cursor (start - !cursor);
      Buffer.add_string buf new_string;
      cursor := start + String.length old_string)
    starts;
  Buffer.add_substring buf source !cursor (String.length source - !cursor);
  Buffer.contents buf

let strip_cr s =
  let buf = Buffer.create (String.length s) in
  String.iter (fun c -> if c <> '\r' then Buffer.add_char buf c) s;
  Buffer.contents buf

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    if i + n > h then false
    else if String.sub haystack i n = needle then true
    else go (i + 1)
  in
  n = 0 || go 0

let miss_hint source _old_string new_string =
  let view = strip_cr source in
  let replacement = strip_cr new_string in
  let trimmed = String.trim replacement in
  if String.length trimmed >= 20 && contains view trimmed then
    Some "newString is already in the file, so this edit may already be applied."
  else None

module Edit = struct
  let name = "edit"

  let id = "opencode.tool.edit"

  let permission_action = "edit"

  let codemode_description =
    "Edit a file by replacing `oldString` with `newString` (must differ). Preserve exact indentation without line-number prefixes. Use `\\n` for line breaks; existing LF/CRLF endings are preserved unless `oldString` and `newString` differ only in `\\r`. `oldString` must match once unless `replaceAll` is true; add context to disambiguate."

  let description =
    "Edit the contents of a file by finding and replacing exact text. When editing text from Read output, preserve the exact indentation (tabs or spaces) and omit the line-number prefix, such as `1: `. Never include the prefix in oldString or newString. Write line breaks as \\n; the file's existing CRLF or LF line endings are matched and preserved. To change line endings themselves, make oldString and newString differ only in \\r; that edit applies to the exact bytes. If there is no exact match, the edit retries while ignoring typographic quote, dash, and space variants, then trailing whitespace on each line. The edit fails if oldString is not found. By default, oldString must identify a UNIQUE location. Multiple matches FAIL unless replaceAll is true. Add more surrounding context to disambiguate, or set replaceAll to true to replace every occurrence. Use replaceAll when the change should apply to every occurrence, such as renaming a variable."

  type input = {
    path : string;
    old_string : string;
    new_string : string;
    replace_all : bool;
  }

  type result = {
    output : string;
    resource : string;
    replacements : int;
    diff : file_diff;
  }

  let permission_requests ~cwd (input : input) =
    permission_requests ~cwd input.path None

  let execute ~cwd ~authorize ?(allows_read = false)
      ?(format_file = fun _ -> false) (input : input) =
    if input.old_string = input.new_string then
      Error "No changes to apply: oldString and newString are identical."
    else if input.old_string = "" then
      Error "oldString must not be empty. Use write to create or overwrite a file."
    else
      let target = resolve_target ~cwd input.path in
      let external_ok =
        match external_request target with
        | None -> Ok ()
        | Some request -> if authorize request then Ok () else denied request
      in
      match external_ok with
      | Error message -> Error message
      | Ok () -> (
          let read_result =
            if List.mem input.path scripted_dirs then
              Error ("Path is a directory, not a file: " ^ input.path)
            else
              match List.assoc_opt input.path scripted_files with
              | None -> Error ("File not found: " ^ input.path)
              | Some source -> Ok source
          in
          match read_result with
          | Error message -> Error message
          | Ok source -> (
              let endings_only =
                strip_cr input.old_string = strip_cr input.new_string
              in
              let matches = find_occurrences source input.old_string in
              let replacements = List.length matches in
              let selected =
                if input.replace_all then matches
                else match matches with first :: _ -> [ first ] | [] -> []
              in
              let replaced =
                replace_at source selected input.old_string input.new_string
              in
              let preview =
                if replacements > 0 && (replacements = 1 || input.replace_all)
                then Some (file_diff target.resource source replaced)
                else None
              in
              let request = edit_request target preview in
              if not (authorize request) then denied request
              else if replacements = 0 then
                let hint =
                  if allows_read then
                    miss_hint source input.old_string input.new_string
                  else None
                in
                Error
                  (Printf.sprintf
                     "Could not find oldString in %s. It must match exactly, including whitespace and indentation.%s"
                     input.path
                     (match hint with
                      | Some hint -> "\n\n" ^ hint
                      | None -> ""))
              else if replacements > 1 && not input.replace_all then
                Error
                  (Printf.sprintf
                     "Found %d matches for oldString, but expected exactly one. Add more surrounding context to make oldString unique, or set replaceAll to true to replace every occurrence."
                     replacements)
              else if replaced = source then
                Error
                  (if endings_only then
                     Printf.sprintf
                       "No changes to apply: %s already has those line endings."
                       input.path
                   else
                     Printf.sprintf
                       "No changes to apply: the edit leaves %s unchanged. Line endings follow the file; to change them, write \\r explicitly in oldString or newString."
                       input.path)
              else
                let _formatted = format_file target.absolute in
                let diff =
                  match preview with
                  | Some diff -> diff
                  | None -> file_diff target.resource source replaced
                in
                Ok
                  {
                    output =
                      Printf.sprintf "Edited %s (%d replacement%s)"
                        target.resource replacements
                        (if replacements = 1 then "" else "s");
                    resource = target.resource;
                    replacements;
                    diff;
                  }))
end

module Write = struct
  let name = "write"

  let id = "opencode.tool.write"

  let permission_action = "edit"

  let codemode_description =
    "Create a new file or overwrite an existing file on the local filesystem, creating missing parent directories automatically. Prefer `edit` for partial changes to existing files."

  let description =
    "Writes a file to the local filesystem, overwriting if one exists.\n\nMissing parent directories are created automatically.\n\nUse this tool to create new files or overwrite existing files. For partial changes, use the edit tool instead."

  type input = { path : string; content : string }

  type result = {
    output : string;
    resource : string;
    existed : bool;
    diff : file_diff;
  }

  let permission_requests ~cwd (input : input) =
    permission_requests ~cwd input.path None

  let execute ~cwd ~authorize ?(format_file = fun _ -> false)
      (input : input) =
    let target = resolve_target ~cwd input.path in
    let external_ok =
      match external_request target with
      | None -> Ok ()
      | Some request -> if authorize request then Ok () else denied request
    in
    match external_ok with
    | Error message -> Error message
    | Ok () -> (
        if List.mem input.path scripted_dirs then
          Error ("Unable to write " ^ input.path)
        else
          let current = List.assoc_opt input.path scripted_files in
          let diff =
            file_diff
              ~status:(match current with Some _ -> Modified | None -> Added)
              target.resource
              (Option.value current ~default:"")
              input.content
          in
          let request = edit_request target (Some diff) in
          if not (authorize request) then denied request
          else
            let _formatted = format_file target.absolute in
            let existed = current <> None in
            Ok
              {
                output =
                  Printf.sprintf "%s file successfully: %s"
                    (if existed then "Wrote" else "Created")
                    target.resource;
                resource = target.resource;
                existed;
                diff;
              })
end
