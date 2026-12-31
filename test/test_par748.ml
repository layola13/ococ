(* par748: serve session.create created-event remaining payload
   face: projectID source, location shape, subpath, slug/version,
   field set/key order, excess keys, idempotent re-create.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): core create publishes SessionEvent.Created
   once (no session.updated) with projectID =
   projects.resolve(location.directory).id, location = the full
   Location.Ref (directory + optional workspaceID,
   schema/src/location.ts; Created data location is Ref, not
   PublicRef, schema/src/session-event.ts), subpath = location
   relative to the project root, slug = Slug.create(), version =
   app.version, parentID/title/agent/model as given and
   metadata/permissions input ?? parent's (core/src/session.ts).
   The envelope location is the same Ref (publish options
   {location}; schema/src/event.ts Payload location?: Ref).
   Created carries no time/directory/fork/cost/tokens. Wire key
   order is the par113 dual-serve order. Schema-derived, not a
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
  let root = mktemp "par748root" in
  Unix.mkdir (Filename.concat root ".git") 0o755;
  let sub = Filename.concat root "sub" in
  Unix.mkdir sub 0o755;
  let deep = Filename.concat sub "deep" in
  Unix.mkdir deep 0o755;
  let other = mktemp "par748other" in
  Unix.mkdir (Filename.concat other ".git") 0o755;
  Unix.putenv "HOME" root;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_748"
      ~version:"2.6.6" store
  in
  let bus = Server_sse.create_bus () in
  let producer = Server_events.of_context ctx bus in
  let sub_ = Server_sse.subscribe bus () in
  let call ?(body = "") path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "POST %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
             path (String.length body) body)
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
    match json with
    | Json.Object fields -> List.map fst fields
    | _ -> []
  in
  let data_of event =
    match field "data" event with Some data -> data | None -> Json.Object []
  in
  let created_for events id =
    List.find_opt
      (fun event ->
        str_field "type" event = Some "session.created"
        && str_field "sessionID" (data_of event) = Some id)
      events
  in
  let response_data body =
    match Json.parse body with
    | Ok json -> (
        match field "data" json with Some data -> data | None -> Json.Object [])
    | Error _ -> Json.Object []
  in
  (* 1. Full explicit create with excess top-level keys that try
     to spoof event-only fields. *)
  let full = "ses_par748full0000000000001" in
  let r =
    call "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":%S,"title":"t","agent":"plan","model":{"id":"m1","providerID":"p1"},"metadata":{"k":1},"permissions":[],"slug":"spoofed-slug","version":"9.9.9","projectID":"proj_evil","subpath":"evil/path","time":{"created":1},"bogus":1}|}
           full)
  in
  let events = drain () in
  check
    (Printf.sprintf "full create 200, no session.updated (%d %s)" r.status
       r.body)
    (r.status = 200
    && not
         (List.exists
            (fun e -> str_field "type" e = Some "session.updated")
            events));
  (match created_for events full with
   | Some event ->
       let data = data_of event in
       check
         (Printf.sprintf "full created key order/field set (%s)"
            (Json.to_string data))
         (keys data
          = [
              "sessionID";
              "slug";
              "version";
              "projectID";
              "location";
              "subpath";
              "title";
              "agent";
              "model";
              "metadata";
              "permissions";
            ]);
       check
         (Printf.sprintf "full created slug/version/projectID/subpath (%s)"
            (Json.to_string data))
         ((match str_field "slug" data with
           | Some slug -> slug <> "" && slug <> "spoofed-slug"
           | None -> false)
         && str_field "version" data = Some "2.6.6"
         && str_field "projectID" data = Some "proj_748"
         && str_field "subpath" data = Some ""
         && field "time" data = None
         && field "bogus" data = None);
       check
         (Printf.sprintf "full created location directory-only (%s)"
            (Json.to_string data))
         (match field "location" data with
          | Some loc ->
              keys loc = [ "directory" ]
              && str_field "directory" loc = Some root
          | None -> false);
       check
         (Printf.sprintf "full created envelope location (%s)"
            (Json.to_string event))
         (match field "location" event with
          | Some loc ->
              keys loc = [ "directory" ]
              && str_field "directory" loc = Some root
          | None -> false)
   | None -> check "full created event present" false);
  (* 2. Subdir location: subpath relative to project root, same
     project; child inherits location/subpath/projectID. *)
  let sub_id = "ses_par748sub00000000000001" in
  let r =
    call "/api/session"
      ~body:
        (Printf.sprintf {|{"id":%S,"location":{"directory":%S}}|} sub_id deep)
  in
  let child_id = "ses_par748child000000000001" in
  let r2 =
    call "/api/session"
      ~body:(Printf.sprintf {|{"id":%S,"parentID":%S}|} child_id sub_id)
  in
  let events = drain () in
  check "subdir+child create 200" (r.status = 200 && r2.status = 200);
  (match (created_for events sub_id, created_for events child_id) with
   | Some parent_event, Some child_event ->
       let parent_data = data_of parent_event in
       let child_data = data_of child_event in
       check
         (Printf.sprintf "subdir created subpath/projectID (%s)"
            (Json.to_string parent_data))
         (str_field "subpath" parent_data = Some "sub/deep"
         && str_field "projectID" parent_data = Some "proj_748");
       check
         (Printf.sprintf "child created inherits location/subpath/project (%s)"
            (Json.to_string child_data))
         (str_field "parentID" child_data = Some sub_id
         && str_field "subpath" child_data = Some "sub/deep"
         && str_field "projectID" child_data = Some "proj_748"
         && (match field "location" child_data with
             | Some loc -> str_field "directory" loc = Some deep
             | None -> false))
   | _ -> check "subdir+child created events present" false);
  (* 3. Other-project location: event projectID is the resolved
     row project, not the server/producer project. *)
  let other_id = "ses_par748other000000000001" in
  let r =
    call "/api/session"
      ~body:
        (Printf.sprintf {|{"id":%S,"location":{"directory":%S}}|} other_id
           other)
  in
  let events = drain () in
  let row_project = str_field "projectID" (response_data r.body) in
  check
    (Printf.sprintf "other-project response projectID resolved (%d %s)"
       r.status r.body)
    (r.status = 200
    && row_project <> None
    && row_project <> Some "proj_748");
  (match created_for events other_id with
   | Some event ->
       let data = data_of event in
       check
         (Printf.sprintf "other-project created projectID = row (%s vs %s)"
            (Json.to_string data)
            (Option.value row_project ~default:"<none>"))
         (str_field "projectID" data = row_project
         && str_field "subpath" data = Some "")
   | None -> check "other-project created event present" false);
  (* 4. Parent row carrying a workspaceID (stored row from a
     workspace location): child inherits the full Ref, so the
     created data location and envelope location carry
     workspaceID, and projectID is the parent row's. *)
  let ws_parent = "ses_par748wsparent000000001" in
  (match
     Session_store.create store ~id:ws_parent ~projectID:"proj_ws748"
       ~location:{ Session.directory = root; workspaceID = Some "ws_748" }
       ~subpath:"" ()
   with
   | Ok _ -> ()
   | Error _ -> failwith "seed ws parent");
  let ws_child = "ses_par748wschild0000000001" in
  let r =
    call "/api/session"
      ~body:(Printf.sprintf {|{"id":%S,"parentID":%S}|} ws_child ws_parent)
  in
  let events = drain () in
  check "ws child create 200" (r.status = 200);
  (match created_for events ws_child with
   | Some event ->
       let data = data_of event in
       check
         (Printf.sprintf "ws child created projectID = parent row (%s)"
            (Json.to_string data))
         (str_field "projectID" data = Some "proj_ws748");
       check
         (Printf.sprintf "ws child created location full Ref (%s)"
            (Json.to_string data))
         (match field "location" data with
          | Some loc ->
              keys loc = [ "directory"; "workspaceID" ]
              && str_field "directory" loc = Some root
              && str_field "workspaceID" loc = Some "ws_748"
          | None -> false);
       check
         (Printf.sprintf "ws child envelope location full Ref (%s)"
            (Json.to_string event))
         (match field "location" event with
          | Some loc ->
              keys loc = [ "directory"; "workspaceID" ]
              && str_field "workspaceID" loc = Some "ws_748"
          | None -> false)
   | None -> check "ws child created event present" false);
  (* 4b. Non-git other directory: the resolved row project is
     the global project; the event carries that, not the
     server project. *)
  let plain = mktemp "par748plain" in
  let plain_id = "ses_par748plain000000000001" in
  let r =
    call "/api/session"
      ~body:
        (Printf.sprintf {|{"id":%S,"location":{"directory":%S}}|} plain_id
           plain)
  in
  let events = drain () in
  let row_project = str_field "projectID" (response_data r.body) in
  (match created_for events plain_id with
   | Some event ->
       let data = data_of event in
       check
         (Printf.sprintf "plain-dir created projectID = row (%s vs %s)"
            (Json.to_string data)
            (Option.value row_project ~default:"<none>"))
         (r.status = 200 && str_field "projectID" data = row_project)
   | None -> check "plain-dir created event present" false);
  (* 5. Idempotent re-create of an existing id publishes no
     second created event. *)
  let r =
    call "/api/session" ~body:(Printf.sprintf {|{"id":%S}|} full)
  in
  let events = drain () in
  check
    (Printf.sprintf "idempotent re-create no second created (%d)" r.status)
    (r.status = 200 && created_for events full = None);
  if !failures <> [] then (
    Printf.printf "test_par748: %d/%d failed: %s\n" (List.length !failures)
      !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else Printf.printf "test_par748 ok (%d checks)\n" !total
