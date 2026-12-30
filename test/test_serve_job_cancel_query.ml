(* serve experimental.job.cancel quiet query decode parity.
   The quiet field is a BooleanFromString scalar
   ("true" | "false", absent means false; par212c dual-serve
   243b76b9, handler comment in Server_gap.job_cancel). A
   repeated plain key already fails query decode with the
   literal-union wording, but the bracket forms
   ParsedSearchParams nests -- quiet[]=true, quiet[0]=true,
   quiet[foo]=true, plain+bracket mixes -- decode quiet as an
   array/object and must fail the same way before the handler,
   not be ignored (bracket-only cancelling loudly with 204)
   and not first-value-win (plain+bracket). Absent/true/false
   and unknown keys still reach the handler (unknown job id is
   a 204 no-op), a malformed scalar still fails the literal
   union, and auth still runs first. The extra_job_cancel hook
   records handler reaches so a decode failure that still
   cancels is caught. Failures are collected so the red-probe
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

let state = Server_gap.make_state ~directory:"/tmp" ()
let reached = ref []

let call ?password path =
  let request =
    match
      Http_server.parse_request
        (Printf.sprintf "POST %s HTTP/1.1\r\nhost: localhost\r\n\r\n" path)
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  Http_server.handle ?password ~handler:(Server_gap.handler state) request

let () =
  Server_gap.extra_job_cancel :=
    (fun id ~quiet ->
      reached := (id, quiet) :: !reached;
      true);
  let expect name path status needles =
    let r = call path in
    check
      (Printf.sprintf "%s (got %d)" name r.status)
      (r.status = status && List.for_all (contains r.body) needles)
  in
  let quiet_error =
    [ {|"kind":"Query"|};
      {|Expected \"true\" | \"false\"\n  at [\"quiet\"]|} ]
  in
  let base id = "/api/experimental/job/" ^ id ^ "/cancel" in
  (* Decoded queries reach the handler: unknown id is a 204. *)
  expect "absent" (base "legal_absent") 204 [];
  expect "quiet true" (base "legal_true" ^ "?quiet=true") 204 [];
  expect "quiet false" (base "legal_false" ^ "?quiet=false") 204 [];
  expect "unknown dup bracket ignored"
    (base "legal_unknown" ^ "?bogus=1&bogus=2&bogus[]=3&quiet=true") 204 [];
  expect "incomplete bracket ignored"
    (base "legal_incomplete" ^ "?quiet[=true") 204 [];
  (* Malformed scalar: literal union. *)
  expect "quiet yes" (base "bad_yes" ^ "?quiet=yes") 400 quiet_error;
  expect "quiet empty" (base "bad_empty" ^ "?quiet=") 400 quiet_error;
  expect "quiet TRUE" (base "bad_upper" ^ "?quiet=TRUE") 400 quiet_error;
  (* Repeated plain key: literal union (already held). *)
  expect "dup plain" (base "bad_dup" ^ "?quiet=true&quiet=false") 400
    quiet_error;
  expect "dup plain same" (base "bad_dup_same" ^ "?quiet=true&quiet=true")
    400 quiet_error;
  (* Bracket forms: same literal-union decode failure. *)
  expect "bracket empty" (base "bad_br" ^ "?quiet[]=true") 400 quiet_error;
  expect "bracket index" (base "bad_idx" ^ "?quiet[0]=true") 400 quiet_error;
  expect "bracket object" (base "bad_obj" ^ "?quiet[foo]=true") 400
    quiet_error;
  expect "bracket nested" (base "bad_nested" ^ "?quiet[foo][bar]=true") 400
    quiet_error;
  expect "encoded bracket" (base "bad_enc" ^ "?quiet%5B%5D=true") 400
    quiet_error;
  expect "plain+bracket" (base "bad_mix" ^ "?quiet=true&quiet[]=false") 400
    quiet_error;
  expect "bracket+plain" (base "bad_mix_rev" ^ "?quiet[]=false&quiet=true")
    400 quiet_error;
  expect "plain+object" (base "bad_mix_obj" ^ "?quiet=true&quiet[foo]=false")
    400 quiet_error;
  expect "dup bracket" (base "bad_dup_br" ^ "?quiet[]=true&quiet[]=false")
    400 quiet_error;
  expect "bracket empty value" (base "bad_br_empty" ^ "?quiet[]=") 400
    quiet_error;
  (* Handler reach: only the legal ids, with their quiet flags. *)
  check "handler reached only legal"
    (List.sort compare !reached
     = List.sort compare
         [ ("legal_absent", false); ("legal_true", true);
           ("legal_false", false); ("legal_unknown", true);
           ("legal_incomplete", false) ]);
  (* Auth first: no credentials, bracket quiet still 401. *)
  let r = call ~password:"fake-password" (base "bad_auth" ^ "?quiet[]=true") in
  check
    (Printf.sprintf "auth first bracket quiet (got %d)" r.status)
    (r.status = 401);
  Server_gap.extra_job_cancel := (fun _ ~quiet:_ -> false);
  if !failures = [] then
    Printf.printf "test_serve_job_cancel_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_job_cancel_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
