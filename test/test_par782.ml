(* par782: serve experimental.artifacts.list ordering strip.

   Original (read-only text, ~/workspace/opencode, clone 2.5.1
   vs aligned 2.6.6): core/src/artifact.ts Artifact.list
   queries the artifact table with
   orderBy(desc(time_updated), desc(id)) after the
   project/session/provider filters, so the most recently
   updated artifact lists first and equal updated stamps break
   by descending id. The gap: ococ's list handler returned the
   in-memory collection verbatim (seed/load order, create
   prepends, update keeps its slot), and load_artifacts even
   seeded ties id ASC -- so an updated old artifact stayed
   buried and same-stamp rows came back id-ascending after a
   restart. Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par782" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let state =
    Server_gap.make_state ~directory:root ~project_id:"proj_782" ()
  in
  Server_gap.set_flags state
    (Json.Object [ ("artifacts", Json.Bool true) ]);
  let item ?session_id id provider updated =
    Json.Object
      [
        ( "info",
          Json.Object
            ([
               ("id", Json.String id);
               ("provider", Json.String provider);
             ]
            @ (match session_id with
               | Some session_id ->
                   [ ("sessionID", Json.String session_id) ]
               | None -> [])
            @ [
                ("title", Json.String id);
                ("entry", Json.String "index.html");
                ("url", Json.String ("/view/" ^ id));
                ( "time",
                  Json.Object
                    [
                      ("created", Json.Number "1000");
                      ( "updated",
                        Json.Number (string_of_int updated) );
                    ] );
              ]) );
        ("files", Json.Object []);
        ("projectID", Json.String "proj_782");
        ("directory", Json.String root);
      ]
  in
  (* Deliberately scrambled: oldest first, ties id-ascending. *)
  Server_gap.seed state "artifact"
    [
      item "art_a" "local" 1000;
      item ~session_id:"ses_owner782" "art_b" "local" 3000;
      item "art_c" "console" 2000;
      item ~session_id:"ses_owner782" "art_d" "local" 3000;
      item "art_e" "local" 2000;
    ];
  let call path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf "GET %s HTTP/1.1\r\nhost: localhost\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let ids body =
    match Json.parse body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array rows) ->
            List.filter_map
              (fun row ->
                match Json.find "id" row with
                | Some (Json.String id) -> Some id
                | _ -> None)
              rows
        | _ -> [])
    | Error _ -> []
  in
  let r = call "/api/experimental/artifacts" in
  check "artifacts.list 200" (r.status = 200);
  check "artifacts.list desc updated, desc id tie"
    (ids r.body
    = [ "art_d"; "art_b"; "art_e"; "art_c"; "art_a" ]);
  let r = call "/api/experimental/artifacts?provider=local" in
  check "artifacts.list provider filter keeps order"
    (ids r.body = [ "art_d"; "art_b"; "art_e"; "art_a" ]);
  (* Session filter needs a resolvable session; with no db or
     lookup hook the state rides as unverifiable (par768). *)
  let r =
    call "/api/experimental/artifacts?sessionID=ses_owner782"
  in
  check "artifacts.list session filter keeps order"
    (ids r.body = [ "art_d"; "art_b" ]);
  if !failures <> [] then begin
    Printf.eprintf "test_par782: %d/%d failed\n"
      (List.length !failures) !total;
    List.iter
      (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par782 ok (%d checks)\n" !total
