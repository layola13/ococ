(* par780: serve integration.list name-order strip.

   Original (read-only text, ~/workspace/opencode):
   core/src/integration.ts sortedEntries() orders entries by
   ref.name.localeCompare (stable toSorted), and
   Integration.list maps over sortedEntries(); handlers/
   integration.ts then only filters managed-policy denies, so
   the wire order is name order regardless of registration
   order. Integration.get is a by-id lookup, unordered.
   The gap: ococ integration.list (server_gap crud) returns
   the seeded collection order verbatim. The CLI seed happens
   to pre-sort, but rows appended after seeding -- e.g. a
   wellknown.add row appended to the collection -- land at
   the end whatever their name, and any unsorted seed leaks
   through. Sorting belongs at the list surface.
   Clone is 2.5.1-era text vs the 2.6.6 alignment target;
   order shape is derived from that text, not from a
   dual-serve capture. Failures are collected so the red
   count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par780" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Server_gap.default_state.Server_gap.directory <- root;
  Server_gap.default_state.Server_gap.project_id <- "proj_780";
  let row id name =
    Json.Object
      [
        ("id", Json.String id);
        ("name", Json.String name);
        ("methods", Json.Array []);
        ("connections", Json.Array []);
      ]
  in
  (* Registration order deliberately not name order; equal
     names must keep registration order (stable sort). *)
  Server_gap.seed Server_gap.default_state "integration"
    [
      row "zeta" "Zeta";
      row "same-1" "Same";
      row "alpha" "alpha";
      row "beta" "Beta";
      row "same-2" "Same";
      row "apple" "apple";
    ];
  Server_gap.seed Server_gap.default_state "credential" [];
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_780"
      ~version:"2.6.6" store
  in
  let call method_ path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
             method_ path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let ids body =
    match Json.parse body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array rows) ->
            List.filter_map
              (fun item ->
                match Json.find "id" item with
                | Some (Json.String id) -> Some id
                | _ -> None)
              rows
        | _ -> [])
    | Error _ -> []
  in
  let r = call "GET" "/api/integration" in
  check "integration.list 200" (r.status = 200);
  check "integration.list name localeCompare order, stable ties"
    (ids r.body = [ "alpha"; "apple"; "beta"; "same-1"; "same-2"; "zeta" ]);
  (* A row appended after seeding (wellknown.add shape) sorts
     into place instead of staying at the end. *)
  Server_gap.seed Server_gap.default_state "integration"
    [
      row "zeta" "Zeta";
      row "alpha" "alpha";
      row "aardvark" "Aardvark";
    ];
  let r = call "GET" "/api/integration" in
  check "appended row sorts into name order"
    (ids r.body = [ "aardvark"; "alpha"; "zeta" ]);
  (* Case ties: localeCompare puts lowercase before uppercase
     for otherwise-equal names. *)
  Server_gap.seed Server_gap.default_state "integration"
    [ row "upper" "Delta"; row "lower" "delta" ];
  let r = call "GET" "/api/integration" in
  check "localeCompare lowercase-before-uppercase tie"
    (ids r.body = [ "lower"; "upper" ]);
  (* get stays a by-id lookup; unknown id is the tagged 404. *)
  let r = call "GET" "/api/integration/upper" in
  check "integration.get by id still 200" (r.status = 200);
  let r = call "GET" "/api/integration/nope" in
  check "integration.get unknown 404" (r.status = 404);
  if !failures <> [] then begin
    Printf.eprintf "test_par780: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter
      (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par780 ok (%d checks)\n" !total
