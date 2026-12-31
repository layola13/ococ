(* par749: serve session.create response face, stored-row
   workspaceID echo through Session.info_json.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): the stored Session.Info location is the full
   Location.Ref { directory, workspaceID? }
   (schema/src/session.ts, schema/src/location.ts), but every
   HTTP session-info response is PublicSessionInfo
   (protocol/src/groups/session.ts): Session.Info fields with
   location replaced by Location.PublicRef = Ref minus
   workspaceID, i.e. { directory } only. PublicSessionInfo is
   the success shape for session.list, session.create,
   experimental.session.import, session.get and session.fork,
   and PublicSessionTransfer.info for experimental.session.
   export. So a stored row that legitimately carries a
   workspaceID (workspace location, parent inheritance) must
   not echo it in any of those responses, while the row itself
   keeps it: the session.created event data/envelope location
   is the full Ref and still carries it (par748). Client-sent
   workspaceID excess at decode is already stripped (q46);
   this pins the stored-row response echo. Schema-derived, not
   a dual-serve capture. Failures are collected so the red
   count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let mktemp prefix =
    let path = Filename.temp_file prefix "" in
    Sys.remove path;
    Unix.mkdir path 0o755;
    path
  in
  let root = mktemp "par749root" in
  Unix.mkdir (Filename.concat root ".git") 0o755;
  Unix.putenv "HOME" root;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_749"
      ~version:"2.6.6" store
  in
  let bus = Server_sse.create_bus () in
  let producer = Server_events.of_context ctx bus in
  let sub_ = Server_sse.subscribe bus () in
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_events.handler ctx producer) request
  in
  let drain () =
    let rec go acc =
      match Server_sse.poll sub_ with
      | Some (Ok frame) -> go (frame :: acc)
      | _ -> List.rev acc
    in
    go []
    |> List.filter_map (fun frame ->
           let text = String.trim frame in
           if String.length text <= 5 then None
           else
             match Json.parse (String.sub text 5 (String.length text - 5)) with
             | Ok event -> Some event
             | Error _ -> None)
  in
  let field name json = Json.find name json in
  let str_field name json =
    match field name json with Some (Json.String v) -> Some v | _ -> None
  in
  let keys json =
    match json with Json.Object fields -> List.map fst fields | _ -> []
  in
  let response_data body =
    match Json.parse body with
    | Ok json -> (
        match field "data" json with Some data -> data | None -> Json.Object [])
    | Error _ -> Json.Object []
  in
  (* PublicRef: location is exactly { directory }, last key. *)
  let public_location data directory =
    match field "location" data with
    | Some loc ->
        keys loc = [ "directory" ]
        && str_field "directory" loc = Some directory
    | None -> false
  in
  (* Seed a stored parent row carrying a workspaceID, metadata
     and permissions (workspace location row). *)
  let ws_parent = "ses_par749wsparent000000001" in
  (match
     Session_store.create store ~id:ws_parent ~projectID:"proj_ws749"
       ~location:{ Session.directory = root; workspaceID = Some "ws_749" }
       ~subpath:""
       ~metadata:[ ("label", Json.String "ws-meta") ]
       ~permissions:
         (Json.Array
            [
              Json.Object
                [
                  ("action", Json.String "read");
                  ("resource", Json.String "*");
                  ("effect", Json.String "allow");
                ];
            ])
       ()
   with
   | Ok _ -> ()
   | Error _ -> failwith "seed ws parent");
  (* 1. Child create inherits the parent row (full Ref inside),
     but the create response location is PublicRef; metadata and
     permissions inheritance does not regress; wire key order
     keeps location last. *)
  let ws_child = "ses_par749wschild0000000001" in
  let r =
    call "POST" "/api/session"
      ~body:(Printf.sprintf {|{"id":%S,"parentID":%S}|} ws_child ws_parent)
      ()
  in
  let events = drain () in
  let data = response_data r.body in
  check
    (Printf.sprintf "ws child create response PublicRef (%d %s)" r.status
       r.body)
    (r.status = 200 && public_location data root);
  check
    (Printf.sprintf "ws child create key order, location last (%s)" r.body)
    (keys data
     = [
         "id";
         "parentID";
         "projectID";
         "cost";
         "tokens";
         "time";
         "metadata";
         "permissions";
         "location";
       ]);
  check
    (Printf.sprintf "ws child metadata/permissions kept (%s)" r.body)
    (match (field "metadata" data, field "permissions" data) with
     | Some metadata, Some (Json.Array [ rule ]) ->
         str_field "label" metadata = Some "ws-meta"
         && str_field "action" rule = Some "read"
         && str_field "resource" rule = Some "*"
         && str_field "effect" rule = Some "allow"
     | _ -> false);
  (* The created event still carries the full Ref (par748). *)
  check "ws child created event full Ref kept"
    (match
       List.find_opt
         (fun event ->
           str_field "type" event = Some "session.created"
           && str_field "sessionID"
                (match field "data" event with
                 | Some d -> d
                 | None -> Json.Object [])
              = Some ws_child)
         events
     with
     | Some event -> (
         match field "data" event with
         | Some d -> (
             match field "location" d with
             | Some loc ->
                 keys loc = [ "directory"; "workspaceID" ]
                 && str_field "workspaceID" loc = Some "ws_749"
             | None -> false)
         | None -> false)
     | None -> false);
  (* 2. Idempotent re-create of the stored ws row itself returns
     it unchanged except the PublicRef response shape. *)
  let r =
    call "POST" "/api/session" ~body:(Printf.sprintf {|{"id":%S}|} ws_parent) ()
  in
  ignore (drain ());
  check
    (Printf.sprintf "ws row re-create response PublicRef (%d %s)" r.status
       r.body)
    (r.status = 200 && public_location (response_data r.body) root);
  (* 3. Same family: get, list, export, fork of ws rows. *)
  let g = call "GET" ("/api/session/" ^ ws_child) () in
  check
    (Printf.sprintf "ws child get PublicRef (%d %s)" g.status g.body)
    (g.status = 200 && public_location (response_data g.body) root);
  let l = call "GET" "/api/session?limit=50" () in
  check
    (Printf.sprintf "list ws rows PublicRef (%d %s)" l.status l.body)
    (l.status = 200
    &&
    match field "data" (match Json.parse l.body with Ok j -> j | Error _ -> Json.Object []) with
    | Some (Json.Array items) ->
        List.exists (fun item -> str_field "id" item = Some ws_parent) items
        && List.for_all (fun item -> public_location item root) items
    | _ -> false);
  let e =
    call "GET" ("/api/experimental/session/" ^ ws_parent ^ "/export") ()
  in
  check
    (Printf.sprintf "ws parent export info PublicRef (%d %s)" e.status e.body)
    (e.status = 200
    &&
    match field "info" (response_data e.body) with
    | Some info -> public_location info root
    | None -> false);
  (* 4. Import family: info.location/payload workspaceID excess
     stays stripped in the import response and the following
     get; legal metadata/permissions survive. *)
  let import_id = "ses_par749import00000000001" in
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (Printf.sprintf
           {|{"info":{"id":%S,"projectID":"global","cost":0,"tokens":{"input":0,"output":0,"reasoning":0,"cache":{"read":0,"write":0}},"time":{"created":1700000000000,"updated":1700000001000},"title":"par749 import","location":{"directory":%S,"workspaceID":"ws_import"},"metadata":{"label":"import-meta"},"permissions":[{"action":"edit","resource":"*","effect":"ask"}]},"messages":[{"id":"msg_par749import0000000001","type":"user","text":"hi","time":{"created":1700000002000}}],"location":{"directory":%S,"workspaceID":"ws_payload"}}|}
           import_id root root)
      ()
  in
  ignore (drain ());
  let data = response_data r.body in
  check
    (Printf.sprintf "import response PublicRef, fields kept (%d %s)" r.status
       r.body)
    (r.status = 200 && public_location data root
    && str_field "title" data = Some "par749 import"
    && (match field "metadata" data with
        | Some metadata -> str_field "label" metadata = Some "import-meta"
        | None -> false));
  let g = call "GET" ("/api/session/" ^ import_id) () in
  check
    (Printf.sprintf "imported get PublicRef (%d %s)" g.status g.body)
    (g.status = 200 && public_location (response_data g.body) root);
  (* Fork family: give the imported row a stored workspaceID
     (as a workspace-location row would carry), then fork. *)
  (match Session_store.get store import_id with
   | Some session ->
       session.Session.location <-
         { session.Session.location with workspaceID = Some "ws_fork" }
   | None -> failwith "imported row present");
  let f = call "POST" ("/api/session/" ^ import_id ^ "/fork") ~body:"{}" () in
  ignore (drain ());
  check
    (Printf.sprintf "stored-ws fork response PublicRef (%d %s)" f.status
       f.body)
    (f.status = 200 && public_location (response_data f.body) root);
  (* 5. Plain row without workspaceID: no regression. *)
  let plain_id = "ses_par749plain000000000001" in
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":%S,"title":"plain","metadata":{"k":1},"permissions":[]}|}
           plain_id)
      ()
  in
  ignore (drain ());
  let data = response_data r.body in
  check
    (Printf.sprintf "plain create PublicRef, fields kept (%d %s)" r.status
       r.body)
    (r.status = 200 && public_location data root
    && str_field "title" data = Some "plain"
    && field "metadata" data <> None
    && field "permissions" data = Some (Json.Array []));
  (* 6. Response stripping must not mutate the stored rows: the
     parent and inherited child rows keep their workspaceID. *)
  check "stored rows keep workspaceID"
    (match
       ( Session_store.get store ws_parent,
         Session_store.get store ws_child )
     with
     | Some parent, Some child ->
         parent.Session.location.workspaceID = Some "ws_749"
         && child.Session.location.workspaceID = Some "ws_749"
     | _ -> false);
  if !failures <> [] then (
    Printf.printf "test_par749: %d/%d failed: %s\n" (List.length !failures)
      !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else Printf.printf "test_par749 ok (%d checks)\n" !total
