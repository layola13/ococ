(* Face for Http_server: request/response types, header,
   query_param, percent_decode, trim and json_response verbatim
   from lib/http_server.ml; server_gap Stage A uses only those. *)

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

