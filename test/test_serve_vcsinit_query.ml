(* serve vcs.init query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/vcs.ts InitQuery { ...LocationQuery,
   provider: optional Schema.String } in that schema field
   order. provider is a scalar string on the wire, so a
   repeated or bracket key (provider[]=, provider[0]=,
   provider[foo]=, plain+bracket mixes, percent-encoded
   brackets) decodes as an array/object and fails at its
   field -- Expected string, kind Query -- before the
   handler, ahead of the handler's unknown-provider check;
   the location layer ahead of it still reports a scalar
   location first. A query that decodes reaches the handler
   (204 init in a fresh directory, 400 Unknown VCS provider
   for a decoded unknown name). Unknown keys are ignored.
   Each call runs in a fresh temp directory so a decoded
   init (or a bracket key wrongly reaching the handler and
   defaulting to git) cannot leak into the next case.
   Failures are collected so the red-probe count is
   visible. *)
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

let fresh_dir () =
  let dir = Filename.temp_file "vcsinitq" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  dir

let () =
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:"/tmp" ~project_id:"proj_1"
      ~version:"2.6.6" store
  in
  let call dir query =
    Server_gap.default_state.Server_gap.directory <- dir;
    let path = "/api/vcs/init" ^ query in
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "POST %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let expect name query status needle =
    let dir = fresh_dir () in
    let r = call dir (query dir) in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status
         (String.sub r.body 0 (min 200 (String.length r.body))))
      (r.status = status && contains r.body needle)
  in
  let q s _dir = s in
  let provider_expected = {|Expected string\n  at [\"provider\"]|} in
  (* Decoded queries reach the handler. *)
  expect "no query" (q "") 204 "";
  expect "provider git" (q "?provider=git") 204 "";
  expect "provider bogus" (q "?provider=bogus") 400 "Unknown VCS provider";
  expect "provider empty" (q "?provider=") 400 "Unknown VCS provider";
  expect "unknown keys ignored"
    (q "?bogus=1&bogus=2&bogus[]=3&provider=bogus") 400
    "Unknown VCS provider";
  expect "location directory decoded"
    (fun dir -> "?location[directory]=" ^ dir ^ "&provider=bogus") 400
    "Unknown VCS provider";
  (* Existing dup check keeps wording/status, beats the
     handler unknown-provider check. *)
  expect "dup provider" (q "?provider=git&provider=hg") 400
    provider_expected;
  expect "dup provider beats unknown" (q "?provider=bogus&provider=git")
    400 provider_expected;
  (* Bracket provider fails the same way, bracket-only
     included (it must not default to git and init). *)
  expect "bracket provider" (q "?provider[]=git") 400 provider_expected;
  expect "bracket index provider" (q "?provider[0]=git") 400
    provider_expected;
  expect "bracket key provider" (q "?provider[foo]=git") 400
    provider_expected;
  expect "encoded bracket provider" (q "?provider%5B%5D=git") 400
    provider_expected;
  expect "encoded bracket index provider" (q "?provider%5B0%5D=git") 400
    provider_expected;
  expect "plain+bracket provider" (q "?provider=git&provider[]=hg") 400
    provider_expected;
  expect "bracket+plain provider" (q "?provider[]=git&provider=hg") 400
    provider_expected;
  expect "scalar beats unknown plain+bracket"
    (q "?provider=bogus&provider[]=git") 400 provider_expected;
  expect "scalar beats unknown bracket+plain"
    (q "?provider[]=git&provider=bogus") 400 provider_expected;
  expect "dup bracket provider" (q "?provider[]=git&provider[]=hg") 400
    provider_expected;
  expect "bracket provider empty value" (q "?provider[]=") 400
    provider_expected;
  expect "kind Query" (q "?provider[]=git") 400 "\"kind\":\"Query\"";
  (* Schema field order: the location layer ahead of
     provider reports a scalar location first regardless of
     URL order; a decoded location[directory] leaves the
     bracket provider to fail at its own field. *)
  expect "scalar location beats bracket provider"
    (q "?location=foo&provider[]=git") 400
    {|Expected object\n  at [\"location\"]|};
  expect "scalar location beats bracket provider reversed"
    (q "?provider[]=git&location=foo") 400
    {|Expected object\n  at [\"location\"]|};
  expect "decoded location, bracket provider"
    (fun dir -> "?location[directory]=" ^ dir ^ "&provider[]=git") 400
    provider_expected;
  (* No init side effect from a bracket-only key. *)
  let dir = fresh_dir () in
  let r = call dir "?provider[]=git" in
  check
    (Printf.sprintf "bracket provider does not init (got %d)" r.status)
    (r.status = 400 && not (Sys.file_exists (dir ^ "/.git")));
  if !failures = [] then
    Printf.printf "test_serve_vcsinit_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_vcsinit_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
