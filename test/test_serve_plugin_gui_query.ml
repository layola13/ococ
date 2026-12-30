(* serve plugin.gui id query decode parity.
   Original (read-only text, ~/workspace/opencode, clone
   version 2.5.1): protocol/src/groups/plugin.ts plugin.gui
   GET /api/plugin/gui query = Schema.Struct
   { ...LocationQuery.fields, id: Plugin.ID }, where
   schema/src/plugin.ts ID is a branded String annotated
   identifier "Plugin.ID" (same construction as Project.ID)
   and LocationQuery is { location: optional Struct
   { directory: optional String } }. Field order is
   location, then id. Id is a required scalar on the wire,
   so a repeated plain key and the bracket forms
   ParsedSearchParams nests -- id[]=v, id[0]=v, id[foo]=v,
   plain+bracket mixes -- decode id as an array/object and
   fail query decode with Expected Plugin.ID before the
   handler, not Missing key (bracket-only) and not a
   first-value-wins PluginNotFoundError (plain+bracket).
   A wholly absent id still fails Missing key, the scalar
   location= form still wins ahead of id (field order),
   unknown keys stay ignored, and a single (even empty)
   id reaches the handler. Failures are collected so the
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

let store = Session_store.create_store ()

let ctx =
  Server_handlers.make_context ~directory:"/tmp" ~project_id:"proj_1"
    ~version:"2.5.1" ~urls:[ "http://127.0.0.1:4096" ] ~tmp:"/tmp/opencode"
    ~hostname:"host" store

let call ?password path =
  let request =
    match
      Http_server.parse_request
        (Printf.sprintf "GET %s HTTP/1.1\r\nhost: localhost\r\n\r\n" path)
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  Http_server.handle ?password ~handler:(Server_handlers.handler ctx) request

let () =
  Server_gap.configure ~directory:"/tmp" ~project_id:"proj_1" ();
  let expect name path status needles =
    let r = call path in
    check
      (Printf.sprintf "%s (got %d)" name r.status)
      (r.status = status
       && List.for_all (contains r.body) needles)
  in
  let query_kind = {|"kind":"Query"|} in
  let id_error =
    [ query_kind; {|Expected Plugin.ID\n  at [\"id\"]|} ]
  in
  let missing_error =
    [ query_kind; {|Missing key\n  at [\"id\"]|} ]
  in
  let not_found = [ {|"PluginNotFoundError"|} ] in
  (* Decoded queries reach the handler: unknown plugin id. *)
  expect "single id" "/api/plugin/gui?id=plug" 404 not_found;
  expect "empty id" "/api/plugin/gui?id=" 404 not_found;
  expect "unknown dup bracket ignored"
    "/api/plugin/gui?bogus=1&bogus=2&bogus[]=3&id=plug" 404 not_found;
  expect "location directory + id"
    "/api/plugin/gui?location[directory]=/tmp&id=plug" 404 not_found;
  (* Wholly absent id: Missing key. *)
  expect "missing id" "/api/plugin/gui" 400 missing_error;
  expect "unknown only missing id" "/api/plugin/gui?bogus=1" 400
    missing_error;
  expect "incomplete bracket missing id" "/api/plugin/gui?id[=plug" 400
    missing_error;
  (* Repeated / bracket id: Expected Plugin.ID, before handler. *)
  expect "dup plain" "/api/plugin/gui?id=a&id=b" 400 id_error;
  expect "dup plain same" "/api/plugin/gui?id=a&id=a" 400 id_error;
  expect "bracket empty" "/api/plugin/gui?id[]=a" 400 id_error;
  expect "bracket index" "/api/plugin/gui?id[0]=a" 400 id_error;
  expect "bracket object" "/api/plugin/gui?id[foo]=a" 400 id_error;
  expect "bracket nested" "/api/plugin/gui?id[foo][bar]=a" 400 id_error;
  expect "encoded bracket" "/api/plugin/gui?id%5B%5D=a" 400 id_error;
  expect "plain+bracket" "/api/plugin/gui?id=a&id[]=b" 400 id_error;
  expect "bracket+plain" "/api/plugin/gui?id[]=b&id=a" 400 id_error;
  expect "plain+object" "/api/plugin/gui?id=a&id[foo]=b" 400 id_error;
  expect "dup bracket" "/api/plugin/gui?id[]=a&id[]=b" 400 id_error;
  expect "bracket empty value" "/api/plugin/gui?id[]=" 400 id_error;
  (* Field order: location before id. *)
  expect "scalar location beats bracket id"
    "/api/plugin/gui?location=/tmp&id[]=a" 400
    [ query_kind; {|Expected object\n  at [\"location\"]|} ];
  expect "scalar location beats missing id" "/api/plugin/gui?location=/tmp"
    400
    [ query_kind; {|Expected object\n  at [\"location\"]|} ];
  expect "location directory + bracket id"
    "/api/plugin/gui?location[directory]=/tmp&id[]=a" 400 id_error;
  (* Auth first: no credentials, bracket id still 401. *)
  let r = call ~password:"fake-password" "/api/plugin/gui?id[]=a" in
  check
    (Printf.sprintf "auth first bracket id (got %d)" r.status)
    (r.status = 401);
  if !failures = [] then
    Printf.printf "test_serve_plugin_gui_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_plugin_gui_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
