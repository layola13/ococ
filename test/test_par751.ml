(* par751: serve session.inbox.list move payload PublicRef strip.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): the stored SessionInbox.MovePayload carries the
   full Location.Ref { directory, workspaceID? } (schema/src/
   session-inbox.ts, schema/src/location.ts), but the
   session.inbox.list success shape is PublicInboxInfo
   (protocol/src/groups/session.ts): the move variant is
   PublicMove, payload.location replaced by Location.PublicRef,
   Ref minus workspaceID, so { directory } only; the media-uri
   variant SessionMediaInboxResponse shares PublicMove. Generated
   move payloads are directory-only already (move_payload), so
   the gap is a stored row from a foreign writer (attach_db loads
   payload verbatim) echoing workspaceID and any payload excess
   through inbox_item_json. The session.inbox.enqueued event item
   is SessionInbox.Item with the full Ref by design
   (schema/src/session-event.ts), so the event/persistence
   encoding keeps workspaceID and only the HTTP list response
   strips. Schema-derived, not a dual-serve capture. Failures are
   collected so the red count shows. *)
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
  let root = mktemp "par751root" in
  Unix.mkdir (Filename.concat root ".git") 0o755;
  Unix.putenv "HOME" root;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_751"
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
  let session_id = "ses_par751ws000000000000001" in
  (match
     Session_store.create store ~id:session_id ~projectID:"proj_751"
       ~location:{ Session.directory = root; workspaceID = Some "ws_751" }
       ~subpath:"" ()
   with
   | Ok _ -> ()
   | Error _ -> failwith "seed session");
  let deep = ctx.Server_handlers.deep in
  (* Foreign-writer move row: full Ref plus payload/location
     excess a schema encode would drop. *)
  let move_id = "msg_par751move0000000000001" in
  ignore
    (Session_deep.admit deep ~session_id ~id:move_id ~kind:"move"
       ~payload:
         (Json.Object
            [
              ( "location",
                Json.Object
                  [
                    ("directory", Json.String (root ^ "/dest"));
                    ("workspaceID", Json.String "ws_751");
                    ("extraLoc", Json.String "drop");
                  ] );
              ("projectID", Json.String "proj_dest751");
              ("subpath", Json.String "dest-sub");
              ("extraPayload", Json.String "drop");
            ])
       ~delivery:"queue" ~admitted_after:0);
  (* Move row without subpath. *)
  let move2_id = "msg_par751move0000000000002" in
  ignore
    (Session_deep.admit deep ~session_id ~id:move2_id ~kind:"move"
       ~payload:
         (Json.Object
            [
              ( "location",
                Json.Object
                  [
                    ("directory", Json.String root);
                    ("workspaceID", Json.String "ws_751b");
                  ] );
              ("projectID", Json.String "proj_751");
            ])
       ~delivery:"steer" ~admitted_after:0);
  (* Plain user row: opaque metadata is not a location. *)
  let user_id = "msg_par751user0000000000001" in
  ignore
    (Session_deep.admit deep ~session_id ~id:user_id ~kind:"user"
       ~payload:
         (Json.Object
            [
              ("text", Json.String "hi");
              ( "metadata",
                Json.Object [ ("workspaceID", Json.String "ws_meta751") ] );
            ])
       ~delivery:"steer" ~admitted_after:0);
  let list_items () =
    let r = call "GET" ("/api/session/" ^ session_id ^ "/inbox") () in
    ( r,
      match data_of r.body with
      | Json.Array items -> items
      | _ -> [] )
  in
  let find_item items id =
    List.find_opt (fun item -> str_field "id" item = Some id) items
  in
  (* 1. Move item: PublicRef location, schema field order/shape. *)
  let r, items = list_items () in
  check
    (Printf.sprintf "inbox move PublicRef (%d %s)" r.status r.body)
    (r.status = 200
    &&
    match find_item items move_id with
    | Some item ->
        keys item
        = [ "id"; "sessionID"; "time"; "type"; "payload"; "delivery" ]
        && str_field "type" item = Some "move"
        && str_field "delivery" item = Some "queue"
        &&
        (match field "payload" item with
         | Some payload ->
             keys payload = [ "location"; "projectID"; "subpath" ]
             && str_field "projectID" payload = Some "proj_dest751"
             && str_field "subpath" payload = Some "dest-sub"
             &&
             (match field "location" payload with
              | Some loc ->
                  keys loc = [ "directory" ]
                  && str_field "directory" loc = Some (root ^ "/dest")
              | None -> false)
         | None -> false)
    | None -> false);
  (* 2. Move without subpath: payload is location+projectID only. *)
  check "inbox move without subpath PublicRef"
    (match find_item items move2_id with
     | Some item -> (
         match field "payload" item with
         | Some payload ->
             keys payload = [ "location"; "projectID" ]
             &&
             (match field "location" payload with
              | Some loc ->
                  keys loc = [ "directory" ]
                  && str_field "directory" loc = Some root
              | None -> false)
         | None -> false)
     | None -> false);
  (* 3. No workspaceID anywhere in the move rows of the raw body
     (the user metadata one below is the only survivor). *)
  check "inbox list body workspaceID only in user metadata"
    (let needle = "\"workspaceID\"" in
     let rec count from acc =
       match
         try Some (String.index_from r.body from '"') with _ -> None
       with
       | None -> acc
       | Some i ->
           if
             i + String.length needle <= String.length r.body
             && String.sub r.body i (String.length needle) = needle
           then count (i + 1) (acc + 1)
           else count (i + 1) acc
     in
     count 0 0 = 1);
  (* 4. User item kept verbatim, metadata workspaceID included. *)
  check "inbox user item kept"
    (match find_item items user_id with
     | Some item -> (
         str_field "type" item = Some "user"
         &&
         match field "payload" item with
         | Some payload ->
             str_field "text" payload = Some "hi"
             &&
             (match field "metadata" payload with
              | Some metadata ->
                  str_field "workspaceID" metadata = Some "ws_meta751"
              | None -> false)
         | None -> false)
     | None -> false);
  (* 5. Stripping is response-only: the stored payload and the
     full-Ref event/persistence encoding keep workspaceID. *)
  check "stored move payload keeps workspaceID"
    (match Session_deep.find_inbox deep move_id with
     | Some item ->
         (match field "location" item.Session_deep.payload with
          | Some loc -> str_field "workspaceID" loc = Some "ws_751"
          | None -> false)
         &&
         (match
            field "payload" (Session_deep.inbox_item_json item)
          with
          | Some payload -> (
              match field "location" payload with
              | Some loc -> str_field "workspaceID" loc = Some "ws_751"
              | None -> false)
          | None -> false)
     | None -> false);
  (* 6. Unknown session still 404s (no shape regression). *)
  let r = call "GET" "/api/session/ses_par751unknown00000001/inbox" () in
  check
    (Printf.sprintf "inbox unknown session 404 (%d %s)" r.status r.body)
    (r.status = 404);
  if !failures <> [] then (
    Printf.printf "test_par751: %d/%d failed: %s\n" (List.length !failures)
      !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else Printf.printf "test_par751 ok (%d checks)\n" !total
