(* serve experimental.blob.list query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/blob.ts ListQuery Struct { sessionID:
   optional Session.ID, mime: optional String, limit:
   NumberFromString -> PositiveInt optional, cursor:
   optional Blob.ListCursor (schema/src/blob-store.ts,
   branded String) }. Every field is a scalar on the wire,
   so a repeated or bracket key (sessionID[]=, mime[0]=,
   limit[foo]=, cursor[]=, plain+bracket mixes,
   percent-encoded brackets) decodes as an array/object
   and fails at its field -- Expected string, kind Query
   -- before the handler, in schema field order
   (sessionID, mime, limit, cursor; the scalar check beats
   the ses-prefix / integer / range checks of its own
   field and every later field). A query that decodes
   reaches the handler (200 list, InvalidCursorError for
   a garbage cursor). Unknown keys are ignored. Failures
   are collected so the red-probe count is visible. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let () =
  let dir = Filename.temp_file "blobq" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Server_gap.default_state.Server_gap.directory <- dir;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.6.6" store
  in
  let call path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let expect name path status needle =
    let r = call path in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status
         (String.sub r.body 0 (min 200 (String.length r.body))))
      (r.status = status && contains r.body needle)
  in
  let list query = "/api/experimental/blob" ^ query in
  (* Decoded queries reach the handler. *)
  expect "no query" (list "") 200 {|"data":[]|};
  expect "all fields" (list "?sessionID=ses_abc&mime=image/&limit=10") 200
    {|"data":[]|};
  expect "unknown keys ignored"
    (list "?bogus=1&bogus=2&bogus[]=3&limit=10") 200 {|"data":[]|};
  expect "garbage cursor handler" (list "?cursor=garbage") 400
    "InvalidCursorError";
  (* Existing value checks keep their wording/status. *)
  expect "sessionID prefix" (list "?sessionID=nope") 400
    {|Expected a string starting with \"ses\"\n  at [\"sessionID\"]|};
  expect "limit integer" (list "?limit=abc") 400
    {|Expected an integer\n  at [\"limit\"]|};
  expect "limit positive" (list "?limit=0") 400
    {|Expected a value greater than 0\n  at [\"limit\"]|};
  (* Repeated keys fail at their field. *)
  expect "dup sessionID" (list "?sessionID=ses_a&sessionID=ses_b") 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "dup mime" (list "?mime=image/&mime=video/") 400
    {|Expected string\n  at [\"mime\"]|};
  expect "dup limit" (list "?limit=10&limit=20") 400
    {|Expected string\n  at [\"limit\"]|};
  expect "dup cursor" (list "?cursor=a&cursor=b") 400
    {|Expected string\n  at [\"cursor\"]|};
  (* Bracket keys fail the same way, bracket-only included. *)
  expect "bracket sessionID" (list "?sessionID[]=ses_a") 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket index mime" (list "?mime[0]=image/") 400
    {|Expected string\n  at [\"mime\"]|};
  expect "bracket key limit" (list "?limit[foo]=10") 400
    {|Expected string\n  at [\"limit\"]|};
  expect "bracket cursor" (list "?cursor[]=a") 400
    {|Expected string\n  at [\"cursor\"]|};
  expect "encoded bracket mime" (list "?mime%5B%5D=image/") 400
    {|Expected string\n  at [\"mime\"]|};
  expect "encoded bracket cursor" (list "?cursor%5B0%5D=a") 400
    {|Expected string\n  at [\"cursor\"]|};
  (* Plain+bracket mixes, both orders. *)
  expect "plain+bracket sessionID"
    (list "?sessionID=ses_a&sessionID[]=ses_b") 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket+plain mime" (list "?mime[]=image/&mime=video/") 400
    {|Expected string\n  at [\"mime\"]|};
  expect "plain+bracket limit" (list "?limit=10&limit[]=20") 400
    {|Expected string\n  at [\"limit\"]|};
  expect "bracket+plain cursor" (list "?cursor[]=a&cursor=b") 400
    {|Expected string\n  at [\"cursor\"]|};
  (* Scalar shape beats its own field's value checks. *)
  expect "plain+bracket sessionID beats prefix"
    (list "?sessionID=nope&sessionID[]=ses_a") 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "plain+bracket limit beats integer" (list "?limit=abc&limit[]=1")
    400 {|Expected string\n  at [\"limit\"]|};
  expect "plain+bracket cursor beats invalid cursor"
    (list "?cursor=garbage&cursor[]=a") 400
    {|Expected string\n  at [\"cursor\"]|};
  (* Schema field order beats query order and later fields. *)
  expect "sessionID before cursor bracket"
    (list "?cursor[]=a&sessionID[]=ses_a") 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "mime before limit bracket" (list "?limit[]=10&mime[]=image/") 400
    {|Expected string\n  at [\"mime\"]|};
  expect "mime bracket before limit integer" (list "?limit=abc&mime[]=image/")
    400 {|Expected string\n  at [\"mime\"]|};
  expect "limit integer before cursor bracket" (list "?cursor[]=a&limit=abc")
    400 {|Expected an integer\n  at [\"limit\"]|};
  (* kind Query on the scalar rejection. *)
  expect "kind Query" (list "?cursor[]=a") 400 {|"kind":"Query"|};
  if !failures = [] then
    Printf.printf "test_serve_bloblist_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_bloblist_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
