(* Face for Http_server: request/response types, header,
   query_param, percent_decode, trim, json_response and (Stage F)
   error_response, base64_decode, server_port,
   credential_of_request, unauthorized, cookie_authorized and
   authorized verbatim from lib/http_server.ml. write_all is
   scripted: the fd is an int token and written bytes are logged
   (the lib loops Unix.write; a scripted errno raises the same
   Unix_error the lib would surface). *)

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

let json_response ?(status = 200) value =
  {
    status;
    headers = [ ("content-type", "application/json") ];
    body = Json.to_string value;
  }

(* --- Stage F additions --- *)

let error_response tag message =
  let status = Option.value (Protocol.error_status tag) ~default:500 in
  json_response ~status
    (Json.Object [ ("_tag", Json.String tag); ("message", Json.String message) ])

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

let authorized ?password request =
  match password with
  | None | Some "" -> true
  | Some expected ->
      let username, password = credential_of_request request in
      Server_auth.authorized ~username ~password
        { Server_auth.password = Some expected; username = "opencode" }
      || cookie_authorized request expected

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
      labels <> ""
      && String.for_all
           (fun c ->
             (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '-'
             || c = '.')
           labels)

let written : (int * string) list ref = ref []
let scripted_write_error : Unix.error option ref = ref None

let write_all fd s =
  match !scripted_write_error with
  | Some err -> raise (Unix.Unix_error (err, "write", ""))
  | None -> written := !written @ [ (fd, s) ]
