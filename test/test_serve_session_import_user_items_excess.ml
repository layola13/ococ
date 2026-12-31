(* serve experimental.session.import user files/agents/skills
   item excess strip. Original (read-only text,
   ~/workspace/opencode, clone 2.5.1 vs aligned 2.6.6):
   ImportedMessages decodes to Array(PublicSessionMessage)
   (protocol/src/groups/session.ts, message.ts); the user variant
   is SessionMessage.User (schema/src/session-message.ts) whose
   files/agents/skills are Prompt.fields.* (schema/src/prompt.ts):
   files = Array(FileAttachment) optional, FileAttachment =
   { data, mime, source: FileSource, name?, description?,
   mention? }, FileSource = { type: "inline" } | { type: "uri",
   uri }, PromptMention = { start, end, text }; agents =
   Array(AgentAttachment) optional, { name, mention? }; skills =
   Array(SkillAttachment) optional, { id, name, text?, mention? }.
   No onExcessProperty:"error" is configured for HttpApi payload
   decode, so Effect Schema strips excess keys inside these
   nested Structs whatever their type; core transfer.ts stores
   encodeMessage(decoded message), so excess never reaches the
   row, session messages, or export. No Record field exists
   inside these items, so no arbitrary key is legal there (the
   message-level metadata Record is the separate serveq41 face).
   The gap: Message.User carries files/agents/skills as raw json
   lists (stored-row preservation), and the import path stored
   them verbatim. Failures are collected so the red-probe count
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

let () =
  let dir = Filename.temp_file "serveq42" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.6.6" store
  in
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
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let exported_messages body =
    match Json.parse body with
    | Ok json -> (
        match Json.find "data" json with
        | Some data -> (
            match Json.find "messages" data with
            | Some messages -> Json.to_string messages
            | None -> "<none>")
        | None -> "<none>")
    | Error _ -> "<unparseable>"
  in
  let import_body id messages =
    Printf.sprintf
      {|{"info":{"id":%S,"projectID":"global","cost":0,"tokens":{"input":0,"output":0,"reasoning":0,"cache":{"read":0,"write":0}},"time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":%S}},"messages":%s}|}
      id dir messages
  in
  let expect_export name id expected =
    let e =
      call "GET" ("/api/experimental/session/" ^ id ^ "/export") ()
    in
    check
      (Printf.sprintf "%s (export %d %s)" name e.status e.body)
      (e.status = 200 && exported_messages e.body = expected)
  in
  (* Files/agents/skills item excess of every JSON type, plus
     fields known only on a sibling shape (file uri/bytes are
     MediaFileAttachment-only, agent id is skill-only, skill
     data is file-only), and excess inside source/mention:
     stripped on export, legal fields kept in order. *)
  let user_message =
    {|[{"id":"msg_q42user0000000000001","type":"user","text":"hi @explore","time":{"created":1700000000000},"files":[{"data":"aGVsbG8=","mime":"text/plain","source":{"type":"inline","bogus":"SRCEXCESS","uri":"file:///x"},"name":"a.txt","description":"desc","mention":{"start":3,"end":11,"text":"@explore","bogus":"MENTIONEXCESS"},"bogus":"FILEEXCESS","num":42,"flag":true,"nil":null,"nested":{"a":1},"arr":[1],"uri":"media:abc","bytes":5},{"data":"d29ybGQ=","mime":"image/png","source":{"type":"uri","uri":"https://example.com/i.png","bogus":1}}],"agents":[{"name":"explore","mention":{"start":3,"end":11,"text":"@explore","bogus":1},"bogus":"AGENTEXCESS","id":"skl_1","text":"nope"}],"skills":[{"id":"skl_1","name":"review","text":"skill text","mention":{"start":0,"end":2,"text":"@r","bogus":1},"bogus":"SKILLEXCESS","data":"nope"}]}]|}
  in
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:(import_body "ses_q42user000000000000001" user_message) ()
  in
  check
    (Printf.sprintf "import user items excess accepted (got %d %s)" r.status
       r.body)
    (r.status = 200);
  expect_export "export user items excess stripped"
    "ses_q42user000000000000001"
    {|[{"id":"msg_q42user0000000000001","time":{"created":1700000000000},"text":"hi @explore","files":[{"data":"aGVsbG8=","mime":"text/plain","source":{"type":"inline"},"name":"a.txt","description":"desc","mention":{"start":3,"end":11,"text":"@explore"}},{"data":"d29ybGQ=","mime":"image/png","source":{"type":"uri","uri":"https://example.com/i.png"}}],"agents":[{"name":"explore","mention":{"start":3,"end":11,"text":"@explore"}}],"skills":[{"id":"skl_1","name":"review","text":"skill text","mention":{"start":0,"end":2,"text":"@r"}}],"type":"user"}]|};
  (* The session messages list reads the same stored row. *)
  let m =
    call "GET" "/api/session/ses_q42user000000000000001/message" ()
  in
  check
    (Printf.sprintf "messages list items excess stripped (got %d %s)" m.status
       m.body)
    (m.status = 200 && not (contains m.body "FILEEXCESS")
    && not (contains m.body "AGENTEXCESS")
    && not (contains m.body "SKILLEXCESS")
    && not (contains m.body "SRCEXCESS")
    && not (contains m.body "MENTIONEXCESS")
    && not (contains m.body "bogus"));
  (* Items with only legal fields, and empty arrays, round-trip
     unchanged (already held; pinned against over-stripping). *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (import_body "ses_q42clean00000000000001"
           {|[{"id":"msg_q42clean0000000000001","type":"user","text":"clean","time":{"created":1700000000000},"files":[],"agents":[{"name":"build"}],"skills":[]}]|})
      ()
  in
  check
    (Printf.sprintf "import clean items accepted (got %d %s)" r.status r.body)
    (r.status = 200);
  expect_export "export clean items unchanged" "ses_q42clean00000000000001"
    {|[{"id":"msg_q42clean0000000000001","time":{"created":1700000000000},"text":"clean","files":[],"agents":[{"name":"build"}],"skills":[],"type":"user"}]|};
  (* Shared CLI import path (Session_cmd.import_into) strips too. *)
  let store2 = Session_store.create_store () in
  (match
     Session_cmd.import_into store2
       (import_body "ses_q42cli0000000000000001"
          {|[{"id":"msg_q42cli00000000000001","type":"user","text":"hi","time":{"created":1700000000000},"files":[{"data":"aGk=","mime":"text/plain","source":{"type":"inline"},"bogus":"CLIEXCESS"}],"agents":[{"name":"build","bogus":1}],"skills":[{"id":"skl_1","name":"review","bogus":1}]}]|})
   with
  | Ok (Session_cmd.Imported _) -> (
      match
        Session_cmd.export_by_id store2 ~project_id:"proj_1" ~directory:dir
          "ses_q42cli0000000000000001"
      with
      | Ok exported ->
          check
            (Printf.sprintf "cli import items excess stripped (export %s)"
               exported)
            (not (contains exported "CLIEXCESS")
            && not (contains exported "bogus"))
      | Error message -> check ("cli import export: " ^ message) false)
  | Ok Session_cmd.Already_exists -> check "cli import already exists" false
  | Error message -> check ("cli import: " ^ message) false);
  (* Stored-row raw item preservation (fork projection copies
     row.data raw) is not import: Message_json round trip still
     carries item excess verbatim. *)
  (match
     Message_json.of_json
       (Message.Object
          [
            ("id", Message.String "msg_q42row000000000000001");
            ("type", Message.String "user");
            ("text", Message.String "hi");
            ("time", Message.Object [ ("created", Message.Int 1700000000) ]);
            ( "files",
              Message.Array
                [
                  Message.Object
                    [
                      ("data", Message.String "aGk=");
                      ("mime", Message.String "text/plain");
                      ( "source",
                        Message.Object [ ("type", Message.String "inline") ] );
                      ("futureField", Message.String "kept");
                    ];
                ] );
          ])
   with
  | Ok message ->
      let encoded =
        Session_cmd.json_of_message_json (Message_json.to_json message)
        |> Json.to_string
      in
      check
        (Printf.sprintf "stored row item excess preserved (got %s)" encoded)
        (contains encoded "futureField")
  | Error message -> check ("stored row decode: " ^ message) false);
  (* Decode failures still reject, item excess present or not,
     and a rejected import leaves no session behind. *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (import_body "ses_q42notext0000000000001"
           {|[{"id":"msg_q42notext00000000001","type":"user","time":{"created":1700000000000},"files":[{"data":"aGk=","mime":"text/plain","source":{"type":"inline"},"bogus":1}]}]|})
      ()
  in
  check
    (Printf.sprintf "import user missing text rejected (got %d %s)" r.status
       r.body)
    (r.status = 400 && contains r.body "Payload");
  let g = call "GET" "/api/session/ses_q42notext0000000000001" () in
  check
    (Printf.sprintf "rejected import leaves no session (get %d %s)" g.status
       g.body)
    (g.status = 404);
  if !failures <> [] then (
    Printf.printf
      "test_serve_session_import_user_items_excess: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else
    Printf.printf "test_serve_session_import_user_items_excess ok (%d checks)\n"
      !total
