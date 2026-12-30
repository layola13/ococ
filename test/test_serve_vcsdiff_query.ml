(* serve vcs.diff query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/vcs.ts DiffQuery Struct
   { ...LocationQuery.fields, mode: Vcs.Mode,
     base: optional String,
     context: optional NumberFromString -> NonNegativeInt,
     untracked: optional Vcs.Untracked }.
   Every field is a scalar on the wire, so a repeated or
   bracket key (mode[]=, base[0]=, context[foo]=,
   plain+bracket mixes, percent-encoded brackets) decodes
   as an array/object and fails at its field -- Expected
   Vcs.Mode / Expected string / Expected Vcs.Untracked,
   kind Query -- before the handler, in schema field order
   (location, mode, base, context, untracked; the scalar
   check on context beats its integer/range check, and a
   bracket-only mode is not Missing key). The
   scalar-location error (LocationQuery fields first) beats
   all of them. A query that decodes reaches the handler:
   in a non-git directory the diff is empty (200).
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
  let dir = Filename.temp_file "vcsdiff" "" in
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
  let diff query = "/api/vcs/diff" ^ query in
  (* Decoded queries reach the handler: non-git dir, empty diff. *)
  expect "mode working" (diff "?mode=working") 200 "\"data\":[]";
  expect "all fields"
    (diff "?mode=branch&base=main&context=3&untracked=files") 200
    "\"data\":[]";
  expect "empty base" (diff "?mode=committed&base=&context=0") 200
    "\"data\":[]";
  expect "malformed percent base" (diff "?mode=working&base=%zz") 200
    "\"data\":[]";
  expect "unknown keys ignored"
    (diff "?mode=working&bogus=1&bogus=2&bogus[]=3") 200 "\"data\":[]";
  expect "object location ok"
    (diff "?location[directory]=&mode=working") 200 "\"data\":[]";
  (* Existing value checks keep their wording. *)
  expect "missing mode" (diff "") 400
    {|Missing key\n  at [\"mode\"]|};
  expect "bogus mode" (diff "?mode=bogus") 400
    {|Expected Vcs.Mode\n  at [\"mode\"]|};
  expect "context non-integer" (diff "?mode=working&context=abc") 400
    {|Expected an integer\n  at [\"context\"]|};
  expect "context negative" (diff "?mode=working&context=-1") 400
    {|Expected a value greater than or equal to 0\n  at [\"context\"]|};
  expect "bogus untracked" (diff "?mode=working&untracked=bogus") 400
    {|Expected Vcs.Untracked\n  at [\"untracked\"]|};
  (* Repeated keys already fail at their field. *)
  expect "dup mode" (diff "?mode=working&mode=branch") 400
    {|Expected Vcs.Mode\n  at [\"mode\"]|};
  expect "dup base" (diff "?mode=working&base=a&base=b") 400
    {|Expected string\n  at [\"base\"]|};
  expect "dup context" (diff "?mode=working&context=1&context=2") 400
    {|Expected string\n  at [\"context\"]|};
  expect "dup untracked"
    (diff "?mode=working&untracked=files&untracked=folders") 400
    {|Expected Vcs.Untracked\n  at [\"untracked\"]|};
  (* Scalar location (LocationQuery fields first) beats all. *)
  expect "scalar location beats bracket mode"
    (diff "?location=/tmp&mode[]=working") 400
    {|Expected object\n  at [\"location\"]|};
  expect "scalar location beats bracket base"
    (diff "?location=/tmp&mode=working&base[]=a") 400
    {|Expected object\n  at [\"location\"]|};
  (* Bracket fields fail decode at their field. *)
  let q_mode = {|Expected Vcs.Mode\n  at [\"mode\"]|} in
  let q_base = {|Expected string\n  at [\"base\"]|} in
  let q_context = {|Expected string\n  at [\"context\"]|} in
  let q_untracked = {|Expected Vcs.Untracked\n  at [\"untracked\"]|} in
  List.iter
    (fun (name, query, wording) ->
      expect name (diff ("?" ^ query)) 400 wording;
      expect (name ^ " kind") (diff ("?" ^ query)) 400
        {|"kind":"Query"|})
    [
      ("mode bracket only", "mode[]=working", q_mode);
      ("mode bracket index only", "mode[0]=working", q_mode);
      ("mode plain+bracket", "mode=working&mode[]=branch", q_mode);
      ("mode bracket+plain", "mode[]=branch&mode=working", q_mode);
      ("mode encoded bracket", "mode%5B%5D=working", q_mode);
      ("base bracket empty", "mode=working&base[]=a", q_base);
      ("base bracket index", "mode=working&base[0]=a", q_base);
      ("base bracket key", "mode=working&base[foo]=a", q_base);
      ("base plain+bracket", "mode=working&base=a&base[]=b", q_base);
      ("base bracket+plain", "mode=working&base[]=b&base=a", q_base);
      ("base encoded bracket", "mode=working&base%5B%5D=a", q_base);
      ("context bracket empty", "mode=working&context[]=3", q_context);
      ("context bracket key", "mode=working&context[foo]=3", q_context);
      ( "context plain+bracket",
        "mode=working&context=3&context[]=4",
        q_context );
      ( "context bracket+plain",
        "mode=working&context[]=4&context=3",
        q_context );
      (* Scalar shape beats the context integer check. *)
      ( "context bad plain+bracket",
        "mode=working&context=abc&context[]=3",
        q_context );
      ( "untracked bracket empty",
        "mode=working&untracked[]=files",
        q_untracked );
      ( "untracked bracket key",
        "mode=working&untracked[foo]=files",
        q_untracked );
      ( "untracked plain+bracket",
        "mode=working&untracked=files&untracked[]=folders",
        q_untracked );
      ( "untracked bracket+plain",
        "mode=working&untracked[]=folders&untracked=files",
        q_untracked );
      ( "untracked encoded bracket",
        "mode=working&untracked%5B%5D=files",
        q_untracked );
    ];
  (* Schema field order wins over URL order: mode, base,
     context, untracked; earlier decode beats later value
     checks. *)
  let expect_field name query field absent =
    let r = call (diff ("?" ^ query)) in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status
         (String.sub r.body 0 (min 200 (String.length r.body))))
      (r.status = 400
       && contains r.body (Printf.sprintf {|at [\"%s\"]|} field)
       && not (contains r.body (Printf.sprintf {|at [\"%s\"]|} absent)))
  in
  expect_field "bracket base before bracket mode in URL"
    "base[]=a&mode[]=working" "mode" "base";
  expect_field "plain+bracket mode beats bracket base"
    "mode=working&base[]=a&mode[]=branch" "mode" "base";
  expect_field "bracket context before bracket base in URL"
    "mode=working&context[]=3&base[]=a" "base" "context";
  expect_field "bracket base beats bad context value"
    "mode=working&context=abc&base[foo]=a" "base" "context";
  expect_field "bracket untracked before bracket context in URL"
    "mode=working&untracked[]=files&context[]=3" "context" "untracked";
  expect_field "bracket context beats bogus untracked"
    "mode=working&untracked=bogus&context[]=3" "context" "untracked";
  if !failures <> [] then begin
    Printf.eprintf "test_serve_vcsdiff_query: %d/%d failed\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_serve_vcsdiff_query ok (%d checks)\n" !total
