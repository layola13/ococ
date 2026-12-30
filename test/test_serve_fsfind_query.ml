(* serve fs.find query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/fs.ts FindQuery Struct
   { ...LocationQuery.fields,
     query: FileSystem.FindInput.fields.query (String),
     type: optional Literals ["file"; "directory"],
     limit: optional NumberFromString -> PositiveInt }.
   Every field is a scalar on the wire, so a repeated or
   bracket key (query[]=, type[0]=, limit[foo]=,
   plain+bracket mixes, percent-encoded brackets) decodes
   as an array/object and fails at its field -- Expected
   string for query/limit, the literal union for type,
   kind Query -- before the handler, in schema field order
   (location, query, type, limit; the scalar check on limit
   beats its integer/range check, and a bracket-only query
   is not Missing key). The scalar-location error
   (LocationQuery fields first) beats all of them. A query
   that decodes reaches the handler: in an empty directory
   the find is empty (200). Unknown keys are ignored.
   Failures are collected so the red-probe count is visible. *)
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
  let dir = Filename.temp_file "fsfind" "" in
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
  let find query = "/api/fs/find" ^ query in
  (* Decoded queries reach the handler: empty dir, empty find. *)
  expect "query only" (find "?query=zzz") 200 "\"data\":[]";
  expect "all fields" (find "?query=zzz&type=file&limit=3") 200
    "\"data\":[]";
  expect "empty query" (find "?query=&type=directory") 200 "\"data\":[]";
  expect "malformed percent query" (find "?query=%zz") 200 "\"data\":[]";
  expect "unknown keys ignored"
    (find "?query=zzz&bogus=1&bogus=2&bogus[]=3") 200 "\"data\":[]";
  expect "object location ok"
    (find "?location[directory]=&query=zzz") 200 "\"data\":[]";
  (* Existing value checks keep their wording. *)
  expect "missing query" (find "") 400
    {|Missing key\n  at [\"query\"]|};
  expect "missing query with type" (find "?type=file") 400
    {|Missing key\n  at [\"query\"]|};
  expect "bogus type" (find "?query=zzz&type=bogus") 400
    {|Expected \"file\" | \"directory\"\n  at [\"type\"]|};
  expect "limit non-integer" (find "?query=zzz&limit=abc") 400
    {|Expected an integer\n  at [\"limit\"]|};
  expect "limit zero" (find "?query=zzz&limit=0") 400
    {|Expected a value greater than 0\n  at [\"limit\"]|};
  (* Repeated keys already fail at their field. *)
  expect "dup query" (find "?query=a&query=b") 400
    {|Expected string\n  at [\"query\"]|};
  expect "dup type" (find "?query=zzz&type=file&type=directory") 400
    {|Expected \"file\" | \"directory\"\n  at [\"type\"]|};
  expect "dup limit" (find "?query=zzz&limit=1&limit=2") 400
    {|Expected string\n  at [\"limit\"]|};
  (* Scalar location beats every field error. *)
  expect "scalar location beats bracket query"
    (find "?location=/tmp&query[]=zzz") 400
    {|Expected object\n  at [\"location\"]|};
  expect "scalar location beats missing query" (find "?location=/tmp") 400
    {|Expected object\n  at [\"location\"]|};
  (* Bracket forms fail at their field, kind Query. *)
  let q_query = {|Expected string\n  at [\"query\"]|} in
  let q_type = {|Expected \"file\" | \"directory\"\n  at [\"type\"]|} in
  let q_limit = {|Expected string\n  at [\"limit\"]|} in
  List.iter
    (fun (name, query, wording) ->
      expect name (find ("?" ^ query)) 400 wording;
      expect (name ^ " kind") (find ("?" ^ query)) 400
        {|"kind":"Query"|})
    [
      ("query bracket only", "query[]=zzz", q_query);
      ("query bracket index only", "query[0]=zzz", q_query);
      ("query bracket key only", "query[foo]=zzz", q_query);
      ("query plain+bracket", "query=zzz&query[]=yyy", q_query);
      ("query bracket+plain", "query[]=yyy&query=zzz", q_query);
      ("query encoded bracket", "query%5B%5D=zzz", q_query);
      ("type bracket empty", "query=zzz&type[]=file", q_type);
      ("type bracket index", "query=zzz&type[0]=file", q_type);
      ("type bracket key", "query=zzz&type[foo]=file", q_type);
      ( "type plain+bracket",
        "query=zzz&type=file&type[]=directory",
        q_type );
      ( "type bracket+plain",
        "query=zzz&type[]=directory&type=file",
        q_type );
      ("type encoded bracket", "query=zzz&type%5B%5D=file", q_type);
      (* Scalar shape beats the type enum check. *)
      ("type bad plain+bracket", "query=zzz&type=bogus&type[]=file", q_type);
      ("limit bracket empty", "query=zzz&limit[]=3", q_limit);
      ("limit bracket index", "query=zzz&limit[0]=3", q_limit);
      ("limit bracket key", "query=zzz&limit[foo]=3", q_limit);
      ("limit plain+bracket", "query=zzz&limit=3&limit[]=4", q_limit);
      ("limit bracket+plain", "query=zzz&limit[]=4&limit=3", q_limit);
      ("limit encoded bracket", "query=zzz&limit%5B%5D=3", q_limit);
      (* Scalar shape beats the limit integer check. *)
      ("limit bad plain+bracket", "query=zzz&limit=abc&limit[]=3", q_limit);
    ];
  (* Schema field order wins over URL order: query, type,
     limit; earlier decode beats later value checks. *)
  let expect_field name query field absent =
    let r = call (find ("?" ^ query)) in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status
         (String.sub r.body 0 (min 200 (String.length r.body))))
      (r.status = 400
       && contains r.body (Printf.sprintf {|at [\"%s\"]|} field)
       && not (contains r.body (Printf.sprintf {|at [\"%s\"]|} absent)))
  in
  expect_field "bracket limit before bracket query in URL"
    "limit[]=3&query[]=zzz" "query" "limit";
  expect_field "plain+bracket query beats bracket type"
    "query=zzz&type[]=file&query[]=yyy" "query" "type";
  expect_field "bracket limit before bracket type in URL"
    "query=zzz&limit[]=3&type[]=file" "type" "limit";
  expect_field "bracket type beats bad limit value"
    "query=zzz&limit=abc&type[foo]=file" "type" "limit";
  expect_field "bracket limit beats bogus type"
    "query=zzz&type=bogus&limit[]=3" "type" "limit";
  expect_field "bracket query beats bogus type"
    "type=bogus&query[]=zzz" "query" "type";
  if !failures <> [] then begin
    Printf.eprintf "test_serve_fsfind_query: %d/%d failed\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_serve_fsfind_query ok (%d checks)\n" !total
