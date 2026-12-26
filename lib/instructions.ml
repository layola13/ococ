(* Instructions and skills discovery, mirroring opencode:
   packages/core/src/instruction-discovery.ts,
   packages/core/src/config/plugin/instruction.ts,
   packages/core/src/session/instructions.ts,
   packages/core/src/skill.ts, skill/discovery.ts, skill/instructions.ts,
   packages/core/src/config/plugin/{skill,skill-file,skill-scan}.ts,
   packages/core/src/tool/plugin/skill.ts, packages/schema/src/skill.ts.
   Watchers, remote fetching and plugin transform registration are left to
   the caller; remote instruction/skill sources take injected fetchers. *)

let join = Platform.Paths.join
let normalize = Config_discovery.normalize
let resolve = Config_discovery.resolve

let read_bytes path =
  let channel = open_in_bin path in
  let length = in_channel_length channel in
  let text = really_input_string channel length in
  close_in channel;
  text

let is_dir path = try Sys.is_directory path with Sys_error _ -> false

let contains_directory parent child =
  let parent = normalize parent and child = normalize child in
  child = parent
  || String.length child > String.length parent
     && String.sub child 0 (String.length parent + 1) = parent ^ "/"

(* --- instruction files --- *)

type file = { path : string; content : string }

(* Guidance belongs in context; a file this large is not guidance. *)
let max_bytes = 512 * 1024

type read_outcome = Found of file | Missing | Unavailable

let read_file ?(display_path = None) path =
  let display = Option.value display_path ~default:path in
  try
    let info = Unix.stat path in
    if info.Unix.st_kind <> Unix.S_REG then Missing
    else if info.Unix.st_size > max_bytes then Missing
    else
      let content = read_bytes path in
      if String.length content > max_bytes then Missing
      else Found { path = display; content }
  with
  | Unix.Unix_error
      ((Unix.ENOENT | Unix.ENOTDIR | Unix.EISDIR | Unix.EACCES | Unix.EPERM), _, _)
  | Sys_error _ ->
      Missing
  | Unix.Unix_error _ -> Unavailable

(* CLAUDE.md stands in for AGENTS.md in a directory that has none. *)
let filenames ~claude = if claude then [ "AGENTS.md"; "CLAUDE.md" ] else [ "AGENTS.md" ]

(* Directories from [start] upward, stopping inclusively at [stop]. *)
let ancestors ~start ~stop =
  let rec go dir acc =
    let dir = normalize dir in
    let acc = dir :: acc in
    if Option.map normalize stop = Some dir then List.rev acc
    else
      let parent = Filename.dirname dir in
      if parent = dir then List.rev acc else go parent acc
  in
  go start []

let read_first targets =
  let rec go = function
    | [] -> Missing
    | target :: rest -> (
        match read_file target with Missing -> go rest | outcome -> outcome)
  in
  go targets

type discovered = { files : file list; unavailable : bool }

(* Nearest directory first; per directory the first existing name wins. *)
let discover_up ~start ~stop ~names ?(exclude = []) () =
  let outcomes =
    List.map
      (fun dir ->
        read_first
          (List.filter
             (fun target -> not (List.mem target exclude))
             (List.map (join dir) names)))
      (ancestors ~start ~stop)
  in
  {
    files =
      List.filter_map (function Found file -> Some file | _ -> None) outcomes;
    unavailable = List.exists (function Unavailable -> true | _ -> false) outcomes;
  }

(* SessionInstructions.discover (local environment): after a
   successful read, walk ancestors of the target collecting the
   first instruction file per directory.  External reads are
   skipped; the walk stops exclusive of the cwd and the location
   directory (already covered by initial instructions); the
   directory holding the read file itself is skipped when that
   file is the top-priority instruction name; files already
   injected (by path, with lower-priority fallbacks in the same
   directory) are not re-read. *)
let discover_after_read ~cwd ~location ~target ~is_directory ~external_
    ~names ~already_injected =
  if external_ then []
  else
    let resolved = resolve target in
    let start = if is_directory then resolved else Filename.dirname resolved in
    let exclusive_stops = [ resolve cwd; resolve location ] in
    let is_excluded dir =
      List.exists (fun stop -> contains_directory dir stop) exclusive_stops
    in
    let rec walk dir acc =
      if is_excluded dir then List.rev acc
      else
        let parent = Filename.dirname dir in
        if parent = dir then List.rev (dir :: acc)
        else walk parent (dir :: acc)
    in
    let dirs =
      walk start []
      |> List.filter (fun dir ->
             is_directory || names = []
             || normalize (join dir (List.hd names)) <> normalize resolved)
    in
    List.filter_map
      (fun dir ->
        let injected_index =
          let rec find index = function
            | [] -> None
            | name :: rest ->
                if List.mem (join dir name) already_injected then Some index
                else find (index + 1) rest
          in
          find 0 names
        in
        let candidates =
          match injected_index with
          | None -> names
          | Some index -> List.filteri (fun i _ -> i < index) names
        in
        let targets =
          List.map (join dir) candidates
          |> List.filter (fun target ->
                 is_directory || normalize target <> normalize resolved)
        in
        match read_first targets with
        | Found file -> Some file
        | Missing | Unavailable -> None)
      dirs

(* ~/.claude/CLAUDE.md stands in for the global AGENTS.md when it is missing. *)
let global_files ~config_dir ~home ~claude =
  resolve (join config_dir "AGENTS.md")
  :: (if claude then [ resolve (join home ".claude/CLAUDE.md") ] else [])

let global_source ~config_dir ~home ~claude =
  match read_first (global_files ~config_dir ~home ~claude) with
  | Found file -> { files = [ file ]; unavailable = false }
  | Missing -> { files = []; unavailable = false }
  | Unavailable -> { files = []; unavailable = true }

let render files =
  String.concat "\n\n"
    (List.map (fun file -> "Instructions from: " ^ file.path ^ "\n" ^ file.content) files)

let removed_text = "Previously loaded instructions no longer apply."

let render_update previous current =
  let find path files = List.find_opt (fun file -> file.path = path) files in
  let removed =
    List.filter (fun file -> find file.path current = None) previous
    |> List.map (fun file ->
           "The instructions from " ^ file.path ^ " no longer apply.")
  in
  let added =
    List.filter (fun file -> find file.path previous = None) current
    |> List.map (fun file -> "New instructions apply from:\n" ^ render [ file ])
  in
  let changed =
    List.filter_map
      (fun after ->
        match find after.path previous with
        | Some before when before.content <> after.content ->
            let patch =
              (Tool_edit.file_diff after.path before.content after.content).patch
            in
            let hunk =
              match String.index_opt patch '@' with
              | Some index -> String.trim (String.sub patch index (String.length patch - index))
              | None -> String.trim patch
            in
            let diff =
              "The instructions from " ^ after.path
              ^ " changed. Here's the diff:\n```diff\n" ^ hunk ^ "\n```"
            in
            let replacement = "The instructions changed:\n" ^ render [ after ] in
            Some (if String.length diff < String.length replacement then diff else replacement)
        | _ -> None)
      current
  in
  match removed @ added @ changed with
  | [] -> None
  | parts -> Some (String.concat "\n\n" parts)

(* --- configured instruction sources (paths, globs, URLs) --- *)

(* URL.canParse with protocol http:/https: scheme is case-insensitive,
   surrounding whitespace is trimmed by the URL parser, and the
   slashes are optional (http:host/path parses). *)
let is_url source =
  let trimmed = String.trim source in
  match String.index_opt trimmed ':' with
  | Some colon when colon > 0 ->
      let scheme =
        String.lowercase_ascii (String.sub trimmed 0 colon)
      in
      (scheme = "http" || scheme = "https")
      && colon + 1 < String.length trimmed
  | _ -> false

let has_glob text =
  String.exists (fun c -> c = '*' || c = '?' || c = '[') text

(* Segment-wise glob: [*] and [?] stay within a segment, [**] crosses. *)
let segment_match pattern text =
  let lp = String.length pattern and lt = String.length text in
  let rec go pi ti =
    if pi = lp then ti = lt
    else
      match pattern.[pi] with
      | '*' ->
          let rec star k = k <= lt && (go (pi + 1) k || star (k + 1)) in
          star ti
      | '?' -> ti < lt && go (pi + 1) (ti + 1)
      | c -> ti < lt && text.[ti] = c && go (pi + 1) (ti + 1)
  in
  go 0 0

let rec path_match pattern path =
  match (pattern, path) with
  | [], [] -> true
  | "**" :: rest, _ ->
      path_match rest path
      || (match path with [] -> false | _ :: tail -> path_match pattern tail)
  | segment :: rest, part :: tail ->
      segment_match segment part && path_match rest tail
  | _ -> false

let split_path path =
  String.split_on_char '/' path |> List.filter (fun part -> part <> "")

(* All files under [base] whose path relative to [base] matches [pattern]. *)
let scan_pattern base pattern =
  let segments = split_path pattern in
  let rec literal_prefix acc = function
    | segment :: rest when not (has_glob segment) ->
        literal_prefix (segment :: acc) rest
    | rest -> (List.rev acc, rest)
  in
  let prefix, rest = literal_prefix [] segments in
  let root = List.fold_left join base prefix in
  if rest = [] then
    if Sys.file_exists root && not (is_dir root) then [ root ] else []
  else
    let found = ref [] in
    let visited = Hashtbl.create 64 in
    let rec walk depth dir relative =
      if depth <= 32 then
        let key = resolve dir in
        if not (Hashtbl.mem visited key) then begin
          Hashtbl.add visited key ();
          let entries =
            try Array.to_list (Sys.readdir dir) with Sys_error _ -> []
          in
          List.iter
            (fun name ->
              let target = join dir name in
              let relative = relative @ [ name ] in
              if is_dir target then walk (depth + 1) target relative
              else if path_match rest relative then found := target :: !found)
            entries
        end
    in
    if is_dir root then walk 0 root [];
    List.sort String.compare !found

(* Relative patterns search upward from the location to the project root;
   without project discovery they resolve against the global config dir. *)
let match_configured ~home ~start ~root ~project ~global_enabled ~config_dir
    source =
  let expanded =
    if String.length source >= 2 && String.sub source 0 2 = "~/" then
      join home (String.sub source 2 (String.length source - 2))
    else source
  in
  if String.length expanded > 0 && expanded.[0] = '/' then
    let directory = Filename.dirname expanded in
    if is_dir directory then
      scan_pattern directory (Filename.basename expanded)
    else scan_pattern "/" (String.sub expanded 1 (String.length expanded - 1))
  else if project then
    List.concat_map
      (fun dir -> scan_pattern dir expanded)
      (ancestors ~start ~stop:(Some root))
  else if not global_enabled then []
  else scan_pattern config_dir expanded

type options = { project : bool; global : bool; claude : bool }

let default_options = { project = true; global = true; claude = true }

(* Injection order: global, then project nearest-to-farthest, then the
   configured [instructions] entries in order (each source's matches
   sorted). A later file with an already-seen path replaces its content
   but keeps the first position, like the original editor Map. *)
let load ?(options = default_options) ?(configured = [])
    ?(fetch_remote = fun _ -> None) ~(paths : Platform.Paths.t) ~start ~root ()
    =
  let start = resolve start and root = resolve root in
  let home = resolve paths.home in
  let project =
    options.project && contains_directory root start
  in
  let stop = if contains_directory home start then home else root in
  let global =
    if options.global then
      global_source ~config_dir:paths.config ~home ~claude:options.claude
    else { files = []; unavailable = false }
  in
  let project_files =
    if project then
      discover_up ~start ~stop:(Some stop)
        ~names:(filenames ~claude:options.claude)
        ~exclude:
          (if options.global then []
           else global_files ~config_dir:paths.config ~home ~claude:options.claude)
        ()
    else { files = []; unavailable = false }
  in
  let seen = Hashtbl.create 16 in
  let configured_files = ref [] in
  let configured_unavailable = ref false in
  let sources =
    List.fold_left
      (fun acc source -> if List.mem source acc then acc else acc @ [ source ])
      [] configured
  in
  List.iter
    (fun source ->
      if is_url source then
        match fetch_remote source with
        | Some content ->
            configured_files := !configured_files @ [ { path = source; content } ]
        | None -> ()
      else
        let matches =
          match_configured ~home ~start ~root ~project
            ~global_enabled:options.global ~config_dir:paths.config source
          |> List.sort String.compare
        in
        List.iter
          (fun item ->
            let resolved = resolve item in
            if not (Hashtbl.mem seen resolved) then begin
              Hashtbl.add seen resolved ();
              match read_file resolved with
              | Found file -> configured_files := !configured_files @ [ file ]
              | Missing -> ()
              | Unavailable -> configured_unavailable := true
            end)
          matches)
    sources;
  if global.unavailable || project_files.unavailable || !configured_unavailable
  then Error `Unavailable
  else
    let all = global.files @ project_files.files @ !configured_files in
    let order = ref [] in
    let by_path = Hashtbl.create 16 in
    List.iter
      (fun file ->
        if not (Hashtbl.mem by_path file.path) then
          order := !order @ [ file.path ];
        Hashtbl.replace by_path file.path file)
      all;
    Ok (List.map (Hashtbl.find by_path) !order)

(* --- skills --- *)

type skill = {
  id : string;
  name : string;
  description : string option;
  autoinvoke : bool option;
  path : string;
  content : string;
  files : (string * string) list;
  origin_server : string option;
}

(* Origin version by skill id (skill.ts Origin.version): kept
   beside the record so approval can save <id>@<version> without
   widening every skill constructor. Registration overwrites, so
   a re-listed MCP skill approves against its current version. *)
let origin_versions : (string, string) Hashtbl.t = Hashtbl.create 16

let register_origin_version id version =
  Hashtbl.replace origin_versions id version

let origin_version_of id = Hashtbl.find_opt origin_versions id

let instructions_text skill =
  match skill.origin_server with
  | Some server ->
      "This skill comes from MCP server \"" ^ server
      ^ "\", not from this machine.\n\n" ^ skill.content
  | None -> skill.content

type source =
  | Directory_source of string
  | Url_source of string
  | Embedded_source of skill

let source_key = function
  | Directory_source path -> "directory:" ^ path
  | Url_source url -> "url:" ^ url
  | Embedded_source skill -> "embedded:" ^ skill.id

let is_safe_segment value =
  value <> "" && value <> "." && value <> ".."
  && not (String.exists (fun c -> c = '/' || c = '\\' || c = '\000') value)

(* decodeURIComponent: a malformed [%] escape throws, which the
   original treats as an unsafe segment. *)
let decode_uri_component value =
  let hex c =
    match c with
    | '0' .. '9' -> Some (Char.code c - Char.code '0')
    | 'a' .. 'f' -> Some (Char.code c - Char.code 'a' + 10)
    | 'A' .. 'F' -> Some (Char.code c - Char.code 'A' + 10)
    | _ -> None
  in
  let buffer = Buffer.create (String.length value) in
  let rec go index =
    if index >= String.length value then Some (Buffer.contents buffer)
    else if value.[index] = '%' then
      if index + 2 < String.length value then
        match (hex value.[index + 1], hex value.[index + 2]) with
        | Some high, Some low ->
            Buffer.add_char buffer (Char.chr ((high * 16) + low));
            go (index + 3)
        | _ -> None
      else None
    else begin
      Buffer.add_char buffer value.[index];
      go (index + 1)
    end
  in
  go 0

(* URL.canParse: any [scheme:] prefix parses as an absolute URL, so
   [a:b] is not a relative path either. *)
let has_url_scheme value =
  match String.index_opt value ':' with
  | Some colon when colon > 0 ->
      let scheme = String.sub value 0 colon in
      let alpha c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') in
      alpha scheme.[0]
      && String.for_all
           (fun c ->
             alpha c || (c >= '0' && c <= '9') || c = '+' || c = '-'
             || c = '.')
           scheme
  | _ -> false

(* path.win32.isAbsolute, for the spelling without a backslash
   (that one is already rejected): [C:/x]. The drive-relative [C:x]
   is not absolute, but URL.canParse claims it as a scheme anyway. *)
let is_win32_absolute value =
  String.length value >= 3
  && value.[1] = ':'
  && value.[2] = '/'
  && ((value.[0] >= 'a' && value.[0] <= 'z')
      || (value.[0] >= 'A' && value.[0] <= 'Z'))

let is_safe_relative_path value =
  value <> ""
  && not
       (String.exists
          (fun c -> c = '\\' || c = '\000' || c = '?' || c = '#')
          value)
  && not (has_url_scheme value)
  && not (is_win32_absolute value)
  && not (String.length value > 0 && value.[0] = '/')
  && List.for_all
       (fun segment ->
         match decode_uri_component segment with
         | Some decoded -> is_safe_segment decoded
         | None -> false)
       (String.split_on_char '/' value)

let uri ?file id =
  match file with None -> "skill://" ^ id | Some file -> "skill://" ^ id ^ "/" ^ file

let is_uri value =
  String.length value >= 8 && String.sub value 0 8 = "skill://"

type address = { address_id : string; file : string option; address_uri : string }

let parse_address value =
  if not (is_uri value) then None
  else
    let trimmed =
      let rest = String.sub value 8 (String.length value - 8) in
      let rec strip text =
        if text <> "" && text.[String.length text - 1] = '/' then
          strip (String.sub text 0 (String.length text - 1))
        else text
      in
      strip rest
    in
    match String.index_opt trimmed '/' with
    | None ->
        if is_safe_segment trimmed then
          Some { address_id = trimmed; file = None; address_uri = uri trimmed }
        else None
    | Some slash ->
        let id = String.sub trimmed 0 slash in
        let file =
          String.sub trimmed (slash + 1) (String.length trimmed - slash - 1)
        in
        if is_safe_segment id && is_safe_relative_path file then
          Some { address_id = id; file = Some file; address_uri = uri ~file id }
        else None

(* Config entries contribute [<dir>/skill] and [<dir>/skills]; configured
   [skills] items are URLs, [~/] paths, or paths relative to the location. *)
let resolve_sources ~config_directories ~configured ~home ~location =
  let result = ref [] in
  let add source =
    if not (List.exists (fun item -> source_key item = source_key source) !result)
    then result := !result @ [ source ]
  in
  List.iter
    (fun directory ->
      add (Directory_source (join directory "skill"));
      add (Directory_source (join directory "skills")))
    config_directories;
  List.iter
    (fun item ->
      if is_url item then add (Url_source item)
      else
        (* config/plugin/skill.ts resolve: ~/ expands against
           home, an absolute item is kept verbatim, anything else
           is path.join(location.directory, item) -- lexical, so
           a relative location (".") yields relative skill paths
           ("myskills/..."), not absolutized ones (par182
           dual-serve). *)
        let expanded =
          if String.length item >= 2 && String.sub item 0 2 = "~/"
          then
            Config_discovery.node_join home
              (String.sub item 2 (String.length item - 2))
          else if String.length item > 0 && item.[0] = '/' then item
          else Config_discovery.node_join location item
        in
        add (Directory_source expanded))
    configured;
  !result

(* The .claude/.agents compatibility roots load [<root>/skills]
   each. The compatibility plugin scans the realpath of that
   directory and parses against it, so skill paths are absolute
   and symlink-resolved even for a relative location, unlike
   configured sources (par182 dual-serve). *)
let compatibility_directories ~claude ~agents =
  List.map
    (fun root ->
      let directory = join root "skills" in
      try Unix.realpath directory with Unix.Unix_error _ -> directory)
    (claude @ agents)

let ignored_directories = [ "node_modules"; ".git"; ".venv"; "venv"; "__pycache__" ]

(* Breadth-first scan to depth 6: a directory containing SKILL.md yields it
   and is not descended into; loose [.md] files count only at the root;
   dot entries and ignored directories are skipped; symlinks are followed. *)
let scan_skills root =
  let files = ref [] in
  let queue = Queue.create () in
  Queue.add (root, 0) queue;
  while not (Queue.is_empty queue) do
    let directory, depth = Queue.pop queue in
    let entries =
      try Array.to_list (Sys.readdir directory) with Sys_error _ -> []
    in
    let children =
      List.filter_map
        (fun name ->
          if name = "" || name.[0] = '.' || List.mem name ignored_directories
          then None
          else
            let target = join directory name in
            if is_dir target then Some (name, target, `Directory)
            else if Sys.file_exists target then Some (name, target, `File)
            else None)
        entries
    in
    match
      List.find_opt
        (fun (name, _, kind) -> kind = `File && name = "SKILL.md")
        children
    with
    | Some (_, path, _) -> files := path :: !files
    | None ->
        if depth = 0 then
          List.iter
            (fun (name, path, kind) ->
              if kind = `File && Filename.check_suffix name ".md" then
                files := path :: !files)
            children;
        if depth < 6 then
          List.iter
            (fun (_, path, kind) ->
              if kind = `Directory then Queue.add (path, depth + 1) queue)
            children
  done;
  (* The scan glob yields normalized paths: a source spelled
     "/abs/./y" lists skills under "/abs/y/...", while the
     source itself stays verbatim for scanning ("/abs/./x/../y"
     with no x finds nothing) (par182 dual-serve). *)
  List.sort String.compare
    (List.map Config_discovery.node_normalize !files)

(* --- frontmatter (gray-matter YAML subset, config/markdown.ts) ---
   Valid YAML flow collections parse as collections; a leading bracketed
   or braced tag with trailing text, and unquoted-colon values, recover
   as plain strings (the sanitize fallback); unclosed or mismatched
   flow collections are unparseable. *)

type yaml_value =
  | YString of string
  | YDate of string
  | YBool of bool
  | YNumber of float
  | YNull
  | YList of yaml_value list
  | YMap of (string * yaml_value) list
  | YOther
  | YInvalid

let trim = String.trim

let yaml_unquote value =
  if
    String.length value >= 2
    && value.[0] = '"'
    && value.[String.length value - 1] = '"'
  then
    (* YAML double-quoted escapes; an unknown or malformed escape is
       a parse error (None here, YInvalid in yaml_scalar). *)
    let inner = String.sub value 1 (String.length value - 2) in
    let length = String.length inner in
    let buffer = Buffer.create length in
    let add_utf8 code =
      if code < 0x80 then Buffer.add_char buffer (Char.chr code)
      else if code < 0x800 then begin
        Buffer.add_char buffer (Char.chr (0xc0 lor (code lsr 6)));
        Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3f)))
      end
      else if code < 0x10000 then begin
        Buffer.add_char buffer (Char.chr (0xe0 lor (code lsr 12)));
        Buffer.add_char buffer
          (Char.chr (0x80 lor ((code lsr 6) land 0x3f)));
        Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3f)))
      end
      else begin
        Buffer.add_char buffer (Char.chr (0xf0 lor (code lsr 18)));
        Buffer.add_char buffer
          (Char.chr (0x80 lor ((code lsr 12) land 0x3f)));
        Buffer.add_char buffer
          (Char.chr (0x80 lor ((code lsr 6) land 0x3f)));
        Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3f)))
      end
    in
    let hex_value count index =
      if index + count > length then None
      else
        let rec go offset acc =
          if offset = count then Some acc
          else
            let c = inner.[index + offset] in
            let digit =
              if c >= '0' && c <= '9' then Char.code c - 48
              else if c >= 'a' && c <= 'f' then Char.code c - 87
              else if c >= 'A' && c <= 'F' then Char.code c - 55
              else -1
            in
            if digit < 0 then None else go (offset + 1) ((acc * 16) + digit)
        in
        go 0 0
    in
    let rec go index =
      if index >= length then Some (Buffer.contents buffer)
      else if inner.[index] <> '\\' then begin
        Buffer.add_char buffer inner.[index];
        go (index + 1)
      end
      else if index + 1 >= length then None
      else
        match inner.[index + 1] with
        | '0' -> Buffer.add_char buffer '\000'; go (index + 2)
        | 'a' -> Buffer.add_char buffer '\007'; go (index + 2)
        | 'b' -> Buffer.add_char buffer '\008'; go (index + 2)
        | 't' | '\t' -> Buffer.add_char buffer '\t'; go (index + 2)
        | 'n' -> Buffer.add_char buffer '\n'; go (index + 2)
        | 'v' -> Buffer.add_char buffer '\011'; go (index + 2)
        | 'f' -> Buffer.add_char buffer '\012'; go (index + 2)
        | 'r' -> Buffer.add_char buffer '\r'; go (index + 2)
        | 'e' -> Buffer.add_char buffer '\027'; go (index + 2)
        | ' ' -> Buffer.add_char buffer ' '; go (index + 2)
        | '"' -> Buffer.add_char buffer '"'; go (index + 2)
        | '/' -> Buffer.add_char buffer '/'; go (index + 2)
        | '\\' -> Buffer.add_char buffer '\\'; go (index + 2)
        | 'N' -> add_utf8 0x85; go (index + 2)
        | '_' -> add_utf8 0xa0; go (index + 2)
        | 'L' -> add_utf8 0x2028; go (index + 2)
        | 'P' -> add_utf8 0x2029; go (index + 2)
        | 'x' -> (
            match hex_value 2 (index + 2) with
            | Some code -> add_utf8 code; go (index + 4)
            | None -> None)
        | 'u' -> (
            match hex_value 4 (index + 2) with
            | Some code -> add_utf8 code; go (index + 6)
            | None -> None)
        | 'U' -> (
            match hex_value 8 (index + 2) with
            | Some code when code <= 0x10ffff ->
                add_utf8 code; go (index + 10)
            | _ -> None)
        | _ -> None
    in
    go 0
  else if
    String.length value >= 2
    && value.[0] = '\''
    && value.[String.length value - 1] = '\''
  then
    let inner = String.sub value 1 (String.length value - 2) in
    let buffer = Buffer.create (String.length inner) in
    let rec go index =
      if index < String.length inner then
        if
          inner.[index] = '\''
          && index + 1 < String.length inner
          && inner.[index + 1] = '\''
        then begin
          Buffer.add_char buffer '\'';
          go (index + 2)
        end
        else begin
          Buffer.add_char buffer inner.[index];
          go (index + 1)
        end
    in
    go 0;
    Some (Buffer.contents buffer)
  else None


(* js-yaml (gray-matter's parser) plain-scalar resolution: YAML 1.2
   core booleans (yes/no/on/off/y/n stay strings, par160 dual-serve),
   nulls, hex/octal/binary/sexagesimal numbers, .inf/.nan,
   underscores, and timestamps (which js-yaml returns as Dates, here
   their ISO string form). Anchors/aliases are scoped to one document;
   [parse_markdown] resets the table. *)
let yaml_anchors : (string, yaml_value) Hashtbl.t = Hashtbl.create 16

let yaml_is_digit c = c >= '0' && c <= '9'

let yaml_number raw =
  let text = String.concat "" (String.split_on_char '_' raw) in
  let sign, body =
    if String.length text > 1 && text.[0] = '-' then
      (-1., String.sub text 1 (String.length text - 1))
    else if String.length text > 1 && text.[0] = '+' then
      (1., String.sub text 1 (String.length text - 1))
    else (1., text)
  in
  let digits_ok base body =
    body <> ""
    && String.for_all
         (fun c ->
           yaml_is_digit c
           || (base = 16
               && ((c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))))
         body
    && String.for_all
         (fun c -> (not (yaml_is_digit c)) || Char.code c - 48 < base)
         body
  in
  let of_base base body =
    if digits_ok base body then
      Some
        (sign
        *. String.fold_left
             (fun acc c ->
               let digit =
                 if yaml_is_digit c then Char.code c - 48
                 else if c >= 'a' then Char.code c - 87
                 else Char.code c - 55
               in
               (acc *. float_of_int base) +. float_of_int digit)
             0. body)
    else None
  in
  let starts prefix =
    String.length body > String.length prefix
    && String.sub body 0 (String.length prefix) = prefix
  in
  if body = ".inf" || body = ".Inf" || body = ".INF" then
    Some (sign *. infinity)
  else if starts "0x" then
    of_base 16 (String.sub body 2 (String.length body - 2))
  else if starts "0b" then
    of_base 2 (String.sub body 2 (String.length body - 2))
  else if
    String.length body > 1 && body.[0] = '0'
    && String.for_all yaml_is_digit body
  then of_base 8 body
  else if String.contains body ':' then
    (* Sexagesimal, validated on the raw text (underscores belong
       only to the first group and the fraction): the int type's
       form is [-+]?[1-9][0-9_]*(:[0-5]?[0-9])+, the float
       type's [-+]?[0-9][0-9_]*(:[0-5]?[0-9])+\.[0-9_]*, so
       each base-60 group after the first is below 60 and a
       zero first group needs the fraction dot. 1:60, 1:99,
       1:2:60, 1:60.5 and 0:30 resolve as neither and stay
       plain strings untagged; an explicit !!int tag on them
       is the par730 explicit-tag error (par739). *)
    let raw_body =
      if String.length raw > 1 && (raw.[0] = '-' || raw.[0] = '+') then
        String.sub raw 1 (String.length raw - 1)
      else raw
    in
    let group part =
      (* [0-5]?[0-9] *)
      String.length part = 1 && yaml_is_digit part.[0]
      || String.length part = 2
         && part.[0] >= '0' && part.[0] <= '5'
         && yaml_is_digit part.[1]
    in
    match String.split_on_char ':' raw_body with
    | first :: (_ :: _ as groups) -> (
        let last = List.hd (List.rev groups) in
        let middle = List.rev (List.tl (List.rev groups)) in
        (* The last group may carry the fraction: group, dot,
           then digits/underscores (possibly none). *)
        let last_group, fraction =
          match String.index_opt last '.' with
          | Some dot ->
              ( String.sub last 0 dot,
                String.sub last (dot + 1)
                  (String.length last - dot - 1) )
          | None -> (last, "")
        in
        let has_fraction = String.contains last '.' in
        if
          first <> "" && yaml_is_digit first.[0]
          && (has_fraction || first.[0] <> '0')
          && String.for_all
               (fun c -> yaml_is_digit c || c = '_')
               first
          && List.for_all group middle
          && group last_group
          && String.for_all
               (fun c -> yaml_is_digit c || c = '_')
               fraction
          && raw.[String.length raw - 1] <> '_'
        then
          let strip part =
            String.concat "" (String.split_on_char '_' part)
          in
          Some
            (sign
            *. List.fold_left
                 (fun acc part -> (acc *. 60.) +. part)
                 (float_of_string (strip first))
                 (List.map float_of_string middle
                 @ [
                     float_of_string
                       (if has_fraction then
                          strip last_group ^ "." ^ strip fraction
                        else last_group);
                   ]))
        else None)
    | _ -> None
  else
    match float_of_string_opt text with
    | Some number
      when String.exists (fun c -> yaml_is_digit c || c = '.') text
           && String.for_all
                (fun c ->
                  yaml_is_digit c
                  || List.mem c [ '.'; '-'; '+'; 'e'; 'E' ])
                text ->
        Some number
    | _ -> None

(* The js-yaml !!float type resolves decimal float text only:
   no 0x/0b prefix, and a leading zero is decimal, not octal, so
   !!float 010 constructs 10 and !!float 0x10 / !!float 0b101 do
   not resolve at all (par733). .nan resolves here too. Its
   sexagesimal form is [-+]?[0-9][0-9_]*(:[0-5]?[0-9])+\.[0-9_]*:
   the fraction dot is required and each base-60 group after
   the first is below 60, so !!float 1:30 and !!float 1:60.5 do
   not resolve, even though yaml_number's sexagesimal branch
   (the int type's form, which the untagged scalar uses)
   constructs 1:30 (par738/par739). The remaining forms (.inf,
   exponent) are the ones yaml_number already constructs. *)
let yaml_float_number raw =
  let text = String.concat "" (String.split_on_char '_' raw) in
  let body =
    if String.length text > 1 && (text.[0] = '-' || text.[0] = '+') then
      String.sub text 1 (String.length text - 1)
    else text
  in
  if List.mem text [ ".nan"; ".NaN"; ".NAN" ] then Some nan
  else if
    String.length body > 2
    && (String.sub body 0 2 = "0x" || String.sub body 0 2 = "0b")
  then None
  else if String.contains raw ':' then
    (* Sexagesimal float, validated on the raw text: underscores
       belong only to the first group and the fraction. *)
    let sign, body =
      if String.length raw > 1 && raw.[0] = '-' then
        (-1., String.sub raw 1 (String.length raw - 1))
      else if String.length raw > 1 && raw.[0] = '+' then
        (1., String.sub raw 1 (String.length raw - 1))
      else (1., raw)
    in
    let group part =
      (* [0-5]?[0-9] *)
      String.length part = 1 && yaml_is_digit part.[0]
      || String.length part = 2
         && part.[0] >= '0' && part.[0] <= '5'
         && yaml_is_digit part.[1]
    in
    match List.rev (String.split_on_char ':' body) with
    | last :: (_ :: _ as rest) -> (
        let first = List.hd (List.rev rest) in
        let middle = List.tl (List.rev rest) in
        (* The last group carries the fraction: group, dot, then
           digits/underscores (possibly none). *)
        let last_group, fraction =
          match String.index_opt last '.' with
          | Some dot ->
              ( String.sub last 0 dot,
                String.sub last (dot + 1)
                  (String.length last - dot - 1) )
          | None -> (last, "")
        in
        if
          String.contains last '.'
          && first <> "" && yaml_is_digit first.[0]
          && String.for_all
               (fun c -> yaml_is_digit c || c = '_')
               first
          && List.for_all group middle
          && group last_group
          && String.for_all
               (fun c -> yaml_is_digit c || c = '_')
               fraction
          && raw.[String.length raw - 1] <> '_'
        then
          let strip part =
            String.concat "" (String.split_on_char '_' part)
          in
          Some
            (sign
            *. List.fold_left
                 (fun acc part -> (acc *. 60.) +. part)
                 (float_of_string (strip first))
                 (List.map float_of_string middle
                 @ [
                     float_of_string
                       (strip last_group ^ "." ^ strip fraction);
                   ]))
        else None)
    | _ -> None
  else if body <> "" && String.for_all yaml_is_digit body then
    float_of_string_opt text
  else yaml_number raw

(* js-yaml 3.x type/timestamp (gray-matter's parser, config/
   markdown.ts): a bare YYYY-MM-DD (two-digit month/day) or
   YYYY-M-D[Tt or spaces]H:MM:SS[.fraction][spaces Z|+H[:MM]|-H[:MM]]
   with one-or-two-digit month/day/hour and timezone hour. The
   value is a Date built with Date.UTC, so a missing timezone is
   UTC, an explicit offset is subtracted, the fraction truncates
   to milliseconds, out-of-range fields roll over (month 13 is
   next January, hour 25 is tomorrow 01:00), and a year of 0-99
   lands in 1900-1999. Serialized here as the Date's ISO string,
   which is how it surfaces in JSON. Anything else is not a
   timestamp and stays a plain string. *)
let yaml_timestamp raw =
  let length = String.length raw in
  let digit_at i = i < length && yaml_is_digit raw.[i] in
  let number_at i count = int_of_string (String.sub raw i count) in
  (* Civil date <-> ordinal (Howard Hinnant's algorithms), ordinal
     0 = 1970-01-01, matching Date.UTC(...)/86_400_000. *)
  let days_from_civil y m d =
    let y = if m <= 2 then y - 1 else y in
    let era = (if y >= 0 then y else y - 399) / 400 in
    let yoe = y - (era * 400) in
    let mp = (m + 9) mod 12 in
    let doy = ((153 * mp) + 2) / 5 + d - 1 in
    let doe = (yoe * 365) + (yoe / 4) - (yoe / 100) + doy in
    (era * 146097) + doe - 719468
  in
  let civil_from_days z =
    let z = z + 719468 in
    let era = (if z >= 0 then z else z - 146096) / 146097 in
    let doe = z - (era * 146097) in
    let yoe = (doe - (doe / 1460) + (doe / 36524) - (doe / 146096)) / 365 in
    let y = yoe + (era * 400) in
    let doy = doe - ((365 * yoe) + (yoe / 4) - (yoe / 100)) in
    let mp = ((5 * doy) + 2) / 153 in
    let d = doy - (((153 * mp) + 2) / 5) + 1 in
    let m = if mp < 10 then mp + 3 else mp - 9 in
    ((if m <= 2 then y + 1 else y), m, d)
  in
  let floor_div a b =
    if a >= 0 then a / b else - ((-a + b - 1) / b)
  in
  let iso ~year ~month ~day ~hour ~minute ~second ~millis ~offset_minutes =
    let year = if year <= 99 then year + 1900 else year in
    let months = (year * 12) + month - 1 in
    let year = floor_div months 12 in
    let month = months - (year * 12) + 1 in
    let days = days_from_civil year month 1 + day - 1 in
    let epoch_ms =
      ((((((days * 24) + hour) * 60 + minute) * 60) + second) * 1000)
      + millis - (offset_minutes * 60_000)
    in
    let days = floor_div epoch_ms 86_400_000 in
    let rest = epoch_ms - (days * 86_400_000) in
    let year, month, day = civil_from_days days in
    let year_text =
      if year >= 0 && year <= 9999 then Printf.sprintf "%04d" year
      else Printf.sprintf "%+07d" year
    in
    Printf.sprintf "%s-%02d-%02dT%02d:%02d:%02d.%03dZ" year_text month day
      (rest / 3_600_000)
      (rest mod 3_600_000 / 60_000)
      (rest mod 60_000 / 1000)
      (rest mod 1000)
  in
  (* One-or-two-digit field at [i]: (value, next index). *)
  let field i =
    if not (digit_at i) then None
    else if digit_at (i + 1) then Some (number_at i 2, i + 2)
    else Some (number_at i 1, i + 1)
  in
  let fixed2 i =
    if digit_at i && digit_at (i + 1) then Some (number_at i 2, i + 2)
    else None
  in
  let expect i char =
    if i < length && raw.[i] = char then Some (i + 1) else None
  in
  if
    not
      (digit_at 0 && digit_at 1 && digit_at 2 && digit_at 3
      && length > 4 && raw.[4] = '-')
  then None
  else
    let year = number_at 0 4 in
    match
      (* Date-only form: month and day are exactly two digits. *)
      if length = 10 then
        match (fixed2 5, expect 7 '-', fixed2 8) with
        | Some (month, _), Some _, Some (day, _) ->
            Some
              (iso ~year ~month ~day ~hour:0 ~minute:0 ~second:0 ~millis:0
                 ~offset_minutes:0)
        | _ -> None
      else None
    with
    | Some _ as date -> date
    | None -> (
        let ( >>= ) value next = Option.bind value next in
        field 5 >>= fun (month, i) ->
        expect i '-' >>= fun i ->
        field i >>= fun (day, i) ->
        (* Separator: T, t, or a run of spaces/tabs. *)
        (if i < length && (raw.[i] = 'T' || raw.[i] = 't') then Some (i + 1)
         else if i < length && (raw.[i] = ' ' || raw.[i] = '\t') then
           let rec skip j =
             if j < length && (raw.[j] = ' ' || raw.[j] = '\t') then
               skip (j + 1)
             else j
           in
           Some (skip i)
         else None)
        >>= fun i ->
        field i >>= fun (hour, i) ->
        expect i ':' >>= fun i ->
        fixed2 i >>= fun (minute, i) ->
        expect i ':' >>= fun i ->
        fixed2 i >>= fun (second, i) ->
        (* Fraction: a dot and any run of digits (possibly empty),
           truncated/right-padded to milliseconds. *)
        let millis, i =
          if i < length && raw.[i] = '.' then
            let rec scan j =
              if digit_at j then scan (j + 1) else j
            in
            let stop = scan (i + 1) in
            let digits = String.sub raw (i + 1) (stop - i - 1) in
            let padded =
              if String.length digits >= 3 then String.sub digits 0 3
              else digits ^ String.make (3 - String.length digits) '0'
            in
            (int_of_string padded, stop)
          else (0, i)
        in
        (* Optional timezone after optional spaces/tabs: Z, or a
           signed one-or-two-digit hour with optional :MM. *)
        let rec skip_spaces j =
          if j < length && (raw.[j] = ' ' || raw.[j] = '\t') then
            skip_spaces (j + 1)
          else j
        in
        let i = skip_spaces i in
        if i = length then
          Some
            (iso ~year ~month ~day ~hour ~minute ~second ~millis
               ~offset_minutes:0)
        else if raw.[i] = 'Z' && i + 1 = length then
          Some
            (iso ~year ~month ~day ~hour ~minute ~second ~millis
               ~offset_minutes:0)
        else if raw.[i] = '+' || raw.[i] = '-' then
          let sign = if raw.[i] = '-' then -1 else 1 in
          field (i + 1) >>= fun (tz_hour, i) ->
          let tz_minute, i =
            if i < length && raw.[i] = ':' then
              match fixed2 (i + 1) with
              | Some (minute, next) -> (minute, next)
              | None -> (-1, i)
            else (0, i)
          in
          if tz_minute >= 0 && i = length then
            Some
              (iso ~year ~month ~day ~hour ~minute ~second ~millis
                 ~offset_minutes:(sign * ((tz_hour * 60) + tz_minute)))
          else None
        else None)

let yaml_resolve_plain raw =
  if raw = "" || raw = "~" || List.mem raw [ "null"; "Null"; "NULL" ] then
    YNull
  else if List.mem raw [ "true"; "True"; "TRUE" ] then YBool true
  else if List.mem raw [ "false"; "False"; "FALSE" ] then YBool false
  else if List.mem raw [ ".nan"; ".NaN"; ".NAN" ] then YNumber nan
  else
    match yaml_timestamp raw with
    | Some iso -> YDate iso
    | None -> (
        match yaml_number raw with
        | Some number -> YNumber number
        | None -> YString raw)

(* Split a leading anchor (&name) or tag (!!str, !custom) off a value.
   Returns the anchor, the tag, and the remaining text. *)
let yaml_split_prefix raw =
  let rec go anchor tag text =
    let text = trim text in
    if text <> "" && (text.[0] = '&' || text.[0] = '!') then
      let stop =
        if String.length text > 2 && text.[1] = '<' then
          (* Verbatim tag !<...>: commas belong to the tag. *)
          let rec find i =
            if i >= String.length text then i
            else if text.[i] = '>' then i + 1
            else find (i + 1)
          in
          find 2
        else
          let rec find i =
            if i >= String.length text then i
            else if
              List.mem text.[i] [ ' '; '\t'; '\n'; '['; '{'; ','; ']' ]
            then i
            else find (i + 1)
          in
          find 1
      in
      let token = String.sub text 0 stop in
      let rest = trim (String.sub text stop (String.length text - stop)) in
      if text.[0] = '&' then
        go (Some (String.sub token 1 (String.length token - 1))) tag rest
      else go anchor (Some token) rest
    else (anchor, tag, text)
  in
  go None None raw

(* A mapping key that is an alias node: with a tag or anchor
   property it is js-yaml's "alias node should not have any
   properties" parse error; bare, it renders as the aliased
   scalar, and an undefined name errors. [None] is the error;
   a non-scalar aliased key keeps its literal text (residual:
   js-yaml coerces it with String()). Other keys pass through
   unchanged (par743). *)
let yaml_alias_key text =
  let anchor, tag, bare = yaml_split_prefix text in
  if bare = "" || bare.[0] <> '*' then Some text
  else if anchor <> None || tag <> None then None
  else
    match
      Hashtbl.find_opt yaml_anchors
        (trim (String.sub bare 1 (String.length bare - 1)))
    with
    | Some (YString value) -> Some value
    | Some (YBool value) -> Some (string_of_bool value)
    | Some (YNumber value) ->
        Some
          (if Float.is_integer value then
             string_of_int (int_of_float value)
           else Printf.sprintf "%g" value)
    | Some _ -> Some text
    | None -> None

let yaml_verbatim_known token =
  let prefix = "!<tag:yaml.org,2002:" in
  String.length token > String.length prefix
  && String.sub token 0 (String.length prefix) = prefix
  && token.[String.length token - 1] = '>'
  && List.mem
       (String.sub token (String.length prefix)
          (String.length token - String.length prefix - 1))
       [ "str"; "int"; "float"; "bool"; "null"; "timestamp"; "binary";
         "seq"; "map"; "set"; "omap"; "pairs" ]

(* A known verbatim tag normalizes to its !! shorthand. *)
let yaml_normalize_tag tag =
  match tag with
  | Some token when yaml_verbatim_known token ->
      let prefix = "!<tag:yaml.org,2002:" in
      Some
        ("!!"
        ^ String.sub token (String.length prefix)
            (String.length token - String.length prefix - 1))
  | other -> other

(* The js-yaml !!binary type resolves only canonical base64:
   groups of four alphabet characters, the last group optionally
   two characters and "==" or three and "=", with line breaks
   (only) removed first; an empty node resolves as an empty
   Buffer. Anything else is the explicit-tag parse error of
   par730, not a Buffer of whatever text was given (par731). *)
let yaml_binary_resolves text =
  let text =
    String.concat ""
      (String.split_on_char '\n' text
      |> List.map (fun part ->
             String.concat "" (String.split_on_char '\r' part)))
  in
  let length = String.length text in
  let alphabet char =
    (char >= 'A' && char <= 'Z')
    || (char >= 'a' && char <= 'z')
    || (char >= '0' && char <= '9')
    || char = '+' || char = '/'
  in
  length mod 4 = 0
  &&
  let padding =
    if length >= 2 && String.sub text (length - 2) 2 = "==" then 2
    else if length >= 1 && text.[length - 1] = '=' then 1
    else 0
  in
  let rec data index =
    if index >= length - padding then true
    else if alphabet text.[index] then data (index + 1)
    else false
  in
  data 0

let yaml_apply_tag tag value =
  let tag = yaml_normalize_tag tag in
  match (tag, value) with
  | Some
      ("!!str" | "!!int" | "!!float" | "!!bool" | "!!null" | "!!timestamp"
      | "!!binary"),
    (YList _ | YMap _) ->
      (* The js-yaml loader rejects a node whose kind does not
         match the explicit tag's kind, so a scalar tag on a
         sequence/mapping node is a parse error (par729). The
         markdown.ts sanitize recovery for a top-level line
         whose value contains a colon lives in parse_value. *)
      YInvalid
  (* The non-specific tag ! resolves by node kind: a scalar is a
     string, a sequence/mapping keeps its kind (par730). The
     scalar paths keep the raw text in yaml_scalar, like !!str;
     here (flow items, block nodes) the parsed value is rendered. *)
  | Some "!", (YList _ | YMap _) -> value
  | Some ("!!str" | "!<tag:yaml.org,2002:str>" | "!"), YString _ -> value
  | Some ("!!str" | "!<tag:yaml.org,2002:str>" | "!"), YBool b ->
      YString (string_of_bool b)
  | Some ("!!str" | "!<tag:yaml.org,2002:str>" | "!"), YNumber n ->
      YString
        (if Float.is_integer n then string_of_int (int_of_float n)
         else Printf.sprintf "%g" n)
  | Some ("!!str" | "!<tag:yaml.org,2002:str>" | "!"), YNull ->
      YString "null"
  | Some ("!!str" | "!<tag:yaml.org,2002:str>" | "!"), YDate iso ->
      YString iso
  (* An explicit scalar tag whose type cannot resolve the scalar
     text is a js-yaml parse error ("cannot resolve a node with
     !<...> explicit tag"), whatever other type the text would
     resolve as untagged (par730): !!null hello, !!int true,
     !!bool 1 and an empty !!int node all error, they do not keep
     the untagged value. markdown.ts sanitize recovery for a
     top-level line whose value contains a colon lives in
     parse_value. *)
  | Some ("!!int" | "!!float" as tag), YString text -> (
      (* !!float resolves on the float type's own text rules
         (par733), not yaml_number's hex/binary/octal forms. *)
      match
        (if tag = "!!float" then yaml_float_number text
         else yaml_number text)
      with
      | Some number
        when tag = "!!float"
             || (Float.is_finite number && Float.is_integer number
                 && not (String.contains text '.')
                 && not
                      (String.exists
                         (fun c -> c = 'e' || c = 'E')
                         text
                      && not
                           (String.length text > 2
                            && (String.sub text 0 2 = "0x"
                                || String.sub text 0 3 = "-0x"
                                || String.sub text 0 3 = "+0x")))) ->
          YNumber number
      | _ -> YInvalid)
  (* Plain, quoted and block scalar text reaches the YString
     branch above (par732/par733 route plain !!int/!!float text
     there); a YNumber here is parse_value re-applying the
     tag to the already-resolved scalar (an alias node under
     a tag never reaches here, par743). *)
  | Some ("!!int" | "!!float" as tag), YNumber number ->
      if
        tag = "!!float"
        || (Float.is_finite number && Float.is_integer number)
      then value
      else YInvalid
  | Some ("!!int" | "!!float"), _ -> YInvalid
  | Some "!!bool", YBool _ -> value
  | Some "!!bool", YString text -> (
      match yaml_resolve_plain text with
      | YBool _ as value -> value
      | _ -> YInvalid)
  | Some "!!bool", _ -> YInvalid
  | Some "!!null", YNull -> YNull
  | Some "!!null", YString text ->
      (* js-yaml's resolveYamlNull accepts an empty node (the
         YNull above) and otherwise only "~", "null", "Null"
         and "NULL" as scalar text: an empty string, quoted or
         from an empty block scalar, is not null text and fails
         the explicit-tag resolve (par735). *)
      if List.mem text [ "~"; "null"; "Null"; "NULL" ] then YNull
      else YInvalid
  | Some "!!null", _ -> YInvalid
  | Some "!!binary", YString text ->
      (* js-yaml returns a Buffer, never a string (par171), and
         only for text the binary type resolves (par731): a
         block scalar or a quoted string that is not
         canonical base64 is a parse error. The plain/quoted
         scalar paths check the raw text in yaml_scalar, since
         the parsed value has already lost it (false, 0012, ~). *)
      if yaml_binary_resolves text then YOther else YInvalid
  | Some "!!binary", (YNull | YOther) ->
      (* An empty node is an empty Buffer; YOther is the value
         yaml_scalar already resolved, re-applied by parse_value. *)
      YOther
  | Some "!!binary", YBool bool ->
      (* A bool reaches here already parsed, re-applied by
         parse_value: true is four base64 characters, false
         is five. *)
      if yaml_binary_resolves (string_of_bool bool) then YOther
      else YInvalid
  | Some "!!binary", YNumber number ->
      if
        yaml_binary_resolves
          (if Float.is_integer number then
             string_of_int (int_of_float number)
           else Printf.sprintf "%g" number)
      then YOther
      else YInvalid
  | Some "!!binary", _ -> YInvalid
  | Some "!!timestamp", YDate _ -> value
  | Some "!!timestamp", YString text -> (
      (* An explicit tag constructs the Date even from a quoted
         scalar; text the timestamp type cannot resolve is a
         js-yaml parse error. *)
      match yaml_timestamp text with
      | Some iso -> YDate iso
      | None -> YInvalid)
  | Some "!!timestamp", _ -> YInvalid
  (* Collection tags (js-yaml type/seq,map,set,omap,pairs in the
     default schema gray-matter loads with): resolve runs on the
     constructed data, whatever node kind carried the tag, and a
     failed resolve is a parse error. An empty (null) node
     constructs the empty collection; seq keeps only arrays, map
     keeps any object (an array or Date included), set keeps an
     object whose values are all null, and omap/pairs keep an
     array of single-key mappings (omap also rejects a repeated
     key, pairs allows it). par728: set/omap/pairs used to drop
     to YOther (JSON null) and an empty seq/map node errored. *)
  | Some "!!seq", YNull -> YList []
  | Some "!!seq", YList _ -> value
  | Some "!!seq", _ -> YInvalid
  | Some "!!map", YNull -> YMap []
  | Some "!!map", (YMap _ | YList _ | YDate _) -> value
  | Some "!!map", _ -> YInvalid
  | Some "!!set", YNull -> YMap []
  | Some "!!set", YMap entries ->
      if List.for_all (fun (_, entry) -> entry = YNull) entries then value
      else YInvalid
  | Some "!!set", YList items ->
      (* An array is an object whose keys are its indices. *)
      if List.for_all (fun entry -> entry = YNull) items then value
      else YInvalid
  | Some "!!set", YDate _ ->
      (* A Date has no own keys, so the all-null check passes. *)
      value
  | Some "!!set", _ -> YInvalid
  | Some ("!!omap" | "!!pairs" as tag), YNull ->
      ignore tag;
      YList []
  | Some ("!!omap" | "!!pairs" as tag), YList items ->
      let keys =
        List.map
          (function YMap [ (key, _) ] -> Some key | _ -> None)
          items
      in
      if List.mem None keys then YInvalid
      else if
        tag = "!!omap"
        && List.length (List.sort_uniq String.compare (List.filter_map Fun.id keys))
           <> List.length keys
      then YInvalid
      else value
  | Some ("!!omap" | "!!pairs"), _ -> YInvalid
  | Some ("!!str" | "!<tag:yaml.org,2002:str>" | "!"), _ -> value
  | Some _, _ ->
      (* An unknown tag is a js-yaml parse error (par160 dual-serve);
         an unknown verbatim tag recovers as a literal string in
         yaml_scalar before reaching here (par171). *)
      YInvalid
  | None, _ -> value

(* Plain scalars may not start with a reserved indicator (@, `, %),
   a flow indicator (, ] }), or a comment (#, which makes the value
   null); a lone - or ? (or - / ? followed by a space) is not a
   plain scalar either. js-yaml errors on all of these (par171). *)
let yaml_plain_invalid raw =
  raw <> ""
  && (List.mem raw.[0] [ '@'; '`'; '%'; ','; ']'; '}' ]
     || raw = "-" || raw = "?"
     || (String.length raw >= 2
         && (String.sub raw 0 2 = "- " || String.sub raw 0 2 = "? ")))

(* js-yaml rejects non-printable characters in plain and block
   scalars (and plain keys): the YAML printable set is tab, LF, CR,
   0x20-0x7E, NEL, 0xA0-0xD7FF, 0xE000-0xFFFD and
   0x10000-0x10FFFF. Quoted scalars and comments may carry them, and
   invalid UTF-8 bytes decode lossily to U+FFFD before parsing, so
   they never reject (par193 dual-serve). *)
let yaml_nonprintable text =
  let length = String.length text in
  let byte index = Char.code text.[index] in
  let continuation index =
    index < length && byte index >= 0x80 && byte index < 0xc0
  in
  let rec go index =
    if index >= length then false
    else
      let first = byte index in
      if first < 0x80 then
        let printable =
          first = 0x09 || first = 0x0a || first = 0x0d
          || (first >= 0x20 && first <= 0x7e)
        in
        if printable then go (index + 1) else true
      else
        let decoded =
          if first >= 0xc2 && first <= 0xdf && continuation (index + 1)
          then
            Some
              ( ((first land 0x1f) lsl 6)
                lor (byte (index + 1) land 0x3f),
                2 )
          else if
            first >= 0xe0 && first <= 0xef
            && continuation (index + 1)
            && continuation (index + 2)
          then
            let code =
              ((first land 0x0f) lsl 12)
              lor ((byte (index + 1) land 0x3f) lsl 6)
              lor (byte (index + 2) land 0x3f)
            in
            if code >= 0x800 && not (code >= 0xd800 && code <= 0xdfff)
            then Some (code, 3)
            else None
          else if
            first >= 0xf0 && first <= 0xf4
            && continuation (index + 1)
            && continuation (index + 2)
            && continuation (index + 3)
          then
            let code =
              ((first land 0x07) lsl 18)
              lor ((byte (index + 1) land 0x3f) lsl 12)
              lor ((byte (index + 2) land 0x3f) lsl 6)
              lor (byte (index + 3) land 0x3f)
            in
            if code >= 0x10000 && code <= 0x10ffff then Some (code, 4)
            else None
          else None
        in
        match decoded with
        | None -> go (index + 1)
        | Some (code, width) ->
            let printable =
              code = 0x85
              || (code >= 0xa0 && code <= 0xd7ff)
              || (code >= 0xe000 && code <= 0xfffd)
              || code >= 0x10000
            in
            if printable then go (index + width) else true
  in
  go 0

(* Scan a quoted scalar at the start of [value]: returns the
   unquoted text and the rest of the line. An unclosed quote is a
   js-yaml parse error, as is trailing junk after the closing
   quote; a trailing comment is fine, with or without a space
   before the # (par193 dual-serve). *)
let yaml_quoted_scan value =
  let length = String.length value in
  if length = 0 || (value.[0] <> '"' && value.[0] <> '\'') then None
  else
    let quote = value.[0] in
    let rec close index =
      if index >= length then None
      else if quote = '"' && value.[index] = '\\' then close (index + 2)
      else if value.[index] = quote then
        if
          quote = '\''
          && index + 1 < length
          && value.[index + 1] = '\''
        then close (index + 2)
        else Some index
      else close (index + 1)
    in
    match close 1 with
    | None -> None
    | Some index -> (
        match yaml_unquote (String.sub value 0 (index + 1)) with
        | None -> None
        | Some text ->
            Some
              ( text,
                String.sub value (index + 1) (length - index - 1) ))

(* Merge-key (<<) expansion and duplicate-key rejection, js-yaml
   semantics: merged entries fill only keys not set explicitly, later
   merge sources lose to earlier ones, and a duplicated explicit key
   is a parse error. Returns [None] on duplicates. *)
let yaml_finish_map entries =
  let explicit = List.filter (fun (key, _) -> key <> "<<") entries in
  let rec duplicates seen = function
    | [] -> false
    | (key, _) :: rest -> List.mem key seen || duplicates (key :: seen) rest
  in
  if duplicates [] explicit then None
  else
    let merged =
      List.concat_map
        (fun (key, value) ->
          if key <> "<<" then []
          else
            match value with
            | YMap fields -> fields
            | YList items ->
                List.concat_map
                  (function YMap fields -> fields | _ -> [])
                  items
            | _ -> [])
        entries
    in
    let filled =
      List.filter
        (fun (key, _) -> not (List.mem_assoc key explicit))
        merged
      |> List.fold_left
           (fun acc ((key, _) as entry) ->
             if List.mem_assoc key acc then acc else acc @ [ entry ])
           []
    in
    Some (YMap (explicit @ filled))

(* Flow collection parser over one (possibly multi-line joined) value.
   Returns the value and the unconsumed rest, or [None] when the
   collection is unclosed or mismatched. *)

(* --- gray-matter js engine (par171 dual-serve) ---
   The original evaluates the frontmatter as JavaScript. We cover
   the literal subset: template literals (with ${} over string /
   number / arithmetic expressions), undefined (the field drops),
   comments, simple getters, and function / arrow / regex / new /
   Symbol / class values, which are non-strings (YOther). Anything
   more dynamic stays unparseable. *)
let js_unescape inner =
  let length = String.length inner in
  let buffer = Buffer.create length in
  let add_utf8 code =
    if code < 0x80 then Buffer.add_char buffer (Char.chr code)
    else if code < 0x800 then begin
      Buffer.add_char buffer (Char.chr (0xc0 lor (code lsr 6)));
      Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3f)))
    end
    else if code < 0x10000 then begin
      Buffer.add_char buffer (Char.chr (0xe0 lor (code lsr 12)));
      Buffer.add_char buffer
        (Char.chr (0x80 lor ((code lsr 6) land 0x3f)));
      Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3f)))
    end
    else begin
      Buffer.add_char buffer (Char.chr (0xf0 lor (code lsr 18)));
      Buffer.add_char buffer
        (Char.chr (0x80 lor ((code lsr 12) land 0x3f)));
      Buffer.add_char buffer
        (Char.chr (0x80 lor ((code lsr 6) land 0x3f)));
      Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3f)))
    end
  in
  let hex count index =
    if index + count > length then None
    else
      let rec go offset acc =
        if offset = count then Some acc
        else
          let c = inner.[index + offset] in
          let digit =
            if c >= '0' && c <= '9' then Char.code c - 48
            else if c >= 'a' && c <= 'f' then Char.code c - 87
            else if c >= 'A' && c <= 'F' then Char.code c - 55
            else -1
          in
          if digit < 0 then None else go (offset + 1) ((acc * 16) + digit)
      in
      go 0 0
  in
  let rec go index =
    if index >= length then Some (Buffer.contents buffer)
    else if inner.[index] <> '\\' then begin
      Buffer.add_char buffer inner.[index];
      go (index + 1)
    end
    else if index + 1 >= length then None
    else
      match inner.[index + 1] with
      | 'n' -> Buffer.add_char buffer '\n'; go (index + 2)
      | 't' -> Buffer.add_char buffer '\t'; go (index + 2)
      | 'r' -> Buffer.add_char buffer '\r'; go (index + 2)
      | 'b' -> Buffer.add_char buffer '\008'; go (index + 2)
      | 'f' -> Buffer.add_char buffer '\012'; go (index + 2)
      | 'v' -> Buffer.add_char buffer '\011'; go (index + 2)
      | '0' -> Buffer.add_char buffer '\000'; go (index + 2)
      | '\n' -> go (index + 2)
      | 'x' -> (
          match hex 2 (index + 2) with
          | Some code -> add_utf8 code; go (index + 4)
          | None -> None)
      | 'u' ->
          if index + 2 < length && inner.[index + 2] = '{' then
            let rec find i =
              if i >= length then None
              else if inner.[i] = '}' then Some i
              else find (i + 1)
            in
            (match find (index + 3) with
             | Some close -> (
                 match
                   int_of_string_opt
                     ("0x"
                     ^ String.sub inner (index + 3) (close - index - 3))
                 with
                 | Some code when code <= 0x10ffff ->
                     add_utf8 code; go (close + 1)
                 | _ -> None)
             | None -> None)
          else
            (match hex 4 (index + 2) with
             | Some code -> add_utf8 code; go (index + 6)
             | None -> None)
      | c ->
          Buffer.add_char buffer c;
          go (index + 2)
  in
  go 0

let js_template_expr expr =
  let expr = trim expr in
  if expr = "undefined" then Some "undefined"
  else if expr = "null" then Some "null"
  else if expr = "true" || expr = "false" then Some expr
  else if
    String.length expr >= 2
    && (expr.[0] = '\'' || expr.[0] = '"')
    && expr.[String.length expr - 1] = expr.[0]
  then js_unescape (String.sub expr 1 (String.length expr - 2))
  else
    (* Arithmetic over numbers: + - * / % and parentheses. *)
    let length = String.length expr in
    let pos = ref 0 in
    let skip () =
      while !pos < length && expr.[!pos] = ' ' do
        incr pos
      done
    in
    let rec parse_expr () =
      match parse_term () with
      | None -> None
      | Some first ->
          let rec loop acc =
            skip ();
            if !pos < length && (expr.[!pos] = '+' || expr.[!pos] = '-') then
              let op = expr.[!pos] in
              incr pos;
              match parse_term () with
              | None -> None
              | Some next -> loop (if op = '+' then acc +. next else acc -. next)
            else Some acc
          in
          loop first
    and parse_term () =
      match parse_factor () with
      | None -> None
      | Some first ->
          let rec loop acc =
            skip ();
            if
              !pos < length
              && (expr.[!pos] = '*' || expr.[!pos] = '/' || expr.[!pos] = '%')
            then
              let op = expr.[!pos] in
              incr pos;
              match parse_factor () with
              | None -> None
              | Some next ->
                  loop
                    (match op with
                     | '*' -> acc *. next
                     | '/' -> acc /. next
                     | _ -> mod_float acc next)
            else Some acc
          in
          loop first
    and parse_factor () =
      skip ();
      if !pos >= length then None
      else if expr.[!pos] = '(' then begin
        incr pos;
        match parse_expr () with
        | None -> None
        | Some value ->
            skip ();
            if !pos < length && expr.[!pos] = ')' then begin
              incr pos;
              Some value
            end
            else None
      end
      else if expr.[!pos] = '-' then begin
        incr pos;
        match parse_factor () with
        | Some value -> Some (-.value)
        | None -> None
      end
      else
        let start = !pos in
        while
          !pos < length
          && (yaml_is_digit expr.[!pos] || expr.[!pos] = '.')
        do
          incr pos
        done;
        if start = !pos then None
        else float_of_string_opt (String.sub expr start (!pos - start))
    in
    match parse_expr () with
    | Some value ->
        skip ();
        if !pos <> length then None
        else if Float.is_integer value && abs_float value < 1e15 then
          Some (string_of_int (int_of_float value))
        else Some (Printf.sprintf "%g" value)
    | None -> None

let js_template inner =
  let length = String.length inner in
  let buffer = Buffer.create length in
  let rec go index =
    if index >= length then Some (Buffer.contents buffer)
    else if
      inner.[index] = '$' && index + 1 < length && inner.[index + 1] = '{'
    then
      let rec find i depth =
        if i >= length then None
        else if inner.[i] = '{' then find (i + 1) (depth + 1)
        else if inner.[i] = '}' then
          if depth = 0 then Some i else find (i + 1) (depth - 1)
        else find (i + 1) depth
      in
      match find (index + 2) 0 with
      | None -> None
      | Some close -> (
          match
            js_template_expr
              (String.sub inner (index + 2) (close - index - 2))
          with
          | None -> None
          | Some text ->
              Buffer.add_string buffer text;
              go (close + 1))
    else if inner.[index] = '\\' && index + 1 < length then
      match js_unescape (String.sub inner index 2) with
      | Some text ->
          Buffer.add_string buffer text;
          go (index + 2)
      | None -> None
    else begin
      Buffer.add_char buffer inner.[index];
      go (index + 1)
    end
  in
  go 0

(* Replace non-literal JS values (functions, arrows with bodies,
   classes, new/Symbol calls, regex literals) with null and simple
   getters with their returned literal, and strip comments, all
   outside strings. Name/description then see a non-string exactly
   as the evaluated original does (par171). *)
let js_preprocess text =
  let length = String.length text in
  let buffer = Buffer.create length in
  let ident_char c =
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9') || c = '_' || c = '$'
  in
  let word_at index word =
    index + String.length word <= length
    && String.sub text index (String.length word) = word
    && (index = 0 || not (ident_char text.[index - 1]))
    && (index + String.length word >= length
       || not (ident_char text.[index + String.length word]))
  in
  let skip_space index =
    let rec go i =
      if i < length && List.mem text.[i] [ ' '; '\t'; '\n'; '\r' ] then
        go (i + 1)
      else i
    in
    go index
  in
  let ident_end index =
    let rec go i =
      if i < length && ident_char text.[i] then go (i + 1) else i
    in
    go index
  in
  (* Index just past the balanced closer for the opener at [index],
     skipping strings and comments; [length] when unclosed. *)
  let balanced index =
    let opener = text.[index] in
    let closer =
      match opener with '(' -> ')' | '{' -> '}' | '[' -> ']' | _ -> opener
    in
    let rec go i depth =
      if i >= length then length
      else
        match text.[i] with
        | ('\'' | '"' | '`') as quote ->
            let rec string_go j =
              if j >= length then length
              else if text.[j] = '\\' then string_go (j + 2)
              else if text.[j] = quote then j + 1
              else string_go (j + 1)
            in
            go (string_go (i + 1)) depth
        | '/' when i + 1 < length && text.[i + 1] = '/' ->
            let rec comment_go j =
              if j >= length || text.[j] = '\n' then j
              else comment_go (j + 1)
            in
            go (comment_go i) depth
        | '/' when i + 1 < length && text.[i + 1] = '*' ->
            let rec comment_go j =
              if j + 1 >= length then length
              else if text.[j] = '*' && text.[j + 1] = '/' then j + 2
              else comment_go (j + 1)
            in
            go (comment_go i) depth
        | c when c = opener -> go (i + 1) (depth + 1)
        | c when c = closer ->
            if depth = 1 then i + 1 else go (i + 1) (depth - 1)
        | _ -> go (i + 1) depth
    in
    go index 0
  in
  let rec go index =
    if index >= length then ()
    else
      let c = text.[index] in
      if c = '\'' || c = '"' || c = '`' then begin
        let rec string_go j =
          if j >= length then length
          else if text.[j] = '\\' then string_go (j + 2)
          else if text.[j] = c then j + 1
          else string_go (j + 1)
        in
        let stop = string_go (index + 1) in
        Buffer.add_substring buffer text index (stop - index);
        go stop
      end
      else if c = '/' && index + 1 < length && text.[index + 1] = '/' then begin
        let rec comment_go j =
          if j >= length || text.[j] = '\n' then j else comment_go (j + 1)
        in
        Buffer.add_char buffer ' ';
        go (comment_go index)
      end
      else if c = '/' && index + 1 < length && text.[index + 1] = '*' then begin
        let rec comment_go j =
          if j + 1 >= length then length
          else if text.[j] = '*' && text.[j + 1] = '/' then j + 2
          else comment_go (j + 1)
        in
        Buffer.add_char buffer ' ';
        go (comment_go index)
      end
      else if word_at index "get" then begin
        let name_start = skip_space (index + 3) in
        let name_end = ident_end name_start in
        let paren = skip_space name_end in
        if
          name_end > name_start && paren < length && text.[paren] = '('
        then
          let after_paren = balanced paren in
          let brace = skip_space after_paren in
          if brace < length && text.[brace] = '{' then
            let after_brace = balanced brace in
            let body =
              String.sub text (brace + 1) (after_brace - brace - 2)
            in
            let body = trim body in
            if
              String.length body > 6
              && String.sub body 0 6 = "return"
              && not (ident_char body.[6])
            then begin
              let expr = trim (String.sub body 6 (String.length body - 6)) in
              let expr =
                if expr <> "" && expr.[String.length expr - 1] = ';' then
                  trim (String.sub expr 0 (String.length expr - 1))
                else expr
              in
              Buffer.add_substring buffer text name_start
                (name_end - name_start);
              Buffer.add_string buffer ": ";
              Buffer.add_string buffer expr;
              go after_brace
            end
            else begin
              Buffer.add_char buffer c;
              go (index + 1)
            end
          else begin
            Buffer.add_char buffer c;
            go (index + 1)
          end
        else begin
          Buffer.add_char buffer c;
          go (index + 1)
        end
      end
      else if word_at index "function" then begin
        let after_name = ident_end (skip_space (index + 8)) in
        let paren = skip_space after_name in
        if paren < length && text.[paren] = '(' then
          let brace = skip_space (balanced paren) in
          if brace < length && text.[brace] = '{' then begin
            Buffer.add_string buffer "null";
            go (balanced brace)
          end
          else begin
            Buffer.add_char buffer c;
            go (index + 1)
          end
        else begin
          Buffer.add_char buffer c;
          go (index + 1)
        end
      end
      else if word_at index "class" then begin
        let rec find_brace i =
          if i >= length then length
          else if text.[i] = '{' then i
          else if text.[i] = ',' || text.[i] = '}' then length
          else find_brace (i + 1)
        in
        let brace = find_brace (index + 5) in
        if brace < length then begin
          Buffer.add_string buffer "null";
          go (balanced brace)
        end
        else begin
          Buffer.add_char buffer c;
          go (index + 1)
        end
      end
      else if word_at index "new" || word_at index "Symbol" then begin
        let start = if word_at index "new" then index + 3 else index + 6 in
        let rec member i =
          let stop = ident_end (skip_space i) in
          let dot = skip_space stop in
          if dot < length && text.[dot] = '.' then member (dot + 1)
          else stop
        in
        let after = member start in
        let paren = skip_space after in
        Buffer.add_string buffer "null";
        if paren < length && text.[paren] = '(' then go (balanced paren)
        else go after
      end
      else if c = '(' then begin
        let after = balanced index in
        let arrow = skip_space after in
        if
          arrow + 1 < length && text.[arrow] = '=' && text.[arrow + 1] = '>'
        then begin
          let body = skip_space (arrow + 2) in
          Buffer.add_string buffer "null";
          if body < length && text.[body] = '{' then go (balanced body)
          else
            let rec expr_go i depth =
              if i >= length then i
              else if depth = 0 && List.mem text.[i] [ ','; '}'; ']' ] then i
              else if List.mem text.[i] [ '('; '{'; '[' ] then
                expr_go (balanced i) depth
              else expr_go (i + 1) depth
            in
            go (expr_go body 0)
        end
        else begin
          Buffer.add_char buffer c;
          go (index + 1)
        end
      end
      else if c = '/' then begin
        (* A regex literal where a value is expected. *)
        let previous =
          let contents = Buffer.contents buffer in
          let rec find i =
            if i < 0 then None
            else if List.mem contents.[i] [ ' '; '\t'; '\n'; '\r' ] then
              find (i - 1)
            else Some contents.[i]
          in
          find (String.length contents - 1)
        in
        match previous with
        | Some (':' | ',' | '[' | '{' | '(' | '=' | '!' | '&' | '|' | '?'
               | ';')
        | None ->
            let rec regex_go i in_class =
              if i >= length then length
              else if text.[i] = '\\' then regex_go (i + 2) in_class
              else if text.[i] = '[' then regex_go (i + 1) true
              else if text.[i] = ']' then regex_go (i + 1) false
              else if text.[i] = '/' && not in_class then
                let rec flags j =
                  if j < length && ident_char text.[j] then flags (j + 1)
                  else j
                in
                flags (i + 1)
              else if text.[i] = '\n' then i
              else regex_go (i + 1) in_class
            in
            Buffer.add_string buffer "null";
            go (regex_go (index + 1) false)
        | _ ->
            Buffer.add_char buffer c;
            go (index + 1)
      end
      else begin
        Buffer.add_char buffer c;
        go (index + 1)
      end
  in
  go 0;
  Buffer.contents buffer

let parse_flow ?(js = false) text =
  let length = String.length text in
  let pos = ref 0 in
  let skip_space () =
    let rec go () =
      if !pos < length then
        match text.[!pos] with
        | ' ' | '\t' | '\n' | '\r' ->
            incr pos;
            go ()
        | '#' ->
            while !pos < length && text.[!pos] <> '\n' do
              incr pos
            done;
            go ()
        | _ -> ()
    in
    go ()
  in
  let quoted () =
    let quote = text.[!pos] in
    incr pos;
    let buffer = Buffer.create 16 in
    let rec go () =
      if !pos >= length then None
      else
        let c = text.[!pos] in
        if (quote = '"' || js) && c = '\\' && !pos + 1 < length then begin
          Buffer.add_char buffer c;
          Buffer.add_char buffer text.[!pos + 1];
          pos := !pos + 2;
          go ()
        end
        else if c = quote then
          if quote = '\'' && !pos + 1 < length && text.[!pos + 1] = '\'' then begin
            Buffer.add_string buffer "''";
            pos := !pos + 2;
            go ()
          end
          else begin
            incr pos;
            Some (Buffer.contents buffer)
          end
        else begin
          Buffer.add_char buffer c;
          incr pos;
          go ()
        end
    in
    match go () with
    | None -> None
    | Some raw ->
        if js then
          if quote = '`' then js_template raw else js_unescape raw
        else
          match
            yaml_unquote (String.make 1 quote ^ raw ^ String.make 1 quote)
          with
          | Some value -> Some value
          | None -> if quote = '"' then None else Some raw
  in
  (* A colon inside a flow plain scalar value is part of the
     scalar when what follows is not blank or a flow indicator
     (js-yaml readPlainScalar, par734): 2020-01-01T10:00:00Z,
     a sexagesimal 1:30 and http://host are single scalars in
     flow, while a colon followed by a space still ends the
     scalar (a mapping separator). Mapping keys keep stopping
     at every colon, as before. *)
  let plain ?(colon = false) stop_chars =
    let start = !pos in
    while
      !pos < length
      && (not (String.contains stop_chars text.[!pos])
          || colon && text.[!pos] = ':' && !pos + 1 < length
             && not (String.contains " \t\n,]}" text.[!pos + 1]))
      && not
           (text.[!pos] = '#'
           && !pos > start
           && (text.[!pos - 1] = ' ' || text.[!pos - 1] = '\t'))
    do
      incr pos
    done;
    trim (String.sub text start (!pos - start))
  in
  let rec value () =
    skip_space ();
    if !pos >= length then None
    else if text.[!pos] = '*' then begin
      incr pos;
      let start = !pos in
      while
        !pos < length
        && not (String.contains " \t\n,]}" text.[!pos])
      do
        incr pos
      done;
      Hashtbl.find_opt yaml_anchors
        (String.sub text start (!pos - start))
    end
    else if text.[!pos] = '&' || text.[!pos] = '!' then begin
      let start = !pos in
      if
        text.[!pos] = '!' && !pos + 1 < length && text.[!pos + 1] = '<'
      then begin
        while !pos < length && text.[!pos] <> '>' do
          incr pos
        done;
        if !pos < length then incr pos
      end
      else
        while
          !pos < length
          && not (String.contains " \t\n[{,]}" text.[!pos])
        do
          incr pos
        done;
      let token = String.sub text start (!pos - start) in
      (* !!int, !!float and !!binary resolve on the plain scalar
         text itself (par732/par733/par736), as in yaml_scalar:
         [!!int 1.0] and [!!float 0x10] are parse errors even
         though the untagged scalars are numbers, and
         [!!binary ~] / [!!binary 1e3] do not resolve while
         [!!binary 0012] constructs a Buffer. Capture the raw
         text (and an anchor after the tag) before the untagged
         resolution loses it; quoted and collection nodes
         keep the yaml_apply_tag path, and an alias node
         under the tag errors below (par743). *)
      let flow_anchor = ref None in
      let plain_text =
        if
          (not js) && token.[0] = '!'
          && List.mem (yaml_normalize_tag (Some token))
               [ Some "!!int"; Some "!!float"; Some "!!binary" ]
        then begin
          skip_space ();
          if !pos < length && text.[!pos] = '&' then begin
            let anchor_start = !pos in
            while
              !pos < length
              && not (String.contains " \t\n[{,]}" text.[!pos])
            do
              incr pos
            done;
            flow_anchor :=
              Some
                (String.sub text (anchor_start + 1)
                   (!pos - anchor_start - 1));
            skip_space ()
          end;
          if
            !pos < length
            && not (String.contains "[{\"'*&!]},#" text.[!pos])
          then Some (plain ~colon:true ",]}:")
          else None
        end
        else None
      in
      match plain_text with
      | Some raw ->
          if yaml_plain_invalid raw then None
          else
            let parsed = yaml_apply_tag (Some token) (YString raw) in
            (match !flow_anchor with
             | Some name when parsed <> YInvalid ->
                 Hashtbl.replace yaml_anchors name parsed
             | _ -> ());
            if parsed = YInvalid then None else Some parsed
      | None -> (
          (* An alias node under this anchor/tag property (or
             under a second property the recursion reads) is
             js-yaml's "alias node should not have any
             properties" error, in flow as in block (par743). *)
          skip_space ();
          if (not js) && !pos < length && text.[!pos] = '*' then None
          else
          match value () with
          | None -> None
          | Some parsed ->
              let parsed =
                if token.[0] = '!' then yaml_apply_tag (Some token) parsed
                else parsed
              in
              if token.[0] = '&' && parsed <> YInvalid then
                Hashtbl.replace yaml_anchors
                  (String.sub token 1 (String.length token - 1))
                  parsed;
              (match !flow_anchor with
               | Some name when parsed <> YInvalid ->
                   Hashtbl.replace yaml_anchors name parsed
               | _ -> ());
              (* A nested tag that cannot resolve its node fails
                 the whole flow collection, as js-yaml errors
                 (par728); the js engine keeps YInvalid for
                 undefined. *)
              if (not js) && parsed = YInvalid then None else Some parsed)
    end
    else
      match text.[!pos] with
      | '[' -> sequence ()
      | '{' -> mapping ()
      | ('"' | '\'') as _quote -> (
          match quoted () with
          | Some text_value -> Some (YString text_value)
          | None -> None)
      | '`' when js -> (
          match quoted () with
          | Some text_value -> Some (YString text_value)
          | None -> None)
      | _ ->
          let raw = plain ~colon:(not js) ",]}:" in
          if js then
            if raw = "undefined" then Some YInvalid
            else if raw = "NaN" then Some (YNumber nan)
            else if raw = "Infinity" then Some (YNumber infinity)
            else if raw = "-Infinity" then Some (YNumber neg_infinity)
            else if
              String.length raw >= 2
              && raw.[String.length raw - 1] = 'n'
              && String.for_all yaml_is_digit
                   (String.sub raw 0 (String.length raw - 1))
            then Some YOther
            else if
              let rec contains_arrow i =
                i + 1 < String.length raw
                && (raw.[i] = '=' && raw.[i + 1] = '>'
                   || contains_arrow (i + 1))
              in
              contains_arrow 0
            then Some YOther
            else Some (yaml_plain raw)
          else if yaml_plain_invalid raw then None
          else Some (yaml_plain raw)
  and sequence () =
    incr pos;
    skip_space ();
    if !pos < length && text.[!pos] = ']' then begin
      incr pos;
      Some (YList [])
    end
    else
      let rec items acc =
        match value () with
        | None -> None
        | Some item -> (
            skip_space ();
            if !pos >= length then None
            else
              match text.[!pos] with
              | ',' ->
                  incr pos;
                  skip_space ();
                  if !pos < length && text.[!pos] = ']' then begin
                    incr pos;
                    Some (YList (List.rev (item :: acc)))
                  end
                  else items (item :: acc)
              | ']' ->
                  incr pos;
                  Some (YList (List.rev (item :: acc)))
              | _ -> None)
      in
      items []
  and mapping () =
    incr pos;
    skip_space ();
    if !pos < length && text.[!pos] = '}' then begin
      incr pos;
      Some (YMap [])
    end
    else
      let rec entries acc =
        skip_space ();
        let key =
          if
            !pos < length
            && (text.[!pos] = '"' || text.[!pos] = '\''
               || js && text.[!pos] = '`')
          then quoted ()
          else
            let raw = plain ":,}" in
            if raw = "" then None
            else if js then Some raw
            else yaml_alias_key raw
        in
        match key with
        | None -> None
        | Some key -> (
            skip_space ();
            if !pos >= length || text.[!pos] <> ':' then None
            else begin
              incr pos;
              match value () with
              | None -> None
              | Some entry -> (
                  skip_space ();
                  if !pos >= length then None
                  else
                    match text.[!pos] with
                    | ',' ->
                        incr pos;
                        skip_space ();
                        if !pos < length && text.[!pos] = '}' then begin
                          incr pos;
                          yaml_finish_map
                            (List.rev
                               (List.filter
                                  (fun (_, entry) -> not (js && entry = YInvalid))
                                  ((key, entry) :: acc)))
                        end
                        else entries ((key, entry) :: acc)
                    | '}' ->
                        incr pos;
                        yaml_finish_map
                            (List.rev
                               (List.filter
                                  (fun (_, entry) -> not (js && entry = YInvalid))
                                  ((key, entry) :: acc)))
                    | _ -> None)
            end)
      in
      entries []
  and yaml_plain raw = yaml_resolve_plain raw
  in
  match value () with
  | None -> None
  | Some parsed ->
      skip_space ();
      let rest =
        if !pos >= length then ""
        else trim (String.sub text !pos (length - !pos))
      in
      let rest =
        if rest <> "" && rest.[0] = '#' then "" else rest
      in
      Some (parsed, rest)

(* Bracket scan mirroring config/markdown.ts scanFlow: quotes only open
   after a delimiter, a comment ends the scan. *)
type flow_status = Flow_closed of int | Flow_open | Flow_invalid

let scan_flow text =
  let length = String.length text in
  let stack = ref [] in
  let quote = ref None in
  let result = ref Flow_open in
  let index = ref 0 in
  while !result = Flow_open && !index < length do
    let c = text.[!index] in
    (match !quote with
     | Some '"' ->
         if c = '\\' then index := !index + 2
         else begin
           if c = '"' then quote := None;
           incr index
         end
     | Some '\'' ->
         if c = '\'' && !index + 1 < length && text.[!index + 1] = '\'' then
           index := !index + 2
         else begin
           if c = '\'' then quote := None;
           incr index
         end
     | _ ->
         if
           (c = '"' || c = '\'')
           && (!index = 0
              || String.contains " \t\n[{,:" text.[!index - 1])
         then begin
           quote := Some c;
           incr index
         end
         else if
           c = '#'
           && (!index = 0 || String.contains " \t\n" text.[!index - 1])
         then
           while !index < length && text.[!index] <> '\n' do
             incr index
           done
         else if c = '[' then begin
           stack := ']' :: !stack;
           incr index
         end
         else if c = '{' then begin
           stack := '}' :: !stack;
           incr index
         end
         else if c = ']' || c = '}' then
           match !stack with
           | top :: rest when top = c ->
               stack := rest;
               if rest = [] then result := Flow_closed !index
               else incr index
           | _ -> result := Flow_invalid
         else incr index)
  done;
  !result

(* Is this value an unclosed flow collection (more lines may close it)? *)
let flow_open value =
  let value = trim value in
  value <> ""
  && (value.[0] = '[' || value.[0] = '{')
  && scan_flow value = Flow_open

let yaml_scalar raw =
  let anchor, tag, value = yaml_split_prefix raw in
  let parsed =
    if
      (* An alias node carries no properties of its own: js-yaml
         throws "alias node should not have any properties" for
         a tag or an anchor on *alias, whatever the tag would
         resolve the aliased value as (par743; this supersedes
         the par731/par735/par736 aliased-content model). The
         markdown.ts sanitize recovery for a top-level line
         whose value contains a colon lives in parse_value. *)
      value <> "" && value.[0] = '*'
      && (anchor <> None || tag <> None)
    then YInvalid
    else if
      (* An unknown verbatim tag recovers as the literal text
         (config/markdown.ts sanitize fallback, par171). *)
      match tag with
      | Some token ->
          String.length token > 3
          && String.sub token 0 2 = "!<"
          && String.contains token ':'
          && not (yaml_verbatim_known token)
      | None -> false
    then YString (trim raw)
    else if value = "" then
      (* A bare anchor/tag with the node on following lines is handled
         by the block parser; alone it is null, except !!str, which
         is the empty string (par171). *)
      (match tag with
       | Some ("!!str" | "!<tag:yaml.org,2002:str>" | "!") -> YString ""
       | _ -> YNull)
    else if value.[0] = '#' then YNull
    else if yaml_plain_invalid value then YInvalid
    else if value.[0] = '*' then
      (* The alias name is one token; only a comment may follow
         it. An undefined name is js-yaml's "unidentified
         alias" parse error. Redefining an anchor name is not
         an error: the table holds the most recent definition,
         and an alias already read keeps the value it read
         (par743). *)
      let stop =
        let rec find index =
          if index >= String.length value then index
          else if value.[index] = ' ' || value.[index] = '\t' then index
          else find (index + 1)
        in
        find 1
      in
      let rest =
        trim (String.sub value stop (String.length value - stop))
      in
      if rest <> "" && rest.[0] <> '#' then YInvalid
      else
        match
          Hashtbl.find_opt yaml_anchors
            (String.sub value 1 (stop - 1))
        with
        | Some aliased -> aliased
        | None -> YInvalid
    else if value.[0] = '[' || value.[0] = '{' then
      match scan_flow value with
      | Flow_invalid | Flow_open -> YInvalid
      | Flow_closed close ->
          let rest =
            trim
              (String.sub value (close + 1)
                 (String.length value - close - 1))
          in
          if rest <> "" && rest.[0] <> '#' then
            (* A leading tag with trailing text recovers as a string. *)
            YString value
          else
            match parse_flow value with
            | Some (parsed, "") -> parsed
            | _ -> YInvalid
    else if value.[0] = '"' || value.[0] = '\'' then
      (* A quoted scalar must close, and only a comment may follow
         it; unclosed quotes and trailing junk are js-yaml parse
         errors (par193 dual-serve). *)
      match yaml_quoted_scan value with
      | Some (text, rest) ->
          let rest = trim rest in
          if rest = "" || rest.[0] = '#' then YString text else YInvalid
      | None -> YInvalid
    else
      let value =
        (* A trailing comment ends a plain scalar. *)
        let rec find index =
          if index + 1 >= String.length value then None
          else if value.[index] = ' ' && value.[index + 1] = '#' then
            Some index
          else find (index + 1)
        in
        match find 0 with
        | Some index -> trim (String.sub value 0 index)
        | None -> value
      in
      if yaml_nonprintable value then YInvalid
      else yaml_resolve_plain value
  in
  let parsed =
    match tag with
    | Some token
      when String.length token > 3
           && String.sub token 0 2 = "!<"
           && String.contains token ':'
           && not (yaml_verbatim_known token) ->
        parsed
    | Some token
      when (yaml_normalize_tag (Some token) = Some "!!binary"
           || yaml_normalize_tag (Some token) = Some "!!int"
           || yaml_normalize_tag (Some token) = Some "!!float")
           && value <> ""
           && (not (List.mem value.[0] [ '['; '{'; '*'; '#' ]))
           && parsed <> YInvalid ->
        (* !!binary, !!int and !!float resolve on the scalar text
           itself (par731/par732/par733), which the parsed value
           no longer carries: !!binary ~ and !!binary false do
           not resolve, !!binary null and !!binary 0012 do,
           !!int 1.0 / !!int 1e3 do not resolve even though the
           untagged plain scalar is integer-valued, and
           !!float 0x10 does not resolve while !!float 010
           constructs decimal 10. A quoted scalar resolves on
           its unquoted text. A collection node falls through to
           yaml_apply_tag, which rejects it (par729); an alias
           node under a tag is already YInvalid above (par743). *)
        let text =
          match parsed with
          | YString text when value.[0] = '"' || value.[0] = '\'' -> text
          | _ ->
              let rec find index =
                if index + 1 >= String.length value then value
                else if value.[index] = ' ' && value.[index + 1] = '#'
                then trim (String.sub value 0 index)
                else find (index + 1)
              in
              find 0
        in
        if yaml_normalize_tag (Some token) = Some "!!binary" then
          if yaml_binary_resolves text then YOther else YInvalid
        else yaml_apply_tag tag (YString text)
    | Some ("!!str" | "!<tag:yaml.org,2002:str>" | "!")
      when value <> "" && value.[0] <> '"' && value.[0] <> '\''
           && parsed <> YInvalid
           && (match parsed with YList _ | YMap _ -> false | _ -> true) ->
        (* !!str keeps the raw scalar text: !!str ~ is "~", not
           "null" (par171). A trailing comment still ends it. A
           collection node is not a scalar: it falls through to
           yaml_apply_tag, which rejects it (par729). *)
        let rec find index =
          if index + 1 >= String.length value then value
          else if value.[index] = ' ' && value.[index + 1] = '#' then
            trim (String.sub value 0 index)
          else find (index + 1)
        in
        YString (find 0)
    | _ -> yaml_apply_tag tag parsed
  in
  (* A node that failed to resolve registers no anchor: where
     the markdown.ts sanitize retry recovers the line as a
     literal, the rewrite drops the anchor, and an earlier
     definition of the same name stays in force (par743). *)
  (match anchor with
   | Some name when parsed <> YInvalid ->
       Hashtbl.replace yaml_anchors name parsed
   | _ -> ());
  parsed

let rec yaml_to_json = function
  | YString value -> Json.String value
  | YDate value -> Json.String value
  | YBool value -> Json.Bool value
  | YNumber value ->
      Json.Number
        (if Float.is_integer value && abs_float value < 1e15 then
           string_of_int (int_of_float value)
         else
           let text = Printf.sprintf "%.15g" value in
           text)
  | YNull | YOther | YInvalid -> Json.Null
  | YList items -> Json.Array (List.map yaml_to_json items)
  | YMap entries ->
      Json.Object (List.map (fun (key, value) -> (key, yaml_to_json value)) entries)

type frontmatter = {
  fields : (string * yaml_value) list;
  metadata : (string * yaml_value) list;
}

(* Indentation-based YAML subset for frontmatter: block mappings and
   sequences, flow collections (possibly multi-line), block scalars,
   quoted and plain scalars. Returns [None] for unparseable
   frontmatter; no frontmatter yields empty fields and the whole
   content as body. *)
let parse_markdown content =
  Hashtbl.clear yaml_anchors;
  (* gray-matter strips a UTF-8 BOM before frontmatter detection. *)
  let content =
    if
      String.length content >= 3
      && content.[0] = '\xef' && content.[1] = '\xbb' && content.[2] = '\xbf'
    then String.sub content 3 (String.length content - 3)
    else content
  in
  let lines = String.split_on_char '\n' content in
  let strip_cr line =
    if line <> "" && line.[String.length line - 1] = '\r' then
      String.sub line 0 (String.length line - 1)
    else line
  in
  (* gray-matter opening delimiter: [---] plus an optional engine
     name (yaml/yml/Yaml, json, js/javascript; par160 dual-serve).
     [----] is not a delimiter; an unknown engine is unparseable.
     The closing delimiter is any line starting [---], and the
     rest of that line leads the body (par141/par160). *)
  let starts_dashes line =
    String.length line >= 3 && String.sub line 0 3 = "---"
  in
  let opening =
    match lines with
    | first :: _ ->
        let first = strip_cr first in
        if
          starts_dashes first
          && (String.length first = 3 || first.[3] <> '-')
        then
          let lang =
            trim (String.sub first 3 (String.length first - 3))
          in
          Some
            (match lang with
             | "" | "yaml" | "yml" | "Yaml" -> `Yaml
             | "json" -> `Json
             | "js" | "javascript" -> `Js
             | _ -> `Unknown)
        else None
    | [] -> None
  in
  if
    (not (String.contains content '\n'))
    && starts_dashes content
  then
    (* A lone [---] line, or a CR-only file ending in CR, yields
       empty frontmatter and empty body; otherwise the opener is
       unclosed (par160 dual-serve). *)
    if
      content = "---"
      || (content <> "" && content.[String.length content - 1] = '\r')
    then Some ({ fields = []; metadata = [] }, "")
    else None
  else
  match (lines, opening) with
  | _ :: _, Some `Unknown -> None
  | _first :: rest, Some engine -> (
      let rec find_close acc = function
        | [] -> None
        | line :: tail ->
            if starts_dashes (strip_cr line) then
              (* The body starts right after the three dashes, so
                 trailing spaces on the closing delimiter lead the
                 content (gray-matter, par141 dual-serve). *)
              let stripped = strip_cr line in
              let rest =
                String.sub stripped 3 (String.length stripped - 3)
              in
              Some
                ( List.rev acc,
                  if rest = "" then tail else rest :: tail )
            else find_close (strip_cr line :: acc) tail
      in
      match find_close [] rest with
      | None -> None
      | Some (yaml_lines, body_lines) -> (
          match engine with
          | `Json | `Js ->
              let text = String.concat "\n" yaml_lines in
              let rec of_json = function
                | Json.Null -> YNull
                | Json.Bool value -> YBool value
                | Json.Number raw ->
                    YNumber (Option.value (float_of_string_opt raw) ~default:0.)
                | Json.String value -> YString value
                | Json.Array items -> YList (List.map of_json items)
                | Json.Object entries ->
                    YMap
                      (List.map (fun (key, value) -> (key, of_json value)) entries)
              in
              let fields =
                match engine with
                | `Json -> (
                    (* gray-matter json is strict JSON.parse, not
                       JSONC: reject comments and trailing commas
                       outside strings. *)
                    let strict =
                      let rec scan index in_string escaped =
                        if index >= String.length text then true
                        else if in_string then
                          if escaped then scan (index + 1) true false
                          else if text.[index] = '\\' then
                            scan (index + 1) true true
                          else if text.[index] = '"' then
                            scan (index + 1) false false
                          else scan (index + 1) true false
                        else if text.[index] = '"' then
                          scan (index + 1) true false
                        else if
                          text.[index] = '/'
                          && index + 1 < String.length text
                          && (text.[index + 1] = '/'
                             || text.[index + 1] = '*')
                        then false
                        else if text.[index] = ',' then
                          let rec skip i =
                            if
                              i < String.length text
                              && List.mem text.[i] [ ' '; '\t'; '\n'; '\r' ]
                            then skip (i + 1)
                            else i
                          in
                          let next = skip (index + 1) in
                          if
                            next < String.length text
                            && (text.[next] = '}' || text.[next] = ']')
                          then false
                          else scan (index + 1) false false
                        else scan (index + 1) false false
                      in
                      scan 0 false false
                    in
                    if not strict then None
                    else
                      match Json.parse text with
                      | Ok (Json.Object entries) ->
                          Some
                            (List.map
                               (fun (key, value) -> (key, of_json value))
                               entries)
                      | _ -> None)
                | `Js ->
                    (* The original evaluates [return <text>]: a line
                       terminator (or // comment) before the first
                       token triggers ASI and returns undefined
                       (par171). *)
                    let rec leading index =
                      if index >= String.length text then `Empty
                      else
                        match text.[index] with
                        | ' ' | '\t' | '\n' | '\r' -> leading (index + 1)
                        | '/'
                          when index + 1 < String.length text
                               && text.[index + 1] = '/' ->
                            `Asi
                        | '/'
                          when index + 1 < String.length text
                               && text.[index + 1] = '*' ->
                            let rec comment i =
                              if i + 1 >= String.length text then `Empty
                              else if text.[i] = '\n' then `Asi
                              else if text.[i] = '*' && text.[i + 1] = '/'
                              then leading (i + 2)
                              else comment (i + 1)
                            in
                            comment (index + 2)
                        | _ -> `Token
                    in
                    if leading 0 <> `Token then None
                    else
                    let text = trim text in
                    let text =
                      if
                        text <> ""
                        && text.[String.length text - 1] = ';'
                      then trim (String.sub text 0 (String.length text - 1))
                      else text
                    in
                    let text =
                      if
                        String.length text >= 2
                        && text.[0] = '('
                        && text.[String.length text - 1] = ')'
                      then
                        trim (String.sub text 1 (String.length text - 2))
                      else text
                    in
                    (match parse_flow ~js:true (js_preprocess text) with
                     | Some (YMap entries, "") -> Some entries
                     | _ -> None)
                | `Yaml | `Unknown -> None
              in
              (match fields with
               | None -> None
               | Some fields ->
                   let metadata =
                     match List.assoc_opt "metadata" fields with
                     | Some (YMap entries) -> entries
                     | _ -> []
                   in
                   Some
                     ( { fields; metadata },
                       String.concat "\n" body_lines ))
          | `Unknown -> None
          | `Yaml ->
          let indent_of line =
            let rec go index =
              if index < String.length line && line.[index] = ' ' then
                go (index + 1)
              else index
            in
            go 0
          in
          let is_blank line =
            let trimmed = trim line in
            trimmed = "" || trimmed.[0] = '#'
          in
          let lines = ref yaml_lines in
          let peek () =
            let rec skip = function
              | line :: tail when is_blank line -> skip tail
              | remaining -> remaining
            in
            lines := skip !lines;
            match !lines with line :: _ -> Some line | [] -> None
          in
          let advance () =
            match !lines with _ :: tail -> lines := tail | [] -> ()
          in
          let entry_of text =
            (* key: value, where the key is a plain or quoted token. *)
            let length = String.length text in
            if length > 0 && (text.[0] = '"' || text.[0] = '\'') then
              let quote = text.[0] in
              let rec close index =
                if index >= length then None
                else if text.[index] = quote then Some index
                else close (index + 1)
              in
              match close 1 with
              | Some index
                when index + 1 < length && text.[index + 1] = ':' ->
                  let key =
                    Option.value
                      (yaml_unquote (String.sub text 0 (index + 1)))
                      ~default:""
                  in
                  Some
                    ( key,
                      String.sub text (index + 2) (length - index - 2) )
              | _ -> None
            else
              (* Plain keys may contain spaces; the colon must be
                 followed by a space or end of line (key:value is a
                 plain scalar in YAML). *)
              let rec find_colon index =
                if index >= length then None
                else if
                  text.[index] = ':'
                  && (index + 1 = length
                     || text.[index + 1] = ' '
                     || text.[index + 1] = '\t')
                then Some index
                else find_colon (index + 1)
              in
              match find_colon 0 with
              | None -> None
              | Some colon ->
                  let key = trim (String.sub text 0 colon) in
                  if
                    key = "" || yaml_nonprintable key || key.[0] = '['
                    || key.[0] = '{'
                    || List.mem key.[0] [ '@'; '`'; '%'; ','; ']'; '}' ]
                    || key.[0] = '-' && String.length key > 1 && key.[1] = ' '
                  then None
                  else
                    Some
                      ( key,
                        String.sub text (colon + 1) (length - colon - 1) )
          in
          let block_scalar header indent =
            (* | / > with chomping (- strip, + keep, default clip),
               an explicit indent digit, and an optional comment. *)
            let folded = String.length header > 0 && header.[0] = '>' in
            let chomp =
              (* Only the indicator characters count; a - or + in the
                 trailing comment is not chomping (par171). *)
              let rec scan index =
                if index >= String.length header then `Clip
                else
                  match header.[index] with
                  | '-' -> `Strip
                  | '+' -> `Keep
                  | '1' .. '9' -> scan (index + 1)
                  | _ -> `Clip
              in
              scan 1
            in
            let explicit_indent =
              let rec find index =
                if index >= String.length header then None
                else if header.[index] >= '1' && header.[index] <= '9' then
                  Some (indent + (Char.code header.[index] - 48))
                else if header.[index] = '#' then None
                else find (index + 1)
              in
              find 1
            in
            let collected = ref [] in
            let block_indent = ref explicit_indent in
            let rec collect () =
              match !lines with
              | [] -> ()
              | line :: tail ->
                  if trim line = "" then begin
                    collected := "" :: !collected;
                    lines := tail;
                    collect ()
                  end
                  else if indent_of line > indent then begin
                    (match !block_indent with
                     | None -> block_indent := Some (indent_of line)
                     | Some _ -> ());
                    collected := line :: !collected;
                    lines := tail;
                    collect ()
                  end
            in
            collect ();
            let at_document_end = !lines = [] in
            let dedent =
              match !block_indent with Some value -> value | None -> indent + 2
            in
            let body =
              List.rev !collected
              |> List.map (fun line ->
                     if String.length line >= dedent then
                       String.sub line dedent (String.length line - dedent)
                     else if trim line = "" then ""
                     else
                       String.sub line (indent_of line)
                         (String.length line - indent_of line))
            in
            let trailing_blanks =
              List.fold_left
                (fun (count, seen) line ->
                  if line = "" && not seen then (count + 1, false)
                  else (count, true))
                (0, false) (List.rev body)
              |> fst
            in
            let rec drop_trailing_blank = function
              | [] -> []
              | "" :: tail when List.for_all (fun line -> line = "") tail ->
                  []
              | head :: tail -> head :: drop_trailing_blank tail
            in
            let core = drop_trailing_blank body in
            let text =
              if folded then
                (* Fold single newlines to spaces; blank lines and
                   more-indented lines keep their breaks. *)
                let rec fold acc = function
                  | [] -> acc
                  | [ line ] -> acc ^ line
                  | line :: (next :: _ as rest) ->
                      if line = "" then
                        (* The break before a blank line was already
                           emitted; extra blanks add one each. *)
                        if next = "" then fold (acc ^ "\n") rest
                        else fold acc rest
                      else if next = "" then fold (acc ^ line ^ "\n") rest
                      else if
                        String.length line > 0 && line.[0] = ' '
                        || String.length next > 0 && next.[0] = ' '
                      then fold (acc ^ line ^ "\n") rest
                      else fold (acc ^ line ^ " ") rest
                in
                fold "" core
              else String.concat "\n" core
            in
            match chomp with
            | `Strip -> text
            | `Clip -> if text = "" then text else text ^ "\n"
            | `Keep ->
                if text = "" then String.make trailing_blanks '\n'
                else if at_document_end then
                  (* Trailing blank lines at the end of the
                     frontmatter document lose one break in
                     js-yaml (par160 dual-serve). *)
                  text ^ String.make (max 1 trailing_blanks) '\n'
                else text ^ "\n" ^ String.make trailing_blanks '\n'
          in
          let rec parse_node indent =
            match peek () with
            | None -> Some YNull
            | Some line ->
                let line_indent = indent_of line in
                if line_indent < indent then Some YNull
                else
                  let text =
                    String.sub line line_indent
                      (String.length line - line_indent)
                  in
                  if text <> "" && (text.[0] = '{' || text.[0] = '[') then begin
                    (* A flow collection as the whole node, e.g. a
                       flow-map frontmatter (par171). *)
                    advance ();
                    let joined = ref text in
                    let rec join () =
                      if not (flow_open !joined) then ()
                      else
                        match !lines with
                        | [] -> ()
                        | line :: tail ->
                            lines := tail;
                            joined := !joined ^ "\n" ^ line;
                            join ()
                    in
                    join ();
                    match yaml_scalar !joined with
                    | YInvalid -> None
                    | value -> Some value
                  end
                  else if text = "-" || String.length text >= 2 && String.sub text 0 2 = "- " then
                    parse_sequence line_indent
                  else if
                    entry_of text <> None || text = "?"
                    || String.length text >= 2
                       && String.sub text 0 2 = "? "
                  then parse_mapping line_indent
                  else None
          and parse_mapping indent =
            let rec entries acc =
              match peek () with
              | None -> yaml_finish_map (List.rev acc)
              | Some line ->
                  let line_indent = indent_of line in
                  if line_indent <> indent then yaml_finish_map (List.rev acc)
                  else
                    let text =
                      String.sub line line_indent
                        (String.length line - line_indent)
                    in
                    if
                      text = "?"
                      || String.length text >= 2
                         && String.sub text 0 2 = "? "
                    then begin
                      (* Explicit key: ? key, then : value. *)
                      advance ();
                      let key_text =
                        if text = "?" then ""
                        else trim (String.sub text 2 (String.length text - 2))
                      in
                      (* An alias key with a property, or an
                         undefined alias key, is a parse error
                         (par743). *)
                      let key =
                        match yaml_alias_key key_text with
                        | None -> None
                        | Some _ ->
                            Some
                              (match yaml_scalar key_text with
                               | YString value -> value
                               | YBool value -> string_of_bool value
                               | YNumber value ->
                                   if Float.is_integer value then
                                     string_of_int (int_of_float value)
                                   else Printf.sprintf "%g" value
                               | _ -> key_text)
                      in
                      let colon_line =
                        match peek () with
                        | Some line
                          when indent_of line = indent
                               && (trim line = ":"
                                  || String.length (trim line) >= 2
                                     && String.sub (trim line) 0 2 = ": ") ->
                            Some line
                        | _ -> None
                      in
                      match (key, colon_line) with
                      | None, _ -> None
                      | Some key, Some line ->
                          advance ();
                          let raw_value =
                            let trimmed = trim line in
                            if trimmed = ":" then ""
                            else
                              String.sub trimmed 2
                                (String.length trimmed - 2)
                          in
                          (match
                             parse_value ~sanitize:false indent
                               (trim raw_value)
                           with
                           | None -> None
                           | Some value -> entries ((key, value) :: acc))
                      | Some key, None -> entries ((key, YNull) :: acc)
                    end
                    else
                      match entry_of text with
                      | None -> None
                      | Some (key, raw_value) -> (
                          match yaml_alias_key key with
                          | None -> None
                          | Some key ->
                          advance ();
                          (* markdown.ts sanitize only rewrites a
                             top-level line whose key matches
                             [a-zA-Z_][a-zA-Z0-9_]* (par729). *)
                          let sanitize =
                            indent = 0
                            && key <> ""
                            && (let first = key.[0] in
                                first = '_'
                                || first >= 'a' && first <= 'z'
                                || first >= 'A' && first <= 'Z')
                            && String.for_all
                                 (fun c ->
                                   c = '_'
                                   || c >= 'a' && c <= 'z'
                                   || c >= 'A' && c <= 'Z'
                                   || c >= '0' && c <= '9')
                                 key
                          in
                          match
                            parse_value ~sanitize indent (trim raw_value)
                          with
                          | None -> None
                          | Some value -> entries ((key, value) :: acc))
            in
            entries []
          and parse_sequence indent =
            let rec items acc =
              match peek () with
              | None -> Some (YList (List.rev acc))
              | Some line ->
                  let line_indent = indent_of line in
                  let text =
                    if line_indent <= String.length line then
                      String.sub line line_indent
                        (String.length line - line_indent)
                    else ""
                  in
                  if
                    line_indent <> indent
                    || not
                         (text = "-"
                         || String.length text >= 2
                            && String.sub text 0 2 = "- ")
                  then Some (YList (List.rev acc))
                  else begin
                    advance ();
                    let item_text =
                      if text = "-" then ""
                      else trim (String.sub text 2 (String.length text - 2))
                    in
                    (* A mapping starting on the dash line continues at
                       the item's content indent. *)
                    let item_indent = indent + 2 in
                    match
                      if item_text = "" then parse_node (indent + 1)
                      else if
                        (* An anchored/tagged flow collection is
                           one node, not a mapping whose key is
                           the prefix text (par729). *)
                        (let anchor, tag, bare =
                           yaml_split_prefix item_text
                         in
                         (anchor <> None || tag <> None)
                         && bare <> ""
                         && (bare.[0] = '[' || bare.[0] = '{'))
                        || entry_of item_text = None
                      then parse_value ~sanitize:false indent item_text
                      else begin
                        lines :=
                          (String.make item_indent ' ' ^ item_text) :: !lines;
                        parse_mapping item_indent
                      end
                    with
                    | None -> None
                    | Some value -> items (value :: acc)
                  end
            in
            items []
          and parse_value ~sanitize indent raw =
            let anchor, tag, bare = yaml_split_prefix raw in
            (* A scalar tag on a flow collection fails the js-yaml
               kind check, and a scalar tag that cannot resolve its
               scalar text fails the explicit-tag resolve (par730);
               on a sanitize-eligible top-level line whose value
               contains a colon, markdown.ts retries the value as
               a block scalar, i.e. the literal text (par729). *)
            let sanitize_literal =
              sanitize
              && ((match yaml_normalize_tag tag with
                   | Some
                       ("!!str" | "!!int" | "!!float" | "!!bool" | "!!null"
                       | "!!timestamp" | "!!binary") ->
                       true
                   | _ -> false)
                  (* An alias node that fails on its own line --
                     a property on the alias, an undefined name,
                     trailing junk -- is invalid YAML alone
                     whatever property it carries (a collection
                     or unknown tag, a bare anchor, none), so a
                     colon in the value recovers the literal
                     text the same way (par743). *)
                  || bare <> "" && bare.[0] = '*')
              && bare <> ""
              && String.contains raw ':'
            in
            (* A verbatim tag on a flow collection that fails --
               a collection tag's failed resolve, an unknown
               tag, invalid flow syntax, trailing junk, or a
               multi-line flow under a scalar tag -- recovers
               the same way: the tag supplies the colon and
               keeps the value from starting with [ or {, which
               sanitize leaves alone, and the line alone is
               invalid (an unclosed first line always is)
               (par741). Shorthand collection tags stay the
               collection-tag residual. *)
            let verbatim_tag =
              match tag with
              | Some token ->
                  String.length token > 3
                  && String.sub token 0 2 = "!<"
                  && token.[String.length token - 1] = '>'
              | None -> false
            in
            let unknown_verbatim =
              match tag with
              | Some token ->
                  verbatim_tag && String.contains token ':'
                  && not (yaml_verbatim_known token)
              | None -> false
            in
            let flow_sanitize =
              sanitize && String.contains raw ':' && bare <> ""
              && (bare.[0] = '[' || bare.[0] = '{')
              && (verbatim_tag || sanitize_literal)
            in
            (* The sanitize rewrite drops anchors, including any
               defined inside the flow collection, so a literal
               recovery restores the anchors from before it. *)
            let flow_anchors =
              if flow_sanitize then Some (Hashtbl.copy yaml_anchors)
              else None
            in
            (* The literal sanitize builds from this line and
               the following lines unchanged: blank or indented
               lines join it dedented by the two spaces
               sanitize inserts (sanitize only reaches a
               top-level line, so indent is 0), trailing blanks
               stripped by its |-; a line indented by one ends
               the rewritten block scalar and leaves a stray
               indented line, still a parse error (par740). *)
            let flow_literal following =
              (match flow_anchors with
               | Some snapshot ->
                   Hashtbl.clear yaml_anchors;
                   Hashtbl.iter (Hashtbl.replace yaml_anchors) snapshot
               | None -> ());
              let rec collect acc = function
                | line :: tail
                  when trim line = "" || indent_of line > indent ->
                    collect (line :: acc) tail
                | rest -> (List.rev acc, rest)
              in
              let collected, rest = collect [] following in
              lines := rest;
              if
                List.exists
                  (fun line -> trim line <> "" && indent_of line < 2)
                  collected
              then None
              else
                let body =
                  List.map
                    (fun line ->
                      if trim line = "" then ""
                      else String.sub line 2 (String.length line - 2))
                    collected
                in
                let rec drop_trailing_blank = function
                  | [] -> []
                  | "" :: tail
                    when List.for_all (fun line -> line = "") tail ->
                      []
                  | head :: tail -> head :: drop_trailing_blank tail
                in
                let literal =
                  String.concat "\n"
                    (trim raw :: drop_trailing_blank body)
                in
                if yaml_nonprintable literal then None
                else Some (YString literal)
            in
            let finish value =
              let value =
                match tag with
                | Some token
                  when String.length token > 3
                       && String.sub token 0 2 = "!<"
                       && String.contains token ':'
                       && not (yaml_verbatim_known token) ->
                    value
                | _ -> yaml_apply_tag tag value
              in
              (match anchor with
               | Some name when value <> YInvalid ->
                   Hashtbl.replace yaml_anchors name value
               | _ -> ());
              (* A tag that cannot resolve its block node is a
                 js-yaml parse error for the whole frontmatter,
                 like the scalar/flow paths (par728). *)
              if value = YInvalid then None else Some value
            in
            let tag_unknown = function
              | None
              | Some
                  ("!" | "!!str" | "!!int" | "!!float" | "!!bool"
                  | "!!null" | "!!timestamp" | "!!binary" | "!!seq"
                  | "!!map" | "!!set" | "!!omap" | "!!pairs") ->
                  false
              | Some _ -> true
            in
            let unknown_tag = tag_unknown (yaml_normalize_tag tag) in
            (* A bare tag whose node follows (or is absent) reaches
               the markdown.ts sanitize retry exactly when the
               key line is invalid YAML on its own and its value
               contains a colon: !!int/!!float/!!bool/!!timestamp
               and any unknown tag do not resolve an empty node
               (a verbatim tag supplies the colon, a shorthand or
               colon-free verbatim tag needs one in the trailing
               comment), while !!str/!!binary/!!null/! and the
               collection tags resolve it, so their following-line
               failures stay errors (par742). *)
            let following_sanitize =
              sanitize && String.contains raw ':'
              && (unknown_tag
                 ||
                 match yaml_normalize_tag tag with
                 | Some ("!!int" | "!!float" | "!!bool" | "!!timestamp") ->
                     true
                 | _ -> false)
            in
            (* The sanitize rewrite of the key line as a block
               scalar holding the literal value, following lines
               unchanged: the literal tag line plus the following
               indented/blank lines dedented by the two spaces
               sanitize inserts, trailing blanks stripped by its
               |-, as in the block-scalar recovery (par740). The
               rewrite drops any anchor defined on the key or
               following lines, so restore the anchors from
               before the attempt. *)
            let recover_following following anchors =
              let rec collect acc = function
                | line :: tail
                  when trim line = "" || indent_of line > indent ->
                    collect (line :: acc) tail
                | _ -> List.rev acc
              in
              let collected = collect [] following in
              if
                List.exists
                  (fun line -> trim line <> "" && indent_of line < 2)
                  collected
              then
                (* A following line indented by one ends the
                   rewritten block scalar and leaves a stray
                   indented line: still a parse error. *)
                None
              else
                let body =
                  List.map
                    (fun line ->
                      if trim line = "" then ""
                      else String.sub line 2 (String.length line - 2))
                    collected
                in
                let rec drop_trailing_blank = function
                  | [] -> []
                  | "" :: tail
                    when List.for_all (fun line -> line = "") tail ->
                      []
                  | head :: tail -> head :: drop_trailing_blank tail
                in
                let literal =
                  String.concat "\n"
                    (trim raw :: drop_trailing_blank body)
                in
                if yaml_nonprintable literal then None
                else begin
                  Hashtbl.clear yaml_anchors;
                  Hashtbl.iter (Hashtbl.replace yaml_anchors) anchors;
                  let rec drop count = function
                    | _ :: tail when count > 0 -> drop (count - 1) tail
                    | rest -> rest
                  in
                  lines := drop (List.length collected) following;
                  Some (YString literal)
                end
            in
            if bare = "" || bare.[0] = '#' then
              (* Empty, a comment-only value, or a bare anchor/tag
                 whose node follows. Snapshot the following lines
                 and anchors before peek/attempt consume them:
                 the sanitize literal below is built from them
                 (par742). *)
              let following = !lines in
              let anchors =
                if following_sanitize then Hashtbl.copy yaml_anchors
                else Hashtbl.create 0
              in
              let attempt =
                match peek () with
                | Some line when indent_of line > indent -> (
                  let line_indent = indent_of line in
                  let text =
                    trim
                      (String.sub line line_indent
                         (String.length line - line_indent))
                  in
                  (* A scalar node on the following indented line is
                     the value, and a bare tag on the key line
                     resolves on that scalar's text, exactly as on
                     the same line (par730-par736): !!int over 1.0
                     on the next line is the explicit-tag error,
                     !!str over ~ is "~", !!binary over 0012 is a
                     Buffer (par737). Collections keep the
                     parse_node path; an unknown tag fails here,
                     recovered only by the sanitize literal below
                     on a top-level simple-key line (par742). The
                     scalar is parsed at the key's indent so plain
                     continuation lines
                     at the scalar's own indent fold in, while
                     sibling keys stop it. *)
                  let scalar_line =
                    text <> ""
                    && text.[0] <> '[' && text.[0] <> '{'
                    && not
                         (text = "-"
                         || String.length text >= 2
                            && String.sub text 0 2 = "- ")
                    && not
                         (text = "?"
                         || String.length text >= 2
                            && String.sub text 0 2 = "? ")
                    && entry_of text = None
                    &&
                    match yaml_normalize_tag tag with
                    | None -> true
                    | Some
                        ("!" | "!!str" | "!!int" | "!!float" | "!!bool"
                        | "!!null" | "!!timestamp" | "!!binary" | "!!seq"
                        | "!!map" | "!!set" | "!!omap" | "!!pairs") ->
                        true
                    | Some _ -> false
                  in
                  if scalar_line then begin
                    let inner_anchor, inner_tag, _ =
                      yaml_split_prefix text
                    in
                    (* Anchor and tag may split across the two
                       lines, but a duplicated property is a
                       js-yaml parse error. An unknown tag on the
                       following line alone is an error too: the
                       same-line literal recovery in yaml_scalar
                       belongs to a top-level key line, not to an
                       indented node (par742). *)
                    if
                      (anchor <> None && inner_anchor <> None)
                      || (tag <> None && inner_tag <> None)
                      || tag = None
                         && tag_unknown (yaml_normalize_tag inner_tag)
                    then None
                    else begin
                      advance ();
                      (* Re-attach the key-line properties to the
                         scalar line so the tag resolves on the
                         scalar text through the same-line paths,
                         not on the already-resolved value. *)
                      let prefix =
                        (match anchor with
                         | Some name -> "&" ^ name ^ " "
                         | None -> "")
                        ^
                        match tag with
                        | Some token -> token ^ " "
                        | None -> ""
                      in
                      parse_value ~sanitize:false indent (prefix ^ text)
                    end
                  end
                  else
                    match parse_node line_indent with
                    | Some value ->
                        if unknown_tag then None else finish value
                    | None -> None)
                | _ ->
                    if unknown_tag then None
                    else
                      finish
                        (match tag with
                         | Some
                             ("!!str" | "!<tag:yaml.org,2002:str>" | "!") ->
                             YString ""
                         | _ -> YNull)
              in
              match attempt with
              | Some value when following_sanitize -> (
                  (* A stray indented line after a resolving node
                     fails the whole parse, so the sanitize retry
                     still recovers the literal (par742). *)
                  match peek () with
                  | Some line when indent_of line > indent ->
                      recover_following following anchors
                  | _ -> Some value)
              | Some value -> Some value
              | None when following_sanitize ->
                  recover_following following anchors
              | None -> None
            else if bare.[0] = '|' || bare.[0] = '>' then
              (* Block scalar header: [|>] then an optional chomping
                 and indent indicator in either order, then spaces
                 and an optional comment. Anything else (|foo, |10,
                 |-x, |#c) is a js-yaml parse error (par171). *)
              let header_ok =
                let length = String.length bare in
                let rec indicators index chomp indent_digit =
                  if index >= length then true
                  else
                    match bare.[index] with
                    | ('-' | '+') when not chomp ->
                        indicators (index + 1) true indent_digit
                    | '1' .. '9' when not indent_digit ->
                        indicators (index + 1) chomp true
                    | ' ' ->
                        let rec rest index =
                          if index >= length then true
                          else if bare.[index] = ' ' then rest (index + 1)
                          else bare.[index] = '#'
                        in
                        rest index
                    | _ -> false
                in
                indicators 1 false false
              in
              (* Snapshot the following lines before block_scalar
                 consumes them: the sanitize literal below is built
                 from them (par740). *)
              let following = !lines in
              let text =
                if header_ok then block_scalar bare indent else ""
              in
              (* An unknown verbatim tag is a js-yaml parse error
                 on a block scalar, as on any node; only the
                 markdown.ts sanitize retry below recovers it, and
                 only on a top-level simple-key line. finish would
                 pass the content through (the same-line plain
                 recovery of par171), so apply the tag directly
                 here and register the anchor only on success:
                 the sanitize rewrite drops the anchor. *)
              let unknown_verbatim =
                match tag with
                | Some token ->
                    String.length token > 3
                    && String.sub token 0 2 = "!<"
                    && String.contains token ':'
                    && not (yaml_verbatim_known token)
                | None -> false
              in
              let applied =
                if unknown_verbatim then YInvalid
                else yaml_apply_tag tag (YString text)
              in
              if
                header_ok && not (yaml_nonprintable text)
                && applied <> YInvalid
              then begin
                (match anchor with
                 | Some name -> Hashtbl.replace yaml_anchors name applied
                 | None -> ());
                Some applied
              end
              else if
                (* markdown.ts sanitize rewrites a top-level
                   simple-key line whose value contains a colon
                   and which is invalid YAML on its own as a
                   block scalar holding the literal value, with
                   the following lines unchanged (par729). A
                   verbatim tag supplies the colon, so a known
                   verbatim tag whose resolve fails on the block
                   content (int/float/bool/timestamp/null, or a
                   collection tag on a scalar node) and an
                   unknown verbatim tag recover as the literal
                   header line plus the content lines dedented
                   by the two spaces sanitize inserts, trailing
                   blanks stripped by its |- (par740). The line
                   alone is the same header over an empty block
                   scalar: !!str, !!binary and ! resolve the
                   empty string, so their failures (an invalid
                   !!binary block) never reach sanitize and stay
                   errors; an invalid header is invalid alone
                   whatever the tag. A shorthand tag reaches
                   this only through a colon in the header
                   comment. *)
                sanitize && String.contains raw ':'
                && (not header_ok
                   ||
                   match yaml_normalize_tag tag with
                   | Some ("!!str" | "!!binary" | "!") -> false
                   | Some _ -> true
                   | None -> false)
              then
                let rec collect acc = function
                  | line :: tail
                    when trim line = "" || indent_of line > indent ->
                      collect (line :: acc) tail
                  | _ -> List.rev acc
                in
                let collected = collect [] following in
                (* A valid header already consumed these lines
                   through block_scalar; an invalid one did not. *)
                if not header_ok then begin
                  let rec drop count = function
                    | _ :: tail when count > 0 -> drop (count - 1) tail
                    | rest -> rest
                  in
                  lines := drop (List.length collected) !lines
                end;
                if
                  List.exists
                    (fun line -> trim line <> "" && indent_of line < 2)
                    collected
                then
                  (* A content line indented by one ends the
                     rewritten block scalar (whose first line
                     sanitize indents by two) and leaves a stray
                     indented line: still a parse error. *)
                  None
                else
                  let body =
                    List.map
                      (fun line ->
                        if trim line = "" then ""
                        else
                          String.sub line 2 (String.length line - 2))
                      collected
                  in
                  let rec drop_trailing_blank = function
                    | [] -> []
                    | "" :: tail
                      when List.for_all (fun line -> line = "") tail ->
                        []
                    | head :: tail -> head :: drop_trailing_blank tail
                  in
                  let literal =
                    String.concat "\n"
                      (trim raw :: drop_trailing_blank body)
                  in
                  if yaml_nonprintable literal then None
                  else Some (YString literal)
              else None
            else if bare.[0] = '[' || bare.[0] = '{' then begin
              (* A flow collection node. An unknown verbatim tag
                 on it is a js-yaml parse error; only the
                 sanitize retry above recovers it, and only on a
                 top-level simple-key line, so nested
                 occurrences error instead of keeping the
                 literal text or the collection (par741). *)
              let following = !lines in
              if unknown_verbatim then
                if flow_sanitize then flow_literal following else None
              else if flow_open bare then begin
                let joined = ref bare in
                let rec join () =
                  if not (flow_open !joined) then ()
                  else
                    match !lines with
                    | [] -> ()
                    | line :: tail ->
                        lines := tail;
                        joined := !joined ^ "\n" ^ line;
                        join ()
                in
                join ();
                match yaml_scalar !joined with
                | YInvalid ->
                    if flow_sanitize then flow_literal following
                    else None
                | value -> (
                    match finish value with
                    | None ->
                        if flow_sanitize then flow_literal following
                        else None
                    | Some _ as result ->
                        (* A resolving multi-line flow is
                           untouched, unless a stray indented
                           line after it fails the document:
                           its first line alone is invalid, so
                           sanitize rewrites it and the stray
                           line joins the literal. A valid
                           closed line alone is not rewritten
                           that way, below. *)
                        let rec extra = function
                          | line :: tail
                            when trim line = ""
                                 || indent_of line > indent ->
                              (trim line <> ""
                              && (trim line).[0] <> '#')
                              || extra tail
                          | _ -> false
                        in
                        if flow_sanitize && extra !lines then
                          flow_literal following
                        else result)
              end
              else
                match
                  yaml_scalar
                    (if anchor = None && tag = None then bare else raw)
                with
                | YInvalid ->
                    if flow_sanitize then flow_literal following
                    else None
                | value -> (
                    match finish value with
                    | None ->
                        if flow_sanitize then flow_literal following
                        else None
                    | result -> result)
            end
            else if
              (bare.[0] = '"' || bare.[0] = '\'')
              && yaml_unquote bare = None
              && not
                   (String.length bare >= 2
                   && bare.[String.length bare - 1] = bare.[0]
                   && bare.[String.length bare - 2] <> '\\')
            then begin
              (* Multi-line quoted scalar: fold breaks to spaces. *)
              let joined = ref bare in
              let rec join () =
                if yaml_unquote !joined <> None then ()
                else
                  match !lines with
                  | [] -> ()
                  | line :: tail ->
                      lines := tail;
                      joined := !joined ^ " " ^ trim line;
                      join ()
              in
              join ();
              (* A quoted scalar with a trailing comment is not
                 unquotable as a whole, so it lands here even on
                 one line; when no following line was consumed,
                 a failed explicit-tag resolve still gets the
                 sanitize literal recovery of the plain path
                 (par735: !!null "" with a colon in the comment). *)
              let single_line = !joined = bare in
              (match yaml_scalar !joined with
               | YInvalid ->
                   if sanitize_literal && single_line then
                     Some (YString (trim raw))
                   else None
               | value -> (
                   match finish value with
                   | None when sanitize_literal && single_line ->
                       Some (YString (trim raw))
                   | result -> result))
            end
            else begin
              (* Plain scalar, possibly continued on more-indented
                 lines (folded with spaces, blank line = newline). *)
              let parts =
                ref
                  [
                    (if anchor = None && tag = None then bare else raw);
                  ]
              in
              let rec continue () =
                match !lines with
                | line :: tail
                  when trim line <> "" && indent_of line > indent
                       && entry_of (trim line) = None
                       && not
                            (String.length (trim line) >= 2
                            && String.sub (trim line) 0 2 = "- ") ->
                    lines := tail;
                    parts := trim line :: !parts;
                    continue ()
                | "" :: (next :: _ as tail)
                  when trim next <> "" && indent_of next > indent ->
                    lines := tail;
                    parts := "" :: !parts;
                    continue ()
                | _ -> ()
              in
              if
                bare.[0] <> '"' && bare.[0] <> '\'' && bare.[0] <> '['
                && bare.[0] <> '{' && bare.[0] <> '*'
              then continue ();
              let text =
                List.rev !parts
                |> List.fold_left
                     (fun acc part ->
                       if acc = "" then part
                       else if part = "" then acc ^ "\n"
                       else if String.length acc > 0
                               && acc.[String.length acc - 1] = '\n'
                       then acc ^ part
                       else acc ^ " " ^ part)
                     ""
              in
              match yaml_scalar text with
              | YInvalid ->
                  if not sanitize_literal then None
                  else if bare.[0] <> '*' then
                    Some (YString (trim raw))
                  else
                    (* The sanitize rewrite is a |- block scalar
                       holding the literal value, with the
                       following lines unchanged: indented lines
                       join the block dedented by the two spaces
                       sanitize inserts, trailing blanks are
                       stripped, and a line indented by one ends
                       the block and leaves a stray line, still
                       an error (par740's block-scalar shape,
                       par743). *)
                    let rec collect acc = function
                      | line :: tail
                        when trim line = "" || indent_of line > indent ->
                          collect (line :: acc) tail
                      | rest -> (List.rev acc, rest)
                    in
                    let collected, rest = collect [] !lines in
                    lines := rest;
                    if
                      List.exists
                        (fun line ->
                          trim line <> "" && indent_of line < 2)
                        collected
                    then None
                    else
                      let body =
                        List.map
                          (fun line ->
                            if trim line = "" then ""
                            else
                              String.sub line 2
                                (String.length line - 2))
                          collected
                      in
                      let rec drop_trailing_blank = function
                        | [] -> []
                        | "" :: tail
                          when List.for_all
                                 (fun line -> line = "")
                                 tail ->
                            []
                        | head :: tail ->
                            head :: drop_trailing_blank tail
                      in
                      let literal =
                        String.concat "\n"
                          (trim raw :: drop_trailing_blank body)
                      in
                      if yaml_nonprintable literal then None
                      else Some (YString literal)
              | value -> finish value
            end
          in
          (match parse_node 0 with
           | Some (YMap fields) when peek () = None ->
               let metadata =
                 match List.assoc_opt "metadata" fields with
                 | Some (YMap entries) -> entries
                 | _ -> []
               in
               Some
                 ( { fields; metadata },
                   String.concat "\n" body_lines )
           | Some YNull
             when List.for_all is_blank yaml_lines && peek () = None ->
               Some
                 ( { fields = []; metadata = [] },
                   String.concat "\n" body_lines )
           | _ -> None)))
  | _ -> Some ({ fields = []; metadata = [] }, content)

let boolean_value = function
  | YBool value -> Some value
  | YNumber number ->
      if number = 1. then Some true else if number = 0. then Some false else None
  | YString value -> (
      match String.lowercase_ascii (trim value) with
      | "true" | "yes" | "on" | "1" -> Some true
      | "false" | "no" | "off" | "0" -> Some false
      | _ -> None)
  | YNull | YDate _ | YOther | YInvalid | YList _ | YMap _ -> None

type parse_result =
  | Parsed of skill
  | Skipped_markdown
  | Skipped_frontmatter

let parse_skill_file ~directory ~filepath content =
  (* An empty SKILL.md is not a skill (par141 dual-serve); a
     whitespace-only or frontmatter-only file still is. *)
  if
    content = ""
    || content = "\xef\xbb\xbf"
    (* A BOM-only file is empty once gray-matter strips the BOM
       (par171). *)
  then Skipped_markdown
  else
  match parse_markdown content with
  | None -> Skipped_markdown
  | Some (frontmatter, body) -> (
      let field name = List.assoc_opt name frontmatter.fields in
      let string_field name =
        match field name with
        | None -> Ok None
        | Some (YString value) -> Ok (Some value)
        | Some _ -> Error ()
      in
      match (string_field "name", string_field "description") with
      | Error (), _ | _, Error () -> Skipped_frontmatter
      | Ok name, Ok description ->
          let id =
            if
              Filename.dirname filepath = directory
              && Filename.basename filepath <> "SKILL.md"
            then Filename.chop_suffix (Filename.basename filepath) ".md"
            else Filename.basename (Filename.dirname filepath)
          in
          let opencode_autoinvoke =
            match List.assoc_opt "opencode/autoinvoke" frontmatter.metadata with
            | Some value -> boolean_value value
            | None -> None
          in
          let disable_model_invocation =
            match field "disable-model-invocation" with
            | Some value -> boolean_value value
            | None -> None
          in
          let autoinvoke =
            match opencode_autoinvoke with
            | Some _ as value -> value
            | None -> (
                match disable_model_invocation with
                | Some true -> Some false
                | _ -> None)
          in
          Parsed
            {
              id;
              name = Option.value name ~default:id;
              description;
              autoinvoke;
              path = filepath;
              content = body;
              files = [];
              origin_server = None;
            })

let load_skill_directory directory =
  List.filter_map
    (fun filepath ->
      match (try Some (read_bytes filepath) with Sys_error _ -> None) with
      | None -> None
      | Some content -> (
          match parse_skill_file ~directory ~filepath content with
          | Parsed skill -> Some skill
          | Skipped_markdown | Skipped_frontmatter -> None))
    (scan_skills directory)

(* Later sources win by id, keeping the first position (editor Map). *)
let merge_skills groups =
  let order = ref [] in
  let by_id = Hashtbl.create 16 in
  List.iter
    (List.iter (fun skill ->
         if not (Hashtbl.mem by_id skill.id) then order := !order @ [ skill.id ];
         Hashtbl.replace by_id skill.id skill))
    groups;
  List.map (Hashtbl.find by_id) !order

let load_skills ?(pull = fun _ -> []) sources =
  merge_skills
    (List.map
       (function
         | Directory_source directory -> load_skill_directory directory
         | Url_source url ->
             List.concat_map load_skill_directory (pull url)
         | Embedded_source skill -> [ skill ])
       sources)

let available policy skills =
  List.filter
    (fun skill ->
      (Permission.evaluate policy "skill" skill.id).Permission.effect
      <> Permission.Deny)
    skills

(* --- skill guidance injected into the system prompt --- *)

let guidance_removed_text =
  "Skill guidance is no longer available. Do not use any previously listed skill."

let render_guidance skills =
  let summaries =
    skills
    |> List.filter_map (fun skill ->
           match skill.description with
           | Some description when skill.autoinvoke <> Some false ->
               Some (skill.id, skill.name, description)
           | _ -> None)
    |> List.sort (fun (a, _, _) (b, _, _) -> String.compare a b)
  in
  String.concat "\n"
    ([
       "Skills provide specialized instructions and workflows for specific tasks.";
       "Use the skill tool to load a skill when a task matches its description.";
       "The user may also invoke a skill directly. When that happens, its instructions appear in the conversation as a <skill_content> block, the same shape the skill tool returns. A skill that is already present this way does not need to be invoked again.";
     ]
    @
    if summaries = [] then [ "No skills are currently available." ]
    else
      [ "<available_skills>" ]
      @ List.concat_map
          (fun (id, name, description) ->
            [
              "  <skill>";
              "    <id>" ^ id ^ "</id>";
              "    <name>" ^ name ^ "</name>";
              "    <description>" ^ description ^ "</description>";
              "  </skill>";
            ])
          summaries
      @ [ "</available_skills>" ])

(* --- the skill tool --- *)

let tool_name = "skill"
let tool_id = "opencode.tool.skill"
let tool_codemode = false

let tool_description =
  "Load a specialized skill's instructions and resources into the current conversation when the task at hand matches its description.\n\nThe skill ID must match an available skill or a skill explicitly referenced by the user."

let tool_input_description =
  "The ID of an available skill or a skill explicitly referenced by the user"

let skill_directory skill =
  if is_uri skill.path then uri skill.id else Filename.dirname skill.path

let to_model_output skill files =
  let directory = skill_directory skill in
  String.concat "\n"
    ([
       "<skill_content name=\"" ^ skill.name ^ "\">";
       "# Skill: " ^ skill.name;
       "";
       trim (instructions_text skill);
       "";
       "Base directory for this skill: " ^ directory;
       "Relative paths in this skill (e.g., scripts/, reference/) are relative to this base directory.";
       "Note: file list is sampled.";
       "";
       "<skill_files>";
     ]
    @ List.map (fun file -> "<file>" ^ file ^ "</file>") files
    @ [ "</skill_files>"; "</skill_content>" ])

let prepare skill =
  let directory = skill_directory skill in
  let files =
    if skill.files <> [] then
      skill.files |> List.map fst |> List.sort String.compare
      |> (fun list ->
           let rec take count = function
             | [] -> []
             | _ :: _ when count = 0 -> []
             | item :: rest -> item :: take (count - 1) rest
           in
           take 10 list)
      |> List.map (fun file -> directory ^ "/" ^ file)
    else if Filename.basename skill.path = "SKILL.md" && not (is_uri skill.path) then
      scan_pattern directory "**/*"
      |> List.filter (fun file ->
             Filename.basename file <> "SKILL.md"
             && not
                  (List.exists
                     (fun part -> List.mem part ignored_directories)
                     (split_path
                        (String.sub file (String.length directory)
                           (String.length file - String.length directory)))))
      |> List.sort String.compare
      |> (fun list ->
           let rec take count = function
             | [] -> []
             | _ :: _ when count = 0 -> []
             | item :: rest -> item :: take (count - 1) rest
           in
           take 10 list)
    else []
  in
  (directory, to_model_output skill files)

type tool_output = {
  directory : string;
  content : string;
  metadata_name : string;
  metadata_directory : string;
}

(* Permission action [skill], resources and save both the skill id. *)
let execute_tool ~skills ~authorize id =
  match List.find_opt (fun skill -> skill.id = id) skills with
  | None -> Error ("Unable to load skill " ^ id)
  | Some skill -> (
      match authorize ~action:tool_name ~resources:[ skill.id ] ~save:[ skill.id ] with
      | Error _ -> Error ("Unable to load skill " ^ id)
      | Ok () ->
          let directory, content = prepare skill in
          Ok
            {
              directory;
              content;
              metadata_name = skill.name;
              metadata_directory = directory;
            })

(* --- generic instruction sources (instructions/index.ts) ---
   One composable source over canonical JSON: the same representation
   that is hashed, stored, and replayed. Renderers returning [None]
   skip (undecodable or unrenderable historical values); a renderer
   returning empty text is an error, while a silent update is [None]. *)

type observed = Observed_value of Json.t | Observed_unavailable | Observed_removed

type 'a observed_input =
  | Input_value of 'a
  | Input_unavailable
  | Input_removed

type instruction_source = {
  source_key : string;
  read : unit -> observed;
  initial : Json.t -> string option;
  changed : Json.t -> Json.t -> string option;
  removed : Json.t -> string option;
}

exception Duplicate_instruction_key of string
exception Instruction_initialization_blocked of string list
exception Empty_instruction_render of string * string

let require_instruction_text key kind text =
  if text = "" then raise (Empty_instruction_render (key, kind)) else text

(* [make_source] closes a typed definition into one source: [encode]
   turns the read value into canonical JSON, [decode] recovers it for
   rendering ([None] skips). *)
let make_source ~key ~encode ~decode ~read ~initial ~changed ?removed () =
  let initial_text value =
    require_instruction_text key "initial" (initial value)
  in
  {
    source_key = key;
    read =
      (fun () ->
        match read () with
        | Input_value value -> Observed_value (encode value)
        | Input_unavailable -> Observed_unavailable
        | Input_removed -> Observed_removed);
    initial =
      (fun value ->
        match decode value with
        | None -> None
        | Some decoded -> Some (initial_text decoded));
    changed =
      (fun previous current ->
        match decode current with
        | None -> None
        | Some after -> (
            match decode previous with
            | None -> Some (initial_text after)
            | Some before -> (
                match changed before after with
                | None -> None
                | Some text ->
                    Some (require_instruction_text key "changed" text))));
    removed =
      (fun previous ->
        match (decode previous, removed) with
        | Some decoded, Some render -> (
            match render decoded with
            | None -> None
            | Some text -> Some (require_instruction_text key "removed" text))
        | _ -> None);
  }

let combine_sources groups =
  let sources = List.concat groups in
  let seen = ref [] in
  List.iter
    (fun source ->
      if List.mem source.source_key !seen then
        raise (Duplicate_instruction_key source.source_key);
      seen := source.source_key :: !seen)
    sources;
  sources

let read_sources sources =
  List.map (fun source -> (source.source_key, source.read ())) sources

(* Canonical JSON: object keys sorted, no whitespace
   (util/canonical-json.ts). *)
let rec canonical_json = function
  | Json.Array items ->
      "[" ^ String.concat "," (List.map canonical_json items) ^ "]"
  | Json.Object fields ->
      let fields =
        List.sort (fun (a, _) (b, _) -> String.compare a b) fields
      in
      "{"
      ^ String.concat ","
          (List.map
             (fun (key, value) ->
               Json.to_string (Json.String key) ^ ":" ^ canonical_json value)
             fields)
      ^ "}"
  | value -> Json.to_string value

let instruction_hash value =
  Provider_bedrock.sha256_hex (canonical_json value)

type admission = {
  delta : (string * [ `Hash of string | `Removed ]) list;
  blobs : (string * Json.t) list;
}

(* [previous] is the stored key -> hash map; [None] is initialization,
   which any unavailable source blocks. A removed source only deltas
   when it was previously stored; an absent source infers nothing. *)
let diff_sources observed previous =
  (match previous with
   | Some _ -> ()
   | None ->
       let blocked =
         List.filter_map
           (fun (key, value) ->
             match value with Observed_unavailable -> Some key | _ -> None)
           observed
       in
       if blocked <> [] then
         raise (Instruction_initialization_blocked blocked));
  let delta = ref [] in
  let blobs = ref [] in
  List.iter
    (fun (key, value) ->
      match value with
      | Observed_unavailable -> ()
      | Observed_removed -> (
          match previous with
          | Some stored when List.mem_assoc key stored ->
              delta := (key, `Removed) :: !delta
          | _ -> ())
      | Observed_value value ->
          let hash = instruction_hash value in
          let unchanged =
            match previous with
            | Some stored -> List.assoc_opt key stored = Some hash
            | None -> false
          in
          if not unchanged then begin
            delta := (key, `Hash hash) :: !delta;
            blobs := (hash, value) :: !blobs
          end)
    observed;
  { delta = List.rev !delta; blobs = List.rev !blobs }

let apply_hash_delta values delta =
  List.fold_left
    (fun acc (key, value) ->
      match value with
      | `Removed -> List.remove_assoc key acc
      | `Hash hash -> (key, hash) :: List.remove_assoc key acc)
    values delta

let render_initial_sources sources values =
  List.filter_map
    (fun source ->
      match List.assoc_opt source.source_key values with
      | None -> None
      | Some value -> (
          match source.initial value with
          | None -> None
          | Some text -> Some (source.source_key, text)))
    sources

let join_rendered rendered =
  String.concat "\n\n" (List.map snd rendered)

(* [delta] maps a key to its new value, or [None] for a removal. *)
let render_update_sources sources previous delta =
  List.filter_map
    (fun source ->
      match List.assoc_opt source.source_key delta with
      | None -> None
      | Some None -> (
          match List.assoc_opt source.source_key previous with
          | None -> None
          | Some stored -> source.removed stored)
      | Some (Some current) -> (
          match List.assoc_opt source.source_key previous with
          | Some stored -> source.changed stored current
          | None -> source.initial current))
    sources
  |> String.concat "\n\n"

type 'a keyed_diff = {
  added : 'a list;
  removed_entries : 'a list;
  changed_entries : ('a * 'a) list;
}

let diff_by_key previous current key changed =
  let current_keys = List.map key current in
  {
    added =
      List.filter (fun item -> not (List.mem_assoc (key item)
        (List.map (fun entry -> (key entry, entry)) previous))) current;
    removed_entries =
      List.filter (fun item -> not (List.mem (key item) current_keys)) previous;
    changed_entries =
      List.filter_map
        (fun item ->
          match
            List.find_opt (fun entry -> key entry = key item) previous
          with
          | Some before when changed before item -> Some (before, item)
          | _ -> None)
        current;
  }

(* listUpdate: added/changed/removed deltas, or the full list restated
   when no entry differs. *)
let list_update ~key ~changed ~entries ~render ~replaced ~added_text
    ~changed_text ~removed_text previous current =
  let diff = diff_by_key previous current key changed in
  if diff.added = [] && diff.changed_entries = [] && diff.removed_entries = []
  then replaced ^ "\n" ^ render current
  else
    String.concat "\n"
      ((if diff.added = [] then [] else added_text :: entries diff.added)
      @ (if diff.changed_entries = [] then []
         else changed_text :: entries (List.map snd diff.changed_entries))
      @
      if diff.removed_entries = [] then []
      else
        [
          removed_text
            (String.concat ", " (List.map key diff.removed_entries));
        ])

(* --- skill guidance source (skill/instructions.ts) --- *)

type skill_summary = { summary_id : string; summary_name : string; summary_description : string }

let guidance_summaries policy skills =
  available policy skills
  |> List.filter_map (fun skill ->
         match skill.description with
         | Some description when skill.autoinvoke <> Some false ->
             Some
               {
                 summary_id = skill.id;
                 summary_name = skill.name;
                 summary_description = description;
               }
         | _ -> None)
  |> List.sort (fun a b -> String.compare a.summary_id b.summary_id)

let guidance_entries summaries =
  List.concat_map
    (fun summary ->
      [
        "  <skill>";
        "    <id>" ^ summary.summary_id ^ "</id>";
        "    <name>" ^ summary.summary_name ^ "</name>";
        "    <description>" ^ summary.summary_description ^ "</description>";
        "  </skill>";
      ])
    summaries

let render_guidance_summaries summaries =
  String.concat "\n"
    ([
       "Skills provide specialized instructions and workflows for specific tasks.";
       "Use the skill tool to load a skill when a task matches its description.";
       "The user may also invoke a skill directly. When that happens, its instructions appear in the conversation as a <skill_content> block, the same shape the skill tool returns. A skill that is already present this way does not need to be invoked again.";
     ]
    @
    if summaries = [] then [ "No skills are currently available." ]
    else [ "<available_skills>" ] @ guidance_entries summaries @ [ "</available_skills>" ])

let render_guidance_update previous current =
  list_update
    ~key:(fun summary -> summary.summary_id)
    ~changed:(fun before after ->
      before.summary_name <> after.summary_name
      || before.summary_description <> after.summary_description)
    ~entries:guidance_entries ~render:render_guidance_summaries
    ~replaced:
      "The available skills have changed. This list supersedes the previous available skills list."
    ~added_text:"New skills are available in addition to those previously listed:"
    ~changed_text:
      "The following skills have changed. Each entry replaces the previously listed skill with the same ID:"
    ~removed_text:(fun ids ->
      "The following skill IDs are no longer available and must not be used: "
      ^ ids ^ ".")
    previous current

let summary_to_json summary =
  Json.Object
    [
      ("id", Json.String summary.summary_id);
      ("name", Json.String summary.summary_name);
      ("description", Json.String summary.summary_description);
    ]

let summary_of_json value =
  match
    ( Option.bind (Json.find "id" value) Json.as_string,
      Option.bind (Json.find "name" value) Json.as_string,
      Option.bind (Json.find "description" value) Json.as_string )
  with
  | Some summary_id, Some summary_name, Some summary_description ->
      Some { summary_id; summary_name; summary_description }
  | _ -> None

(* An empty available list is an observed removal, so initial guidance
   is omitted entirely rather than rendering the empty list. *)
let guidance_source policy skills =
  let summaries = guidance_summaries policy skills in
  make_source ~key:"core/skill-guidance"
    ~encode:(fun summaries -> Json.Array (List.map summary_to_json summaries))
    ~decode:(function
      | Json.Array items ->
          let decoded = List.map summary_of_json items in
          if List.for_all Option.is_some decoded then
            Some (List.filter_map Fun.id decoded)
          else None
      | _ -> None)
    ~read:(fun () ->
      if summaries = [] then Input_removed else Input_value summaries)
    ~initial:render_guidance_summaries
    ~changed:(fun previous current ->
      Some (render_guidance_update previous current))
    ~removed:(fun _ -> Some guidance_removed_text)
    ()

(* --- reference guidance source (reference/instructions.ts) --- *)

type reference_summary = {
  reference_name : string;
  reference_path : string;
  reference_description : string option;
}

let reference_summaries (references : Reference.info list) =
  references
  |> List.filter_map (fun (reference : Reference.info) ->
         match reference.description with
         | None -> None
         | Some _ ->
             Some
               {
                 reference_name = reference.name;
                 reference_path = reference.path;
                 reference_description = reference.description;
               })
  |> List.sort (fun a b -> String.compare a.reference_name b.reference_name)

let reference_entries summaries =
  List.concat_map
    (fun summary ->
      [ "  <reference>";
        "    <name>" ^ summary.reference_name ^ "</name>";
        "    <path>" ^ summary.reference_path ^ "</path>" ]
      @ (match summary.reference_description with
         | None -> []
         | Some description ->
             [ "    <description>" ^ description ^ "</description>" ])
      @ [ "  </reference>" ])
    summaries

let render_reference_summaries summaries =
  String.concat "\n"
    ([ "Project references provide additional directories that can be accessed when relevant.";
       "<available_references>" ]
    @ reference_entries summaries
    @ [ "</available_references>" ])

let render_reference_update previous current =
  list_update
    ~key:(fun summary -> summary.reference_name)
    ~changed:(fun before after ->
      before.reference_path <> after.reference_path
      || before.reference_description <> after.reference_description)
    ~entries:reference_entries ~render:render_reference_summaries
    ~replaced:
      "The available project references have changed. This list supersedes the previous reference list."
    ~added_text:
      "New project references are available in addition to those previously listed:"
    ~changed_text:
      "The following project references have changed. Each entry replaces the previously listed reference with the same name:"
    ~removed_text:(fun names ->
      "The following project references are no longer available and must not be used: "
      ^ names ^ ".")
    previous current

let reference_summary_to_json summary =
  Json.Object
    ([ ("name", Json.String summary.reference_name);
       ("path", Json.String summary.reference_path) ]
    @
    match summary.reference_description with
    | None -> []
    | Some description -> [ ("description", Json.String description) ])

let reference_summary_of_json value =
  match
    ( Option.bind (Json.find "name" value) Json.as_string,
      Option.bind (Json.find "path" value) Json.as_string )
  with
  | Some reference_name, Some reference_path ->
      Some
        {
          reference_name;
          reference_path;
          reference_description =
            Option.bind (Json.find "description" value) Json.as_string;
        }
  | _ -> None

let reference_guidance_source references =
  let summaries = reference_summaries references in
  make_source ~key:"core/reference-guidance"
    ~encode:(fun summaries ->
      Json.Array (List.map reference_summary_to_json summaries))
    ~decode:(function
      | Json.Array items ->
          let decoded = List.map reference_summary_of_json items in
          if List.for_all Option.is_some decoded then
            Some (List.filter_map Fun.id decoded)
          else None
      | _ -> None)
    ~read:(fun () ->
      if summaries = [] then Input_removed else Input_value summaries)
    ~initial:render_reference_summaries
    ~changed:(fun previous current ->
      Some (render_reference_update previous current))
    ~removed:(fun _ ->
      Some
        "Project reference guidance is no longer available. Do not use previously listed references.")
    ()

(* --- MCP server guidance source (mcp/instructions.ts) --- *)

type mcp_summary = {
  mcp_server : string;
  mcp_instructions : string;
  (* [Some false] when the server's tools are direct in the snapshot;
     absent when they are reached through [execute]. *)
  mcp_codemode : bool option;
}

(* tool/runtime.ts normalizedName, as the MCP namespace computes it;
   duplicated here because Mcp_skill already depends on this module. *)
let mcp_namespace server =
  String.map
    (fun c ->
      if
        (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c = '_' || c = '-'
      then c
      else '_')
    server

let mcp_entries summaries =
  List.concat_map
    (fun summary ->
      [ "  <server name=\"" ^ summary.mcp_server ^ "\">" ]
      @ (if summary.mcp_codemode = Some false then []
         else
           [
             "    Use tools from this server through `execute` under `tools["
             ^ Json.to_string (Json.String (mcp_namespace summary.mcp_server))
             ^ "]`.";
           ])
      @ List.map
          (fun line -> "    " ^ line)
          (String.split_on_char '\n' summary.mcp_instructions)
      @ [ "  </server>" ])
    summaries

let render_mcp_summaries summaries =
  String.concat "\n"
    ([ "<mcp_instructions>" ] @ mcp_entries summaries
     @ [ "</mcp_instructions>" ])

let render_mcp_update previous current =
  list_update
    ~key:(fun summary -> summary.mcp_server)
    ~changed:(fun before after ->
      before.mcp_instructions <> after.mcp_instructions
      || before.mcp_codemode <> after.mcp_codemode)
    ~entries:mcp_entries ~render:render_mcp_summaries
    ~replaced:
      "The available MCP server instructions have changed. This list supersedes the previous one."
    ~added_text:"New MCP server instructions are available in addition to those previously listed:"
    ~changed_text:
      "The following MCP server instructions have changed. Each entry replaces the previously listed server with the same name:"
    ~removed_text:(fun names ->
      "Instructions for the following MCP servers are no longer available: "
      ^ names ^ ".")
    previous current

let mcp_summary_to_json summary =
  Json.Object
    ([ ("server", Json.String summary.mcp_server);
       ("instructions", Json.String summary.mcp_instructions) ]
    @
    match summary.mcp_codemode with
    | Some false -> [ ("codemode", Json.Bool false) ]
    | _ -> [])

let mcp_summary_of_json value =
  match
    ( Option.bind (Json.find "server" value) Json.as_string,
      Option.bind (Json.find "instructions" value) Json.as_string )
  with
  | Some mcp_server, Some mcp_instructions ->
      Some
        {
          mcp_server;
          mcp_instructions;
          mcp_codemode =
            (match Json.find "codemode" value with
             | Some (Json.Bool false) -> Some false
             | _ -> None);
        }
  | _ -> None

(* Summaries sorted by server, as the original load sorts them; an
   empty visible list is an observed removal. *)
let mcp_guidance_source summaries =
  let summaries =
    List.sort
      (fun a b -> String.compare a.mcp_server b.mcp_server)
      summaries
  in
  make_source ~key:"core/mcp-guidance"
    ~encode:(fun summaries ->
      Json.Array (List.map mcp_summary_to_json summaries))
    ~decode:(function
      | Json.Array items ->
          let decoded = List.map mcp_summary_of_json items in
          if List.for_all Option.is_some decoded then
            Some (List.filter_map Fun.id decoded)
          else None
      | _ -> None)
    ~read:(fun () ->
      if summaries = [] then Input_removed else Input_value summaries)
    ~initial:render_mcp_summaries
    ~changed:(fun previous current ->
      Some (render_mcp_update previous current))
    ~removed:(fun _ -> Some "MCP server instructions are no longer available.")
    ()
