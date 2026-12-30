(* serve plugin.gui query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/plugin.ts plugin.gui query Struct
   { ...LocationQuery.fields, id: Plugin.ID } (id required);
   schema/src/plugin.ts Plugin.ID = String branded "Plugin.ID"
   with identifier "Plugin.ID" (same construction as
   Project.ID, whose repeated-key decode is dual-serve pinned
   Expected Project.ID in par121/par150). A scalar id given
   repeated or bracket keys (id[]=, id[0]=, id[foo]=,
   plain+bracket mixes, percent-encoded brackets) decodes as
   an array/object and fails Expected Plugin.ID at ["id"]
   (kind Query) before the handler. A wholly absent id still
   fails Missing key; bracket-only is present-but-wrong-shape,
   not missing. The scalar-location error (LocationQuery
   fields come first) beats both. An id that decodes reaches
   the handler: unknown/empty/malformed-percent ids answer
   404 PluginNotFoundError carrying pluginID. Unknown keys
   are ignored.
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
  let dir = Filename.temp_file "plugingui" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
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
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && contains r.body needle)
  in
  let gui query = "/api/plugin/gui" ^ query in
  (* Decoded ids reach the handler: unknown id is 404, not 400. *)
  expect "unknown id" (gui "?id=nope") 404 "PluginNotFoundError";
  expect "unknown id pluginID" (gui "?id=nope") 404 {|"pluginID":"nope"|};
  expect "empty id" (gui "?id=") 404 {|"pluginID":""|};
  expect "bare id key" (gui "?id") 404 "PluginNotFoundError";
  expect "malformed percent id" (gui "?id=%zz") 404 "PluginNotFoundError";
  expect "unknown key ignored" (gui "?bogus[]=1&id=nope") 404
    "PluginNotFoundError";
  expect "object location ok" (gui "?location[directory]=&id=nope") 404
    "PluginNotFoundError";
  (* Wholly absent id: Missing key, kind Query. *)
  expect "missing id" (gui "") 400 {|Missing key\n  at [\"id\"]|};
  expect "missing id kind" (gui "") 400 {|"kind":"Query"|};
  expect "missing id with unknown key" (gui "?bogus=1") 400 "Missing key";
  (* Scalar location (LocationQuery fields first) beats id decode. *)
  expect "scalar location beats missing" (gui "?location=/tmp") 400
    {|Expected object\n  at [\"location\"]|};
  expect "scalar location beats bracket id" (gui "?location=/tmp&id[]=x")
    400 {|Expected object\n  at [\"location\"]|};
  (* Repeated / bracket id fails decode: Expected Plugin.ID. *)
  let q_id = {|Expected Plugin.ID\n  at [\"id\"]|} in
  List.iter
    (fun (name, query) ->
      expect name (gui ("?" ^ query)) 400 q_id;
      expect (name ^ " kind") (gui ("?" ^ query)) 400 {|"kind":"Query"|})
    [
      ("dup", "id=a&id=b");
      ("dup same value", "id=a&id=a");
      ("dup encoded key", "id=a&%69d=b");
      ("bracket empty", "id[]=a");
      ("bracket index", "id[0]=a");
      ("bracket key", "id[foo]=a");
      ("plain+bracket", "id=a&id[]=b");
      ("bracket+plain", "id[]=b&id=a");
      ("encoded bracket", "id%5B%5D=a");
    ];
  if !failures <> [] then begin
    Printf.eprintf "serve_plugingui_query: %d/%d FAILED:\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.eprintf "  - %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "serve_plugingui_query: %d/%d ok\n" !total !total
