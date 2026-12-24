(* util/session-mention.ts + tui/src/ui/session-link.ts (v2.6.6,
   source read as text only): complete generated session IDs in
   prose become links titled after their sessions. The current
   session, archived sessions and sessions that cannot be loaded
   stay plain IDs; that decision lives in the caller's label_of,
   this module owns the token scan and the span split.

   Offsets are byte offsets into the OCaml string (the JS
   original reports UTF-16 indexes; the renderer consuming this
   works in bytes/cells, and the token itself is pure ASCII). *)

type mention = { id : string; text : string; start : int; end_ : int }

let is_word c =
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9') || c = '_'

let is_alnum c =
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9')

(* (?<![\w/:@-])(?:@session:)?(ses_[A-Za-z0-9]{26})(?![\w/-])
   Match complete generated IDs only, including while an
   assistant is streaming one. *)
let mentions text =
  let n = String.length text in
  let prefix = "@session:" in
  let plen = String.length prefix in
  let id_at i =
    (* ses_ + 26 alnum at [i], with the trailing lookahead *)
    i + 30 <= n
    && String.sub text i 4 = "ses_"
    && String.for_all is_alnum (String.sub text (i + 4) 26)
    && (i + 30 = n
        || not
             (let c = text.[i + 30] in
              is_word c || c = '/' || c = '-'))
  in
  let before_ok i =
    i = 0
    || not
         (let c = text.[i - 1] in
          is_word c || c = '/' || c = ':' || c = '@' || c = '-')
  in
  let rec scan i acc =
    if i >= n then List.rev acc
    else if
      before_ok i && i + plen + 30 <= n
      && String.sub text i plen = prefix
      && id_at (i + plen)
    then
      let m =
        {
          id = String.sub text (i + plen) 30;
          text = String.sub text i (plen + 30);
          start = i;
          end_ = i + plen + 30;
        }
      in
      scan m.end_ (m :: acc)
    else if before_ok i && id_at i then
      let m =
        {
          id = String.sub text i 30;
          text = String.sub text i 30;
          start = i;
          end_ = i + 30;
        }
      in
      scan m.end_ (m :: acc)
    else scan (i + 1) acc
  in
  scan 0 []

(* A mention starting exactly at [i] in [text] (the lookbehind
   reads the preceding byte of the whole text, so a renderer
   tokenizing left to right can stop a plain run here). *)
let mention_at text i =
  let n = String.length text in
  let id_at j =
    j + 30 <= n
    && String.sub text j 4 = "ses_"
    && String.for_all is_alnum (String.sub text (j + 4) 26)
    && (j + 30 = n
        || not
             (let c = text.[j + 30] in
              is_word c || c = '/' || c = '-'))
  in
  let before_ok =
    i = 0
    || not
         (let c = text.[i - 1] in
          is_word c || c = '/' || c = ':' || c = '@' || c = '-')
  in
  if not before_ok then None
  else if
    i + 39 <= n && String.sub text i 9 = "@session:" && id_at (i + 9)
  then
    Some
      {
        id = String.sub text (i + 9) 30;
        text = String.sub text i 39;
        start = i;
        end_ = i + 39;
      }
  else if id_at i then
    Some
      {
        id = String.sub text i 30;
        text = String.sub text i 30;
        start = i;
        end_ = i + 30;
      }
  else None

let parse_mention text =
  match mentions text with
  | m :: _ when m.text = text -> Some m.id
  | _ -> None

(* Parses a direct session ID query (raw ses_... or
   @session:ses_...) for lookup inputs. JS trim / \s / UTF-16
   length, as in the original. *)
let parse_session_id text =
  let trimmed = Fuzzy.trim_js text in
  if trimmed = "" then None
  else
    match parse_mention trimmed with
    | Some _ as id -> id
    | None ->
        let cps = Fuzzy.codepoints trimmed in
        let utf16_length =
          List.fold_left
            (fun acc cp -> acc + if cp >= 0x10000 then 2 else 1)
            0 cps
        in
        if
          utf16_length > 20
          && String.length trimmed >= 4
          && String.sub trimmed 0 4 = "ses_"
          && not (List.exists Fuzzy.is_js_whitespace cps)
        then Some trimmed
        else None

let serialize id = "@session:" ^ id

(* util/session-title-fallback.ts displayLabel: a compact human
   label, collapsing historical timestamped fallbacks. *)
let display_label ~title ~parent_id =
  match title with
  | None -> if parent_id then "Child session" else "New session"
  | Some title ->
      let collapses prefix =
        let plen = String.length prefix in
        (* "<prefix> - YYYY-MM-DDTHH:MM:SS.mmmZ" exactly *)
        String.length title = plen + 27
        && String.sub title 0 plen = prefix
        && String.sub title plen 3 = " - "
        &&
        let d i = title.[plen + 3 + i] in
        let digit c = c >= '0' && c <= '9' in
        List.for_all digit
          [ d 0; d 1; d 2; d 3; d 5; d 6; d 8; d 9; d 11; d 12;
            d 14; d 15; d 17; d 18; d 20; d 21; d 22 ]
        && d 4 = '-' && d 7 = '-' && d 10 = 'T' && d 13 = ':'
        && d 16 = ':' && d 19 = '.' && d 23 = 'Z'
      in
      if collapses "New session" then "New session"
      else if collapses "Child session" then "Child session"
      else title

(* session-link.ts linkSpans, as a pure split: the caller paints
   Link segments with markup.link.url fg + underline and target
   = session id, and navigates on a plain click (clearing any
   dialog stack first). label_of returning None (current
   session, archived, missing/unloadable) keeps the raw ID
   plain. Raw markdown mode (conceal = false) shows the source
   text; rendered mode shows @<label>. *)
type segment = Plain of string | Link of { text : string; target : string }

let strip_code_fence text =
  (* span.text.replace(/^`+\s?|\s?`+$/g, "") *)
  let n = String.length text in
  let rec lead i = if i < n && text.[i] = '`' then lead (i + 1) else i in
  let lo = lead 0 in
  let lo =
    if lo > 0 && lo < n then
      let cps = Fuzzy.codepoints (String.sub text lo (n - lo)) in
      match cps with
      | cp :: _ when Fuzzy.is_js_whitespace cp ->
          lo + String.length (String.sub text lo (n - lo))
          - String.length
              (let buf = Buffer.create (n - lo) in
               List.iter (Fuzzy.encode_cp buf) (List.tl cps);
               Buffer.contents buf)
      | _ -> lo
    else lo
  in
  let rec trail i =
    if i > lo && text.[i - 1] = '`' then trail (i - 1) else i
  in
  let hi = trail n in
  let hi =
    if hi < n && hi > lo then
      let cps = Fuzzy.codepoints (String.sub text lo (hi - lo)) in
      match List.rev cps with
      | cp :: rest when Fuzzy.is_js_whitespace cp ->
          lo
          + String.length
              (let buf = Buffer.create (hi - lo) in
               List.iter (Fuzzy.encode_cp buf) (List.rev rest);
               Buffer.contents buf)
      | _ -> hi
    else hi
  in
  String.sub text lo (hi - lo)

let link_segments ~conceal ~table_cell ~is_link ~is_code ~label_of text =
  if table_cell || is_link then [ Plain text ]
  else if is_code && parse_mention (strip_code_fence text) = None then
    (* a code span links only when it is exactly a session ID, so
       a command such as opencode --session ses_... stays
       copyable *)
    [ Plain text ]
  else
    match mentions text with
    | [] -> [ Plain text ]
    | found ->
        let rec go pos = function
          | [] ->
              if pos < String.length text then
                [ Plain (String.sub text pos (String.length text - pos)) ]
              else []
          | m :: rest ->
              let before =
                if m.start > pos then
                  [ Plain (String.sub text pos (m.start - pos)) ]
                else []
              in
              let segment =
                match label_of m.id with
                | None -> Plain m.text
                | Some label ->
                    Link
                      {
                        text = (if conceal then "@" ^ label else m.text);
                        target = m.id;
                      }
              in
              before @ (segment :: go m.end_ rest)
        in
        go 0 found
