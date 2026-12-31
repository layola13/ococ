(* serve experimental.session.import messages excess strip, plus
   the info top-level excess pin. Original (read-only text,
   ~/workspace/opencode, clone 2.5.1 vs aligned 2.6.6):
   protocol/src/groups/session.ts session.import payload is
   { info: PublicSessionTransfer.fields.info, messages:
   ImportedMessages, location? }; ImportedMessages legacy-upgrades
   then decodes to Array(PublicSessionMessage), a union of
   SessionMessage Structs (schema/src/session-message.ts, Base =
   { id, metadata?, time } plus per-type fields). No
   onExcessProperty:"error" is configured for HttpApi payload
   decode, so Effect Schema strips excess keys at the message
   level whatever their type; core/src/session/transfer.ts stores
   encodeMessage(decoded message), so excess never reaches the
   row, session messages, or export. metadata is a Record, so
   arbitrary keys inside it are legal and kept. Info top level is
   the same Struct decode (PublicSessionInfo): excess stripped,
   which ococ already does by typed-picking in
   Session_cmd.import_into -- pinned here, not a gap. The gap is
   message level: Message_json.of_json carries unknown top-level
   fields in base.extra for stored-row/fork preservation, and the
   import path stored that verbatim. Failures are collected so
   the red-probe count shows. *)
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
  let dir = Filename.temp_file "serveq41" "" in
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
  (* The messages array exactly as echoed under data.messages on
     export, or "<none>". *)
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
  let import_body id ?(info_extra = "") messages =
    Printf.sprintf
      {|{"info":{"id":%S,"projectID":"global","cost":0,"tokens":{"input":0,"output":0,"reasoning":0,"cache":{"read":0,"write":0}},"time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":%S}%s},"messages":%s}|}
      id dir info_extra messages
  in
  let expect_export name id expected =
    let e =
      call "GET" ("/api/experimental/session/" ^ id ^ "/export") ()
    in
    check
      (Printf.sprintf "%s (export %d %s)" name e.status e.body)
      (e.status = 200 && exported_messages e.body = expected)
  in
  (* Info top-level excess of every JSON type: stripped, not
     rejected, in the import response and on get/export. This
     already held on the base (typed-picked import); pinned. *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (import_body "ses_q41info000000000000001"
           ~info_extra:
             {|,"bogus":"INFOEXCESS","num":42,"flag":true,"nil":null,"nested":{"a":1},"arr":[1]|}
           {|[]|})
      ()
  in
  check
    (Printf.sprintf "import info excess stripped (got %d %s)" r.status r.body)
    (r.status = 200 && not (contains r.body "INFOEXCESS")
    && not (contains r.body "bogus"));
  let g = call "GET" "/api/session/ses_q41info000000000000001" () in
  check
    (Printf.sprintf "get info excess stripped (got %d %s)" g.status g.body)
    (g.status = 200 && not (contains g.body "bogus"));
  (* User message excess of every JSON type, plus a field known
     only on another variant (agent): stripped on export, legal
     fields and arbitrary metadata Record keys kept. *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (import_body "ses_q41user000000000000001"
           {|[{"id":"msg_q41user0000000000001","type":"user","text":"hi","metadata":{"keep":1,"any":"thing"},"time":{"created":1700000000000},"bogus":"MSGEXCESS","num":42,"flag":true,"nil":null,"nested":{"a":1},"arr":[1],"agent":"build"}]|})
      ()
  in
  check
    (Printf.sprintf "import user excess accepted (got %d %s)" r.status r.body)
    (r.status = 200);
  expect_export "export user excess stripped" "ses_q41user000000000000001"
    {|[{"id":"msg_q41user0000000000001","metadata":{"keep":1,"any":"thing"},"time":{"created":1700000000000},"text":"hi","type":"user"}]|};
  (* The session messages list reads the same stored row. *)
  let m =
    call "GET" "/api/session/ses_q41user000000000000001/message" ()
  in
  check
    (Printf.sprintf "messages list excess stripped (got %d %s)" m.status m.body)
    (m.status = 200 && not (contains m.body "MSGEXCESS")
    && not (contains m.body "bogus"));
  (* Assistant message excess stripped; known finish/cost kept. *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (import_body "ses_q41asst000000000000001"
           {|[{"id":"msg_q41asst0000000000001","type":"assistant","agent":"build","model":{"id":"m1","providerID":"p1"},"content":[{"type":"text","text":"yo"}],"finish":"stop","cost":0.5,"time":{"created":1700000000000,"completed":1700000001000},"bogus":"ASSTEXCESS","text":"not-a-field"}]|})
      ()
  in
  check
    (Printf.sprintf "import assistant excess accepted (got %d %s)" r.status
       r.body)
    (r.status = 200);
  expect_export "export assistant excess stripped" "ses_q41asst000000000000001"
    {|[{"id":"msg_q41asst0000000000001","time":{"created":1700000000000,"completed":1700000001000},"type":"assistant","agent":"build","model":{"id":"m1","providerID":"p1"},"content":[{"type":"text","text":"yo"}],"finish":"stop","cost":0.5}]|};
  (* Agent-switched excess stripped, previous kept. *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (import_body "ses_q41agent00000000000001"
           {|[{"id":"msg_q41agent000000000001","type":"agent-switched","agent":"plan","previous":"build","time":{"created":1700000000000},"bogus":1}]|})
      ()
  in
  check
    (Printf.sprintf "import agent-switched excess accepted (got %d %s)"
       r.status r.body)
    (r.status = 200);
  expect_export "export agent-switched excess stripped"
    "ses_q41agent00000000000001"
    {|[{"id":"msg_q41agent000000000001","time":{"created":1700000000000},"type":"agent-switched","agent":"plan","previous":"build"}]|};
  (* Shared CLI import path (Session_cmd.import_into) strips too. *)
  let store2 = Session_store.create_store () in
  (match
     Session_cmd.import_into store2
       (import_body "ses_q41cli0000000000000001"
          {|[{"id":"msg_q41cli00000000000001","type":"synthetic","text":"note","time":{"created":1700000000000},"bogus":"CLIEXCESS"}]|})
   with
  | Ok (Session_cmd.Imported _) -> (
      match
        Session_cmd.export_by_id store2 ~project_id:"proj_1" ~directory:dir
          "ses_q41cli0000000000000001"
      with
      | Ok exported ->
          check
            (Printf.sprintf "cli import excess stripped (export %s)" exported)
            (not (contains exported "CLIEXCESS"))
      | Error message ->
          check ("cli import export: " ^ message) false)
  | Ok Session_cmd.Already_exists -> check "cli import already exists" false
  | Error message -> check ("cli import: " ^ message) false);
  (* Stored-row unknown-field preservation (fork projection copies
     row.data raw) is not import: Message_json round trip still
     carries base.extra verbatim. *)
  (match
     Message_json.of_json
       (Message.Object
          [
            ("id", Message.String "msg_q41row000000000000001");
            ("type", Message.String "user");
            ("text", Message.String "hi");
            ( "time",
              Message.Object [ ("created", Message.Int 1700000000) ] );
            ("futureField", Message.String "kept");
          ])
   with
  | Ok message ->
      let encoded =
        Session_cmd.json_of_message_json (Message_json.to_json message)
        |> Json.to_string
      in
      check
        (Printf.sprintf "stored row extra preserved (got %s)" encoded)
        (contains encoded "futureField")
  | Error message -> check ("stored row decode: " ^ message) false);
  (* Decode failures still reject, excess present or not, and a
     rejected import leaves no session behind. *)
  let expect_reject name id messages =
    let r =
      call "POST" "/api/experimental/session/import"
        ~body:(import_body id messages) ()
    in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = 400 && contains r.body "Payload")
  in
  expect_reject "import unknown message type rejected"
    "ses_q41badtype000000000001"
    {|[{"id":"msg_q41badtype0000000001","type":"nope","time":{"created":1700000000000},"bogus":1}]|};
  expect_reject "import user missing text rejected"
    "ses_q41notext0000000000001"
    {|[{"id":"msg_q41notext00000000001","type":"user","time":{"created":1700000000000},"bogus":1}]|};
  let g = call "GET" "/api/session/ses_q41badtype000000000001" () in
  check
    (Printf.sprintf "rejected import leaves no session (get %d %s)" g.status
       g.body)
    (g.status = 404);
  if !failures <> [] then (
    Printf.printf
      "test_serve_session_import_messages_excess: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else
    Printf.printf "test_serve_session_import_messages_excess ok (%d checks)\n"
      !total
