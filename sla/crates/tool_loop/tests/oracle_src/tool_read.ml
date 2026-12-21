(* Narrow face of lib/tool_read.ml: registry constants,
   to_model_content and the limit refusal verbatim; execute runs
   against a scripted file set (a.txt, big.txt, empty.txt,
   over.txt, dir, emptydir, dirnext, img*.png, doc.pdf,
   audio.mp3, hint.txt, /ext/*, skill:// ids via skill_lookup).
   Authorization: external_directory (for /ext paths) then read with
   resources/save [path]; skill reads assert the skill approval. *)

let name = "read"

let id = "opencode.tool.read"

let description =
  String.concat " "
    [
      "Read the contents of a file or directory. Supports text files, images, and PDFs.";
      "Each text line is prefixed by its 1-based line number as <line>: <content>. The prefix is for reference and is not part of the file content. Directory entries are returned one per line.";
      "Use offset and limit to read large files or directories in sections. Prefer one larger read over many small slices, and use grep to find specific content in large files.";
    ]

let codemode_description =
  "Read a file or directory: text, images, and PDFs. An image or \
   PDF is attached to the execute result even if the program \
   doesn't return it. A call returns one page, at most 2000 lines \
   or 50 KB, and `next` is where the following page starts. Use \
   `Bun.file` to read files without these limits."

type input = { path : string; offset : int option; limit : int option }

type oversized_line = { line : int; bytes : int; excerpt : string }

type output =
  | Text of {
      offset : int;
      next : int option;
      content : string;
      line_count : int;
      oversized : oversized_line option;
    }
  | Directory of { next : int option; entries : string list }
  | Media of { mime : string; name : string; uri : string; bytes : string }

type result = { output : output; path : string; truncated : bool }

type permission_request = {
  action : string;
  resources : string list;
  save : string list;
}

type virtual_skill = {
  skill_id : string;
  approval_resources : string list;
  approval_save : string list;
  manifest : string;
  files : (string * string) list;
}

type discover_info = {
  absolute : string;
  is_directory : bool;
  external_ : bool;
}

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let size_text bytes =
  if bytes >= 1024 * 1024 then
    Printf.sprintf "%.1f MB" (float_of_int bytes /. 1024. /. 1024.)
  else Printf.sprintf "%d KB" ((bytes + 1023) / 1024)

let too_large (line : oversized_line) next =
  Printf.sprintf
    "Line %d is %s, more than the %s one read returns, so it isn't shown.%s"
    line.line (size_text line.bytes) (size_text (50 * 1024))
    (match next with
     | Some next -> Printf.sprintf " Continue reading with offset: %d." next
     | None -> "")

let denied (request : permission_request) =
  Error (Printf.sprintf "Permission denied: %s %s" request.action
           (String.concat " " request.resources))

let parse_skill path =
  (* skill://<id>[/<file>] *)
  let rest = String.sub path 8 (String.length path - 8) in
  match String.index_opt rest '/' with
  | None -> (rest, None)
  | Some i ->
      ( String.sub rest 0 i,
        Some (String.sub rest (i + 1) (String.length rest - i - 1)) )

let execute ~cwd ~authorize ?project_directory ?home ?skill_lookup
    ?(allows_read = fun _ -> false) ?discover ?(codemode = false)
    (input : input) =
  ignore project_directory;
  ignore home;
  if input.limit = Some 0 then Error "Limit must be a positive integer"
  else
    let finish result =
      match result with
      | Ok ({ output = Text { oversized = Some line; next; _ }; _ } as ok)
        when codemode ->
          ignore ok;
          Error (too_large line next)
      | other -> other
    in
    let discover_for output =
      match discover with
      | None -> ()
      | Some discover ->
          discover
            {
              absolute =
                (if starts_with input.path "/" then input.path
                 else cwd ^ "/" ^ input.path);
              is_directory =
                (match output with Directory _ -> true | _ -> false);
              external_ = starts_with input.path "/ext/";
            }
    in
    let ok output truncated =
      discover_for output;
      finish (Ok { output; path = input.path; truncated })
    in
    if starts_with input.path "skill://" then
      let skill_id, file = parse_skill input.path in
      match Option.bind skill_lookup (fun lookup -> lookup skill_id) with
      | None -> Error ("File not found: " ^ input.path)
      | Some skill ->
          let request =
            {
              action = "skill";
              resources = skill.approval_resources;
              save = skill.approval_save;
            }
          in
          if not (authorize request) then denied request
          else
            let content =
              match file with
              | None | Some "SKILL.md" -> Some skill.manifest
              | Some file -> List.assoc_opt file skill.files
            in
            (match content with
             | None -> Error ("File not found: " ^ input.path)
             | Some content ->
                 ok
                   (Text
                      {
                        offset = 1;
                        next = None;
                        content;
                        line_count =
                          (if content = "" then 0
                           else
                             List.length
                               (String.split_on_char '\n' content));
                        oversized = None;
                      })
                   false)
    else
      let external_request =
        if starts_with input.path "/ext/" then
          Some
            {
              action = "external_directory";
              resources = [ "/ext" ];
              save = [ "/ext" ];
            }
        else None
      in
      let read_request =
        { action = "read"; resources = [ input.path ]; save = [ input.path ] }
      in
      let authorized =
        (match external_request with
         | None -> Ok ()
         | Some request -> if authorize request then Ok () else denied request)
      in
      match authorized with
      | Error _ as e -> e
      | Ok () ->
          if not (authorize read_request) then denied read_request
          else
            let requested = max 1 (Option.value input.offset ~default:1) in
            (match input.path with
             | "a.txt" | "/ext/a.txt" ->
                 if requested > 2 then
                   ok
                     (Text
                        {
                          offset = 2;
                          next = None;
                          content = "";
                          line_count = 0;
                          oversized = None;
                        })
                     false
                 else
                   ok
                     (Text
                        {
                          offset = requested;
                          next = None;
                          content = "hello needle\nsecond\n";
                          line_count = 2;
                          oversized = None;
                        })
                     false
             | "big.txt" ->
                 ok
                   (Text
                      {
                        offset = 1;
                        next = Some 3;
                        content = "l1\nl2\n";
                        line_count = 2;
                        oversized = None;
                      })
                   true
             | "empty.txt" ->
                 ok
                   (Text
                      {
                        offset = 1;
                        next = None;
                        content = "";
                        line_count = 0;
                        oversized = None;
                      })
                   false
             | "over.txt" ->
                 ok
                   (Text
                      {
                        offset = 1;
                        next = Some 2;
                        content = "";
                        line_count = 1;
                        oversized =
                          Some { line = 1; bytes = 3000; excerpt = "aaa" };
                      })
                   true
             | "hint.txt" ->
                 if allows_read input.path then
                   ok
                     (Text
                        {
                          offset = 1;
                          next = None;
                          content = "hint visible\n";
                          line_count = 1;
                          oversized = None;
                        })
                     false
                 else Error ("File not found: " ^ input.path)
             | "dir" ->
                 ok (Directory { next = None; entries = [ "a.txt"; "sub/" ] })
                   false
             | "emptydir" -> ok (Directory { next = None; entries = [] }) false
             | "dirnext" ->
                 ok (Directory { next = Some 2; entries = [ "x.txt" ] }) true
             | "img.png" ->
                 ok
                   (Media
                      {
                        mime = "image/png";
                        name = "img.png";
                        uri = "file:///cwd/img.png";
                        bytes = "PNGDATA";
                      })
                   false
             | "imgbad.png" ->
                 ok
                   (Media
                      {
                        mime = "image/png";
                        name = "imgbad.png";
                        uri = "file:///cwd/imgbad.png";
                        bytes = "BAD";
                      })
                   false
             | "imgunavail.png" ->
                 ok
                   (Media
                      {
                        mime = "image/png";
                        name = "imgunavail.png";
                        uri = "file:///cwd/imgunavail.png";
                        bytes = "UNAVAIL";
                      })
                   false
             | "imgbig.png" ->
                 ok
                   (Media
                      {
                        mime = "image/png";
                        name = "imgbig.png";
                        uri = "file:///cwd/imgbig.png";
                        bytes = "BIG";
                      })
                   false
             | "doc.pdf" ->
                 ok
                   (Media
                      {
                        mime = "application/pdf";
                        name = "doc.pdf";
                        uri = "file:///cwd/doc.pdf";
                        bytes = "PDFDATA";
                      })
                   false
             | "audio.mp3" ->
                 ok
                   (Media
                      {
                        mime = "audio/mpeg";
                        name = "audio.mp3";
                        uri = "file:///cwd/audio.mp3";
                        bytes = "AUD";
                      })
                   false
             | _ -> Error ("File not found: " ^ input.path))

let media_kind mime =
  if mime = "application/pdf" then "PDF"
  else if starts_with mime "audio/" then "Audio"
  else if starts_with mime "video/" then "Video"
  else "Image"

let to_model_content ~path ~offset output =
  match output with
  | Media { mime; _ } -> media_kind mime ^ " read successfully"
  | Directory { next; entries } ->
      let start = max 1 (Option.value offset ~default:1) in
      let header =
        if entries = [] then
          Printf.sprintf "Read directory %s, 0 entries" path
        else
          Printf.sprintf "Read directory %s, entries %d-%d" path start
            (start + List.length entries - 1)
      in
      let lines = header :: entries in
      let lines =
        match next with
        | Some next ->
            lines
            @ [
                Printf.sprintf
                  "[Output truncated. Continue reading with offset: %d]" next;
              ]
        | None -> lines
      in
      String.concat "\n" lines
  | Text { offset = start; next; content; line_count; oversized } ->
      let past_end =
        match offset with Some requested -> start < requested | None -> false
      in
      let truncated_line =
        match next with
        | Some next ->
            [
              Printf.sprintf
                "[Output truncated. Continue reading with offset: %d]" next;
            ]
        | None -> []
      in
      (match oversized with
       | Some o ->
           let total = o.line in
           let header =
             Printf.sprintf "Read file %s, line %d" path o.line
             ^ (if past_end then
                  Printf.sprintf
                    " (offset %d is past the end; the file has %d %s)"
                    (Option.get offset) total
                    (if total = 1 then "line" else "lines")
                else "")
           in
           String.concat "\n"
             ([
                header;
                Printf.sprintf
                  "%d: [line %d is %s; only its first %s characters are shown below]"
                  o.line o.line (size_text o.bytes)
                  "2,000";
                o.excerpt;
              ]
             @ truncated_line)
       | None ->
           let lines =
             if line_count = 0 then []
             else
               String.split_on_char '\n' content
               |> List.filteri (fun i _ -> i < line_count)
           in
           let total = start + List.length lines - 1 in
           let header =
             (if lines = [] then Printf.sprintf "Read file %s, 0 lines" path
              else Printf.sprintf "Read file %s, lines %d-%d" path start total)
             ^ (if past_end then
                  Printf.sprintf
                    " (offset %d is past the end; the file has %d %s)"
                    (Option.get offset) total
                    (if total = 1 then "line" else "lines")
                else "")
           in
           let numbered =
             List.mapi
               (fun i line -> Printf.sprintf "%d: %s" (start + i) line)
               lines
           in
           String.concat "\n" ((header :: numbered) @ truncated_line))
