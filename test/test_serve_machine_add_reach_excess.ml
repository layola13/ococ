(* serve experimental.machine.add reach element excess-field
   strip parity. Original (read-only text, ~/workspace/opencode,
   clone 2.5.1): schema/src/machine.ts Reach is the struct
   { type: Literal("url"), url: String } and AddPayload is
   { name, reach: Array(Reach), replace? }; no
   onExcessProperty:"error" is configured for HttpApi payload
   decode, so Effect Schema strips excess keys inside each reach
   element whatever their type and the handler
   (server/handlers/machine.ts add) only ever sees decoded
   { type, url } elements in schema field order: payload.reach
   feeds the join-length check, Join.encode, and the Invite
   response reach. project.update icon/commands were checked
   first this section and already strip (pv_validate nested
   decode + row-built response, par161), so this is the
   machine.add reach deep-check face. Failures are collected so
   the red-probe count shows. *)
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
  let dir = Filename.temp_file "serveq37" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let enabled =
    Server_gap.make_state ~machines_enabled:true ~directory:dir ()
  in
  let call ?password ?(body = "") () =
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
    Http_server.handle ?password ~handler:(Server_gap.handler enabled)
      request
  in
  (* status + every needle present + no forbidden marker present *)
  let expect name ?password ?body status needles forbidden =
    let r = call ?password ?body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status
      && List.for_all (contains r.body) needles
      && List.for_all (fun marker -> not (contains r.body marker)) forbidden)
  in
  let body ?(name = {|"gpu"|}) ?(reach = "[]") ?(extra = "") () =
    Printf.sprintf {|{"name":%s,"reach":%s%s}|} name reach extra
  in
  let clean = {|"reach":[{"type":"url","url":"wss://example.com/link"}]|} in
  (* Controls that already hold. *)
  expect "legal clean reach"
    ~body:(body ~reach:{|[{"type":"url","url":"wss://example.com/link"}]|} ())
    200 [ clean ] [];
  expect "top-level excess stripped"
    ~body:
      (body ~reach:{|[{"type":"url","url":"wss://example.com/link"}]|}
         ~extra:{|,"bogusTop":"TOPMARKER"|} ())
    200 [ clean ] [ "TOPMARKER"; "bogusTop" ];
  expect "bad reach still rejected"
    ~body:(body ~reach:{|[{"type":"url","url":42,"bogus":1}]|} ()) 400
    [ {|"kind":"Payload"|} ] [];
  (* Excess keys inside a reach element are stripped, whatever
     their value type. *)
  expect "reach excess string stripped"
    ~body:
      (body
         ~reach:
           {|[{"type":"url","url":"wss://example.com/link","bogus":"EXCESSMARKER"}]|}
         ())
    200 [ clean ] [ "EXCESSMARKER"; "bogus" ];
  expect "reach excess number/bool/null stripped"
    ~body:
      (body
         ~reach:
           {|[{"type":"url","url":"wss://example.com/link","n":42,"b":true,"z":null}]|}
         ())
    200 [ clean ] [ {|"n":42|}; {|"b":true|}; {|"z":null|} ];
  expect "reach excess nested object/array stripped"
    ~body:
      (body
         ~reach:
           {|[{"type":"url","url":"wss://example.com/link","nested":{"deep":"NESTMARKER"},"arr":["ARRMARKER"]}]|}
         ())
    200 [ clean ] [ "NESTMARKER"; "ARRMARKER"; "nested"; "arr" ];
  expect "reach excess relays key stripped"
    ~body:
      (body
         ~reach:
           {|[{"type":"url","url":"wss://example.com/link","relays":["https://relay.example"]}]|}
         ())
    200 [ clean ] [ "relays"; "relay.example" ];
  expect "second element excess stripped, first kept"
    ~body:
      (body
         ~reach:
           {|[{"type":"url","url":"wss://a.example"},{"type":"url","url":"wss://b.example","bogus":"SECONDMARKER"}]|}
         ())
    200
    [ {|"reach":[{"type":"url","url":"wss://a.example"},{"type":"url","url":"wss://b.example"}]|} ]
    [ "SECONDMARKER"; "bogus" ];
  (* Decoded struct field order is type,url even when the wire
     order is url,type with excess interleaved. *)
  expect "reach field order normalized"
    ~body:
      (body
         ~reach:
           {|[{"url":"wss://example.com/link","bogus":"ORDERMARKER","type":"url"}]|}
         ())
    200 [ clean ] [ "ORDERMARKER"; "bogus" ];
  (* Excess never reaches the join string: a huge excess value
     must not trip the join-length limit, since decode strips it
     before the handler measures payload.reach. *)
  let huge = String.make 6000 'x' in
  expect "huge excess does not trip join limit"
    ~body:
      (body
         ~reach:
           (Printf.sprintf
              {|[{"type":"url","url":"wss://example.com/link","bogus":"%s"}]|}
              huge)
         ())
    200 [ clean; {|"join":"ocjoin_|} ] [ "bogus" ];
  (* A genuinely long url still trips the limit (control). *)
  expect "huge url still trips join limit"
    ~body:
      (body
         ~reach:
           (Printf.sprintf {|[{"type":"url","url":"wss://%s"}]|} huge)
         ())
    400 [ "join_too_long" ] [];
  (* Auth still runs first. *)
  expect "auth first excess reach" ~password:"fake-password"
    ~body:
      (body
         ~reach:
           {|[{"type":"url","url":"wss://example.com/link","bogus":1}]|}
         ())
    401 [] [];
  if !failures = [] then
    Printf.printf "test_serve_machine_add_reach_excess ok (%d checks)\n"
      !total
  else begin
    Printf.printf "test_serve_machine_add_reach_excess FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
