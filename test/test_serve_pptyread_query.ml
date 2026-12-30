(* serve experimental.persistentPty.read query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/persistent-pty.ts persistentPty.read
   query { lines: optional NumberFromString ->
   PersistentPty.ReadLines } (schema/src/persistent-pty.ts
   ReadLines = PositiveInt <= 65535; on the wire lines is a
   number-from-string scalar). A repeated or bracket key
   (lines[]=, lines[0]=, lines[foo]=, plain+bracket mixes,
   percent-encoded brackets) decodes as an array/object and
   fails at its field -- Expected string, kind Query --
   before the handler, ahead of the integer/range checks of
   its own field. A query that decodes reaches the handler
   (200 data:null when no current terminal exists). Unknown
   keys are ignored. Failures are collected so the red-probe
   count is visible. *)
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
  let dir = Filename.temp_file "pptyq" "" in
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
  let read query = "/api/experimental/session/ses_9/terminal/read" ^ query in
  (* Decoded queries reach the handler: no terminal, data null. *)
  expect "no query" (read "") 200 "\"data\":null";
  expect "lines" (read "?lines=10") 200 "\"data\":null";
  expect "lines max" (read "?lines=65535") 200 "\"data\":null";
  expect "unknown keys ignored"
    (read "?bogus=1&bogus=2&bogus[]=3&lines=10") 200 "\"data\":null";
  (* Existing value checks keep their wording/status. *)
  expect "lines zero" (read "?lines=0") 400
    {|Expected a value greater than 0\n  at [\"lines\"]|};
  expect "lines negative" (read "?lines=-5") 400
    {|Expected a value greater than 0\n  at [\"lines\"]|};
  expect "lines too large" (read "?lines=65536") 400
    {|Expected a value less than or equal to 65535\n  at [\"lines\"]|};
  expect "lines fractional" (read "?lines=5.5") 400
    {|Expected an integer\n  at [\"lines\"]|};
  expect "lines non-number" (read "?lines=abc") 400
    {|Expected an integer\n  at [\"lines\"]|};
  (* Repeated keys fail at their field (not first-wins). *)
  expect "dup lines" (read "?lines=10&lines=20") 400
    {|Expected string\n  at [\"lines\"]|};
  expect "dup lines same" (read "?lines=10&lines=10") 400
    {|Expected string\n  at [\"lines\"]|};
  (* Bracket keys fail the same way, bracket-only included. *)
  expect "bracket lines" (read "?lines[]=10") 400
    {|Expected string\n  at [\"lines\"]|};
  expect "bracket index lines" (read "?lines[0]=10") 400
    {|Expected string\n  at [\"lines\"]|};
  expect "bracket key lines" (read "?lines[foo]=10") 400
    {|Expected string\n  at [\"lines\"]|};
  expect "encoded bracket lines" (read "?lines%5B%5D=10") 400
    {|Expected string\n  at [\"lines\"]|};
  expect "encoded bracket index lines" (read "?lines%5B0%5D=10") 400
    {|Expected string\n  at [\"lines\"]|};
  (* Plain+bracket mixes, both orders. *)
  expect "plain+bracket lines" (read "?lines=10&lines[]=20") 400
    {|Expected string\n  at [\"lines\"]|};
  expect "bracket+plain lines" (read "?lines[]=10&lines=20") 400
    {|Expected string\n  at [\"lines\"]|};
  (* Scalar shape beats its own field's value checks. *)
  expect "dup lines beats range" (read "?lines=0&lines=10") 400
    {|Expected string\n  at [\"lines\"]|};
  expect "dup lines beats integer" (read "?lines=abc&lines=10") 400
    {|Expected string\n  at [\"lines\"]|};
  expect "bracket lines beats range" (read "?lines[]=0&lines=0") 400
    {|Expected string\n  at [\"lines\"]|};
  expect "plain+bracket lines beats integer"
    (read "?lines=abc&lines[]=1") 400
    {|Expected string\n  at [\"lines\"]|};
  (* kind Query on the scalar rejection. *)
  expect "kind Query" (read "?lines[]=10") 400 "\"kind\":\"Query\"";
  if !failures = [] then
    Printf.printf "test_serve_pptyread_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_pptyread_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
