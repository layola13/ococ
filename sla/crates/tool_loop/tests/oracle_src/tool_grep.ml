(* Narrow face of lib/tool_grep.ml: registry constants and the
   permission-request metadata construction verbatim in shape;
   execute runs against a scripted corpus. *)

let name = "grep"

let id = "opencode.tool.grep"

let description =
  "Search file contents using ripgrep's regular expression syntax or literal text matching. Use it to locate specific code, symbols, or text patterns, and narrow searches with `path` or `include`. Returns matching file paths, line numbers, and line previews."

type input = {
  pattern : string;
  path : string option;
  include_ : string option;
  literal : bool option;
  case_sensitive : bool option;
  limit : int option;
}

type submatch = { text : string; start : int; end_ : int }

type match_ = {
  entry_path : string;
  entry_type : string;
  line : int;
  offset : int;
  text : string;
  submatches : submatch list;
}

type result = {
  matches : match_ list;
  truncated : bool;
  count : int;
  content : string;
}

type permission_request = Tool_glob.permission_request

let permission_requests ?project_directory ~cwd (input : input) =
  let search_path = Option.value input.path ~default:"." in
  let absolute = Tool_glob.resolve ~cwd search_path in
  Tool_glob.external_request ?project_directory ~cwd ~kind:None absolute
  @ [
      {
        Tool_glob.action = name;
        resources = [ input.pattern ];
        save = Some [ "*" ];
        metadata =
          [ ("root", Message.String ".") ]
          @ Tool_glob.opt_text "path" input.path
          @ Tool_glob.opt_text "include" input.include_
          @ Tool_glob.opt_bool "literal" input.literal
          @ Tool_glob.opt_bool "caseSensitive" input.case_sensitive
          @ Tool_glob.opt_int "limit" input.limit;
      };
    ]

let content_of matches truncated =
  match matches with
  | [] -> "No matches found"
  | _ ->
      let lines =
        List.map
          (fun (m : match_) ->
            Printf.sprintf "%s:%d: %s" m.entry_path m.line m.text)
          matches
      in
      String.concat "\n"
        (lines
        @
        if truncated then
          [
            "";
            Printf.sprintf
              "(Results are truncated: showing first %d results. Consider using a more specific path or pattern.)"
              (List.length matches);
          ]
        else [])

let execute ?max_bytes ?location ?project_directory ~cwd ~authorize
    (input : input) =
  ignore max_bytes;
  ignore location;
  if input.pattern = "" then Error "Pattern must not be empty"
  else
    match input.limit with
    | Some limit when limit <= 0 -> Error "Limit must be a positive integer"
    | _ ->
        let requests = permission_requests ?project_directory ~cwd input in
        if not (List.for_all authorize requests) then
          Error (Printf.sprintf "Permission denied: %s %s" name input.pattern)
        else
          let search_path = Option.value input.path ~default:"." in
          if search_path = "missingdir" then
            Error ("Search path does not exist: " ^ search_path)
          else if input.pattern = "[bad" then
            Error "Invalid regular expression: [bad"
          else
            let all =
              match input.pattern with
              | "needle" ->
                  [
                    {
                      entry_path = "a.txt";
                      entry_type = "file";
                      line = 1;
                      offset = 6;
                      text = "hello needle";
                      submatches =
                        [ { text = "needle"; start = 6; end_ = 12 } ];
                    };
                    {
                      entry_path = "b.txt";
                      entry_type = "file";
                      line = 3;
                      offset = 0;
                      text = "needle again needle";
                      submatches =
                        [
                          { text = "needle"; start = 0; end_ = 6 };
                          { text = "needle"; start = 13; end_ = 19 };
                        ];
                    };
                  ]
              | "Case" ->
                  if input.case_sensitive = Some true then
                    [
                      {
                        entry_path = "c.txt";
                        entry_type = "file";
                        line = 1;
                        offset = 0;
                        text = "Case here";
                        submatches = [ { text = "Case"; start = 0; end_ = 4 } ];
                      };
                    ]
                  else
                    [
                      {
                        entry_path = "c.txt";
                        entry_type = "file";
                        line = 1;
                        offset = 0;
                        text = "Case here";
                        submatches = [ { text = "Case"; start = 0; end_ = 4 } ];
                      };
                      {
                        entry_path = "c.txt";
                        entry_type = "file";
                        line = 2;
                        offset = 0;
                        text = "case there";
                        submatches = [ { text = "case"; start = 0; end_ = 4 } ];
                      };
                    ]
              | _ -> []
            in
            let limit = Option.value input.limit ~default:100 in
            let matches = List.filteri (fun i _ -> i < limit) all in
            let truncated = List.length all > List.length matches in
            Ok
              {
                matches;
                truncated;
                count = List.length all;
                content = content_of matches truncated;
              }
