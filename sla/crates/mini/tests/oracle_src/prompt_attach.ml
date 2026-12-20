(* Face of lib/prompt_attach.ml for the mini differential:
   verbatim pure parts (mime/base64/read_local/normalize/
   parse_filepaths/resolve_pasted/label_for/kept_uri/files_json);
   read_clipboard is scripted through [clipboard_stub] so the
   oracle drives Mini.paste_clipboard deterministically. The
   base64 body is verbatim from lib/tui_effects.ml lines
   220-242 (Prompt_attach.base64 aliases it). *)

let max_local_attachment_bytes = 20 * 1024 * 1024
let max_pasted_filepaths = 32

let mime_of_path path =
  let ext =
    match String.rindex_opt path '.' with
    | Some i ->
        String.lowercase_ascii (String.sub path i (String.length path - i))
    | None -> ""
  in
  match ext with
  | ".avif" -> Some "image/avif"
  | ".gif" -> Some "image/gif"
  | ".jpeg" | ".jpg" -> Some "image/jpeg"
  | ".m4v" -> Some "video/x-m4v"
  | ".mov" -> Some "video/quicktime"
  | ".mp4" -> Some "video/mp4"
  | ".pdf" -> Some "application/pdf"
  | ".png" -> Some "image/png"
  | ".svg" -> Some "image/svg+xml"
  | ".webp" -> Some "image/webp"
  | _ -> None


let base64 alphabet_input =
  let alphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  in
  let len = String.length alphabet_input in
  let buffer = Buffer.create ((len + 2) / 3 * 4) in
  let rec go i =
    if i < len then begin
      let a = Char.code alphabet_input.[i] in
      let b = if i + 1 < len then Char.code alphabet_input.[i + 1] else 0 in
      let c = if i + 2 < len then Char.code alphabet_input.[i + 2] else 0 in
      Buffer.add_char buffer alphabet.[a lsr 2];
      Buffer.add_char buffer alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      Buffer.add_char buffer
        (if i + 1 < len then alphabet.[((b land 15) lsl 2) lor (c lsr 6)]
         else '=');
      Buffer.add_char buffer
        (if i + 2 < len then alphabet.[c land 63] else '=');
      go (i + 3)
    end
  in
  go 0;
  Buffer.contents buffer

let read_bounded path max_bytes =
  try
    let st = Unix.stat path in
    if st.Unix.st_kind <> Unix.S_REG || st.Unix.st_size > max_bytes then None
    else
      let ic = open_in_bin path in
      let data = really_input_string ic st.Unix.st_size in
      close_in ic;
      if String.length data > max_bytes then None else Some data
  with _ -> None

type attachment =
  | Svg_text of { content : string; filename : string }
  | File_data of { uri : string; filename : string; path : string }

(* pathToFileURL: percent-encode everything outside the unreserved
   set and the path separator. *)
let file_url_of_path path =
  let absolute =
    if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path
    else path
  in
  let buf = Buffer.create (String.length absolute + 8) in
  Buffer.add_string buf "file://";
  String.iter
    (fun c ->
      if
        (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c = '/' || c = '-' || c = '_' || c = '.' || c = '~'
      then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "%%%02X" (Char.code c)))
    absolute;
  Buffer.contents buf

let absolute_path path =
  if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path
  else path

(* readPastedAttachment: with rich media a video stays a path (stat
   only, read at send); otherwise readLocalAttachment rejects it. *)
let read_local ?(video = false) path max_bytes =
  match mime_of_path path with
  | None -> None
  | Some mime
    when video
         && String.length mime >= 6
         && String.sub mime 0 6 = "video/" -> (
      try
        let st = Unix.stat path in
        if st.Unix.st_kind <> Unix.S_REG || st.Unix.st_size > max_bytes then
          None
        else
          Some
            (File_data
               {
                 uri = file_url_of_path path;
                 filename = Filename.basename path;
                 path = absolute_path path;
               })
      with _ -> None)
  | Some mime
    when not
           (String.length mime >= 6
           && String.sub mime 0 6 = "image/"
           || mime = "application/pdf") ->
      None
  | Some "image/svg+xml" -> (
      match read_bounded path max_bytes with
      | Some content ->
          Some (Svg_text { content; filename = Filename.basename path })
      | None -> None)
  | Some mime -> (
      match read_bounded path max_bytes with
      | Some content ->
          Some
            (File_data
               {
                 uri = "data:" ^ mime ^ ";base64," ^ base64 content;
                 filename = Filename.basename path;
                 path =
                   (if Filename.is_relative path then
                      Filename.concat (Sys.getcwd ()) path
                    else path);
               })
      | None -> None)

(* normalizePastedFilepath (non-win32): strip quotes, file:// decode,
   WSL drive mapping, backslash unescape *)
let normalize_filepath value =
  let raw =
    let n = String.length value in
    let a = ref 0 and b = ref n in
    while !a < n && (value.[!a] = '\'' || value.[!a] = '"') do
      incr a
    done;
    while !b > !a && (value.[!b - 1] = '\'' || value.[!b - 1] = '"') do
      decr b
    done;
    String.sub value !a (!b - !a)
  in
  if String.length raw >= 7 && String.sub raw 0 7 = "file://" then
    let rest = String.sub raw 7 (String.length raw - 7) in
    let path =
      if String.length rest >= 9 && String.sub rest 0 9 = "localhost" then
        String.sub rest 9 (String.length rest - 9)
      else rest
    in
    (* percent-decode, reject encoded separators like the original *)
    let lower = String.lowercase_ascii path in
    let contains sub =
      let rec go i =
        i + String.length sub <= String.length lower
        && (String.sub lower i (String.length sub) = sub || go (i + 1))
      in
      go 0
    in
    if contains "%2f" || contains "%5c" then raw
    else
      let buf = Buffer.create (String.length path) in
      let rec go i =
        if i < String.length path then
          if
            path.[i] = '%' && i + 2 < String.length path
          then
            match int_of_string_opt ("0x" ^ String.sub path (i + 1) 2) with
            | Some c ->
                Buffer.add_char buf (Char.chr c);
                go (i + 3)
            | None ->
                Buffer.add_char buf path.[i];
                go (i + 1)
          else begin
            Buffer.add_char buf path.[i];
            go (i + 1)
          end
      in
      go 0;
      Buffer.contents buf
  else if
    String.length raw >= 3
    && raw.[1] = ':'
    && (raw.[2] = '\\' || raw.[2] = '/')
    && ((raw.[0] >= 'A' && raw.[0] <= 'Z') || (raw.[0] >= 'a' && raw.[0] <= 'z'))
  then
    "/mnt/"
    ^ String.make 1 (Char.lowercase_ascii raw.[0])
    ^ "/"
    ^ String.map
        (fun c -> if c = '\\' then '/' else c)
        (String.sub raw 3 (String.length raw - 3))
  else
    let buf = Buffer.create (String.length raw) in
    let rec go i =
      if i < String.length raw then
        if raw.[i] = '\\' && i + 1 < String.length raw then begin
          Buffer.add_char buf raw.[i + 1];
          go (i + 2)
        end
        else begin
          Buffer.add_char buf raw.[i];
          go (i + 1)
        end
    in
    go 0;
    Buffer.contents buf

(* parsePastedFilepaths: shell-ish split with quotes/escapes *)
let parse_filepaths value =
  let result = ref [] in
  let current = Buffer.create 64 in
  let quote = ref None in
  let ok = ref true in
  let push () =
    if Buffer.length current > 0 then begin
      result := normalize_filepath (Buffer.contents current) :: !result;
      Buffer.clear current
    end
  in
  let n = String.length value in
  let rec go i =
    if i < n && !ok then
      let c = value.[i] in
      match !quote with
      | Some q ->
          if c = q then begin
            quote := None;
            go (i + 1)
          end
          else if c = '\\' && q = '"' && i + 1 < n then begin
            Buffer.add_char current value.[i + 1];
            go (i + 2)
          end
          else begin
            Buffer.add_char current c;
            go (i + 1)
          end
      | None ->
          if c = '\'' || c = '"' then begin
            quote := Some c;
            go (i + 1)
          end
          else if c = '\\' && i + 1 < n then begin
            Buffer.add_char current value.[i + 1];
            go (i + 2)
          end
          else if c = ' ' || c = '\t' || c = '\n' || c = '\r' then begin
            push ();
            if List.length !result > max_pasted_filepaths then ok := false;
            go (i + 1)
          end
          else begin
            Buffer.add_char current c;
            go (i + 1)
          end
  in
  go 0;
  if !quote <> None || not !ok then []
  else begin
    push ();
    if List.length !result > max_pasted_filepaths then []
    else List.rev !result
  end

(* resolvePastedAttachments: single path, else multi-path within the
   shared 20MB budget; any failure leaves the paste as text *)
let resolve_pasted ?(video = false) text =
  let pasted = String.trim text in
  let filepath = normalize_filepath pasted in
  if
    (String.length filepath >= 7 && String.sub filepath 0 7 = "http://")
    || (String.length filepath >= 8 && String.sub filepath 0 8 = "https://")
  then None
  else
    match read_local ~video filepath max_local_attachment_bytes with
    | Some attachment -> Some [ attachment ]
    | None -> (
        let filepaths = parse_filepaths pasted in
        if List.length filepaths <= 1 then None
        else
          let rec go remaining acc = function
            | [] -> Some (List.rev acc)
            | candidate :: rest -> (
                match read_local ~video candidate remaining with
                | None -> None
                | Some attachment ->
                    let size =
                      match attachment with
                      | Svg_text { content; _ } -> String.length content
                      | File_data { uri; path; _ }
                        when String.length uri >= 5
                             && String.sub uri 0 5 = "file:" ->
                          (* video: budget on the stat size *)
                          (try (Unix.stat path).Unix.st_size with _ -> 0)
                      | File_data { uri; _ } ->
                          (* base64 inflates 4/3; budget on raw approx *)
                          String.length uri * 3 / 4
                    in
                    go (remaining - size) (attachment :: acc) rest)
          in
          go max_local_attachment_bytes [] filepaths)

(* oversizedPastedVideo: the video that takes an otherwise
   attachable paste over the limit, so the paste stays text and the
   caller can warn. *)

let label_for files uri =
  let kind =
    if String.length uri >= 11 && String.sub uri 0 11 = "data:image/" then
      Some "Image"
    else if
      String.length uri >= 21 && String.sub uri 0 21 = "data:application/pdf;"
    then Some "PDF"
    else if
      (String.length uri >= 11 && String.sub uri 0 11 = "data:video/")
      ||
      let lower = String.lowercase_ascii uri in
      String.length lower >= 5
      && String.sub lower 0 5 = "file:"
      && List.exists
           (fun ext ->
             let n = String.length lower and m = String.length ext in
             n >= m && String.sub lower (n - m) m = ext)
           [ ".mp4"; ".mov"; ".m4v" ]
    then Some "Video"
    else None
  in
  match kind with
  | None -> None
  | Some kind ->
      let prefix = "[" ^ kind ^ " " in
      let highest =
        List.fold_left
          (fun acc (f : Tui_input.file_chip) ->
            let label = f.label in
            if
              String.length label > String.length prefix
              && String.sub label 0 (String.length prefix) = prefix
              && label.[String.length label - 1] = ']'
            then
              match
                int_of_string_opt
                  (String.sub label (String.length prefix)
                     (String.length label - String.length prefix - 1))
              with
              | Some n -> max acc n
              | None -> acc
            else acc)
          0 files
      in
      Some (Printf.sprintf "[%s %d]" kind (highest + 1))

(* --- clipboard read (ctrl+v prompt.paste) --- *)

type clipboard_content = Image of string * string (* mime, base64 *)
  | Text of string

let clipboard_stub : clipboard_content option ref = ref None

let read_clipboard () = !clipboard_stub

let kept_uri (f : Tui_input.file_chip) =
  if String.length f.uri < 5 || String.sub f.uri 0 5 <> "file:" then
    Some f.uri
  else
    match f.path with
    | None -> Some f.uri
    | Some path -> (
        match read_bounded path max_local_attachment_bytes with
        | None -> None
        | Some content ->
            let mime =
              match mime_of_path path with
              | Some mime
                when String.length mime >= 6
                     && (String.sub mime 0 6 = "video/"
                        || String.sub mime 0 6 = "image/") ->
                  mime
              | _ ->
                  let ext =
                    match String.rindex_opt path '.' with
                    | Some i ->
                        String.lowercase_ascii
                          (String.sub path (i + 1)
                             (String.length path - i - 1))
                    | None -> ""
                  in
                  "video/" ^ ext
            in
            Some ("data:" ^ mime ^ ";base64," ^ base64 content))

(* Submit files payload (PromptInput.FileAttachment shape) *)
let files_json (files : Tui_input.file_chip list) =
  let files =
    List.filter_map
      (fun (f : Tui_input.file_chip) ->
        Option.map (fun uri -> { f with uri }) (kept_uri f))
      files
  in
  match files with
  | [] -> None
  | _ ->
      Some
        (List.map
           (fun (f : Tui_input.file_chip) ->
             Message.Object
               ([
                  ("uri", Message.String f.uri);
                  ( "mention",
                    Message.Object
                      [
                        ("start", Message.Int ( f.start));
                        ("end", Message.Int ( f.stop));
                        ("text", Message.String f.label);
                      ] );
                ]
               @
               match f.name with
               | Some name -> [ ("name", Message.String name) ]
               | None -> []))
           files)
