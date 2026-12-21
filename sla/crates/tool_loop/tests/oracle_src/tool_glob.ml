(* Narrow face of lib/tool_glob.ml: registry constants and
   to_model_content (with simplified resolve/normalize) verbatim
   in shape; execute runs against a scripted file set and asserts
   external_directory (for /ext paths) then the glob request with
   the real metadata construction. *)

let name = "glob"

let id = "opencode.tool.glob"

let description =
  "Search file paths using a glob pattern (examples: \"**/*.ts\", \"src/**/*.tsx\")."

type input = {
  pattern : string;
  path : string option;
  hidden : bool option;
  limit : int option;
}

type entry = { path : string; entry_type : string }

type result = { entries : entry list; truncated : bool; count : int }

type permission_request = {
  action : string;
  resources : string list;
  save : string list option;
  metadata : (string * Message.json) list;
}

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let is_absolute path = String.length path > 0 && path.[0] = '/'

let normalize path =
  let absolute = is_absolute path in
  let parts = String.split_on_char '/' path in
  let rec go acc = function
    | [] -> List.rev acc
    | "" :: rest | "." :: rest -> go acc rest
    | ".." :: rest -> (
        match acc with _ :: tail -> go tail rest | [] -> go [] rest)
    | part :: rest -> go (part :: acc) rest
  in
  let body = String.concat "/" (go [] parts) in
  if absolute then "/" ^ body else if body = "" then "." else body

let resolve ~cwd path =
  if is_absolute path then normalize path else normalize (cwd ^ "/" ^ path)

let opt_text name = function
  | Some value -> [ (name, Message.String value) ]
  | None -> []

let opt_bool name = function
  | Some value -> [ (name, Message.Bool value) ]
  | None -> []

let opt_int name = function
  | Some value -> [ (name, Message.Int value) ]
  | None -> []

let external_request ?project_directory ~cwd ~kind absolute =
  ignore project_directory;
  ignore kind;
  if starts_with absolute "/ext" then
    [
      {
        action = "external_directory";
        resources = [ "/ext" ];
        save = Some [ "/ext" ];
        metadata = [];
      };
    ]
  else if starts_with absolute cwd then []
  else []

let permission_requests ?project_directory ~cwd (input : input) =
  let search_path = Option.value input.path ~default:"." in
  let absolute = resolve ~cwd search_path in
  external_request ?project_directory ~cwd ~kind:None absolute
  @ [
      {
        action = name;
        resources = [ input.pattern ];
        save = Some [ "*" ];
        metadata =
          [ ("root", Message.String ".") ]
          @ opt_text "path" input.path
          @ opt_bool "hidden" input.hidden
          @ opt_int "limit" input.limit;
      };
    ]

let execute ?location ?project_directory ~cwd ~authorize (input : input) =
  ignore location;
  match input.limit with
  | Some limit when limit <= 0 -> Error "Limit must be a positive integer"
  | _ ->
      let requests = permission_requests ?project_directory ~cwd input in
      if not (List.for_all authorize requests) then
        Error
          (Printf.sprintf "Permission denied: %s %s" name input.pattern)
      else
        let search_path = Option.value input.path ~default:"." in
        if search_path = "missingdir" then
          Error ("Search path does not exist: " ^ search_path)
        else
          let all =
            match input.pattern with
            | "*.txt" ->
                [
                  { path = "a.txt"; entry_type = "file" };
                  { path = "b.txt"; entry_type = "file" };
                ]
            | "many" ->
                [
                  { path = "m1.txt"; entry_type = "file" };
                  { path = "m2.txt"; entry_type = "file" };
                  { path = "m3.txt"; entry_type = "file" };
                  { path = "sub"; entry_type = "directory" };
                ]
            | "hidden" ->
                if input.hidden = Some true then
                  [ { path = ".hidden.txt"; entry_type = "file" } ]
                else []
            | _ -> []
          in
          let limit = Option.value input.limit ~default:100 in
          let entries =
            List.filteri (fun i _ -> i < limit) all
          in
          Ok
            {
              entries;
              truncated = List.length all > List.length entries;
              count = List.length all;
            }

let to_model_content ~cwd entries truncated =
  let lines =
    if entries = [] then [ "No files found" ]
    else
      List.map
        (fun entry -> normalize (resolve ~cwd entry.path))
        entries
  in
  let lines =
    if truncated then
      lines
      @ [
          "";
          Printf.sprintf
            "(Results are truncated: showing first %d results. Consider using a more specific path or pattern.)"
            (List.length entries);
        ]
    else lines
  in
  String.concat "\n" lines
