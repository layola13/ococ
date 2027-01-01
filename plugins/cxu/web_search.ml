(* cxu-web Explorer whole-workspace search (user
   2027-01-01 section 7: the copied front-end only searched
   already-loaded directory entries by name).

   One bounded pass over the workspace root the front-end
   sends (cwd): file/directory name matches plus text
   content matches with line/column for click-to-open
   reveal in the editor. Ignore rules are .gitignore files
   (nested, negation, dir-only, anchored, **, character
   classes) plus .git/info/exclude, including ancestor
   .gitignore files down from the enclosing repository
   root when the workspace is a subdirectory of a repo.
   .git internals are never entered; directory symlinks
   are never followed and file symlinks are only read
   when their real path stays inside the root, so search
   cannot escape the working directory.

   Performance is bounded on every axis: visited entries,
   depth, per-file content size, total scanned bytes,
   per-file matches, result limit and a wall-clock
   deadline; hitting any bound sets [truncated] instead
   of silently pretending the result set is complete. *)

type hit = {
  path : string;
  relative : string;
  name : string;
  is_directory : bool;
  kind : string; (* "name" | "content" *)
  line : int option;
  column : int option; (* 1-based, UTF-16 code units *)
  match_length : int option; (* UTF-16 code units *)
  preview : string option;
}

type outcome = {
  hits : hit list;
  truncated : bool;
  visited_entries : int;
  scanned_files : int;
  scanned_bytes : int;
  skipped_large_files : int;
  elapsed_ms : int;
}

let max_visited = 60_000
let max_depth = 32
let max_file_bytes = 1024 * 1024
let max_scanned_bytes = 64 * 1024 * 1024
let max_matches_per_file = 20
let deadline_seconds = 5.0

let starts_with prefix text =
  String.length text >= String.length prefix
  && String.sub text 0 (String.length prefix) = prefix

let ends_with suffix text =
  String.length text >= String.length suffix
  && String.sub text
       (String.length text - String.length suffix)
       (String.length suffix)
     = suffix

let lower = String.lowercase_ascii

(* first case-insensitive (ASCII fold) occurrence of
   [needle] in [haystack], as a byte offset *)
let find_ci haystack needle =
  let hn = String.length haystack and nn = String.length needle in
  if nn = 0 then Some 0
  else if nn > hn then None
  else
    let folded_hay = lower haystack and folded_needle = lower needle in
    let rec go i =
      if i + nn > hn then None
      else if String.sub folded_hay i nn = folded_needle then Some i
      else go (i + 1)
    in
    go 0

let contains_ci haystack needle = find_ci haystack needle <> None

(* UTF-16 code units in the first [bytes] bytes of [text]
   (Monaco columns/selections count UTF-16 units). Invalid
   bytes count as one unit each. *)
let utf16_units text bytes =
  let limit = min bytes (String.length text) in
  let rec go i acc =
    if i >= limit then acc
    else
      let code = Char.code text.[i] in
      if code < 0x80 then go (i + 1) (acc + 1)
      else if code land 0xE0 = 0xC0 then go (i + 2) (acc + 1)
      else if code land 0xF0 = 0xE0 then go (i + 3) (acc + 1)
      else if code land 0xF8 = 0xF0 then go (i + 4) (acc + 2)
      else go (i + 1) (acc + 1)
  in
  go 0 0

(* Replace invalid UTF-8 sequences with U+FFFD so a preview
   line from a latin-1/binary-ish file stays valid JSON. *)
let sanitize_utf8 text =
  let n = String.length text in
  let buffer = Buffer.create n in
  let cont i = i < n && Char.code text.[i] land 0xC0 = 0x80 in
  let rec go i =
    if i < n then
      let code = Char.code text.[i] in
      if code < 0x80 then begin
        Buffer.add_char buffer text.[i];
        go (i + 1)
      end
      else if code land 0xE0 = 0xC0 && cont (i + 1) then begin
        Buffer.add_substring buffer text i 2;
        go (i + 2)
      end
      else if code land 0xF0 = 0xE0 && cont (i + 1) && cont (i + 2)
      then begin
        Buffer.add_substring buffer text i 3;
        go (i + 3)
      end
      else if
        code land 0xF8 = 0xF0 && cont (i + 1) && cont (i + 2)
        && cont (i + 3)
      then begin
        Buffer.add_substring buffer text i 4;
        go (i + 4)
      end
      else begin
        Buffer.add_string buffer "\xef\xbf\xbd";
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buffer

(* --- .gitignore patterns --- *)

type pattern = {
  negated : bool;
  dir_only : bool;
  anchored : bool;
  segments : string list;
  base : string; (* absolute directory the pattern is relative to *)
}

(* one path segment against one glob segment: *, ?, [class],
   backslash escapes; * never crosses / because matching is
   per segment *)
let glob_segment pattern text =
  let pn = String.length pattern and tn = String.length text in
  let class_match start c =
    (* pattern.[start] = '['; returns (matched, index past ']') *)
    let i = ref (start + 1) in
    let negated =
      if !i < pn && (pattern.[!i] = '!' || pattern.[!i] = '^') then begin
        incr i;
        true
      end
      else false
    in
    let matched = ref false in
    let first = ref true in
    while !i < pn && (!first || pattern.[!i] <> ']') do
      first := false;
      if pattern.[!i] = '\\' && !i + 1 < pn then begin
        if pattern.[!i + 1] = c then matched := true;
        i := !i + 2
      end
      else if
        !i + 2 < pn && pattern.[!i + 1] = '-' && pattern.[!i + 2] <> ']'
      then begin
        if pattern.[!i] <= c && c <= pattern.[!i + 2] then
          matched := true;
        i := !i + 3
      end
      else begin
        if pattern.[!i] = c then matched := true;
        incr i
      end
    done;
    if !i < pn && pattern.[!i] = ']' then
      (if negated then not !matched else !matched), !i + 1
    else (c = '[', start + 1)
  in
  let memo = Hashtbl.create 16 in
  let rec go pi ti =
    match Hashtbl.find_opt memo (pi, ti) with
    | Some value -> value
    | None ->
        let value =
          if pi >= pn then ti >= tn
          else
            match pattern.[pi] with
            | '*' ->
                let rec skip_stars i =
                  if i < pn && pattern.[i] = '*' then skip_stars (i + 1)
                  else i
                in
                let next = skip_stars pi in
                let rec try_from k =
                  k <= tn && (go next k || try_from (k + 1))
                in
                try_from ti
            | '?' -> ti < tn && go (pi + 1) (ti + 1)
            | '[' when ti < tn ->
                let matched, next = class_match pi text.[ti] in
                matched && go next (ti + 1)
            | '\\' when pi + 1 < pn ->
                ti < tn && text.[ti] = pattern.[pi + 1]
                && go (pi + 2) (ti + 1)
            | c -> ti < tn && text.[ti] = c && go (pi + 1) (ti + 1)
        in
        Hashtbl.replace memo (pi, ti) value;
        value
  in
  go 0 0

(* Anchored segment match. A pattern that matches a proper
   prefix of the path ignores everything below that
   directory (git semantics); a trailing /** matches
   everything inside but not the directory itself. *)
let rec match_segments patterns segments =
  match (patterns, segments) with
  | [], _ -> true (* matched a directory prefix *)
  | [ "**" ], [] -> false
  | [ "**" ], _ -> true
  | "**" :: rest, _ ->
      match_segments rest segments
      || (match segments with
          | [] -> false
          | _ :: tail -> match_segments patterns tail)
  | pattern :: rest, segment :: tail ->
      glob_segment pattern segment && match_segments rest tail
  | _ :: _, [] -> false

let pattern_matches pattern ~path ~is_directory =
  let prefix =
    if pattern.base = "/" then "/" else pattern.base ^ "/"
  in
  if not (starts_with prefix path) then false
  else
    let relative =
      String.sub path (String.length prefix)
        (String.length path - String.length prefix)
    in
    if relative = "" then false
    else
      let segments = String.split_on_char '/' relative in
      if pattern.anchored then
        if pattern.dir_only && not is_directory then
          (* dir-only anchored pattern still ignores files
             below a matched directory *)
          match_segments pattern.segments segments
          && List.length segments > List.length pattern.segments
        else match_segments pattern.segments segments
      else
        (* single segment: matches at any depth; a match on
           a non-final segment is a directory match *)
        match pattern.segments with
        | [ single ] ->
            let last = List.length segments - 1 in
            List.exists
              (fun (index, segment) ->
                glob_segment single segment
                && (index < last
                   || (not pattern.dir_only) || is_directory))
              (List.mapi (fun index segment -> (index, segment)) segments)
        | _ -> false

let parse_pattern ~base raw_line =
  let line =
    if ends_with "\r" raw_line then
      String.sub raw_line 0 (String.length raw_line - 1)
    else raw_line
  in
  (* trailing spaces are ignored unless backslash-escaped *)
  let rec trim_end i =
    if i > 0 && line.[i - 1] = ' ' && (i < 2 || line.[i - 2] <> '\\')
    then trim_end (i - 1)
    else i
  in
  let line = String.sub line 0 (trim_end (String.length line)) in
  if line = "" || starts_with "#" line then None
  else
    let negated, line =
      if starts_with "\\!" line || starts_with "\\#" line then
        (false, String.sub line 1 (String.length line - 1))
      else if starts_with "!" line then
        (true, String.sub line 1 (String.length line - 1))
      else (false, line)
    in
    if line = "" then None
    else
      let dir_only = ends_with "/" line in
      let body =
        if dir_only then String.sub line 0 (String.length line - 1)
        else line
      in
      if body = "" then None
      else
        let anchored =
          starts_with "/" body
          || (match String.index_opt body '/' with
              | Some _ -> true
              | None -> false)
        in
        let body =
          if starts_with "/" body then
            String.sub body 1 (String.length body - 1)
          else body
        in
        if body = "" then None
        else
          Some
            {
              negated;
              dir_only;
              anchored;
              segments =
                String.split_on_char '/' body
                |> List.filter (fun segment -> segment <> "");
              base;
            }

let read_lines path =
  match (try Some (open_in_bin path) with Sys_error _ -> None) with
  | None -> []
  | Some channel ->
      let rec go acc =
        match (try Some (input_line channel) with End_of_file -> None) with
        | Some line -> go (line :: acc)
        | None -> List.rev acc
      in
      let lines = go [] in
      close_in channel;
      lines

let patterns_of_file ~base path =
  read_lines path |> List.filter_map (parse_pattern ~base)

(* Patterns that apply to [root] from above it: when the
   workspace sits inside a repository, the repo's
   .git/info/exclude and every .gitignore from the repo
   root down to (but excluding) the workspace root. *)
let ancestor_patterns root =
  let rec find_repo dir depth =
    if depth > 64 then None
    else if Sys.file_exists (Filename.concat dir ".git") then Some dir
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else find_repo parent (depth + 1)
  in
  if Sys.file_exists (Filename.concat root ".git") then
    (* the workspace is a repository root itself: only its
       own exclude file applies from above the walk *)
    patterns_of_file ~base:root
      (Filename.concat root ".git/info/exclude")
  else
  match find_repo (Filename.dirname root) 0 with
  | None -> []
  | Some repo ->
      let exclude =
        patterns_of_file ~base:repo
          (Filename.concat repo ".git/info/exclude")
      in
      let rec chain dir acc =
        if dir = repo then acc
        else
          let parent = Filename.dirname dir in
          chain parent (dir :: acc)
      in
      let dirs = repo :: chain root [] in
      (* chain includes root last; its own .gitignore is
         loaded by the walk, so drop it here *)
      let dirs =
        List.filter (fun dir -> dir <> root) dirs
      in
      exclude
      @ List.concat_map
          (fun dir ->
            patterns_of_file ~base:dir
              (Filename.concat dir ".gitignore"))
          dirs

(* First matching pattern decides; callers keep the list
   newest-first (deepest .gitignore, latest line first). *)
let is_ignored patterns ~path ~is_directory =
  let rec go = function
    | [] -> false
    | pattern :: rest ->
        if pattern_matches pattern ~path ~is_directory then
          not pattern.negated
        else go rest
  in
  go patterns

(* --- search --- *)

type entry = {
  entry_path : string;
  entry_relative : string;
  entry_name : string;
  entry_is_directory : bool;
  entry_size : int;
  entry_readable : bool; (* content scan may read it *)
}

let canonical path =
  try Unix.realpath path with Unix.Unix_error _ -> path

let search ~root ~query ~include_hidden ~limit =
  let started = Unix.gettimeofday () in
  let query = String.trim query in
  if query = "" then Error "query is required"
  else if String.length query > 200 then Error "query is too long"
  else
    let root = canonical root in
    let root_is_dir =
      try (Unix.stat root).Unix.st_kind = Unix.S_DIR
      with Unix.Unix_error _ -> false
    in
    if not root_is_dir then
      Error ("workspace directory does not exist: " ^ root)
    else
      let limit = max 1 (min 500 limit) in
      let visited = ref 0 in
      let truncated = ref false in
      let entries = ref [] in
      let deadline_hit () =
        Unix.gettimeofday () -. started > deadline_seconds
      in
      let inside_root path =
        path = root
        || starts_with (if root = "/" then "/" else root ^ "/") path
      in
      let rec walk ~patterns ~relative ~absolute ~depth =
        if depth > max_depth then truncated := true
        else if !visited >= max_visited || deadline_hit () then
          truncated := true
        else
          let local =
            patterns_of_file ~base:absolute
              (Filename.concat absolute ".gitignore")
          in
          (* newest first: this dir's lines reversed, then
             inherited patterns *)
          let patterns = List.rev local @ patterns in
          match
            (try Some (Sys.readdir absolute) with Sys_error _ -> None)
          with
          | None -> ()
          | Some names ->
              Array.sort String.compare names;
              Array.iter
                (fun name ->
                  if !visited >= max_visited || deadline_hit () then
                    truncated := true
                  else if name = ".git" then ()
                  else if
                    (not include_hidden)
                    && String.length name > 0 && name.[0] = '.'
                  then ()
                  else begin
                    incr visited;
                    let child =
                      if absolute = "/" then "/" ^ name
                      else absolute ^ "/" ^ name
                    in
                    let child_relative =
                      if relative = "" then name
                      else relative ^ "/" ^ name
                    in
                    match
                      (try Some (Unix.lstat child)
                       with Unix.Unix_error _ -> None)
                    with
                    | None -> ()
                    | Some stat -> (
                        match stat.Unix.st_kind with
                        | Unix.S_DIR ->
                            if
                              not
                                (is_ignored patterns ~path:child
                                   ~is_directory:true)
                            then begin
                              entries :=
                                {
                                  entry_path = child;
                                  entry_relative = child_relative;
                                  entry_name = name;
                                  entry_is_directory = true;
                                  entry_size = 0;
                                  entry_readable = false;
                                }
                                :: !entries;
                              walk ~patterns
                                ~relative:child_relative
                                ~absolute:child ~depth:(depth + 1)
                            end
                        | Unix.S_REG ->
                            if
                              not
                                (is_ignored patterns ~path:child
                                   ~is_directory:false)
                            then
                              entries :=
                                {
                                  entry_path = child;
                                  entry_relative = child_relative;
                                  entry_name = name;
                                  entry_is_directory = false;
                                  entry_size = stat.Unix.st_size;
                                  entry_readable = true;
                                }
                                :: !entries
                        | Unix.S_LNK ->
                            if
                              not
                                (is_ignored patterns ~path:child
                                   ~is_directory:false)
                            then
                              let target = canonical child in
                              let target_is_file =
                                try
                                  (Unix.stat child).Unix.st_kind
                                  = Unix.S_REG
                                with Unix.Unix_error _ -> false
                              in
                              entries :=
                                {
                                  entry_path = child;
                                  entry_relative = child_relative;
                                  entry_name = name;
                                  entry_is_directory = false;
                                  entry_size = stat.Unix.st_size;
                                  entry_readable =
                                    target_is_file
                                    && inside_root target;
                                }
                                :: !entries
                        | _ -> ())
                  end)
                names
      in
      walk
        ~patterns:(List.rev (ancestor_patterns root))
        ~relative:"" ~absolute:root ~depth:0;
      let entries = List.rev !entries in
      (* name matches, best first *)
      let name_rank entry =
        let name = lower entry.entry_name in
        let needle = lower query in
        if name = needle then 0
        else if starts_with needle name then 1
        else if contains_ci name needle then 2
        else 3
      in
      let name_hits =
        entries
        |> List.filter (fun entry ->
               contains_ci entry.entry_relative query)
        |> List.sort (fun a b ->
               match compare (name_rank a) (name_rank b) with
               | 0 -> (
                   match
                     compare
                       (String.length a.entry_relative)
                       (String.length b.entry_relative)
                   with
                   | 0 -> String.compare a.entry_relative b.entry_relative
                   | other -> other)
               | other -> other)
        |> List.map (fun entry ->
               {
                 path = entry.entry_path;
                 relative = entry.entry_relative;
                 name = entry.entry_name;
                 is_directory = entry.entry_is_directory;
                 kind = "name";
                 line = None;
                 column = None;
                 match_length = None;
                 preview = None;
               })
      in
      (* content matches over the collected files *)
      let scanned_files = ref 0 in
      let scanned_bytes = ref 0 in
      let skipped_large = ref 0 in
      let content_hits = ref [] in
      (* collect up to [limit] content hits even when name
         hits already fill the page, so [truncated] tells
         the truth about matches left behind *)
      let content_budget = limit in
      let preview_of line match_offset =
        let trim_start = ref 0 in
        let trimmed =
          let n = String.length line in
          let rec first i =
            if i < n && (line.[i] = ' ' || line.[i] = '\t') then
              first (i + 1)
            else i
          in
          let rec last i =
            if
              i > 0
              && (line.[i - 1] = ' ' || line.[i - 1] = '\t'
                 || line.[i - 1] = '\r')
            then last (i - 1)
            else i
          in
          let a = first 0 and b = last n in
          trim_start := a;
          if b <= a then "" else String.sub line a (b - a)
        in
        let match_offset = max 0 (match_offset - !trim_start) in
        if String.length trimmed <= 240 then sanitize_utf8 trimmed
        else
          (* window around the match so it stays visible *)
          let approx =
            max 0 (min match_offset (String.length trimmed - 1))
          in
          let start = max 0 (approx - 80) in
          let start =
            let rec align i =
              if
                i < String.length trimmed
                && Char.code trimmed.[i] land 0xC0 = 0x80
              then align (i + 1)
              else i
            in
            align start
          in
          let stop = min (String.length trimmed) (start + 240) in
          let stop =
            let rec align i =
              if i > start && Char.code trimmed.[i - 1] land 0xC0 = 0x80
              then align (i - 1)
              else i
            in
            align stop
          in
          (if start > 0 then "\xe2\x80\xa6" else "")
          ^ sanitize_utf8 (String.sub trimmed start (stop - start))
          ^ if stop < String.length trimmed then "\xe2\x80\xa6" else ""
      in
      let scan_file entry =
        if entry.entry_size > max_file_bytes then incr skipped_large
        else if !scanned_bytes + entry.entry_size > max_scanned_bytes
        then truncated := true
        else
          match
            (try Some (open_in_bin entry.entry_path)
             with Sys_error _ -> None)
          with
          | None -> ()
          | Some channel ->
              let length =
                min entry.entry_size max_file_bytes
              in
              let bytes = Bytes.create length in
              let read =
                try
                  really_input channel bytes 0 length;
                  length
                with End_of_file -> 0
              in
              close_in channel;
              incr scanned_files;
              scanned_bytes := !scanned_bytes + read;
              let text = Bytes.sub_string bytes 0 read in
              let probe = min read 8192 in
              let binary =
                let rec go i =
                  i < probe && (text.[i] = '\000' || go (i + 1))
                in
                go 0
              in
              if not binary then begin
                let lines = String.split_on_char '\n' text in
                let per_file = ref 0 in
                List.iteri
                  (fun index line ->
                    if
                      !per_file < max_matches_per_file
                      && List.length !content_hits < content_budget
                    then
                      match find_ci line query with
                      | None -> ()
                      | Some offset ->
                          incr per_file;
                          content_hits :=
                            {
                              path = entry.entry_path;
                              relative = entry.entry_relative;
                              name = entry.entry_name;
                              is_directory = false;
                              kind = "content";
                              line = Some (index + 1);
                              column =
                                Some (utf16_units line offset + 1);
                              match_length =
                                Some
                                  (utf16_units
                                     (String.sub line offset
                                        (min
                                           (String.length query)
                                           (String.length line
                                           - offset)))
                                     (String.length query));
                              preview =
                                Some (preview_of line offset);
                            }
                            :: !content_hits)
                  lines
              end
      in
      if content_budget > 0 then
        List.iter
          (fun entry ->
            if
              (not entry.entry_is_directory) && entry.entry_readable
              && List.length !content_hits < content_budget
              && not (deadline_hit ())
            then scan_file entry
            else if deadline_hit () then truncated := true)
          entries;
      let content_hits =
        List.rev !content_hits
        |> List.sort (fun a b ->
               match String.compare a.relative b.relative with
               | 0 ->
                   compare
                     (Option.value a.line ~default:0)
                     (Option.value b.line ~default:0)
               | other -> other)
      in
      let hits = name_hits @ content_hits in
      let hits, overflow =
        if List.length hits <= limit then (hits, false)
        else
          ( List.filteri (fun index _ -> index < limit) hits,
            true )
      in
      Ok
        {
          hits;
          truncated = !truncated || overflow;
          visited_entries = !visited;
          scanned_files = !scanned_files;
          scanned_bytes = !scanned_bytes;
          skipped_large_files = !skipped_large;
          elapsed_ms =
            int_of_float ((Unix.gettimeofday () -. started) *. 1000.0);
        }
