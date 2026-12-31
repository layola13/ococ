(* serve session.create/session.update permissions excess strip.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): protocol/src/groups/session.ts session.create
   and session.update payloads both carry
   permissions: Permission.Ruleset; schema/src/permission.ts
   Rule is Schema.Struct({ action: String, resource: String,
   effect: Effect }) and Ruleset is Array(Rule). No
   onExcessProperty:"error" is configured for HttpApi payload
   decode, so Effect Schema strips excess keys inside each rule
   whatever their type and yields rule fields in schema order;
   server/handlers/session.ts only ever sees the decoded
   ruleset (create passes ctx.payload.permissions, update calls
   setPermissions with it, which also publishes
   session.permissions). The stored ruleset is echoed in
   Session.Info (create response, session.get).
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
  let dir = Filename.temp_file "serveq39" "" in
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
  (* The permissions array exactly as echoed in a response body,
     or "<none>". *)
  let echoed body =
    match Json.parse body with
    | Ok json -> (
        match Json.find "data" json with
        | Some data -> (
            match Json.find "permissions" data with
            | Some permissions -> Json.to_string permissions
            | None -> "<none>")
        | None -> "<none>")
    | Error _ -> "<unparseable>"
  in
  let expect_create name id body expected =
    let r = call "POST" "/api/session" ~body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status < 300 && echoed r.body = expected);
    ignore id
  in
  (* Legal rules, wire order scrambled: kept, schema order out. *)
  expect_create "create legal schema order" "ses_q39a"
    {|{"id":"ses_q39a","permissions":[{"effect":"allow","resource":"*","action":"read"},{"resource":"src/**","effect":"ask","action":"edit"}]}|}
    {|[{"action":"read","resource":"*","effect":"allow"},{"action":"edit","resource":"src/**","effect":"ask"}]|};
  (* Excess of every JSON type inside a rule is stripped, not
     rejected and not stored/echoed. *)
  expect_create "create excess stripped" "ses_q39b"
    {|{"id":"ses_q39b","permissions":[{"action":"bash","resource":"git *","effect":"deny","bogus":"EXCESS","num":42,"flag":true,"nil":null,"nested":{"a":1},"arr":[1],"pattern":"legacy","permission":"legacy"}]}|}
    {|[{"action":"bash","resource":"git *","effect":"deny"}]|};
  (* Empty ruleset stays empty; payload-level excess beside
     permissions does not leak into the ruleset. *)
  expect_create "create empty ruleset" "ses_q39c"
    {|{"id":"ses_q39c","bogusTop":1,"permissions":[]}|} {|[]|};
  (* Update replaces the ruleset with the decoded one: excess
     stripped, schema order, visible on the next session.get. *)
  let r =
    call "PATCH" "/api/session/ses_q39a"
      ~body:
        {|{"permissions":[{"effect":"deny","bogus":"EXCESS","resource":"/etc/**","action":"edit","extra":[true]}]}|}
      ()
  in
  let g = call "GET" "/api/session/ses_q39a" () in
  check
    (Printf.sprintf "update excess stripped (patch %d, get %d %s)" r.status
       g.status g.body)
    (r.status = 204 && g.status = 200
    && echoed g.body
       = {|[{"action":"edit","resource":"/etc/**","effect":"deny"}]|});
  (* Legal update round-trips unchanged. *)
  let r =
    call "PATCH" "/api/session/ses_q39a"
      ~body:
        {|{"permissions":[{"action":"read","resource":"*","effect":"allow"}]}|}
      ()
  in
  let g = call "GET" "/api/session/ses_q39a" () in
  check
    (Printf.sprintf "update legal kept (patch %d, get %d %s)" r.status
       g.status g.body)
    (r.status = 204 && g.status = 200
    && echoed g.body
       = {|[{"action":"read","resource":"*","effect":"allow"}]|});
  (* Decode failures still reject, excess present or not, and a
     rejected update leaves the stored ruleset untouched. *)
  let expect_reject name method_ path body =
    let r = call method_ path ~body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = 400 && contains r.body "Payload")
  in
  expect_reject "create bad effect rejected" "POST" "/api/session"
    {|{"id":"ses_q39d","permissions":[{"action":"read","resource":"*","effect":"maybe","bogus":1}]}|};
  expect_reject "create missing resource rejected" "POST" "/api/session"
    {|{"id":"ses_q39e","permissions":[{"action":"read","effect":"allow"}]}|};
  expect_reject "create non-string action rejected" "POST" "/api/session"
    {|{"id":"ses_q39f","permissions":[{"action":42,"resource":"*","effect":"allow"}]}|};
  expect_reject "create rule not object rejected" "POST" "/api/session"
    {|{"id":"ses_q39g","permissions":["read"]}|};
  expect_reject "update bad effect rejected" "PATCH" "/api/session/ses_q39a"
    {|{"permissions":[{"action":"read","resource":"*","effect":"sometimes"}]}|};
  let g = call "GET" "/api/session/ses_q39a" () in
  check
    (Printf.sprintf "rejected update keeps ruleset (get %d %s)" g.status
       g.body)
    (g.status = 200
    && echoed g.body
       = {|[{"action":"read","resource":"*","effect":"allow"}]|});
  if !failures <> [] then (
    Printf.printf "test_serve_session_permissions_excess: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else
    Printf.printf "test_serve_session_permissions_excess ok (%d checks)\n"
      !total
