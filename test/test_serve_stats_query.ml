(* serve experimental.session.stats query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/session.ts session.stats query Struct
   { from: optional NumberFromString,
     to: optional NumberFromString,
     project: optional Project.ID,
     timezone: optional String,
     tools: optional SessionStats.ToolMode
       (Literals ["none"; "summary"; "detail"],
        schema/src/session-stats.ts) }.
   Every field is a scalar on the wire, so a repeated or
   bracket key (from[]=, project[0]=, tools[foo]=,
   plain+bracket mixes, percent-encoded brackets) decodes
   as an array/object and fails at its field -- Expected
   string for from/to/timezone, Expected Project.ID for
   project, the literal union for tools, kind Query --
   before the handler, in schema field order
   (from, to, project, timezone, tools; the scalar check
   beats the tools enum, the handler timezone check and
   the from/to number defect). A query that decodes
   reaches the handler (200 on an empty store). Unknown
   keys are ignored. Failures are collected so the
   red-probe count is visible. *)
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
  let dir = Filename.temp_file "statsq" "" in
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
  let stats query = "/api/experimental/session/stats" ^ query in
  let tools_expected =
    {|Expected \"none\" | \"summary\" | \"detail\"\n  at [\"tools\"]|}
  in
  (* Decoded queries reach the handler. *)
  expect "no query" (stats "") 200 "\"data\"";
  expect "all fields"
    (stats "?from=0&to=1000&project=&timezone=UTC&tools=none") 200
    "\"data\"";
  expect "float range" (stats "?from=0.5&to=1000.5&tools=detail") 200
    "\"data\"";
  expect "unknown keys ignored"
    (stats "?bogus=1&bogus=2&bogus[]=3&tools=summary") 200 "\"data\"";
  (* Existing value checks keep their wording/status. *)
  expect "bogus tools" (stats "?tools=bogus") 400 tools_expected;
  expect "bogus timezone" (stats "?timezone=Bogus/Zone") 400
    "Invalid time zone: Bogus/Zone";
  expect "non-number from" (stats "?from=abc") 500 "UnknownError";
  expect "range inverted" (stats "?from=2000&to=1000") 400
    "Stats range must end after it starts";
  (* Repeated keys fail at their field. *)
  expect "dup from" (stats "?from=0&from=1") 400
    {|Expected string\n  at [\"from\"]|};
  expect "dup to" (stats "?to=1000&to=2000") 400
    {|Expected string\n  at [\"to\"]|};
  expect "dup project" (stats "?project=a&project=b") 400
    {|Expected Project.ID\n  at [\"project\"]|};
  expect "dup timezone" (stats "?timezone=UTC&timezone=UTC") 400
    {|Expected string\n  at [\"timezone\"]|};
  expect "dup tools" (stats "?tools=none&tools=summary") 400
    tools_expected;
  expect "dup tools bogus first" (stats "?tools=bogus&tools=none") 400
    tools_expected;
  (* Bracket keys fail the same way, bracket-only included. *)
  expect "bracket from" (stats "?from[]=0") 400
    {|Expected string\n  at [\"from\"]|};
  expect "bracket index to" (stats "?to[0]=1000") 400
    {|Expected string\n  at [\"to\"]|};
  expect "bracket key project" (stats "?project[foo]=a") 400
    {|Expected Project.ID\n  at [\"project\"]|};
  expect "bracket timezone" (stats "?timezone[]=UTC") 400
    {|Expected string\n  at [\"timezone\"]|};
  expect "bracket tools" (stats "?tools[]=none") 400 tools_expected;
  expect "encoded bracket from" (stats "?from%5B%5D=0") 400
    {|Expected string\n  at [\"from\"]|};
  (* Plain+bracket mixes, both orders. *)
  expect "plain+bracket from" (stats "?from=0&from[]=1") 400
    {|Expected string\n  at [\"from\"]|};
  expect "bracket+plain to" (stats "?to[]=1000&to=2000") 400
    {|Expected string\n  at [\"to\"]|};
  expect "plain+bracket project" (stats "?project=a&project[]=b") 400
    {|Expected Project.ID\n  at [\"project\"]|};
  expect "bracket+plain timezone" (stats "?timezone[]=UTC&timezone=UTC")
    400 {|Expected string\n  at [\"timezone\"]|};
  expect "plain+bracket tools" (stats "?tools=none&tools[]=summary") 400
    tools_expected;
  expect "bracket+plain tools" (stats "?tools[]=none&tools=summary") 400
    tools_expected;
  (* Scalar shape beats later value/handler checks. *)
  expect "dup from beats number defect" (stats "?from=abc&from=0") 400
    {|Expected string\n  at [\"from\"]|};
  expect "bracket timezone beats tz check"
    (stats "?timezone[]=Bogus/Zone") 400
    {|Expected string\n  at [\"timezone\"]|};
  expect "dup tools beats enum" (stats "?tools=none&tools=bogus") 400
    tools_expected;
  (* Schema field order beats query order and later fields. *)
  expect "from before to" (stats "?to=1&to=2&from=0&from=1") 400
    {|Expected string\n  at [\"from\"]|};
  expect "to before project" (stats "?project[]=a&to[]=1") 400
    {|Expected string\n  at [\"to\"]|};
  expect "project before timezone"
    (stats "?timezone=Bogus/Zone&project=a&project=b") 400
    {|Expected Project.ID\n  at [\"project\"]|};
  expect "timezone before tools" (stats "?tools[]=none&timezone[]=UTC")
    400 {|Expected string\n  at [\"timezone\"]|};
  expect "from before bogus tools" (stats "?tools=bogus&from[]=0") 400
    {|Expected string\n  at [\"from\"]|};
  (* kind Query on the scalar rejection. *)
  expect "kind Query" (stats "?from[]=0") 400 "\"kind\":\"Query\"";
  if !failures = [] then
    Printf.printf "test_serve_stats_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_stats_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
