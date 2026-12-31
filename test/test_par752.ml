(* par752: serve session.inbox.list non-move payload excess strip.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): PublicInboxInfo (protocol/src/groups/session.ts)
   is SessionInbox.User | Synthetic | Compaction | PublicMove
   (schema/src/session-inbox.ts). Only move has a Public variant
   (par751), but the other payloads are still closed Structs, so a
   schema encode drops excess a foreign writer stored:
   UserPayload = Prompt.fields { text, files?, agents?, skills? }
   (schema/src/prompt.ts: FileAttachment { data, mime, source,
   name?, description?, mention? }, FileSource inline|uri,
   AgentAttachment { name, mention? }, SkillAttachment { id, name,
   text?, mention? }, PromptMention { start, end, text }) plus
   metadata? (Record String Unknown, opaque, kept verbatim);
   SyntheticPayload { text, description?, metadata? };
   CompactionPayload {} (any stored excess encodes to {}).
   attach_db loads payloads verbatim, so before this fix the list
   response echoed that excess through public_inbox_item_json,
   which only shaped move. The session.inbox.enqueued event item
   is SessionInbox.Item by design (schema/src/session-event.ts),
   so the event/persistence encoding and the stored payload keep
   everything; only the HTTP list response shapes. A payload too
   malformed to shape (user/synthetic without string text) rides
   verbatim rather than failing the list, same caliber as par751.
   Schema-derived, not a dual-serve capture. Failures are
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
  let root = mktemp "par752root" in
  Unix.mkdir (Filename.concat root ".git") 0o755;
  Unix.putenv "HOME" root;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_752"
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
  let session_id = "ses_par752ws000000000000001" in
  (match
     Session_store.create store ~id:session_id ~projectID:"proj_752"
       ~location:{ Session.directory = root; workspaceID = Some "ws_752" }
       ~subpath:"" ()
   with
   | Ok _ -> ()
   | Error _ -> failwith "seed session");
  let deep = ctx.Server_handlers.deep in
  let mention =
    Json.Object
      [
        ("start", Json.Number "0");
        ("end", Json.Number "4");
        ("text", Json.String "@img");
        ("extraMention", Json.String "drop");
      ]
  in
  (* Foreign-writer user row: full Prompt shape plus excess at
     every level a schema encode would drop. *)
  let user_id = "msg_par752user0000000000001" in
  ignore
    (Session_deep.admit deep ~session_id ~id:user_id ~kind:"user"
       ~payload:
         (Json.Object
            [
              ("text", Json.String "hi @img");
              ( "files",
                Json.Array
                  [
                    Json.Object
                      [
                        ("data", Json.String "aGk=");
                        ("mime", Json.String "image/png");
                        ( "source",
                          Json.Object
                            [
                              ("type", Json.String "uri");
                              ("uri", Json.String "file:///tmp/x.png");
                              ("extraSource", Json.String "drop");
                            ] );
                        ("name", Json.String "x.png");
                        ("mention", mention);
                        ("extraFile", Json.String "drop");
                      ];
                  ] );
              ( "agents",
                Json.Array
                  [
                    Json.Object
                      [
                        ("name", Json.String "explore");
                        ("mention", mention);
                        ("extraAgent", Json.String "drop");
                      ];
                  ] );
              ( "skills",
                Json.Array
                  [
                    Json.Object
                      [
                        ("id", Json.String "skl_752");
                        ("name", Json.String "demo");
                        ("text", Json.String "skill body");
                        ("mention", mention);
                        ("extraSkill", Json.String "drop");
                      ];
                  ] );
              ( "metadata",
                Json.Object [ ("workspaceID", Json.String "ws_meta752") ] );
              ("workspaceID", Json.String "ws_752");
              ("extraPayload", Json.String "drop");
            ])
       ~delivery:"steer" ~admitted_after:0);
  let synthetic_id = "msg_par752synt0000000000001" in
  ignore
    (Session_deep.admit deep ~session_id ~id:synthetic_id ~kind:"synthetic"
       ~payload:
         (Json.Object
            [
              ("text", Json.String "notice");
              ("description", Json.String "bg done");
              ( "metadata",
                Json.Object [ ("keep", Json.String "yes") ] );
              ("workspaceID", Json.String "ws_752");
              ("extraPayload", Json.String "drop");
            ])
       ~delivery:"queue" ~admitted_after:0);
  let synthetic2_id = "msg_par752synt0000000000002" in
  ignore
    (Session_deep.admit deep ~session_id ~id:synthetic2_id ~kind:"synthetic"
       ~payload:
         (Json.Object
            [
              ("text", Json.String "bare");
              ("extraPayload", Json.String "drop");
            ])
       ~delivery:"steer" ~admitted_after:0);
  let compaction_id = "msg_par752comp0000000000001" in
  ignore
    (Session_deep.admit deep ~session_id ~id:compaction_id ~kind:"compaction"
       ~payload:
         (Json.Object
            [
              ("workspaceID", Json.String "ws_752");
              ("extraPayload", Json.String "drop");
            ])
       ~delivery:"queue" ~admitted_after:0);
  (* Malformed user row (no text): rides verbatim, list must not
     fail or invent a shape. *)
  let malformed_id = "msg_par752malf0000000000001" in
  ignore
    (Session_deep.admit deep ~session_id ~id:malformed_id ~kind:"user"
       ~payload:(Json.Object [ ("extraOnly", Json.String "keep") ])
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
  let payload_of items id =
    match find_item items id with
    | Some item -> field "payload" item
    | None -> None
  in
  let mention_ok json =
    match json with
    | Some m -> keys m = [ "start"; "end"; "text" ]
    | None -> false
  in
  let r, items = list_items () in
  (* 1. User payload shaped to UserPayload, nested excess gone,
     opaque metadata kept. *)
  check
    (Printf.sprintf "inbox user payload shaped (%d %s)" r.status r.body)
    (r.status = 200
    &&
    match payload_of items user_id with
    | Some payload ->
        keys payload = [ "text"; "files"; "agents"; "skills"; "metadata" ]
        && str_field "text" payload = Some "hi @img"
        && (match field "metadata" payload with
            | Some metadata ->
                str_field "workspaceID" metadata = Some "ws_meta752"
            | None -> false)
        && (match field "files" payload with
            | Some (Json.Array [ file ]) ->
                keys file = [ "data"; "mime"; "source"; "name"; "mention" ]
                && str_field "data" file = Some "aGk="
                && (match field "source" file with
                    | Some source ->
                        keys source = [ "type"; "uri" ]
                        && str_field "uri" source
                           = Some "file:///tmp/x.png"
                    | None -> false)
                && mention_ok (field "mention" file)
            | _ -> false)
        && (match field "agents" payload with
            | Some (Json.Array [ agent ]) ->
                keys agent = [ "name"; "mention" ]
                && mention_ok (field "mention" agent)
            | _ -> false)
        && (match field "skills" payload with
            | Some (Json.Array [ skill ]) ->
                keys skill = [ "id"; "name"; "text"; "mention" ]
                && mention_ok (field "mention" skill)
            | _ -> false)
    | None -> false);
  (* 2. Synthetic payload shaped, metadata kept. *)
  check "inbox synthetic payload shaped"
    (match payload_of items synthetic_id with
     | Some payload ->
         keys payload = [ "text"; "description"; "metadata" ]
         && str_field "text" payload = Some "notice"
         && (match field "metadata" payload with
             | Some metadata -> str_field "keep" metadata = Some "yes"
             | None -> false)
     | None -> false);
  (* 3. Bare synthetic: text only. *)
  check "inbox bare synthetic payload shaped"
    (match payload_of items synthetic2_id with
     | Some payload ->
         keys payload = [ "text" ] && str_field "text" payload = Some "bare"
     | None -> false);
  (* 4. Compaction payload encodes to {} whatever was stored. *)
  check "inbox compaction payload empty"
    (match payload_of items compaction_id with
     | Some payload -> keys payload = []
     | None -> false);
  (* 5. No dropped excess anywhere in the raw body; the only
     workspaceID survivor is inside user metadata. *)
  check "inbox list body excess gone"
    (let contains needle =
       let n = String.length needle and b = String.length r.body in
       let rec go i =
         i + n <= b && (String.sub r.body i n = needle || go (i + 1))
       in
       go 0
     in
     (not (contains "extraPayload"))
     && (not (contains "extraFile"))
     && (not (contains "extraMention"))
     && contains "ws_meta752"
     && not (contains "\"ws_752\""));
  (* 6. Malformed user row rides verbatim. *)
  check "inbox malformed user verbatim"
    (match payload_of items malformed_id with
     | Some payload -> str_field "extraOnly" payload = Some "keep"
     | None -> false);
  (* 7. Shaping is response-only: stored payloads and the
     full event/persistence encoding keep the excess. *)
  check "stored payloads keep excess"
    (let stored id name =
       match Session_deep.find_inbox deep id with
       | Some item ->
           str_field name item.Session_deep.payload = Some "drop"
           && (match field "payload" (Session_deep.inbox_item_json item) with
               | Some payload -> str_field name payload = Some "drop"
               | None -> false)
       | None -> false
     in
     stored user_id "extraPayload" && stored synthetic_id "extraPayload"
     && stored compaction_id "extraPayload");
  (* 8. Unknown session still 404s. *)
  let r = call "GET" "/api/session/ses_par752unknown00000001/inbox" () in
  check
    (Printf.sprintf "inbox unknown session 404 (%d %s)" r.status r.body)
    (r.status = 404);
  if !failures <> [] then (
    Printf.printf "test_par752: %d/%d failed: %s\n" (List.length !failures)
      !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else Printf.printf "test_par752 ok (%d checks)\n" !total
