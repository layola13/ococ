(* Transcript file-path click preview (user addition 2026-12-29,
   not in the original v2.6.6): file paths in assistant answers
   -- bare relative/absolute paths, markdown link targets, code
   spans holding exactly a path -- paint as links only when the
   file exists (relative to the session directory), so prose
   that merely looks path-shaped never misleads. A plain click
   opens a scrollable preview panel locally; in a web container
   (Cloud Shell / Codespaces / Gitpod, Image_web_preview
   detection) it registers only the clicked file behind a
   random token and shows the proxy URL, served by a loopback
   listener this process owns (the TUI and the background serve
   are different processes, so a registry in one is invisible
   to the other) and by the same route family on the serve
   port. Read-only; sensitive files are refused visibly; text
   is capped, media streams. *)

type kind = Markdown | Text | Image | Video | Audio | Binary

let text_cap = 2 * 1024 * 1024
let media_cap = 512 * 1024 * 1024

let lower = String.lowercase_ascii

let extension_of path =
  let base = Filename.basename path in
  match String.rindex_opt base '.' with
  | Some i when i > 0 && i < String.length base - 1 ->
      Some (lower (String.sub base (i + 1) (String.length base - i - 1)))
  | _ -> None

let kind_of_path path =
  match extension_of path with
  | Some ("md" | "markdown" | "mdx") -> Markdown
  | Some
      ( "png" | "jpg" | "jpeg" | "gif" | "webp" | "bmp" | "svg" | "avif"
      | "ico" ) ->
      Image
  | Some ("mp4" | "webm" | "mov" | "mkv" | "avi" | "m4v") -> Video
  | Some ("mp3" | "wav" | "ogg" | "flac" | "m4a" | "aac") -> Audio
  | Some
      ( "txt" | "text" | "log" | "json" | "jsonl" | "yaml" | "yml" | "toml"
      | "ini" | "cfg" | "conf" | "csv" | "tsv" | "xml" | "html" | "htm"
      | "css" | "js" | "jsx" | "ts" | "tsx" | "mjs" | "cjs" | "ml" | "mli"
      | "py" | "rs" | "go" | "c" | "h" | "cpp" | "hpp" | "java" | "kt"
      | "swift" | "rb" | "php" | "sh" | "bash" | "zsh" | "fish" | "lua"
      | "sql" | "diff" | "patch" | "ex" | "exs" | "erl" | "hs" | "clj"
      | "scala" | "pl" | "r" | "jl" | "vim" | "el" | "lisp" | "svelte"
      | "vue" ) ->
      Text
  | _ -> Binary

let mime_of_path path =
  match extension_of path with
  | Some "png" -> "image/png"
  | Some ("jpg" | "jpeg") -> "image/jpeg"
  | Some "gif" -> "image/gif"
  | Some "webp" -> "image/webp"
  | Some "bmp" -> "image/bmp"
  | Some "svg" -> "image/svg+xml"
  | Some "avif" -> "image/avif"
  | Some "ico" -> "image/x-icon"
  | Some "mp4" -> "video/mp4"
  | Some "webm" -> "video/webm"
  | Some "mov" -> "video/quicktime"
  | Some "mkv" -> "video/x-matroska"
  | Some "mp3" -> "audio/mpeg"
  | Some "wav" -> "audio/wav"
  | Some "ogg" -> "audio/ogg"
  | Some "pdf" -> "application/pdf"
  | Some ("md" | "markdown" | "txt" | "log") -> "text/plain; charset=utf-8"
  | _ -> "application/octet-stream"

(* Sensitive names never preview, locally or over the web route:
   the click still resolves (the path paints), the panel/page
   shows the refusal instead of the content. *)
let is_sensitive_path path =
  let base = lower (Filename.basename path) in
  let contains needle =
    let h = String.length base and n = String.length needle in
    let rec go i =
      i + n <= h && (String.sub base i n = needle || go (i + 1))
    in
    go 0
  in
  let starts prefix =
    String.length base >= String.length prefix
    && String.sub base 0 (String.length prefix) = prefix
  in
  let ends suffix =
    String.length base >= String.length suffix
    && String.sub base (String.length base - String.length suffix)
         (String.length suffix)
       = suffix
  in
  base = ".env" || starts ".env." || ends ".env"
  || ends ".key" || ends ".pem" || ends ".p12" || ends ".pfx"
  || ends ".keystore" || base = "id_rsa" || starts "id_rsa."
  || base = "id_ed25519" || starts "id_ed25519." || base = "id_ecdsa"
  || base = ".netrc" || base = "credentials" || starts "credentials."
  || contains "secret" || contains "token" || contains "password"
  || contains "passwd" || contains "private_key" || contains "apikey"
  || contains "api_key" || contains "access_key"

let sensitive_message path =
  Printf.sprintf
    "Sensitive file, preview refused: %s\n\
     Files matching .env / *.key / *.pem / id_rsa / *token* / \
     *secret* (and similar) are never shown."
    path

(* ---------- candidate scanning ----------
   A candidate is a path-shaped token with a known-ish extension:
   absolute (/a/b.md), home (~/a.md), relative with a slash
   (ocb1/deliverables/REPORT.md) or a bare filename (speech.mp4).
   Sentence punctuation clinging to the end is trimmed. URLs,
   versions (1.2.3) and bare words are not candidates; existence
   (resolve) is the final gate before anything paints. *)

let is_path_char c =
  (c >= 'a' && c <= 'z')
  || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9')
  || String.contains "_-./~+@%" c

let known_extension ext =
  kind_of_path ("x." ^ ext) <> Binary
  || List.mem ext
       [ "pdf"; "zip"; "tar"; "gz"; "tgz"; "xz"; "bz2"; "7z"; "rar";
         "doc"; "docx"; "xls"; "xlsx"; "ppt"; "pptx"; "odt"; "epub";
         "bin"; "exe"; "dmg"; "iso"; "db"; "sqlite"; "parquet"; "onnx";
         "pt"; "pth"; "safetensors"; "gguf" ]

(* Candidate starting exactly at [i], if any: (end, candidate).
   The caller checks the left boundary. *)
let candidate_at text i =
  let n = String.length text in
  if i >= n || not (is_path_char text.[i]) then None
  else
    let j = ref i in
    while !j < n && is_path_char text.[!j] do
      incr j
    done;
    (* trim trailing sentence punctuation / dangling separators *)
    let stop = ref !j in
    while
      !stop > i
      && String.contains ".,;:!?/)" text.[!stop - 1]
    do
      decr stop
    done;
    if !stop <= i then None
    else
      let cand = String.sub text i (!stop - i) in
      (* no scheme, no //, no bare dotfiles without extension *)
      let has_scheme =
        let rec find k =
          k + 2 < String.length cand
          && ((cand.[k] = ':' && cand.[k + 1] = '/' && cand.[k + 2] = '/')
              || find (k + 1))
        in
        find 0
      in
      if has_scheme || String.contains cand ':' then None
      else
        match extension_of cand with
        | Some ext when known_extension ext ->
            (* a bare "a.md" or any slashed path; reject pure
               numbers/dots like 1.2.3 (ext would be numeric) *)
            let base = Filename.basename cand in
            if
              String.length base > String.length ext + 1
              && not
                   (String.for_all
                      (fun c -> (c >= '0' && c <= '9') || c = '.')
                      base)
            then Some (!stop, cand)
            else None
        | _ -> None

let boundary_before text i =
  i = 0
  || not
       (is_path_char text.[i - 1]
       && text.[i - 1] <> '(' && text.[i - 1] <> '[')

let candidates text =
  let n = String.length text in
  let rec go i acc =
    if i >= n then List.rev acc
    else if boundary_before text i then
      match candidate_at text i with
      | Some (stop, cand) -> go stop ((i, stop, cand) :: acc)
      | None -> go (i + 1) acc
    else go (i + 1) acc
  in
  go 0 []

(* ---------- resolve ---------- *)

let normalize path =
  let absolute = not (Filename.is_relative path) in
  let parts =
    String.split_on_char '/' path
    |> List.fold_left
         (fun acc part ->
           match part with
           | "" | "." -> acc
           | ".." -> (
               match acc with _ :: rest -> rest | [] -> acc)
           | part -> part :: acc)
         []
    |> List.rev
  in
  (if absolute then "/" else "") ^ String.concat "/" parts

let expand_home path =
  if path = "~" then Option.value (Sys.getenv_opt "HOME") ~default:path
  else if String.length path >= 2 && String.sub path 0 2 = "~/" then
    match Sys.getenv_opt "HOME" with
    | Some home -> Filename.concat home (String.sub path 2 (String.length path - 2))
    | None -> path
  else path

let is_regular_file path =
  try (Unix.stat path).Unix.st_kind = Unix.S_REG with _ -> false

(* Existing regular file for [candidate], absolute and
   normalized; [None] when missing (the path then never paints)
   or not a plain file path at all (URL, scheme). *)
let resolve ~directory candidate =
  let cand = String.trim candidate in
  if
    cand = "" || String.contains cand '\000'
    || (let lower_cand = lower cand in
        List.exists
          (fun scheme ->
            String.length lower_cand > String.length scheme
            && String.sub lower_cand 0 (String.length scheme) = scheme)
          [ "http://"; "https://"; "ftp://"; "file://"; "data:"; "mailto:" ])
  then None
  else
    let expanded = expand_home cand in
    let joined =
      if Filename.is_relative expanded then Filename.concat directory expanded
      else expanded
    in
    let path = normalize joined in
    if is_regular_file path then Some path else None

(* Memoized resolver for the render path: painting checks every
   candidate on every frame through the markdown cache
   fingerprint, so existence answers are cached briefly. *)
let resolver_cache : (string, float * string option) Hashtbl.t =
  Hashtbl.create 64

let resolver ~directory candidate =
  let key = directory ^ "\000" ^ candidate in
  let now = Unix.gettimeofday () in
  match Hashtbl.find_opt resolver_cache key with
  | Some (at, result) when now -. at < 1.0 -> result
  | _ ->
      let result = resolve ~directory candidate in
      if Hashtbl.length resolver_cache > 4096 then
        Hashtbl.clear resolver_cache;
      Hashtbl.replace resolver_cache key (now, result);
      result

(* Files mentioned across transcript [texts] (oldest first),
   newest first, deduplicated, existing only. *)
let recent_files ~directory texts =
  let seen = ref [] in
  let add path =
    if not (List.mem path !seen) then seen := path :: !seen
  in
  List.iter
    (fun text ->
      List.iter
        (fun (_, _, cand) ->
          match resolve ~directory cand with
          | Some path -> add path
          | None -> ())
        (candidates text))
    texts;
  let rec take n = function
    | [] -> []
    | _ :: _ when n <= 0 -> []
    | x :: rest -> x :: take (n - 1) rest
  in
  take 50 !seen

let human_size bytes =
  if bytes < 1024 then Printf.sprintf "%d B" bytes
  else if bytes < 1024 * 1024 then
    Printf.sprintf "%.1f KiB" (float_of_int bytes /. 1024.)
  else if bytes < 1024 * 1024 * 1024 then
    Printf.sprintf "%.1f MiB" (float_of_int bytes /. (1024. *. 1024.))
  else
    Printf.sprintf "%.2f GiB"
      (float_of_int bytes /. (1024. *. 1024. *. 1024.))

let file_size path = try (Unix.stat path).Unix.st_size with _ -> 0

(* ---------- local preview content ---------- *)

type load =
  | Text of { lines : string list; note : string option }
  | Info of string list
  | Refused of string

let read_capped path cap =
  let ic = open_in_bin path in
  let size = in_channel_length ic in
  let want = min size cap in
  let body = really_input_string ic want in
  close_in ic;
  (body, size)

let looks_binary body =
  let n = min (String.length body) 8192 in
  let rec go i = i < n && (body.[i] = '\000' || go (i + 1)) in
  go 0

let load path =
  if is_sensitive_path path then Refused (sensitive_message path)
  else if not (is_regular_file path) then
    Refused (Printf.sprintf "File not found: %s" path)
  else
    match kind_of_path path with
    | Markdown | Text -> (
        try
          let body, size = read_capped path text_cap in
          if looks_binary body then
            Info
              [ Filename.basename path;
                Printf.sprintf "%s · %s" path (human_size size);
                "Binary content, no text preview.";
                "Press o to open externally." ]
          else
            let lines =
              String.split_on_char '\n' body
              |> List.map (fun line ->
                     let len = String.length line in
                     if len > 0 && line.[len - 1] = '\r' then
                       String.sub line 0 (len - 1)
                     else line)
            in
            let note =
              if size > text_cap then
                Some
                  (Printf.sprintf
                     "Truncated at %s of %s (preview cap)."
                     (human_size text_cap) (human_size size))
              else None
            in
            Text { lines; note }
        with error ->
          Refused
            (Printf.sprintf "Cannot read %s: %s" path
               (Printexc.to_string error)))
    | Image | Video | Audio | Binary ->
        let size = file_size path in
        Info
          [ Filename.basename path;
            Printf.sprintf "%s · %s · %s" path (mime_of_path path)
              (human_size size);
            (match kind_of_path path with
             | Video -> "Video: press o to open externally."
             | Audio -> "Audio: press o to open externally."
             | Image -> "Image preview."
             | _ -> "Binary file: press o to open externally.") ]

(* External open (xdg-open / open / start), detached; a spawn
   failure is reported, never silent. *)
let open_external path =
  let program, args =
    match Sys.os_type with
    | "Win32" -> ("cmd", [ "/c"; "start"; ""; path ])
    | "Darwin" -> ("open", [ path ])
    | _ -> ("xdg-open", [ path ])
  in
  try
    let pid =
      Unix.create_process program
        (Array.of_list (program :: args))
        Unix.stdin Unix.stdout Unix.stderr
    in
    ignore pid;
    Ok ()
  with error ->
    Error
      (Printf.sprintf "Cannot open %s with %s: %s" path program
         (Printexc.to_string error))

(* ---------- markdown -> HTML (web page) ---------- *)

let html_escape s =
  let buffer = Buffer.create (String.length s) in
  String.iter
    (function
      | '&' -> Buffer.add_string buffer "&amp;"
      | '<' -> Buffer.add_string buffer "&lt;"
      | '>' -> Buffer.add_string buffer "&gt;"
      | '"' -> Buffer.add_string buffer "&quot;"
      | c -> Buffer.add_char buffer c)
    s;
  Buffer.contents buffer

(* Inline: code spans, links, strong/em, everything else
   escaped. Deliberately small: the page is a readable preview,
   not a second markdown engine. *)
let md_inline_html text =
  let n = String.length text in
  let buf = Buffer.create (n + 32) in
  let find_from needle start =
    let m = String.length needle in
    let rec go i =
      if i + m > n then None
      else if String.sub text i m = needle then Some i
      else go (i + 1)
    in
    go start
  in
  let rec go i =
    if i < n then
      if text.[i] = '`' then
        match find_from "`" (i + 1) with
        | Some j ->
            Buffer.add_string buf "<code>";
            Buffer.add_string buf
              (html_escape (String.sub text (i + 1) (j - i - 1)));
            Buffer.add_string buf "</code>";
            go (j + 1)
        | None ->
            Buffer.add_string buf (html_escape "`");
            go (i + 1)
      else if text.[i] = '[' then
        match find_from "](" i with
        | Some j -> (
            match find_from ")" (j + 2) with
            | Some k ->
                let label = String.sub text (i + 1) (j - i - 1) in
                let url = String.sub text (j + 2) (k - j - 2) in
                if
                  String.length url >= 4
                  && String.sub (lower url) 0 4 = "http"
                then
                  Printf.bprintf buf "<a href=\"%s\">%s</a>"
                    (html_escape url) (html_escape label)
                else Buffer.add_string buf (html_escape label);
                go (k + 1)
            | None ->
                Buffer.add_char buf '[';
                go (i + 1))
        | None ->
            Buffer.add_char buf '[';
            go (i + 1)
      else if i + 1 < n && String.sub text i 2 = "**" then
        match find_from "**" (i + 2) with
        | Some j ->
            Buffer.add_string buf "<strong>";
            Buffer.add_string buf
              (html_escape (String.sub text (i + 2) (j - i - 2)));
            Buffer.add_string buf "</strong>";
            go (j + 2)
        | None ->
            Buffer.add_string buf "**";
            go (i + 2)
      else if text.[i] = '*' || text.[i] = '_' then
        let marker = String.make 1 text.[i] in
        match find_from marker (i + 1) with
        | Some j when j > i + 1 ->
            Buffer.add_string buf "<em>";
            Buffer.add_string buf
              (html_escape (String.sub text (i + 1) (j - i - 1)));
            Buffer.add_string buf "</em>";
            go (j + 1)
        | _ ->
            Buffer.add_string buf (html_escape marker);
            go (i + 1)
      else begin
        Buffer.add_string buf (html_escape (String.make 1 text.[i]));
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

let md_to_html text =
  let lines = String.split_on_char '\n' text in
  let buf = Buffer.create (String.length text + 256) in
  let in_code = ref false in
  let in_list = ref false in
  let close_list () =
    if !in_list then begin
      Buffer.add_string buf "</ul>\n";
      in_list := false
    end
  in
  let heading_level line =
    let n = String.length line in
    let rec count i =
      if i < n && line.[i] = '#' then count (i + 1) else i
    in
    let level = count 0 in
    if level >= 1 && level <= 6 && level < n && line.[level] = ' ' then
      Some (level, String.trim (String.sub line level (n - level)))
    else None
  in
  List.iter
    (fun line ->
      let trimmed = String.trim line in
      if String.length trimmed >= 3 && String.sub trimmed 0 3 = "```" then begin
        close_list ();
        if !in_code then Buffer.add_string buf "</code></pre>\n"
        else Buffer.add_string buf "<pre><code>";
        in_code := not !in_code
      end
      else if !in_code then begin
        Buffer.add_string buf (html_escape line);
        Buffer.add_char buf '\n'
      end
      else if trimmed = "" then close_list ()
      else
        match heading_level trimmed with
        | Some (level, title) ->
            close_list ();
            Printf.bprintf buf "<h%d>%s</h%d>\n" level
              (md_inline_html title) level
        | None ->
            if
              String.length trimmed >= 2
              && (String.sub trimmed 0 2 = "- "
                 || String.sub trimmed 0 2 = "* ")
            then begin
              if not !in_list then begin
                Buffer.add_string buf "<ul>\n";
                in_list := true
              end;
              Printf.bprintf buf "<li>%s</li>\n"
                (md_inline_html
                   (String.sub trimmed 2 (String.length trimmed - 2)))
            end
            else if trimmed = "---" || trimmed = "***" then begin
              close_list ();
              Buffer.add_string buf "<hr>\n"
            end
            else begin
              close_list ();
              Printf.bprintf buf "<p>%s</p>\n" (md_inline_html trimmed)
            end)
    lines;
  close_list ();
  if !in_code then Buffer.add_string buf "</code></pre>\n";
  Buffer.contents buf

(* ---------- token-gated registry + route ----------
   Only explicitly registered files serve, under a random
   per-preview token; the request never carries a path, so
   traversal has nothing to traverse. *)

type entry = { token : string; file : string }

let registry : (string, entry) Hashtbl.t = Hashtbl.create 8
let counter = ref 0
let registry_lock = Mutex.create ()

let random_token () =
  let state = Random.State.make_self_init () in
  String.init 24 (fun _ ->
      "abcdefghijklmnopqrstuvwxyz0123456789".[Random.State.int state 36])

let register file =
  Mutex.lock registry_lock;
  incr counter;
  let id = Printf.sprintf "f%d" !counter in
  let token = random_token () in
  Hashtbl.replace registry id { token; file };
  Mutex.unlock registry_lock;
  (id, token)

let unregister id =
  Mutex.lock registry_lock;
  Hashtbl.remove registry id;
  Mutex.unlock registry_lock

let preview_path id token =
  Printf.sprintf "/file-preview/%s?token=%s" id token

let page_html ~id ~token file =
  let name = Filename.basename file in
  let raw =
    Printf.sprintf "/file-preview/%s/raw?token=%s" id token
  in
  let body =
    match kind_of_path file with
    | Markdown -> (
        try
          let text, size = read_capped file text_cap in
          md_to_html text
          ^ if size > text_cap then
              Printf.sprintf
                "<p><em>Truncated at %s of %s (preview cap).</em></p>"
                (human_size text_cap) (human_size size)
            else ""
        with _ -> "<p>Cannot read file.</p>")
    | Text -> (
        try
          let text, size = read_capped file text_cap in
          "<pre>" ^ html_escape text ^ "</pre>"
          ^ if size > text_cap then
              Printf.sprintf
                "<p><em>Truncated at %s of %s (preview cap).</em></p>"
                (human_size text_cap) (human_size size)
            else ""
        with _ -> "<p>Cannot read file.</p>")
    | Image ->
        Printf.sprintf "<img src=\"%s\" alt=\"%s\" style=\"max-width:100%%\">"
          raw (html_escape name)
    | Video ->
        Printf.sprintf
          "<video controls src=\"%s\" style=\"max-width:100%%\"></video>"
          raw
    | Audio -> Printf.sprintf "<audio controls src=\"%s\"></audio>" raw
    | Binary ->
        Printf.sprintf
          "<p>Binary file (%s). <a href=\"%s\">Download</a></p>"
          (human_size (file_size file)) raw
  in
  "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><meta \
   name=\"viewport\" content=\"width=device-width,initial-scale=1\"><title>"
  ^ html_escape name
  ^ "</title><style>body{background:#111;color:#ddd;font-family:\
     sans-serif;margin:16px;line-height:1.5}pre{background:#1c1c1c;\
     padding:12px;overflow:auto}code{background:#1c1c1c;padding:1px 4px}\
     a{color:#7ab8ff}h1,h2,h3{color:#fff}</style></head><body><p \
     style=\"color:#999;font-size:13px\">"
  ^ html_escape file ^ "</p>" ^ body ^ "</body></html>"

let token_of_query query =
  query |> String.split_on_char '&'
  |> List.find_map (fun pair ->
         match String.split_on_char '=' pair with
         | [ "token"; value ] -> Some value
         | _ -> None)

(* Validated entry for [path]/[query], or the refusal to serve.
   Shared by [handle] (serve port, body in memory) and the
   loopback listener (raw media streams from disk). *)
type route =
  | Page of string * string * string (* id, token, file *)
  | Raw of string (* file *)
  | Refuse of int * string
  | Not_ours

let route ~path ~query =
  let prefix = "/file-preview/" in
  if
    String.length path <= String.length prefix
    || String.sub path 0 (String.length prefix) <> prefix
  then Not_ours
  else
    let rest =
      String.sub path (String.length prefix)
        (String.length path - String.length prefix)
    in
    let parts = String.split_on_char '/' rest in
    let token = token_of_query query in
    let lookup id =
      Mutex.lock registry_lock;
      let found = Hashtbl.find_opt registry id in
      Mutex.unlock registry_lock;
      match (found, token) with
      | Some entry, Some t when t = entry.token -> Some entry
      | _ -> None
    in
    match parts with
    | [ id ] -> (
        match lookup id with
        | None -> Refuse (403, "forbidden")
        | Some entry ->
            if is_sensitive_path entry.file then
              Refuse (403, sensitive_message entry.file)
            else if not (is_regular_file entry.file) then
              Refuse (404, "file not found: " ^ entry.file)
            else Page (id, entry.token, entry.file))
    | [ id; "raw" ] -> (
        match lookup id with
        | None -> Refuse (403, "forbidden")
        | Some entry ->
            if is_sensitive_path entry.file then
              Refuse (403, sensitive_message entry.file)
            else if not (is_regular_file entry.file) then
              Refuse (404, "file not found: " ^ entry.file)
            else if file_size entry.file > media_cap then
              Refuse
                ( 413,
                  Printf.sprintf "file too large to preview (%s, cap %s)"
                    (human_size (file_size entry.file))
                    (human_size media_cap) )
            else Raw entry.file)
    | _ -> Refuse (404, "not found")

(* Route handler for the serve Web UI port, same shape as
   Image_web_preview.handle. *)
let handle ~path ~query =
  match route ~path ~query with
  | Not_ours -> None
  | Refuse (status, message) -> Some (status, "text/plain; charset=utf-8", message)
  | Page (id, token, file) ->
      Some (200, "text/html; charset=utf-8", page_html ~id ~token file)
  | Raw file -> (
      try
        let body, _ = read_capped file media_cap in
        Some (200, mime_of_path file, body)
      with _ -> Some (404, "text/plain", "file not found: " ^ file))

(* ---------- loopback listener (web containers) ----------
   Started on first use in a web container: the proxy URL must
   reach a live port in this process, whether or not a serve
   is running elsewhere. Loopback only; only the two preview
   route families answer, everything else 404. *)

let listener_port : int option ref = ref None
let listener_lock = Mutex.create ()

let status_text = function
  | 200 -> "200 OK"
  | 403 -> "403 Forbidden"
  | 404 -> "404 Not Found"
  | 413 -> "413 Payload Too Large"
  | _ -> "500 Internal Server Error"

let write_all fd text =
  let bytes = Bytes.of_string text in
  let rec go offset =
    if offset < Bytes.length bytes then
      let written = Unix.write fd bytes offset (Bytes.length bytes - offset) in
      go (offset + written)
  in
  go 0

let serve_connection fd =
  try
    let buffer = Bytes.create 8192 in
    let read = Unix.read fd buffer 0 (Bytes.length buffer) in
    let request = Bytes.sub_string buffer 0 read in
    let first_line =
      match String.split_on_char '\n' request with
      | line :: _ -> String.trim line
      | [] -> ""
    in
    let target =
      match String.split_on_char ' ' first_line with
      | _ :: target :: _ -> target
      | _ -> "/"
    in
    let path, query =
      match String.index_opt target '?' with
      | Some i ->
          ( String.sub target 0 i,
            String.sub target (i + 1) (String.length target - i - 1) )
      | None -> (target, "")
    in
    let respond status content_type body =
      write_all fd
        (Printf.sprintf
           "HTTP/1.1 %s\r\ncontent-type: %s\r\ncontent-length: %d\r\n\
            cache-control: no-store\r\nconnection: close\r\n\r\n"
           (status_text status) content_type (String.length body));
      write_all fd body
    in
    (match route ~path ~query with
     | Page (id, token, file) ->
         respond 200 "text/html; charset=utf-8" (page_html ~id ~token file)
     | Raw file ->
         (* stream media from disk; never whole-file in memory *)
         let size = file_size file in
         write_all fd
           (Printf.sprintf
              "HTTP/1.1 200 OK\r\ncontent-type: %s\r\ncontent-length: \
               %d\r\ncache-control: no-store\r\nconnection: close\r\n\r\n"
              (mime_of_path file) size);
         let ic = open_in_bin file in
         let chunk = Bytes.create 65536 in
         let rec pump () =
           let got = input ic chunk 0 (Bytes.length chunk) in
           if got > 0 then begin
             let rec write_from offset =
               if offset < got then
                 write_from
                   (offset + Unix.write fd chunk offset (got - offset))
             in
             write_from 0;
             pump ()
           end
         in
         (try pump () with _ -> ());
         close_in_noerr ic
     | Refuse (status, message) ->
         respond status "text/plain; charset=utf-8" message
     | Not_ours -> (
         match Image_web_preview.handle ~path ~query with
         | Some (status, content_type, body) -> respond status content_type body
         | None -> respond 404 "text/plain" "not found"));
    Unix.close fd
  with _ -> (try Unix.close fd with _ -> ())

let ensure_listener () =
  Mutex.lock listener_lock;
  let result =
    match !listener_port with
    | Some port -> Some port
    | None -> (
        try
          let socket = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
          Unix.setsockopt socket Unix.SO_REUSEADDR true;
          let wanted =
            match Sys.getenv_opt "OPENCODE_FILE_PREVIEW_PORT" with
            | Some value -> int_of_string_opt value
            | None -> None
          in
          Unix.bind socket
            (Unix.ADDR_INET
               (Unix.inet_addr_loopback, Option.value wanted ~default:0));
          Unix.listen socket 16;
          let port =
            match Unix.getsockname socket with
            | Unix.ADDR_INET (_, port) -> port
            | _ -> 0
          in
          if port < 2000 || port > 65000 then begin
            Unix.close socket;
            None
          end
          else begin
            listener_port := Some port;
            ignore
              (Thread.create
                 (fun () ->
                   while true do
                     try
                       let fd, _ = Unix.accept socket in
                       ignore (Thread.create serve_connection fd)
                     with _ -> Unix.sleepf 0.05
                   done)
                 ());
            Some port
          end
        with _ -> None)
  in
  Mutex.unlock listener_lock;
  result

(* Public preview URL for [file] in a web container: register
   only this file, ensure the loopback listener, and build the
   proxy URL. [None] outside a container or when the listener
   cannot start (the caller falls back to the local panel and
   says so). *)
let web_preview_url file =
  if not (Image_web_preview.is_web_container ()) then None
  else
    match ensure_listener () with
    | None -> None
    | Some port ->
        let id, token = register file in
        Image_web_preview.preview_url ~port ~path:(preview_path id token)

(* Same for the image gallery route family (the dialog
   auto-URL): register the shown images, return the URL. *)
let web_gallery_url files =
  if files = [] || not (Image_web_preview.is_web_container ()) then None
  else
    match ensure_listener () with
    | None -> None
    | Some port ->
        let id, token = Image_web_preview.register files in
        Image_web_preview.preview_url ~port
          ~path:(Image_web_preview.gallery_path id token)
