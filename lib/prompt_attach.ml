(* Prompt attachments + history persistence, mirroring
   component/prompt/local-attachment.ts, prompt/attachment.ts and
   prompt/history.tsx. Clipboard reads are bounded: tool probe is
   PATH lookup only, the read itself runs with a hard timeout so a
   wedged xclip/wl-paste never blocks the TUI. *)

let max_local_attachment_bytes = 20 * 1024 * 1024
let max_pasted_filepaths = 32

(* node:path extname (local-attachment.ts mimeTypes lookup and
   readKeptAttachments' video/<ext> fallback, both then
   toLowerCase): the suffix from the last dot of the final
   component; a dotfile named ".png" and a ".." component have no
   extension, and a trailing separator does not hide one
   ("a.png/" is a png). Only the platform separator splits
   components: on POSIX a backslash is an ordinary filename
   character, so a.png-backslash has that backslash in its
   extension and does not attach. toLowerCase is full Unicode (an extension spelled
   with U+0130 or U+212A folds like the original's). *)
let extension_of_path path =
  let separator c = c = '/' || (Platform.is_windows && c = '\\') in
  let rec trim_end i =
    if i > 0 && separator path.[i - 1] then trim_end (i - 1) else i
  in
  let stop = trim_end (String.length path) in
  let rec component_start i =
    if i <= 0 then 0
    else if separator path.[i - 1] then i
    else component_start (i - 1)
  in
  let start = component_start stop in
  if String.sub path start (stop - start) = ".." then ""
  else
    let rec dot i =
      if i <= start then None
      else if path.[i - 1] = '.' then Some (i - 1)
      else dot (i - 1)
    in
    match dot stop with
    | Some i when i > start ->
        Tui_input.lowercase_unicode (String.sub path i (stop - i))
    | _ -> ""

let mime_of_path path =
  let ext = extension_of_path path in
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

let base64 = Tui_effects.base64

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

(* pathToFileURL / reference-completion.ts serverFileURL: the path
   resolved first, then Node's URL path percent-encode set plus %
   and backslash; a Windows drive or UNC server path (a remote
   reference root) keeps its flavor: file:///C:/... or
   file://server/share/... *)
let file_url_of_path path =
  let is_alpha c =
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
  in
  (* serverPathFlavor's /^[a-z]:[\\/]/i: the case fold also
     matches U+212A (Kelvin, folds to k) and U+017F (long s,
     folds to s), so those spellings are win32-flavored too *)
  let windows_drive =
    (String.length path >= 3 && is_alpha path.[0] && path.[1] = ':'
     && (path.[2] = '\\' || path.[2] = '/'))
    || List.exists
         (fun letter ->
           let prefix = letter ^ ":/" in
           let prefix_back = letter ^ ":\\" in
           String.starts_with ~prefix path
           || String.starts_with ~prefix:prefix_back path)
         [ "\u{212a}"; "\u{017f}" ]
  in
  let unc =
    String.length path >= 2
    && ((path.[0] = '\\' && path.[1] = '\\')
        || (path.[0] = '/' && path.[1] = '/'
            && String.length path > 2 && path.[2] <> '/'))
  in
  (* The URL path percent-encode set (serverFileURL's pathname
     setter, pathToFileURL): control bytes, non-ASCII bytes and
     the quote, hash, percent, angle, question, caret, backtick,
     brace and backslash characters; the rest (pipe included)
     stays literal. *)
  let encode text =
    let buf = Buffer.create (String.length text + 8) in
    String.iter
      (fun c ->
        let code = Char.code c in
        if
          code <= 0x20 || code >= 0x7f
          || String.contains "\"#%<>?^`{}\\" c
        then Buffer.add_string buf (Printf.sprintf "%%%02X" code)
        else Buffer.add_char buf c)
      text;
    Buffer.contents buf
  in
  (* path.resolve: "." and ".." segments fold lexically, a trailing
     separator survives. [keep] leading segments (a drive or a UNC
     host/share) are never folded away. *)
  let resolve_segments ~keep ~trailing segments =
    let rec go kept = function
      | [] -> List.rev kept
      | ("" | ".") :: rest -> go kept rest
      | ".." :: rest -> (
          match kept with
          | _ :: tail when List.length kept > keep -> go tail rest
          | _ -> go kept rest)
      | segment :: rest -> go (segment :: kept) rest
    in
    let resolved = go [] segments in
    "/" ^ String.concat "/" resolved
    ^ if trailing && resolved <> [] then "/" else ""
  in
  let trailing_slash text =
    String.length text > 0
    && (text.[String.length text - 1] = '/'
       || text.[String.length text - 1] = '\\')
  in
  (* serverFileURL assigns the UNC host through url.hostname:
     the host ends at ? or #, a colon outside an IPv6 literal (or
     any forbidden domain code point, after %-decoding an ASCII
     host) makes the assignment fail and leaves no host, and
     localhost serializes as no host at all -- so
     \\localhost\share\a.ts is file:///share/a.ts, not
     file://localhost/share/a.ts.  A host ending in a number is
     an IPv4 address and reserializes canonically (127.1 is
     127.0.0.1); one that does not parse leaves no host. *)
  let unc_host raw =
    let host =
      let stop =
        let rec go i =
          if i >= String.length raw then i
          else if raw.[i] = '?' || raw.[i] = '#' then i
          else go (i + 1)
        in
        go 0
      in
      String.sub raw 0 stop
    in
    let bracketed =
      String.length host >= 2 && host.[0] = '['
      && host.[String.length host - 1] = ']'
    in
    if host = "" then None
    else if bracketed then
      let inner = String.sub host 1 (String.length host - 2) in
      let piece text =
        text <> "" && String.length text <= 4
        && String.for_all
             (fun c ->
               (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')
               || (c >= 'A' && c <= 'F'))
             text
      in
      let side text allow_tail =
        if text = "" then Some 0
        else
          let parts = String.split_on_char ':' text in
          let rec go = function
            | [] -> Some 0
            | [ last ] when allow_tail && String.contains last '.' -> (
                match String.split_on_char '.' last with
                | [ a; b; c; d ] ->
                    let octet s =
                      s <> ""
                      && not (String.length s > 1 && s.[0] = '0')
                      && String.for_all
                           (fun ch -> ch >= '0' && ch <= '9')
                           s
                      && (match int_of_string_opt s with
                          | Some n -> n <= 255
                          | None -> false)
                    in
                    if octet a && octet b && octet c && octet d then
                      Some 2
                    else None
                | _ -> None)
            | head :: rest -> (
                match go rest with
                | Some n when piece head -> Some (n + 1)
                | _ -> None)
          in
          go parts
      in
      let valid =
        let rec find_double i =
          if i + 1 >= String.length inner then None
          else if inner.[i] = ':' && inner.[i + 1] = ':' then Some i
          else find_double (i + 1)
        in
        match find_double 0 with
        | Some at -> (
            match
              ( side (String.sub inner 0 at) false,
                side
                  (String.sub inner (at + 2)
                     (String.length inner - at - 2))
                  true )
            with
            | Some left, Some right -> left + right <= 7
            | _ -> false)
        | None -> side inner true = Some 8
      in
      if valid then Some (encode (String.lowercase_ascii host)) else None
    else if String.contains host ':' then None
    else
      let decoded =
        let buf = Buffer.create (String.length host) in
        let hex c =
          if c >= '0' && c <= '9' then Char.code c - Char.code '0'
          else if c >= 'a' && c <= 'f' then Char.code c - Char.code 'a' + 10
          else if c >= 'A' && c <= 'F' then Char.code c - Char.code 'A' + 10
          else -1
        in
        let rec go i =
          if i >= String.length host then Some (Buffer.contents buf)
          else if host.[i] = '%' then
            if
              i + 2 < String.length host
              && hex host.[i + 1] >= 0 && hex host.[i + 2] >= 0
            then begin
              Buffer.add_char buf
                (Char.chr ((hex host.[i + 1] * 16) + hex host.[i + 2]));
              go (i + 3)
            end
            else None
          else begin
            Buffer.add_char buf host.[i];
            go (i + 1)
          end
        in
        go 0
      in
      match decoded with
      | None -> None
      | Some decoded ->
          if
            decoded = ""
            || String.exists
                 (fun c ->
                   Char.code c <= 0x20 || Char.code c = 0x7f
                   || String.contains "#%/:<>?@[\\]^|" c)
                 decoded
          then None
          else
            let lower = Tui_input.lowercase_unicode decoded in
            if lower = "localhost" then None
            else
              (* ends-in-a-number hosts are IPv4 (prompt_server) *)
              let ipv4_number text =
                if text = "" then None
                else
                  let radix, digits =
                    if
                      String.length text >= 2 && text.[0] = '0'
                      && (text.[1] = 'x' || text.[1] = 'X')
                    then (16, String.sub text 2 (String.length text - 2))
                    else if String.length text > 1 && text.[0] = '0' then
                      (8, String.sub text 1 (String.length text - 1))
                    else (10, text)
                  in
                  if digits = "" then Some 0.
                  else
                    let digit c =
                      if c >= '0' && c <= '9' then Char.code c - Char.code '0'
                      else if c >= 'a' && c <= 'f' then
                        Char.code c - Char.code 'a' + 10
                      else if c >= 'A' && c <= 'F' then
                        Char.code c - Char.code 'A' + 10
                      else radix
                    in
                    let rec go i acc =
                      if i >= String.length digits then Some acc
                      else
                        let d = digit digits.[i] in
                        if d >= radix then None
                        else
                          go (i + 1)
                            ((acc *. float_of_int radix) +. float_of_int d)
                    in
                    go 0 0.
              in
              let parts = String.split_on_char '.' lower in
              let parts =
                match List.rev parts with
                | "" :: rest when rest <> [] -> List.rev rest
                | _ -> parts
              in
              let ends_in_number =
                match List.rev parts with
                | [] -> false
                | last :: _ ->
                    last <> ""
                    && (String.for_all
                          (fun c -> c >= '0' && c <= '9')
                          last
                        || ipv4_number last <> None)
              in
              if not ends_in_number then Some (encode lower)
              else if List.length parts > 4 then None
              else
                let numbers = List.map ipv4_number parts in
                if List.exists Option.is_none numbers then None
                else
                  let numbers = List.map Option.get numbers in
                  let rec nonlast_ok = function
                    | [] | [ _ ] -> true
                    | n :: rest -> n <= 255. && nonlast_ok rest
                  in
                  let last = List.nth numbers (List.length numbers - 1) in
                  let limit =
                    256. ** float_of_int (5 - List.length numbers)
                  in
                  if not (nonlast_ok numbers) || last >= limit then None
                  else
                    let value =
                      List.fold_left
                        (fun (acc, counter) n ->
                          ( acc
                            +. (n
                                *. (256.
                                    ** float_of_int (3 - counter))),
                            counter + 1 ))
                        (last, 0)
                        (List.filteri
                           (fun i _ -> i < List.length numbers - 1)
                           numbers)
                      |> fst
                    in
                    let byte shift =
                      int_of_float (Float.floor (value /. shift)) mod 256
                    in
                    Some
                      (Printf.sprintf "%d.%d.%d.%d" (byte 16777216.)
                         (byte 65536.) (byte 256.) (byte 1.))
  in
  if windows_drive then
    let slashed =
      String.map (fun c -> if c = '\\' then '/' else c) path
    in
    "file://"
    ^ encode
        (resolve_segments ~keep:1 ~trailing:(trailing_slash path)
           (String.split_on_char '/' slashed))
  else if unc then
    let normalized =
      String.map (fun c -> if c = '\\' then '/' else c) path
    in
    let rest = String.sub normalized 2 (String.length normalized - 2) in
    (match String.index_opt rest '/' with
     | None ->
         "file://" ^ Option.value (unc_host rest) ~default:"" ^ "/"
     | Some slash ->
         let host = unc_host (String.sub rest 0 slash) in
         let tail =
           String.sub rest slash (String.length rest - slash)
         in
         "file://" ^ Option.value host ~default:""
         ^ encode
             (resolve_segments ~keep:1 ~trailing:(trailing_slash path)
                (String.split_on_char '/' tail)))
  else
    let absolute =
      if Filename.is_relative path then
        Filename.concat (Sys.getcwd ()) path
      else path
    in
    (* a POSIX path's backslash is a filename byte, encoded *)
    "file://"
    ^ encode
        (resolve_segments ~keep:0 ~trailing:(trailing_slash path)
           (String.split_on_char '/' absolute))

(* resolvePastedAttachments: path.resolve(filepath) -- absolute and
   lexically normalized, so "./sub/../a.png" and "/tmp//a.png"
   store the resolved path, not the pasted spelling. A Windows
   drive/UNC spelling is left as pasted (its flavor resolves on
   that platform, as file_url_of_path keeps it). *)
let absolute_path path =
  let windows_drive =
    String.length path >= 3
    && ((path.[0] >= 'a' && path.[0] <= 'z')
       || (path.[0] >= 'A' && path.[0] <= 'Z'))
    && path.[1] = ':' && (path.[2] = '\\' || path.[2] = '/')
  in
  if windows_drive || String.starts_with ~prefix:"\\\\" path then path
  else
    let absolute =
      if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path
      else path
    in
    let segments =
      List.fold_left
        (fun acc segment ->
          match segment with
          | "" | "." -> acc
          | ".." -> ( match acc with _ :: rest -> rest | [] -> [])
          | segment -> segment :: acc)
        [] (String.split_on_char '/' absolute)
    in
    "/" ^ String.concat "/" (List.rev segments)

(* String::from_utf8_lossy: valid sequences copy verbatim, each
   maximal invalid subpart becomes one U+FFFD. *)
let utf8_lossy text =
  let n = String.length text in
  let byte i = Char.code text.[i] in
  let buf = Buffer.create n in
  let rec go i =
    if i < n then
      let b = byte i in
      if b < 0x80 then begin
        Buffer.add_char buf text.[i];
        go (i + 1)
      end
      else
        let width, lo, hi =
          if b >= 0xC2 && b <= 0xDF then (2, 0x80, 0xBF)
          else if b = 0xE0 then (3, 0xA0, 0xBF)
          else if b = 0xED then (3, 0x80, 0x9F)
          else if b >= 0xE1 && b <= 0xEF then (3, 0x80, 0xBF)
          else if b = 0xF0 then (4, 0x90, 0xBF)
          else if b = 0xF4 then (4, 0x80, 0x8F)
          else if b >= 0xF1 && b <= 0xF3 then (4, 0x80, 0xBF)
          else (0, 0, 0)
        in
        if width = 0 then begin
          Buffer.add_string buf "\xef\xbf\xbd";
          go (i + 1)
        end
        else
          let rec valid k =
            if k >= width then width
            else if i + k >= n then k
            else
              let c = byte (i + k) in
              let lo, hi = if k = 1 then (lo, hi) else (0x80, 0xBF) in
              if c >= lo && c <= hi then valid (k + 1) else k
          in
          let matched = valid 1 in
          if matched = width then begin
            Buffer.add_substring buf text i width;
            go (i + width)
          end
          else begin
            Buffer.add_string buf "\xef\xbf\xbd";
            go (i + matched)
          end
  in
  go 0;
  Buffer.contents buf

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
          (* readLocalAttachment: the SVG as lossy UTF-8 text; an
             empty one, or one the lossy decode grows past the
             budget, does not attach. *)
          let content = utf8_lossy content in
          if content = "" || String.length content > max_bytes then None
          else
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
                 path = absolute_path path;
               })
      | None -> None)

(* decodeFileURL (non-win32): a local file:// URL as a path; None
   for a foreign host, an encoded separator, or a malformed escape,
   so the caller keeps the pasted text as it stands. The URL's
   query and fragment are not part of the path. *)
let decode_file_url value =
  if String.length value < 7 || String.sub value 0 7 <> "file://" then None
  else
    (* new URL(value) semantics for the file scheme: ASCII tab
       and newline are removed anywhere, the host is lowercased
       (LOCALHOST is local), a backslash separates path segments
       like a slash, dot segments fold (the %2e spellings too),
       and the query/fragment are not part of the pathname. *)
    let value =
      String.concat ""
        (String.split_on_char '\t' value
        |> List.map (fun part ->
               String.concat "" (String.split_on_char '\n' part)
               |> String.split_on_char '\r'
               |> String.concat ""))
    in
    let rest = String.sub value 7 (String.length value - 7) in
    let rest =
      let stop =
        match (String.index_opt rest '?', String.index_opt rest '#') with
        | Some a, Some b -> min a b
        | Some a, None -> a
        | None, Some b -> b
        | None, None -> String.length rest
      in
      String.sub rest 0 stop
    in
    let separator =
      match (String.index_opt rest '/', String.index_opt rest '\\') with
      | Some a, Some b -> Some (min a b)
      | Some _ as found, None -> found
      | None, found -> found
    in
    (* the URL host parser percent-decodes before comparing, so
       file://%6cocalhost/... is local; a host that decodes to
       anything else (localhost. included) stays foreign *)
    let local_host host =
      let hex c =
        if c >= '0' && c <= '9' then Some (Char.code c - Char.code '0')
        else if c >= 'a' && c <= 'f' then
          Some (Char.code c - Char.code 'a' + 10)
        else if c >= 'A' && c <= 'F' then
          Some (Char.code c - Char.code 'A' + 10)
        else None
      in
      let buf = Buffer.create (String.length host) in
      let rec go i =
        if i >= String.length host then Some (Buffer.contents buf)
        else if host.[i] = '%' then
          if i + 2 < String.length host then
            match (hex host.[i + 1], hex host.[i + 2]) with
            | Some hi, Some lo ->
                Buffer.add_char buf (Char.chr ((hi * 16) + lo));
                go (i + 3)
            | _ -> None
          else None
        else begin
          Buffer.add_char buf host.[i];
          go (i + 1)
        end
      in
      match go 0 with
      | Some decoded ->
          let decoded = String.lowercase_ascii decoded in
          decoded = "" || decoded = "localhost"
      | None -> false
    in
    let path =
      match separator with
      | None -> if local_host rest then Some "/" else None
      | Some slash ->
          if local_host (String.sub rest 0 slash) then
            Some
              (String.map
                 (fun c -> if c = '\\' then '/' else c)
                 (String.sub rest slash (String.length rest - slash)))
          else None
    in
    match path with
    | None -> None
    | Some path ->
        let lower = String.lowercase_ascii path in
        let contains sub =
          let rec go i =
            i + String.length sub <= String.length lower
            && (String.sub lower i (String.length sub) = sub || go (i + 1))
          in
          go 0
        in
        if contains "%2f" || contains "%5c" then None
        else
          (* WHATWG path normalization: "." and ".." segments
             (including %2e spellings) fold, never past the root,
             and a trailing dot segment keeps the trailing slash;
             empty segments stay, so the pathname of
             file:///a//b.png is /a//b.png and file:////a is //a
             (a ".." after an empty segment pops that segment) *)
          let path =
            let segments =
              match String.split_on_char '/' path with
              | "" :: rest -> rest
              | segments -> segments
            in
            let is_dot segment =
              let segment = String.lowercase_ascii segment in
              segment = "." || segment = "%2e"
            in
            let is_dotdot segment =
              let segment = String.lowercase_ascii segment in
              segment = ".." || segment = ".%2e" || segment = "%2e."
              || segment = "%2e%2e"
            in
            let pop = function _ :: rest -> rest | [] -> [] in
            let rec go acc = function
              | [] -> List.rev acc
              | [ last ] when is_dot last || is_dotdot last ->
                  let acc = if is_dotdot last then pop acc else acc in
                  List.rev ("" :: acc)
              | segment :: rest ->
                  if is_dot segment then go acc rest
                  else if is_dotdot segment then go (pop acc) rest
                  else go (segment :: acc) rest
            in
            "/" ^ String.concat "/" (go [] segments)
          in
          let buf = Buffer.create (String.length path) in
          let hex c =
            if c >= '0' && c <= '9' then Some (Char.code c - Char.code '0')
            else if c >= 'a' && c <= 'f' then
              Some (Char.code c - Char.code 'a' + 10)
            else if c >= 'A' && c <= 'F' then
              Some (Char.code c - Char.code 'A' + 10)
            else None
          in
          let rec go i =
            if i >= String.length path then Some (Buffer.contents buf)
            else if path.[i] = '%' then
              if i + 2 >= String.length path then None
              else
                match (hex path.[i + 1], hex path.[i + 2]) with
                | Some hi, Some lo ->
                    Buffer.add_char buf (Char.chr (hi * 16 + lo));
                    go (i + 3)
                | _ -> None
            else begin
              Buffer.add_char buf path.[i];
              go (i + 1)
            end
          in
          (* decodeURIComponent throws on a percent-decoded pathname
             that is not valid UTF-8 (%FF, an overlong %C0%AF, a
             surrogate %ED%A0%80, a truncated sequence), so the
             paste keeps its text instead of naming a file with
             those bytes. utf8_lossy is the identity exactly on
             valid UTF-8. *)
          match go 0 with
          | Some decoded when utf8_lossy decoded = decoded -> Some decoded
          | _ -> None

(* normalizePastedFilepath (non-win32): strip quotes, file:// decode,
   WSL drive mapping, backslash unescape (a backslash before a line
   terminator is not an escape, as /\\(.)/ stops there) *)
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
  match decode_file_url raw with
  | Some path -> path
  | None ->
      if
        String.length raw >= 3
        && raw.[1] = ':'
        && (raw.[2] = '\\' || raw.[2] = '/')
        && ((raw.[0] >= 'A' && raw.[0] <= 'Z')
           || (raw.[0] >= 'a' && raw.[0] <= 'z'))
      then
        "/mnt/"
        ^ String.make 1 (Char.lowercase_ascii raw.[0])
        ^ "/"
        ^ String.map
            (fun c -> if c = '\\' then '/' else c)
            (String.sub raw 3 (String.length raw - 3))
      else
        let buf = Buffer.create (String.length raw) in
        let line_terminator i =
          raw.[i] = '\n' || raw.[i] = '\r'
          || (i + 2 < String.length raw
              && raw.[i] = '\xe2' && raw.[i + 1] = '\x80'
              && (raw.[i + 2] = '\xa8' || raw.[i + 2] = '\xa9'))
        in
        let rec go i =
          if i < String.length raw then
            if
              raw.[i] = '\\' && i + 1 < String.length raw
              && not (line_terminator (i + 1))
            then begin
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

(* JS /\s/ at a byte offset, safe on a truncated UTF-8 tail *)
let js_whitespace_at value i =
  let byte = Char.code value.[i] in
  if byte < 0x80 then Tui_input.is_whitespace_cp byte
  else
    let width = if byte < 0xE0 then 2 else if byte < 0xF0 then 3 else 4 in
    i + width <= String.length value
    && Tui_input.is_whitespace_cp (Tui_input.cp_at value i)

(* parsePastedFilepaths: shell-ish split with quotes/escapes.
   Comment lines of a file:// list are skipped, and each path is
   only file://-decoded: the WSL drive mapping and quote stripping
   of normalizePastedFilepath apply to a single pasted path, not to
   entries of a list. Empty for an open quote or over 32 paths. *)
let parse_filepaths value =
  let contains_file_url =
    let rec go i =
      i + 7 <= String.length value
      && (String.sub value i 7 = "file://" || go (i + 1))
    in
    go 0
  in
  let value =
    if not contains_file_url then value
    else
      String.split_on_char '\n' value
      |> List.filter_map (fun line ->
             let line =
               if String.ends_with ~suffix:"\r" line then
                 String.sub line 0 (String.length line - 1)
               else line
             in
             (* trimStart is JS whitespace: NBSP/U+3000/U+FEFF too *)
             let rec skip i =
               if
                 i < String.length line
                 && js_whitespace_at line i
               then skip (Tui_input.next_cp line i)
               else i
             in
             let start = skip 0 in
             if start < String.length line && line.[start] = '#' then None
             else Some line)
      |> String.concat "\n"
  in
  let result = ref [] in
  let current = Buffer.create 64 in
  let quote = ref None in
  let ok = ref true in
  let push () =
    if Buffer.length current > 0 then begin
      let path = Buffer.contents current in
      result :=
        Option.value (decode_file_url path) ~default:path :: !result;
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
          else if
            (* /\s/ separator: JS whitespace, not ASCII only *)
            js_whitespace_at value i
          then begin
            push ();
            if List.length !result > max_pasted_filepaths then ok := false;
            go (Tui_input.next_cp value i)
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

let is_web_url path =
  (String.length path >= 7 && String.sub path 0 7 = "http://")
  || (String.length path >= 8 && String.sub path 0 8 = "https://")

let is_video_mime mime =
  String.length mime >= 6 && String.sub mime 0 6 = "video/"

(* mayAttach: whether the paste names files resolve could attach,
   by extension alone; reads nothing. The paste flow only warns
   about an oversized video when this holds. *)
let may_attach ?(video = false) text =
  let pasted = Tui_input.trim_unicode text in
  let filepath = normalize_filepath pasted in
  if is_web_url filepath then false
  else
    let attachable path =
      match mime_of_path path with
      | Some mime -> (not (is_video_mime mime)) || video
      | None -> false
    in
    if attachable filepath then true
    else
      let paths = parse_filepaths pasted in
      List.length paths > 1 && List.for_all attachable paths

(* resolvePastedAttachments: single path, else multi-path within the
   shared 20MB budget; any failure leaves the paste as text *)
let resolve_pasted ?(video = false) text =
  let pasted = Tui_input.trim_unicode text in
  let filepath = normalize_filepath pasted in
  if is_web_url filepath then None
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
                          (* the shared budget counts raw bytes: the
                             base64 payload decoded, padding off *)
                          let payload =
                            match String.index_opt uri ',' with
                            | Some comma ->
                                String.sub uri (comma + 1)
                                  (String.length uri - comma - 1)
                            | None -> ""
                          in
                          let padding =
                            if String.ends_with ~suffix:"==" payload then 2
                            else if String.ends_with ~suffix:"=" payload
                            then 1
                            else 0
                          in
                          String.length payload / 4 * 3 - padding
                    in
                    go (remaining - size) (attachment :: acc) rest)
          in
          go max_local_attachment_bytes [] filepaths)

(* oversizedPastedVideo: the video that takes an otherwise
   attachable paste over the limit, so the paste stays text and the
   caller can warn. The first file that crosses the limit decides:
   when it is not a video there is no warning, even if a later
   video also crosses, and a single-path reading whose sizes are
   known settles the question without the list reading. *)
let oversized_video text =
  let pasted = Tui_input.trim_unicode text in
  let check files =
    if files = [] then `Unknown
    else
      let sizes =
        List.map
          (fun file ->
            match mime_of_path file with
            | None -> None
            | Some _ -> (
                try
                  let st = Unix.stat file in
                  if st.Unix.st_kind = Unix.S_REG then Some st.Unix.st_size
                  else None
                with _ -> None))
          files
      in
      if List.exists Option.is_none sizes then `Unknown
      else
        let rec go total = function
          | [] -> `Settled None
          | (file, size) :: rest ->
              let total = total + Option.value size ~default:0 in
              if total > max_local_attachment_bytes then
                `Settled
                  (match mime_of_path file with
                   | Some mime when is_video_mime mime -> Some file
                   | _ -> None)
              else go total rest
        in
        go 0 (List.combine files sizes)
  in
  match check [ normalize_filepath pasted ] with
  | `Settled found -> found
  | `Unknown -> (
      match check (parse_filepaths pasted) with
      | `Settled found -> found
      | `Unknown -> None)

(* prompt/attachment.ts promptAttachmentLabel: [Image N]/[PDF N]/
   [Video N], N past highest existing; a pasted local video stays
   file: until sent. An identical image (same uri and
   [name, description] metadata) reuses its existing label
   instead of taking a new number. *)
let contains_bytes haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let label_for ?name ?description files uri =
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
      (* /^file:.*\.(mp4|mov|m4v)$/i: "." stops at every JS line
         terminator, U+2028/U+2029 included *)
      && not
           (String.contains uri '\n' || String.contains uri '\r'
           || contains_bytes uri "\xe2\x80\xa8"
           || contains_bytes uri "\xe2\x80\xa9")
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
  | Some kind -> (
      match
        if kind = "Image" then
          List.find_opt
            (fun (f : Tui_input.file_chip) ->
              f.uri = uri && f.name = name && f.description = description
              && f.label <> "")
            files
        else None
      with
      | Some existing -> Some existing.label
      | None ->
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
              let digits =
                String.sub label (String.length prefix)
                  (String.length label - String.length prefix - 1)
              in
              if
                digits <> ""
                && String.for_all (fun c -> c >= '0' && c <= '9') digits
              then
                (* Number(match[1]): a JS double, so a huge recalled
                   label counts on from its rounded value *)
                max acc (float_of_string digits)
              else acc
            else acc)
          0. files
      in
      Some
        (Printf.sprintf "[%s %s]" kind
           (Json.js_number_text (highest +. 1.))))

(* --- clipboard read (ctrl+v prompt.paste) --- *)

type clipboard_content = Image of string * string (* mime, base64 *)
  | Text of string

let which name =
  let path = try Sys.getenv "PATH" with Not_found -> "" in
  String.split_on_char ':' path
  |> List.exists (fun dir ->
         dir <> "" && Sys.file_exists (Filename.concat dir name))

(* Run argv capturing stdout with a hard deadline; kill on timeout.
   Never blocks past [timeout]. clipboard.ts read() distinguishes
   timed-out / limit-exceeded / failed, so the outcome is kept. *)
type capture_outcome =
  | Capture_ok of string
  | Capture_timeout
  | Capture_limit
  | Capture_failed

let run_capture_outcome ?(timeout = 2.0) argv =
  try
    let read_fd, write_fd = Unix.pipe ~cloexec:true () in
    let devnull = Unix.openfile Platform.Process.devnull_path [ Unix.O_WRONLY ] 0 in
    let pid =
      Platform.Process.create_process argv.(0) argv Unix.stdin write_fd devnull
    in
    Unix.close write_fd;
    Unix.close devnull;
    Platform.Process.set_nonblock read_fd;
    let buf = Buffer.create 65536 in
    let chunk = Bytes.create 65536 in
    let deadline = Unix.gettimeofday () +. timeout in
    let rec loop () =
      let remaining = deadline -. Unix.gettimeofday () in
      if remaining <= 0. then `Timeout
      else
        match Platform.Process.select [ read_fd ] [] [] remaining with
        | [], _, _ -> `Timeout
        | _ -> (
            match Unix.read read_fd chunk 0 (Bytes.length chunk) with
            | 0 -> `Done
            | n ->
                Buffer.add_subbytes buf chunk 0 n;
                if Buffer.length buf > max_local_attachment_bytes then
                  `Limit
                else loop ()
            | exception Unix.Unix_error (Unix.EAGAIN, _, _) -> loop ())
    in
    let outcome = loop () in
    Unix.close read_fd;
    (match outcome with
     | `Timeout | `Limit ->
         (try Platform.Process.kill pid Platform.Process.Kill with _ -> ())
     | `Done -> ());
    let _, status = Unix.waitpid [] pid in
    match (outcome, status) with
    | `Done, Unix.WEXITED 0 -> Capture_ok (Buffer.contents buf)
    | `Timeout, _ -> Capture_timeout
    | `Limit, _ -> Capture_limit
    | _ -> Capture_failed
  with _ -> Capture_failed

let run_capture ?timeout argv =
  match run_capture_outcome ?timeout argv with
  | Capture_ok data -> Some data
  | _ -> None

let image_mime_of_bytes data =
  let starts prefix =
    String.length data >= String.length prefix
    && String.sub data 0 (String.length prefix) = prefix
  in
  if starts "\137PNG\r\n\026\n" then Some "image/png"
  else if starts "\255\216\255" then Some "image/jpeg"
  else if starts "GIF8" then Some "image/gif"
  else if starts "RIFF" && String.length data >= 12 && String.sub data 8 4 = "WEBP"
  then Some "image/webp"
  else None

(* Linux first (wl-paste/xclip/xsel), then pngpaste/pbpaste, then
   WSL/Windows powershell. Image wins over text, as clipboard.read
   does (preferredTypes image/png, text/plain). The result keeps
   clipboard.ts's read statuses: empty is silent, timed-out /
   unsupported / limit-exceeded throw with these messages. *)
type clipboard_read =
  | Clipboard_content of clipboard_content
  | Clipboard_empty
  | Clipboard_unsupported
  | Clipboard_timed_out
  | Clipboard_limit_exceeded

let clipboard_read_error = function
  | Clipboard_timed_out -> Some "Clipboard read timed out"
  | Clipboard_unsupported ->
      Some "Clipboard read is not supported on this system"
  | Clipboard_limit_exceeded ->
      Some
        "Clipboard content exceeded configured read or image conversion limits"
  | Clipboard_content _ | Clipboard_empty -> None

let read_clipboard_result () =
  let powershell_text =
    ( "powershell.exe",
      [|
        "powershell.exe"; "-NoProfile"; "-Command";
        "Get-Clipboard -Raw";
      |] )
  in
  let image_cmds =
    [
      ("wl-paste", [| "wl-paste"; "--type"; "image/png" |]);
      ("xclip", [| "xclip"; "-selection"; "clipboard"; "-t"; "image/png"; "-o" |]);
      ("xsel", [| "xsel"; "--clipboard"; "--output" |]);
      ("pngpaste", [| "pngpaste"; "-" |]);
    ]
  in
  let text_cmds =
    [
      ("wl-paste", [| "wl-paste"; "--no-newline" |]);
      ("xclip", [| "xclip"; "-selection"; "clipboard"; "-o" |]);
      ("xsel", [| "xsel"; "--clipboard"; "--output" |]);
      ("pbpaste", [| "pbpaste" |]);
      powershell_text;
    ]
  in
  let any_tool = ref false in
  let timed_out = ref false in
  let limited = ref false in
  let rec try_image = function
    | [] -> None
    | (name, argv) :: rest ->
        if not (which name) then try_image rest
        else begin
          any_tool := true;
          match run_capture_outcome argv with
          | Capture_ok data -> (
              match image_mime_of_bytes data with
              | Some mime -> Some (Image (mime, base64 data))
              | None -> try_image rest)
          | Capture_timeout ->
              timed_out := true;
              try_image rest
          | Capture_limit ->
              limited := true;
              try_image rest
          | Capture_failed -> try_image rest
        end
  in
  match try_image image_cmds with
  | Some content -> Clipboard_content content
  | None ->
      let rec try_text = function
        | [] -> None
        | (name, argv) :: rest ->
            if not (which name) then try_text rest
            else begin
              any_tool := true;
              match run_capture_outcome argv with
              | Capture_ok data when data <> "" -> Some (Text data)
              | Capture_ok _ -> try_text rest
              | Capture_timeout ->
                  timed_out := true;
                  try_text rest
              | Capture_limit ->
                  limited := true;
                  try_text rest
              | Capture_failed -> try_text rest
            end
      in
      (match try_text text_cmds with
       | Some content -> Clipboard_content content
       | None ->
           if !limited then Clipboard_limit_exceeded
           else if !timed_out then Clipboard_timed_out
           else if not !any_tool then Clipboard_unsupported
           else Clipboard_empty)

let read_clipboard () =
  match read_clipboard_result () with
  | Clipboard_content content -> Some content
  | _ -> None

(* --- prompt-history.jsonl (prompt/history.tsx) --- *)

let history_path state_dir = Filename.concat state_dir "prompt-history.jsonl"

(* --- prompt-media (history.tsx persistablePrompt/prunePromptMedia):
   history never keeps image/video bytes. A data: file without a
   local path (or whose kept file was pruned) is written once under
   state/prompt-media named by content hash; sending reads it back. *)

let prompt_media_directory state_dir =
  Filename.concat state_dir "prompt-media"

(* keptVideoExtension: known mime -> its extension, else
   type.slice("video/".length) stripped to word chars, + and -.
   toLowerCase is full Unicode: a subtype spelled with U+212A
   (Kelvin) or U+0130 folds to ASCII k/i and survives the strip,
   where an ASCII-only fold dropped it. *)
let kept_extension mime =
  let mime = Tui_input.lowercase_unicode mime in
  let known =
    List.find_map
      (fun ext ->
        if mime_of_path ("x" ^ ext) = Some mime then Some ext else None)
      [ ".avif"; ".gif"; ".jpeg"; ".jpg"; ".m4v"; ".mov"; ".mp4"; ".pdf";
        ".png"; ".svg"; ".webp" ]
  in
  match known with
  | Some ext -> ext
  | None ->
      (* slice(6), not after the slash: "image/heic" sheds the
         slash in the strip, and a slashless type keeps only
         what follows its sixth character. The six are UTF-16
         units, so an astral character inside them counts two
         and one straddling the cut leaves a lone surrogate the
         strip removes -- a byte slice kept the letters after
         it that the original already cut. *)
      let subtype =
        let rec drop i units =
          if i >= String.length mime || units >= 6 then
            String.sub mime i (String.length mime - i)
          else
            let width =
              if
                i + 4 <= String.length mime
                && Tui_input.cp_at mime i >= 0x10000
              then 2
              else 1
            in
            drop (Tui_input.next_cp mime i) (units + width)
        in
        drop 0 0
      in
      let buf = Buffer.create (String.length subtype + 1) in
      Buffer.add_char buf '.';
      String.iter
        (fun c ->
          if
            (c >= 'a' && c <= 'z')
            || (c >= 'A' && c <= 'Z')
            || (c >= '0' && c <= '9')
            || c = '_' || c = '+' || c = '-'
          then Buffer.add_char buf c)
        subtype;
      Buffer.contents buf

let touch path =
  try Unix.utimes path (Unix.gettimeofday ()) (Unix.gettimeofday ())
  with _ -> ()

(* writeVideo: content-named, written once via temp + rename; a file
   that cannot be written keeps its bytes (None). *)
let write_kept_media directory mime data =
  let bytes = Mime.base64_decode data in
  let file =
    Filename.concat directory
      (Provider_bedrock.sha256_hex bytes ^ kept_extension mime)
  in
  if Sys.file_exists file then begin
    touch file;
    Some file
  end
  else
    let temporary =
      Printf.sprintf "%s.%d.%d.tmp" file (Unix.getpid ())
        (Random.int 1_000_000_000)
    in
    try
      (try Unix.mkdir directory 0o755 with Unix.Unix_error _ -> ());
      let oc = open_out_bin temporary in
      output_string oc bytes;
      close_out oc;
      Unix.rename temporary file;
      Some file
    with _ ->
      (try Sys.remove temporary with _ -> ());
      None

let data_media_uri uri =
  (* ^data:((?:video|image)/[^;,]+);base64, *)
  if String.length uri < 5 || String.sub uri 0 5 <> "data:" then None
  else
    let semi =
      match (String.index_opt uri ';', String.index_opt uri ',') with
      | Some a, Some b -> Some (min a b)
      | Some _ as found, None -> found
      | None, found -> found
    in
    match semi with
    | None -> None
    | Some semi ->
        let mime = String.sub uri 5 (semi - 5) in
        let rest = String.sub uri semi (String.length uri - semi) in
        if
          (* [^;,]+ after the slash: "data:image/;base64," is
             not a media uri the original keeps *)
          (String.length mime > 6
           && (String.sub mime 0 6 = "video/"
              || String.sub mime 0 6 = "image/"))
          && String.length rest >= 8
          && String.sub rest 0 8 = ";base64,"
        then Some (mime, String.sub rest 8 (String.length rest - 8))
        else None

(* history.tsx isServerFile: a file: uri without a local path or
   an @ mention names a file on the server's machine *)
let is_server_file (f : Tui_input.file_chip) =
  String.length f.uri >= 5
  && String.sub f.uri 0 5 = "file:"
  (* !file.path: an empty path is no local path *)
  && (f.path = None || f.path = Some "")
  && not (String.length f.label > 0 && f.label.[0] = '@')

(* history.tsx promptServer: (url && URL.parse(url)?.origin) || "".
   A tuple origin (http/https/ws/wss/ftp) is scheme://host[:port]
   with scheme and host lowercased, credentials and path dropped,
   and a default (or empty) port omitted; every other parseable
   scheme (file:, a custom scheme) has the opaque origin "null";
   an unparseable or absent url is "". URL.parse first strips
   leading/trailing C0 controls and spaces and removes every
   tab/LF/CR, and a special scheme treats backslashes as slashes
   and tolerates missing slashes after the colon. *)
let prompt_server url =
  match url with
  | None | Some "" -> ""
  | Some raw ->
      let cleaned =
        let buf = Buffer.create (String.length raw) in
        String.iter
          (fun c ->
            if c <> '\t' && c <> '\n' && c <> '\r' then
              Buffer.add_char buf c)
          raw;
        Buffer.contents buf
      in
      let trim_c0 text =
        let start = ref 0 in
        let stop = ref (String.length text) in
        while !start < !stop && Char.code text.[!start] <= 0x20 do
          incr start
        done;
        while !stop > !start && Char.code text.[!stop - 1] <= 0x20 do
          decr stop
        done;
        String.sub text !start (!stop - !start)
      in
      let text = trim_c0 cleaned in
      let scheme_end =
        let rec go i =
          if i >= String.length text then None
          else
            let c = text.[i] in
            if c = ':' && i > 0 then Some i
            else if
              (c >= 'a' && c <= 'z')
              || (c >= 'A' && c <= 'Z')
              || (i > 0
                  && ((c >= '0' && c <= '9') || c = '+' || c = '-'
                      || c = '.'))
            then go (i + 1)
            else None
        in
        go 0
      in
      (match scheme_end with
       | None -> ""
       | Some colon ->
           let scheme =
             String.lowercase_ascii (String.sub text 0 colon)
           in
           let rest =
             String.sub text (colon + 1)
               (String.length text - colon - 1)
           in
           let default_port =
             match scheme with
             | "http" | "ws" -> Some 80
             | "https" | "wss" -> Some 443
             | "ftp" -> Some 21
             | _ -> None
           in
           (match default_port with
            | None -> "null"
            | Some default_port ->
                let rest =
                  String.map (fun c -> if c = '\\' then '/' else c) rest
                in
                (* authority: after any leading slashes, up to the
                   first /, ? or # *)
                let start =
                  let rec go i =
                    if i < String.length rest && rest.[i] = '/' then
                      go (i + 1)
                    else i
                  in
                  go 0
                in
                let stop =
                  let rec go i =
                    if i >= String.length rest then i
                    else if
                      rest.[i] = '/' || rest.[i] = '?' || rest.[i] = '#'
                    then i
                    else go (i + 1)
                  in
                  go start
                in
                let authority = String.sub rest start (stop - start) in
                let authority =
                  match String.rindex_opt authority '@' with
                  | Some at ->
                      String.sub authority (at + 1)
                        (String.length authority - at - 1)
                  | None -> authority
                in
                let host, port_text =
                  if
                    String.length authority > 0 && authority.[0] = '['
                  then
                    match String.index_opt authority ']' with
                    | None -> ("", None)
                    | Some close ->
                        let host =
                          String.sub authority 0 (close + 1)
                        in
                        let tail =
                          String.sub authority (close + 1)
                            (String.length authority - close - 1)
                        in
                        if tail = "" then (host, Some "")
                        else if
                          String.length tail > 0 && tail.[0] = ':'
                        then
                          ( host,
                            Some
                              (String.sub tail 1
                                 (String.length tail - 1)) )
                        else ("", None)
                  else
                    match String.rindex_opt authority ':' with
                    | None -> (authority, Some "")
                    | Some split ->
                        ( String.sub authority 0 split,
                          Some
                            (String.sub authority (split + 1)
                               (String.length authority - split - 1))
                        )
                in
                (* WHATWG host parser: a bracketed IPv6 literal is
                   parsed and reserialized canonically ([0:0::1]
                   is [::1], an IPv4 tail becomes hex pieces, a
                   bad literal like [12345::] or [:::] is no URL
                   at all); a host ending in a number is an IPv4
                   address in decimal/octal/hex pieces (127.1,
                   0x7f.1 and 2130706433 are all 127.0.0.1) and
                   one that does not parse (256.0.0.1,
                   example.123, 1.2.3.08) is no URL either, where
                   keeping the spelling recorded a server
                   identity the original never writes *)
                let ipv4_number text =
                  if text = "" then None
                  else
                    let radix, digits =
                      if
                        String.length text >= 2 && text.[0] = '0'
                        && (text.[1] = 'x' || text.[1] = 'X')
                      then
                        (16, String.sub text 2 (String.length text - 2))
                      else if String.length text > 1 && text.[0] = '0'
                      then (8, String.sub text 1 (String.length text - 1))
                      else (10, text)
                    in
                    if digits = "" then Some 0.
                    else
                      let digit c =
                        if c >= '0' && c <= '9' then
                          Char.code c - Char.code '0'
                        else if c >= 'a' && c <= 'f' then
                          Char.code c - Char.code 'a' + 10
                        else if c >= 'A' && c <= 'F' then
                          Char.code c - Char.code 'A' + 10
                        else radix
                      in
                      let rec go i acc =
                        if i >= String.length digits then Some acc
                        else
                          let d = digit digits.[i] in
                          if d >= radix then None
                          else
                            go (i + 1)
                              ((acc *. float_of_int radix)
                               +. float_of_int d)
                      in
                      go 0 0.
                in
                let ipv4_host host =
                  let parts = String.split_on_char '.' host in
                  let parts =
                    match List.rev parts with
                    | "" :: rest when rest <> [] -> List.rev rest
                    | _ -> parts
                  in
                  if List.length parts > 4 then None
                  else
                    let numbers = List.map ipv4_number parts in
                    if List.exists Option.is_none numbers then None
                    else
                      let numbers = List.map Option.get numbers in
                      let rec nonlast_ok = function
                        | [] | [ _ ] -> true
                        | n :: rest -> n <= 255. && nonlast_ok rest
                      in
                      let last =
                        List.nth numbers (List.length numbers - 1)
                      in
                      let limit =
                        256. ** float_of_int (5 - List.length numbers)
                      in
                      if not (nonlast_ok numbers) || last >= limit
                      then None
                      else
                        let value =
                          List.fold_left
                            (fun (acc, counter) n ->
                              ( acc
                                +. (n
                                    *. (256.
                                        ** float_of_int (3 - counter))),
                                counter + 1 ))
                            (last, 0)
                            (List.filteri
                               (fun i _ ->
                                 i < List.length numbers - 1)
                               numbers)
                          |> fst
                        in
                        let byte shift =
                          int_of_float
                            (Float.floor (value /. shift))
                          mod 256
                        in
                        Some
                          (Printf.sprintf "%d.%d.%d.%d"
                             (byte 16777216.) (byte 65536.)
                             (byte 256.) (byte 1.))
                in
                let ends_in_number host =
                  let parts = String.split_on_char '.' host in
                  let parts =
                    match List.rev parts with
                    | "" :: rest when rest <> [] -> List.rev rest
                    | _ -> parts
                  in
                  match List.rev parts with
                  | [] -> false
                  | last :: _ ->
                      last <> ""
                      && ((String.for_all
                             (fun c -> c >= '0' && c <= '9')
                             last)
                          || ipv4_number last <> None)
                in
                let ipv6_host inner =
                  let piece text =
                    if
                      text = "" || String.length text > 4
                      || not
                           (String.for_all
                              (fun c ->
                                (c >= '0' && c <= '9')
                                || (c >= 'a' && c <= 'f')
                                || (c >= 'A' && c <= 'F'))
                              text)
                    then None
                    else int_of_string_opt ("0x" ^ text)
                  in
                  let ipv4_tail text =
                    match String.split_on_char '.' text with
                    | [ a; b; c; d ] ->
                        let octet s =
                          if
                            s = ""
                            || (String.length s > 1 && s.[0] = '0')
                            || not
                                 (String.for_all
                                    (fun ch -> ch >= '0' && ch <= '9')
                                    s)
                          then None
                          else
                            match int_of_string_opt s with
                            | Some n when n <= 255 -> Some n
                            | _ -> None
                        in
                        (match (octet a, octet b, octet c, octet d) with
                         | Some a, Some b, Some c, Some d ->
                             Some [ (a * 256) + b; (c * 256) + d ]
                         | _ -> None)
                    | _ -> None
                  in
                  let side text allow_tail =
                    if text = "" then Some []
                    else
                      let rec go = function
                        | [] -> Some []
                        | [ last ]
                          when allow_tail && String.contains last '.' ->
                            ipv4_tail last
                        | head :: rest -> (
                            match (piece head, go rest) with
                            | Some value, Some tail ->
                                Some (value :: tail)
                            | _ -> None)
                      in
                      go (String.split_on_char ':' text)
                  in
                  let rec find_double i =
                    if i + 1 >= String.length inner then None
                    else if inner.[i] = ':' && inner.[i + 1] = ':'
                    then Some i
                    else find_double (i + 1)
                  in
                  let pieces =
                    match find_double 0 with
                    | Some at -> (
                        let left = String.sub inner 0 at in
                        let right =
                          String.sub inner (at + 2)
                            (String.length inner - at - 2)
                        in
                        match (side left false, side right true) with
                        | Some left, Some right
                          when List.length left + List.length right
                               <= 7 ->
                            Some
                              (left
                               @ List.init
                                   (8 - List.length left
                                    - List.length right)
                                   (fun _ -> 0)
                               @ right)
                        | _ -> None)
                    | None -> (
                        match side inner true with
                        | Some pieces when List.length pieces = 8 ->
                            Some pieces
                        | _ -> None)
                  in
                  Option.map
                    (fun pieces ->
                      let arr = Array.of_list pieces in
                      let best_start = ref (-1) in
                      let best_len = ref 0 in
                      let i = ref 0 in
                      while !i < 8 do
                        if arr.(!i) = 0 then begin
                          let j = ref !i in
                          while !j < 8 && arr.(!j) = 0 do
                            incr j
                          done;
                          if !j - !i > !best_len then begin
                            best_start := !i;
                            best_len := !j - !i
                          end;
                          i := !j
                        end
                        else incr i
                      done;
                      if !best_len < 2 then best_start := -1;
                      let buf = Buffer.create 40 in
                      Buffer.add_char buf '[';
                      let i = ref 0 in
                      while !i < 8 do
                        if !i = !best_start then begin
                          Buffer.add_string buf "::";
                          i := !i + !best_len
                        end
                        else begin
                          if
                            !i > 0
                            && not
                                 (!best_start >= 0
                                  && !i = !best_start + !best_len)
                          then Buffer.add_char buf ':';
                          Buffer.add_string buf
                            (Printf.sprintf "%x" arr.(!i));
                          incr i
                        end
                      done;
                      Buffer.add_char buf ']';
                      Buffer.contents buf)
                    pieces
                in
                (* percent-decode the host before validating it:
                   %65xample.com is example.com; a bracketed
                   literal is not percent-decoded *)
                let host =
                  if String.length host > 0 && host.[0] = '[' then
                    Some host
                  else
                    let buf = Buffer.create (String.length host) in
                    let rec go i =
                      if i >= String.length host then
                        Some (Buffer.contents buf)
                      else if host.[i] = '%' then
                        if i + 2 < String.length host then
                          match
                            ( int_of_string_opt
                                ("0x" ^ String.make 1 host.[i + 1]),
                              int_of_string_opt
                                ("0x" ^ String.make 1 host.[i + 2]) )
                          with
                          | Some hi, Some lo ->
                              Buffer.add_char buf
                                (Char.chr ((hi * 16) + lo));
                              go (i + 3)
                          | _ -> None
                        else None
                      else begin
                        Buffer.add_char buf host.[i];
                        go (i + 1)
                      end
                    in
                    go 0
                in
                (match (host, port_text) with
                 | None, _ | _, None -> ""
                 | Some host, Some port_text ->
                     let canonical_host =
                       if
                         String.length host > 2 && host.[0] = '['
                         && host.[String.length host - 1] = ']'
                       then
                         ipv6_host
                           (String.sub host 1
                              (String.length host - 2))
                       else if ends_in_number host then ipv4_host host
                       else if
                         host <> ""
                         && not (String.for_all (fun c -> c = '.') host)
                         && String.for_all
                              (fun c ->
                                Char.code c > 0x20
                                && not
                                     (String.contains "#%/:<>?@[\\]^|"
                                        c))
                              host
                       then Some (String.lowercase_ascii host)
                       else None
                     in
                     let port =
                       if port_text = "" then Some None
                       else if
                         String.for_all
                           (fun c -> c >= '0' && c <= '9')
                           port_text
                       then
                         (* leading zeros do not overflow the
                            port: :000...080 is port 80 *)
                         let rec strip i =
                           if
                             i < String.length port_text
                             && port_text.[i] = '0'
                           then strip (i + 1)
                           else
                             String.sub port_text i
                               (String.length port_text - i)
                         in
                         let digits = strip 0 in
                         if digits = "" then Some (Some 0)
                         else if String.length digits > 5 then None
                         else
                           match int_of_string_opt digits with
                           | Some port when port <= 65535 ->
                               Some
                                 (if port = default_port then None
                                  else Some port)
                           | _ -> None
                       else None
                     in
                     (match (canonical_host, port) with
                      | None, _ | _, None -> ""
                      | Some host, Some port ->
                          scheme ^ "://" ^ host
                          ^
                          match port with
                          | None -> ""
                          | Some port -> ":" ^ string_of_int port))))

(* history.tsx persistablePrompt: a server's own file keeps the
   server it came from, [server] (the current origin) unless it
   was recalled from another *)
let persistable_entry ?(server = "") state_dir
    (entry : Tui_input.history_entry) =
  let directory = prompt_media_directory state_dir in
  let files =
    List.map
      (fun (f : Tui_input.file_chip) ->
        if is_server_file f then
          {
            f with
            server =
              (match f.server with
               | Some _ as kept -> kept
               | None -> Some server);
          }
        else
          match data_media_uri f.uri with
        | None -> f
        | Some (mime, data) ->
            let gone =
              match f.path with
              | Some path ->
                  Filename.dirname path = directory
                  && not (Sys.file_exists path)
              | None -> false
            in
            let local =
              if gone then write_kept_media directory mime data
              else
                (* (gone ? undefined : file.path) ?? writeVideo:
                   an empty path is falsy and gets a kept copy *)
                match f.path with
                | Some path when path <> "" -> Some path
                | _ -> write_kept_media directory mime data
            in
            (match local with
             | Some path ->
                 { f with uri = file_url_of_path path; path = Some path }
             | None -> f))
      entry.files
  in
  { entry with files }

(* prunePromptMedia: delete kept media no history/stash entry names,
   past the 24h grace window; nothing deleted when a file cannot be
   read (missing counts as empty). *)
let prune_prompt_media state_dir =
  let directory = prompt_media_directory state_dir in
  let names =
    try Array.to_list (Sys.readdir directory) with _ -> []
  in
  if names <> [] then
    let read name =
      let path = Filename.concat state_dir name in
      try
        let ic = open_in_bin path in
        let data = really_input_string ic (in_channel_length ic) in
        close_in ic;
        Some data
      with Sys_error _ ->
        if Sys.file_exists path then None else Some ""
    in
    match (read "prompt-history.jsonl", read "prompt-stash.jsonl") with
    | Some history, Some stash ->
        let contains haystack needle =
          let h = String.length haystack and n = String.length needle in
          let rec go i =
            i + n <= h
            && (String.sub haystack i n = needle || go (i + 1))
          in
          n = 0 || go 0
        in
        List.iter
          (fun name ->
            if not (contains history name || contains stash name) then
              let file = Filename.concat directory name in
              try
                let st = Unix.stat file in
                if
                  st.Unix.st_kind = Unix.S_REG
                  && Unix.gettimeofday () -. st.Unix.st_mtime
                     >= 24. *. 60. *. 60.
                then Sys.remove file
              with _ -> ())
          names
    | _ -> ()


(* Submitted file uri for a file/reference mention
   (autocomplete insertPart): the reference server path when the
   mention came from a reference, else the mentioned path; a
   #start(-end)? line range becomes ?start=&end= (open-ended
   #9- is ?start=9), never part of the path. *)
let mention_uri (m : Tui_input.mention) =
  let parsed = Tui_util.parse_file_line_range m.name in
  (* The mention name is createFilePart's filename, whose range
     suffix already printed the JS double: "#1e+21" / "#Infinity"
     no longer parses as typed digits, so read that printed form
     back (the original carries the uri built beside the name). *)
  let parsed =
    match parsed.line_range with
    | Some _ -> parsed
    | None -> (
        match String.rindex_opt m.name '#' with
        | Some hash when hash > 0 ->
            let tail =
              String.sub m.name (hash + 1)
                (String.length m.name - hash - 1)
            in
            let js_number text =
              let digits s =
                s <> ""
                && String.for_all (fun c -> c >= '0' && c <= '9') s
              in
              if text = "Infinity" then Some Float.infinity
              else
                match String.split_on_char 'e' text with
                | [ mantissa; exponent ]
                  when String.length exponent > 1
                       && exponent.[0] = '+'
                       && digits
                            (String.sub exponent 1
                               (String.length exponent - 1))
                       && (match String.split_on_char '.' mantissa with
                           | [ whole ] -> digits whole
                           | [ whole; frac ] -> digits whole && digits frac
                           | _ -> false) ->
                    float_of_string_opt text
                | _ -> None
            in
            let range =
              match String.split_on_char '-' tail with
              | [ start ] -> (
                  match js_number start with
                  | Some start -> Some (start, Some start)
                  | None -> None)
              | [ start; "" ] -> (
                  match js_number start with
                  | Some start -> Some (start, None)
                  | None -> None)
              | [ start; end_ ] -> (
                  match (js_number start, js_number end_) with
                  | Some start, Some end_ -> Some (start, Some end_)
                  | Some start, None
                    when String.for_all
                           (fun c -> c >= '0' && c <= '9')
                           end_
                         && end_ <> "" ->
                      Some (start, Some (float_of_string end_))
                  | None, Some end_
                    when String.for_all
                           (fun c -> c >= '0' && c <= '9')
                           start
                         && start <> "" ->
                      Some (float_of_string start, Some end_)
                  | _ -> None)
              | _ -> None
            in
            (match range with
             | Some range ->
                 {
                   Tui_util.base = String.sub m.name 0 hash;
                   line_range = Some range;
                 }
             | None -> parsed)
        | _ -> parsed)
  in
  let base = Option.value m.path ~default:parsed.base in
  let uri = file_url_of_path base in
  match parsed.line_range with
  | None -> uri
  | Some (start_line, end_line) ->
      (* createFilePart: searchParams.set("start", String(line))
         on a JS double; URLSearchParams encodes the "+" of an
         exponent form as %2B. &end= rides whenever the range
         has an end, a single line "#7" included; only "#7-"
         omits it. *)
      let param value =
        String.concat "%2B"
          (String.split_on_char '+' (Json.js_number_text value))
      in
      uri ^ "?start=" ^ param start_line
      ^ (match end_line with
         | Some end_line -> "&end=" ^ param end_line
         | None -> "")

let entry_to_json_known (entry : Tui_input.history_entry) =
  let pasted =
    Json.Array
      (List.map
         (fun (p : Tui_input.pasted) ->
           Json.Object
             [
               ("text", Json.String p.text);
               ( "source",
                 Json.Object
                   [
                     ("start", Json.Number (string_of_int p.start));
                     ("end", Json.Number (string_of_int p.stop));
                     ("text", Json.String p.label);
                   ] );
             ])
         entry.pasted)
  in
  let mention_json start stop text =
    Json.Object
      [
        ("start", Json.Number (string_of_int start));
        ("end", Json.Number (string_of_int stop));
        ("text", Json.String text);
      ]
  in
  (* codec.ts projected prompt: an agent/skill/file mention may
     be absent; a mention with empty text is that mentionless
     shape and serializes without the mention field *)
  let mention_field (m : Tui_input.mention) =
    if m.text = "" then []
    else [ ("mention", mention_json m.start m.stop m.text) ]
  in
  let agents =
    List.filter_map
      (fun (m : Tui_input.mention) ->
        if m.kind = Tui_input.Agent then
          Some
            (Json.Object
               ([ ("name", Json.String m.name) ] @ mention_field m))
        else None)
      entry.mentions
  in
  let skills =
    List.filter_map
      (fun (m : Tui_input.mention) ->
        if m.kind = Tui_input.Skill then
          Some
            (Json.Object ([ ("id", Json.String m.name) ] @ mention_field m))
        else None)
      entry.mentions
  in
  (* File/reference mentions are file parts in the original
     (autocomplete insertPart): uri is the server file URL, name the
     mentioned path, mention text "@path". *)
  let mention_files =
    List.filter_map
      (fun (m : Tui_input.mention) ->
        if m.kind = Tui_input.File || m.kind = Tui_input.Reference then
          Some
            ( m.start,
              Json.Object
                [
                  ("uri", Json.String (mention_uri m));
                  ("name", Json.String m.name);
                  ("mention", mention_json m.start m.stop m.text);
                ] )
        else None)
      entry.mentions
  in
  let chip_files =
    List.map
      (fun (f : Tui_input.file_chip) ->
        (* pasteAttachment/codec.ts file part order: uri, name,
           description, path, mention; persistablePrompt appends
           server last for a server's own file *)
        ( f.start,
          Json.Object
          ([ ("uri", Json.String f.uri) ]
          @ (match f.name with
             | Some name -> [ ("name", Json.String name) ]
             | None -> [])
          @ (match f.description with
             | Some description -> [ ("description", Json.String description) ]
             | None -> [])
          @ (match f.path with
             | Some path -> [ ("path", Json.String path) ]
             | None -> [])
          @ (if f.label = "" then []
             else
               [
                 ( "mention",
                   Json.Object
                     [
                       ("start", Json.Number (string_of_int f.start));
                       ("end", Json.Number (string_of_int f.stop));
                       ("text", Json.String f.label);
                     ] );
               ])
          @ match f.server with
            | Some server -> [ ("server", Json.String server) ]
            | None -> []) ))
        entry.files
  in
  (* The original keeps one files list (insertPart/pasteAttachment
     push in composer order, and syncExtmarksWithPromptParts
     refills the mentioned slots in document order on every edit,
     preserveMentionlessPromptAttachments keeping a mentionless
     part's slot). This replica splits file mentions from chips,
     so writing every mention before every chip reordered a prompt
     like "[Image 1] @a.ts" on its way into history/the stash --
     and a history entry the original wrote came back reordered.
     Merge the two lists by mention start instead, each list's
     own order kept; a mentionless chip's recorded start (0 for
     an absent mention) is its merge key, and a tie goes to the
     mention, as an @ part at the same offset was the one the
     sync placed there. *)
  let files =
    let rec merge mentions chips =
      match (mentions, chips) with
      | [], rest | rest, [] -> List.map snd rest
      | (m_start, m_json) :: mentions', (c_start, c_json) :: chips' ->
          if m_start <= c_start then m_json :: merge mentions' chips
          else c_json :: merge mentions chips'
    in
    merge mention_files chip_files
  in
  (* history.tsx/stash.tsx entry shape: the composer prompt
     (emptyPrompt field order text/files/agents/skills/pasted,
     empty arrays kept) with mode appended explicitly, normal
     included. The original's isDuplicateEntry compares
     JSON.stringify of the whole entry, so field order and the
     empty arrays decide whether a resubmitted prompt dedups
     across terminals; omitting them appended a duplicate. *)
  Json.Object
    [
      ("text", Json.String entry.text);
      ("files", Json.Array files);
      ("agents", Json.Array agents);
      ("skills", Json.Array skills);
      ("pasted", pasted);
      ( "mode",
        Json.String
          (match entry.mode with
           | Tui_input.Shell -> "shell"
           | Tui_input.Normal -> "normal") );
    ]

(* parsePromptInfo (prompt/history.tsx) only checks text/pasted,
   then maps files through isServerFile: a files value that is
   neither absent/null nor an array, a file that is not an object
   with a string uri, or a mention present without a string text
   (mention?.text.startsWith) throws, and the history/stash line
   is dropped whole -- not kept with the bad file filtered out. *)
let prompt_files_well_formed json =
  match Json.find "files" json with
  | None | Some Json.Null -> true
  | Some (Json.Array items) ->
      List.for_all
        (fun item ->
          match item with
          | Json.Object _ -> (
              match Json.find "uri" item with
              | Some (Json.String _) -> (
                  match Json.find "mention" item with
                  | None | Some Json.Null -> true
                  | Some mention -> (
                      match Json.find "text" mention with
                      | Some (Json.String _) -> true
                      | _ -> false))
              | _ -> false)
          | _ -> false)
        items
  | Some _ -> false

(* parsePromptInfo's output shape: {...prompt, files: mapped}.
   A null files reads back undefined and is omitted on rewrite;
   a server file gains server:"" when its origin was not
   recorded (a recorded null also becomes ""). Every other
   field, known or unknown, rides through untouched. *)
let normalize_raw_prompt json =
  match json with
  | Json.Object fields ->
      let fields =
        match List.assoc_opt "files" fields with
        | Some Json.Null ->
            List.filter (fun (key, _) -> key <> "files") fields
        | Some (Json.Array files) ->
            let files =
              List.map
                (fun file ->
                  let is_server_file =
                    match Json.find "uri" file with
                    | Some (Json.String uri) ->
                        String.length uri >= 5
                        && String.sub uri 0 5 = "file:"
                        && (match Json.find "path" file with
                           | None | Some Json.Null
                           | Some (Json.String "")
                           | Some (Json.Bool false) -> true
                           | Some (Json.Number raw) ->
                               float_of_string_opt raw = Some 0.
                           | Some _ -> false)
                        &&
                        (match Json.find "mention" file with
                         | Some mention -> (
                             match Json.find "text" mention with
                             | Some (Json.String text) ->
                                 not
                                   (String.length text > 0
                                   && text.[0] = '@')
                             | _ -> true)
                         | None -> true)
                    | _ -> false
                  in
                  match file with
                  | Json.Object file_fields when is_server_file -> (
                      match List.assoc_opt "server" file_fields with
                      | None ->
                          Json.Object
                            (file_fields @ [ ("server", Json.String "") ])
                      | Some Json.Null ->
                          Json.Object
                            (List.map
                               (fun (key, value) ->
                                 if key = "server" then
                                   (key, Json.String "")
                                 else (key, value))
                               file_fields)
                      | Some _ -> file)
                  | _ -> file)
                files
            in
            List.map
              (fun (key, value) ->
                if key = "files" then (key, Json.Array files)
                else (key, value))
              fields
        | _ -> fields
      in
      Json.Object fields
  | _ -> json

let entry_of_json json =
  (* parsePromptInfo keeps whatever JSON numbers the file holds;
     a float/exponent offset (1.5, 1e3) must not crash the load *)
  let offset = function
    | Json.Number raw ->
        Option.map int_of_float (float_of_string_opt raw)
    | _ -> None
  in
  match (Json.find "text" json, Json.find "pasted" json) with
  | Some (Json.String text), Some (Json.Array pasted_items)
    when prompt_files_well_formed json ->
      let pasted =
        List.filter_map
          (fun item ->
            match (Json.find "text" item, Json.find "source" item) with
            | Some (Json.String text), Some source -> (
                match
                  ( Json.find "start" source,
                    Json.find "end" source,
                    Json.find "text" source )
                with
                | Some start, Some stop, Some (Json.String label) -> (
                    match (offset start, offset stop) with
                    | Some start, Some stop ->
                        Some { Tui_input.text; label; start; stop }
                    | _ -> None)
                | _ -> None)
            | _ -> None)
          pasted_items
      in
      let files =
        match Json.find "files" json with
        | Some (Json.Array items) ->
            List.filter_map
              (fun item ->
                match Json.find "uri" item with
                | Some (Json.String uri) ->
                    let mention = Json.find "mention" item in
                    let get key =
                      match mention with
                      | Some m -> Json.find key m
                      | None -> None
                    in
                    let start =
                      match get "start" with
                      | Some value -> Option.value (offset value) ~default:0
                      | None -> 0
                    in
                    let stop =
                      match get "end" with
                      | Some value ->
                          Option.value (offset value) ~default:start
                      | None -> start
                    in
                    let label =
                      match get "text" with
                      | Some (Json.String s) -> s
                      | _ -> ""
                    in
                    let name =
                      match Json.find "name" item with
                      | Some (Json.String s) -> Some s
                      | _ -> None
                    in
                    let description =
                      match Json.find "description" item with
                      | Some (Json.String s) -> Some s
                      | _ -> None
                    in
                    let path =
                      (* !file.path in isServerFile: "" is no path *)
                      match Json.find "path" item with
                      | Some (Json.String s) when s <> "" -> Some s
                      | _ -> None
                    in
                    (* parsePromptInfo: a server file keeps where
                       it came from, "" for an entry written before
                       that was recorded *)
                    let server =
                      match Json.find "server" item with
                      | Some (Json.String s) -> Some s
                      | _ ->
                          if
                            String.length uri >= 5
                            && String.sub uri 0 5 = "file:"
                            && path = None
                            && not
                                 (String.length label > 0
                                 && label.[0] = '@')
                          then Some ""
                          else None
                    in
                    Some
                      {
                        Tui_input.uri;
                        name;
                        description;
                        path;
                        server;
                        label;
                        start;
                        stop;
                      }
                | _ -> None)
              items
        | _ -> []
      in
      (* Mentions ride back: agents/skills arrays, and file parts
         whose mention text is "@path" (attachment chips are
         "[Image N]" etc. and stay files). A file part becomes a
         mention only when the mention rebuilds it exactly
         (codec.ts projectedPromptInput and history.tsx
         parsePromptInfo keep uri/name/description/mention as
         written): an inline data:/https:/media: uri, a
         description, a kept path/server, an absent name, or a
         file uri the name/path cannot reproduce stays a file
         chip, or resubmitting and rewriting history would lose
         the attachment itself. *)
      let mention_of item =
        match Json.find "mention" item with
        | Some mention -> (
            match
              ( Json.find "start" mention,
                Json.find "end" mention,
                Json.find "text" mention )
            with
            | Some start, Some stop, Some (Json.String text) -> (
                match (offset start, offset stop) with
                | Some start, Some stop -> Some (start, stop, text)
                | _ -> None)
            | _ -> None)
        | None -> None
      in
      (* parsePromptInfo keeps agents/skills as written: a
         mentionless agent/skill (codec.ts: mention may be
         absent) survives the load and is sent as-is; empty
         mention text is that shape here *)
      let named_mentions key id_key kind =
        match Json.find key json with
        | Some (Json.Array items) ->
            List.filter_map
              (fun item ->
                match Json.find id_key item with
                | Some (Json.String name) ->
                    let start, stop, text =
                      match mention_of item with
                      | Some range -> range
                      | None -> (0, 0, "")
                    in
                    Some
                      { Tui_input.kind; name; start; stop; text; path = None }
                | _ -> None)
              items
        | _ -> []
      in
      let file_mentions, files =
        List.partition_map
          (fun (f : Tui_input.file_chip) ->
            if String.length f.label > 1 && f.label.[0] = '@' then
              let mention =
                {
                  Tui_input.kind = Tui_input.File;
                  name =
                    Option.value f.name
                      ~default:
                        (String.sub f.label 1 (String.length f.label - 1));
                  start = f.start;
                  stop = f.stop;
                  text = f.label;
                  (* restore the server path from the file uri so
                     a recalled reference mention resubmits to the
                     reference root, not the project *)
                  path =
                    (let uri = f.uri in
                     let uri =
                       match String.index_opt uri '?' with
                       | Some at -> String.sub uri 0 at
                       | None -> uri
                     in
                     if
                       String.length uri > 7
                       && String.sub uri 0 7 = "file://"
                     then
                       let raw =
                         String.sub uri 7 (String.length uri - 7)
                       in
                       let buf = Buffer.create (String.length raw) in
                       let rec go i =
                         if i < String.length raw then
                           if
                             raw.[i] = '%' && i + 2 < String.length raw
                           then
                             match
                               int_of_string_opt
                                 ("0x" ^ String.sub raw (i + 1) 2)
                             with
                             | Some code ->
                                 Buffer.add_char buf (Char.chr code);
                                 go (i + 3)
                             | None ->
                                 Buffer.add_char buf raw.[i];
                                 go (i + 1)
                           else begin
                             Buffer.add_char buf raw.[i];
                             go (i + 1)
                           end
                       in
                       go 0;
                       Some (Buffer.contents buf)
                     else None);
                }
              in
              if
                f.name <> None && f.description = None && f.path = None
                && f.server = None && mention_uri mention = f.uri
              then Left mention
              else Right f
            else Right f)
          files
      in
      let mentions =
        file_mentions
        @ named_mentions "agents" "name" Tui_input.Agent
        @ named_mentions "skills" "id" Tui_input.Skill
      in
      let mode =
        match Json.find "mode" json with
        | Some (Json.String "shell") -> Tui_input.Shell
        | _ -> Tui_input.Normal
      in
      Some
        {
          Tui_input.text;
          mode;
          pasted;
          mentions;
          files;
          raw = Some (normalize_raw_prompt json);
        }
  | _ -> None

(* Writing an entry back: an unchanged entry read from disk
   rewrites as parsePromptInfo left it, unknown fields and all
   (the load self-heal and the trim rewrite in history.tsx).
   An edited entry (persistablePrompt kept its media, offsets
   converted) regenerates the known shape and merges the raw
   unknown fields under it, top-level and nested by index. *)
let entry_to_json (entry : Tui_input.history_entry) =
  match entry.raw with
  | None -> entry_to_json_known entry
  | Some raw -> (
      match entry_of_json raw with
      | Some parsed
        when parsed.text = entry.text && parsed.mode = entry.mode
             && parsed.pasted = entry.pasted
             && parsed.mentions = entry.mentions
             && parsed.files = entry.files ->
          raw
      | _ ->
          let known = entry_to_json_known entry in
          let merge_object known_keys raw_json new_json =
            match (raw_json, new_json) with
            | Json.Object raw_fields, Json.Object new_fields ->
                let merged =
                  List.map
                    (fun (name, value) ->
                      match
                        ( List.assoc_opt name raw_fields,
                          name,
                          value )
                      with
                      | Some (Json.Object _ as raw_nested),
                        ("mention" | "source"),
                        Json.Object _ ->
                          ( name,
                            let nested_known =
                              [ "start"; "end"; "text" ]
                            in
                            match (raw_nested, value) with
                            | Json.Object raw_nested, Json.Object fields
                              ->
                                Json.Object
                                  (fields
                                  @ List.filter
                                      (fun (key, _) ->
                                        (not
                                           (List.mem_assoc key fields))
                                        && not
                                             (List.mem key nested_known))
                                      raw_nested)
                            | _ -> value )
                      | _ -> (name, value))
                    new_fields
                in
                Json.Object
                  (merged
                  @ List.filter
                      (fun (name, _) ->
                        (not (List.mem_assoc name new_fields))
                        && not (List.mem name known_keys))
                      raw_fields)
            | _, new_json -> new_json
          in
          let merge_array known_keys raw_json new_json =
            match (raw_json, new_json) with
            | Json.Array raw_items, Json.Array new_items
              when List.length raw_items = List.length new_items ->
                Json.Array
                  (List.map2
                     (merge_object known_keys)
                     raw_items new_items)
            | _, new_json -> new_json
          in
          (match (raw, known) with
           | Json.Object raw_fields, Json.Object new_fields ->
               let new_fields =
                 List.map
                   (fun (name, value) ->
                     let raw_value = List.assoc_opt name raw_fields in
                     match (name, raw_value) with
                     | "files", Some raw_files ->
                         ( name,
                           merge_array
                             [
                               "uri";
                               "name";
                               "description";
                               "path";
                               "mention";
                               "server";
                             ]
                             raw_files value )
                     | "agents", Some raw_agents ->
                         (name, merge_array [ "name"; "mention" ] raw_agents value)
                     | "skills", Some raw_skills ->
                         (name, merge_array [ "id"; "mention" ] raw_skills value)
                     | "pasted", Some raw_pasted ->
                         (name, merge_array [ "text"; "source" ] raw_pasted value)
                     | _ -> (name, value))
                   new_fields
               in
               Json.Object
                 (new_fields
                 @ List.filter
                     (fun (name, _) ->
                       not (List.mem_assoc name new_fields))
                     raw_fields)
           | _ -> known))

(* jsonl.rs parse_history: parse from the end, keeping at most
   MAX_HISTORY_ENTRIES (50) valid entries within MAX_HISTORY_BYTES
   (16 MiB) of line bytes; the newest valid entry always stays,
   and the first older entry that would push the cumulative line
   bytes past the budget ends the scan (older smaller entries do
   not come back). Invalid lines count for neither limit. *)
let max_history_bytes = 16 lsl 20

let parse_history text =
  let rec go lines bytes kept acc =
    if kept >= Tui_input.max_history_entries then acc
    else
      match lines with
      | [] -> acc
      | line :: rest -> (
          match
            if line = "" then None
            else
              match Json.parse line with
              | Ok json -> entry_of_json json
              | Error _ -> None
          with
          | None -> go rest bytes kept acc
          | Some entry ->
              let bytes = bytes + String.length line in
              if kept > 0 && bytes > max_history_bytes then acc
              else go rest bytes (kept + 1) (entry :: acc))
  in
  go (List.rev (String.split_on_char '\n' text)) 0 0 []

(* prompt/restore.ts + codec.ts projectedPromptInput: a sent user
   prompt read back for the composer (undo/revert/fork/interrupt
   take-back). Files the server kept as source uris stay uris, an
   inline file becomes a data: uri from its mime+data, and
   name/description/mention ride along; agents/skills pass
   through as written. Restoring text alone dropped every
   attachment and mention chip, so resubmitting the restored
   prompt silently lost them. A media:<hash> ref (stored media,
   experimental.media_blob) reads its bytes back into a data:
   uri, so the draft owns them before the server releases the
   blob on a committed revert/inbox cancel and resubmitting
   does not fail as no-longer-stored; a blob that is gone
   leaves its file out (restore.ts warns, and a fork rejects
   instead -- see restored_media_missing).

   prompt/mention.ts promptMentionsToCells (restore.ts applies
   it): the web composer stores mention ranges as string
   indexes (UTF-16 units), the TUI as its own offsets; a range
   that covers its text as string indexes but has no occurrence
   of the text already sitting at that offset is converted.
   ococ's composer offsets are byte offsets, so the conversion
   target is the byte offset of the string index. A range
   already in composer offsets, a stale range, and a
   mentionless part stay as written. *)
let mentions_to_byte_offsets (entry : Tui_input.history_entry) =
  let text = entry.text in
  let units = Tui_input.utf16_length text in
  (* byte offset of a UTF-16 index; None inside a surrogate pair,
     where a JS slice would hold a lone surrogate and could not
     equal the mention text *)
  let byte_of_unit target =
    let rec go byte unit =
      if unit = target then Some byte
      else if byte >= String.length text then None
      else
        let width = if Tui_input.cp_at text byte >= 0x10000 then 2 else 1 in
        if unit + width > target then None
        else go (Tui_input.next_cp text byte) (unit + width)
    in
    go 0 0
  in
  (* JS String.slice index normalization *)
  let normalize index =
    if index < 0 then max (units + index) 0 else min index units
  in
  let convert start stop mention_text =
    if mention_text = "" then (start, stop)
    else
      match
        (byte_of_unit (normalize start), byte_of_unit (normalize stop))
      with
      | Some from, Some upto
        when upto >= from
             && String.sub text from (upto - from) = mention_text ->
          let rec occurrence_at from =
            let h = String.length text and n = String.length mention_text in
            let rec find i =
              if i + n > h then None
              else if String.sub text i n = mention_text then Some i
              else find (i + 1)
            in
            match find from with
            | None -> false
            | Some at -> at = start || occurrence_at (at + 1)
          in
          if occurrence_at 0 then (start, stop) else (from, upto)
      | _ -> (start, stop)
  in
  {
    entry with
    mentions =
      List.map
        (fun (m : Tui_input.mention) ->
          let start, stop = convert m.start m.stop m.text in
          { m with start; stop })
        entry.mentions;
    files =
      List.map
        (fun (f : Tui_input.file_chip) ->
          let start, stop = convert f.start f.stop f.label in
          { f with start; stop })
        entry.files;
  }

(* client mediaHashFromUri: media: + lowercase hex sha256 *)
let media_hash_of_uri uri =
  if
    String.length uri = 70
    && String.sub uri 0 6 = "media:"
    && String.for_all
         (fun c ->
           (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))
         (String.sub uri 6 64)
  then Some (String.sub uri 6 64)
  else None

let default_blob_dir () =
  Filename.concat (Platform.Paths.current ()).data "blobs"

(* SessionBlob.read's file side: bytes under <data>/blobs/<hash>.
   A legacy pre-blob-store row lives only in the sqlite blob
   table and reads as missing here. *)
let read_media_blob ?blob_dir hash =
  let dir = Option.value blob_dir ~default:(default_blob_dir ()) in
  let path = Filename.concat dir hash in
  try
    let st = Unix.stat path in
    if st.Unix.st_kind <> Unix.S_REG then None
    else
      let ic = open_in_bin path in
      let data = really_input_string ic st.Unix.st_size in
      close_in ic;
      Some data
  with _ -> None

let restored_file_uri fields =
  let string_field key =
    match List.assoc_opt key fields with
    | Some (Message.String value) -> Some value
    | _ -> None
  in
  match List.assoc_opt "source" fields with
  | Some (Message.Object source)
    when (match List.assoc_opt "type" source with
          | Some (Message.String "uri") -> true
          | _ -> false) -> (
      match List.assoc_opt "uri" source with
      | Some (Message.String uri) -> Some uri
      | _ -> string_field "uri")
  | _ -> string_field "uri"

(* Hashes of media refs in a user message whose blob cannot be
   read back, in file order. *)
let restored_media_missing ?blob_dir ?read_media (message : Message.t) =
  let read =
    Option.value read_media ~default:(read_media_blob ?blob_dir)
  in
  match message with
  | Message.User { files; _ } ->
      Option.value files ~default:[]
      |> List.filter_map (function
           | Message.Object fields -> (
               match restored_file_uri fields with
               | Some uri -> (
                   match media_hash_of_uri uri with
                   | Some hash when read hash = None -> Some hash
                   | _ -> None)
               | None -> None)
           | _ -> None)
  | _ -> []

(* restore.ts missing-media warning wording *)
let missing_media_warning count =
  if count <= 0 then None
  else if count = 1 then
    Some
      "An image in this message is no longer stored, so it can't be \
       restored"
  else
    Some
      (Printf.sprintf
         "%d images in this message are no longer stored, so they \
          can't be restored"
         count)

let restored_prompt_entry ?blob_dir ?read_media (message : Message.t) =
  let read_media =
    Option.value read_media ~default:(read_media_blob ?blob_dir)
  in
  let rec json_of_message = function
    | Message.Null -> Json.Null
    | Message.Bool value -> Json.Bool value
    | Message.Int value -> Json.Number (string_of_int value)
    | Message.Float value -> Json.Number (Json.js_number_text value)
    | Message.String value -> Json.String value
    | Message.Array items -> Json.Array (List.map json_of_message items)
    | Message.Object fields ->
        Json.Object
          (List.map (fun (key, value) -> (key, json_of_message value)) fields)
  in
  let string_field fields key =
    match List.assoc_opt key fields with
    | Some (Message.String value) -> Some value
    | _ -> None
  in
  let file_json = function
    | Message.Object fields ->
        let uri =
          match List.assoc_opt "source" fields with
          | Some (Message.Object source)
            when string_field source "type" = Some "uri" ->
              string_field source "uri"
          | _ -> (
              match string_field fields "uri" with
              | Some _ as uri -> uri
              | None ->
                  let mime =
                    Option.value (string_field fields "mime")
                      ~default:"application/octet-stream"
                  in
                  Option.map
                    (fun data -> "data:" ^ mime ^ ";base64," ^ data)
                    (string_field fields "data"))
        in
        (* codec.ts restoredPromptInput: a media:<hash> file
           reads back into a data: uri under its recorded mime;
           a missing blob leaves the file out *)
        let uri =
          match uri with
          | Some uri -> (
              match media_hash_of_uri uri with
              | None -> Some uri
              | Some hash -> (
                  match read_media hash with
                  | None -> None
                  | Some bytes ->
                      let mime =
                        Option.value (string_field fields "mime")
                          ~default:"application/octet-stream"
                      in
                      Some
                        ("data:" ^ mime ^ ";base64," ^ base64 bytes)))
          | None -> None
        in
        Option.map
          (fun uri ->
            Json.Object
              ([ ("uri", Json.String uri) ]
              @ (match string_field fields "name" with
                 | Some name -> [ ("name", Json.String name) ]
                 | None -> [])
              @ (match string_field fields "description" with
                 | Some description ->
                     [ ("description", Json.String description) ]
                 | None -> [])
              @
              match List.assoc_opt "mention" fields with
              | Some mention -> [ ("mention", json_of_message mention) ]
              | None -> []))
          uri
    | _ -> None
  in
  match message with
  | Message.User { text; files; agents; skills; _ } ->
      Option.map mentions_to_byte_offsets
        (entry_of_json
           (Json.Object
           [
             ("text", Json.String text);
             ( "files",
               Json.Array
                 (List.filter_map file_json (Option.value files ~default:[]))
             );
             ( "agents",
               Json.Array
                 (List.map json_of_message (Option.value agents ~default:[]))
             );
             ( "skills",
               Json.Array
                 (List.map json_of_message (Option.value skills ~default:[]))
             );
             ("pasted", Json.Array []);
           ]))
  | _ -> None

let write_history path entries =
  try
    let oc = open_out path in
    List.iter
      (fun entry ->
        output_string oc (Json.to_string (entry_to_json entry));
        output_char oc '\n')
      entries;
    close_out oc
  with _ -> ()

(* --- frecency (prompt/frecency.tsx) ---
   insertPart counts a file/reference mention in
   state/frecency.jsonl; the provider loads it on mount, keeps
   the latest entry per path, sorts by lastOpen descending,
   caps at 1000 and rewrites the retained lines. The ranking
   factor score*(1+frecency) reads obj.path, which only the
   reference aliases carry among non-file options. *)
type frecency_entry = {
  frecency_path : string;
  frequency : float;
  last_open : float;
  (* the line as read, when it was not written by updateFrecency:
     the provider rewrites JSON.stringify(entry) verbatim, so a
     non-string path or non-number frequency/lastOpen survives
     the rewrite in its original shape *)
  frecency_raw : Json.t option;
}

let max_frecency_entries = 1000
let frecency_path state_dir = Filename.concat state_dir "frecency.jsonl"

(* JS String(value) for a JSON value: an array joins with ","
   (null elements empty, nested arrays joining recursively --
   String([[1,2],3]) is "1,2,3", String([[null]]) is ""), an
   object is "[object Object]". *)
let rec js_string_of_json = function
  | Json.String text -> text
  | Json.Null -> "null"
  | Json.Bool flag -> if flag then "true" else "false"
  | Json.Number raw ->
      Json.js_number_text
        (Option.value (float_of_string_opt raw) ~default:Float.nan)
  | Json.Array items ->
      items
      |> List.map (function
           | Json.Null -> ""
           | item -> js_string_of_json item)
      |> String.concat ","
  | Json.Object _ -> "[object Object]"

(* JS Number(string): blank is 0, Infinity keeps its sign, an
   unsigned 0x/0b/0o literal parses in its radix, and the decimal
   grammar has no underscores or hex-float exponent -- so
   "0b101" is 5 while "1_000" and "0x1p4" are NaN, where
   float_of_string would read them the other way round. *)
let js_number_of_string text =
  let text = Tui_input.trim_unicode text in
  let n = String.length text in
  if text = "" then 0.
  else if text = "Infinity" || text = "+Infinity" then Float.infinity
  else if text = "-Infinity" then Float.neg_infinity
  else if
    n > 2 && text.[0] = '0'
    && (text.[1] = 'x' || text.[1] = 'X' || text.[1] = 'b'
       || text.[1] = 'B' || text.[1] = 'o' || text.[1] = 'O')
  then
    let radix =
      match text.[1] with
      | 'x' | 'X' -> 16
      | 'b' | 'B' -> 2
      | _ -> 8
    in
    let digit c =
      if c >= '0' && c <= '9' then Char.code c - Char.code '0'
      else if c >= 'a' && c <= 'f' then Char.code c - Char.code 'a' + 10
      else if c >= 'A' && c <= 'F' then Char.code c - Char.code 'A' + 10
      else radix
    in
    let rec go i acc =
      if i >= n then acc
      else
        let d = digit text.[i] in
        if d >= radix then Float.nan
        else go (i + 1) ((acc *. float_of_int radix) +. float_of_int d)
    in
    go 2 0.
  else
    let i = ref 0 in
    let digit_at () = !i < n && text.[!i] >= '0' && text.[!i] <= '9' in
    let digits () =
      let start = !i in
      while digit_at () do
        incr i
      done;
      !i > start
    in
    if !i < n && (text.[!i] = '+' || text.[!i] = '-') then incr i;
    let whole = digits () in
    let fraction =
      if !i < n && text.[!i] = '.' then begin
        incr i;
        digits ()
      end
      else false
    in
    let exponent =
      if !i < n && (text.[!i] = 'e' || text.[!i] = 'E') then begin
        incr i;
        if !i < n && (text.[!i] = '+' || text.[!i] = '-') then incr i;
        digits ()
      end
      else true
    in
    if (whole || fraction) && exponent && !i = n then
      Option.value (float_of_string_opt text) ~default:Float.nan
    else Float.nan

(* JS Number(value) for a JSON value: null/bool coerce, a string
   parses, an array joins then parses, an object is NaN, a
   missing field is undefined -> NaN. *)
let js_number_of_json = function
  | None -> Float.nan
  | Some Json.Null -> 0.
  | Some (Json.Bool flag) -> if flag then 1. else 0.
  | Some (Json.Number raw) ->
      Option.value (float_of_string_opt raw) ~default:Float.nan
  | Some (Json.String text) -> js_number_of_string text
  | Some (Json.Array _ as value) ->
      js_number_of_string (js_string_of_json value)
  | Some (Json.Object _) -> Float.nan

(* result[entry.path]: the property key String(entry.path), with
   a missing path (or a scalar line) keying "undefined" *)
let frecency_key_of_json json =
  match Json.find "path" json with
  | None -> "undefined"
  | Some value -> js_string_of_json value

let parse_frecency text =
  let lines =
    String.split_on_char '\n' text |> List.filter (fun line -> line <> "")
  in
  let parsed =
    List.filter_map
      (fun line ->
        match Json.parse line with Ok json -> Some json | Error _ -> None)
      lines
  in
  (* a null line throws in the reduce (entry.path), so the whole
     load fails: the store stays empty and the file is not
     rewritten, however many valid lines surround it *)
  if List.mem Json.Null parsed then []
  else
    let latest =
      parsed
      |> List.filter_map (fun json ->
             let key = frecency_key_of_json json in
             (* result["__proto__"] = entry sets the prototype,
                never an own property: Object.values omits it *)
             if key = "__proto__" then None
             else
               Some
                 {
                   frecency_path = key;
                   frequency =
                     js_number_of_json (Json.find "frequency" json);
                   last_open =
                     js_number_of_json (Json.find "lastOpen" json);
                   frecency_raw = Some json;
                 })
      |> List.fold_left
           (fun acc entry ->
             (* latest per path wins; first-seen order is kept,
                except integer-like keys, which Object.values
                orders first, ascending *)
             if
               List.exists
                 (fun e -> e.frecency_path = entry.frecency_path)
                 acc
             then
               List.map
                 (fun e ->
                   if e.frecency_path = entry.frecency_path then entry
                   else e)
                 acc
             else acc @ [ entry ])
           []
    in
    let array_index key =
      match int_of_string_opt key with
      | Some value
        when value >= 0 && value < 4294967295
             && string_of_int value = key ->
          Some value
      | _ -> None
    in
    let ordered =
      let indexed, rest =
        List.partition
          (fun entry -> array_index entry.frecency_path <> None)
          latest
      in
      List.stable_sort
        (fun a b ->
          compare
            (Option.get (array_index a.frecency_path))
            (Option.get (array_index b.frecency_path)))
        indexed
      @ rest
    in
    ordered
    |> List.stable_sort (fun a b ->
           (* (a, b) => b.lastOpen - a.lastOpen; a NaN comparator
              result counts as 0, keeping the prior order *)
           let diff = b.last_open -. a.last_open in
           if Float.is_nan diff then 0
           else if diff > 0. then 1
           else if diff < 0. then -1
           else 0)
    |> List.filteri (fun i _ -> i < max_frecency_entries)

let frecency_entry_json entry =
  match entry.frecency_raw with
  | Some raw -> raw
  | None ->
      let number value =
        if Float.is_finite value then
          Json.Number (Json.js_number_text value)
        else Json.Null
      in
      Json.Object
        [
          ("path", Json.String entry.frecency_path);
          ("frequency", number entry.frequency);
          ("lastOpen", number entry.last_open);
        ]

let write_frecency state_dir entries =
  try
    let oc = open_out (frecency_path state_dir) in
    List.iter
      (fun entry ->
        output_string oc (Json.to_string (frecency_entry_json entry));
        output_char oc '\n')
      entries;
    close_out oc
  with _ -> ()

let read_frecency state_dir =
  let text =
    try
      let ic = open_in (frecency_path state_dir) in
      let data = really_input_string ic (in_channel_length ic) in
      close_in ic;
      data
    with _ -> ""
  in
  parse_frecency text

(* FrecencyProvider onMount: load, then rewrite retained lines *)
let load_frecency state_dir =
  let entries = read_frecency state_dir in
  if entries <> [] then write_frecency state_dir entries;
  entries

(* calculateFrecency: frequency decayed by age in days *)
let frecency_score entries ~now_ms path =
  match
    List.find_opt (fun entry -> entry.frecency_path = path) entries
  with
  | None -> 0.
  | Some entry ->
      entry.frequency /. (1. +. ((now_ms -. entry.last_open) /. 86400000.))

(* updateFrecency: resolve against the launch cwd, bump the
   count, append the line; past 1000 distinct paths the file is
   rewritten with the 1000 most recent. *)
let record_frecency ?now_ms state_dir ~cwd path =
  let now_ms =
    Option.value now_ms ~default:(Unix.gettimeofday () *. 1000.)
  in
  let absolute =
    let joined =
      if Filename.is_relative path then Filename.concat cwd path else path
    in
    Tui_input.normalize_posix_path joined
  in
  let entries = read_frecency state_dir in
  let existing =
    List.find_opt (fun entry -> entry.frecency_path = absolute) entries
  in
  (* (store.data[path]?.frequency || 0) + 1: a truthy string or
     array frequency concatenates ("2" + 1 = "21"), a falsy one
     (0, "", null, missing) counts from 0 *)
  let frequency, frequency_raw =
    match existing with
    | None -> (1., None)
    | Some entry -> (
        match Option.bind entry.frecency_raw (Json.find "frequency") with
        | Some (Json.String text) when text <> "" ->
            let joined = text ^ "1" in
            ( js_number_of_json (Some (Json.String joined)),
              Some (Json.String joined) )
        | Some (Json.Array _ as raw) ->
            let joined =
              frecency_key_of_json
                (Json.Object [ ("path", raw) ])
              ^ "1"
            in
            ( js_number_of_json (Some (Json.String joined)),
              Some (Json.String joined) )
        | Some (Json.Object _) ->
            ( Float.nan,
              Some (Json.String "[object Object]1") )
        | _ ->
            let base =
              if entry.frequency = 0. || Float.is_nan entry.frequency
              then 0.
              else entry.frequency
            in
            (base +. 1., None))
  in
  let entry =
    {
      frecency_path = absolute;
      frequency;
      last_open = now_ms;
      frecency_raw =
        Option.map
          (fun frequency ->
            Json.Object
              [
                ("path", Json.String absolute);
                ("frequency", frequency);
                ( "lastOpen",
                  if Float.is_finite now_ms then
                    Json.Number (Json.js_number_text now_ms)
                  else Json.Null );
              ])
          frequency_raw;
    }
  in
  (try
     let oc =
       open_out_gen [ Open_append; Open_creat; Open_text ] 0o644
         (frecency_path state_dir)
     in
     output_string oc (Json.to_string (frecency_entry_json entry));
     output_char oc '\n';
     close_out oc
   with _ -> ());
  (* the store keeps first-seen key order: an existing path
     stays in place, a new one appends *)
  let entries =
    if existing = None then entries @ [ entry ]
    else
      List.map
        (fun e -> if e.frecency_path = absolute then entry else e)
        entries
  in
  if List.length entries > max_frecency_entries then
    write_frecency state_dir
      (entries
      |> List.stable_sort (fun a b ->
             let diff = b.last_open -. a.last_open in
             if Float.is_nan diff then 0
             else if diff > 0. then 1
             else if diff < 0. then -1
             else 0)
      |> List.filteri (fun i _ -> i < max_frecency_entries));
  entry

(* Load + self-heal: rewrite valid retained entries, enforcing cap *)
let load_history state_dir =
  let path = history_path state_dir in
  let text =
    try
      let ic = open_in path in
      let data = really_input_string ic (in_channel_length ic) in
      close_in ic;
      data
    with _ -> ""
  in
  let entries = parse_history text in
  if entries <> [] then write_history path entries;
  (* the frecency provider mounts beside prompt history *)
  ignore (load_frecency state_dir);
  prune_prompt_media state_dir;
  entries

(* Append one entry; trimmed history rewrites the whole file *)
let append_history ?server state_dir entries entry =
  let entry = persistable_entry ?server state_dir entry in
  let duplicate =
    match List.rev entries with
    | last :: _ ->
        Json.to_string (entry_to_json last)
        = Json.to_string (entry_to_json entry)
    | [] -> false
  in
  if duplicate then entries
  else
    let entries = entries @ [ entry ] in
    let excess = List.length entries - Tui_input.max_history_entries in
    if excess > 0 then begin
      let trimmed = List.filteri (fun i _ -> i >= excess) entries in
      write_history (history_path state_dir) trimmed;
      prune_prompt_media state_dir;
      trimmed
    end
    else begin
      (try
         let oc =
           open_out_gen [ Open_append; Open_creat; Open_text ] 0o644
             (history_path state_dir)
         in
         output_string oc (Json.to_string (entry_to_json entry));
         output_char oc '\n';
         close_out oc
       with _ -> ());
      entries
    end

(* Bun.file(path).type for the media extensions a kept
   attachment can carry: not only the attachable subset -- a
   kept .heic/.bmp/.tiff image or .mkv/.avi video reads back
   under its own type, not the video/<ext> fallback. *)
let bun_mime_of_path path =
  match extension_of_path path with
  | ".bmp" -> Some "image/bmp"
  | ".tif" | ".tiff" -> Some "image/tiff"
  | ".heic" -> Some "image/heic"
  | ".heif" -> Some "image/heif"
  | ".ico" -> Some "image/x-icon"
  | ".apng" -> Some "image/apng"
  | ".webm" -> Some "video/webm"
  | ".mkv" -> Some "video/x-matroska"
  | ".avi" -> Some "video/x-msvideo"
  | ".ogv" -> Some "video/ogg"
  | ".mpeg" | ".mpg" -> Some "video/mpeg"
  | ".3gp" -> Some "video/3gpp"
  | ".wmv" -> Some "video/x-ms-wmv"
  | ".flv" -> Some "video/x-flv"
  | _ -> mime_of_path path

(* readKeptAttachments: a kept file: attachment is read back to
   data: at send (video paste, prompt-media history). Unreadable
   files are left out. Mime from the extension, video/<ext>
   fallback as in the original. *)
let kept_uri (f : Tui_input.file_chip) =
  if String.length f.uri < 5 || String.sub f.uri 0 5 <> "file:" then
    Some f.uri
  else
    match f.path with
    (* isKeptAttachment: !!file.path, so "" sends the uri as-is *)
    | None | Some "" -> Some f.uri
    | Some path -> (
        match read_bounded path max_local_attachment_bytes with
        | None -> None
        | Some content ->
            let mime =
              match bun_mime_of_path path with
              | Some mime
                when String.length mime >= 6
                     && (String.sub mime 0 6 = "video/"
                        || String.sub mime 0 6 = "image/") ->
                  mime
              | _ ->
                  let ext = extension_of_path path in
                  let ext =
                    if String.length ext > 0 && ext.[0] = '.' then
                      String.sub ext 1 (String.length ext - 1)
                    else ext
                  in
                  "video/" ^ ext
            in
            Some ("data:" ^ mime ^ ";base64," ^ base64 content))

(* local-attachment.ts videoFilePath: the local path of a
   file:// uri whose extension names a video of any type. *)
let video_file_path uri =
  match decode_file_url uri with
  | Some path -> (
      match bun_mime_of_path path with
      | Some mime when String.starts_with ~prefix:"video/" mime ->
          Some path
      | _ -> None)
  | None -> None

(* prompt/index.tsx restoreExtmarksFromPrompt's file side
   effects, in its order, for a prompt put back in the composer
   (history recall, stash restore, tab draft, undo/fork append,
   editor result, submit restore):
   - localizeVideos: a local server's unmentioned file:// video
     without a path (an undo-restored one) gets its path at
     once, so history and the stash keep the file and sending
     reads it again and notices when it is gone; an @ mention
     keeps the server's read. An empty path is no path.
   - keepPromptMedia: restart the grace window of each kept
     file under state/prompt-media, as the stash entry it came
     from may have been the last to name it.
   - readKeptImages: a kept image goes back to its bytes, as
     pasted, so its preview and deduplication see it again; one
     that cannot be read stays a file: uri in the composer
     (the original maps the read bytes over the current files
     by path and leaves the rest as they were). *)
let restore_files ?(local_server = true) state_dir
    (files : Tui_input.file_chip list) =
  let files =
    if not local_server then files
    else
      List.map
        (fun (f : Tui_input.file_chip) ->
          match f.path with
          | Some path when path <> "" -> f
          | _ ->
              if String.length f.label > 0 && f.label.[0] = '@' then f
              else
                match video_file_path f.uri with
                | Some path -> { f with path = Some path }
                | None -> f)
        files
  in
  let directory = prompt_media_directory state_dir in
  List.iter
    (fun (f : Tui_input.file_chip) ->
      match f.path with
      | Some path when Filename.dirname path = directory -> touch path
      | _ -> ())
    files;
  List.map
    (fun (f : Tui_input.file_chip) ->
      match f.path with
      | Some path
        when path <> ""
             && String.starts_with ~prefix:"file:" f.uri
             && (match bun_mime_of_path path with
                 | Some mime ->
                     String.starts_with ~prefix:"image/" mime
                 | None -> false) -> (
          match kept_uri f with
          | Some uri -> { f with uri }
          | None -> f)
      | _ -> f)
    files

let restore_entry ?local_server state_dir
    (entry : Tui_input.history_entry) =
  { entry with files = restore_files ?local_server state_dir entry.files }

(* sendable: kept file:// attachments that cannot be read again
   are left out of the submit and named in a warning, by their
   file name or the basename of their path/uri. *)
let unreadable_names (files : Tui_input.file_chip list) =
  List.filter_map
    (fun (f : Tui_input.file_chip) ->
      match kept_uri f with
      | Some _ -> None
      | None ->
          Some
            (match f.name with
             | Some name -> name
             | None ->
                 Filename.basename (Option.value f.path ~default:f.uri)))
    files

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
             (* PromptInput.FileAttachment: mention may be absent
                (mentionless attachment); path/server stay in the
                TUI (history.tsx PromptFile) *)
             Message.Object
               ([ ("uri", Message.String f.uri) ]
               @ (if f.label = "" then []
                  else
                    [
                      ( "mention",
                        Message.Object
                          [
                            ("start", Message.Int f.start);
                            ("end", Message.Int f.stop);
                            ("text", Message.String f.label);
                          ] );
                    ])
               @ (match f.name with
                  | Some name -> [ ("name", Message.String name) ]
                  | None -> [])
               @
               match f.description with
               | Some description ->
                   [ ("description", Message.String description) ]
               | None -> []))
           files)
(* Composer mention payloads (prompt/index.tsx entry.agents /
   entry.skills, and file/reference mentions as file parts):
   same shapes entry_to_json persists, as Message.json for
   prompt admission. A /goal command carries all three into
   session.command, and the goal kickoff prompt keeps them
   (goal.ts attached branch). *)
let mention_range (m : Tui_input.mention) =
  Message.Object
    [
      ("start", Message.Int m.start);
      ("end", Message.Int m.stop);
      ("text", Message.String m.text);
    ]

(* a mentionless agent/skill (empty mention text) is sent
   without the mention field, as entry.agents/entry.skills ride
   to the server as written (prompt/index.tsx submit) *)
let mention_field_json (m : Tui_input.mention) =
  if m.text = "" then [] else [ ("mention", mention_range m) ]

let agents_json (mentions : Tui_input.mention list) =
  List.filter_map
    (fun (m : Tui_input.mention) ->
      if m.kind = Tui_input.Agent then
        Some
          (Message.Object
             ([ ("name", Message.String m.name) ] @ mention_field_json m))
      else None)
    mentions

let skills_json (mentions : Tui_input.mention list) =
  List.filter_map
    (fun (m : Tui_input.mention) ->
      if m.kind = Tui_input.Skill then
        Some
          (Message.Object
             ([ ("id", Message.String m.name) ] @ mention_field_json m))
      else None)
    mentions

let mention_files_json (mentions : Tui_input.mention list) =
  List.filter_map
    (fun (m : Tui_input.mention) ->
      if m.kind = Tui_input.File || m.kind = Tui_input.Reference then
        Some
          (Message.Object
             [
               ("uri", Message.String (mention_uri m));
               ("mention", mention_range m);
               ("name", Message.String m.name);
             ])
      else None)
    mentions

