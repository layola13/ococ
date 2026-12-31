(* par747: serve session.create remaining fields (title/agent/
   model/metadata/permissions) echo, inheritance and the
   session.created event payload.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): protocol/src/groups/session.ts session.create
   payload is {id?, parentID?, title?, agent?, model?,
   location?, metadata?, permissions?}; the handler passes
   title/agent/model/metadata/permissions through
   (server/src/handlers/session.ts) and core create publishes
   SessionEvent.Created with title/agent/model as given and
   metadata/permissions resolved as input ?? parent's
   (core/src/session.ts, schema/src/session-event.ts Created:
   metadata "resolved at creation, including any inherited from
   a parent"). Title/agent/model are not inherited. Model.Ref
   is {id, providerID, variant?} (schema/src/model.ts), so
   excess model keys strip at decode. Schema-derived, not a
   dual-serve capture. Failures are collected so the red count
   shows. *)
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

let squash body =
  String.concat "" (String.split_on_char ' ' body)
  |> String.split_on_char '\n' |> String.concat ""
  |> String.split_on_char '\t' |> String.concat ""

let () =
  let root = Filename.temp_file "par747" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Unix.putenv "HOME" root;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_747"
      ~version:"2.6.6" store
  in
  let bus = Server_sse.create_bus () in
  let producer = Server_events.of_context ctx bus in
  let sub = Server_sse.subscribe bus () in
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
  let created_events () =
    let rec drain acc =
      match Server_sse.poll sub with
      | Some (Ok frame) -> drain (frame :: acc)
      | _ -> List.rev acc
    in
    drain []
    |> List.filter_map (fun frame ->
           let text = String.trim frame in
           if String.length text <= 5 then None
           else
             match Json.parse (String.sub text 5 (String.length text - 5)) with
             | Ok event -> (
                 match (Json.find "type" event, Json.find "data" event) with
                 | Some (Json.String "session.created"), Some data -> (
                     match Json.find "sessionID" data with
                     | Some (Json.String id) -> Some (id, data)
                     | _ -> None)
                 | _ -> None)
             | Error _ -> None)
  in
  let parent = "ses_par747parent00000000001" in
  let metadata_json = {|{"k":1,"nested":{"a":[true,null]}}|} in
  let permissions_json =
    {|[{"action":"edit","resource":"/tmp/x","effect":"ask"}]|}
  in
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":%S,"title":"parent title","agent":"plan","model":{"id":"m1","providerID":"p1","variant":"high","bogus":1},"metadata":%s,"permissions":%s}|}
           parent metadata_json permissions_json)
      ()
  in
  check
    (Printf.sprintf "parent echo title/agent/model/metadata/permissions (%d %s)"
       r.status r.body)
    (r.status = 200
    && contains (squash r.body) {|"title":"parenttitle"|}
    && contains (squash r.body) {|"agent":"plan"|}
    && contains (squash r.body)
         {|"model":{"id":"m1","providerID":"p1","variant":"high"}|}
    && contains (squash r.body) ("\"metadata\":" ^ metadata_json)
    && contains (squash r.body) ("\"permissions\":" ^ permissions_json)
    && not (contains r.body "bogus"));
  (* Child with no fields of its own: metadata/permissions
     inherit, title/agent/model do not. *)
  let child = "ses_par747child000000000001" in
  let r =
    call "POST" "/api/session"
      ~body:(Printf.sprintf {|{"id":%S,"parentID":%S}|} child parent)
      ()
  in
  check
    (Printf.sprintf "child echo inherits metadata/permissions only (%d %s)"
       r.status r.body)
    (r.status = 200
    && contains (squash r.body) ("\"metadata\":" ^ metadata_json)
    && contains (squash r.body) ("\"permissions\":" ^ permissions_json)
    && not (contains r.body "\"title\"")
    && not (contains r.body "\"agent\"")
    && not (contains r.body "\"model\""));
  (* Child with its own empty metadata/permissions: own wins. *)
  let child_empty = "ses_par747child000000000002" in
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":%S,"parentID":%S,"metadata":{},"permissions":[]}|}
           child_empty parent)
      ()
  in
  check
    (Printf.sprintf "child own empty metadata/permissions echo (%d %s)"
       r.status r.body)
    (r.status = 200
    && contains (squash r.body) {|"metadata":{}|}
    && contains (squash r.body) {|"permissions":[]|});
  (* Root with empty-string title/agent/model and no
     metadata/permissions. *)
  let bare = "ses_par747bare0000000000001" in
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":%S,"title":"","agent":"","model":{"id":"","providerID":""}}|}
           bare)
      ()
  in
  check
    (Printf.sprintf "bare echo empty title/agent/model, no metadata (%d %s)"
       r.status r.body)
    (r.status = 200
    && contains (squash r.body) {|"title":""|}
    && contains (squash r.body) {|"agent":""|}
    && contains (squash r.body)
         {|"model":{"id":"","providerID":"","variant":"default"}|}
    && not (contains r.body "\"metadata\"")
    && not (contains r.body "\"permissions\""));
  (* Created events carry the resolved fields. *)
  let events = created_events () in
  let event_data id = List.assoc_opt id events in
  let field_json name data =
    match Json.find name data with
    | Some value -> squash (Json.to_string value)
    | None -> "<absent>"
  in
  (match event_data parent with
   | Some data ->
       check
         (Printf.sprintf "parent created event fields (%s)"
            (Json.to_string data))
         (field_json "title" data = {|"parenttitle"|}
         && field_json "agent" data = {|"plan"|}
         && field_json "model" data
            = {|{"id":"m1","providerID":"p1","variant":"high"}|}
         && field_json "metadata" data = metadata_json
         && field_json "permissions" data = permissions_json)
   | None -> check "parent created event present" false);
  (match event_data child with
   | Some data ->
       check
         (Printf.sprintf "child created event inherits metadata/permissions (%s)"
            (Json.to_string data))
         (field_json "metadata" data = metadata_json
         && field_json "permissions" data = permissions_json
         && Json.find "title" data = None
         && Json.find "agent" data = None
         && Json.find "model" data = None)
   | None -> check "child created event present" false);
  (match event_data child_empty with
   | Some data ->
       check
         (Printf.sprintf "child own empty created event (%s)"
            (Json.to_string data))
         (field_json "metadata" data = "{}"
         && field_json "permissions" data = "[]")
   | None -> check "child_empty created event present" false);
  (match event_data bare with
   | Some data ->
       check
         (Printf.sprintf "bare created event omits metadata/permissions (%s)"
            (Json.to_string data))
         (field_json "title" data = {|""|}
         && field_json "agent" data = {|""|}
         && Json.find "metadata" data = None
         && Json.find "permissions" data = None)
   | None -> check "bare created event present" false);
  (* Decode shapes for the remaining fields (pins). *)
  let bad_cases =
    [
      ("title number", {|"title":42|}, "string | null");
      ("agent number", {|"agent":42|}, "Agent.ID | null");
      ( "model variant number",
        {|"model":{"id":"m","providerID":"p","variant":42}|},
        "string" );
      ("model missing providerID", {|"model":{"id":"m"}|}, "Missing key");
      ("metadata array", {|"metadata":[]|}, "Session.Metadata | null");
      ("permissions object", {|"permissions":{}|}, "Permission.Ruleset");
    ]
  in
  List.iteri
    (fun i (name, field, expected) ->
      let id = Printf.sprintf "ses_par747bad%015d" (i + 1) in
      let r =
        call "POST" "/api/session"
          ~body:(Printf.sprintf {|{"id":%S,%s}|} id field)
          ()
      in
      let g = call "GET" ("/api/session/" ^ id) () in
      check
        (Printf.sprintf "%s decode 400 (%d %s; get %d)" name r.status r.body
           g.status)
        (r.status = 400 && contains r.body expected && g.status = 404))
    bad_cases;
  if !failures <> [] then (
    Printf.printf "test_par747: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else Printf.printf "test_par747 ok (%d checks)\n" !total
