(* HTTP server skeleton, 1:1 semantic replica of opencode server.
   Routing uses Protocol.routes (packages/protocol groups). Error bodies
   use the original TaggedError envelope {_tag, message} from
   packages/protocol/src/errors.ts. Authorization mirrors
   packages/server/src/middleware/authorization.ts and auth.ts:
   Basic credentials with username "opencode", or the auth_token query
   parameter carrying the same base64 credential. The event endpoint
   mirrors packages/server/src/handlers/event.ts and event-feed.ts:
   SSE frames are "data: <json>\n\n", the first frame is
   server.connected with data.stream, heartbeat is ": heartbeat\n\n"
   every 15 seconds in the original long-lived stream. *)

type request = {
  method_ : string;
  path : string;
  query : (string * string) list;
  headers : (string * string) list;
  body : string;
}

type response = {
  status : int;
  headers : (string * string) list;
  body : string;
}

type handler =
  request -> Protocol.route -> (string * string) list -> response option

let header (request : request) name =
  List.assoc_opt (String.lowercase_ascii name) request.headers

let query_param (request : request) name = List.assoc_opt name request.query

let percent_decode s =
  let buf = Buffer.create (String.length s) in
  let hex c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> -1
  in
  let rec go i =
    if i < String.length s then
      if s.[i] = '%' && i + 2 < String.length s then begin
        let hi = hex s.[i + 1] and lo = hex s.[i + 2] in
        if hi >= 0 && lo >= 0 then begin
          Buffer.add_char buf (Char.chr ((hi * 16) + lo));
          go (i + 3)
        end
        else begin
          Buffer.add_char buf s.[i];
          go (i + 1)
        end
      end
      else if s.[i] = '+' then begin
        Buffer.add_char buf ' ';
        go (i + 1)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

(* decodeURIComponent with the original's try/catch raw fallback
   (server/src/location.ts requestRef, handlers/artifact.ts
   explicitDirectory, for the x-opencode-directory header):
   '+' stays literal, and a malformed escape or percent-decoded
   bytes that are not valid UTF-8 leave the whole input
   undecoded instead of partially decoding it. *)
let decode_uri_component_or_raw s =
  let hex c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> -1
  in
  let buf = Buffer.create (String.length s) in
  let rec go i =
    if i >= String.length s then
      let decoded = Buffer.contents buf in
      if String.is_valid_utf_8 decoded then decoded else s
    else if s.[i] = '%' then
      if i + 2 >= String.length s then s
      else
        let hi = hex s.[i + 1] and lo = hex s.[i + 2] in
        if hi < 0 || lo < 0 then s
        else begin
          Buffer.add_char buf (Char.chr ((hi * 16) + lo));
          go (i + 3)
        end
    else begin
      Buffer.add_char buf s.[i];
      go (i + 1)
    end
  in
  go 0

let parse_query qs =
  if qs = "" then []
  else
    String.split_on_char '&' qs
    |> List.filter (fun part -> part <> "")
    |> List.map (fun part ->
           match String.index_opt part '=' with
           | Some i ->
               ( percent_decode (String.sub part 0 i),
                 percent_decode
                   (String.sub part (i + 1) (String.length part - i - 1)) )
           | None -> (percent_decode part, ""))

let split_target target =
  (* WHATWG URL: a fragment in the request target is dropped
     before routing (/api/info#frag routes as /api/info). *)
  let target =
    match String.index_opt target '#' with
    | Some i -> String.sub target 0 i
    | None -> target
  in
  match String.index_opt target '?' with
  | Some i ->
      ( String.sub target 0 i,
        parse_query (String.sub target (i + 1) (String.length target - i - 1))
      )
  | None -> (target, [])

let percent_decode_path s =
  (* URL pathname decoding: %XX only, '+' stays literal. Encoded
     separators (%2F/%5C), delimiters (%3F/%23) and the percent
     sign itself (%25) stay encoded so segment boundaries survive
     and the router's single param decode yields a%2f for
     a%252f, not a/ (par162 dual-serve; new URL().pathname keeps
     them, fs/read decodes verbatim). The first segment is
     matched raw
     against the api/auth prefixes by the original router, so a
     percent-encoded spelling (/%61pi/info) is not an API path
     and falls through to the web shell. *)
  let buf = Buffer.create (String.length s) in
  let hex c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> -1
  in
  let rec go i =
    if i < String.length s then
      if s.[i] = '%' && i + 2 < String.length s then
        let hi = hex s.[i + 1] and lo = hex s.[i + 2] in
        if hi >= 0 && lo >= 0 && (hi * 16) + lo <> 0x2f
           && (hi * 16) + lo <> 0x5c && (hi * 16) + lo <> 0x3f
           && (hi * 16) + lo <> 0x23 && (hi * 16) + lo <> 0x25 then begin
          Buffer.add_char buf (Char.chr ((hi * 16) + lo));
          go (i + 3)
        end
        else if hi >= 0 && lo >= 0 then begin
          Buffer.add_substring buf s i 3;
          go (i + 3)
        end
        else begin
          Buffer.add_char buf s.[i];
          go (i + 1)
        end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  let decoded = Buffer.contents buf in
  if
    String.length s > 1 && s.[0] = '/' && s.[1] <> '/'
    && (let first_raw =
          match String.index_from_opt s 1 '/' with
          | Some i -> String.sub s 1 (i - 1)
          | None -> String.sub s 1 (String.length s - 1)
        in
        let first_decoded =
          match String.index_from_opt decoded 1 '/' with
          | Some i -> String.sub decoded 1 (i - 1)
          | None -> String.sub decoded 1 (String.length decoded - 1)
        in
        (first_decoded = "api" || first_decoded = "auth")
        && first_raw <> first_decoded)
  then s
  else decoded

(* Router strict-decodes every path segment
   (decodeURIComponent): an undecodable segment (%zz, %c3%28,
   a%2) never reaches a handler or the location middleware and
   is a bare 404, even when location[directory] is itself
   missing/file/NUL (par173 dual-serve). *)
let bad_path_segment (request : request) =
  let path =
    Option.value (header request "x-raw-path") ~default:request.path
  in
  String.split_on_char '/' path
  |> List.exists (fun segment ->
         segment <> ""
         &&
         let hex c =
           match c with
           | '0' .. '9' -> Char.code c - Char.code '0'
           | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
           | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
           | _ -> -1
         in
         let buf = Buffer.create (String.length segment) in
         let rec go i =
           if i >= String.length segment then
             String.is_valid_utf_8 (Buffer.contents buf)
           else if segment.[i] = '%' then
             if i + 2 >= String.length segment then false
             else
               let hi = hex segment.[i + 1] and lo = hex segment.[i + 2] in
               if hi < 0 || lo < 0 then false
               else begin
                 Buffer.add_char buf (Char.chr ((hi * 16) + lo));
                 go (i + 3)
               end
           else begin
             Buffer.add_char buf segment.[i];
             go (i + 1)
           end
         in
         not (go 0))

let trim s =
  let len = String.length s in
  let rec start i = if i < len && (s.[i] = ' ' || s.[i] = '\t') then start (i + 1) else i in
  let rec stop i =
    if i > 0 && (s.[i - 1] = ' ' || s.[i - 1] = '\t' || s.[i - 1] = '\r')
    then stop (i - 1)
    else i
  in
  let a = start 0 and b = stop len in
  if b <= a then "" else String.sub s a (b - a)

(* Node llhttp request parsing: version must be HTTP/1.0 or 1.1,
   HTTP/1.1 requires Host, header lines need a colon and a token
   name, duplicate Content-Length must agree, duplicate headers
   merge with ", " (cookie with "; "), chunked bodies dechunk,
   Content-Length bodies truncate exactly. The version rides in
   a pseudo header for keep-alive decisions. *)
let decode_chunked body =
  let n = String.length body in
  let buf = Buffer.create 256 in
  let rec line_end i =
    if i >= n then None
    else if body.[i] = '\n' then Some i
    else line_end (i + 1)
  in
  let rec go pos =
    match line_end pos with
    | None -> Error "incomplete chunked body"
    | Some eol ->
        let line = trim (String.sub body pos (eol - pos)) in
        let size_text =
          match String.index_opt line ';' with
          | Some i -> trim (String.sub line 0 i)
          | None -> line
        in
        (match int_of_string_opt ("0x" ^ size_text) with
         | None -> Error "invalid chunk size"
         | Some 0 -> Ok (Buffer.contents buf)
         | Some size ->
             let start = eol + 1 in
             if start + size > n then Error "incomplete chunked body"
             else begin
               Buffer.add_substring buf body start size;
               let after = start + size in
               let after =
                 if after + 1 < n && body.[after] = '\r'
                    && body.[after + 1] = '\n'
                 then after + 2
                 else if after < n && body.[after] = '\n' then after + 1
                 else after
               in
               go after
             end)
  in
  go 0

(* Request-target forms (par162 dual-serve): origin-form must
   start with '/', absolute-form (scheme://authority/path) routes
   on its path; anything else (api/info, *, \api\info) is Node's
   bare 400. *)
let normalize_target target =
  let n = String.length target in
  if n > 0 && target.[0] = '/' then Some target
  else
    let rec find_scheme_end i =
      if i + 2 < n && target.[i] = ':' && target.[i + 1] = '/'
         && target.[i + 2] = '/'
      then Some i
      else if i < n && target.[i] <> '/' && target.[i] <> '?'
              && target.[i] <> '#'
      then find_scheme_end (i + 1)
      else None
    in
    match find_scheme_end 0 with
    | Some i when i > 0 ->
        let authority_start = i + 3 in
        let rec find_path j =
          if j >= n then Some "/"
          else if target.[j] = '/' then
            Some (String.sub target j (n - j))
          else if target.[j] = '?' || target.[j] = '#' then
            Some ("/" ^ String.sub target j (n - j))
          else find_path (j + 1)
        in
        if authority_start >= n then None else find_path authority_start
    | _ -> None

(* llhttp Content-Length: each field value is a comma-merged
   list of duplicates ("5, 5"), every element digits only
   (no sign, hex or underscore forms) and all elements
   across all fields must agree (par813; RFC 9110 8.6).
   Some None = header absent, Some (Some n) = length,
   None = invalid. Shared by parse_request and the
   read_request framing so they frame identically. *)
let parse_content_lengths values =
  let one text =
    let text = trim text in
    if
      text <> ""
      && String.for_all (fun c -> c >= '0' && c <= '9') text
    then int_of_string_opt text
    else None
  in
  match values with
  | [] -> Some None
  | _ -> (
      let parsed =
        List.map one
          (List.concat_map (String.split_on_char ',') values)
      in
      if List.exists Option.is_none parsed then None
      else
        match List.filter_map Fun.id parsed with
        | [] -> None
        | first :: rest ->
            if List.for_all (fun value -> value = first) rest then
              Some (Some first)
            else None)

(* [expect_unread] is internal state from read_request (an
   Expect body that will not be pulled, par179), never wire
   input: a client-supplied x-expect-unread header is dropped
   below so it cannot empty the body or force connection
   close (par809). *)
let parse_request ?(expect_unread = false) raw =
  let header_end =
    let n = String.length raw in
    let rec find i =
      if i >= n then None
      else if
        raw.[i] = '\r' && i + 3 < n && raw.[i + 1] = '\n'
        && raw.[i + 2] = '\r' && raw.[i + 3] = '\n'
      then Some (i, i + 4)
      else if raw.[i] = '\n' && i + 1 < n && raw.[i + 1] = '\n' then
        Some (i, i + 2)
      else find (i + 1)
    in
    find 0
  in
  match header_end with
  | None -> Error "incomplete request headers"
  | Some (head_len, body_start) -> (
      let head = String.sub raw 0 head_len in
      let raw_body =
        String.sub raw body_start (String.length raw - body_start)
      in
      let lines =
        String.split_on_char '\n' head
        |> List.map (fun line ->
               if
                 String.length line > 0
                 && line.[String.length line - 1] = '\r'
               then String.sub line 0 (String.length line - 1)
               else line)
      in
      match lines with
      | [] -> Error "empty request"
      | request_line :: header_lines -> (
          (* No trimming the request line: exactly
             method SP target SP version, so leading or
             trailing SP/HTAB is llhttp's bare 400, never
             a valid request (par813; RFC 9112 3). *)
          match String.split_on_char ' ' request_line with
          | [ method_; target; version ]
            when (version = "HTTP/1.1" || version = "HTTP/1.0")
                 (* Node's llhttp only knows its method table: an
                    unknown or lowercase method is a bare 400
                    before routing (dual-serve v2.5.1, par164). *)
                 && List.mem method_
                      [
                        "ACL"; "BIND"; "CHECKOUT"; "CONNECT"; "COPY";
                        "DELETE"; "GET"; "HEAD"; "LINK"; "LOCK";
                        "M-SEARCH"; "MERGE"; "MKACTIVITY"; "MKCALENDAR";
                        "MKCOL"; "MOVE"; "NOTIFY"; "OPTIONS"; "PATCH";
                        "POST"; "PROPFIND"; "PROPPATCH"; "PURGE"; "PUT";
                        "QUERY"; "REBIND"; "REPORT"; "SEARCH"; "SOURCE";
                        "SUBSCRIBE"; "TRACE"; "UNBIND"; "UNLINK"; "UNLOCK";
                        "UNSUBSCRIBE";
                      ] -> (
              let token_char c =
                match c with
                | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> true
                | '!' | '#' | '$' | '%' | '&' | '\'' | '*' | '+' | '-'
                | '.' | '^' | '_' | '`' | '|' | '~' -> true
                | _ -> false
              in
              let rec parse_headers acc = function
                | [] -> Ok (List.rev acc)
                | "" :: rest -> parse_headers acc rest
                | line :: rest -> (
                    match String.index_opt line ':' with
                    | None -> Error "malformed header line"
                    | Some i ->
                        (* No trimming the field name: whitespace
                           before the colon, a leading SP/HTAB, or
                           an obs-fold continuation line is llhttp's
                           bare 400, never a valid header (par812;
                           RFC 9112 5.2). The token check below
                           rejects any space/tab left in the name. *)
                        let name =
                          String.lowercase_ascii (String.sub line 0 i)
                        in
                        if
                          name = ""
                          || not (String.for_all token_char name)
                        then Error "malformed header name"
                        else
                          let value =
                            trim
                              (String.sub line (i + 1)
                                 (String.length line - i - 1))
                          in
                          (* llhttp header values: HTAB, SP, VCHAR
                             and obs-text only; other control bytes
                             are a bare 400 (par165 dual-serve). *)
                          if
                            not
                              (String.for_all
                                 (fun c ->
                                   c = '\t'
                                   || (c >= ' ' && c <> '\x7f'))
                                 value)
                          then Error "malformed header value"
                          else
                            parse_headers ((name, value) :: acc) rest)
              in
              match parse_headers [] header_lines with
              | Error _ as error -> error
              | Ok parsed ->
                  let lengths =
                    List.filter_map
                      (fun (name, value) ->
                        if name = "content-length" then Some value
                        else None)
                      parsed
                  in
                  let content_length =
                    parse_content_lengths lengths
                  in
                  if content_length = None then
                    Error "invalid content-length"
                  else if
                    version = "HTTP/1.1"
                    && not (List.mem_assoc "host" parsed)
                  then Error "missing host header"
                  else
                    let headers =
                      List.fold_left
                        (fun acc (name, value) ->
                          match List.assoc_opt name acc with
                          | None -> acc @ [ (name, value) ]
                          | Some existing ->
                              (* Node drops duplicates of these
                                 headers (first wins); the rest join
                                 with ", " (cookie "; ") (par165). *)
                              if
                                List.mem name
                                  [
                                    "age"; "authorization";
                                    "content-length"; "content-type";
                                    "etag"; "expires"; "from"; "host";
                                    "if-modified-since";
                                    "if-unmodified-since";
                                    "last-modified"; "location";
                                    "max-forwards";
                                    "proxy-authorization"; "referer";
                                    "retry-after"; "server";
                                    "user-agent";
                                  ]
                              then acc
                              else
                              let separator =
                                if name = "cookie" then "; " else ", "
                              in
                              List.map
                                (fun (n, v) ->
                                  if n = name then
                                    (n, existing ^ separator ^ value)
                                  else (n, v))
                                acc)
                        []
                        (List.filter
                           (fun (name, _) ->
                             (* Internal pseudo headers are ours
                                alone (par808-par811): client
                                copies of every marker drop here,
                                including the plugin-web trust
                                names and the response-side
                                markers, so they cannot ride
                                request.headers into a handler or
                                a plugin upstream. The one genuine
                                inbound x-plugin-web- name is
                                x-plugin-web-dispatch, the plugin
                                backend's callback credential,
                                which stays. *)
                             not
                               (List.mem name
                                  [
                                    "x-ococ-remote-loopback";
                                    "x-expect-unread";
                                    "x-plugin-web-spliced";
                                    "x-plugin-web-secret";
                                    "x-plugin-web-loopback";
                                    "x-plugin-web-authorized";
                                    "x-plugin-web-host-port";
                                    "x-plugin-web-fallthrough";
                                    "x-no-content-length";
                                    "x-no-compress";
                                    "x-chunked";
                                    "x-preflight";
                                    "x-connection-close-first";
                                  ]))
                           parsed)
                    in
                    let chunked =
                      match List.assoc_opt "transfer-encoding" headers with
                      | Some value ->
                          String.lowercase_ascii value = "chunked"
                          || String.lowercase_ascii
                               (trim
                                  (match
                                     String.rindex_opt value ','
                                   with
                                   | Some i ->
                                       String.sub value (i + 1)
                                         (String.length value - i - 1)
                                   | None -> value))
                             = "chunked"
                      | None -> false
                    in
                    let body_result =
                      (* Chunked framing with a Content-Length
                         beside it is llhttp's bare 400, never
                         chunked silently winning (par813;
                         RFC 9112 6.3). *)
                      if chunked && lengths <> [] then
                        Error "unexpected content-length"
                      (* Expect: 100-continue on a route that does
                         not read the body: read_request returned
                         the head alone (par179). *)
                      else if expect_unread then Ok ""
                      else if chunked then decode_chunked raw_body
                      else
                        match content_length with
                        | Some (Some n) ->
                            if String.length raw_body < n then
                              Error
                                "The upload ended before its body was \
                                 complete"
                            else Ok (String.sub raw_body 0 n)
                        | _ -> Ok raw_body
                    in
                    (match body_result with
                     | Error _ as error -> error
                     | Ok body -> (
                         match
                           (* CONNECT authority-form targets parse;
                              the accept loops close the socket with
                              no response, as Node does with no
                              connect handler (par164). *)
                           if
                             (* llhttp rejects control bytes and
                                HTAB in the request target (par165). *)
                             not
                               (String.for_all
                                  (fun c -> c > ' ' && c <> '\x7f')
                                  target)
                           then None
                           else if method_ = "CONNECT" then Some target
                           else normalize_target target
                         with
                         | None -> Error "invalid request target"
                         | Some target ->
                         let raw_path, query = split_target target in
                         let path = percent_decode_path raw_path in
                         Ok
                           {
                             method_;
                             path;
                             query;
                             headers =
                               (* The web fallback classifies on the
                                  raw target (web-ui.ts reads
                                  request.url / URL pathname, where
                                  percent encoding survives); routing
                                  keeps the decoded path. The pseudo
                                  headers are ours: client-supplied
                                  copies are dropped, so a GET cannot
                                  pose as a HEAD via x-original-method
                                  and suppress its fs Range (par808;
                                  handle prepends the real one), and
                                  x-expect-unread only ever comes
                                  from read_request's internal flag
                                  (par809), and x-http-version is
                                  the request line's version alone:
                                  a client copy would otherwise
                                  survive as a duplicate behind the
                                  real value and be forwarded
                                  verbatim to plugin upstreams
                                  (par810). *)
                               (if expect_unread then
                                  [ ("x-expect-unread", "1") ]
                                else [])
                               @ ("x-http-version", version)
                               :: ("x-raw-path", raw_path)
                               :: List.filter
                                    (fun (name, _) ->
                                      name <> "x-raw-path"
                                      && name <> "x-http-version"
                                      && name <> "x-original-method")
                                    headers;
                             body;
                           })))
          | [ _; _; _ ] -> Error "unsupported HTTP version"
          | _ -> Error "malformed request line"))

(* JS Number(string) lexing (Effect NumberFromString): trims,
   empty is 0, 0x/0b/0o literals, decimal exponent; underscores
   and bare words are NaN. *)
let js_number_of_string raw =
  let text = String.trim raw in
  if text = "" then Some 0.0
  else if text = "Infinity" || text = "+Infinity" then Some infinity
  else if text = "-Infinity" then Some neg_infinity
  else
    let lower = String.lowercase_ascii text in
    let radix prefix base digits =
      if
        String.length lower > 2
        && String.sub lower 0 2 = prefix
        && String.for_all
             (fun c -> String.contains digits c)
             (String.sub lower 2 (String.length lower - 2))
      then
        let digits_text =
          String.sub lower 2 (String.length lower - 2)
        in
        Some
          (String.fold_left
             (fun acc c ->
               let digit =
                 match c with
                 | '0' .. '9' -> Char.code c - Char.code '0'
                 | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
                 | _ -> 0
               in
               (acc *. float_of_int base) +. float_of_int digit)
             0.0 digits_text)
      else if String.length lower > 2 && String.sub lower 0 2 = prefix
      then None
      else (ignore base; None)
    in
    match radix "0x" 16 "0123456789abcdef" with
    | Some _ as value -> value
    | None -> (
        match radix "0b" 2 "01" with
        | Some _ as value -> value
        | None -> (
            match radix "0o" 8 "01234567" with
            | Some _ as value -> value
            | None ->
                if
                  String.contains text '_'
                  || String.contains text 'x'
                  || String.contains text 'X'
                then None
                else
                  match float_of_string_opt text with
                  | Some value when value = value -> Some value
                  | _ -> None))

let json_response ?(status = 200) value =
  {
    status;
    headers = [ ("content-type", "application/json") ];
    body = Json.to_string value;
  }

let error_response tag message =
  let status = Option.value (Protocol.error_status tag) ~default:500 in
  json_response ~status
    (Json.Object [ ("_tag", Json.String tag); ("message", Json.String message) ])

(* middleware/defect-response.ts + schema-error.ts: an unhandled
   handler defect answers 500 UnknownError {message, ref} where ref
   is err_<first 8 of a uuid>; the stack trace goes to the server
   log annotated with ref and route, never to the client. A storage
   failure (core/database/storage-failure.ts) is the one reason a
   person can act on, so its message replaces the generic one. *)
let defect_ref () =
  let bytes = Bytes.create 4 in
  (try Bytes.blit (Platform.Process.random_bytes 4) 0 bytes 0 4
   with _ ->
     let seed =
       int_of_float (Unix.gettimeofday () *. 1_000_000.) lxor Unix.getpid ()
     in
     for i = 0 to 3 do
       Bytes.set bytes i (Char.chr ((seed lsr (i * 8)) land 0xff))
     done);
  let buf = Buffer.create 12 in
  Buffer.add_string buf "err_";
  Bytes.iter
    (fun c -> Printf.bprintf buf "%02x" (Char.code c))
    bytes;
  Buffer.contents buf

(* StorageFailure.messages keyed by SQLite primary result code; the
   replica's sqlite failures surface as text, so match the engine
   wording and any embedded result code. *)
let storage_failure_message text =
  let lower = String.lowercase_ascii text in
  let contains needle =
    let n = String.length needle and m = String.length lower in
    let rec go i =
      i + n <= m && (String.sub lower i n = needle || go (i + 1))
    in
    n = 0 || go 0
  in
  if contains "database is locked" || contains "database table is locked"
     || contains "sqlite_busy" || contains "sqlite_locked"
  then Some "Storage is in use by another process"
  else if contains "readonly" || contains "read-only"
          || contains "sqlite_readonly"
  then Some "Storage is read-only"
  else if contains "disk i/o" || contains "sqlite_ioerr" then
    Some "Storage couldn't be read or written"
  else if contains "malformed" || contains "not a database"
          || contains "sqlite_corrupt" || contains "sqlite_notadb"
  then Some "Storage is damaged"
  else if contains "database or disk is full" || contains "sqlite_full" then
    Some "Storage is full"
  else if contains "unable to open database" || contains "sqlite_cantopen"
  then Some "Storage couldn't be opened"
  else None

(* Log sink for defect stack traces; serve wiring may redirect it.
   Default mirrors Effect.logError("request failed", cause) with
   ref/route annotations: one line per defect on stderr. *)
let defect_log : (string -> unit) ref =
  ref (fun line -> output_string stderr (line ^ "\n"); flush stderr)

let defect_response request exn =
  let ref_ = defect_ref () in
  let stack = Printexc.get_backtrace () in
  let cause = Printexc.to_string exn in
  Debug_log.logf "defect ref=%s route=%s %s cause=%s stack=%s" ref_
    request.method_ request.path cause stack;
  !defect_log
    (Printf.sprintf "request failed ref=%s route=%s %s cause=%s%s" ref_
       request.method_ request.path cause
       (if stack = "" then "" else "\n" ^ stack));
  let message =
    Option.value (storage_failure_message cause)
      ~default:"Server failed to handle the request. Check server logs for details."
  in
  json_response ~status:500
    (Json.Object
       [
         ("_tag", Json.String "UnknownError");
         ("message", Json.String message);
         ("ref", Json.String ref_);
       ])

(* schema-error.ts response-encoding failure shape. *)
let encode_failure_response ~kind ~endpoint ~route ~reason =
  let ref_ = defect_ref () in
  let reason =
    if String.length reason <= 1024 then reason
    else
      String.sub reason 0 1024
      ^ Printf.sprintf "... (%d more chars)" (String.length reason - 1024)
  in
  !defect_log
    (Printf.sprintf
       "failed to encode response ref=%s kind=%s endpoint=%s route=%s reason=%s"
       ref_ kind endpoint route reason);
  json_response ~status:500
    (Json.Object
       [
         ("_tag", Json.String "UnknownError");
         ( "message",
           Json.String
             "Server failed to encode its response. Check server logs for details." );
         ("ref", Json.String ref_);
       ])

let base64_decode s =
  let table =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  in
  let value c =
    match String.index_opt table c with Some i -> i | None -> -1
  in
  let clean =
    String.to_seq s
    |> Seq.filter (fun c -> c <> '=' && c <> '\n' && c <> '\r' && c <> ' ')
    |> String.of_seq
  in
  let buf = Buffer.create (String.length clean * 3 / 4 + 3) in
  let rec go i acc bits =
    if i >= String.length clean then Some (Buffer.contents buf)
    else
      let v = value clean.[i] in
      if v < 0 then None
      else begin
        let acc = (acc lsl 6) lor v and bits = bits + 6 in
        if bits >= 8 then begin
          let bits = bits - 8 in
          Buffer.add_char buf (Char.chr ((acc lsr bits) land 0xff));
          go (i + 1) (acc land ((1 lsl bits) - 1)) bits
        end
        else go (i + 1) acc bits
      end
  in
  go 0 0 0

let server_port : int option ref = ref None
let set_server_port port = server_port := Some port

let credential_of_request request =
  let decode encoded =
    match base64_decode encoded with
    | Some decoded -> (
        match String.index_opt decoded ':' with
        | Some i ->
            ( String.sub decoded 0 i,
              String.sub decoded (i + 1) (String.length decoded - i - 1) )
        | None -> ("", ""))
    | None -> ("", "")
  in
  match query_param request "auth_token" with
  | Some token when token <> "" -> decode token
  | _ -> (
      match header request "authorization" with
      | Some value ->
          let len = String.length value in
          if
            len > 6
            && String.lowercase_ascii (String.sub value 0 5) = "basic"
            && (value.[5] = ' ' || value.[5] = '\t')
          then decode (trim (String.sub value 6 (len - 6)))
          else ("", "")
      | None -> ("", ""))

let unauthorized request =
  let challenge =
    match header request "sec-fetch-mode" with
    | None | Some "navigate" -> true
    | Some _ -> false
  in
  let base = error_response "UnauthorizedError" "Authentication required" in
  if challenge then
    {
      base with
      headers =
        ("www-authenticate", "Basic realm=\"Secure Area\"") :: base.headers;
    }
  else base

let cookie_authorized request expected =
  let port =
    match !server_port with
    | Some port -> Some port
    | None -> (
        match header request "host" with
        | Some host -> (
            match String.rindex_opt host ':' with
            | Some i ->
                int_of_string_opt
                  (String.sub host (i + 1) (String.length host - i - 1))
            | None -> None)
        | None -> None)
  in
  match (port, header request "cookie") with
  | Some port, Some cookie ->
      let name = "opencode_session_" ^ string_of_int port in
      String.split_on_char ';' cookie
      |> List.exists (fun part ->
             match String.index_opt (trim part) '=' with
             | Some i ->
                 let part = trim part in
                 String.sub part 0 i = name
                 && Server_auth.verify_session
                      (String.sub part (i + 1)
                         (String.length part - i - 1))
                      { Server_auth.password = Some expected;
                        username = "opencode" }
             | None -> false)
  | _ -> false

(* Peer loopback marker: handle_client injects this header
   from getpeername; parse_request strips any client-sent
   copy, so it cannot be spoofed over the wire. Gates the
   plugin-web no-password local entry and gated paths. *)
let remote_loopback (request : request) =
  List.assoc_opt "x-ococ-remote-loopback" request.headers
  = Some "1"

let authorized ?password request =
  match password with
  | None | Some "" -> true
  | Some expected ->
      let username, password = credential_of_request request in
      Server_auth.authorized ~username ~password
        { Server_auth.password = Some expected; username = "opencode" }
      || cookie_authorized request expected

let event_frame event = "data: " ^ Json.to_string event ^ "\n\n"

let heartbeat_frame = ": heartbeat\n\n"

let sse_headers =
  [
    ("cache-control", "no-cache, no-transform");
    ("x-accel-buffering", "no");
    ("x-content-type-options", "nosniff");
    ("content-type", "text/event-stream");
  ]

let stream_counter = ref 0

(* event.subscribe types query decode (protocol/groups/event.ts
   EventSubscribeQuery): types is optional ArrayEnsure(Union
   [Literals, rpc. template]), so a repeated plain key is the
   array form and the bracket forms ParsedSearchParams nests
   decode the same way as the model.list types / session asset
   type family -- types[]=v and types[0]=v are array elements
   in request order, types[foo]=v decodes types as an object
   and fails query decode. Query keys arrive percent-decoded,
   so encoded brackets land here too. Returns (element values
   in request order, object-bracket key count, array form
   present -- repeated plain or any bracket-array key). *)
let event_types_query query =
  let elements, objects, bracket_array =
    List.fold_left
      (fun (elements, objects, bracket_array) (name, value) ->
        if name = "types" then (elements @ [ value ], objects, bracket_array)
        else if
          String.length name >= 7
          && String.sub name 0 6 = "types["
          && name.[String.length name - 1] = ']'
        then
          let inner = String.sub name 6 (String.length name - 7) in
          if
            inner = ""
            || String.for_all (fun c -> c >= '0' && c <= '9') inner
          then (elements @ [ value ], objects, true)
          else (elements, objects + 1, bracket_array)
        else (elements, objects, bracket_array))
      ([], 0, false) query
  in
  (elements, objects, bracket_array || List.length elements > 1)

(* Effective value count for the expected-union rendering: the
   array form renders the shorter union (par149), a lone scalar
   or object form the longer one. *)
let event_types_message_count (elements, objects, array_form) =
  let count = List.length elements + objects in
  if array_form then max 2 count else count

let event_response request =
  let decoded = event_types_query request.query in
  let types, objects, _ = decoded in
  if
    objects > 0
    || List.exists
         (fun type_ -> not (Protocol.is_subscribe_event_type type_))
         types
  then
    let response =
      json_response ~status:400
        (Json.Object
           [
             ("_tag", Json.String "InvalidRequestError");
             ( "message",
               Json.String
                 (Protocol.event_types_expected_message_for
                    (event_types_message_count decoded)) );
             ("kind", Json.String "Query");
           ])
    in
    {
      response with
      headers =
        response.headers
        @ [ ("vary", "Origin, Accept-Encoding") ];
    }
  else begin
  incr stream_counter;
  let stream = Printf.sprintf "stream_%d" !stream_counter in
  let _types = query_param request "types" in
  let event =
    Json.Object
      [
        ("id", Json.String (Printf.sprintf "evt_%d" !stream_counter));
        ("type", Json.String "server.connected");
        ("data", Json.Object [ ("stream", Json.String stream) ]);
      ]
  in
  { status = 200; headers = sse_headers; body = event_frame event }
  end

let allowed_methods path =
  Protocol.routes
  |> List.filter_map (fun route ->
         match Protocol.match_template route.Protocol.path path with
         | Some _ -> Some route.Protocol.method_
         | None -> None)
  |> List.sort_uniq String.compare


(* GET /openapi.json: the HttpApi OpenAPI document (info verbatim
   from the original; paths from Protocol.routes with operationId
   and group tag, path params as {name}). *)
let rec openapi_response () =
  match Openapi.document_text () with
  | Some text ->
      {
        status = 200;
        headers = [ ("content-type", "application/json") ];
        body = text;
      }
  | None -> openapi_generated_response ()

and openapi_generated_response () =
  let convert_path path =
    String.split_on_char '/' path
    |> List.map (fun segment ->
           if String.length segment > 1 && segment.[0] = ':' then
             "{" ^ String.sub segment 1 (String.length segment - 1) ^ "}"
           else segment)
    |> String.concat "/"
  in
  let paths =
    List.fold_left
      (fun acc (route : Protocol.route) ->
        let path = convert_path route.path in
        let operation =
          Json.Object
            [
              ("tags", Json.Array [ Json.String route.group ]);
              ("operationId", Json.String route.operation);
              ("parameters", Json.Array []);
            ]
        in
        let method_ = String.lowercase_ascii route.method_ in
        match List.assoc_opt path acc with
        | Some (Json.Object fields) ->
            (path, Json.Object (fields @ [ (method_, operation) ]))
            :: List.remove_assoc path acc
        | _ -> (path, Json.Object [ (method_, operation) ]) :: acc)
      [] Protocol.routes
    |> List.rev
  in
  json_response
    (Json.Object
       [
         ("openapi", Json.String "3.1.0");
         ( "info",
           Json.Object
             [
               ("title", Json.String "opencode HttpApi");
               ("version", Json.String "0.0.1");
               ( "description",
                 Json.String
                   "Experimental HttpApi surface for selected instance routes." );
             ] );
         ("paths", Json.Object paths);
       ])

(* cli services/web-ui.ts serveUI: the shell and static assets
   are served before API authentication (a signed-out browser
   gets the sign-in screen); /api, /api/*, /auth/* and
   /openapi.json go to the API. Missing static assets 404
   no-store; other paths fall back to index.html with ETag
   revalidation, CSP and nosniff. The complete web bundle is
   embedded in the binary (lib/web_bundle.ml, generated from
   web/), so serve opens a working UI with no sibling files and
   no runtime download; OPENCODE_WEB_DIR disk assets
   (app-assets.ts) override it on demand. *)
(* Embedded web assets (cli app-assets.ts): raw files plus their
   brotli-compressed variants as embedded at build time. The
   default is the full bundle from web/; register_web_assets
   replaces it (tests, alternate bundles). *)
let web_assets : (string * string) list ref = ref Web_bundle.files
let web_brotli_assets : (string * string) list ref = ref []

let register_web_assets ~files ~brotli =
  web_assets := files;
  web_brotli_assets := brotli

(* app-assets.ts diskAssets: OPENCODE_WEB_DIR resolves assets on
   demand, so a running server picks up the first build, newly
   generated snippets, removed files and overwritten bytes
   without restarting. .br/.map never serve from disk, and the
   target must stay under the root. An explicitly configured disk
   bundle (OPENCODE_WEB_DIR / registered root) wins over the
   embedded bytes so a custom UI can be dropped in without
   rebuilding; a sibling web/ directory only fills gaps. *)
let web_disk_root : string option ref = ref None

let register_web_disk_root root =
  let root = String.trim root in
  web_disk_root := if root = "" then None else Some root

let load_web_bundle_from_env () =
  match Sys.getenv_opt "OPENCODE_WEB_DIR" with
  | Some root -> register_web_disk_root root
  | None -> ()

(* Default bundle locations beside the executable, mirroring
   the sqrequest sibling-program layout: a release tarball may
   ship web/ next to the binary (package/bin/web), one level up
   (package/web), or under share/opencode/web. OPENCODE_WEB_DIR
   and an explicitly registered root win. *)
let web_default_roots () =
  let dirs_of name =
    if name = "" then []
    else
      let exe =
        if Filename.is_relative name then
          Filename.concat (Sys.getcwd ()) name
        else name
      in
      let dir = Filename.dirname exe in
      [
        Filename.concat dir "web";
        Filename.concat (Filename.dirname dir) "web";
        Filename.concat (Filename.dirname dir) "share/opencode/web";
      ]
  in
  (* Sys.executable_name resolves symlinks; argv[0] keeps the
     directory the user actually launched from. *)
  dirs_of Sys.executable_name
  @ (if Array.length Sys.argv > 0 then dirs_of Sys.argv.(0) else [])

let web_explicit_roots () =
  match !web_disk_root with
  | Some root -> [ root ]
  | None -> (
      match Sys.getenv_opt "OPENCODE_WEB_DIR" with
      | Some root when String.trim root <> "" -> [ String.trim root ]
      | _ -> [])

let web_disk_roots () =
  web_explicit_roots ()
  @ List.filter
      (fun root ->
        try (Unix.stat root).Unix.st_kind = Unix.S_DIR with _ -> false)
      (web_default_roots ())

let web_disk_asset_in root key =
      let ends suffix =
        let n = String.length key and m = String.length suffix in
        n >= m && String.sub key (n - m) m = suffix
      in
      if key = "" || ends ".br" || ends ".map" then None
      else
        (* Resolve ./ and ../ segments lexically; refuse escape. *)
        let segments =
          List.fold_left
            (fun acc segment ->
              match (acc, segment) with
              | None, _ -> None
              | Some [], ".." -> None
              | Some (_ :: rest), ".." -> Some rest
              | Some acc, ("" | ".") -> Some acc
              | Some acc, segment -> Some (segment :: acc))
            (Some []) (String.split_on_char '/' key)
        in
        (match segments with
         | None | Some [] -> None
         | Some segments ->
             let target =
               List.fold_left Filename.concat root (List.rev segments)
             in
             (try
                if (Unix.stat target).Unix.st_kind <> Unix.S_REG then None
                else
                  let channel = open_in_bin target in
                  let length = in_channel_length channel in
                  let body = really_input_string channel length in
                  close_in channel;
                  Some body
              with _ -> None))

let web_disk_asset key =
  List.find_map (fun root -> web_disk_asset_in root key) (web_disk_roots ())

let web_explicit_disk_asset key =
  List.find_map (fun root -> web_disk_asset_in root key) (web_explicit_roots ())

(* A bundle is usable only when its index.html is present. The
   embedded bundle always carries one; the check still guards
   register_web_assets [] and disk-only configurations, where
   serving a shell whose assets 404 would white-screen. *)
let web_bundle_available () =
  List.mem_assoc "index.html" !web_assets
  || web_disk_asset "index.html" <> None

(* Generated favicon.ico (32x32): the original serves a bundled
   icon at /favicon.ico with immutable caching; our bundle only
   carries icons/icon.svg, so synthesize the ICO container (BMP
   DIB, BGRA bottom-up + AND mask) in code instead of embedding
   binary bytes in the generated web_bundle.ml. *)
let favicon_ico =
  let size = 32 in
  let pixel x y =
    (* dark rounded square with an amber ring, matching icon.svg *)
    let dx = x - 16 and dy = y - 16 in
    let dist2 = (dx * dx) + (dy * dy) in
    if dist2 <= 100 && dist2 >= 36 then (11, 158, 245, 255)
    else (26, 20, 17, 255)
  in
  let buf = Buffer.create 4286 in
  let u16 v =
    Buffer.add_char buf (Char.chr (v land 0xff));
    Buffer.add_char buf (Char.chr ((v lsr 8) land 0xff))
  in
  let u32 v =
    u16 (v land 0xffff);
    u16 ((v lsr 16) land 0xffff)
  in
  u16 0; u16 1; u16 1;
  Buffer.add_char buf (Char.chr size);
  Buffer.add_char buf (Char.chr size);
  Buffer.add_char buf '\x00'; Buffer.add_char buf '\x00';
  u16 1; u16 32;
  u32 (40 + (size * size * 4) + (size * 4));
  u32 22;
  u32 40; u32 size; u32 (size * 2); u16 1; u16 32;
  u32 0; u32 (size * size * 4); u32 0; u32 0; u32 0; u32 0;
  for y = size - 1 downto 0 do
    for x = 0 to size - 1 do
      let b, g, r, a = pixel x y in
      Buffer.add_char buf (Char.chr b);
      Buffer.add_char buf (Char.chr g);
      Buffer.add_char buf (Char.chr r);
      Buffer.add_char buf (Char.chr a)
    done
  done;
  for _ = 1 to size * 4 do Buffer.add_char buf '\x00' done;
  Buffer.contents buf

(* web-ui.ts handler: URL.parse of request.url against a
   localhost base decides web-vs-API and serveUI looks assets
   up by url.pathname. Reproduce that pathname from the raw
   target: double-slash targets go to the API outright;
   slash-backslash and double-backslash open an authority (the
   next segment is the host); absolute http(s) targets drop
   scheme and authority; backslashes separate segments; dot
   segments (single, double, and their %2e spellings) resolve
   while empty segments and trailing slashes survive; percent
   encoding is preserved, and characters the URL path
   percent-encode set covers are encoded. Routing itself still
   sees the decoded, unresolved path. *)
let web_pathname raw =
  let length = String.length raw in
  let starts_at index prefix =
    length >= index + String.length prefix
    && String.sub raw index (String.length prefix) = prefix
  in
  let is_separator c = c = '/' || c = '\\' in
  (* Drop an authority: leading separators, then up to the next
     separator. *)
  let drop_authority index =
    let rec skip_separators i =
      if i < length && is_separator raw.[i] then skip_separators (i + 1)
      else i
    in
    let rec skip_host i =
      if i < length && not (is_separator raw.[i]) then skip_host (i + 1)
      else i
    in
    let rest = skip_host (skip_separators index) in
    if rest >= length then "/" else String.sub raw rest (length - rest)
  in
  let lower = String.lowercase_ascii raw in
  let path =
    if
      length >= 2 && is_separator raw.[0] && is_separator raw.[1]
      && not (starts_at 0 "//")
    then drop_authority 0
    else if
      String.length lower >= 7 && String.sub lower 0 7 = "http://"
    then drop_authority 5
    else if
      String.length lower >= 8 && String.sub lower 0 8 = "https://"
    then drop_authority 6
    else raw
  in
  let path =
    String.map (fun c -> if c = '\\' then '/' else c) path
  in
  let path = if path = "" || path.[0] <> '/' then "/" ^ path else path in
  let encode_segment segment =
    let buf = Buffer.create (String.length segment) in
    String.iter
      (fun c ->
        let code = Char.code c in
        if
          code <= 0x20 || code >= 0x7f
          || String.contains "\"#<>?^`{}" c
        then Printf.bprintf buf "%%%02X" code
        else Buffer.add_char buf c)
      segment;
    Buffer.contents buf
  in
  let single_dot segment =
    let lower = String.lowercase_ascii segment in
    lower = "." || lower = "%2e"
  in
  let double_dot segment =
    let lower = String.lowercase_ascii segment in
    lower = ".." || lower = ".%2e" || lower = "%2e." || lower = "%2e%2e"
  in
  let segments =
    match String.split_on_char '/' path with
    | "" :: rest -> rest
    | segments -> segments
  in
  let rec resolve acc = function
    | [] -> List.rev acc
    | [ segment ] when double_dot segment -> (
        match acc with
        | _ :: tail -> List.rev ("" :: tail)
        | [] -> [ "" ])
    | [ segment ] when single_dot segment -> List.rev ("" :: acc)
    | segment :: rest when double_dot segment -> (
        match acc with
        | _ :: tail -> resolve tail rest
        | [] -> resolve [] rest)
    | segment :: rest when single_dot segment -> resolve acc rest
    | segment :: rest -> resolve (encode_segment segment :: acc) rest
  in
  "/" ^ String.concat "/" (resolve [] segments)

let web_ui_response ?password:_password request =
  let raw_path =
    match header request "x-raw-path" with
    | Some raw -> raw
    | None -> request.path
  in
  let normalized = web_pathname raw_path in
  let starts prefix =
    String.length normalized >= String.length prefix
    && String.sub normalized 0 (String.length prefix) = prefix
  in
  (* preview routes match on the raw path: dot-segment
     normalization would turn /file-preview/x/../../etc/passwd
     into the web shell instead of a refusal; the handlers
     reject every shape but <id>[/raw] themselves *)
  let raw_starts prefix =
    String.length raw_path >= String.length prefix
    && String.sub raw_path 0 (String.length prefix) = prefix
  in
  if
    (String.length raw_path >= 2 && String.sub raw_path 0 2 = "//")
    || normalized = "/api" || starts "/api/" || starts "/auth/"
    || normalized = "/openapi.json"
  then None
  else if raw_starts "/file-preview/" then
    (* Transcript file-path preview on the same serve port
       (File_preview); token-gated, registered files only. *)
    let query =
      request.query
      |> List.map (fun (k, v) -> k ^ "=" ^ v)
      |> String.concat "&"
    in
    match File_preview.handle ~path:raw_path ~query with
    | Some (status, content_type, body) ->
        Some
          {
            status;
            headers =
              [ ("content-type", content_type);
                ("cache-control", "no-store") ];
            body;
          }
    | None -> Some { status = 404; headers = []; body = "" }
  else if raw_starts "/image-preview/" then
    (* Web-container image gallery on the same serve port
       (Image_web_preview); token-gated, registered files only. *)
    let query =
      request.query
      |> List.map (fun (k, v) -> k ^ "=" ^ v)
      |> String.concat "&"
    in
    match Image_web_preview.handle ~path:raw_path ~query with
    | Some (status, content_type, body) ->
        Some
          {
            status;
            headers =
              [ ("content-type", content_type);
                ("cache-control", "no-store") ];
            body;
          }
    | None -> Some { status = 404; headers = []; body = "" }
  else
    let key =
      String.sub normalized 1 (String.length normalized - 1)
    in
    if not (web_bundle_available ()) then
      (* app-assets.ts headless mode: an explicit --skip-web-ui
         build embeds an empty archive and load() returns empty
         files (immutable) instead of failing, so API routes keep
         working cleanly. serveUI over empty files: a static-asset
         path 404s no-store, every other non-API path (any method,
         favicon included) falls through to the missing
         index.html and answers an empty 404. *)
      if Server9.is_static_asset_path key then
        Some
          {
            status = 404;
            headers = [ ("cache-control", "no-store") ];
            body = "";
          }
      else Some { status = 404; headers = []; body = "" }
    else
    let shell =
      Option.value (Openapi.web_shell_text ())
        ~default:
          "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta \
           charset=\"utf-8\">\n<meta name=\"viewport\" \
           content=\"width=device-width, initial-scale=1\">\n<title>OpenCode</title>\n</head>\n<body>\n<div \
           id=\"root\"></div>\n<script>window.__OPENCODE_API__ \
           = \"/api\";</script>\n</body>\n</html>\n"
    in
    (* Bundle precedence: an explicitly configured disk bundle
       (OPENCODE_WEB_DIR / registered root with an index.html) is
       served whole — its missing assets 404 rather than mixing
       with embedded bytes. Otherwise the embedded bundle wins,
       and a sibling web/ directory fills any gaps. *)
    let explicit_index = web_explicit_disk_asset "index.html" in
    let index_html =
      match explicit_index with
      | Some _ as hit -> hit
      | None -> (
          match List.assoc_opt "index.html" !web_assets with
          | Some _ as hit -> hit
          | None -> (
              match web_disk_asset "index.html" with
              | Some _ as hit -> hit
              | None -> Some shell))
    in
    let files =
      ("index.html", Option.value index_html ~default:shell)
      :: List.remove_assoc "index.html" !web_assets
    in
    (* serveUI: a browser that takes brotli gets the embedded
       bytes as they are; the HTML stays decoded so CSP
       inspection can read the document directly. *)
    let encoded =
      if
        explicit_index = None && key <> "index.html"
        && Server9.accepts_brotli (header request "accept-encoding")
      then List.assoc_opt key !web_brotli_assets
      else None
    in
    let requested =
      if explicit_index <> None then web_explicit_disk_asset key
      else
        match encoded with
        | Some _ as hit -> hit
        | None -> (
            match List.assoc_opt key files with
            | Some _ as hit -> hit
            | None -> web_disk_asset key)
    in
    if key = "favicon.ico" && requested = None && explicit_index = None then
      if request.method_ <> "GET" && request.method_ <> "HEAD" then
        Some { status = 405; headers = []; body = "" }
      else
        Some
          {
            status = 200;
            headers =
              [
                ("content-type", "image/vnd.microsoft.icon");
                ( "cache-control",
                  "public, max-age=31536000, immutable" );
                ("vary", "accept-encoding, Origin");
              ];
            body = (if request.method_ = "HEAD" then "" else favicon_ico);
          }
    (* favicon.ico is not in the original static set: a bundle
       without one falls back to the shell (the synthesized icon
       above only stands in for our embedded bundle). *)
    else if
      key <> "favicon.ico" && Server9.is_static_asset_path key
      && requested = None
    then
      Some
        {
          status = 404;
          headers = [ ("cache-control", "no-store") ];
          body = "";
        }
    else
      let name, file =
        match requested with
        | Some file -> (key, file)
        | None -> ("index.html", List.assoc "index.html" files)
      in
      if request.method_ <> "GET" && request.method_ <> "HEAD" then
        Some { status = 405; headers = []; body = "" }
      else
        let html = name = "index.html" in
        let etag =
          Server9.web_etag
            ~digest_hex:(Provider_bedrock.sha256_hex file)
            ~brotli:(encoded <> None)
        in
        let csp =
          if html then
            match Server9.theme_preload_script file with
            | Some script ->
                Server9.web_csp
                  ~hash:
                    (Provider_bedrock.base64_encode
                       (Provider_bedrock.sha256_raw script))
                  ()
            | None -> Server9.web_csp ()
          else Server9.web_csp ()
        in
        let headers =
          [
            ("content-type", Server9.asset_content_type name);
            ("cache-control", "no-cache");
            ("etag", etag);
            ("content-security-policy", csp);
            ("x-content-type-options", "nosniff");
          ]
          @ (if (not html) && List.mem_assoc name !web_brotli_assets
             then [ ("vary", "accept-encoding") ]
             else [])
          @ (if encoded <> None then [ ("content-encoding", "br") ]
             else [])
        in
        if
          Server9.if_none_match_matches (header request "if-none-match")
            etag
        then Some { status = 304; headers; body = "" }
        else
          Some
            {
              status = 200;
              headers;
              body = (if request.method_ = "HEAD" then "" else file);
            }

(* server/src/cors.ts sameHost: `new URL(origin).host === host`
   in a try/catch. The WHATWG URL parser normalizes the origin
   side -- scheme/host lowercased, default port and port
   leading zeros dropped, userinfo stripped, '?'/'#' terminate
   the authority, IPv4/IPv6 canonicalized -- and throws on a
   missing scheme, an empty special-scheme host, or a
   non-numeric/out-of-range port. The Host header side is
   compared raw by the caller. ASCII domains only: a non-ASCII
   host is lowercased byte-wise, not IDNA/punycode-encoded. *)
let url_host origin =
  let origin =
    String.to_seq origin
    |> Seq.filter (fun c -> c <> '\t' && c <> '\n' && c <> '\r')
    |> String.of_seq
  in
  let len = String.length origin in
  let first = ref 0 and last = ref len in
  while !first < !last && origin.[!first] <= ' ' do
    incr first
  done;
  while !last > !first && origin.[!last - 1] <= ' ' do
    decr last
  done;
  let origin = String.sub origin !first (!last - !first) in
  let len = String.length origin in
  let scheme_end =
    let rec scan i =
      if i >= len then None
      else
        match origin.[i] with
        | ':' when i > 0 -> Some i
        | 'a' .. 'z' | 'A' .. 'Z' -> scan (i + 1)
        | '0' .. '9' | '+' | '-' | '.' when i > 0 -> scan (i + 1)
        | _ -> None
    in
    scan 0
  in
  match scheme_end with
  | None -> None
  | Some colon ->
      let scheme =
        String.lowercase_ascii (String.sub origin 0 colon)
      in
      let rest =
        String.sub origin (colon + 1) (len - colon - 1)
      in
      let special =
        List.mem scheme [ "http"; "https"; "ws"; "wss"; "ftp"; "file" ]
      in
      let default_port =
        match scheme with
        | "http" | "ws" -> Some 80
        | "https" | "wss" -> Some 443
        | "ftp" -> Some 21
        | _ -> None
      in
      let starts_slashes s =
        String.length s >= 2 && s.[0] = '/' && s.[1] = '/'
      in
      let authority_source =
        if scheme = "file" then
          if starts_slashes rest then
            Some (String.sub rest 2 (String.length rest - 2))
          else Some ""
        else if special then
          (* special authority ignore-slashes state *)
          let i = ref 0 in
          while
            !i < String.length rest
            && (rest.[!i] = '/' || rest.[!i] = '\\')
          do
            incr i
          done;
          Some (String.sub rest !i (String.length rest - !i))
        else if starts_slashes rest then
          Some (String.sub rest 2 (String.length rest - 2))
        else None (* opaque path: host is "" *)
      in
      (match authority_source with
       | None -> Some ""
       | Some source ->
           let stop =
             let rec scan i =
               if i >= String.length source then i
               else
                 match source.[i] with
                 | '/' | '?' | '#' -> i
                 | '\\' when special -> i
                 | _ -> scan (i + 1)
             in
             scan 0
           in
           let authority = String.sub source 0 stop in
           let hostport =
             match String.rindex_opt authority '@' with
             | Some i ->
                 String.sub authority (i + 1)
                   (String.length authority - i - 1)
             | None -> authority
           in
           (* split host and port; a bracketed IPv6 host keeps
              its brackets in URL.host *)
           let host_port =
             if hostport <> "" && hostport.[0] = '[' then
               match String.index_opt hostport ']' with
               | Some close ->
                   let host = String.sub hostport 0 (close + 1) in
                   let tail =
                     String.sub hostport (close + 1)
                       (String.length hostport - close - 1)
                   in
                   if tail = "" then Some (host, None)
                   else if tail.[0] = ':' then
                     Some
                       ( host,
                         Some
                           (String.sub tail 1 (String.length tail - 1)) )
                   else None
               | None -> None
             else
               match String.index_opt hostport ':' with
               | Some i ->
                   Some
                     ( String.sub hostport 0 i,
                       Some
                         (String.sub hostport (i + 1)
                            (String.length hostport - i - 1)) )
               | None -> Some (hostport, None)
           in
           (match host_port with
            | None -> None
            | Some (host, port_text) ->
                let port =
                  match port_text with
                  | None | Some "" -> Some None
                  | Some text ->
                      if
                        String.for_all
                          (fun c -> c >= '0' && c <= '9')
                          text
                      then
                        let value =
                          String.fold_left
                            (fun acc c ->
                              min 65536
                                ((acc * 10) + Char.code c - Char.code '0'))
                            0 text
                        in
                        if value > 65535 then None else Some (Some value)
                      else None
                in
                (match port with
                 | None -> None
                 | Some port ->
                     let parse_ipv4_number text =
                       let radix, digits =
                         if
                           String.length text >= 2
                           && text.[0] = '0'
                           && (text.[1] = 'x' || text.[1] = 'X')
                         then
                           (16, String.sub text 2 (String.length text - 2))
                         else if
                           String.length text >= 2 && text.[0] = '0'
                         then (8, String.sub text 1 (String.length text - 1))
                         else (10, text)
                       in
                       if digits = "" then
                         if radix = 10 then None else Some 0
                       else
                         let value c =
                           match c with
                           | '0' .. '9' -> Char.code c - Char.code '0'
                           | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
                           | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
                           | _ -> -1
                         in
                         let rec go i acc =
                           if i >= String.length digits then Some acc
                           else
                             let v = value digits.[i] in
                             if v < 0 || v >= radix then None
                             else
                               go (i + 1)
                                 (min 4294967296 ((acc * radix) + v))
                         in
                         go 0 0
                     in
                     let parse_ipv4 host =
                       let parts = String.split_on_char '.' host in
                       let parts =
                         match List.rev parts with
                         | "" :: (_ :: _ as rest) -> List.rev rest
                         | _ -> parts
                       in
                       if List.length parts > 4 || parts = [] then None
                       else
                         let numbers =
                           List.fold_right
                             (fun part acc ->
                               match (parse_ipv4_number part, acc) with
                               | Some n, Some rest -> Some (n :: rest)
                               | _ -> None)
                             parts (Some [])
                         in
                         (match numbers with
                          | None -> None
                          | Some numbers ->
                              let count = List.length numbers in
                              let rec check = function
                                | [] -> true
                                | [ last ] ->
                                    last
                                    < int_of_float
                                        (256. ** float_of_int (5 - count))
                                | n :: rest -> n <= 255 && check rest
                              in
                              if not (check numbers) then None
                              else
                                let address =
                                  List.fold_left
                                    (fun (acc, i) n ->
                                      ( acc
                                        + n
                                          * int_of_float
                                              (256.
                                              ** float_of_int
                                                   (if i = count - 1
                                                    then 0
                                                    else 3 - i)),
                                        i + 1 ))
                                    (0, 0) numbers
                                  |> fst
                                in
                                Some
                                  (Printf.sprintf "%d.%d.%d.%d"
                                     (address / 16777216)
                                     (address / 65536 mod 256)
                                     (address / 256 mod 256)
                                     (address mod 256)))
                     in
                     let ends_in_number host =
                       let parts = String.split_on_char '.' host in
                       let parts =
                         match List.rev parts with
                         | "" :: (_ :: _ as rest) -> List.rev rest
                         | _ -> parts
                       in
                       match List.rev parts with
                       | [] -> false
                       | last :: _ ->
                           last <> ""
                           && (String.for_all
                                 (fun c -> c >= '0' && c <= '9')
                                 last
                              || parse_ipv4_number last <> None)
                     in
                     let parse_ipv6 text =
                       (* text without brackets; returns the
                          canonical serialization or None *)
                       let pieces = Array.make 8 0 in
                       let parse_piece s =
                         if s = "" || String.length s > 4 then None
                         else
                           let value c =
                             match c with
                             | '0' .. '9' -> Char.code c - Char.code '0'
                             | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
                             | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
                             | _ -> -1
                           in
                           let rec go i acc =
                             if i >= String.length s then Some acc
                             else
                               let v = value s.[i] in
                               if v < 0 then None
                               else go (i + 1) ((acc * 16) + v)
                           in
                           go 0 0
                       in
                       let parse_ipv4_tail s =
                         match String.split_on_char '.' s with
                         | [ a; b; c; d ] ->
                             let part p =
                               if
                                 p = "" || String.length p > 3
                                 || not
                                      (String.for_all
                                         (fun ch ->
                                           ch >= '0' && ch <= '9')
                                         p)
                                 || (String.length p > 1 && p.[0] = '0')
                               then None
                               else
                                 let v = int_of_string p in
                                 if v > 255 then None else Some v
                             in
                             (match (part a, part b, part c, part d) with
                              | Some a, Some b, Some c, Some d ->
                                  Some ((a * 256) + b, (c * 256) + d)
                              | _ -> None)
                         | _ -> None
                       in
                       let fill side =
                         (* one side of "::" (or the whole address
                            when there is no "::"): piece list, an
                            IPv4 tail counting as two pieces *)
                         if side = "" then Some []
                         else
                           let parts = String.split_on_char ':' side in
                           let rec go = function
                             | [] -> Some []
                             | [ last ] when String.contains last '.' -> (
                                 match parse_ipv4_tail last with
                                 | Some (hi, lo) -> Some [ hi; lo ]
                                 | None -> None)
                             | part :: rest -> (
                                 match (parse_piece part, go rest) with
                                 | Some n, Some ns -> Some (n :: ns)
                                 | _ -> None)
                           in
                           go parts
                       in
                       let compressed =
                         let rec find i =
                           if i + 1 >= String.length text then None
                           else if text.[i] = ':' && text.[i + 1] = ':'
                           then Some i
                           else find (i + 1)
                         in
                         find 0
                       in
                       let assembled =
                         match compressed with
                         | None -> (
                             match fill text with
                             | Some ns when List.length ns = 8 -> Some ns
                             | _ -> None)
                         | Some i ->
                             let left = String.sub text 0 i in
                             let right =
                               String.sub text (i + 2)
                                 (String.length text - i - 2)
                             in
                             (match (fill left, fill right) with
                                | Some l, Some r
                                  when List.length l + List.length r <= 7
                                  ->
                                    Some
                                      (l
                                      @ List.init
                                          (8 - List.length l
                                         - List.length r)
                                          (fun _ -> 0)
                                      @ r)
                                | _ -> None)
                       in
                       match assembled with
                       | None -> None
                       | Some ns ->
                           List.iteri (fun i n -> pieces.(i) <- n) ns;
                           (* longest zero run of length >= 2 *)
                           let best_start = ref (-1)
                           and best_len = ref 0 in
                           let i = ref 0 in
                           while !i < 8 do
                             if pieces.(!i) = 0 then begin
                               let start = !i in
                               while !i < 8 && pieces.(!i) = 0 do
                                 incr i
                               done;
                               if !i - start > !best_len then begin
                                 best_start := start;
                                 best_len := !i - start
                               end
                             end
                             else incr i
                           done;
                           let buf = Buffer.create 39 in
                           let ignore0 = ref false in
                           for i = 0 to 7 do
                             if
                               !ignore0 && pieces.(i) = 0
                             then ()
                             else if
                               i = !best_start && !best_len >= 2
                             then begin
                               Buffer.add_string buf
                                 (if i = 0 then "::" else ":");
                               ignore0 := true
                             end
                             else begin
                               ignore0 := false;
                               Buffer.add_string buf
                                 (Printf.sprintf "%x" pieces.(i));
                               if i < 7 then Buffer.add_char buf ':'
                             end
                           done;
                           Some (Buffer.contents buf)
                     in
                     let normalized_host =
                       if host <> "" && host.[0] = '[' then
                         let inner =
                           String.sub host 1 (String.length host - 2)
                         in
                         match parse_ipv6 inner with
                         | Some text -> Some ("[" ^ text ^ "]")
                         | None -> None
                       else if special then
                         (* percent-decode only: '+' stays literal
                            in a host, unlike form query decoding *)
                         let decoded =
                           let buf = Buffer.create (String.length host) in
                           let hex c =
                             match c with
                             | '0' .. '9' -> Char.code c - Char.code '0'
                             | 'a' .. 'f' ->
                                 Char.code c - Char.code 'a' + 10
                             | 'A' .. 'F' ->
                                 Char.code c - Char.code 'A' + 10
                             | _ -> -1
                           in
                           let rec go i =
                             if i < String.length host then
                               if
                                 host.[i] = '%' && i + 2 < String.length host
                                 && hex host.[i + 1] >= 0
                                 && hex host.[i + 2] >= 0
                               then begin
                                 Buffer.add_char buf
                                   (Char.chr
                                      ((hex host.[i + 1] * 16)
                                      + hex host.[i + 2]));
                                 go (i + 3)
                               end
                               else begin
                                 Buffer.add_char buf host.[i];
                                 go (i + 1)
                               end
                           in
                           go 0;
                           Buffer.contents buf
                         in
                         if scheme = "file" && decoded = "" then Some ""
                         else if
                           scheme = "file"
                           && String.lowercase_ascii decoded = "localhost"
                         then Some ""
                         else if decoded = "" then None
                         else if ends_in_number decoded then
                           parse_ipv4 decoded
                         else if
                           String.exists
                             (fun c ->
                               c <= ' '
                               || List.mem c
                                    [
                                      '#'; '%'; '/'; ':'; '<'; '>'; '?';
                                      '@'; '['; '\\'; ']'; '^'; '|';
                                    ])
                             decoded
                         then None
                         else Some (String.lowercase_ascii decoded)
                       else if
                         (* opaque host: case kept, forbidden host
                            codepoints still throw *)
                         String.exists
                           (fun c ->
                             c <= ' '
                             || List.mem c
                                  [
                                    '#'; '/'; ':'; '<'; '>'; '?'; '@';
                                    '['; '\\'; ']'; '^'; '|';
                                  ])
                           host
                       then None
                       else Some host
                     in
                     (match normalized_host with
                      | None -> None
                      | Some host ->
                          Some
                            (match port with
                             | Some value when Some value <> default_port ->
                                 host ^ ":" ^ string_of_int value
                             | _ -> host)))))

let same_host_origin ~origin ~host =
  match url_host origin with Some value -> value = host | None -> false

(* server/src/cors.ts isAllowedCorsOrigin + Effect
   HttpMiddleware.cors (maxAge 86400): preflight answers 204
   before auth/routing, allowed origins echo back, every
   response varies on Origin. --cors extras register here. *)
let cors_origins : string list ref = ref []
let set_cors_origins origins = cors_origins := origins

let cors_origin_allowed origin =
  let starts prefix =
    String.length origin >= String.length prefix
    && String.sub origin 0 (String.length prefix) = prefix
  in
  starts "http://localhost:" || starts "http://127.0.0.1:"
  || starts "oc://renderer"
  || origin = "tauri://localhost" || origin = "http://tauri.localhost"
  || origin = "https://tauri.localhost"
  || List.mem origin !cors_origins
  ||
  (* ^https://([a-z0-9-]+\.)*opencode\.ai$ *)
  let suffix = ".opencode.ai" in
  starts "https://"
  &&
  let host = String.sub origin 8 (String.length origin - 8) in
  host = "opencode.ai"
  || (String.length host > String.length suffix
      && String.sub host
           (String.length host - String.length suffix)
           (String.length suffix)
         = suffix
      &&
      let labels =
        String.sub host 0 (String.length host - String.length suffix)
      in
      (* every label non-empty [a-z0-9-]+, as the regex *)
      String.split_on_char '.' labels
      |> List.for_all (fun label ->
             label <> ""
             && String.for_all
                  (fun c ->
                    (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
                    || c = '-')
                  label))

let cors_headers request =
  match header request "origin" with
  (* An empty Origin header echoes back empty (dual-serve
     v2.5.1, par168); a missing one gets no header. *)
  | Some origin when origin = "" || cors_origin_allowed origin ->
      (* exposedHeaders etag/vary (2.6.6, server fetch/process) *)
      [
        ("access-control-allow-origin", origin);
        ("access-control-expose-headers", "etag, vary");
      ]
  | _ -> []

let preflight_response request =
  {
    status = 204;
    headers =
      (* CORS middleware order (dual-serve v2.5.1, par201):
         allow-origin first, then vary, methods, max-age,
         allow-headers; x-preflight keeps render_response from
         reordering this middleware-owned block. *)
      cors_headers request
      @ [ ( "vary",
            match header request "access-control-request-headers" with
            | Some _ -> "Origin, Access-Control-Request-Headers"
            | None -> "Origin" );
          ("access-control-allow-methods", "GET, HEAD, PUT, PATCH, POST, DELETE");
          ("access-control-max-age", "86400") ]
      @ (match header request "access-control-request-headers" with
         | Some headers -> [ ("access-control-allow-headers", headers) ]
         | None -> [ ("access-control-allow-headers", "") ])
      @ [ ("x-preflight", "") ];
    body = "";
  }


(* Endpoints declaring a payload in protocol/groups/*.ts; payload
   decode (and its 415) only happens for these. *)
let payload_operations =
  [
    "artifacts.create";
    "artifacts.update";
    "automation.create";
    "automation.update";
    "blob.create";
    "blob.update";
    "config.update";
    "credential.create";
    "credential.update";
    "fs.unwatch";
    "fs.watch";
    "fs.write";
    "generate.decisions";
    "generate.image";
    "generate.speech";
    "generate.text";
    "generate.textLegacy";
    "generate.transcription";
    "generate.video.create";
    "integration.command.connect";
    "integration.connect.external";
    "integration.connect.key";
    "integration.oauth.complete";
    "integration.oauth.connect";
    "integration.wellknown.add";
    "machine.add";
    "machine.update";
    "mcp.add";
    "mcp.app.call";
    "mcp.app.resource";
    "permission.saved.update";
    "persistentPty.create";
    "persistentPty.update";
    "plugin.check";
    "plugin.update";
    "project.update";
    "pty.create";
    "pty.update";
    "push.device.register";
    "push.device.session.set";
    "push.device.update";
    "push.session.set";
    "push.settings.set";
    "rpc.call";
    "secret.set";
    "session.command";
    "session.compact";
    "session.create";
    "session.environment";
    "session.fork";
    "session.form.create";
    "session.form.reply";
    "session.generate";
    "session.import";
    "session.inbox.update";
    "session.instructions.entry.put";
    "session.move";
    "session.permission.create";
    "session.permission.reply";
    "session.prompt";
    "session.revert.stage";
    "session.shell";
    "session.skill";
    "session.switchAgent";
    "session.switchModel";
    "session.synthetic";
    "session.update";
    "session.view";
    "shell.create";
    "space.subscribe";
    "space.sync";
    "space.unsubscribe";
    "space.write";
    "voice.session";
    "worktree.create";
    "worktree.refresh";
    "worktree.remove";
    "websearch.query";
  ]

let route_has_payload operation =
  let bare =
    if
      String.length operation > 13
      && String.sub operation 0 13 = "experimental."
    then String.sub operation 13 (String.length operation - 13)
    else operation
  in
  List.mem bare payload_operations

(* request-site.ts requestPathname(url): a leading-slash url is
   kept as-is (so //api/... folds to /api/... below, it is not
   an authority); any other url loses a leading scheme://host
   only when the // comes before the first single slash
   (the anchored regex in the original). The pathname ends
   at the first ? ; or #.
   decodeURI then decodes percent escapes except the reserved
   set ; / ? : @ & = + $ , # (so %2F stays encoded and never
   folds into a segment boundary); a malformed escape or
   invalid UTF-8 makes decodeURI throw and the raw text is
   used undecoded. Finally duplicate slashes collapse to one,
   including a trailing run (which stays a single slash). *)
let request_pathname url =
  let n = String.length url in
  let without_origin =
    if n > 0 && url.[0] = '/' then url
    else
      let rec scan i =
        if i < n && url.[i] <> '/' then scan (i + 1) else i
      in
      let i = scan 0 in
      if i + 1 < n && url.[i] = '/' && url.[i + 1] = '/' then
        let rec authority_end j =
          if j < n && url.[j] <> '/' then authority_end (j + 1) else j
        in
        let j = authority_end (i + 2) in
        String.sub url j (n - j)
      else url
  in
  let raw =
    let cut =
      List.fold_left
        (fun acc c ->
          match String.index_opt without_origin c with
          | Some i -> min acc i
          | None -> acc)
        (String.length without_origin) [ '?'; ';'; '#' ]
    in
    String.sub without_origin 0 cut
  in
  let hex c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> -1
  in
  (* The byte of the %XX escape at [i], or -1. *)
  let escape_byte i =
    if i + 2 < String.length raw && raw.[i] = '%' then
      let hi = hex raw.[i + 1] and lo = hex raw.[i + 2] in
      if hi >= 0 && lo >= 0 then (hi * 16) + lo else -1
    else -1
  in
  let decode_uri () =
    let buf = Buffer.create (String.length raw) in
    let rec go i =
      if i >= String.length raw then Some (Buffer.contents buf)
      else if raw.[i] <> '%' then begin
        Buffer.add_char buf raw.[i];
        go (i + 1)
      end
      else
        let byte = escape_byte i in
        if byte < 0 then None
        else if byte < 0x80 then begin
          if String.contains ";/?:@&=+$,#" (Char.chr byte) then
            Buffer.add_substring buf raw i 3
          else Buffer.add_char buf (Char.chr byte);
          go (i + 3)
        end
        else
          (* A multi-byte UTF-8 sequence of escapes, strictly
             valid (no overlong forms, surrogates, or values
             past U+10FFFF), as decodeURI requires. *)
          let length =
            if byte >= 0xc2 && byte <= 0xdf then 2
            else if byte >= 0xe0 && byte <= 0xef then 3
            else if byte >= 0xf0 && byte <= 0xf4 then 4
            else 0
          in
          if length = 0 then None
          else
            let bytes =
              List.init length (fun k -> escape_byte (i + (3 * k)))
            in
            let second = List.nth bytes 1 in
            let valid =
              List.for_all (fun b -> b >= 0x80 && b <= 0xbf)
                (List.tl bytes)
              && (byte <> 0xe0 || second >= 0xa0)
              && (byte <> 0xed || second <= 0x9f)
              && (byte <> 0xf0 || second >= 0x90)
              && (byte <> 0xf4 || second <= 0x8f)
            in
            if not valid then None
            else begin
              List.iter
                (fun b -> Buffer.add_char buf (Char.chr b))
                bytes;
              go (i + (3 * length))
            end
    in
    go 0
  in
  let decoded = Option.value (decode_uri ()) ~default:raw in
  let buf = Buffer.create (String.length decoded) in
  let prev_slash = ref false in
  String.iter
    (fun c ->
      if c = '/' then begin
        if not !prev_slash then Buffer.add_char buf c;
        prev_slash := true
      end
      else begin
        Buffer.add_char buf c;
        prev_slash := false
      end)
    decoded;
  Buffer.contents buf

(* request-site.ts: cross-site/same-site browser requests to /api
   are rejected (navigate, or a non-allowed Origin), except the
   artifact view surface. Runs before authorization. The check
   reads the raw request target, not the router's decoded path:
   //api/... and /%61pi/... are API paths here. *)
let request_site_rejected request =
  match header request "sec-fetch-site" with
  | Some ("cross-site" | "same-site") ->
      let pathname =
        String.lowercase_ascii
          (request_pathname
             (Option.value (header request "x-raw-path")
                ~default:request.path))
      in
      let starts prefix =
        String.length pathname >= String.length prefix
        && String.sub pathname 0 (String.length prefix) = prefix
      in
      if pathname <> "/api" && not (starts "/api/") then false
      else if
        let prefix = "/api/experimental/artifacts/" in
        starts prefix
        &&
        let rest =
          String.sub pathname (String.length prefix)
            (String.length pathname - String.length prefix)
        in
        match String.index_opt rest '/' with
        | Some i when i > 0 ->
            let tail = String.sub rest i (String.length rest - i) in
            tail = "/view"
            || (String.length tail >= 6
                && String.sub tail 0 6 = "/view/")
        | _ -> false
      then false
      else if header request "sec-fetch-mode" = Some "navigate" then
        true
      else
        (match header request "origin" with
         | None -> false
         | Some origin ->
             (* cors.ts isAllowedRequestOrigin: an empty Origin
                is allowed like an absent one; sameHost compares
                the WHATWG-normalized URL host (par797). *)
             let same_host =
               match header request "host" with
               | Some host when host <> "" ->
                   same_host_origin ~origin ~host
               | _ -> false
             in
             not
               (origin = "" || same_host
              || cors_origin_allowed origin))
  | _ -> false

(* Effect HttpApi payload decode: a body whose content-type is
   not application/json is a plain-text 415. Raw-body routes
   (blob upload) accept any content-type; bodyless routes
   ignore the header entirely (location.reload probe). *)
let unsupported_content_type request route =
  match header request "content-type" with
  | None -> None
  | Some content_type ->
      let media =
        match String.index_opt content_type ';' with
        | Some i -> trim (String.sub content_type 0 i)
        | None -> trim content_type
      in
      if
        String.lowercase_ascii media = "application/json"
        || route.Protocol.operation = "experimental.blob.create"
        || route.Protocol.operation = "experimental.fs.write"
        || not (route_has_payload route.Protocol.operation)
      then None
      else
        Some
          {
            status = 415;
            headers = [ ("content-type", "text/plain") ];
            body = "Unsupported content-type: " ^ media;
          }

(* Generic plugin web upstream (Plugin_web_proxy): a
   registered plugin web process owns its prefixes and the
   credential-gated shared paths; the core only proxies,
   exchanges the entry token for the serve session cookie,
   and bounces the root / loopback entry. No registration
   = None here and native routing is unchanged. *)
let plugin_web_response ?password request =
  let loopback = remote_loopback request in
  let is_authorized = authorized ?password request in
  match
    Plugin_web_proxy.decide ~method_:request.method_
      ~path:request.path ~query:request.query
      ~headers:request.headers ~loopback
      ~authorized:is_authorized
      ~site_rejected:(request_site_rejected request)
  with
  | Plugin_web_proxy.No_match -> None
  | Plugin_web_proxy.Not_found ->
      Some { status = 404; headers = []; body = "" }
  | Plugin_web_proxy.Unauthorized -> Some (unauthorized request)
  | Plugin_web_proxy.Root_redirect (_, location)
  | Plugin_web_proxy.Loopback_entry (_, location) ->
      Some
        {
          status = 302;
          headers =
            [ ("location", location); ("cache-control", "no-store") ];
          body = "";
        }
  | Plugin_web_proxy.Token_exchange (entry, token) ->
      let cookie_headers =
        match password with
        | None | Some "" -> []
        | Some expected -> (
            let port =
              match !server_port with
              | Some port -> Some port
              | None -> (
                  match header request "host" with
                  | Some host -> (
                      match String.rindex_opt host ':' with
                      | Some i ->
                          int_of_string_opt
                            (String.sub host (i + 1)
                               (String.length host - i - 1))
                      | None -> None)
                  | None -> None)
            in
            match
              ( port,
                Server_auth.issue_session
                  {
                    Server_auth.password = Some expected;
                    username = "opencode";
                  }
                  ~now_ms:
                    (int_of_float (Unix.gettimeofday () *. 1000.)) )
            with
            | Some port, Some session ->
                [
                  ( "set-cookie",
                    Printf.sprintf
                      "opencode_session_%d=%s; Path=/; HttpOnly; \
                       SameSite=Lax; Max-Age=%d"
                      port session
                      Server_auth.session_cookie_seconds );
                ]
            | _ -> [])
      in
      let location =
        match entry.Plugin_web_proxy.token_exchange with
        | Some exch -> exch.Plugin_web_proxy.exchange_path
        | None -> "/"
      in
      let credential_cookie =
        match entry.Plugin_web_proxy.token_exchange with
        | Some exch ->
            [
              ( "set-cookie",
                exch.Plugin_web_proxy.exchange_cookie ^ "=" ^ token
                ^ "; Path=/; HttpOnly; SameSite=Lax" );
            ]
        | None -> []
      in
      Some
        {
          status = 302;
          headers =
            [ ("location", location); ("cache-control", "no-store") ]
            @ cookie_headers @ credential_cookie;
          body = "";
        }
  | ( Plugin_web_proxy.Proxy_prefix entry
    | Plugin_web_proxy.Proxy_gated entry ) as decision -> (
      let gated =
        match decision with
        | Plugin_web_proxy.Proxy_gated _ -> true
        | _ -> false
      in
      match
        Plugin_web_proxy.proxy entry ~method_:request.method_
          ~path:request.path ~query:request.query
          ~headers:request.headers ~body:request.body ~loopback
          ~authorized:is_authorized ~host_port:!server_port
      with
      | Plugin_web_proxy.Response (status, headers, body) ->
          (* Shell for an authorized browser also plants the
             plugin credential cookie, so front-end boot
             calls are recognized as plugin traffic. *)
          let credential_cookie =
            match entry.Plugin_web_proxy.token_exchange with
            | Some exch
              when (not gated) && status = 200 && is_authorized
                   && (request.path
                       = exch.Plugin_web_proxy.exchange_path
                      || request.path
                         = exch.Plugin_web_proxy.exchange_path ^ "/")
              -> (
                match Plugin_web_proxy.state_token entry with
                | Some token ->
                    [
                      ( "set-cookie",
                        exch.Plugin_web_proxy.exchange_cookie ^ "="
                        ^ token
                        ^ "; Path=/; HttpOnly; SameSite=Lax" );
                    ]
                | None -> [])
            | _ -> []
          in
          Some
            {
              status;
              headers =
                headers @ [ ("cache-control", "no-store") ]
                @ credential_cookie;
              body;
            }
      | Plugin_web_proxy.Fallthrough ->
          if gated then None
          else Some { status = 404; headers = []; body = "" }
      | Plugin_web_proxy.Upstream_down ->
          if gated then None
          else Some { status = 404; headers = []; body = "" })

let rec handle_inner ?password ~(handler : handler) request =
  (* protocol/groups/server.ts isPairingConnectURL:
     ^/auth/connect/[^/]+$ exactly for the auth exemption.
     A trailing slash is not exempt (401 unauthenticated, code
     not consumed) but still routes when authorized; an extra
     segment is not a pairing URL. Other methods on the exact
     URL skip auth and 404. *)
  let connect_prefix = "/auth/connect/" in
  (* The auth mount is exact but the connect segment matches
     case-insensitively, like the api router (par164). *)
  let is_connect_path =
    String.length request.path > String.length connect_prefix
    && String.sub request.path 0 6 = "/auth/"
    && String.lowercase_ascii
         (String.sub request.path 6 (String.length connect_prefix - 6))
       = "connect/"
  in
  if is_connect_path then
    let code =
      String.sub request.path (String.length connect_prefix)
        (String.length request.path - String.length connect_prefix)
    in
    if String.contains code '/' then
      (* Trailing slashes only: the router still matches
         server.connect (empty segments collapse) and an
         authorized request redeems the code, but the pairing
         auth exemption does not apply (par195 dual-serve).
         An extra segment is a bare 404 when authorized. *)
      let trimmed =
        let rec strip_end i =
          if i > 0 && code.[i - 1] = '/' then strip_end (i - 1) else i
        in
        String.sub code 0 (strip_end (String.length code))
      in
      if trimmed <> "" && not (String.contains trimmed '/') then
        if authorized ?password request then
          if request.method_ <> "GET" && request.method_ <> "HEAD" then
            { status = 404; headers = []; body = "" }
          else handle_inner_dispatch ?password ~handler request
        else unauthorized request
      else if authorized ?password request then
        { status = 404; headers = []; body = "" }
      else unauthorized request
    else if request.method_ <> "GET" && request.method_ <> "HEAD" then
      { status = 404; headers = []; body = "" }
    else handle_inner_dispatch ?password ~handler request
  else handle_inner_dispatch ?password ~handler request

and handle_inner_dispatch ?password ~(handler : handler) request =
  (* Plugin web dispatch callback: the upstream process
     calls /api over HTTP with its registration secret;
     those requests skip the proxy (no loop), count as
     authorized, and may read the generic host queries. *)
  if Plugin_web_proxy.dispatch_secret_ok ~headers:request.headers
  then
    if
      String.length request.path >= 14
      && String.sub request.path 0 14 = "/__plugin-web/"
    then
      match
        Plugin_web_proxy.generic_query ~method_:request.method_
          ~path:request.path ~body:request.body
      with
      | Some (status, json) -> json_response ~status json
      | None -> { status = 404; headers = []; body = "" }
    else handle_inner_dispatch_native ~handler request
  else
    match plugin_web_response ?password request with
    | Some response -> response
    | None -> handle_inner_dispatch_native ?password ~handler request

and handle_inner_dispatch_native ?password ~(handler : handler) request =
  (* Web UI before authentication, but API routes win: a path
     the protocol knows is never the shell. Leading duplicate
     slashes collapse in segment matching, as in the original
     router (//api/info and //openapi.json route, par162
     dual-serve). *)
  let collapsed_path =
    let rec strip i =
      if i < String.length request.path && request.path.[i] = '/' then
        strip (i + 1)
      else i
    in
    "/" ^ String.sub request.path (strip 0)
            (String.length request.path - strip 0)
  in
  match
    ( Protocol.match_route ~method_:request.method_ ~path:request.path,
      allowed_methods request.path )
  with
  | None, [] -> (
      match web_ui_response ?password request with
      | Some response -> response
      | None ->
          if not (authorized ?password request) then
            unauthorized request
          else if
            request.method_ = "GET" && collapsed_path = "/openapi.json"
          then openapi_response ()
          else { status = 404; headers = []; body = "" })
  | _ ->
      (* authorization.ts: pairing connect skips credential checks;
         its handler validates the code. *)
      let pairing =
        match
          Protocol.match_route ~method_:request.method_ ~path:request.path
        with
        | Some (route, _) -> route.Protocol.operation = "server.connect"
        | None -> false
      in
      if (not pairing) && not (authorized ?password request) then
        unauthorized request
      else if
        (not (bad_path_segment request))
        &&
        (match
           Protocol.match_route ~method_:request.method_ ~path:request.path
         with
        | Some (route, _) ->
            (* Session permission routes and saved update/remove do
               not activate the named location: a missing/file/NUL
               directory is ignored there (dual-serve par169),
               unlike the global permission/form lists. *)
            (not
               (List.mem route.Protocol.operation
                  [
                    "session.permission.create";
                    "session.permission.list";
                    "session.permission.get";
                    "session.permission.reply";
                    "permission.saved.update";
                    "permission.saved.remove";
                  ]))
            && List.mem route.Protocol.group
                 [
                   "server.agent"; "server.command"; "server.config";
                   "server.flag"; "server.form"; "server.fs";
                   "server.integration"; "server.mcp"; "server.model";
                   "server.permission"; "server.plugin";
                   "server.provider"; "server.pty"; "server.reference";
                   "server.shell"; "server.skill"; "server.vcs";
                   "server.websearch";
                 ]
        | None -> false)
        &&
        (* The named location is normalized lexically before
           activation (Node path.normalize): "proj/.." is ".",
           "a/../missing" reports as "missing" (par182
           dual-serve). *)
        let directory =
          match query_param request "location[directory]" with
          | Some directory when directory <> "" ->
              Some (Config_discovery.node_normalize directory)
          | _ -> (
              match header request "x-opencode-directory" with
              | Some directory when directory <> "" ->
                  Some
                    (Config_discovery.node_normalize
                       (decode_uri_component_or_raw directory))
              | _ -> None)
        in
        match directory with
        | Some directory ->
            not
              (try Sys.is_directory directory with Sys_error _ -> false)
        | None -> false
      then
        let directory =
          Config_discovery.node_normalize
            (match query_param request "location[directory]" with
             | Some directory when directory <> "" -> directory
             | _ ->
                 decode_uri_component_or_raw
                   (Option.value (header request "x-opencode-directory")
                      ~default:""))
        in
        (* Location activation: a missing directory is
           LocationNotFoundError, but an existing non-directory
           throws during activation and surfaces as UnknownError
           (par141 dual-serve skill/command/model list). A NUL in
           the directory also throws (fs stat rejects it) instead
           of reporting not-found (par165). *)
        Debug_log.logf "location check dir=%S is_dir=%b exists=%b" directory
          (try Sys.is_directory directory with _ -> false)
          (Sys.file_exists directory);
        if
          String.contains directory '\x00'
          || Sys.file_exists directory
          (* A symlink loop stats as ELOOP, not ENOENT: the
             original's realpath throws and surfaces UnknownError,
             while a dangling symlink is LocationNotFoundError
             (dual-serve par187). *)
          ||
          (try
             ignore (Unix.stat directory);
             false
           with Unix.Unix_error (Unix.ELOOP, _, _) -> true | _ -> false)
        then
          json_response ~status:500
            (Json.Object
               [
                 ("_tag", Json.String "UnknownError");
                 ( "message",
                   Json.String
                     "Server failed to handle the request. Check server \
                      logs for details." );
                 ( "ref",
                   Json.String
                     (Printf.sprintf "err_%08x" (Random.int 0x10000000)) );
               ])
        else
          json_response ~status:404
            (Json.Object
               [
                 ("_tag", Json.String "LocationNotFoundError");
                 ( "location",
                   Json.Object [ ("directory", Json.String directory) ] );
                 ( "message",
                   Json.String ("Location not found: " ^ directory) );
               ])
      else
        match
          Protocol.match_route ~method_:request.method_ ~path:request.path
        with
        | Some (route, params) -> (
            let params =
              (* Path params decode as decodeURIComponent: %XX
                 only, '+' stays literal (query decoding turns
                 '+' into a space; the router does not). *)
              List.map
                (fun (k, v) ->
                  ( k,
                    let buf = Buffer.create (String.length v) in
                    let hex c =
                      match c with
                      | '0' .. '9' -> Char.code c - Char.code '0'
                      | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
                      | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
                      | _ -> -1
                    in
                    let rec go i =
                      if i < String.length v then
                        if
                          v.[i] = '%' && i + 2 < String.length v
                          && hex v.[i + 1] >= 0 && hex v.[i + 2] >= 0
                        then begin
                          Buffer.add_char buf
                            (Char.chr
                               ((hex v.[i + 1] * 16) + hex v.[i + 2]));
                          go (i + 3)
                        end
                        else begin
                          Buffer.add_char buf v.[i];
                          go (i + 1)
                        end
                    in
                    go 0;
                    Buffer.contents buf ))
                params
            in
            match unsupported_content_type request route with
            | Some response -> response
            | None -> (
            match
              (try handler request route params
               with exn -> Some (defect_response request exn))
            with
            | Some response -> response
            | None ->
                if route.Protocol.operation = "event.subscribe" then
                  event_response request
                else
                  defect_response request
                    (Failure ("No handler for " ^ route.Protocol.operation))))
        | None
          when request.method_ = "GET"
               && collapsed_path = "/openapi.json" ->
            openapi_response ()
        | None -> (
            match allowed_methods request.path with
            | [] -> { status = 404; headers = []; body = "" }
            | _
              when String.length collapsed_path >= 5
                   && String.sub collapsed_path 0 5 = "/api/" ->
                (* HttpApi router: unmatched method is a plain 404 *)
                { status = 404; headers = []; body = "" }
            | methods ->
                let base =
                  error_response "UnknownError" "Method Not Allowed"
                in
                {
                  base with
                  status = 405;
                  headers =
                    ("allow", String.concat ", " methods) :: base.headers;
                })

(* HttpMiddleware.compression: server preference br, then gzip,
   then deflate (par803), never for no-transform /
   already-encoded / tiny / empty responses. *)
let gzip_body body =
  match Platform.Which.which ~bin:(Platform.Paths.current ()).bin "gzip" with
  | None -> None
  | Some gzip -> (
      try
        let stdin_read, stdin_write = Unix.pipe ~cloexec:true () in
        let stdout_read, stdout_write = Unix.pipe ~cloexec:true () in
        (* /dev/null, not the terminal: gzip errors must not leak
           into the TUI (the original compresses in-process). *)
        let devnull =
          Unix.openfile Platform.Process.devnull_path [ Unix.O_WRONLY; Unix.O_CLOEXEC ] 0o600
        in
        let pid =
          Platform.Process.create_process gzip [| gzip; "-cn" |] stdin_read stdout_write
            devnull
        in
        Unix.close devnull;
        Unix.close stdin_read;
        Unix.close stdout_write;
    let writer =
      Thread.create
        (fun () ->
          (try
             let bytes = Bytes.of_string body in
             let rec go offset =
               if offset < Bytes.length bytes then
                 let n =
                   Unix.write stdin_write bytes offset
                     (Bytes.length bytes - offset)
                 in
                 go (offset + n)
             in
             go 0
           with _ -> ());
          try Unix.close stdin_write with _ -> ())
        ()
    in
    let buf = Buffer.create (String.length body / 2) in
    let chunk = Bytes.create 16384 in
    let rec read_all () =
      let n = Unix.read stdout_read chunk 0 (Bytes.length chunk) in
      if n > 0 then begin
        Buffer.add_subbytes buf chunk 0 n;
        read_all ()
      end
    in
    read_all ();
    Unix.close stdout_read;
    Thread.join writer;
        (match Unix.waitpid [] pid with
         | _, Unix.WEXITED 0 -> Some (Buffer.contents buf)
         | _ -> None)
      with _ -> None)

(* Effect internal/compression.ts parseAcceptEncoding +
   negotiate (par804, strict member shape first seen in
   dual-serve v2.5.1 par168): split on commas, trim and
   lowercase each member, spaces/tabs around ";" are
   normalized away, empty members are skipped, and every
   remaining member must be "token" or "token;q=<qvalue>"
   with token chars a-z0-9!#$%&'*+.^_`|~- and qvalue
   0[.[0-9]{0,3}] / 1[.0{0,3}] (trailing dot legal). Any
   malformed member makes the whole header absent. Members
   land in a map, so a duplicate coding's last member wins.
   A coding's quality is its explicit member if present,
   else the "*" wildcard member; negotiation walks the
   server preference br, gzip, deflate and takes the first
   positive quality. Only positivity is kept per coding. *)
let parse_accept_encoding request =
  let token_char c =
    (c >= 'a' && c <= 'z')
    || (c >= '0' && c <= '9')
    || String.contains "!#$%&'*+.^_`|~-" c
  in
  let qvalue_positive q =
    let digits str =
      String.length str <= 3
      && String.for_all (fun c -> c >= '0' && c <= '9') str
    in
    match String.split_on_char '.' q with
    | [ "0" ] -> Some false
    | [ "1" ] -> Some true
    | [ "0"; frac ] when digits frac ->
        Some (String.exists (fun c -> c <> '0') frac)
    | [ "1"; frac ] when digits frac && String.for_all (fun c -> c = '0') frac ->
        Some true
    | _ -> None
  in
  match header request "accept-encoding" with
  | None -> None
  | Some value ->
      let accepted = ref [] in
      let malformed = ref false in
      List.iter
        (fun part ->
          let member = trim (String.lowercase_ascii part) in
          if member <> "" then
            let record token positive =
              accepted :=
                (token, positive) :: List.remove_assoc token !accepted
            in
            match String.split_on_char ';' member |> List.map trim with
            | [ token ]
              when token <> "" && String.for_all token_char token ->
                record token true
            | [ token; param ]
              when token <> "" && String.for_all token_char token
                   && String.length param > 2
                   && String.sub param 0 2 = "q=" -> (
                match
                  qvalue_positive
                    (String.sub param 2 (String.length param - 2))
                with
                | Some positive -> record token positive
                | None -> malformed := true)
            | _ -> malformed := true)
        (String.split_on_char ',' value);
      if !malformed then None else Some !accepted

let accepts_encoding request name =
  match parse_accept_encoding request with
  | None -> false
  | Some accepted -> (
      match List.assoc_opt name accepted with
      | Some positive -> positive
      | None -> (
          match List.assoc_opt "*" accepted with
          | Some positive -> positive
          | None -> false))

let accepts_gzip request = accepts_encoding request "gzip"

let negotiate_encoding request =
  List.find_opt (accepts_encoding request) [ "br"; "gzip"; "deflate" ]

(* Brotli (par803): pure-OCaml stored-meta-block stream
   (RFC 7932): WBITS=16, then uncompressed meta-blocks of at
   most 65536 bytes (ISLAST=0, MNIBBLES=0, MLEN-1 in 16 bits,
   ISUNCOMPRESSED=1, byte align, raw bytes), ending in a last
   empty meta-block. No external brotli binary or library is
   assumed (the gzip path's binary may be absent too, and
   linking libbrotli would break the platform packages), so
   the br body carries the payload verbatim with a few bytes
   of overhead per 64 KiB instead of the original's ratio;
   content-encoding, negotiation and Vary match. *)
let brotli_body body =
  let buf = Buffer.create (String.length body + 16) in
  let pending = ref 0 in
  let pending_bits = ref 0 in
  let put value count =
    pending := !pending lor (value lsl !pending_bits);
    pending_bits := !pending_bits + count;
    while !pending_bits >= 8 do
      Buffer.add_char buf (Char.chr (!pending land 0xff));
      pending := !pending lsr 8;
      pending_bits := !pending_bits - 8
    done
  in
  let align () =
    if !pending_bits > 0 then put 0 (8 - !pending_bits)
  in
  put 0 1;
  let length = String.length body in
  let rec chunks offset =
    if offset < length then begin
      let chunk = min 65536 (length - offset) in
      put 0 1;
      put 0 2;
      put (chunk - 1) 16;
      put 1 1;
      align ();
      Buffer.add_substring buf body offset chunk;
      chunks (offset + chunk)
    end
  in
  chunks 0;
  put 1 1;
  put 1 1;
  align ();
  Buffer.contents buf

(* zlib-wrapped deflate from the gzip stream: strip the 10-byte
   gzip header (no name/extra from gzip -cn) and 8-byte trailer,
   prepend the zlib header, append Adler-32 of the body. The
   original prefers br, then gzip, then deflate (par168/803);
   deflate covers the br-and-gzip-refused case. *)
let deflate_body body =
  match gzip_body body with
  | Some gz when String.length gz > 18 ->
      let a = ref 1 and b = ref 0 in
      String.iter
        (fun c ->
          a := (!a + Char.code c) mod 65521;
          b := (!b + !a) mod 65521)
        body;
      let adler = (!b lsl 16) lor !a in
      let raw =
        String.sub gz 10 (String.length gz - 18)
      in
      Some
        ("\x78\x9c" ^ raw
        ^ String.init 4 (fun i ->
              Char.chr ((adler lsr (24 - (8 * i))) land 0xff)))
  | _ -> None


(* --- 2.6.6 server HTTP batch (par208) --- *)

(* middleware/etag.ts: weak ETag + If-None-Match 304 for buffered
   JSON catalog GET/HEAD (<= 2 MiB), before compression so the
   validator hashes uncompressed bytes and 304 skips gzip. *)
let etag_cacheable_paths =
  [
    "/api/config";
    "/api/config/shell";
    "/api/model";
    "/api/provider";
    "/api/agent";
    "/api/skill";
    "/api/project";
    "/api/location";
  ]

let etag_vary_headers = [ "Accept-Encoding"; "Authorization"; "X-OpenCode-Directory" ]

let base64url_nopad raw =
  let alphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
  in
  let buf = Buffer.create 44 in
  let n = String.length raw in
  let rec go i =
    if i + 3 <= n then begin
      let a = Char.code raw.[i]
      and b = Char.code raw.[i + 1]
      and c = Char.code raw.[i + 2] in
      Buffer.add_char buf alphabet.[a lsr 2];
      Buffer.add_char buf alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      Buffer.add_char buf alphabet.[((b land 15) lsl 2) lor (c lsr 6)];
      Buffer.add_char buf alphabet.[c land 63];
      go (i + 3)
    end
    else if i + 2 = n then begin
      let a = Char.code raw.[i] and b = Char.code raw.[i + 1] in
      Buffer.add_char buf alphabet.[a lsr 2];
      Buffer.add_char buf alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      Buffer.add_char buf alphabet.[(b land 15) lsl 2]
    end
    else if i + 1 = n then begin
      let a = Char.code raw.[i] in
      Buffer.add_char buf alphabet.[a lsr 2];
      Buffer.add_char buf alphabet.[(a land 3) lsl 4]
    end
  in
  go 0;
  Buffer.contents buf

(* Strict RFC 9110 weak comparison (etag.ts matchesIfNoneMatch):
   malformed lists never match, even with a matching member. *)
let etag_matches_if_none_match header etag =
  match header with
  | None -> false
  | Some header ->
      let trimmed = trim header in
      if trimmed = "*" then true
      else
        let strip_weak tag =
          if
            String.length tag >= 2
            && (String.sub tag 0 2 = "W/" || String.sub tag 0 2 = "w/")
          then String.sub tag 2 (String.length tag - 2)
          else tag
        in
        let target = strip_weak etag in
        let n = String.length trimmed in
        let rec loop i matched =
          let rec skip_ws_comma i =
            if i < n && (trimmed.[i] = ' ' || trimmed.[i] = '\t' || trimmed.[i] = ',')
            then skip_ws_comma (i + 1)
            else i
          in
          let i = skip_ws_comma i in
          if i >= n then matched
          else
            let i =
              if
                i + 1 < n
                && (trimmed.[i] = 'W' || trimmed.[i] = 'w')
                && trimmed.[i + 1] = '/'
              then i + 2
              else i
            in
            if i >= n || trimmed.[i] <> '"' then false
            else
              match String.index_from_opt trimmed (i + 1) '"' with
              | None -> false
              | Some close ->
                  let matched =
                    matched || String.sub trimmed i (close - i + 1) = target
                  in
                  let rec skip_ws i =
                    if i < n && (trimmed.[i] = ' ' || trimmed.[i] = '\t')
                    then skip_ws (i + 1)
                    else i
                  in
                  let i = skip_ws (close + 1) in
                  if i < n && trimmed.[i] <> ',' then false
                  else loop i matched
        in
        loop 0 false

let etag_merge_vary existing =
  match existing with
  | None -> String.concat ", " etag_vary_headers
  | Some value when trim value = "" -> String.concat ", " etag_vary_headers
  | Some value ->
      let tokens =
        String.split_on_char ',' value
        |> List.map trim
        |> List.filter (fun t -> t <> "")
      in
      if List.mem "*" tokens then "*"
      else
        let seen = List.map String.lowercase_ascii tokens in
        let extra =
          List.filter
            (fun h -> not (List.mem (String.lowercase_ascii h) seen))
            etag_vary_headers
        in
        String.concat ", " (tokens @ extra)

let etag_no_store cache_control =
  (* /(?:^|[\s,])no-store(?:$|[\s,=;])/i *)
  let lower = String.lowercase_ascii cache_control in
  let n = String.length lower in
  let rec find i =
    if i + 8 > n then false
    else if String.sub lower i 8 = "no-store" then
      let before_ok =
        i = 0
        || (match lower.[i - 1] with ' ' | '\t' | '\n' | '\r' | ',' -> true | _ -> false)
      in
      let after_ok =
        i + 8 = n
        || (match lower.[i + 8] with
            | ' ' | '\t' | '\n' | '\r' | ',' | '=' | ';' -> true
            | _ -> false)
      in
      (before_ok && after_ok) || find (i + 1)
    else find (i + 1)
  in
  find 0

let etag_is_json content_type =
  match content_type with
  | None -> false
  | Some value ->
      let media =
        match String.index_opt value ';' with
        | Some i -> String.sub value 0 i
        | None -> value
      in
      let media = String.lowercase_ascii (trim media) in
      media = "application/json"
      || (String.length media > 5
          && String.sub media (String.length media - 5) 5 = "+json")

(* Returns (response, applied). HEAD arrives here already routed
   as GET with x-original-method, like the original middleware
   seeing HEAD. *)
let etag_middleware request response =
  let max_bytes = 2 * 1024 * 1024 in
  if
    request.method_ <> "GET"
    || not (List.mem request.path etag_cacheable_paths)
    || response.status <> 200
    || List.mem_assoc "etag" response.headers
    || List.mem_assoc "content-encoding" response.headers
    || String.length response.body > max_bytes
    || not (etag_is_json (List.assoc_opt "content-type" response.headers))
  then (response, false)
  else
    let cache_control = List.assoc_opt "cache-control" response.headers in
    if
      match cache_control with
      | Some value -> etag_no_store value
      | None -> false
    then (response, false)
    else
      let etag =
        "W/\""
        ^ base64url_nopad (Provider_bedrock.sha256_raw response.body)
        ^ "\""
      in
      let headers =
        [
          ("etag", etag);
          ( "cache-control",
            Option.value cache_control ~default:"no-cache" );
          ("vary", etag_merge_vary (List.assoc_opt "vary" response.headers));
        ]
      in
      if etag_matches_if_none_match (header request "if-none-match") etag
      then ({ status = 304; headers; body = "" }, true)
      else
        ( {
            response with
            headers =
              List.filter
                (fun (name, _) ->
                  not
                    (List.mem name [ "etag"; "cache-control"; "vary" ]))
                response.headers
              @ headers;
          },
          true )

(* process.ts acceptsExplicitGzip: only an explicit gzip member
   with q > 0 counts (never * or br alone); any malformed member
   rejects the whole header; the last gzip member wins. *)
let accepts_explicit_gzip request =
  match header request "accept-encoding" with
  | None -> false
  | Some value ->
      let token_char c =
        (c >= 'a' && c <= 'z')
        || (c >= '0' && c <= '9')
        || String.contains "!#$%&'*+.^_`|~-" c
      in
      let valid_q q =
        (* 0(\.[0-9]{0,3})? | 1(\.0{0,3})? *)
        let digits s =
          String.length s <= 3
          && String.for_all (fun c -> c >= '0' && c <= '9') s
        in
        match String.split_on_char '.' q with
        | [ "0" ] -> Some 0.0
        | [ "1" ] -> Some 1.0
        | [ "0"; frac ] when digits frac ->
            Some (float_of_string ("0." ^ if frac = "" then "0" else frac))
        | [ "1"; frac ]
          when digits frac && String.for_all (fun c -> c = '0') frac ->
            Some 1.0
        | _ -> None
      in
      let quality = ref None in
      let malformed = ref false in
      List.iter
        (fun part ->
          let member =
            part |> trim |> String.lowercase_ascii
            |> String.split_on_char ';'
            |> List.map trim |> String.concat ";"
          in
          if member <> "" then
            match String.split_on_char ';' member with
            | [ token ]
              when token <> "" && String.for_all token_char token ->
                if token = "gzip" then quality := Some 1.0
            | [ token; param ]
              when token <> "" && String.for_all token_char token
                   && String.length param > 2
                   && String.sub param 0 2 = "q=" -> (
                match
                  valid_q (String.sub param 2 (String.length param - 2))
                with
                | Some q -> if token = "gzip" then quality := Some q
                | None -> malformed := true)
            | _ -> malformed := true)
        (String.split_on_char ',' value);
      (not !malformed)
      && (match !quality with Some q -> q > 0.0 | None -> false)

(* Incremental gzip stream for /api/event (process.ts
   compressEventStream, gzip level 6 + Z_SYNC_FLUSH per frame).
   No zlib binding here, so frames ride stored deflate blocks
   with an empty stored sync-flush block after each: a valid
   gzip stream any decoder emits incrementally, at identity
   size. *)
type gzip_stream = {
  mutable crc : int32;
  mutable size : int;
  mutable started : bool;
  mutable finished : bool;
}

let gzip_stream_create () =
  { crc = 0l; size = 0; started = false; finished = false }

let crc32_table =
  Array.init 256 (fun i ->
      let c = ref (Int32.of_int i) in
      for _ = 1 to 8 do
        c :=
          if Int32.logand !c 1l <> 0l then
            Int32.logxor 0xedb88320l (Int32.shift_right_logical !c 1)
          else Int32.shift_right_logical !c 1
      done;
      !c)

let crc32_update crc text =
  let crc = ref (Int32.lognot crc) in
  String.iter
    (fun ch ->
      let idx =
        Int32.to_int
          (Int32.logand (Int32.logxor !crc (Int32.of_int (Char.code ch))) 0xffl)
      in
      crc :=
        Int32.logxor crc32_table.(idx) (Int32.shift_right_logical !crc 8))
    text;
  Int32.lognot !crc

let gzip_stored_block buf ~final text =
  let n = String.length text in
  Buffer.add_char buf (if final then '\x01' else '\x00');
  Buffer.add_char buf (Char.chr (n land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
  let nlen = lnot n land 0xffff in
  Buffer.add_char buf (Char.chr (nlen land 0xff));
  Buffer.add_char buf (Char.chr ((nlen lsr 8) land 0xff));
  Buffer.add_string buf text

let gzip_stream_frame stream text =
  if stream.finished then ""
  else begin
    let buf = Buffer.create (String.length text + 32) in
    if not stream.started then begin
      stream.started <- true;
      Buffer.add_string buf "\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03"
    end;
    stream.crc <- crc32_update stream.crc text;
    stream.size <- stream.size + String.length text;
    let rec blocks offset =
      let remaining = String.length text - offset in
      if remaining > 65535 then begin
        gzip_stored_block buf ~final:false (String.sub text offset 65535);
        blocks (offset + 65535)
      end
      else
        gzip_stored_block buf ~final:false
          (String.sub text offset remaining)
    in
    blocks 0;
    (* Z_SYNC_FLUSH: empty stored block *)
    Buffer.add_string buf "\x00\x00\x00\xff\xff";
    Buffer.contents buf
  end

let gzip_stream_finish stream =
  if stream.finished then ""
  else begin
    stream.finished <- true;
    let buf = Buffer.create 32 in
    if not stream.started then begin
      stream.started <- true;
      Buffer.add_string buf "\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03"
    end;
    gzip_stored_block buf ~final:true "";
    let le32 value =
      for i = 0 to 3 do
        Buffer.add_char buf
          (Char.chr
             (Int32.to_int
                (Int32.logand
                   (Int32.shift_right_logical value (8 * i))
                   0xffl)))
      done
    in
    le32 stream.crc;
    le32 (Int32.of_int (stream.size land 0xffffffff));
    Buffer.contents buf
  end

(* Effect defaultCompressible (par802): the content type is
   normalized (lowercase, trim, parameters dropped) and only
   text/*, application/json, application/javascript,
   application/xml, image/svg+xml, application/wasm and types
   ending in +json/+xml compress; binary downloads such as
   octet-stream, png, zip or pdf stay raw. *)
let compressible_content_type value =
  let normalized = trim (String.lowercase_ascii value) in
  let media_type =
    match String.index_opt normalized ';' with
    | Some index -> trim (String.sub normalized 0 index)
    | None -> normalized
  in
  let starts prefix =
    String.length media_type >= String.length prefix
    && String.sub media_type 0 (String.length prefix) = prefix
  in
  let ends suffix =
    String.length media_type >= String.length suffix
    && String.sub media_type
         (String.length media_type - String.length suffix)
         (String.length suffix)
       = suffix
  in
  starts "text/"
  || List.mem media_type
       [
         "application/json";
         "application/javascript";
         "application/xml";
         "image/svg+xml";
         "application/wasm";
       ]
  || ends "+json" || ends "+xml"

let response_compressible response =
  match List.assoc_opt "content-type" response.headers with
  | Some value -> compressible_content_type value
  | None -> false

let has_no_transform headers =
  let lower =
    String.lowercase_ascii
      (Option.value (List.assoc_opt "cache-control" headers) ~default:"")
  in
  let rec find i =
    i + 12 <= String.length lower
    && (String.sub lower i 12 = "no-transform" || find (i + 1))
  in
  find 0

let compress_response request response =
  (* HttpMiddleware.compression eligibility (par798): 1xx, 204,
     206 and 304 are never compressed (a Range slice keeps its
     raw bytes and content-range), an absent or non-compressible
     content-type (par802) is skipped, and Content-Encoding:
     identity opts out with the header stripped before sending. *)
  let identity_encoding =
    match List.assoc_opt "content-encoding" response.headers with
    | Some value -> String.lowercase_ascii (trim value) = "identity"
    | None -> false
  in
  if identity_encoding then
    {
      response with
      headers =
        List.filter
          (fun (name, _) -> name <> "content-encoding")
          response.headers;
    }
  else
  if
    response.status < 200 || response.status = 204
    || response.status = 206 || response.status = 304
    || List.mem_assoc "x-no-compress" response.headers
    || String.length response.body < 1024
    || not (response_compressible response)
    || List.mem_assoc "content-encoding" response.headers
    || has_no_transform response.headers
    || negotiate_encoding request = None
  then response
  else
    (* Server preference order br > gzip > deflate (par803):
       the first algorithm the client accepts with a positive
       q-value wins, whatever the q magnitudes or client
       order; wildcard, malformed-member and duplicate-member
       rules are par804's parse. *)
    let encoding, compressed =
      match negotiate_encoding request with
      | Some "br" -> ("br", Some (brotli_body response.body))
      | Some "gzip" -> ("gzip", gzip_body response.body)
      | _ -> ("deflate", deflate_body response.body)
    in
    match compressed with
    | None -> response
    | Some compressed ->
        (* wrapCompression (par805): a body that actually
           compressed is not byte-identical to the identity
           variant, so a strong ETag weakens -- any etag not
           already starting with the exact uppercase "W/" gets
           the prefix (a lowercase w/ tag included). Skips
           above return the response untouched, etag and all. *)
        let weaken_etag (name, value) =
          if
            name = "etag"
            && not
                 (String.length value >= 2
                 && String.sub value 0 2 = "W/")
          then (name, "W/" ^ value)
          else (name, value)
        in
        {
          response with
          headers =
            ("content-encoding", encoding)
            :: (response.headers
               |> List.filter (fun (name, _) -> name <> "content-length")
               |> List.map weaken_etag);
          body = compressed;
        }

let handle ?password ~(handler : handler) request =
  if request.method_ = "OPTIONS" then preflight_response request
  else if request_site_rejected request then
    let response =
      error_response "ForbiddenError" "Cross-site requests to the API are not allowed"
    in
    {
      response with
      headers =
        response.headers
        @ [ ("vary", "Origin, Accept-Encoding") ]
        @ cors_headers request;
    }
  else
    (* HEAD routes as GET; the original method rides along so
       fs Range (GET-only in the original) and the web shell
       can tell. The body is stripped but its length stays in
       content-length, except the shell whose HEAD response is
       empty with no synthesized length. *)
    let head = request.method_ = "HEAD" in
    let request =
      if head then
        {
          request with
          method_ = "GET";
          headers = ("x-original-method", "HEAD") :: request.headers;
        }
      else request
    in
    let response = handle_inner ?password ~handler request in
    (* ETag middleware before compression (2.6.6): validators hash
       uncompressed bytes, 304 skips gzip; cors then merges Origin
       into its Vary. *)
    let response, etag_applied = etag_middleware request response in
    let response =
      if etag_applied then
        {
          response with
          headers =
            List.map
              (fun (name, value) ->
                if name = "vary" && value <> "*" then
                  (name, value ^ ", Origin")
                else (name, value))
              response.headers;
        }
      else response
    in
    (* Compression early returns (par803): 204/304, an already
       present Content-Encoding (identity included) and
       Cache-Control: no-transform return from the middleware
       before Vary: Accept-Encoding is set, so CORS leaves
       Vary: Origin. Captured before the event fallback below
       adds its own encoding; the event stream itself keeps
       Accept-Encoding in its Vary either way
       (compressEventStream), so it is exempt. *)
    let compression_early_return =
      not
        (request.path = "/api/event" && request.method_ = "GET"
        && response.status = 200
        && List.assoc_opt "content-type" response.headers
           = Some "text/event-stream")
      && (response.status = 204 || response.status = 304
         || List.mem_assoc "content-encoding" response.headers
         || has_no_transform response.headers)
    in
    (* Buffered /api/event fallback: same compressEventStream
       rule as the streaming path (explicit gzip only, GET only). *)
    let response =
      if
        request.path = "/api/event" && request.method_ = "GET"
        && header request "x-original-method" = None
        && response.status = 200
        && List.assoc_opt "content-type" response.headers
           = Some "text/event-stream"
        && not (List.mem_assoc "content-encoding" response.headers)
        && accepts_explicit_gzip request
      then
        let stream = gzip_stream_create () in
        {
          response with
          headers =
            response.headers @ [ ("content-encoding", "gzip") ];
          body =
            gzip_stream_frame stream response.body
            ^ gzip_stream_finish stream;
        }
      else response
    in
    (* Compression runs before the HEAD body strip: the original
       answers HEAD with content-encoding and the compressed
       content-length (dual-serve v2.5.1, par149). *)
    let response = compress_response request response in
    let shell_head =
      head
      && (match Protocol.match_route ~method_:"GET" ~path:request.path with
          | None -> true
          | Some _ -> false)
      && not
           (String.length request.path >= 5
            && String.sub request.path 0 5 = "/api/")
    in
    let event_head =
      head
      && (match Protocol.match_route ~method_:"GET" ~path:request.path with
          | Some (route, _) -> route.operation = "event.subscribe"
          | None -> false)
      && response.status = 200
    in
    let empty_body = response.body = "" in
    let response =
      if event_head then
        {
          response with
          headers =
            List.filter
              (fun (name, _) -> name <> "content-length" && name <> "vary")
              response.headers
            @ [ ("vary", "Origin"); ("x-no-content-length", "") ];
          body = "";
        }
      else if head && response.body = "" then
        (* HEAD on an empty response (bare 404, 204): the original
           sends neither content-length nor chunked framing. *)
        {
          response with
          headers = response.headers @ [ ("x-no-content-length", "") ];
        }
      else if head && response.body <> "" then
        {
          response with
          headers =
            (if shell_head then
               List.filter
                 (fun (name, _) -> name <> "content-length")
                 response.headers
               @ [ ("x-no-content-length", "") ]
             else
               ("content-length", string_of_int (String.length response.body))
               :: List.filter
                    (fun (name, _) -> name <> "content-length")
                    response.headers);
          body = "";
        }
      else response
    in
    let vary =
      if List.mem_assoc "vary" response.headers then []
      else if
        empty_body || shell_head || compression_early_return
        || List.mem_assoc "x-no-compress" response.headers
        || response.status < 200 || response.status = 206
        || not (response_compressible response)
      then
        (* Empty responses (204 config.update, web-fallback 405,
           bare 404), the HEAD web shell and raw Uint8Array
           successes (skill.file) bypass the compression
           middleware in the original: Origin only (par164).
           1xx and 206 likewise return from compression
           untouched, so no Accept-Encoding enters the Vary
           (par798), and neither does an absent or
           non-compressible content type (par802), and neither
           do 204/304, already-encoded or no-transform
           responses (par803). HEAD on an api route keeps
           Accept-Encoding: its body was non-empty before the
           strip. *)
        [ ("vary", "Origin") ]
      else [ ("vary", "Origin, Accept-Encoding") ]
    in
    (* cors middleware overwrites, never duplicates, ACAO *)
    let headers =
      match cors_headers request with
      | [] -> response.headers
      | cors ->
          List.filter
            (fun (name, _) ->
              name <> "access-control-allow-origin")
            response.headers
          @ cors
    in
    {
      response with
      headers =
        headers @ vary
        @ (if header request "x-expect-unread" <> None then
             [ ("x-connection-close-first", "") ]
           else []);
    }

let reason = function
  | 100 -> "Continue"
  | 200 -> "OK"
  | 201 -> "Created"
  | 204 -> "No Content"
  | 206 -> "Partial Content"
  | 301 -> "Moved Permanently"
  | 302 -> "Found"
  | 304 -> "Not Modified"
  | 307 -> "Temporary Redirect"
  | 308 -> "Permanent Redirect"
  | 400 -> "Bad Request"
  | 401 -> "Unauthorized"
  | 403 -> "Forbidden"
  | 404 -> "Not Found"
  | 405 -> "Method Not Allowed"
  | 409 -> "Conflict"
  | 413 -> "Payload Too Large"
  | 415 -> "Unsupported Media Type"
  | 416 -> "Range Not Satisfiable"
  | 422 -> "Unprocessable Entity"
  | 431 -> "Request Header Fields Too Large"
  | 500 -> "Internal Server Error"
  | 501 -> "Not Implemented"
  | 502 -> "Bad Gateway"
  | 503 -> "Service Unavailable"
  | _ -> "Unknown"

let http_date_now () =
  let tm = Unix.gmtime (Unix.time ()) in
  let days = [| "Sun"; "Mon"; "Tue"; "Wed"; "Thu"; "Fri"; "Sat" |] in
  let months =
    [|
      "Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug"; "Sep";
      "Oct"; "Nov"; "Dec";
    |]
  in
  Printf.sprintf "%s, %02d %s %04d %02d:%02d:%02d GMT" days.(tm.tm_wday)
    tm.tm_mday months.(tm.tm_mon) (tm.tm_year + 1900) tm.tm_hour
    tm.tm_min tm.tm_sec

(* Keep-alive disposition (dual-serve v2.5.1, par201): HTTP/1.1
   stays open unless Connection: close; HTTP/1.0 always closes,
   even with Connection: keep-alive (the original answers
   Connection: close there, for the event stream and ordinary
   responses alike). *)
let keep_alive_of_request request =
  let tokens =
    match header request "connection" with
    | Some value ->
        String.split_on_char ',' value
        |> List.map (fun part -> trim (String.lowercase_ascii part))
    | None -> []
  in
  if header request "x-expect-unread" <> None then false
  else if List.mem "close" tokens then false
  else if header request "x-http-version" = Some "HTTP/1.0" then false
  else true

(* Wire framing (dual-serve v2.5.1, par201): handler headers in
   set order, then content-length, access-control-allow-origin,
   vary, content-encoding, and Node's own canonical-case Date /
   Connection / Keep-Alive: timeout=60 / Transfer-Encoding. An
   empty body with no length is a chunked stream (bare 404/405),
   except 204/304 and x-no-content-length (HEAD) which carry
   neither. A response with no headers at all is Node's bare
   parse-error answer: status line and Connection: close only.
   An unread Expect body puts a lowercase connection: close
   before Date (x-connection-close-first). *)
let render_response ?(keep_alive = false) response =
  if response.headers = [] && response.body = "" then
    Printf.sprintf "HTTP/1.1 %d %s\r\nConnection: close\r\n\r\n"
      response.status (reason response.status)
  else
    let pseudo name =
      List.mem name
        [
          "x-http-version";
          "x-original-method";
          "x-expect-unread";
          "x-raw-path";
          "x-ococ-remote-loopback";
          "x-plugin-web-spliced";
          "x-no-content-length";
          "x-no-compress";
          "x-chunked";
          "x-preflight";
          "x-connection-close-first";
        ]
    in
    let headers =
      List.filter (fun (name, _) -> not (pseudo name)) response.headers
    in
    let take name =
      List.filter (fun (other, _) -> other = name) headers
    in
    let no_length =
      List.mem_assoc "x-no-content-length" response.headers
      || response.status = 204 || response.status = 304
    in
    let chunked =
      List.mem_assoc "x-chunked" response.headers
      || (response.body = ""
          && (not no_length)
          && not (List.mem_assoc "content-length" headers))
    in
    let length_headers =
      match take "content-length" with
      | [] when (not chunked) && not no_length ->
          [ ("content-length", string_of_int (String.length response.body)) ]
      | explicit -> explicit
    in
    let ordered =
      if List.mem_assoc "x-preflight" response.headers then headers
      else
        let rest =
          List.filter
            (fun (name, _) ->
              not
                (List.mem name
                   [
                     "content-length";
                     "access-control-allow-origin";
                     "vary";
                     "content-encoding";
                     "date";
                   ]))
            headers
        in
        rest @ length_headers
        @ take "access-control-allow-origin" @ take "vary"
        @ take "content-encoding"
    in
    let buf = Buffer.create 256 in
    Printf.bprintf buf "HTTP/1.1 %d %s\r\n" response.status
      (reason response.status);
    List.iter
      (fun (name, value) -> Printf.bprintf buf "%s: %s\r\n" name value)
      ordered;
    let close_first =
      List.mem_assoc "x-connection-close-first" response.headers
    in
    if close_first then Buffer.add_string buf "connection: close\r\n";
    (match take "date" with
     | (_, value) :: _ -> Printf.bprintf buf "Date: %s\r\n" value
     | [] ->
         Printf.bprintf buf "Date: %s\r\n" (http_date_now ()));
    if not close_first then begin
      Buffer.add_string buf
        (if keep_alive then
           "Connection: keep-alive\r\nKeep-Alive: timeout=60\r\n"
         else "Connection: close\r\n")
    end;
    if chunked then begin
      Buffer.add_string buf "Transfer-Encoding: chunked\r\n\r\n";
      if response.body <> "" then
        Printf.bprintf buf "%x\r\n%s\r\n" (String.length response.body)
          response.body;
      Buffer.add_string buf "0\r\n\r\n"
    end
    else begin
      Buffer.add_string buf "\r\n";
      Buffer.add_string buf response.body
    end;
    Buffer.contents buf

(* Node defaults: maxHeaderSize 16KiB (431 beyond), headersTimeout
   65s (2.6.6; keepAliveTimeout 60s), requestTimeout 300s. Leftover pipelined bytes stash per fd
   for the next keep-alive request. *)
let max_header_bytes = 16 * 1024
let headers_timeout_seconds = 65.0
let request_timeout_seconds = 300.0

exception Header_too_large

(* Node answers an Expect header that is not 100-continue with a
   bare 417 before routing or auth (HTTP/1.1 only); the argument
   is the connection's keep-alive disposition (par179). *)
exception Expectation_failed of bool * bool

let expectation_failed_response keep_alive head =
  "HTTP/1.1 417 Expectation Failed\r\n" ^ "Date: " ^ http_date_now ()
  ^ "\r\n"
  ^ (if keep_alive then
       "Connection: keep-alive\r\nKeep-Alive: timeout=60\r\n"
     else "Connection: close\r\n")
  ^ (if head then "\r\n"
     else "Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n")

let leftover : (Unix.file_descr, string) Hashtbl.t = Hashtbl.create 16
let leftover_mutex = Mutex.create ()

let take_leftover fd =
  Mutex.lock leftover_mutex;
  let value = Hashtbl.find_opt leftover fd in
  Hashtbl.remove leftover fd;
  Mutex.unlock leftover_mutex;
  Option.value value ~default:""

let stash_leftover fd value =
  Mutex.lock leftover_mutex;
  if value = "" then Hashtbl.remove leftover fd
  else Hashtbl.replace leftover fd value;
  Mutex.unlock leftover_mutex

let read_request ?password fd =
  let started = Unix.gettimeofday () in
  let buf = Buffer.create 4096 in
  Buffer.add_string buf (take_leftover fd);
  let chunk = Bytes.create 16384 in
  let read_more deadline =
    let remaining = deadline -. Unix.gettimeofday () in
    if remaining <= 0. then raise (Unix.Unix_error (Unix.ETIMEDOUT, "read", ""));
    let readable, _, _ = Platform.Process.select [ fd ] [] [] remaining in
    if readable = [] then
      raise (Unix.Unix_error (Unix.ETIMEDOUT, "read", ""));
    let n = Unix.read fd chunk 0 (Bytes.length chunk) in
    if n = 0 then false
    else begin
      Buffer.add_subbytes buf chunk 0 n;
      true
    end
  in
  let find_terminator raw =
    let n = String.length raw in
    let rec find i =
      if i >= n then None
      else if
        raw.[i] = '\r' && i + 3 < n && raw.[i + 1] = '\n'
        && raw.[i + 2] = '\r' && raw.[i + 3] = '\n'
      then Some (i + 4)
      else if raw.[i] = '\n' && i + 1 < n && raw.[i + 1] = '\n' then
        Some (i + 2)
      else find (i + 1)
    in
    find 0
  in
  let rec await_headers () =
    let raw = Buffer.contents buf in
    match find_terminator raw with
    | Some head_len ->
        if head_len > max_header_bytes then raise Header_too_large
        else head_len
    | None ->
        if Buffer.length buf > max_header_bytes then
          raise Header_too_large
        else if read_more (started +. headers_timeout_seconds) then
          await_headers ()
        else if Buffer.length buf = 0 then raise End_of_file
        else Buffer.length buf
  in
  let head_len = await_headers () in
  let raw = Buffer.contents buf in
  (* Framing from the head alone: parse_request needs the whole
     body, so read the head fields directly here. A partial head
     (EOF/timeout before the blank line) gets its terminator
     synthesised, as the old pseudo-header append did. *)
  let head =
    let head = String.sub raw 0 head_len in
    let n = String.length head in
    if
      (n >= 4 && String.sub head (n - 4) 4 = "\r\n\r\n")
      || (n >= 2 && String.sub head (n - 2) 2 = "\n\n")
    then head
    else head ^ "\r\n\r\n"
  in
  let fields =
    String.split_on_char '\n' head
    |> List.filter_map (fun line ->
           match String.index_opt line ':' with
           | Some i ->
               Some
                 ( String.lowercase_ascii (trim (String.sub line 0 i)),
                   trim
                     (String.sub line (i + 1)
                        (String.length line - i - 1)) )
           | None -> None)
  in
  let field name = List.assoc_opt name fields in
  (* Expect handling (dual-serve v2.5.1, par179): Node answers a
     non-100-continue Expect with a bare 417 before routing/auth
     (HTTP/1.0 ignores the header). For 100-continue the framework
     only sends 100 and pulls the body when the route declares a
     payload and auth/content-type pass; every other request is
     answered from the head alone and the connection closes. *)
  let expect_unread = ref false in
  (* Request line exactly as parse_request sees it (par813):
     only the line's CR comes off, no whitespace trimming,
     so a padded request line cannot borrow a version or
     method here that parse_request would reject. *)
  let request_line =
    match String.split_on_char '\n' head with
    | first :: _ ->
        let n = String.length first in
        if n > 0 && first.[n - 1] = '\r' then String.sub first 0 (n - 1)
        else first
    | [] -> ""
  in
  let version =
    match String.split_on_char ' ' request_line with
    | [ _; _; version ] -> version
    | _ -> ""
  in
  let expect_values =
    List.filter_map
      (fun (name, value) -> if name = "expect" then Some value else None)
      fields
  in
  if expect_values <> [] then begin
    let tokens =
      expect_values
      |> List.concat_map (fun value ->
             String.split_on_char ',' value
             |> List.concat_map (String.split_on_char ';')
             |> List.concat_map (String.split_on_char ' ')
             |> List.concat_map (String.split_on_char '\t'))
      |> List.map (fun token -> trim (String.lowercase_ascii token))
      |> List.filter (fun token -> token <> "")
    in
    if not (List.mem "100-continue" tokens) then begin
      if version = "HTTP/1.1" then begin
        let connection =
          Option.value (field "connection") ~default:""
          |> String.lowercase_ascii
        in
        let keep_alive =
          not
            (String.split_on_char ',' connection
            |> List.exists (fun part -> trim part = "close"))
        in
        let method_ =
          match String.split_on_char ' ' request_line with
          | method_ :: _ -> method_
          | [] -> ""
        in
        raise (Expectation_failed (keep_alive, method_ = "HEAD"))
      end
      else expect_unread := true
    end;
    let reads_body =
      if !expect_unread then false
      else
      match parse_request ~expect_unread:true head
      with
      | Error _ -> false
      | Ok request -> (
          match
            Protocol.match_route ~method_:request.method_
              ~path:request.path
          with
          | Some (route, _) ->
              route_has_payload route.Protocol.operation
              && authorized ?password request
              && unsupported_content_type
                   { request with body = "x" }
                   route
                 = None
              && (route.Protocol.operation <> "experimental.fs.write"
                  ||
                  match header request "content-type" with
                  | Some content_type ->
                      let media =
                        match String.index_opt content_type ';' with
                        | Some i -> trim (String.sub content_type 0 i)
                        | None -> trim content_type
                      in
                      String.lowercase_ascii media
                      = "application/octet-stream"
                  | None -> false)
          | None -> false)
    in
    if reads_body && version = "HTTP/1.1" then begin
      let interim = "HTTP/1.1 100 Continue\r\n\r\n" in
      let bytes = Bytes.of_string interim in
      let rec write_all offset =
        if offset < Bytes.length bytes then
          let n = Unix.write fd bytes offset (Bytes.length bytes - offset) in
          write_all (offset + n)
      in
      try write_all 0 with _ -> ()
    end
    else if not reads_body then expect_unread := true
  end;
  let chunked =
    match field "transfer-encoding" with
    | Some value ->
        let lower = String.lowercase_ascii value in
        lower = "chunked"
        || (String.length lower > 8
            && String.sub lower (String.length lower - 8) 8 = ",chunked")
        || (String.length lower > 9
            && String.sub lower (String.length lower - 9) 9 = ", chunked")
    | None -> false
  in
  let content_length =
    (* Same merged-duplicate parsing as parse_request
       (par813); an invalid value frames as 0 so
       parse_request answers its bare 400 at once. *)
    match
      parse_content_lengths
        (List.filter_map
           (fun (name, value) ->
             if name = "content-length" then Some value else None)
           fields)
    with
    | Some (Some n) -> n
    | _ -> 0
  in
  let chunked_end raw =
    let n = String.length raw in
    let rec line_end i =
      if i >= n then None
      else if raw.[i] = '\n' then Some i
      else line_end (i + 1)
    in
    let rec go pos =
      match line_end pos with
      | None -> None
      | Some eol -> (
          let line = trim (String.sub raw pos (eol - pos)) in
          let size_text =
            match String.index_opt line ';' with
            | Some i -> trim (String.sub line 0 i)
            | None -> line
          in
          match int_of_string_opt ("0x" ^ size_text) with
          | None -> Some pos (* malformed: hand to parse_request *)
          | Some 0 ->
              (* trailers until a blank line *)
              let rec trailers pos =
                match line_end pos with
                | None -> None
                | Some eol ->
                    if trim (String.sub raw pos (eol - pos)) = "" then
                      Some (eol + 1)
                    else trailers (eol + 1)
              in
              trailers (eol + 1)
          | Some size ->
              let start = eol + 1 in
              if start + size > n then None
              else
                let after = start + size in
                let after =
                  if after + 1 < n && raw.[after] = '\r'
                     && raw.[after + 1] = '\n'
                  then after + 2
                  else if after < n && raw.[after] = '\n' then after + 1
                  else after
                in
                go after)
    in
    go head_len
  in
  let rec await_body () =
    let raw = Buffer.contents buf in
    let complete_end =
      if chunked then chunked_end raw
      else if String.length raw >= head_len + content_length then
        Some (head_len + content_length)
      else None
    in
    match complete_end with
    | Some total ->
        stash_leftover fd
          (String.sub raw total (String.length raw - total));
        String.sub raw 0 total
    | None ->
        if read_more (started +. request_timeout_seconds) then
          await_body ()
        else raw (* truncated: parse_request reports it *)
  in
  (* The unread-Expect state travels out of band, not as a
     header in the raw text, so a client cannot forge it
     (par809). Head alone when unread: parse_request skips the
     body-length check and keep-alive is forced off; buffered
     body bytes are discarded with the connection. *)
  if !expect_unread then begin
    stash_leftover fd "";
    (head, true)
  end
  else (await_body (), false)

let write_all fd s =
  let bytes = Bytes.of_string s in
  let rec go offset =
    if offset < Bytes.length bytes then
      let n = Unix.write fd bytes offset (Bytes.length bytes - offset) in
      go (offset + n)
  in
  go 0

(* Node binds by hostname: localhost and IPv6 literals resolve. *)
let listen ?(host = "127.0.0.1") ~port () =
  let host =
    if
      String.length host >= 2
      && host.[0] = '['
      && host.[String.length host - 1] = ']'
    then String.sub host 1 (String.length host - 2)
    else host
  in
  let infos =
    Unix.getaddrinfo host (string_of_int port)
      [ Unix.AI_SOCKTYPE Unix.SOCK_STREAM ]
  in
  match infos with
  | [] -> failwith ("cannot resolve host: " ^ host)
  | info :: _ ->
      let fd = Unix.socket info.Unix.ai_family Unix.SOCK_STREAM 0 in
      Unix.set_close_on_exec fd;
      Unix.setsockopt fd Unix.SO_REUSEADDR true;
      (try
         Unix.setsockopt fd Unix.IPV6_ONLY false
       with _ -> ());
      Unix.bind fd info.Unix.ai_addr;
      Unix.listen fd 128;
      fd

let port_of_socket fd =
  match Unix.getsockname fd with
  | Unix.ADDR_INET (_, port) -> port
  | _ -> 0

(* WebSocket upgrade hook (machine link): returns true when it took
   over the connection; the hook owns closing the fd then. Set by
   Server_gap, which owns the machine registry. *)
let upgrade_hook : (request -> Unix.file_descr -> bool) ref =
  ref (fun _ _ -> false)

(* One thread per connection; keep-alive loops until the client
   closes or asks to close. Parse failures are Node's bare 400,
   oversized headers its bare 431. *)
let peer_is_loopback client =
  try
    match Unix.getpeername client with
    | Unix.ADDR_INET (addr, _) ->
        let text = Unix.string_of_inet_addr addr in
        text = "::1" || text = "::ffff:127.0.0.1"
        || (String.length text >= 4
            && String.sub text 0 4 = "127.")
        || (String.length text >= 12
            && String.sub text 0 12 = "::ffff:127.")
    | Unix.ADDR_UNIX _ -> true
  with _ -> false

let mark_loopback (request : request) client =
  if peer_is_loopback client then
    { request with
      headers = ("x-ococ-remote-loopback", "1") :: request.headers }
  else request

let handle_client ?password ~(handler : handler) client =
  let upgraded = ref false in
  let remote_loopback = peer_is_loopback client in
  (try
     let rec loop () =
       match
         (try `Raw (read_request ?password client)
          with Expectation_failed (keep_alive, head) -> `Expect (keep_alive, head))
       with
       | `Expect (keep_alive, head) ->
           write_all client (expectation_failed_response keep_alive head);
           if keep_alive then loop ()
       | `Raw (raw, expect_unread) -> (
       match parse_request ~expect_unread raw with
       | Ok request when request.method_ = "CONNECT" ->
           (* No connect handler: Node destroys the socket. *)
           ()
       | Ok request
         when !upgrade_hook
                { request with
                  headers =
                    (if remote_loopback then
                       ("x-ococ-remote-loopback", "1")
                       :: request.headers
                     else request.headers) }
                client ->
           upgraded := true
       | Ok request ->
           let request =
             { request with
               headers =
                 (if remote_loopback then
                    ("x-ococ-remote-loopback", "1")
                    :: request.headers
                  else request.headers) }
           in
           let keep_alive = keep_alive_of_request request in
           write_all client
             (render_response ~keep_alive
                (handle ?password ~handler request));
           if keep_alive then loop ()
       | Error _ ->
           write_all client
             (render_response
                { status = 400; headers = []; body = "" }))
     in
     loop ()
   with
   | Header_too_large ->
       (try
          write_all client
            (render_response { status = 431; headers = []; body = "" })
        with _ -> ())
   | End_of_file -> ()
   | Unix.Unix_error _ -> () (* timeout / reset: drop the client *)
   | exn ->
       (try
          write_all client
            (render_response
               (defect_response
                  {
                    method_ = "";
                    path = "";
                    query = [];
                    headers = [];
                    body = "";
                  }
                  exn))
        with _ -> ()));
  stash_leftover client "";
  if not !upgraded then try Unix.close client with _ -> ()

let accept_one_async ?password ~(handler : handler) fd =
  let client, _ = Unix.accept ~cloexec:true fd in
  Thread.create (fun () -> handle_client ?password ~handler client) ()

let serve_n ?password ~(handler : handler) fd count =
  let threads =
    List.init count (fun _ -> accept_one_async ?password ~handler fd)
  in
  List.iter Thread.join threads

let serve ?password ~(handler : handler) ?host ~port () =
  let fd = listen ?host ~port () in
  while true do
    ignore (accept_one_async ?password ~handler fd)
  done
