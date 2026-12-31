(* par750: serve session message response face, stored
   location-switched workspaceID echo.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): the stored SessionMessage.LocationSwitched
   carries the full Location.Ref { directory, workspaceID? } in
   both location and previous.location
   (schema/src/session-message.ts, schema/src/location.ts), but
   every HTTP message success shape is PublicSessionMessage
   (protocol/src/groups/message.ts): the location-switched
   variant is PublicLocationSwitched, location and
   previous.location replaced by Location.PublicRef = Ref minus
   workspaceID, i.e. { directory } only. PublicSessionMessage
   covers session.messages, session.message, session.context
   and PublicSessionTransfer.messages for
   experimental.session.export. So a stored message that
   legitimately carries a workspaceID (workspace move) must not
   echo it in any of those responses, while the stored message
   itself keeps it (persistence encoding stays the full Ref).
   Client-sent workspaceID excess at import decode is already
   stripped (q44); this pins the stored-row response echo, the
   message-face sibling of par749. Schema-derived, not a
   dual-serve capture. Failures are collected so the red count
   shows. *)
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
  let root = mktemp "par750root" in
  Unix.mkdir (Filename.concat root ".git") 0o755;
  Unix.putenv "HOME" root;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_750"
      ~version:"2.6.6" store
  in
  let bus = Server_sse.create_bus () in
  let producer = Server_events.of_context ctx bus in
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
  let field name json = Json.find name json in
  let str_field name json =
    match field name json with Some (Json.String v) -> Some v | _ -> None
  in
  let keys json =
    match json with Json.Object fields -> List.map fst fields | _ -> []
  in
  let parse body =
    match Json.parse body with Ok json -> json | Error _ -> Json.Object []
  in
  let data_of body =
    match field "data" (parse body) with
    | Some data -> data
    | None -> Json.Object []
  in
  (* PublicLocationSwitched: location and previous.location are
     exactly { directory }; projectID/subpath/metadata kept. *)
  let public_switched msg directory previous_directory =
    str_field "type" msg = Some "location-switched"
    && (match field "location" msg with
        | Some loc ->
            keys loc = [ "directory" ]
            && str_field "directory" loc = Some directory
        | None -> false)
    && str_field "projectID" msg = Some "proj_750"
    && str_field "subpath" msg = Some "sub"
    && (match field "previous" msg with
        | Some previous ->
            keys previous = [ "location"; "projectID"; "subpath" ]
            && str_field "projectID" previous = Some "proj_prev750"
            && str_field "subpath" previous = Some "prev-sub"
            && (match field "location" previous with
                | Some loc ->
                    keys loc = [ "directory" ]
                    && str_field "directory" loc = Some previous_directory
                | None -> false)
        | None -> false)
    && (match field "metadata" msg with
        | Some metadata ->
            (* Opaque metadata is not a location: kept verbatim. *)
            str_field "workspaceID" metadata = Some "ws_meta750"
        | None -> false)
  in
  (* Seed a session whose history holds a stored
     location-switched message carrying workspaceIDs (workspace
     move row), plus a plain user message. *)
  let session_id = "ses_par750ws000000000000001" in
  (match
     Session_store.create store ~id:session_id ~projectID:"proj_750"
       ~location:{ Session.directory = root; workspaceID = Some "ws_750" }
       ~subpath:"" ()
   with
   | Ok _ -> ()
   | Error _ -> failwith "seed session");
  let switched =
    Message.location_switched
      ~metadata:[ ("workspaceID", Message.String "ws_meta750") ]
      ~projectID:"proj_750" ~subpath:"sub"
      ~previous:
        ( { Message.directory = root ^ "/prev"; workspaceID = Some "ws_prev750" },
          Some "proj_prev750", Some "prev-sub" )
      { Message.directory = root; workspaceID = Some "ws_750" }
  in
  let switched_id = Message.id switched in
  (match Session_store.append_message store session_id switched with
   | Ok _ -> ()
   | Error _ -> failwith "append switched");
  (match
     Session_store.append_message store session_id
       (Message.user ~id:"msg_par750user0000000000001"
          ~time_created:1700000003000L "hi")
   with
   | Ok _ -> ()
   | Error _ -> failwith "append user");
  let find_switched items =
    List.find_opt (fun item -> str_field "id" item = Some switched_id) items
  in
  (* 1. session.messages list. *)
  let r = call "GET" ("/api/session/" ^ session_id ^ "/message") () in
  check
    (Printf.sprintf "messages list PublicRef (%d %s)" r.status r.body)
    (r.status = 200
    &&
    match data_of r.body with
    | Json.Array items -> (
        match find_switched items with
        | Some msg -> public_switched msg root (root ^ "/prev")
        | None -> false)
    | _ -> false);
  (* 2. session.message get. *)
  let r =
    call "GET" ("/api/session/" ^ session_id ^ "/message/" ^ switched_id) ()
  in
  check
    (Printf.sprintf "message get PublicRef (%d %s)" r.status r.body)
    (r.status = 200 && public_switched (data_of r.body) root (root ^ "/prev"));
  (* 3. session.context. *)
  let r = call "GET" ("/api/session/" ^ session_id ^ "/context") () in
  check
    (Printf.sprintf "context PublicRef (%d %s)" r.status r.body)
    (r.status = 200
    &&
    match data_of r.body with
    | Json.Array items -> (
        match find_switched items with
        | Some msg -> public_switched msg root (root ^ "/prev")
        | None -> false)
    | _ -> false);
  (* 4. experimental.session.export transfer messages. *)
  let r =
    call "GET" ("/api/experimental/session/" ^ session_id ^ "/export") ()
  in
  check
    (Printf.sprintf "export messages PublicRef (%d %s)" r.status r.body)
    (r.status = 200
    &&
    match field "messages" (data_of r.body) with
    | Some (Json.Array items) -> (
        match find_switched items with
        | Some msg -> public_switched msg root (root ^ "/prev")
        | None -> false)
    | _ -> false);
  (* 5. Plain user message in the list: no regression. *)
  let r = call "GET" ("/api/session/" ^ session_id ^ "/message") () in
  check
    (Printf.sprintf "plain user message kept (%d %s)" r.status r.body)
    (r.status = 200
    &&
    match data_of r.body with
    | Json.Array items ->
        List.exists
          (fun item ->
            str_field "type" item = Some "user"
            && str_field "text" item = Some "hi")
          items
    | _ -> false);
  (* 6. Import family pin: client-sent workspaceID excess in an
     imported location-switched message stays stripped in the
     following messages list (q44 decode face). *)
  let import_id = "ses_par750import00000000001" in
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (Printf.sprintf
           {|{"info":{"id":%S,"projectID":"global","cost":0,"tokens":{"input":0,"output":0,"reasoning":0,"cache":{"read":0,"write":0}},"time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":%S}},"messages":[{"id":"msg_par750importsw00000001","type":"location-switched","location":{"directory":%S,"workspaceID":"ws_import"},"previous":{"location":{"directory":%S,"workspaceID":"ws_import_prev"}},"time":{"created":1700000002000}}]}|}
           import_id root root root)
      ()
  in
  let l = call "GET" ("/api/session/" ^ import_id ^ "/message") () in
  check
    (Printf.sprintf "imported switched excess stripped (%d %s / %d %s)"
       r.status r.body l.status l.body)
    (r.status = 200 && l.status = 200
    &&
    match data_of l.body with
    | Json.Array [ msg ] ->
        (match field "location" msg with
         | Some loc -> keys loc = [ "directory" ]
         | None -> false)
        &&
        (match field "previous" msg with
         | Some previous -> (
             match field "location" previous with
             | Some loc -> keys loc = [ "directory" ]
             | None -> false)
         | None -> false)
    | _ -> false);
  (* 7. Response stripping must not mutate the stored message:
     history and the persistence encoding keep the full Ref. *)
  check "stored message keeps workspaceID"
    (match Session_store.get store session_id with
     | Some session -> (
         match
           List.find_opt
             (fun m -> Message.id m = switched_id)
             (Session.history session)
         with
         | Some (Message.LocationSwitched m) ->
             m.location.workspaceID = Some "ws_750"
             &&
             (match m.previous with
              | Some (loc, _, _) -> loc.workspaceID = Some "ws_prev750"
              | None -> false)
             &&
             (match Message_json.to_json (Message.LocationSwitched m) with
              | Message.Object fields -> (
                  match List.assoc_opt "location" fields with
                  | Some (Message.Object loc) ->
                      List.assoc_opt "workspaceID" loc
                      = Some (Message.String "ws_750")
                  | _ -> false)
              | _ -> false)
         | _ -> false)
     | None -> false);
  if !failures <> [] then (
    Printf.printf "test_par750: %d/%d failed: %s\n" (List.length !failures)
      !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else Printf.printf "test_par750 ok (%d checks)\n" !total
