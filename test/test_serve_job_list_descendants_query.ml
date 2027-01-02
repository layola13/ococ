(* serve experimental.job.list descendants query decode parity.
   descendants is the last Job.ListQuery field (sessionID, kind,
   status, descendants), a BooleanFromString scalar
   ("true" | "false", absent means false). par91 already pins
   the repeated plain key and descendants[]=true; this file
   hardens the remaining bracket forms ParsedSearchParams
   nests -- descendants[0]=, descendants[true]=,
   descendants[foo]=, nested, encoded brackets, plain+bracket
   mixes in both orders, dup bracket -- which decode
   descendants as an array/object and must fail the literal
   union before the handler (not be ignored, not
   first-value-win, and not reach the session-existence 404).
   Earlier fields still win over a descendants error, and
   absent/true/false, unknown keys (dup/bracket included),
   an incomplete bracket, and a differently-cased key still
   reach the handler. Auth still runs first. Failures are
   collected so a red-probe count is visible. *)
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

let state = Server_gap.make_state ~directory:"/tmp" ()

let call ?password path =
  let request =
    match
      Http_server.parse_request
        (Printf.sprintf "GET %s HTTP/1.1\r\nhost: localhost\r\n\r\n" path)
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  Http_server.handle ?password ~handler:(Server_gap.handler state) request

let () =
  let expect name query status needles =
    let r = call ("/api/experimental/job" ^ query) in
    check
      (Printf.sprintf "%s (got %d)" name r.status)
      (r.status = status && List.for_all (contains r.body) needles)
  in
  let descendants_error =
    [ {|"kind":"Query"|};
      {|Expected \"true\" | \"false\"\n  at [\"descendants\"]|} ]
  in
  (* Decoded queries reach the handler. *)
  expect "absent" "" 200 [];
  expect "descendants true" "?descendants=true" 200 [];
  expect "descendants false" "?descendants=false" 200 [];
  expect "unknown dup bracket ignored"
    "?bogus=1&bogus=2&bogus[]=3&descendants=true" 200 [];
  expect "incomplete bracket ignored" "?descendants[=true" 200 [];
  expect "case key ignored" "?Descendants=true" 200 [];
  expect "valid earlier fields" "?kind=shell&status=running&descendants=true"
    200 [];
  (* Malformed scalar: literal union, case-sensitive values. *)
  expect "descendants yes" "?descendants=yes" 400 descendants_error;
  expect "descendants empty" "?descendants=" 400 descendants_error;
  expect "descendants no equals" "?descendants" 400 descendants_error;
  expect "descendants TRUE" "?descendants=TRUE" 400 descendants_error;
  expect "descendants True" "?descendants=True" 400 descendants_error;
  expect "descendants 1" "?descendants=1" 400 descendants_error;
  expect "descendants 0" "?descendants=0" 400 descendants_error;
  (* Repeated plain key: literal union (par91 already held). *)
  expect "dup plain" "?descendants=true&descendants=false" 400
    descendants_error;
  expect "dup plain same" "?descendants=true&descendants=true" 400
    descendants_error;
  (* Bracket forms: same literal-union decode failure. *)
  expect "bracket empty" "?descendants[]=true" 400 descendants_error;
  expect "bracket index" "?descendants[0]=true" 400 descendants_error;
  expect "bracket index 1" "?descendants[1]=false" 400 descendants_error;
  expect "bracket true key" "?descendants[true]=true" 400 descendants_error;
  expect "bracket object" "?descendants[foo]=true" 400 descendants_error;
  expect "bracket nested" "?descendants[foo][bar]=true" 400
    descendants_error;
  expect "bracket double" "?descendants[[true]]=true" 400 descendants_error;
  expect "encoded bracket" "?descendants%5B%5D=true" 400 descendants_error;
  expect "encoded bracket index" "?descendants%5B0%5D=true" 400
    descendants_error;
  expect "plain+bracket" "?descendants=true&descendants[]=false" 400
    descendants_error;
  expect "bracket+plain" "?descendants[]=false&descendants=true" 400
    descendants_error;
  expect "plain+object" "?descendants=true&descendants[foo]=false" 400
    descendants_error;
  expect "object+plain" "?descendants[foo]=false&descendants=true" 400
    descendants_error;
  expect "dup bracket" "?descendants[]=true&descendants[]=false" 400
    descendants_error;
  expect "bracket empty value" "?descendants[]=" 400 descendants_error;
  expect "bracket no equals" "?descendants[]" 400 descendants_error;
  (* Decode before handler: with a session lookup wired (par766),
     an unknown session with a bracket descendants is a 400, not
     the session-existence 404 the plain form reaches. *)
  let hooked = Server_gap.make_state ~directory:"/tmp" () in
  Server_gap.set_automation_session_lookup hooked (fun _ -> None);
  let hooked_call query =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf "GET /api/experimental/job%s HTTP/1.1\r\n\
                           host: localhost\r\n\r\n"
             query)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler hooked) request
  in
  let r =
    hooked_call "?sessionID=ses_ghost_desc&descendants[]=true"
  in
  check
    (Printf.sprintf "unknown session bracket decode first (got %d)" r.status)
    (r.status = 400 && List.for_all (contains r.body) descendants_error);
  let r = hooked_call "?sessionID=ses_ghost_desc&descendants=true" in
  check
    (Printf.sprintf "unknown session plain reaches handler (got %d)" r.status)
    (r.status = 404);
  (* Earlier fields win over a descendants bracket error, in
     schema order sessionID, kind, status, descendants. *)
  expect "sessionID before descendants bracket"
    "?sessionID=bad&descendants[]=true" 400 [ "starting with" ];
  expect "kind before descendants bracket"
    "?kind=nope&descendants[]=true" 400 [ "Expected Job.Kind" ];
  expect "kind bracket before descendants bracket"
    "?kind[]=shell&descendants[]=true" 400 [ "Expected Job.Kind" ];
  expect "status before descendants bracket"
    "?status=nope&descendants[]=true" 400 [ "Expected Job.Status" ];
  expect "status bracket before descendants bracket"
    "?status[foo]=running&descendants[]=true" 400
    [ "Expected Job.Status" ];
  (* Auth first: no credentials, bracket descendants still 401. *)
  let r =
    call ~password:"fake-password" "/api/experimental/job?descendants[]=true"
  in
  check
    (Printf.sprintf "auth first bracket descendants (got %d)" r.status)
    (r.status = 401);
  if !failures = [] then
    Printf.printf "test_serve_job_list_descendants_query ok (%d checks)\n"
      !total
  else begin
    Printf.printf "test_serve_job_list_descendants_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
