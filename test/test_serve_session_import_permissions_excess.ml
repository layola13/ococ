(* serve experimental.session.import info.permissions excess
   strip. Original (read-only text, ~/workspace/opencode, clone
   2.5.1 vs aligned 2.6.6): protocol/src/groups/session.ts
   session.import payload is { info: PublicSessionTransfer
   .fields.info, messages, location? } where PublicSessionInfo
   is Session.Info with location swapped to Location.PublicRef;
   schema/src/session.ts Info.permissions is
   Permission.Ruleset.pipe(optional) and schema/src/permission
   .ts Rule is Schema.Struct({ action: String, resource:
   String, effect: Effect }), Ruleset = Array(Rule). No
   onExcessProperty:"error" is configured for HttpApi payload
   decode, so Effect Schema strips excess keys inside each rule
   whatever their type and yields rule fields in schema order;
   core/src/session/transfer.ts stores the decoded
   input.data.info.permissions into the session row, echoed in
   Session.Info (import response, session.get, export).
   Failures are collected so the red-probe count shows. *)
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
  let dir = Filename.temp_file "serveq40" "" in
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
  (* The permissions array exactly as echoed under data (or
     data.info for export), or "<none>". *)
  let echoed ?(info = false) body =
    match Json.parse body with
    | Ok json -> (
        match Json.find "data" json with
        | Some data -> (
            let holder =
              if info then
                match Json.find "info" data with
                | Some info -> info
                | None -> data
              else data
            in
            match Json.find "permissions" holder with
            | Some permissions -> Json.to_string permissions
            | None -> "<none>")
        | None -> "<none>")
    | Error _ -> "<unparseable>"
  in
  let import_body id permissions =
    Printf.sprintf
      {|{"info":{"id":%S,"projectID":"global","cost":0,"tokens":{"input":0,"output":0,"reasoning":0,"cache":{"read":0,"write":0}},"time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":%S}%s},"messages":[]}|}
      id dir
      (match permissions with
       | Some permissions -> Printf.sprintf {|,"permissions":%s|} permissions
       | None -> "")
  in
  let expect_import name id permissions expected =
    let r =
      call "POST" "/api/experimental/session/import"
        ~body:(import_body id permissions) ()
    in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = 200 && echoed r.body = expected)
  in
  let expect_get name id expected =
    let g = call "GET" ("/api/session/" ^ id) () in
    check
      (Printf.sprintf "%s (get %d %s)" name g.status g.body)
      (g.status = 200 && echoed g.body = expected)
  in
  (* Legal rules, wire order scrambled: kept, schema order out,
     in the import response and on the stored row. *)
  expect_import "import legal schema order" "ses_q40legal00000000000001"
    (Some
       {|[{"effect":"allow","resource":"*","action":"read"},{"resource":"src/**","effect":"ask","action":"edit"}]|})
    {|[{"action":"read","resource":"*","effect":"allow"},{"action":"edit","resource":"src/**","effect":"ask"}]|};
  expect_get "get legal schema order" "ses_q40legal00000000000001"
    {|[{"action":"read","resource":"*","effect":"allow"},{"action":"edit","resource":"src/**","effect":"ask"}]|};
  (* Excess of every JSON type inside a rule is stripped, not
     rejected and not stored/echoed; legacy pattern/permission
     keys go too. *)
  expect_import "import excess stripped" "ses_q40excess0000000000001"
    (Some
       {|[{"action":"bash","resource":"git *","effect":"deny","bogus":"EXCESS","num":42,"flag":true,"nil":null,"nested":{"a":1},"arr":[1],"pattern":"legacy","permission":"legacy"}]|})
    {|[{"action":"bash","resource":"git *","effect":"deny"}]|};
  expect_get "get excess stripped" "ses_q40excess0000000000001"
    {|[{"action":"bash","resource":"git *","effect":"deny"}]|};
  (* Export reads the same stored row: no excess there either. *)
  let e =
    call "GET" "/api/experimental/session/ses_q40excess0000000000001/export"
      ()
  in
  check
    (Printf.sprintf "export excess stripped (got %d %s)" e.status e.body)
    (e.status = 200
    && echoed ~info:true e.body
       = {|[{"action":"bash","resource":"git *","effect":"deny"}]|});
  (* Empty ruleset stays empty; absent permissions stays absent. *)
  expect_import "import empty ruleset" "ses_q40empty00000000000001"
    (Some {|[]|}) {|[]|};
  expect_import "import absent permissions" "ses_q40absent0000000000001" None
    "<none>";
  (* Decode failures still reject, excess present or not, and a
     rejected import leaves no session behind. *)
  let expect_reject name id permissions =
    let r =
      call "POST" "/api/experimental/session/import"
        ~body:(import_body id (Some permissions)) ()
    in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = 400 && contains r.body "Payload")
  in
  expect_reject "import bad effect rejected" "ses_q40badeffect0000000001"
    {|[{"action":"read","resource":"*","effect":"maybe","bogus":1}]|};
  expect_reject "import missing resource rejected"
    "ses_q40missing000000000001" {|[{"action":"read","effect":"allow"}]|};
  expect_reject "import non-string action rejected"
    "ses_q40numaction0000000001"
    {|[{"action":42,"resource":"*","effect":"allow"}]|};
  expect_reject "import rule not object rejected" "ses_q40strrule000000000001"
    {|["read"]|};
  expect_reject "import null permissions rejected" "ses_q40null00000000000001"
    {|null|};
  expect_reject "import non-array permissions rejected"
    "ses_q40obj000000000000001" {|{"action":"read"}|};
  let g = call "GET" "/api/session/ses_q40badeffect0000000001" () in
  check
    (Printf.sprintf "rejected import leaves no session (get %d %s)" g.status
       g.body)
    (g.status = 404);
  if !failures <> [] then (
    Printf.printf
      "test_serve_session_import_permissions_excess: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else
    Printf.printf "test_serve_session_import_permissions_excess ok (%d checks)\n"
      !total
