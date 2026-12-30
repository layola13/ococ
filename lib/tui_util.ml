(* Pure TUI/CLI decision helpers mirroring opencode:
   packages/tui/src/util/{path-format,locale,filetype,marquee,
   connected-provider,model,session,diff,permission,error-details,
   collapse-tool-output,presentation}.ts,
   packages/tui/src/prompt/{parse,traits}.ts and
   packages/tui/src/routes/session/permission.ts.
   Ported unit tests live in test/test_ut_tui.ml. *)

(* Debug timing (OPENCODE_DEBUG_TIMING=<file>): append one line per
   measured section; off unless the env names a file. *)
let timing_log label started =
  match Sys.getenv_opt "OPENCODE_DEBUG_TIMING" with
  | None -> ()
  | Some path ->
      (try
         let oc =
           open_out_gen [ Open_append; Open_creat; Open_text ] 0o644 path
         in
         Printf.fprintf oc "%s %.1fms\n" label
           ((Unix.gettimeofday () -. started) *. 1000.);
         close_out oc
       with _ -> ())

(* Terminal sizes are not fixed: every real size renders as-is
   (20x5 up to 500x200 and beyond). Only absurd reports are
   clamped -- some web terminals (Google Colab) report rows in
   the tens of thousands or 0, and a frame built at that height
   is a list with that many lines, whose non-tail-recursive
   List.map in the render chain overflowed the stack on open.
   2000x1000 is far past any physical display. *)
let clamp_terminal_size width height =
  (max 1 (min 2000 width), max 1 (min 1000 height))

(* Tail-recursive List.map for frame-sized lists. *)
let map_tail f xs =
  let rec go acc = function
    | [] -> List.rev acc
    | x :: rest -> go (f x :: acc) rest
  in
  go [] xs

let take_tail n xs =
  let rec go acc n = function
    | [] -> List.rev acc
    | _ when n <= 0 -> List.rev acc
    | x :: rest -> go (x :: acc) (n - 1) rest
  in
  go [] n xs

let starts_with prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let ends_with suffix s =
  String.length s >= String.length suffix
  && String.sub s (String.length s - String.length suffix)
       (String.length suffix)
     = suffix

let contains_sub haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    if i + n > h then false
    else if String.sub haystack i n = needle then true
    else go (i + 1)
  in
  n = 0 || go 0

let replace_all ~pattern ~with_ s =
  if pattern = "" then s
  else
    let buf = Buffer.create (String.length s) in
    let rec go i =
      if i >= String.length s then ()
      else if
        i + String.length pattern <= String.length s
        && String.sub s i (String.length pattern) = pattern
      then begin
        Buffer.add_string buf with_;
        go (i + String.length pattern)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
    in
    go 0;
    Buffer.contents buf

(* --- UTF-8 codepoints, graphemes, terminal width --- *)

(* Strict UTF-8 decode at [i]: (codepoint, byte length) for a
   well-formed sequence (no overlongs, no surrogates, nothing
   above U+10FFFF), or (U+FFFD, 1) for an invalid or truncated
   byte. Render lines can carry half a character when a byte
   budget cut streamed text mid-codepoint; the lax decoder this
   replaced passed the lone lead byte through graphemes and
   width truncation into Notty.I.string, which raises
   "malformed UTF-8" and kills the TUI. JS strings cannot hold
   half a character, so replacement is the original's shape. *)
let decode s i =
  let n = String.length s in
  let byte j = Char.code s.[j] in
  let cont j = j < n && byte j >= 0x80 && byte j < 0xC0 in
  let c = byte i in
  if c < 0x80 then (c, 1)
  else if c >= 0xC2 && c < 0xE0 && cont (i + 1) then
    (((c land 0x1F) lsl 6) lor (byte (i + 1) land 0x3F), 2)
  else if
    c >= 0xE0 && c < 0xF0 && i + 2 < n && cont (i + 1) && cont (i + 2)
    && (match c with
       | 0xE0 -> byte (i + 1) >= 0xA0
       | 0xED -> byte (i + 1) < 0xA0
       | _ -> true)
  then
    ( ((c land 0x0F) lsl 12)
      lor ((byte (i + 1) land 0x3F) lsl 6)
      lor (byte (i + 2) land 0x3F),
      3 )
  else if
    c >= 0xF0 && c <= 0xF4 && i + 3 < n && cont (i + 1) && cont (i + 2)
    && cont (i + 3)
    && (match c with
       | 0xF0 -> byte (i + 1) >= 0x90
       | 0xF4 -> byte (i + 1) < 0x90
       | _ -> true)
  then
    ( ((c land 0x07) lsl 18)
      lor ((byte (i + 1) land 0x3F) lsl 12)
      lor ((byte (i + 2) land 0x3F) lsl 6)
      lor (byte (i + 3) land 0x3F),
      4 )
  else (0xFFFD, 1)

let replacement = "\239\191\189" (* U+FFFD *)

(* Is the tail starting at [i] a truncated prefix of a well-formed
   sequence (lead byte plus only valid continuations, cut off by
   end of string)? Streaming renders drop it instead of flashing
   U+FFFD for a character whose remaining bytes arrive next frame. *)
let truncated_tail s i =
  let n = String.length s in
  let c = Char.code s.[i] in
  let need =
    if c >= 0xC2 && c < 0xE0 then 2
    else if c >= 0xE0 && c < 0xF0 then 3
    else if c >= 0xF0 && c <= 0xF4 then 4
    else 0
  in
  need > 0 && i + need > n
  &&
  let rec valid_prefix j =
    if j >= n then true
    else
      let b = Char.code s.[j] in
      b >= 0x80 && b < 0xC0
      && (j > i + 1
          ||
          match c with
          | 0xE0 -> b >= 0xA0
          | 0xED -> b < 0xA0
          | 0xF0 -> b >= 0x90
          | 0xF4 -> b < 0x90
          | _ -> true)
      && valid_prefix (j + 1)
  in
  valid_prefix (i + 1)

(* Well-formed copy of [s]: invalid bytes become U+FFFD (one per
   byte, TextDecoder shape), a truncated tail sequence is dropped. *)
let utf8_sanitize s =
  let n = String.length s in
  let buf = Buffer.create n in
  let rec go i =
    if i < n then begin
      let cp, step = decode s i in
      if cp = 0xFFFD && step = 1 && Char.code s.[i] >= 0x80 then begin
        if truncated_tail s i then
          (* drop the whole partial character, continuations too *)
          go n
        else begin
          Buffer.add_string buf replacement;
          go (i + 1)
        end
      end
      else begin
        Buffer.add_substring buf s i step;
        go (i + step)
      end
    end
  in
  go 0;
  Buffer.contents buf

(* First [count] code points (JS slice semantics for BMP text);
   never cuts a multi-byte character. Invalid bytes count as one
   U+FFFD each and are replaced in the output. *)
let utf8_prefix s count =
  if count <= 0 then ""
  else
    let n = String.length s in
    let buf = Buffer.create (min n (count * 2)) in
    let rec go i kept =
      if i < n && kept < count then begin
        let cp, step = decode s i in
        if cp = 0xFFFD && step = 1 && Char.code s.[i] >= 0x80 then
          Buffer.add_string buf replacement
        else Buffer.add_substring buf s i step;
        go (i + step) (kept + 1)
      end
    in
    go 0 0;
    Buffer.contents buf

let utf8_length s =
  let n = String.length s in
  let rec go i count =
    if i >= n then count
    else
      let _, step = decode s i in
      go (i + step) (count + 1)
  in
  go 0 0

(* Longest well-formed prefix within [max] bytes (byte budgets:
   output caps); a character straddling the budget is dropped
   whole rather than cut. *)
let utf8_byte_prefix s max =
  if max <= 0 then ""
  else
    let n = min (String.length s) max in
    let buf = Buffer.create n in
    let rec go i =
      if i < n then begin
        let cp, step = decode s i in
        if i + step <= n then begin
          if cp = 0xFFFD && step = 1 && Char.code s.[i] >= 0x80 then
            Buffer.add_string buf replacement
          else Buffer.add_substring buf s i step;
          go (i + step)
        end
      end
    in
    go 0;
    Buffer.contents buf

let codepoints s =
  let rec go i acc =
    if i >= String.length s then List.rev acc
    else
      let cp, step = decode s i in
      let text =
        if cp = 0xFFFD && step = 1 && Char.code s.[i] >= 0x80 then
          replacement
        else String.sub s i step
      in
      go (i + step) ((cp, text) :: acc)
  in
  go 0 []

(* JS String.prototype.trim whitespace (the \s set plus U+FEFF);
   Fuzzy.trim_js is the same set, but Fuzzy builds on this module *)
let is_js_whitespace cp =
  (cp >= 0x09 && cp <= 0x0D)
  || cp = 0x20 || cp = 0xA0 || cp = 0x1680
  || (cp >= 0x2000 && cp <= 0x200A)
  || cp = 0x2028 || cp = 0x2029 || cp = 0x202F || cp = 0x205F
  || cp = 0x3000 || cp = 0xFEFF

let trim_js s =
  let rec drop = function
    | (cp, _) :: rest when is_js_whitespace cp -> drop rest
    | rest -> rest
  in
  codepoints s |> drop |> List.rev |> drop |> List.rev
  |> List.map snd |> String.concat ""

(* WHATWG URL.parse for an http(s) URL, shared by the execute
   summary shortening (tui_message) and the click-side urlRanges
   (tui_notty ui/link.tsx): both gate on URL.canParse, so both
   must accept exactly the same hrefs.  The lax decoder and the
   byte-preserving trim keep the semantics the parser had in
   tui_message (malformed bytes decode as themselves; trim_js
   above would rewrite invalid bytes to U+FFFD). *)
let lax_decode_cp s i =
  let n = String.length s in
  let b0 = Char.code s.[i] in
  let cont j = j < n && Char.code s.[j] land 0xc0 = 0x80 in
  if b0 < 0x80 then (b0, 1)
  else if b0 land 0xe0 = 0xc0 && cont (i + 1) then
    ((b0 land 0x1f) lsl 6 lor (Char.code s.[i + 1] land 0x3f), 2)
  else if b0 land 0xf0 = 0xe0 && cont (i + 1) && cont (i + 2) then
    ( (b0 land 0x0f) lsl 12
      lor ((Char.code s.[i + 1] land 0x3f) lsl 6)
      lor (Char.code s.[i + 2] land 0x3f),
      3 )
  else if
    b0 land 0xf8 = 0xf0 && cont (i + 1) && cont (i + 2) && cont (i + 3)
  then
    ( (b0 land 0x07) lsl 18
      lor ((Char.code s.[i + 1] land 0x3f) lsl 12)
      lor ((Char.code s.[i + 2] land 0x3f) lsl 6)
      lor (Char.code s.[i + 3] land 0x3f),
      4 )
  else (b0, 1)

let js_trim_preserving s =
  let n = String.length s in
  let lo = ref 0 in
  let continue = ref true in
  while !continue && !lo < n do
    let cp, len = lax_decode_cp s !lo in
    if is_js_whitespace cp then lo := !lo + len else continue := false
  done;
  let hi = ref n in
  continue := true;
  while !continue && !hi > !lo do
    let start = ref (!hi - 1) in
    while !start > !lo && Char.code s.[!start] land 0xc0 = 0x80 do
      decr start
    done;
    let cp, len = lax_decode_cp s !start in
    if !start + len = !hi && is_js_whitespace cp then hi := !start
    else continue := false
  done;
  if !lo = 0 && !hi = n then s else String.sub s !lo (!hi - !lo)

type http_url = { url_head : string; url_rest : string }

let parse_http_url value =
  let trimmed = js_trim_preserving value in
  let lower = String.lowercase_ascii trimmed in
  let scheme_len =
    if String.length lower >= 8 && String.sub lower 0 8 = "https://"
    then Some 8
    else if String.length lower >= 7 && String.sub lower 0 7 = "http://"
    then Some 7
    else None
  in
  match scheme_len with
  | None -> None
  | Some scheme_len ->
      let rest_all =
        String.sub trimmed scheme_len (String.length trimmed - scheme_len)
      in
      let authority_len =
        let rec go i =
          if i >= String.length rest_all then i
          else
            match rest_all.[i] with
            | '/' | '?' | '#' | '\\' -> i
            | _ -> go (i + 1)
        in
        go 0
      in
      if authority_len = 0 then None
      else
        let authority = String.sub rest_all 0 authority_len in
        let host =
          match String.rindex_opt authority '@' with
          | Some at ->
              String.sub authority (at + 1)
                (String.length authority - at - 1)
          | None -> authority
        in
        (* URL.parse rejects a non-numeric or >65535 port (and an
           empty host); such a value is not shortened at all *)
        let port_ok =
          let check_port port =
            port = ""
            || (String.for_all (fun c -> c >= '0' && c <= '9') port
               &&
               let rec strip i =
                 if i < String.length port && port.[i] = '0' then
                   strip (i + 1)
                 else String.sub port i (String.length port - i)
               in
               let digits = strip 0 in
               digits = ""
               || (String.length digits < 6
                  && int_of_string digits <= 65535))
          in
          if String.length host > 0 && host.[String.length host - 1] = ']'
          then true (* bracketed IPv6, no port *)
          else
            match String.rindex_opt host ':' with
            | None -> true
            | Some colon ->
                (* a bare IPv6 literal has several colons and no
                   brackets: URL.parse rejects it as a host *)
                (match String.index_opt host ':' with
                 | Some first when first <> colon ->
                     String.length host > 0 && host.[0] = '['
                     && check_port
                          (String.sub host (colon + 1)
                             (String.length host - colon - 1))
                 | _ ->
                     check_port
                       (String.sub host (colon + 1)
                          (String.length host - colon - 1)))
        in
        (* URL.parse also rejects an empty hostname before the
           port (https://:8080/), forbidden host code points
           (caret, bar, angle brackets, braces, quote,
           backtick and controls), a malformed percent
           escape in the host, and a bracketed host that is not
           an IPv6 literal ([foo], []); such a value is not
           shortened at all *)
        let hostname =
          if String.length host > 0 && host.[0] = '[' then
            match String.index_opt host ']' with
            | Some close -> String.sub host 0 (close + 1)
            | None -> host
          else
            match String.index_opt host ':' with
            | Some colon -> String.sub host 0 colon
            | None -> host
        in
        (* URL.parse host parsing for a domain: percent-decode
           first, so a decoded forbidden code point (%2f, %25,
           %20, a control) rejects the host, and a host that
           ends in a number is parsed as IPv4 -- 999.1.1.1,
           example.123, 1.2.65536, 4294967296, 0x100000000 and
           1..2.3 all reject, while 0x7f.1, 0177.0.0.1 and a
           trailing dot stay valid.  Fullwidth digits/letters
           and the ideographic/fullwidth dots IDNA maps count
           for the number check. *)
        let domain_ok =
          if hostname = "" || hostname.[0] = '[' then true
          else
            let decoded =
              let buf = Buffer.create (String.length hostname) in
              let hex c =
                if c >= '0' && c <= '9' then Char.code c - 48
                else if c >= 'a' && c <= 'f' then Char.code c - 87
                else Char.code c - 55
              in
              let rec go i =
                if i < String.length hostname then
                  if
                    hostname.[i] = '%'
                    && i + 2 < String.length hostname
                    && (let is_hex c =
                          (c >= '0' && c <= '9')
                          || (c >= 'a' && c <= 'f')
                          || (c >= 'A' && c <= 'F')
                        in
                        is_hex hostname.[i + 1]
                        && is_hex hostname.[i + 2])
                  then begin
                    Buffer.add_char buf
                      (Char.chr
                         ((hex hostname.[i + 1] * 16)
                         + hex hostname.[i + 2]));
                    go (i + 3)
                  end
                  else begin
                    Buffer.add_char buf hostname.[i];
                    go (i + 1)
                  end
              in
              go 0;
              Buffer.contents buf
            in
            let normalized = Buffer.create (String.length decoded) in
            let forbidden = ref false in
            let rec scan i =
              if i < String.length decoded then begin
                let cp, len = lax_decode_cp decoded i in
                if
                  cp <= 0x20 || cp = 0x7f || cp = 0xfffd
                  || (cp >= 0xd800 && cp <= 0xdfff) || cp > 0x10ffff
                  || (len = 1 && cp >= 0x80)
                  || (cp < 0x80
                     && String.contains "#%/:<>?@[\\]^|{} \"`" (Char.chr cp))
                then forbidden := true;
                (if cp >= 0xff10 && cp <= 0xff19 then
                   Buffer.add_char normalized
                     (Char.chr (48 + cp - 0xff10))
                 else if cp >= 0xff21 && cp <= 0xff3a then
                   Buffer.add_char normalized
                     (Char.chr (65 + cp - 0xff21))
                 else if cp >= 0xff41 && cp <= 0xff5a then
                   Buffer.add_char normalized
                     (Char.chr (97 + cp - 0xff41))
                 else if cp = 0x3002 || cp = 0xff0e || cp = 0xff61
                 then Buffer.add_char normalized '.'
                 else
                   Buffer.add_substring normalized decoded i len);
                scan (i + len)
              end
            in
            scan 0;
            if !forbidden then false
            else
              let parts =
                String.split_on_char '.' (Buffer.contents normalized)
              in
              let drop_trailing parts =
                match List.rev parts with
                | "" :: (_ :: _ as rest) -> List.rev rest
                | _ -> parts
              in
              (* WHATWG IPv4 number: 0x hex, a leading 0 octal,
                 else decimal; a bare prefix is zero, and a
                 value past 2^32-1 caps above every limit *)
              let ipv4_number part =
                if part = "" then None
                else
                  let radix, rest =
                    if
                      String.length part >= 2
                      && part.[0] = '0'
                      && (part.[1] = 'x' || part.[1] = 'X')
                    then
                      ( 16,
                        String.sub part 2 (String.length part - 2) )
                    else if part.[0] = '0' then
                      (8, String.sub part 1 (String.length part - 1))
                    else (10, part)
                  in
                  if rest = "" then Some 0L
                  else
                    let digit c =
                      if c >= '0' && c <= '9' then Char.code c - 48
                      else if c >= 'a' && c <= 'f' then
                        Char.code c - 87
                      else if c >= 'A' && c <= 'F' then
                        Char.code c - 55
                      else -1
                    in
                    let rec go i acc =
                      if i >= String.length rest then Some acc
                      else
                        let value = digit rest.[i] in
                        if value < 0 || value >= radix then None
                        else
                          go (i + 1)
                            (min 4294967296L
                               (Int64.add
                                  (Int64.mul acc (Int64.of_int radix))
                                  (Int64.of_int value)))
                    in
                    go 0 0L
              in
              let checked = drop_trailing parts in
              let last =
                match List.rev checked with
                | last :: _ -> last
                | [] -> ""
              in
              let ends_in_number =
                (last <> ""
                && String.for_all
                     (fun c -> c >= '0' && c <= '9')
                     last)
                || ipv4_number last <> None
              in
              if not ends_in_number then true
              else if List.length checked > 4 then false
              else
                let numbers = List.map ipv4_number checked in
                if List.exists (fun value -> value = None) numbers
                then false
                else
                  let values =
                    List.map (Option.value ~default:0L) numbers
                  in
                  let limit =
                    match List.length values with
                    | 1 -> 4294967296L
                    | 2 -> 16777216L
                    | 3 -> 65536L
                    | _ -> 256L
                  in
                  let rec within = function
                    | [] -> true
                    | [ last ] -> last < limit
                    | value :: rest -> value <= 255L && within rest
                  in
                  within values
        in
        (* WHATWG IPv6 parser: eight 1-4 hex pieces, one "::"
           compression standing for at least one piece, and an
           optional dotted-quad tail (four decimal parts, each
           0-255 with no leading zero) counting as two pieces.
           A charset check alone accepted [::ffff:256.0.0.1],
           [1:2:3:4:5:6:7:8:9], [12345::], [1::2::3] and zone
           ids, all of which URL.parse rejects. *)
        let ipv6_ok text =
          let n = String.length text in
          let is_hex c =
            (c >= '0' && c <= '9')
            || (c >= 'a' && c <= 'f')
            || (c >= 'A' && c <= 'F')
          in
          let ipv4_tail start =
            let parts = String.split_on_char '.' (String.sub text start (n - start)) in
            List.length parts = 4
            && List.for_all
                 (fun part ->
                   part <> ""
                   && String.length part <= 3
                   && String.for_all (fun c -> c >= '0' && c <= '9') part
                   && (String.length part = 1 || part.[0] <> '0')
                   && int_of_string part <= 255)
                 parts
          in
          let rec pieces pos count compress =
            if pos >= n then
              if compress then count <= 7 else count = 8
            else
              let start = pos in
              let rec hex_run i =
                if i < n && is_hex text.[i] then hex_run (i + 1) else i
              in
              let stop = hex_run pos in
              if stop = start || stop - start > 4 then false
              else if stop < n && text.[stop] = '.' then
                ipv4_tail start
                && (if compress then count + 2 <= 7 else count + 2 = 8)
              else if stop = n then
                if compress then count + 1 <= 7 else count + 1 = 8
              else if text.[stop] <> ':' then false
              else if stop + 1 < n && text.[stop + 1] = ':' then
                (not compress)
                && (if stop + 2 = n then count + 1 <= 7
                    else pieces (stop + 2) (count + 1) true)
              else if stop + 1 = n then false
              else pieces (stop + 1) (count + 1) compress
          in
          if n = 0 then false
          else if text.[0] = ':' then
            n >= 2 && text.[1] = ':'
            && (n = 2 || pieces 2 0 true)
          else pieces 0 0 false
        in
        let host_ok =
          hostname <> ""
          && hostname <> "[]"
          && (if hostname.[0] = '[' then
                (* nothing but an optional :port may follow the
                   closing bracket ([::1]junk:80 is no host) *)
                let close = String.length hostname - 1 in
                String.length hostname >= 3
                && hostname.[close] = ']'
                && ipv6_ok (String.sub hostname 1 (close - 1))
                &&
                let rest =
                  String.sub host (close + 1)
                    (String.length host - close - 1)
                in
                rest = ""
                || (rest.[0] = ':'
                   && String.for_all
                        (fun c -> c >= '0' && c <= '9')
                        (String.sub rest 1 (String.length rest - 1)))
              else
                (not
                   (String.exists
                      (fun c ->
                        Char.code c <= 0x20 || Char.code c = 0x7f
                        || String.contains "^|<> {} \"`[]\\" c)
                      hostname))
                &&
                let rec percent i =
                  if i >= String.length hostname then true
                  else if hostname.[i] = '%' then
                    i + 2 < String.length hostname
                    && (let hex c =
                          (c >= '0' && c <= '9')
                          || (c >= 'a' && c <= 'f')
                          || (c >= 'A' && c <= 'F')
                        in
                        hex hostname.[i + 1] && hex hostname.[i + 2])
                    && percent (i + 3)
                  else percent (i + 1)
                in
                percent 0 && domain_ok)
        in
        (* a space in the userinfo is fine (URL.parse
           percent-encodes it, and the summary collapse turns a
           tab there into a space before this runs); a space in
           the host or port already fails host_ok/port_ok *)
        if host = "" || not port_ok || not host_ok then None
        else
          let head =
            match String.rindex_opt authority '@' with
            | Some at ->
                String.sub trimmed 0 scheme_len ^ "\u{2026}@"
                ^ String.sub authority (at + 1)
                    (String.length authority - at - 1)
            | None -> String.sub trimmed 0 (scheme_len + authority_len)
          in
          Some
            {
              url_head = head;
              url_rest =
                String.sub rest_all authority_len
                  (String.length rest_all - authority_len);
            }

(* Grapheme cluster segmentation: UAX #29 as Intl.Segmenter
   (granularity "grapheme") applies it, for the property ranges
   terminal text carries: GB1-GB5 (CR/LF/control), GB6-GB8 (Hangul
   Jamo), GB9/GB9a/GB9b (Extend, ZWJ, SpacingMark, Prepend),
   GB9c (Indic conjunct, virama-linked), GB11 (emoji ZWJ sequence),
   GB12/GB13 (regional indicator pairs). Extended_Pictographic and
   Indic_Conjunct_Break use the common ranges, not full tables. *)

(* Range tables are module-level sorted arrays searched by
   bisection: building the literal list on every call made
   [string_width] allocate hundreds of pairs per codepoint
   (54ms for one 257-byte line), which froze the TUI. *)
let in_ranges cp ranges =
  let lo = ref 0 and hi = ref (Array.length ranges - 1) in
  let found = ref false in
  while (not !found) && !lo <= !hi do
    let mid = (!lo + !hi) / 2 in
    let a, b = ranges.(mid) in
    if cp < a then hi := mid - 1
    else if cp > b then lo := mid + 1
    else found := true
  done;
  !found

let extend_ranges =
  [|
      (0x300, 0x36F);
      (0x483, 0x489);
      (0x591, 0x5BD);
      (0x5BF, 0x5BF);
      (0x5C1, 0x5C2);
      (0x5C4, 0x5C7);
      (0x610, 0x61A);
      (0x64B, 0x65F);
      (0x670, 0x670);
      (0x6D6, 0x6DC);
      (0x6DF, 0x6E4);
      (0x6E7, 0x6E8);
      (0x6EA, 0x6ED);
      (0x711, 0x711);
      (0x730, 0x74A);
      (0x7A6, 0x7B0);
      (0x7EB, 0x7F3);
      (0x816, 0x819);
      (0x81B, 0x823);
      (0x825, 0x827);
      (0x829, 0x82D);
      (0x859, 0x85B);
      (0x8D3, 0x902);
      (0x93A, 0x93A);
      (0x93C, 0x93C);
      (0x941, 0x948);
      (0x94D, 0x94D);
      (0x951, 0x957);
      (0x962, 0x963);
      (0x981, 0x981);
      (0x9BC, 0x9BC);
      (0x9C1, 0x9C4);
      (0x9CD, 0x9CD);
      (0x9E2, 0x9E3);
      (0xA01, 0xA02);
      (0xA3C, 0xA3C);
      (0xA41, 0xA42);
      (0xA47, 0xA48);
      (0xA4B, 0xA4D);
      (0xA51, 0xA51);
      (0xA70, 0xA71);
      (0xA75, 0xA75);
      (0xA81, 0xA82);
      (0xABC, 0xABC);
      (0xAC1, 0xAC5);
      (0xAC7, 0xAC8);
      (0xACD, 0xACD);
      (0xAE2, 0xAE3);
      (0xB01, 0xB01);
      (0xB3C, 0xB3C);
      (0xB3F, 0xB3F);
      (0xB41, 0xB44);
      (0xB4D, 0xB4D);
      (0xB56, 0xB56);
      (0xB62, 0xB63);
      (0xB82, 0xB82);
      (0xBC0, 0xBC0);
      (0xBCD, 0xBCD);
      (0xC00, 0xC00);
      (0xC3E, 0xC40);
      (0xC46, 0xC48);
      (0xC4A, 0xC4D);
      (0xC55, 0xC56);
      (0xC62, 0xC63);
      (0xC81, 0xC81);
      (0xCBC, 0xCBC);
      (0xCBF, 0xCBF);
      (0xCC6, 0xCC6);
      (0xCCC, 0xCCD);
      (0xCE2, 0xCE3);
      (0xD01, 0xD01);
      (0xD41, 0xD44);
      (0xD4D, 0xD4D);
      (0xD62, 0xD63);
      (0xDCA, 0xDCA);
      (0xDD2, 0xDD4);
      (0xDD6, 0xDD6);
      (0xE31, 0xE31);
      (0xE34, 0xE3A);
      (0xE47, 0xE4E);
      (0xEB1, 0xEB1);
      (0xEB4, 0xEB9);
      (0xEBB, 0xEBC);
      (0xEC8, 0xECD);
      (0xF18, 0xF19);
      (0xF35, 0xF35);
      (0xF37, 0xF37);
      (0xF39, 0xF39);
      (0xF71, 0xF7E);
      (0xF80, 0xF84);
      (0xF86, 0xF87);
      (0xF8D, 0xF97);
      (0xF99, 0xFBC);
      (0xFC6, 0xFC6);
      (0x102D, 0x1030);
      (0x1032, 0x1037);
      (0x1039, 0x103A);
      (0x103D, 0x103E);
      (0x1058, 0x1059);
      (0x105E, 0x1060);
      (0x1071, 0x1074);
      (0x1082, 0x1082);
      (0x1085, 0x1086);
      (0x108D, 0x108D);
      (0x109D, 0x109D);
      (0x1160, 0x11FF);
      (0x135D, 0x135F);
      (0x1712, 0x1714);
      (0x1732, 0x1734);
      (0x1752, 0x1753);
      (0x1772, 0x1773);
      (0x17B4, 0x17B5);
      (0x17B7, 0x17BD);
      (0x17C6, 0x17C6);
      (0x17C9, 0x17D3);
      (0x17DD, 0x17DD);
      (0x180B, 0x180E);
      (0x18A9, 0x18A9);
      (0x1920, 0x1922);
      (0x1927, 0x1928);
      (0x1932, 0x1932);
      (0x1939, 0x193B);
      (0x1A17, 0x1A18);
      (0x1A1B, 0x1A1B);
      (0x1A56, 0x1A56);
      (0x1A58, 0x1A5E);
      (0x1A60, 0x1A60);
      (0x1A62, 0x1A62);
      (0x1A65, 0x1A6C);
      (0x1A73, 0x1A7C);
      (0x1A7F, 0x1A7F);
      (0x1AB0, 0x1ABE);
      (0x1B00, 0x1B03);
      (0x1B34, 0x1B34);
      (0x1B36, 0x1B3A);
      (0x1B3C, 0x1B3C);
      (0x1B42, 0x1B42);
      (0x1B6B, 0x1B73);
      (0x1B80, 0x1B81);
      (0x1BA2, 0x1BA5);
      (0x1BA8, 0x1BA9);
      (0x1BAB, 0x1BAD);
      (0x1BE6, 0x1BE6);
      (0x1BE8, 0x1BE9);
      (0x1BED, 0x1BED);
      (0x1BEF, 0x1BF1);
      (0x1C2C, 0x1C33);
      (0x1C36, 0x1C37);
      (0x1CD0, 0x1CD2);
      (0x1CD4, 0x1CE0);
      (0x1CE2, 0x1CE8);
      (0x1CED, 0x1CED);
      (0x1CF4, 0x1CF4);
      (0x1CF8, 0x1CF9);
      (0x1DC0, 0x1DF5);
      (0x1DFC, 0x1DFF);
      (0x200C, 0x200C);
      (0x20D0, 0x20F0);
      (0x2CEF, 0x2CF1);
      (0x2D7F, 0x2D7F);
      (0x2DE0, 0x2DFF);
      (0x302A, 0x302F);
      (0x3099, 0x309A);
      (0xA66F, 0xA672);
      (0xA674, 0xA67D);
      (0xA69E, 0xA69F);
      (0xA6F0, 0xA6F1);
      (0xA802, 0xA802);
      (0xA806, 0xA806);
      (0xA80B, 0xA80B);
      (0xA825, 0xA826);
      (0xA8C4, 0xA8C4);
      (0xA8E0, 0xA8F1);
      (0xA926, 0xA92D);
      (0xA947, 0xA951);
      (0xA980, 0xA982);
      (0xA9B3, 0xA9B3);
      (0xA9B6, 0xA9B9);
      (0xA9BC, 0xA9BC);
      (0xA9E5, 0xA9E5);
      (0xAA29, 0xAA2E);
      (0xAA31, 0xAA32);
      (0xAA35, 0xAA36);
      (0xAA43, 0xAA43);
      (0xAA4C, 0xAA4C);
      (0xAA7C, 0xAA7C);
      (0xAAB0, 0xAAB0);
      (0xAAB2, 0xAAB4);
      (0xAAB7, 0xAAB8);
      (0xAABE, 0xAABF);
      (0xAAC1, 0xAAC1);
      (0xAAEC, 0xAAED);
      (0xAAF6, 0xAAF6);
      (0xABE5, 0xABE5);
      (0xABE8, 0xABE8);
      (0xABED, 0xABED);
      (0xFB1E, 0xFB1E);
      (0xFE00, 0xFE0F);
      (0xFE20, 0xFE2F);
      (0x101FD, 0x101FD);
      (0x102E0, 0x102E0);
      (0x10376, 0x1037A);
      (0x10A01, 0x10A03);
      (0x10A05, 0x10A06);
      (0x10A0C, 0x10A0F);
      (0x10A38, 0x10A3A);
      (0x10A3F, 0x10A3F);
      (0x10AE5, 0x10AE6);
      (0x11001, 0x11001);
      (0x11038, 0x11046);
      (0x11070, 0x11070);
      (0x11073, 0x11074);
      (0x1107F, 0x11081);
      (0x110B3, 0x110B6);
      (0x110B9, 0x110BA);
      (0x11100, 0x11102);
      (0x11127, 0x1112B);
      (0x1112D, 0x11134);
      (0x11173, 0x11173);
      (0x11180, 0x11181);
      (0x111B6, 0x111BE);
      (0x111CA, 0x111CC);
      (0x1122F, 0x11231);
      (0x11234, 0x11234);
      (0x11236, 0x11237);
      (0x112DF, 0x112DF);
      (0x112E3, 0x112EA);
      (0x11300, 0x11301);
      (0x1133C, 0x1133C);
      (0x11340, 0x11340);
      (0x11366, 0x1136C);
      (0x11370, 0x11374);
      (0x11438, 0x1143F);
      (0x11442, 0x11444);
      (0x11446, 0x11446);
      (0x114B3, 0x114B8);
      (0x114BA, 0x114BA);
      (0x114BF, 0x114C0);
      (0x114C2, 0x114C3);
      (0x115B2, 0x115B5);
      (0x115BC, 0x115BD);
      (0x115BF, 0x115C0);
      (0x115DC, 0x115DD);
      (0x11633, 0x1163A);
      (0x1163D, 0x1163D);
      (0x1163F, 0x11640);
      (0x116AB, 0x116AB);
      (0x116AD, 0x116AD);
      (0x116B0, 0x116B5);
      (0x116B7, 0x116B7);
      (0x1171D, 0x1171F);
      (0x11722, 0x11725);
      (0x11727, 0x1172B);
      (0x11A01, 0x11A0A);
      (0x11A33, 0x11A38);
      (0x11A3B, 0x11A3E);
      (0x11A47, 0x11A47);
      (0x11A51, 0x11A56);
      (0x11A59, 0x11A5B);
      (0x11A8A, 0x11A96);
      (0x11A98, 0x11A99);
      (0x11C30, 0x11C36);
      (0x11C38, 0x11C3D);
      (0x11C3F, 0x11C3F);
      (0x11C92, 0x11CA7);
      (0x11CAA, 0x11CB0);
      (0x11CB2, 0x11CB3);
      (0x11CB5, 0x11CB6);
      (0x16AF0, 0x16AF4);
      (0x16B30, 0x16B36);
      (0x16F4F, 0x16F4F);
      (0x16F8F, 0x16F92);
      (0x16FE4, 0x16FE4);
      (0x1BC9D, 0x1BC9E);
      (0x1D167, 0x1D169);
      (0x1D17B, 0x1D182);
      (0x1D185, 0x1D18B);
      (0x1D1AA, 0x1D1AD);
      (0x1D242, 0x1D244);
      (0x1DA00, 0x1DA36);
      (0x1DA3B, 0x1DA6C);
      (0x1DA75, 0x1DA75);
      (0x1DA84, 0x1DA84);
      (0x1DA9B, 0x1DA9F);
      (0x1DAA1, 0x1DAAF);
      (0x1E8D0, 0x1E8D6);
      (0xE0100, 0xE01EF);
    |]

let is_extend cp = in_ranges cp extend_ranges
  || (cp >= 0x1F3FB && cp <= 0x1F3FF)

let spacing_mark_ranges =
  [|
      (0x903, 0x903);
      (0x93B, 0x93B);
      (0x93E, 0x940);
      (0x949, 0x94C);
      (0x94E, 0x94F);
      (0x982, 0x983);
      (0x9BE, 0x9C0);
      (0x9C7, 0x9C8);
      (0x9CB, 0x9CC);
      (0x9D7, 0x9D7);
      (0xA03, 0xA03);
      (0xA3E, 0xA40);
      (0xA83, 0xA83);
      (0xABE, 0xAC0);
      (0xAC9, 0xAC9);
      (0xACB, 0xACC);
      (0xB02, 0xB03);
      (0xB3E, 0xB3E);
      (0xB40, 0xB40);
      (0xB47, 0xB48);
      (0xB4B, 0xB4C);
      (0xB57, 0xB57);
      (0xBBE, 0xBBF);
      (0xBC1, 0xBC2);
      (0xBC6, 0xBC8);
      (0xBCA, 0xBCC);
      (0xBD7, 0xBD7);
      (0xC01, 0xC03);
      (0xC41, 0xC44);
      (0xC82, 0xC83);
      (0xCBE, 0xCBE);
      (0xCC0, 0xCC4);
      (0xCC7, 0xCC8);
      (0xCCA, 0xCCB);
      (0xCD5, 0xCD6);
      (0xD02, 0xD03);
      (0xD3E, 0xD40);
      (0xD46, 0xD48);
      (0xD4A, 0xD4C);
      (0xD57, 0xD57);
      (0xD82, 0xD82);
      (0xDCA, 0xDCA);
      (0xDCF, 0xDD1);
      (0xDD8, 0xDDF);
      (0xDF2, 0xDF3);
      (0xE32, 0xE33);
      (0xE45, 0xE46);
      (0xEB2, 0xEB3);
      (0xEC5, 0xEC6);
      (0xF3E, 0xF3E);
      (0xF3F, 0xF3F);
      (0xF7F, 0xF7F);
      (0x102B, 0x102C);
      (0x1031, 0x1031);
      (0x1038, 0x1038);
      (0x103B, 0x103C);
      (0x1056, 0x1057);
      (0x1062, 0x1064);
      (0x1067, 0x106D);
      (0x1083, 0x1084);
      (0x1087, 0x108C);
      (0x108F, 0x108F);
      (0x109A, 0x109C);
      (0x17B6, 0x17B6);
      (0x17BE, 0x17C5);
      (0x17C7, 0x17C8);
      (0x1923, 0x1926);
      (0x1929, 0x192B);
      (0x1930, 0x1931);
      (0x1933, 0x1938);
      (0x19B0, 0x19C0);
      (0x19C8, 0x19C9);
      (0x1A19, 0x1A1A);
      (0x1A55, 0x1A55);
      (0x1A57, 0x1A57);
      (0x1A61, 0x1A61);
      (0x1A63, 0x1A64);
      (0x1A6D, 0x1A72);
      (0x1B04, 0x1B04);
      (0x1B35, 0x1B35);
      (0x1B3B, 0x1B3B);
      (0x1B3D, 0x1B41);
      (0x1B43, 0x1B44);
      (0x1B82, 0x1B82);
      (0x1BA1, 0x1BA1);
      (0x1BA6, 0x1BA7);
      (0x1BAA, 0x1BAA);
      (0x1BE7, 0x1BE7);
      (0x1BEA, 0x1BEC);
      (0x1BEE, 0x1BEE);
      (0x1BF2, 0x1BF3);
      (0x1C24, 0x1C2B);
      (0x1C34, 0x1C35);
      (0x1CE1, 0x1CE1);
      (0x1CF7, 0x1CF7);
      (0x302E, 0x302F);
      (0xA788, 0xA788);
      (0xA823, 0xA824);
      (0xA827, 0xA827);
      (0xA880, 0xA881);
      (0xA8B4, 0xA8C3);
      (0xA952, 0xA953);
      (0xA983, 0xA983);
      (0xA9B4, 0xA9B5);
      (0xA9BA, 0xA9BB);
      (0xA9BE, 0xA9C0);
      (0xA9E6, 0xA9E6);
      (0xAA2F, 0xAA30);
      (0xAA33, 0xAA34);
      (0xAA40, 0xAA42);
      (0xAA7B, 0xAA7B);
      (0xAAB1, 0xAAB1);
      (0xAAB5, 0xAAB6);
      (0xAAB9, 0xAABD);
      (0xAAC0, 0xAAC0);
      (0xAAC2, 0xAAC2);
      (0xAADB, 0xAADD);
      (0xABE3, 0xABE4);
      (0xABE6, 0xABE7);
      (0xABE9, 0xABEA);
      (0xABEC, 0xABEC);
      (0x11003, 0x11003);
      (0x11082, 0x11082);
      (0x110B0, 0x110B2);
      (0x110B7, 0x110B8);
      (0x11103, 0x11103);
      (0x11182, 0x11182);
      (0x111B3, 0x111B5);
      (0x111BF, 0x111C0);
      (0x111C2, 0x111C3);
      (0x111C9, 0x111C9);
      (0x111CE, 0x111CF);
      (0x1122C, 0x1122E);
      (0x11232, 0x11233);
      (0x11235, 0x11235);
      (0x112E0, 0x112E2);
      (0x11302, 0x11303);
      (0x1133D, 0x1133E);
      (0x1133F, 0x1133F);
      (0x11341, 0x11348);
      (0x1134B, 0x1134C);
      (0x11357, 0x11357);
      (0x1135D, 0x11361);
      (0x11435, 0x11437);
      (0x11440, 0x11441);
      (0x11445, 0x11445);
      (0x114B1, 0x114B2);
      (0x114B9, 0x114B9);
      (0x114BB, 0x114BE);
      (0x114C1, 0x114C1);
      (0x115AF, 0x115B1);
      (0x115B8, 0x115BB);
      (0x115BE, 0x115BE);
      (0x115C1, 0x115DB);
      (0x11630, 0x11632);
      (0x1163B, 0x1163C);
      (0x1163E, 0x1163E);
      (0x11643, 0x11643);
      (0x1164D, 0x1164D);
      (0x116B6, 0x116B6);
      (0x11700, 0x11701);
      (0x11704, 0x11704);
      (0x11720, 0x11721);
      (0x11726, 0x11726);
      (0x11A0B, 0x11A32);
      (0x11A39, 0x11A3A);
      (0x11A3F, 0x11A46);
      (0x11A48, 0x11A4A);
      (0x11A57, 0x11A58);
      (0x11A5C, 0x11A83);
      (0x11A86, 0x11A89);
      (0x11A97, 0x11A97);
      (0x11C2C, 0x11C2F);
      (0x11C3E, 0x11C3E);
      (0x11C40, 0x11C45);
      (0x11C50, 0x11C6C);
      (0x11C92, 0x11C92);
      (0x16B35, 0x16B35);
      (0x16F51, 0x16F7E);
      (0x16F93, 0x16F9F);
      (0x16FE3, 0x16FE3);
      (0x1BC9F, 0x1BC9F);
      (0x1D165, 0x1D166);
      (0x1D16D, 0x1D172);
    |]

let is_spacing_mark cp = in_ranges cp spacing_mark_ranges

let prepend_ranges =
  [|
      (0x600, 0x605);
      (0x6DD, 0x6DD);
      (0x70F, 0x70F);
      (0x890, 0x891);
      (0x8E2, 0x8E2);
      (0xD4E, 0xD4E);
      (0x10A06, 0x10A0B);
      (0x10A15, 0x10A15);
      (0x10A38, 0x10A3A);
      (0x10A3F, 0x10A3F);
      (0x10AE5, 0x10AE6);
      (0x110BD, 0x110BD);
      (0x110CD, 0x110CD);
      (0x111C0, 0x111C0);
      (0x111C2, 0x111C5);
      (0x111C9, 0x111C9);
      (0x111D0, 0x111D0);
      (0x1BCA0, 0x1BCA3);
      (0x1D173, 0x1D17A);
    |]

let is_prepend cp = in_ranges cp prepend_ranges

let is_control cp =
  (cp < 0x20 && cp <> 0x0D && cp <> 0x0A)
  || (cp >= 0x7F && cp <= 0x9F)
  || cp = 0xAD || cp = 0x61C || cp = 0x180E
  || cp = 0x200B || (cp >= 0x200E && cp <= 0x200F)
  || (cp >= 0x202A && cp <= 0x202E)
  || (cp >= 0x2060 && cp <= 0x2064)
  || (cp >= 0x2066 && cp <= 0x206F)
  || cp = 0xFEFF || (cp >= 0xFFF0 && cp <= 0xFFFB)

let extended_pictographic_ranges =
  [|
      (0xA9, 0xA9);
      (0xAE, 0xAE);
      (0x203C, 0x203C);
      (0x2049, 0x2049);
      (0x2122, 0x2122);
      (0x2139, 0x2139);
      (0x2194, 0x2199);
      (0x21A9, 0x21AA);
      (0x231A, 0x231B);
      (0x2328, 0x2328);
      (0x2388, 0x2388);
      (0x23CF, 0x23CF);
      (0x23E9, 0x23F3);
      (0x23F8, 0x23FA);
      (0x24C2, 0x24C2);
      (0x25AA, 0x25AB);
      (0x25B6, 0x25B6);
      (0x25C0, 0x25C0);
      (0x25FB, 0x25FE);
      (0x2600, 0x27BF);
      (0x2934, 0x2935);
      (0x2B05, 0x2B07);
      (0x2B1B, 0x2B1C);
      (0x2B50, 0x2B50);
      (0x2B55, 0x2B55);
      (0x3030, 0x3030);
      (0x303D, 0x303D);
      (0x3297, 0x3297);
      (0x3299, 0x3299);
      (0x1F000, 0x1FAFF);
    |]

let is_extended_pictographic cp = in_ranges cp extended_pictographic_ranges

let is_virama cp =
  List.mem cp
    [
      0x94D; 0x9CD; 0xA4D; 0xACD; 0xB4D; 0xBCD; 0xC4D; 0xCCD; 0xD4D;
      0xDCA; 0x1039; 0x17D1; 0x17D3; 0x1B45; 0xA98B; 0xA9C0; 0xAAF6;
      0xEB9; 0xEBA; 0x110B9; 0x11133; 0x111C0; 0x11241; 0x11722;
      0x11A47; 0x11C3F; 0x16AF5;
    ]

type jamo = L | V | T | LV | LVT | Other

(* UAX #29 Grapheme_Cluster_Break jamo classes, as Intl.Segmenter
   (util/locale.ts graphemes) reads them: V is U+1160..U+11A7 and
   T starts at U+11A8 -- a V range running to U+11FF swallowed
   every T, so GB8 (LVT|T x T) never fired for the main block
   and an LVT syllable split from its trailing T jamo. *)
let jamo_class cp =
  if (cp >= 0x1100 && cp <= 0x115F) || (cp >= 0xA960 && cp <= 0xA97C)
  then L
  else if (cp >= 0x1160 && cp <= 0x11A7) || (cp >= 0xD7B0 && cp <= 0xD7C6)
  then V
  else if (cp >= 0x11A8 && cp <= 0x11FF) || (cp >= 0xD7FB && cp <= 0xD7FF)
  then T
  else if cp >= 0xAC00 && cp <= 0xD7A3 then
    if (cp - 0xAC00) mod 28 = 0 then LV else LVT
  else Other

let graphemes s =
  let cps = Array.of_list (codepoints s) in
  let ri_run_before i =
    let rec go j count =
      if j < 0 then count
      else
        let cp = fst cps.(j) in
        if cp >= 0x1F1E6 && cp <= 0x1F1FF then go (j - 1) (count + 1)
        else count
    in
    go (i - 1) 0
  in
  (* GB11: Extended_Pictographic Extend* ZWJ x Extended_Pictographic *)
  let emoji_zwj_before i =
    (* cps.(i-1) is ZWJ; scan back over Extend for a pictograph *)
    let rec go j =
      if j < 0 then false
      else
        let cp = fst cps.(j) in
        if is_extend cp then go (j - 1)
        else is_extended_pictographic cp
    in
    i >= 2 && fst cps.(i - 1) = 0x200D && go (i - 2)
  in
  let break_before i =
    if i = 0 then true
    else begin
      let prev = fst cps.(i - 1) and cp = fst cps.(i) in
      if prev = 0x0D && cp = 0x0A then false (* GB3 *)
      else if prev = 0x0D || prev = 0x0A || is_control prev then true
      else if cp = 0x0D || cp = 0x0A || is_control cp then true
      else begin
        match (jamo_class prev, jamo_class cp) with
        | L, (L | V | LV | LVT) -> false
        | (LV | V), (V | T) -> false
        | (LVT | T), T -> false
        | _ ->
            if is_extend cp || cp = 0x200D then false (* GB9 *)
            else if is_spacing_mark cp then false (* GB9a *)
            else if is_prepend prev then false (* GB9b *)
            else if
              (* GB9c: Indic consonant [Extend|Link]* Link x consonant *)
              is_virama prev
              || (is_extend prev && i >= 2 && is_virama (fst cps.(i - 2)))
            then false
            else if emoji_zwj_before i && is_extended_pictographic cp
            then false (* GB11 *)
            else if
              cp >= 0x1F1E6 && cp <= 0x1F1FF
              && prev >= 0x1F1E6 && prev <= 0x1F1FF
              && ri_run_before i mod 2 = 1
            then false (* GB12/GB13 *)
            else true
      end
    end
  in
  let clusters = ref [] in
  let current = Buffer.create 8 in
  Array.iteri
    (fun i (_, text) ->
      if break_before i && Buffer.length current > 0 then begin
        clusters := Buffer.contents current :: !clusters;
        Buffer.clear current
      end;
      Buffer.add_string current text)
    cps;
  if Buffer.length current > 0 then
    clusters := Buffer.contents current :: !clusters;
  List.rev !clusters

(* Terminal cell width, string-width 7 / Bun.stringWidth semantics
   (util/string-width): ANSI escapes stripped, control and combining
   count 0, East Asian Wide/Fullwidth and emoji presentation count
   2, text-presentation emoji count 1 unless VS16/keycap/ZWJ joins
   them, regional indicator pair counts 2, ambiguous counts 1. *)
let wide_ranges =
  [|
      (0x1100, 0x115F);
      (0x231A, 0x231B);
      (0x2329, 0x232A);
      (0x23E9, 0x23EC);
      (0x23F0, 0x23F0);
      (0x23F3, 0x23F3);
      (0x25FD, 0x25FE);
      (0x2614, 0x2615);
      (0x2648, 0x2653);
      (0x267F, 0x267F);
      (0x2693, 0x2693);
      (0x26A1, 0x26A1);
      (0x26AA, 0x26AB);
      (0x26BD, 0x26BE);
      (0x26C4, 0x26C5);
      (0x26CE, 0x26CE);
      (0x26D4, 0x26D4);
      (0x26EA, 0x26EA);
      (0x26F2, 0x26F3);
      (0x26F5, 0x26F5);
      (0x26FA, 0x26FA);
      (0x26FD, 0x26FD);
      (0x2705, 0x2705);
      (0x270A, 0x270B);
      (0x2728, 0x2728);
      (0x274C, 0x274C);
      (0x274E, 0x274E);
      (0x2753, 0x2755);
      (0x2757, 0x2757);
      (0x2795, 0x2797);
      (0x27B0, 0x27B0);
      (0x27BF, 0x27BF);
      (0x2B1B, 0x2B1C);
      (0x2B50, 0x2B50);
      (0x2B55, 0x2B55);
      (0x2E80, 0x303E);
      (0x3041, 0x33FF);
      (0x3400, 0x4DBF);
      (0x4E00, 0x9FFF);
      (0xA000, 0xA4CF);
      (0xAC00, 0xD7A3);
      (0xF900, 0xFAFF);
      (0xFE10, 0xFE19);
      (0xFE30, 0xFE52);
      (0xFE54, 0xFE66);
      (0xFE68, 0xFE6B);
      (0xFF00, 0xFF60);
      (0xFFE0, 0xFFE6);
      (0x16FE0, 0x16FE4);
      (0x17000, 0x187F7);
      (0x18800, 0x18CD5);
      (0x18D00, 0x18D08);
      (0x1AFF0, 0x1AFF3);
      (0x1AFF5, 0x1AFFB);
      (0x1AFFD, 0x1AFFE);
      (0x1B000, 0x1B152);
      (0x1B164, 0x1B167);
      (0x1B170, 0x1B2FB);
      (0x1F004, 0x1F004);
      (0x1F0CF, 0x1F0CF);
      (0x1F18E, 0x1F18E);
      (0x1F191, 0x1F19A);
      (0x1F200, 0x1F202);
      (0x1F210, 0x1F23B);
      (0x1F240, 0x1F248);
      (0x1F250, 0x1F251);
      (0x1F260, 0x1F265);
      (0x1F300, 0x1F320);
      (0x1F32D, 0x1F335);
      (0x1F337, 0x1F37C);
      (0x1F37E, 0x1F393);
      (0x1F3A0, 0x1F3CA);
      (0x1F3CF, 0x1F3D3);
      (0x1F3E0, 0x1F3F0);
      (0x1F3F4, 0x1F3F4);
      (0x1F3F8, 0x1F43E);
      (0x1F440, 0x1F440);
      (0x1F442, 0x1F4FC);
      (0x1F4FF, 0x1F53D);
      (0x1F54B, 0x1F54E);
      (0x1F550, 0x1F567);
      (0x1F57A, 0x1F57A);
      (0x1F595, 0x1F596);
      (0x1F5A4, 0x1F5A4);
      (0x1F5FB, 0x1F64F);
      (0x1F680, 0x1F6C5);
      (0x1F6CC, 0x1F6CC);
      (0x1F6D0, 0x1F6D2);
      (0x1F6D5, 0x1F6D7);
      (0x1F6DC, 0x1F6DF);
      (0x1F6EB, 0x1F6EC);
      (0x1F6F4, 0x1F6FC);
      (0x1F7E0, 0x1F7EB);
      (0x1F7F0, 0x1F7F0);
      (0x1F90C, 0x1F93A);
      (0x1F93C, 0x1F945);
      (0x1F947, 0x1F9FF);
      (0x1FA70, 0x1FA74);
      (0x1FA78, 0x1FA7C);
      (0x1FA80, 0x1FA86);
      (0x1FA90, 0x1FAAC);
      (0x1FAB0, 0x1FABA);
      (0x1FAC0, 0x1FAC5);
      (0x1FAD0, 0x1FAD9);
      (0x1FAE0, 0x1FAE7);
      (0x1FAF0, 0x1FAF6);
      (0x20000, 0x2FFFD);
      (0x30000, 0x3FFFD);
    |]

let is_wide cp = in_ranges cp wide_ranges

let cp_width cp =
  (* fast paths: no extend below 0x300, no wide below 0x1100;
     the common CJK block is wide without a table search *)
  if cp < 0x300 then if cp = 0 || is_control cp then 0 else 1
  else if cp >= 0x4E00 && cp <= 0x9FFF then 2
  else if cp = 0x200D || cp = 0x200C || is_control cp then 0
  else if is_extend cp then 0
  else if cp >= 0x1160 && cp <= 0x11FF then 0 (* Hangul Jungseong/Jongseong *)
  else if is_wide cp then 2
  else if cp = 0x29C9 then 2
    (* U+29C9 copy glyph: terminals render it wide; width 1
       clipped its right half in the footer *)
  else 1

let grapheme_width g =
  let cps = List.map fst (codepoints g) in
  let has cp = List.mem cp cps in
  if has 0x200D then 2
  else if has 0x20E3 then 2 (* keycap *)
  else if has 0xFE0F then
    (* VS16: emoji presentation, unless the base is plain text *)
    if List.exists is_extended_pictographic cps then 2
    else List.fold_left (fun a cp -> a + cp_width cp) 0 cps
  else if
    List.exists (fun cp -> cp >= 0x1F1E6 && cp <= 0x1F1FF) cps
  then 2 (* regional indicator flag *)
  else List.fold_left (fun a cp -> a + cp_width cp) 0 cps

(* strip-ansi (ansi-regex) as the transcript applies it to tool
   output and error text, matched exactly as the regex does:
   ESC or the C1 CSI (U+009B), intermediates []()#;? (greedy,
   backtracking), then either the BEL alternative -- an optional
   semicolon-params or alnum/semicolon-params group and a
   BEL -- or digit/;/: params and a final in
   [\dA-PR-TZcf-nq-uy=><~].  A bare escape (no [ or ]
   intermediate) keeps the single-final reading par392
   established -- ESC ) 0, ESC 7 and ESC # 8 strip without
   eating the next letter, as the Rust frontend's strip does
   -- while CSI/OSC forms follow the regex exactly.  So a
   charset designate (ESC ( B), keypad mode (ESC = / ESC >),
   save/restore cursor
   (ESC 7 / ESC 8), reset (ESC c) and an OSC title/hyperlink
   ending in BEL all strip, while sequences the regex cannot
   finish stay as typed: a cursor-style ESC [ 1 SP q strips
   only ESC [ 1, a soft reset ESC [ ! p stays whole, a
   private ESC [ > 4 ; 2 m strips only ESC [ > (the params
   stay), an OSC title with a space or an ST terminator
   strips only the prefix the regex reaches, and a bare ESC
   with no final (end of text, ESC Q, ESC \,
   a lone ESC [).  Returns the index just past the sequence at
   [i], or [None] when [i] starts none. *)
(* Helpers at top level, allocation-free: ansi_escape_end runs
   for every escape in every rendered line via string_width;
   per-call closures and a group-copying BEL check made home
   frames ~3x the 0.1.187 cost (komodo SA keys_steady). *)
let ansi_alnum c =
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9')

let ansi_param_char c =
  ansi_alnum c
  ||
  match c with
  | '-' | '/' | '#' | '&' | '.' | ':' | '=' | '?' | '%' | '@'
  | '~' | '_' ->
      true
  | _ -> false

let ansi_final c =
  (c >= '0' && c <= '9')
  || (c >= 'A' && c <= 'P')
  || (c >= 'R' && c <= 'T')
  || c = 'Z'
  || (c >= 'c' && c <= 'n')
  || (c >= 'q' && c <= 'u')
  || c = 'y' || c = '=' || c = '>' || c = '<' || c = '~'

(* The BEL alternative at [pos]: the group must consume exactly
   up to the first BEL, and its charset excludes BEL, so scan
   the group charset and check what follows. The scan restricts
   [pos, stop) to param_char/';', so the segment checks reduce
   to: a leading-';' group needs no empty segment (no ";;", no
   trailing ';'), otherwise the first segment is all alnum. *)
let rec ansi_bel_scan s n j =
  if j < n && (ansi_param_char s.[j] || s.[j] = ';') then
    ansi_bel_scan s n (j + 1)
  else j

let rec ansi_bel_no_empty s stop j =
  j + 1 >= stop
  || (not (s.[j] = ';' && s.[j + 1] = ';')
      && ansi_bel_no_empty s stop (j + 1))

let rec ansi_bel_first_alnum s stop j =
  j >= stop || s.[j] = ';'
  || (ansi_alnum s.[j] && ansi_bel_first_alnum s stop (j + 1))

let ansi_bel_match s n pos =
  let stop = ansi_bel_scan s n pos in
  if stop >= n || s.[stop] <> '\007' then None
  else if pos = stop then Some (stop + 1)
  else
    let valid =
      if s.[pos] = ';' then
        s.[stop - 1] <> ';' && ansi_bel_no_empty s stop pos
      else ansi_bel_first_alnum s stop pos
    in
    if valid then Some (stop + 1) else None

(* The params/final alternative at [pos]: params are a digit-led
   run of digits, ';' and ':' (or empty), taken as long as
   possible while still leaving a final. *)
let rec ansi_params_scan s n j =
  if
    j < n
    && (let c = s.[j] in
        (c >= '0' && c <= '9') || c = ';' || c = ':')
  then ansi_params_scan s n (j + 1)
  else j

let rec ansi_params_try s n pos len =
  if len < 0 then None
  else if
    (len = 0 || (pos < n && s.[pos] >= '0' && s.[pos] <= '9'))
    && pos + len < n && ansi_final s.[pos + len]
  then Some (pos + len + 1)
  else ansi_params_try s n pos (len - 1)

let ansi_params_match s n pos =
  ansi_params_try s n pos (ansi_params_scan s n pos - pos)

let rec ansi_attempt s n base csi_or_osc count =
  if count < 0 then None
  else
    match ansi_bel_match s n (base + count) with
    | Some _ as found -> found
    | None -> (
        match
          if csi_or_osc then ansi_params_match s n (base + count)
          else if base + count < n && ansi_final s.[base + count]
          then Some (base + count + 1)
          else None
        with
        | Some _ as found -> found
        | None -> ansi_attempt s n base csi_or_osc (count - 1))

let rec ansi_intermediates s n base count =
  if
    base + count < n
    &&
    (match s.[base + count] with
     | '[' | ']' | '(' | ')' | '#' | ';' | '?' -> true
     | _ -> false)
  then ansi_intermediates s n base (count + 1)
  else count

let ansi_escape_end s i =
  let n = String.length s in
  let start_len =
    if i < n && s.[i] = '\027' then 1
    else if
      i + 1 < n && Char.code s.[i] = 0xC2 && Char.code s.[i + 1] = 0x9B
    then 2
    else 0
  in
  if start_len = 0 then None
  else
    let base = i + start_len in
    let csi_or_osc =
      start_len = 2
      || (base < n && (s.[base] = '[' || s.[base] = ']'))
    in
    ansi_attempt s n base csi_or_osc
      (ansi_intermediates s n base 0)

let strip_ansi s =
  let buf = Buffer.create (String.length s) in
  let rec go i =
    if i < String.length s then
      match ansi_escape_end s i with
      | Some after -> go after
      | None ->
          Buffer.add_char buf s.[i];
          go (i + 1)
  in
  go 0;
  Buffer.contents buf

let string_width s =
  (* Fast scan: without ZWJ/keycap/VS16/regional-indicator
     clusters, grapheme width is exactly the sum of codepoint
     widths, so no cluster strings need allocating. ANSI CSI/OSC
     sequences are skipped inline (strip_ansi semantics). The
     rare special clusters fall back to the grapheme path.
     Imperative loop: the recursive version allocated a closure
     per escape/ASCII run, and string_width runs over every
     rendered line several times per frame. *)
  let n = String.length s in
  let i = ref 0 in
  let acc = ref 0 in
  let special = ref false in
  while !i < n && not !special do
    let c = Char.code s.[!i] in
    match
      if
        c = 0x1B
        || (c = 0xC2 && !i + 1 < n && Char.code s.[!i + 1] = 0x9B)
      then ansi_escape_end s !i
      else None
    with
    | Some after -> i := after
    | None ->
        if c < 0x80 then begin
      (* ASCII: cp_width is 1 except NUL/other C0 (bar CR/LF)
         and DEL, which are 0; a lone ESC is a control too. *)
      if
        not
          (c = 0 || c = 0x7F
          || (c < 0x20 && c <> 0x0D && c <> 0x0A))
      then incr acc;
      incr i
    end
    else begin
      let cp, step = decode s !i in
      if
        cp = 0x200D || cp = 0x20E3 || cp = 0xFE0F
        || (cp >= 0x1F1E6 && cp <= 0x1F1FF)
      then special := true
      else begin
        acc := !acc + cp_width cp;
        i := !i + step
      end
    end
  done;
  if !special then
    List.fold_left (fun a g -> a + grapheme_width g) 0
      (graphemes (strip_ansi s))
  else !acc

(* --- util/locale.ts --- *)

let titlecase s =
  let buf = Buffer.create (String.length s) in
  let word = ref false in
  String.iter
    (fun c ->
      let is_word =
        (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c = '_'
      in
      Buffer.add_char buf
        (if is_word && not !word then Char.uppercase_ascii c else c);
      word := is_word)
    s;
  Buffer.contents buf

(* JS Number.prototype.toFixed(1): rounds the exact binary value
   to one fraction digit, an exact tie away from zero
   ((1.25).toFixed(1) = "1.3"), where printf %.1f rounds to even
   ("1.2"). Detecting the tie by scaling in double is wrong: the
   product abs num *. 10. itself rounds to an exact .5 for many
   non-tie doubles ending in decimal 5 (0.05 is above its tie,
   2.05 below, both scale to an exact .5), which bumped printf's
   already-correct digit a second time ("0.2" / "2.1", and
   locale_number 1050 printed "1.2K" for "1.1K"). Below 2^52 the
   scaled rounding is exact Int64 arithmetic on the mantissa
   (m * 10 fits Int64, shifted by the exponent with a
   half-expand remainder, as in Tui_message.locale_int); at and
   above 2^52 the value is already an integer and %.1f prints
   its exact digits. The sign is num < 0 alone, so -0 prints
   "0.0" while a negative rounding to zero prints "-0.0". *)
let js_to_fixed_1 num =
  (* JS toFixed: NaN/Infinity keep their names, and |num| >= 1e21
     falls back to Number::toString (exponential), not %f digits *)
  if Float.is_nan num then "NaN"
  else if num = Float.infinity then "Infinity"
  else if num = Float.neg_infinity then "-Infinity"
  else if abs_float num >= 1e21 then Json.js_number_text num
  else
    let magnitude = abs_float num in
    if magnitude >= 4503599627370496. (* 2^52 *) then
      Printf.sprintf "%.1f" num
    else
      let scaled =
        if magnitude = 0. then 0L
        else
          let mantissa, exponent = Float.frexp magnitude in
          let scaled_mantissa =
            Int64.mul
              (Int64.of_float (mantissa *. 9007199254740992.))
              10L
          in
          let shift = 53 - exponent in
          if shift >= 64 then 0L
          else
            let quotient =
              Int64.shift_right_logical scaled_mantissa shift
            in
            let remainder =
              Int64.sub scaled_mantissa
                (Int64.shift_left quotient shift)
            in
            let half = Int64.shift_left 1L (shift - 1) in
            if remainder >= half then Int64.succ quotient else quotient
      in
      Printf.sprintf "%s%Ld.%Ld"
        (if num < 0. then "-" else "")
        (Int64.div scaled 10L) (Int64.rem scaled 10L)

(* util/locale.ts number: below 1000 it is num.toString() verbatim
   (fractions, small exponentials, negative magnitudes and NaN
   included), not an OCaml int/float rendering *)
let locale_number num =
  if Float.is_nan num then "NaN"
  else if num >= 999950. then js_to_fixed_1 (num /. 1000000.) ^ "M"
  else if num >= 1000. then js_to_fixed_1 (num /. 1000.) ^ "K"
  else Json.js_number_text num

(* Truncate to [width] visible cells. Render lines carry ANSI
   SGR sequences (one per styled segment, e.g. each knight-rider
   spinner cell); those bytes are zero-width and must pass
   through untouched. The grapheme walk this replaces counted
   escape parameters as visible cells, so truncating a styled
   line cut it after a few cells -- at a point that moved with
   the byte length of the current frame's colors -- and could
   split an escape sequence in half. Anything composed after
   the truncated line (prompt footer slot inline, the sidebar
   path cell) then jumped left/right every animation frame.
   A cut inside a styled segment appends a reset so following
   text does not inherit the segment's colors. *)
let take_width s width =
  if width <= 0 then ""
  else if string_width s <= width then s
  else begin
    let n = String.length s in
    let buf = Buffer.create (min n (width * 4 + 32)) in
    let used = ref 0 in
    let saw_escape = ref false in
    let stopped = ref false in
    let i = ref 0 in
    while not !stopped && !i < n do
      if s.[!i] = '\027' && !i + 1 < n && s.[!i + 1] = '[' then begin
        (* CSI: copy through the final byte *)
        let j = ref (!i + 2) in
        while
          !j < n
          && not (Char.code s.[!j] >= 0x40 && Char.code s.[!j] <= 0x7E)
        do
          incr j
        done;
        let stop = min n (!j + 1) in
        Buffer.add_substring buf s !i (stop - !i);
        saw_escape := true;
        i := stop
      end
      else if s.[!i] = '\027' && !i + 1 < n && s.[!i + 1] = ']' then begin
        (* OSC: copy through BEL or ST *)
        let j = ref (!i + 2) in
        while
          !j < n && s.[!j] <> '\007'
          && not (s.[!j] = '\027' && !j + 1 < n && s.[!j + 1] = '\\')
        do
          incr j
        done;
        let stop =
          if !j < n && s.[!j] = '\027' then min n (!j + 2)
          else min n (!j + 1)
        in
        Buffer.add_substring buf s !i (stop - !i);
        saw_escape := true;
        i := stop
      end
      else begin
        (* plain run up to the next escape: grapheme by grapheme *)
        let j = ref !i in
        while !j < n && s.[!j] <> '\027' do
          incr j
        done;
        let run = String.sub s !i (!j - !i) in
        let rec go = function
          | [] -> ()
          | g :: rest ->
              let next = string_width g in
              if !used + next > width then stopped := true
              else begin
                Buffer.add_string buf g;
                used := !used + next;
                go rest
              end
        in
        go (graphemes run);
        i := !j
      end
    done;
    if !saw_escape then Buffer.add_string buf "\027[0m";
    Buffer.contents buf
  end

(* ui/file-path.tsx truncateFilePath: segment-aware compaction
   keeping root + ellipsis + as many trailing segments as fit
   (the sidebar footer path, maxWidth 38); a plain right
   truncate hid the basename ("/mnt/.../packages/c"). *)
let take_end_width s width =
  if width <= 0 then ""
  else if string_width s <= width then s
  else
    let rec go gs used acc =
      match gs with
      | [] -> String.concat "" acc
      | g :: rest ->
          let next = string_width g in
          if used + next > width then String.concat "" acc
          else go rest (used + next) (g :: acc)
    in
    go (List.rev (graphemes s)) 0 []

let truncate_basename value max_width =
  if string_width value <= max_width then value
  else if max_width <= 1 then take_width "…" max_width
  else
    let dot =
      match String.rindex_opt value '.' with
      | Some i when i > 0 -> Some i
      | _ -> None
    in
    let extension =
      match dot with
      | Some i -> String.sub value i (String.length value - i)
      | None -> ""
    in
    let extension_width = string_width extension in
    if extension_width >= max_width then
      "…" ^ take_end_width extension (max_width - 1)
    else
      let stem =
        match dot with
        | Some i -> String.sub value 0 i
        | None -> value
      in
      take_width stem (max_width - extension_width - 1)
      ^ "…" ^ extension

let truncate_file_path value max_width =
  if max_width <= 0 then ""
  else if string_width value <= max_width then value
  else begin
    let len = String.length value in
    let is_sep c = c = '/' || c = '\\' in
    let drive =
      if
        len >= 3
        && ((value.[0] >= 'A' && value.[0] <= 'Z')
           || (value.[0] >= 'a' && value.[0] <= 'z'))
        && value.[1] = ':' && is_sep value.[2]
      then Some (String.sub value 0 2, String.make 1 value.[2])
      else None
    in
    let unc =
      (* ui/file-path.tsx unc regex: the pair is \\\\ or //, never
         mixed; the root separator normalizes to the pair's kind
         (// -> /, \\\\ -> \\), whatever separator follows the host *)
      if len >= 2 && is_sep value.[0] && value.[1] = value.[0] then begin
        let rest = String.sub value 2 (len - 2) in
        match String.index_opt rest '/' , String.index_opt rest '\\' with
        | None, None -> None
        | _ ->
            let sep_at =
              let a = Option.value (String.index_opt rest '/') ~default:max_int in
              let b = Option.value (String.index_opt rest '\\') ~default:max_int in
              min a b
            in
            let host = String.sub rest 0 sep_at in
            let after =
              String.sub rest (sep_at + 1) (String.length rest - sep_at - 1)
            in
            let share_end =
              let a = Option.value (String.index_opt after '/') ~default:max_int in
              let b = Option.value (String.index_opt after '\\') ~default:max_int in
              min a b
            in
            if host = "" || share_end = 0 then None
            else
              let share =
                if share_end = max_int then after
                else String.sub after 0 share_end
              in
              if share = "" then None
              else
                Some
                  ( String.sub value 0 2,
                    host,
                    (if value.[0] = '/' then "/" else "\\"),
                    share )
      end
      else None
    in
    let windows =
      drive <> None || unc <> None
      || (not (String.contains value '/') && String.contains value '\\')
    in
    let separator =
      match drive with
      | Some (_, sep) -> sep
      | None -> (
          match unc with
          | Some (prefix, _, _, _) when prefix = "//" -> "/"
          | _ -> if windows then "\\" else "/")
    in
    let root, source =
      match drive with
      | Some (d, sep) ->
          (d ^ sep, String.sub value 3 (len - 3))
      | None -> (
          match unc with
          | Some (prefix, host, sep, share) ->
              let root = prefix ^ host ^ sep ^ share ^ sep in
              let consumed = min len (String.length root) in
              (root, String.sub value consumed (len - consumed))
          | None ->
              if len > 0 && value.[0] = '/' then
                ("/", String.sub value 1 (len - 1))
              else ("", value))
    in
    let segments =
      String.split_on_char separator.[0] source
      |> (if windows then
            List.concat_map (String.split_on_char
                               (if separator = "/" then '\\' else '/'))
          else fun xs -> xs)
      |> List.filter (fun s -> s <> "")
    in
    let basename =
      match List.rev segments with
      | last :: _ -> last
      | [] -> value
    in
    if List.length segments < 2 then begin
      let root_width = string_width root in
      if root_width >= max_width then take_width root max_width
      else root ^ truncate_basename basename (max_width - root_width)
    end
    else begin
      let prefix = root ^ "…" ^ separator in
      let basename_width = max_width - string_width prefix in
      if basename_width <= 0 then take_width prefix max_width
      else
        let compact = truncate_basename basename basename_width in
        if compact <> basename then prefix ^ compact
        else begin
          let separator_width = string_width separator in
          let selected = ref [ basename ] in
          let width = ref (string_width (prefix ^ basename)) in
          let rec go = function
            | [] -> ()
            | segment :: rest ->
                let next = string_width segment + separator_width in
                if !width + next > max_width then begin
                  let available = max_width - !width - separator_width in
                  if available > 1 then
                    selected :=
                      (take_width segment (available - 1) ^ "…")
                      :: !selected
                end
                else begin
                  selected := segment :: !selected;
                  width := !width + next;
                  go rest
                end
          in
          go (List.rev (List.filteri
                          (fun i _ -> i < List.length segments - 1)
                          segments));
          prefix ^ String.concat separator !selected
        end
    end
  end

(* Soft-wrap [text] into visual rows of at most [width] cells,
   textarea style: break at the last space that fits, hard-break
   over-long words (URLs) by grapheme, preserve explicit
   newlines. Returns (start, stop) byte ranges into [text];
   [stop] excludes the newline, a break space stays at the end
   of its row so ranges are contiguous and cursor mapping is
   exact. Wide (CJK) graphemes count 2 cells. *)
let wrap_rows_uncached width text =
  let width = max 1 width in
  let n = String.length text in
  let rows = ref [] in
  let emit start stop = rows := (start, stop) :: !rows in
  let wrap_line ls le =
    let gs =
      let rec go pos acc = function
        | [] -> List.rev acc
        | g :: rest -> go (pos + String.length g) ((pos, g) :: acc) rest
      in
      go ls [] (graphemes (String.sub text ls (le - ls)))
    in
    let row_start = ref ls in
    let row_w = ref 0 in
    let last_break = ref ls in
    let rec process = function
      | [] -> emit !row_start le
      | (pos, g) :: rest ->
          let w = grapheme_width g in
          if !row_w + w > width && pos > !row_start then
            if !last_break > !row_start && !last_break <= pos then begin
              emit !row_start !last_break;
              row_start := !last_break;
              row_w :=
                string_width (String.sub text !row_start (pos - !row_start));
              last_break := !row_start;
              process ((pos, g) :: rest)
            end
            else begin
              emit !row_start pos;
              row_start := pos;
              row_w := 0;
              last_break := pos;
              process ((pos, g) :: rest)
            end
          else begin
            row_w := !row_w + w;
            if g = " " then last_break := pos + 1;
            process rest
          end
    in
    process gs
  in
  let rec lines ls =
    if ls > n then ()
    else
      let le =
        match String.index_from_opt text ls '\n' with
        | Some i -> i
        | None -> n
      in
      wrap_line ls le;
      if le < n then lines (le + 1)
  in
  lines 0;
  List.rev !rows

(* One-entry memo: height accounting, render and cursor each
   re-wrap the whole composer text several times per frame.
   With paste_full a 500-line draft made every frame pay
   grapheme segmentation of the full text repeatedly
   (paste black-screen class). The draft string object is
   shared across frames until the next edit, so physical
   equality hits; equal-but-copied text still beats
   re-segmenting. *)
let wrap_rows_cache : (int * string * (int * int) list) option ref =
  ref None

let wrap_rows width text =
  let width = max 1 width in
  match !wrap_rows_cache with
  | Some (w, t, rows) when w = width && (t == text || t = text) -> rows
  | _ ->
      let rows = wrap_rows_uncached width text in
      if String.length text <= 4_000_000 then
        wrap_rows_cache := Some (width, text, rows);
      rows

(* Visual (row, col) of byte [cursor] under [wrap_rows]. A cursor
   at a soft-wrap boundary sits at the start of the next row; at
   end of text on an exactly-full row it stays at that row's end
   (col = width), as in the textarea. *)
let wrap_cursor width text cursor =
  let width = max 1 width in
  let cursor = max 0 (min cursor (String.length text)) in
  let rows = wrap_rows width text in
  let rec find index = function
    | [] -> (0, 0)
    | (start, stop) :: rest ->
        let next_start =
          match rest with (s, _) :: _ -> s | [] -> String.length text + 1
        in
        if cursor < next_start || rest = [] then
          let col =
            string_width
              (String.sub text start (min cursor stop - start))
          in
          (index, col)
        else find (index + 1) rest
  in
  find 0 rows

let truncate_width s width =
  if width <= 0 then ""
  else if string_width s <= width then s
  else if width = 1 then "…"
  else take_width s (width - 1) ^ "…"

(* util/locale.ts truncateMiddle: JS string length/slice count
   UTF-16 code units, so an astral character counts 2 and a
   combining mark counts its own unit -- grapheme counting kept
   a 30-emoji filename whole under a 35 budget the original
   truncates. Slices stay code-point aligned (a split surrogate
   pair drops, as in Goal.take_units). *)
let truncate_middle s max_length =
  let chars = codepoints s in
  let units cp = if cp >= 0x10000 then 2 else 1 in
  let len = List.fold_left (fun acc (cp, _) -> acc + units cp) 0 chars in
  if max_length <= 0 then ""
  else if len <= max_length then s
  else
    let keep_start = (max_length - 1 + 1) / 2 in
    let keep_end = (max_length - 1) / 2 in
    let take budget =
      let rec go used acc = function
        | [] -> List.rev acc
        | (cp, text) :: rest ->
            if used + units cp > budget then List.rev acc
            else go (used + units cp) (text :: acc) rest
      in
      String.concat "" (go 0 [] chars)
    in
    if keep_end <= 0 then take keep_start ^ "…"
    else
      let drop = len - keep_end in
      let rec skip used = function
        | [] -> []
        | (cp, text) :: rest ->
            if used >= drop then text :: List.map snd rest
            else skip (used + units cp) rest
      in
      take keep_start ^ "…" ^ String.concat "" (skip 0 chars)

(* --- util/path-format.ts --- *)

let windows_path s =
  (String.length s >= 3
   && ((s.[0] >= 'A' && s.[0] <= 'Z') || (s.[0] >= 'a' && s.[0] <= 'z'))
   && s.[1] = ':' && (s.[2] = '\\' || s.[2] = '/'))
  || starts_with "\\\\" s

(* Split on [sep], resolving "." and ".." lexically (path.resolve /
   path.relative semantics for the shapes the tests exercise). *)
let normalize_segments ~windows segments =
  let rec go acc = function
    | [] -> List.rev acc
    | ("" | ".") :: rest -> go acc rest
    | ".." :: rest -> (
        match acc with
        | _ :: tail -> go tail rest
        | [] -> go [] rest)
    | seg :: rest -> go (seg :: acc) rest
  in
  let _ = windows in
  go [] segments

let split_path ~windows s =
  let sep = if windows then '\\' else '/' in
  let s = if windows then replace_all ~pattern:"/" ~with_:"\\" s else s in
  String.split_on_char sep s

let join_path ~windows segments =
  String.concat (if windows then "\\" else "/") segments

(* Absolute form: root prefix + normalized segments. A Windows
   UNC path keeps its \\server\share root (path.win32), so the
   absolute form round-trips instead of collapsing to one
   backslash. *)
let absolute_parts ~windows s =
  if windows then
    if starts_with "\\\\" s || starts_with "//" s then
      match
        split_path ~windows s |> List.filter (fun part -> part <> "")
      with
      | server :: share :: rest ->
          ( "\\\\" ^ server ^ "\\" ^ share,
            normalize_segments ~windows rest )
      | [ server ] -> ("\\\\" ^ server, [])
      | [] -> ("\\\\", [])
    else
      let drive =
        if String.length s >= 2 && s.[1] = ':' then String.sub s 0 2
        else ""
      in
      let rest =
        if drive = "" then s
        else String.sub s 2 (String.length s - 2)
      in
      (drive, normalize_segments ~windows (split_path ~windows rest))
  else ("", normalize_segments ~windows (split_path ~windows s))

let is_absolute ~windows s =
  if windows then
    windows_path s || starts_with "\\" s || starts_with "/" s
  else starts_with "/" s

let resolve_path ~windows ~base input =
  let root, base_segments = absolute_parts ~windows base in
  if windows && (starts_with "\\" input || starts_with "/" input)
     && not (starts_with "\\\\" input || starts_with "//" input)
  then
    (* path.win32.resolve: a root-relative input takes the
       base's drive/UNC root *)
    (root, normalize_segments ~windows (split_path ~windows input))
  else if is_absolute ~windows input then absolute_parts ~windows input
  else if
    windows && String.length input >= 2 && input.[1] = ':'
    && String.lowercase_ascii (String.sub input 0 2)
       = String.lowercase_ascii root
  then
    (* drive-relative on the base drive resolves under the base *)
    ( root,
      normalize_segments ~windows
        (base_segments
         @ split_path ~windows
             (String.sub input 2 (String.length input - 2))) )
  else
    ( root,
      normalize_segments ~windows
        (base_segments @ split_path ~windows input) )

(* path.win32.relative compares segments case-insensitively;
   the surviving tail keeps the target's own casing. *)
let relative_segments ~windows from_segments to_segments =
  let equal x y =
    if windows then
      String.lowercase_ascii x = String.lowercase_ascii y
    else x = y
  in
  let rec common a b =
    match (a, b) with
    | x :: xs, y :: ys when equal x y -> common xs ys
    | _ -> (a, b)
  in
  let from_rest, to_rest = common from_segments to_segments in
  List.map (fun _ -> "..") from_rest @ to_rest

let same_root ~windows a b =
  if windows then
    String.lowercase_ascii a = String.lowercase_ascii b
  else a = b

let abbreviate_home ~home input =
  if home = "" then input
  else
    let windows = windows_path home in
    let home_root, home_segments = absolute_parts ~windows home in
    let input_root, input_segments = absolute_parts ~windows input in
    let input_root =
      if
        windows && input_root = ""
        && (starts_with "\\" input || starts_with "/" input)
      then home_root
      else input_root
    in
    if not (same_root ~windows home_root input_root) then input
    else
      let relative =
        relative_segments ~windows home_segments input_segments
      in
      match relative with
      | [] -> "~"
      | ".." :: _ -> input
      | _ -> "~/" ^ String.concat "/" relative

let format_path ?home ?(forward_slashes = false) ~base input =
  match input with
  | None | Some "" -> ""
  | Some input ->
      let windows = windows_path base in
      if (not windows) && windows_path input then
        if forward_slashes then replace_all ~pattern:"\\" ~with_:"/" input
        else input
      else
        let root, absolute = resolve_path ~windows ~base input in
        let base_root, base_segments = absolute_parts ~windows base in
        let relative =
          relative_segments ~windows base_segments absolute
        in
        let absolute_string =
          if windows then root ^ "\\" ^ join_path ~windows absolute
          else "/" ^ join_path ~windows absolute
        in
        (* path.win32.relative across drives/UNC roots returns
           the absolute target, which formatPath then abbreviates
           or shows whole -- never a bare relative tail *)
        let formatted =
          if windows && not (same_root ~windows root base_root) then
            match home with
            | Some home -> abbreviate_home ~home absolute_string
            | None -> absolute_string
          else
            match relative with
            | [] -> "."
            | ".." :: _ -> (
                match home with
                | Some home -> abbreviate_home ~home absolute_string
                | None -> absolute_string)
            | _ -> join_path ~windows relative
        in
        if forward_slashes then
          replace_all ~pattern:"\\" ~with_:"/" formatted
        else formatted

(* --- util/filetype.ts (extension table transcribed) --- *)

let language_extensions =
  [
    (".abap", "abap"); (".bat", "bat"); (".bib", "bibtex");
    (".bibtex", "bibtex"); (".clj", "clojure"); (".cljs", "clojure");
    (".cljc", "clojure"); (".edn", "clojure");
    (".coffee", "coffeescript"); (".c", "c"); (".cpp", "cpp");
    (".cxx", "cpp"); (".cc", "cpp"); (".c++", "cpp"); (".cppm", "cpp");
    (".ccm", "cpp"); (".cxxm", "cpp"); (".c++m", "cpp");
    (".ixx", "cpp"); (".cs", "csharp"); (".csx", "csharp");
    (".css", "css"); (".d", "d"); (".pas", "pascal");
    (".pascal", "pascal"); (".diff", "diff"); (".patch", "diff");
    (".dart", "dart"); (".dockerfile", "dockerfile");
    (".ex", "elixir"); (".exs", "elixir"); (".erl", "erlang");
    (".ets", "typescript"); (".hrl", "erlang"); (".fs", "fsharp");
    (".fsi", "fsharp"); (".fsx", "fsharp"); (".fsscript", "fsharp");
    (".gitcommit", "git-commit"); (".gitrebase", "git-rebase");
    (".go", "go"); (".groovy", "groovy"); (".gleam", "gleam");
    (".hbs", "handlebars"); (".handlebars", "handlebars");
    (".hs", "haskell"); (".lhs", "haskell"); (".html", "html");
    (".htm", "html"); (".ini", "ini"); (".java", "java");
    (".jl", "julia"); (".js", "javascript"); (".kt", "kotlin");
    (".kts", "kotlin"); (".jsx", "javascriptreact"); (".json", "json");
    (".tex", "latex"); (".latex", "latex"); (".less", "less");
    (".lua", "lua"); (".makefile", "makefile");
    ("makefile", "makefile"); (".md", "markdown");
    (".markdown", "markdown"); (".m", "objective-c");
    (".mm", "objective-cpp"); (".pl", "perl"); (".pm", "perl");
    (".pm6", "perl6"); (".php", "php"); (".ps1", "powershell");
    (".psm1", "powershell"); (".pug", "jade"); (".jade", "jade");
    (".py", "python"); (".r", "r"); (".cshtml", "razor");
    (".razor", "razor"); (".rb", "ruby"); (".rake", "ruby");
    (".gemspec", "ruby"); (".ru", "ruby"); (".erb", "erb");
    (".html.erb", "erb"); (".js.erb", "erb"); (".css.erb", "erb");
    (".json.erb", "erb"); (".rs", "rust"); (".scss", "scss");
    (".sass", "sass"); (".scala", "scala"); (".shader", "shaderlab");
    (".sh", "bash"); (".bash", "bash"); (".zsh", "bash");
    (".ksh", "bash"); (".sql", "sql"); (".svelte", "svelte");
    (".swift", "swift"); (".ts", "typescript");
    (".tsx", "typescriptreact"); (".mts", "typescript");
    (".cts", "typescript"); (".mtsx", "typescriptreact");
    (".ctsx", "typescriptreact"); (".xml", "xml"); (".xsl", "xsl");
    (".yaml", "yaml"); (".yml", "yaml"); (".mjs", "javascript");
    (".cjs", "javascript"); (".vue", "vue"); (".zig", "zig");
    (".zon", "zig"); (".astro", "astro"); (".ml", "ocaml");
    (".mli", "ocaml"); (".tf", "terraform");
    (".tfvars", "terraform-vars"); (".hcl", "hcl"); (".nix", "nix");
    (".typ", "typst"); (".typc", "typst");
  ]

let filetype ?(windows = Platform.is_windows) = function
  | None | Some "" -> Some "none"
  | Some input ->
      (* Node path.extname: trailing separators are ignored, the
         extension is the last dot of the basename and what
         follows, and it is "" when the basename has no dot or
         its only dot leads (".ml", "makefile") -- so the table's
         bare "makefile" entry only fires for "x.makefile".
         util/filetype.ts imports node:path, whose extname is
         platform-flavoured: on Windows a backslash is also a
         separator, so "C:\\a\\b.ml\\" has extname ".ml" and
         "C:\\a.ml\\b" has none, where the POSIX reading kept
         the whole string as the basename. *)
      let separator c = c = '/' || (windows && c = '\\') in
      let trimmed =
        let rec go i =
          if i > 0 && separator input.[i - 1] then go (i - 1) else i
        in
        String.sub input 0 (go (String.length input))
      in
      let base =
        let rec rindex i =
          if i < 0 then None
          else if separator trimmed.[i] then Some i
          else rindex (i - 1)
        in
        match rindex (String.length trimmed - 1) with
        | Some i ->
            String.sub trimmed (i + 1) (String.length trimmed - i - 1)
        | None -> trimmed
      in
      let ext =
        match String.rindex_opt base '.' with
        | Some i when i > 0 ->
            String.sub base i (String.length base - i)
        | _ -> ""
      in
      (match List.assoc_opt ext language_extensions with
       | Some ("typescriptreact" | "javascriptreact" | "javascript") ->
           Some "typescript"
       | other -> other)

(* --- util/marquee.ts --- *)

let marquee_gap = " · "
let marquee_cycle_width value = string_width (value ^ marquee_gap)
let marquee_overflows value width = string_width value > width

type marquee_part = { value : string; separator : bool }

let marquee_text_parts value width offset =
  if width <= 0 then []
  else if string_width value <= width || offset <= 0 then
    List.map
      (fun value -> { value; separator = false })
      (graphemes (take_width value width))
  else
    let loop =
      List.map (fun value -> { value; separator = false }) (graphemes value)
      @ List.map
          (fun value -> { value; separator = value = "·" })
          (graphemes marquee_gap)
    in
    let cursor = offset mod marquee_cycle_width value in
    let parts = loop @ loop in
    let start =
      let rec go index width = function
        | [] -> index
        | part :: rest ->
            if width >= cursor then index
            else go (index + 1) (width + string_width part.value) rest
      in
      go 0 0 parts
    in
    let rec visible count used = function
      | [] -> count
      | part :: rest ->
          let next = string_width part.value in
          if used + next > width then count
          else visible (count + 1) (used + next) rest
    in
    let rest = List.filteri (fun i _ -> i >= start) parts in
    let count = visible 0 0 rest in
    List.filteri (fun i _ -> i < count) rest

let marquee_text value width offset =
  String.concat ""
    (List.map (fun part -> part.value) (marquee_text_parts value width offset))

(* --- util/connected-provider.ts --- *)

let has_connected_provider ~integration_connection_counts ~provider_ids
    ~models =
  List.exists (fun count -> count > 0) integration_connection_counts
  || List.exists
       (fun (provider_id, status) ->
         provider_id <> "opencode" && status <> Some "deprecated"
         && List.mem provider_id provider_ids)
       models

(* --- util/model.ts --- *)

type model_ref = {
  provider_id : string;
  model_id : string;
  variant : string option;
}

let parse_model value =
  match String.split_on_char '/' value with
  | [] -> { provider_id = ""; model_id = ""; variant = None }
  | provider_id :: rest ->
      { provider_id; model_id = String.concat "/" rest; variant = None }

let format_model_ref model =
  String.concat "/"
    (model.provider_id :: model.model_id
    :: (match model.variant with Some v -> [ v ] | None -> []))

let switch_label ?models ?previous model =
  match previous with
  | Some prev
    when prev.provider_id = model.provider_id
         && prev.model_id = model.model_id ->
      "Switched variant to " ^ Option.value model.variant ~default:"default"
  | _ -> (
      let display =
        match models with
        | None -> None
        | Some models ->
            List.find_map
              (fun (provider_id, id, name) ->
                if provider_id = model.provider_id && id = model.model_id
                then Some name
                else None)
              models
      in
      match display with
      | None -> "Switched model to " ^ format_model_ref model
      | Some name ->
          let variant =
            match model.variant with
            | Some v when v <> "default" && v <> "" -> " (" ^ v ^ ")"
            | _ -> ""
          in
          "Switched model to " ^ name ^ variant)

(* --- util/session.ts --- *)

type session_node = { id : string; parent_id : string option }

let session_family sessions session_id =
  (* sessionFamily byID is a Map: a duplicate id's last row wins *)
  let by_id id =
    List.fold_left
      (fun acc s -> if s.id = id then Some s else acc)
      None sessions
  in
  match by_id session_id with
  | None -> []
  | Some current ->
      (* sessionFamily: an empty parentID is falsy, so it neither
         links a child to a session whose id is "" nor walks up *)
      let children parent_id =
        if parent_id = "" then []
        else List.filter (fun s -> s.parent_id = Some parent_id) sessions
      in
      let rec root session =
        match session.parent_id with
        | Some parent when parent <> "" -> (
            match by_id parent with
            | Some parent -> root parent
            | None -> session)
        | _ -> session
      in
      let rec walk parent_id ancestors =
        let group = children parent_id in
        let total = List.length group in
        List.concat
          (List.mapi
             (fun index session ->
               let last = index = total - 1 in
               let prefix =
                 match ancestors with
                 | [] -> ""
                 | _ :: rest ->
                     String.concat ""
                       (List.map
                          (fun ancestor -> if ancestor then "   " else "│  ")
                          rest)
                     ^ if last then "└─ " else "├─ "
               in
               (session, prefix) :: walk session.id (ancestors @ [ last ]))
             group)
      in
      walk (root current).id []

type job = {
  kind : string;
  job_id : string;
  session_id : string;
  child_session_id : string option;
  title : string option;
}

let owned_jobs jobs session_id parent_id =
  List.filter
    (fun job ->
      let start =
        if job.kind = "subagent" then job.child_session_id
        else Some job.session_id
      in
      let rec go seen current =
        match current with
        (* ownedJobs while (current): an empty id ends the walk *)
        | None | Some "" -> false
        | Some current ->
            if current = session_id then true
            else if List.mem current seen then false
            else
              let next =
                match parent_id current with
                | Some _ as parent -> parent
                | None ->
                    if
                      job.kind = "subagent"
                      && Some current = job.child_session_id
                    then Some job.session_id
                    else None
              in
              go (current :: seen) next
      in
      go [] start)
    jobs

(* [codes] are the completed execute-tool code inputs whose metadata
   jobID matches, in message order (scriptLabel takes the last). *)
let script_label codes job =
  let line =
    match List.rev codes with
    | [] -> None
    | code :: _ ->
        String.split_on_char '\n' code
        (* scriptLabel item.trim() is JS whitespace, not ASCII *)
        |> List.map trim_js
        |> List.find_opt (fun item -> item <> "")
  in
  match line with
  | Some line -> line
  | None -> Option.value job.title ~default:"Script"

(* util/session-turn.ts cacheHitPercent (2.6.4): prompt cache hit
   ratio cache.read / (input + cache.read + cache.write) * 100,
   None when the step has no prompt tokens. One decimal kept
   between 99% and 100% (floor) so near-full hits stay distinct
   from 100%; otherwise rounded. Formatted as shown. *)
let cache_hit_percent ~input ~cache_read ~cache_write =
  (* locale.rs: non-finite inputs and an overflowing prompt sum
     yield None, never a rendered NaN *)
  if
    not
      (Float.is_finite input && Float.is_finite cache_read
     && Float.is_finite cache_write)
  then None
  else
  let read = max 0. cache_read in
  let write = max 0. cache_write in
  let input = max 0. input in
  let prompt = input +. read +. write in
  if (not (Float.is_finite prompt)) || prompt <= 0. then None
  else
    let raw = read /. prompt *. 100. in
    if raw >= 99. && raw < 100. then
      (* the floored value is a JS number: 99.0 interpolates as
         "99", only a real tenth keeps its decimal *)
      let value = Float.floor (raw *. 10.) /. 10. in
      Some
        (if Float.is_integer value then
           string_of_int (int_of_float value)
         else Printf.sprintf "%.1f" value)
    else Some (string_of_int (int_of_float (Float.round raw)))

(* feature-plugins/prompt/footer.tsx promptFooterLayout (2.6.4):
   progressively shed extras (cache %, subagent breakdown) before
   hiding core context/cost; shortcuts keep their place while
   they fit. [width] is terminal width - 8. Returns usage items
   and whether shortcuts show. *)
let prompt_footer_layout ~width ~core ~extras ~shortcuts =
  let available = max 0 (width - min 28 (width / 2)) in
  let shortcut_text = String.concat " \u{00b7} " shortcuts in
  let candidates =
    List.init (List.length extras + 1) (fun i ->
        let keep = List.length extras - i in
        core @ List.filteri (fun j _ -> j < keep) extras)
    |> List.filter (fun items -> items <> [])
  in
  let join items = String.concat " \u{00b7} " items in
  let rec with_shortcuts = function
    | [] -> None
    | items :: rest ->
        if
          shortcut_text <> ""
          && string_width (join items ^ " \u{00b7} " ^ shortcut_text)
             <= available
        then Some (items, true)
        else with_shortcuts rest
  in
  let rec without = function
    | [] -> None
    | items :: rest ->
        if string_width (join items) <= available then Some (items, false)
        else without rest
  in
  match with_shortcuts candidates with
  | Some result -> result
  | None -> (
      match without candidates with
      | Some result -> result
      | None ->
          if shortcut_text <> "" && string_width shortcut_text <= available
          then ([], true)
          else ([], false))

(* sidebar_context.rs grouped/money (v2.6.6): grouped rounds
   then casts to i64 (saturating, NaN to 0); money takes
   cents = round(abs * 100) as u64 (saturating, NaN to 0) with
   the sign from value < 0 alone, so -0 reads $0.00, NaN $0.00
   and an infinite or huge amount the u64::MAX cents figure,
   not the Intl glyphs the TS money used. *)
let grouped_float value =
  let rounded = Float.round value in
  let digits =
    if Float.is_nan rounded then "0"
    else if rounded >= 9223372036854775808. then "9223372036854775807"
    else if rounded <= -9223372036854775809. then "-9223372036854775808"
    else Printf.sprintf "%.0f" rounded
  in
  let sign, digits =
    if String.length digits > 0 && digits.[0] = '-' then
      ("-", String.sub digits 1 (String.length digits - 1))
    else ("", digits)
  in
  let len = String.length digits in
  let buf = Buffer.create (len + len / 3) in
  String.iteri
    (fun i c ->
      if i > 0 && (len - i) mod 3 = 0 then Buffer.add_char buf ',';
      Buffer.add_char buf c)
    digits;
  sign ^ Buffer.contents buf

let money amount =
  let sign = if amount < 0. then "-" else "" in
  let cents = Float.round (abs_float amount *. 100.) in
  let dollars, rest =
    if Float.is_nan cents then (0., 0)
    else if cents >= 18446744073709551616. then
      (* u64::MAX cents: 184467440737095516 dollars, 15 rest;
         grouped() reads the dollars back through f64 *)
      (184467440737095516., 15)
    else
      let rest = Float.rem cents 100. in
      ((cents -. rest) /. 100., int_of_float rest)
  in
  Printf.sprintf "%s$%s.%02d" sign (grouped_float dollars) rest

(* dialogs/usage.rs format_dollars: <$0.01 for a positive
   sub-cent amount; whole amounts drop the fraction ($5, not
   $5.00), otherwise two fraction digits, grouped. Not the
   Intl money above: the sign is value < 0 (so -0 reads $0),
   NaN/infinity keep the Rust {:.2} glyphs ($NaN/$inf), and
   the fraction rounds half-even on the exact double
   (0.125 -> $0.12), as Rust formatting does. *)
let format_dollars amount =
  if amount > 0. && amount < 0.01 then "<$0.01"
  else if Float.is_nan amount then "$NaN"
  else if amount = Float.infinity then "$inf"
  else if amount = Float.neg_infinity then "-$inf"
  else
    let sign = if amount < 0. then "-" else "" in
    let text =
      if Float.is_integer amount then
        Printf.sprintf "%.0f" (abs_float amount)
      else Printf.sprintf "%.2f" (abs_float amount)
    in
    let whole, cents =
      match String.index_opt text '.' with
      | Some index ->
          ( String.sub text 0 index,
            Some
              (String.sub text (index + 1)
                 (String.length text - index - 1)) )
      | None -> (text, None)
    in
    let len = String.length whole in
    let buf = Buffer.create (len + len / 3) in
    String.iteri
      (fun i c ->
        if i > 0 && (len - i) mod 3 = 0 then Buffer.add_char buf ',';
        Buffer.add_char buf c)
      whole;
    match cents with
    | Some cents -> sign ^ "$" ^ Buffer.contents buf ^ "." ^ cents
    | None -> sign ^ "$" ^ Buffer.contents buf

let format_context_usage tokens percent =
  let value = locale_number (float_of_int tokens) in
  match percent with
  | None -> value
  | Some percent -> Printf.sprintf "%s (%d%%)" value percent

(* plugins/prompt_footer.rs (2.6.6): the context indicator beside
   the prompt. A ring filled to the nearest quarter of the
   percent, the percent itself only from 80% (warning, error from
   95%), compact tokens, the session cost only when
   session.footer_cost is on and the terminal is at least 60
   wide, then the warm cache hit and the subagent spend, each
   behind a two-space gap. While the sidebar shows the numbers
   the indicator keeps only its ring. Extras shed first
   (subagent spend, cache, cost, tokens, percent+ring) to fit
   [room]. Segments carry their role for the caller to paint. *)
type footer_role = Footer_muted | Footer_warning | Footer_error

let compact_tokens tokens =
  if tokens >= 999500. then Printf.sprintf "%.1fM" (tokens /. 1000000.)
  else if tokens >= 9950. then Printf.sprintf "%.0fk" (tokens /. 1000.)
  else if tokens >= 1000. then Printf.sprintf "%.1fk" (tokens /. 1000.)
  else Printf.sprintf "%.0f" tokens

let short_money cost =
  if Float.round (cost *. 100.) < 10000. then
    Printf.sprintf "$%.2f" (Float.round (cost *. 100.) /. 100.)
  else if Float.round cost < 1000. then
    Printf.sprintf "$%.0f" (Float.round cost)
  else if Float.round (cost /. 100.) < 1000. then
    Printf.sprintf "$%.1fk" (Float.round (cost /. 100.) /. 10.)
  else Printf.sprintf "$%.0fk" (Float.round (cost /. 1000.))

let context_ring percent =
  let rings = [| "○"; "◔"; "◑"; "◕"; "●" |] in
  rings.((max 0 (min 100 percent) + 12) / 25)

(* prompt_footer.rs room(): the cells the footer leaves the
   indicator in a terminal [width] columns wide *)
let prompt_footer_room width =
  let width = max 0 (width - 8) in
  width - min 28 (width / 2)

let footer_indicator ?tokens ?percent ?cache_percent ?(cold_start = false)
    ?(cost = 0.) ?(subagent_cost = 0.) ?(show_cost = false)
    ?(sidebar_open = false) ~width ~room () =
  let allow_cost = show_cost && width >= 60 in
  let cost =
    if allow_cost && Float.is_finite cost && cost > 0. then cost else 0.
  in
  let subagent_cost =
    if allow_cost && cost > 0. && Float.is_finite subagent_cost then
      max 0. subagent_cost
    else 0.
  in
  (* detail levels, each adding to the ones before it:
     0 ring, 1 percent, 2 tokens, 3 cost, 4 cache, 5 sub *)
  let segments detail =
    let ring =
      Option.map
        (fun percent -> (context_ring percent, Footer_muted))
        percent
    in
    let lead =
      match percent with
      | Some percent when detail >= 1 && percent >= 80 ->
          Some
            ( Printf.sprintf "%d%%" percent,
              if percent >= 95 then Footer_error else Footer_warning )
      | _ -> None
    in
    let figures =
      let parts =
        List.filter_map
          (fun part -> part)
          [
            (match tokens with
             | Some tokens when detail >= 2 ->
                 Some (compact_tokens (float_of_int tokens))
             | _ -> None);
            (if detail >= 3 && cost > 0. then Some (short_money cost)
             else None);
          ]
      in
      match parts with
      | [] -> None
      | _ -> Some (String.concat " " parts, Footer_muted)
    in
    let cache =
      match cache_percent with
      | Some cached when detail >= 4 && not cold_start ->
          Some (cached ^ "% cache", Footer_muted)
      | _ -> None
    in
    let sub =
      if detail >= 5 && subagent_cost > 0. then
        Some (short_money subagent_cost ^ " sub", Footer_muted)
      else None
    in
    let push acc gap segment =
      match segment with
      | None -> acc
      | Some segment ->
          if acc = [] then [ segment ] else acc @ [ (gap, Footer_muted); segment ]
    in
    [] |> (fun acc -> push acc " " ring)
    |> (fun acc -> push acc " " lead)
    |> (fun acc -> push acc " " figures)
    |> (fun acc -> push acc "  " cache)
    |> fun acc -> push acc "  " sub
  in
  let visible segments =
    String.concat "" (List.map fst segments)
  in
  let levels = if sidebar_open then [ 0 ] else [ 5; 4; 3; 2; 1; 0 ] in
  match
    List.find_opt
      (fun detail ->
        let segments = segments detail in
        segments <> [] && string_width (visible segments) <= room)
      levels
  with
  | Some detail -> segments detail
  | None -> []

(* --- util/diff.ts splitAddedPatch --- *)

type added_patch_chunk = {
  patch : string;
  lines : string list;
  rows : int;
}

(* A JS regex ^ under the m flag matches at the start of the
   string and after every LineTerminator -- \n, \r, U+2028 and
   U+2029 -- not only after \n.  The three hunk-header regexes
   in util/diff.ts and component/patch-diff.tsx all carry m, so
   a header following a bare \r or a line/paragraph separator
   inside one \n-line still counts; splitting the patch on \n
   alone missed it.  Byte offsets of those candidate starts. *)
let js_line_starts s =
  let len = String.length s in
  let rec go i acc =
    if i >= len then List.rev acc
    else if s.[i] = '\n' || s.[i] = '\r' then go (i + 1) ((i + 1) :: acc)
    else if
      i + 2 < len
      && s.[i] = '\xe2'
      && s.[i + 1] = '\x80'
      && (s.[i + 2] = '\xa8' || s.[i + 2] = '\xa9')
    then go (i + 3) ((i + 3) :: acc)
    else go (i + 1) acc
  in
  go 0 [ 0 ]

let split_added_patch patch size =
  if size <= 0 then None
  else
  (* util/diff.ts splitAddedPatch: the first match of
     /^@@ -0,0 \+1,(\d+) @@[^\n]*\n/m decides -- a malformed
     earlier header is skipped, not fatal (cli-rs ui/diff.rs
     let the first "@@ -0,0 +1," line block a later clean one and
     accepted a leading '+' in the count; the TS TUI is the
     shipped surface, align to TS).  The count is a JS Number, so
     an overflowing count simply never equals the body length.
     [^\n]* runs to the first \n, \r included, and the prefix
     before the match is kept verbatim. *)
  let len = String.length patch in
  let header_at start =
    if
      start + 11 > len
      || String.sub patch start 11 <> "@@ -0,0 +1,"
    then None
    else
      let rec digits j =
        if j < len && patch.[j] >= '0' && patch.[j] <= '9' then
          digits (j + 1)
        else j
      in
      let stop = digits (start + 11) in
      if
        stop = start + 11
        || stop + 3 > len
        || String.sub patch stop 3 <> " @@"
      then None
      else
        match String.index_from_opt patch stop '\n' with
        | None -> None
        | Some newline ->
            Some
              ( float_of_string
                  (String.sub patch (start + 11) (stop - start - 11)),
                newline + 1 )
  in
  let rec find_header = function
    | [] -> None
    | start :: rest -> (
        match header_at start with
        | Some (count, body_start) -> Some (start, count, body_start)
        | None -> find_header rest)
  in
  match find_header (js_line_starts patch) with
  | None -> None
  | Some (header_start, count, body_start) ->
      let body =
        String.split_on_char '\n'
          (String.sub patch body_start (len - body_start))
      in
      (* slice.replace(/\n$/, ""): one trailing newline goes; an
         empty slice still splits to [""] *)
      let body =
        match List.rev body with
        | "" :: (_ :: _ as rest) -> List.rev rest
        | _ -> body
      in
      let marker, body =
        match List.rev body with
        | last :: rest when starts_with "\\ No newline at end of file" last
          ->
            (Some last, List.rev rest)
        | _ -> (None, body)
      in
      if
        float_of_int (List.length body) <> count
        || List.exists (fun line -> not (starts_with "+" line)) body
      then None
      else
        let count = List.length body in
        let prefix = String.sub patch 0 header_start in
        let chunks = (count + size - 1) / size in
        Some
          (List.init chunks (fun index ->
               let start = index * size in
               let slice =
                 List.filteri
                   (fun i _ -> i >= start && i < start + size)
                   body
               in
               {
                 patch =
                   prefix
                   ^ Printf.sprintf "@@ -0,0 +%d,%d @@\n" (start + 1)
                       (List.length slice)
                   ^ String.concat "\n" slice
                   ^
                   (match marker with
                    | Some marker when start + size >= count ->
                        "\n" ^ marker
                    | _ -> "");
                 lines = slice;
                 rows = List.length slice;
               }))

(* --- util/diff.ts splitPatchHunks --- *)

type patch_hunk = {
  hunk_patch : string;
  hunk_header : string option;
  hunk_rows : int option;
}

(* /^@@ -\d+(?:,\d+)? \+\d+(?:,\d+)? @@.*$/ : a hunk header line.
   Returns (old_start, old_count, new_start, new_count), counts
   defaulting to 1. Shared by the diff renderers so a content line
   like "@@ foo" is never mistaken for a header. *)
let parse_hunk_header_at line offset =
  let len = String.length line in
  let digits i =
    let rec go j acc =
      if j < len && line.[j] >= '0' && line.[j] <= '9' then
        go (j + 1) ((acc * 10) + Char.code line.[j] - 48)
      else (acc, j)
    in
    if i < len && line.[i] >= '0' && line.[i] <= '9' then Some (go i 0)
    else None
  in
  let range i =
    match digits i with
    | None -> None
    | Some (start, j) ->
        if j < len && line.[j] = ',' then
          match digits (j + 1) with
          | Some (count, k) -> Some (start, count, k)
          | None -> None
        else Some (start, 1, j)
  in
  if
    offset + 4 > len || String.sub line offset 4 <> "@@ -"
  then None
  else
    match range (offset + 4) with
    | Some (old_start, old_count, j)
      when j + 2 < len && line.[j] = ' ' && line.[j + 1] = '+' -> (
        match range (j + 2) with
        | Some (new_start, new_count, k)
          when k + 2 < len && String.sub line k 3 = " @@" ->
            Some (old_start, old_count, new_start, new_count)
        | _ -> None)
    | _ -> None

let parse_hunk_header line = parse_hunk_header_at line 0

(* component/patch-diff.tsx gutter minDigits: over every line
   matching /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/gm the
   widest end (start + count - 1, count defaulting to 1) on either
   side, floored at 1; the width is String(that JS Number).length,
   so a huge header prints in exponent form ("1e+21" is five
   cells, Infinity eight).  cli-rs ui/diff.rs last_line read a
   wider signed/junk-tolerant shape; the TS TUI is the shipped
   surface, align to TS. *)
let diff_gutter_digits patch =
  let len = String.length patch in
  let header_ends offset =
    let digits i =
      let rec go j =
        if j < len && patch.[j] >= '0' && patch.[j] <= '9' then
          go (j + 1)
        else j
      in
      let stop = go i in
      if stop = i then None
      else
        Some
          ( float_of_string (String.sub patch i (stop - i)),
            stop )
    in
    let range i =
      match digits i with
      | None -> None
      | Some (start, j) ->
          if j < len && patch.[j] = ',' then
            match digits (j + 1) with
            | Some (count, k) -> Some (start, count, k)
            | None -> None
          else Some (start, 1., j)
    in
    if
      offset + 4 > len || String.sub patch offset 4 <> "@@ -"
    then None
    else
      match range (offset + 4) with
      | Some (old_start, old_count, j)
        when j + 2 < len && patch.[j] = ' ' && patch.[j + 1] = '+' -> (
          match range (j + 2) with
          | Some (new_start, new_count, k)
            when k + 2 < len && String.sub patch k 3 = " @@" ->
              Some
                ( old_start +. old_count -. 1.,
                  new_start +. new_count -. 1. )
          | _ -> None)
      | _ -> None
  in
  let widest =
    List.fold_left
      (fun acc offset ->
        match header_ends offset with
        | Some (old_end, new_end) ->
            max acc (max old_end new_end)
        | None -> acc)
      1. (js_line_starts patch)
  in
  String.length (Json.js_number_text widest)

(* splitRows: visual rows of one hunk in split view; context and
   blank lines take one row, "\ No newline" none, and a run of
   +/- lines takes max(additions, deletions). *)
let split_hunk_rows hunk =
  (* splitRows: hunk.replace(/\n$/,"").split("\n").slice(1), so a
     hunk whose body is one blank line ("@@..@@\n\n") counts that
     blank row, while "@@..@@\n" and a bare header count none *)
  let lines =
    let trimmed =
      if hunk <> "" && hunk.[String.length hunk - 1] = '\n' then
        String.sub hunk 0 (String.length hunk - 1)
      else hunk
    in
    match String.split_on_char '\n' trimmed with
    | _ :: rest -> rest
    | [] -> []
  in
  let rec go rows = function
    | [] -> rows
    | line :: rest when line = "" || line.[0] = ' ' -> go (rows + 1) rest
    | line :: rest when line.[0] = '\\' -> go rows rest
    (* a line with no diff prefix (junk inside an untrusted tool
       patch) renders as a context row in the split view
       (tui_feature split_diff_lines); counting it as one row
       also keeps the +/- run below from spinning on it *)
    | line :: rest when line.[0] <> '+' && line.[0] <> '-' ->
        go (rows + 1) rest
    | lines ->
        let rec run additions deletions = function
          | line :: rest when line <> "" && line.[0] = '+' ->
              run (additions + 1) deletions rest
          | line :: rest when line <> "" && line.[0] = '-' ->
              run additions (deletions + 1) rest
          | rest -> (max additions deletions, rest)
        in
        let taken, rest = run 0 0 lines in
        go (rows + taken) rest
  in
  go 0 lines

let split_patch_hunks patch =
  (* matchAll(/^@@ -\\d+(?:,\\d+)? \\+\\d+(?:,\\d+)? @@.*$/gm):
     .* stops at any LineTerminator and $ sits before it, so the
     header proper is all that must match at a js_line_starts
     offset; the header field below still runs to the next \n,
     \r tail included, as patch.slice(start, indexOf("\n")) --
     the indexOf is over the whole patch, not the hunk slice, so
     when the next header starts after a bare LineTerminator
     before any \n, this hunk's header field runs through that
     header too, up to the \n after it (only a patch with no
     later \n at all falls back to the hunk end) *)
  let starts =
    List.filter
      (fun offset -> parse_hunk_header_at patch offset <> None)
      (js_line_starts patch)
  in
  match starts with
  | [] | [ _ ] -> [ { hunk_patch = patch; hunk_header = None; hunk_rows = None } ]
  | first :: _ ->
      let prefix = String.sub patch 0 first in
      let rec build = function
        | [] -> []
        | [ start ] -> [ (start, String.length patch) ]
        | start :: (next :: _ as rest) -> (start, next) :: build rest
      in
      List.map
        (fun (start, stop) ->
          let slice = String.sub patch start (stop - start) in
          let header =
            match String.index_from_opt patch start '\n' with
            | Some i -> String.sub patch start (i - start)
            | None -> slice
          in
          {
            hunk_patch = prefix ^ slice;
            hunk_header = Some header;
            hunk_rows = Some (split_hunk_rows slice);
          })
        (build starts)

(* --- util/permission.ts (presentation subset) --- *)

type permission_presentation = {
  icon : string;
  title : string;
  lines : string list;
}

let wildcard_directory value =
  match String.index_opt value '*' with
  | None -> value
  | Some wildcard ->
      let prefix = String.sub value 0 wildcard in
      let all_slashes =
        prefix <> ""
        && String.for_all (fun c -> c = '\\' || c = '/') prefix
      in
      let drive_root =
        String.length prefix = 3
        && ((prefix.[0] >= 'a' && prefix.[0] <= 'z')
            || (prefix.[0] >= 'A' && prefix.[0] <= 'Z'))
        && prefix.[1] = ':'
        && (prefix.[2] = '\\' || prefix.[2] = '/')
      in
      if all_slashes || drive_root then prefix
      else
        let len = ref (String.length prefix) in
        while
          !len > 0 && (prefix.[!len - 1] = '\\' || prefix.[!len - 1] = '/')
        do
          decr len
        done;
        String.sub prefix 0 !len

let permission_presentation ~action ~resources ~metadata =
  let meta key = Option.value (List.assoc_opt key metadata) ~default:"" in
  match action with
  | "external_directory" ->
      let raw =
        match (meta "parentDir", meta "filepath", resources) with
        | "", "", first :: _ -> first
        | "", filepath, _ when filepath <> "" -> filepath
        | parent_dir, _, _ -> parent_dir
      in
      {
        icon = "←";
        title = "Access external directory " ^ wildcard_directory raw;
        lines = List.map (fun item -> "- " ^ item) resources;
      }
  | "webfetch" ->
      let url = meta "url" in
      {
        icon = "%";
        title = "WebFetch " ^ url;
        lines = (if url = "" then [] else [ "URL: " ^ url ]);
      }
  | "websearch" ->
      let query = meta "query" in
      {
        icon = "◈";
        title =
          (if query = "" then "Web Search"
           else "Web Search \"" ^ query ^ "\"");
        lines = (if query = "" then [] else [ "Query: " ^ query ]);
      }
  | "artifact_publish" ->
      {
        icon = "↑";
        title =
          Printf.sprintf "Publish \"%s\" to %s (%s)" (meta "title")
            (meta "destination") (meta "visibility");
        lines = [];
      }
  | "doom_loop" ->
      {
        icon = "⟳";
        title = "Continue after repeated failures";
        lines = [ "This keeps the session running despite repeated failures." ];
      }
  | "shell" ->
      {
        icon = "#";
        title = "Shell command";
        lines = List.map (fun item -> "- " ^ item) resources;
      }
  | _ ->
      {
        icon = "⚙";
        title = "Call tool " ^ action;
        lines = [ "Tool: " ^ action ];
      }

let permission_always_lines ~action ~save =
  match save with
  | [ "*" ] ->
      [ Printf.sprintf "This will always allow %s for this project." action ]
  | _ ->
      "This will always allow the following patterns for this project."
      :: List.map (fun item -> "- " ^ item) save

let permission_option_label = function
  | "once" -> (I18n.tr "Allow once")
  | "always" -> "Always allow"
  | "reject" -> "Reject"
  | "confirm" -> "Confirm"
  | _ -> (I18n.tr "Cancel")

(* routes/session/permission.tsx permissionSemanticLabel:
   title ?? action, so an empty title is kept, not replaced *)
let permission_semantic_label action title =
  "Permission required: "
  ^ (match title with Some title -> title | None -> action)

(* --- util/error-details.ts --- *)

let error_details ~title ~error ?context ?diagnostic_ref () =
  let text =
    String.concat "\n"
      ([ title ]
      @ (match context with Some context -> [ context ] | None -> [])
      @ [ "Error: " ^ error ]
      @ (match diagnostic_ref with
         | Some ref_ -> [ "Reference: " ^ ref_ ]
         | None -> []))
  in
  let prompt =
    String.concat "\n\n"
      ([
         "Investigate why this OpenCode component failed in the current \
          project.";
         text;
       ]
      @ (match diagnostic_ref with
         | Some ref_ ->
             [
               Printf.sprintf
                 "Find the server log entry matching reference %s and \
                  inspect its original cause. If the server logs are not \
                  accessible from this session, say so and ask for the \
                  matching log entry; do not infer the cause from the \
                  reference alone."
                 ref_;
             ]
         | None -> [])
      @ [
          "Inspect the relevant project and global OpenCode \
           configuration, startup or loading behavior, required \
           environment variables or credentials, dependencies, and logs. \
           Identify the root cause and recommend a fix. Do not expose \
           credentials.";
        ])
  in
  (text, prompt)

(* --- util/presentation.ts epilogue rows (wordmark omitted) --- *)

let epilogue_rows ?session ?updated_version () =
  match (session, updated_version) with
  | None, None -> None
  | _ ->
      let update =
        match updated_version with
        | Some version -> [ "  Run opencode to use " ^ version ]
        | None -> []
      in
      let session_rows =
        match session with
        | Some (title, session_id) ->
            [
              "  Session   " ^ title;
              "  Continue  opencode -s " ^ session_id;
            ]
        | None -> []
      in
      Some (update @ session_rows)

(* --- util/collapse-tool-output.ts collapseToolOutput --- *)

let collapse_tool_output output max_lines max_chars =
  let lines = String.split_on_char '\n' output in
  let char_count = List.length (codepoints output) in
  if List.length lines <= max_lines && char_count <= max_chars then
    (output, false)
  else
    let visible = List.filteri (fun i _ -> i < max_lines) lines in
    let visible =
      if List.length lines > max_lines && visible <> [] then
        List.mapi
          (fun i line ->
            if i = List.length visible - 1 then line ^ "…" else line)
          visible
      else visible
    in
    let preview = String.concat "\n" visible in
    let preview_chars = codepoints preview in
    if List.length preview_chars > max_chars then
      ( String.concat ""
          (List.filteri
             (fun i _ -> i < max 0 (max_chars - 1))
             (List.map snd preview_chars))
        ^ "…",
        true )
    else (preview, true)

(* util/collapse-tool-output.ts collapseTail: the tail of the
   output under an "(N earlier lines)" label, char-truncated from
   the front of the kept tail. *)
let collapse_tail output max_lines max_chars =
  let lines = String.split_on_char '\n' output in
  if
    List.length lines <= max_lines
    && List.length (codepoints output) <= max_chars
  then output
  else
    let count = max 1 (List.length lines - max 0 (max_lines - 1)) in
    let label =
      Printf.sprintf "(%d earlier %s)" count
        (if count = 1 then "line" else "lines")
    in
    if max_lines <= 1 then label
    else
      let kept =
        List.filteri
          (fun i _ -> i >= List.length lines - (max_lines - 1))
          lines
      in
      let preview = codepoints (String.concat "\n" kept) in
      let available = max_chars - List.length (codepoints label) - 1 in
      if available <= 0 then label
      else
        let tail =
          List.filteri
            (fun i _ -> i >= List.length preview - available)
            preview
        in
        label ^ "\n" ^ String.concat "" (List.map snd tail)

(* util/collapse-tool-output.ts collapseShellCommand: the command
   counts wrapped lines at [line_width] cells (a newline or a wrap
   both start a line) and stops at [max_lines], ending in "…"
   (dropping the last kept grapheme first when the line is full). *)
let collapse_shell_command input max_lines line_width =
  let visible = ref [] in
  let lines = ref 1 in
  let width = ref 0 in
  let overflow =
    List.exists
      (fun segment ->
        if segment = "\n" then
          if !lines >= max_lines then true
          else begin
            visible := segment :: !visible;
            incr lines;
            width := 0;
            false
          end
        else
          let next = string_width segment in
          if !width + next > line_width then
            if !lines >= max_lines then true
            else begin
              incr lines;
              width := next;
              visible := segment :: !visible;
              false
            end
          else begin
            visible := segment :: !visible;
            width := !width + next;
            false
          end)
      (graphemes input)
  in
  if not overflow then (input, false, !lines)
  else begin
    (if !width >= line_width then
       match !visible with
       | removed :: rest ->
           visible := rest;
           if removed <> "\n" then width := !width - string_width removed
       | [] -> ());
    (String.concat "" (List.rev !visible) ^ "…", true, !lines)
  end

(* util/collapse-tool-output.ts collapseShellOutput: command and
   output share the line/char budget; the output keeps its tail. *)
let collapse_shell_output input output max_lines max_chars =
  if input = "" then
    let _, overflow = collapse_tool_output output max_lines max_chars in
    ( input,
      (if overflow then collapse_tail output max_lines max_chars
       else output),
      overflow )
  else
    let command_lines = min 2 max_lines in
    let line_chars = max 1 (max_chars / max 1 max_lines) in
    let command, command_overflow, command_line_count =
      collapse_shell_command input command_lines line_chars
    in
    if output = "" then (command, output, command_overflow)
    else
      let lines = max 1 (max_lines - command_line_count - 1) in
      let chars =
        max 1 (max_chars - List.length (codepoints command) - 2)
      in
      let _, overflow = collapse_tool_output output lines chars in
      ( command,
        (if overflow then collapse_tail output lines chars else output),
        command_overflow || overflow )

(* --- prompt/parse.ts --- *)

type file_line_range = {
  base : string;
  line_range : (float * float option) option;
}

let parse_file_line_range input =
  match String.rindex_opt input '#' with
  | None -> { base = input; line_range = None }
  | Some hash when hash <= 0 -> { base = input; line_range = None }
  | Some hash ->
      let tail =
        String.sub input (hash + 1) (String.length input - hash - 1)
      in
      let digits s =
        s <> ""
        && String.for_all (fun c -> c >= '0' && c <= '9') s
      in
      (* parseFileLineRange: Number(match[1]) is a JS double, not
         a saturating integer -- "#5000000000" stays 5000000000
         and a huge field prints in exponent form (or Infinity).
         "#0-" keeps end = 0 (Number("")), so it is the single
         line 0, while "#7-" runs to the end of the file. *)
      let number text =
        match float_of_string_opt text with
        | Some value -> value
        | None -> Float.infinity
      in
      let parsed =
        match String.split_on_char '-' tail with
        | [ start ] when digits start ->
            let start = number start in
            Some (start, Some start)
        | [ start; "" ] when digits start ->
            let start = number start in
            Some (start, if start = 0. then Some 0. else None)
        | [ start; end_ ] when digits start && digits end_ ->
            let start = number start in
            let end_ = number end_ in
            Some (start, if end_ >= start then Some end_ else None)
        | _ -> None
      in
      (match parsed with
       | None -> { base = input; line_range = None }
       | Some range ->
           {
             base = String.sub input 0 hash;
             line_range = Some range;
           })

let strip_file_line_range input = (parse_file_line_range input).base

(* Default separator is space/tab/newline; [any_whitespace] widens it
   to all \s (the frontend-specific separator argument), the full JS
   whitespace set (NBSP/U+3000/U+FEFF included, U+0085 not). The end
   index counts UTF-16 code units, as the JS string index does. *)
let parse_slash_head ?(any_whitespace = false) text =
  if not (starts_with "/" text) then None
  else
    let is_sep cp =
      cp = 0x20 || cp = 0x09 || cp = 0x0A
      || (any_whitespace && is_js_whitespace cp)
    in
    let rec find i units =
      if i >= String.length text then None
      else
        let cp, step = decode text i in
        if is_sep cp then Some (i, step, units)
        else find (i + step) (units + if cp >= 0x10000 then 2 else 1)
    in
    match find 1 1 with
    | None ->
        let units =
          List.fold_left
            (fun acc (cp, _) -> acc + if cp >= 0x10000 then 2 else 1)
            0 (codepoints text)
        in
        Some (String.sub text 1 (String.length text - 1), "", units)
    | Some (split, step, units) ->
        Some
          ( String.sub text 1 (split - 1),
            String.sub text (split + step)
              (String.length text - split - step),
            units )

(* --- prompt/traits.ts --- *)

let prompt_traits ~mode ~autocomplete_visible =
  let capture =
    if mode = "normal" then
      Some
        (if autocomplete_visible then
           [ "escape"; "navigate"; "submit"; "tab" ]
         else [ "tab" ])
    else None
  in
  let status = if mode = "shell" then Some "SHELL" else None in
  (capture, status)
