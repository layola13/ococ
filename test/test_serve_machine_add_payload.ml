(* serve experimental.machine.add payload decode parity.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1):
   schema/src/machine.ts AddPayload is { name: String,
   reach: Array(Reach), replace: Schema.optional(Boolean) } and
   Reach is { type: Literal("url"), url: String }. Payload decode
   runs in schema field order before the handler, so a bad reach
   element or a non-boolean replace must be rejected there, not
   echoed verbatim in the invite or coerced to false, and not
   answered by the handler's invalid-name / machines-disabled
   errors. Failures are collected so the red-probe count shows. *)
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
  let dir = Filename.temp_file "serveq33" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let enabled =
    Server_gap.make_state ~machines_enabled:true ~directory:dir ()
  in
  let disabled = Server_gap.make_state ~directory:dir () in
  let call ?password state ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "POST /api/experimental/machine HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
             (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ?password ~handler:(Server_gap.handler state) request
  in
  let payload_error at =
    let escaped =
      String.concat {|\"|} (String.split_on_char '"' at)
    in
    [ {|"kind":"Payload"|}; Printf.sprintf {|at [%s]|} escaped ]
  in
  let expect name ?password ?(state = enabled) ?body status needles =
    let r = call ?password state ?body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && List.for_all (contains r.body) needles)
  in
  let good = {|{"type":"url","url":"wss://example.com/link"}|} in
  let body ?(name = {|"gpu"|}) ?(reach = "[" ^ good ^ "]") ?(extra = "") () =
    Printf.sprintf {|{"name":%s,"reach":%s%s}|} name reach extra
  in
  (* Legal payloads reach the handler. *)
  expect "legal reach" ~body:(body ()) 200 [ {|"name":"gpu"|} ];
  expect "legal empty reach" ~body:(body ~reach:"[]" ()) 200
    [ {|"reach":[]|} ];
  expect "legal empty url string"
    ~body:(body ~reach:{|[{"type":"url","url":""}]|} ()) 200
    [ {|"name":"gpu"|} ];
  expect "legal replace true"
    ~body:(body ~extra:{|,"replace":true|} ()) 200 [ {|"name":"gpu"|} ];
  expect "legal replace false"
    ~body:(body ~extra:{|,"replace":false|} ()) 200 [ {|"name":"gpu"|} ];
  expect "legal two reach"
    ~body:(body ~reach:("[" ^ good ^ "," ^ good ^ "]") ()) 200
    [ {|"name":"gpu"|} ];
  (* Already-claimed top-level fields keep holding. *)
  expect "missing name" ~body:{|{"reach":[]}|} 400
    ([ "Missing key" ] @ payload_error {|"name"|});
  expect "name number" ~body:(body ~name:"123" ()) 400
    ([ "Expected string" ] @ payload_error {|"name"|});
  expect "missing reach" ~body:{|{"name":"gpu"}|} 400
    ([ "Missing key" ] @ payload_error {|"reach"|});
  expect "reach object" ~body:(body ~reach:"{}" ()) 400
    ([ "Expected array" ] @ payload_error {|"reach"|});
  expect "reach null" ~body:(body ~reach:"null" ()) 400
    ([ "Expected array" ] @ payload_error {|"reach"|});
  (* Reach elements: Reach struct, type then url. *)
  expect "reach elem string" ~body:(body ~reach:{|["wss://x"]|} ()) 400
    ([ "Expected Machine.Reach" ] @ payload_error {|"reach"][0|});
  expect "reach elem null" ~body:(body ~reach:"[null]" ()) 400
    ([ "Expected Machine.Reach" ] @ payload_error {|"reach"][0|});
  expect "reach elem array" ~body:(body ~reach:"[[]]" ()) 400
    ([ "Expected Machine.Reach" ] @ payload_error {|"reach"][0|});
  expect "reach missing type"
    ~body:(body ~reach:{|[{"url":"wss://x"}]|} ()) 400
    ([ "Missing key" ] @ payload_error {|"reach"][0]["type"|});
  expect "reach type iroh"
    ~body:(body ~reach:{|[{"type":"iroh","url":"wss://x"}]|} ()) 400
    ([ {|Expected \"url\"|} ] @ payload_error {|"reach"][0]["type"|});
  expect "reach type number"
    ~body:(body ~reach:{|[{"type":1,"url":"wss://x"}]|} ()) 400
    ([ {|Expected \"url\"|} ] @ payload_error {|"reach"][0]["type"|});
  expect "reach missing url" ~body:(body ~reach:{|[{"type":"url"}]|} ()) 400
    ([ "Missing key" ] @ payload_error {|"reach"][0]["url"|});
  expect "reach url number"
    ~body:(body ~reach:{|[{"type":"url","url":42}]|} ()) 400
    ([ "Expected string" ] @ payload_error {|"reach"][0]["url"|});
  expect "reach url null"
    ~body:(body ~reach:{|[{"type":"url","url":null}]|} ()) 400
    ([ "Expected string" ] @ payload_error {|"reach"][0]["url"|});
  expect "second reach bad url"
    ~body:
      (body ~reach:("[" ^ good ^ {|,{"type":"url","url":true}]|}) ())
    400
    ([ "Expected string" ] @ payload_error {|"reach"][1]["url"|});
  expect "first reach bad before second"
    ~body:
      (body
         ~reach:{|[{"type":"iroh","url":"wss://x"},{"type":"url"}]|}
         ())
    400
    ([ {|Expected \"url\"|} ] @ payload_error {|"reach"][0]["type"|});
  expect "type checked before url"
    ~body:(body ~reach:{|[{"type":"iroh"}]|} ()) 400
    ([ {|Expected \"url\"|} ] @ payload_error {|"reach"][0]["type"|});
  (* replace: optional Boolean, null is not absent. *)
  expect "replace string" ~body:(body ~extra:{|,"replace":"yes"|} ()) 400
    ([ "Expected boolean" ] @ payload_error {|"replace"|});
  expect "replace number" ~body:(body ~extra:{|,"replace":1|} ()) 400
    ([ "Expected boolean" ] @ payload_error {|"replace"|});
  expect "replace null" ~body:(body ~extra:{|,"replace":null|} ()) 400
    ([ "Expected boolean" ] @ payload_error {|"replace"|});
  (* Schema field order: name, then reach, then replace; payload
     decode before handler invalid-name and machines-disabled. *)
  expect "name bad before reach bad"
    ~body:(body ~name:"123" ~reach:{|[{"type":"iroh","url":"wss://x"}]|} ())
    400
    ([ "Expected string" ] @ payload_error {|"name"|});
  expect "reach bad before replace bad"
    ~body:
      (body ~reach:{|[{"type":"url"}]|} ~extra:{|,"replace":"yes"|} ())
    400
    ([ "Missing key" ] @ payload_error {|"reach"][0]["url"|});
  expect "payload before invalid name"
    ~body:
      (body ~name:{|"local"|}
         ~reach:{|[{"type":"iroh","url":"wss://x"}]|} ())
    400
    ([ {|Expected \"url\"|} ] @ payload_error {|"reach"][0]["type"|});
  expect "payload before machines disabled" ~state:disabled
    ~body:(body ~reach:{|[{"type":"url","url":42}]|} ()) 400
    ([ "Expected string" ] @ payload_error {|"reach"][0]["url"|});
  expect "legal but machines disabled" ~state:disabled ~body:(body ()) 403
    [ "Machines are disabled" ];
  (* Auth still runs first. *)
  expect "auth first bad reach" ~password:"fake-password"
    ~body:(body ~reach:{|[{"type":"iroh","url":"wss://x"}]|} ()) 401 [];
  if !failures = [] then
    Printf.printf "test_serve_machine_add_payload ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_machine_add_payload FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
