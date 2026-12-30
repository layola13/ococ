(* serve vcs.branch.list query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/vcs.ts BranchesQuery Struct
   { ...LocationQuery.fields, search: optional String,
     limit: optional NumberFromString -> PositiveInt }.
   Both fields are scalars on the wire, so a repeated or
   bracket key (search[]=, search[0]=, search[foo]=,
   plain+bracket mixes, percent-encoded brackets) decodes
   as an array/object and fails Expected string at the
   field (kind Query) before the handler, in schema field
   order (location, then search, then limit; the scalar
   check on limit beats its integer/range check). The
   scalar-location error (LocationQuery fields first) beats
   both. A query that decodes reaches the handler: in a
   non-git directory the branch list is empty (200).
   Unknown keys are ignored.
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
  let dir = Filename.temp_file "vcsbranch" "" in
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
  let branch query = "/api/vcs/branch" ^ query in
  (* Decoded queries reach the handler: non-git dir, empty list. *)
  expect "no query" (branch "") 200 "\"data\":[]";
  expect "search+limit" (branch "?search=main&limit=5") 200 "\"data\":[]";
  expect "empty search" (branch "?search=&limit=1") 200 "\"data\":[]";
  expect "malformed percent search" (branch "?search=%zz") 200
    "\"data\":[]";
  expect "unknown keys ignored" (branch "?bogus=1&bogus=2&bogus[]=3") 200
    "\"data\":[]";
  expect "object location ok"
    (branch "?location[directory]=&search=x") 200 "\"data\":[]";
  (* Existing value checks keep their wording. *)
  expect "limit zero" (branch "?limit=0") 400
    {|Expected a value greater than 0\n  at [\"limit\"]|};
  expect "limit non-integer" (branch "?limit=abc") 400
    {|Expected an integer\n  at [\"limit\"]|};
  (* Repeated keys already fail Expected string. *)
  expect "dup search" (branch "?search=a&search=b") 400
    {|Expected string\n  at [\"search\"]|};
  expect "dup limit" (branch "?limit=1&limit=2") 400
    {|Expected string\n  at [\"limit\"]|};
  (* Scalar location (LocationQuery fields first) beats both. *)
  expect "scalar location beats bracket search"
    (branch "?location=/tmp&search[]=a") 400
    {|Expected object\n  at [\"location\"]|};
  expect "scalar location beats bracket limit"
    (branch "?location=/tmp&limit[]=5") 400
    {|Expected object\n  at [\"location\"]|};
  (* Bracket search/limit fails decode: Expected string. *)
  let q_search = {|Expected string\n  at [\"search\"]|} in
  let q_limit = {|Expected string\n  at [\"limit\"]|} in
  List.iter
    (fun (name, query, wording) ->
      expect name (branch ("?" ^ query)) 400 wording;
      expect (name ^ " kind") (branch ("?" ^ query)) 400
        {|"kind":"Query"|})
    [
      ("search bracket empty", "search[]=a", q_search);
      ("search bracket index", "search[0]=a", q_search);
      ("search bracket key", "search[foo]=a", q_search);
      ("search plain+bracket", "search=a&search[]=b", q_search);
      ("search bracket+plain", "search[]=b&search=a", q_search);
      ("search encoded bracket", "search%5B%5D=a", q_search);
      ("limit bracket empty", "limit[]=5", q_limit);
      ("limit bracket index", "limit[0]=5", q_limit);
      ("limit bracket key", "limit[foo]=5", q_limit);
      ("limit plain+bracket", "limit=5&limit[]=6", q_limit);
      ("limit bracket+plain", "limit[]=6&limit=5", q_limit);
      ("limit encoded bracket", "limit%5B%5D=5", q_limit);
      (* Scalar shape beats the limit integer check. *)
      ("limit bad plain+bracket", "limit=abc&limit[]=5", q_limit);
    ];
  (* Schema field order wins over URL order: search before limit,
     and search decode before the limit value checks. *)
  let expect_field name query field absent =
    let r = call (branch ("?" ^ query)) in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status
         (String.sub r.body 0 (min 200 (String.length r.body))))
      (r.status = 400
       && contains r.body (Printf.sprintf {|at [\"%s\"]|} field)
       && not (contains r.body (Printf.sprintf {|at [\"%s\"]|} absent)))
  in
  expect_field "bracket limit before bracket search in URL"
    "limit[]=5&search[]=a" "search" "limit";
  expect_field "bracket search beats bad limit value"
    "limit=abc&search[]=a" "search" "limit";
  expect_field "bracket search beats zero limit" "limit=0&search[foo]=a"
    "search" "limit";
  expect_field "dup search beats bracket limit" "limit[]=5&search=a&search=b"
    "search" "limit";
  if !failures <> [] then begin
    Printf.eprintf "test_serve_vcsbranch_query: %d/%d failed\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_serve_vcsbranch_query ok (%d checks)\n" !total
