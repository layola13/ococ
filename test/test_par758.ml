(* par758: serve experimental.automation prompt default target.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): PromptActionInput.to is optional and defaults
   to the creating Session (schema/src/automation.ts), while the
   stored PromptAction.to is required. Core resolveAction runs
   defaultTarget(action.to, owner) on create and update (update's
   owner is the stored creating Session): a missing to becomes
   { session: owner.id }, and with no owner it fails InvalidError
   "A prompt action needs `to` when there is no session", mapped
   to InvalidRequestError on the wire. Adjacent faces inventoried:
   automation payload/nested/update excess strips, list query,
   Info response shaping par757 (which pinned a promptless create
   riding without to); project.list is parked and untouched.
   The true gap: ococ create/update stored a prompt action
   verbatim, so a prompt without to reached the wire missing the
   Info-required to, and a sessionless prompt create succeeded
   instead of failing. A retained stored action on an update that
   supplies no action is not re-resolved (legacy rows ride as
   stored, par757 caliber). Schema-derived, not a dual-serve
   capture. Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par758root" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Unix.putenv "HOME" root;
  let state = Server_gap.make_state ~directory:root () in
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
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let field name json = Json.find name json in
  let keys json =
    match json with Json.Object fields -> List.map fst fields | _ -> []
  in
  let parse body =
    match Json.parse body with Ok json -> json | Error _ -> Json.Object []
  in
  let data resp =
    match field "data" (parse resp.Http_server.body) with
    | Some item -> item
    | None -> Json.Object []
  in
  let contains hay needle =
    let lh = String.length hay and ln = String.length needle in
    let rec go i = i + ln <= lh && (String.sub hay i ln = needle || go (i + 1)) in
    ln = 0 || go 0
  in
  let num n = Json.Number (string_of_int n) in
  let row id action =
    Json.Object
      [
        ("id", Json.String id);
        ("name", Json.String id);
        ("projectID", Json.String "proj_758");
        ("directory", Json.String root);
        ( "trigger",
          Json.Object
            [ ("type", Json.String "every"); ("every", Json.String "1 hour") ] );
        ("tz", Json.String "UTC");
        ("action", action);
        ("status", Json.String "active");
        ("runCount", num 0);
        ("time", Json.Object [ ("created", num 1000); ("updated", num 1000) ]);
      ]
  in
  Server_gap.seed state "automation"
    [
      row "aut_nosess758"
        (Json.Object
           [ ("type", Json.String "shell"); ("command", Json.String "echo hi") ]);
      row "aut_legacy758"
        (Json.Object
           [ ("type", Json.String "prompt"); ("prompt", Json.String "old") ]);
    ];
  let create body = call "POST" "/api/experimental/automation" ~body () in
  let every = {|"trigger":{"type":"every","every":"1 hour"}|} in
  (* Create with a creating Session: missing to fills from it. *)
  let owned =
    create
      (Printf.sprintf
         {|{"name":"owned","sessionID":"ses_owner758","directory":%s,%s,"action":{"type":"prompt","prompt":"hi","bogusAct":1}}|}
         (Json.to_string (Json.String root)) every)
  in
  let owned_item = data owned in
  let owned_id =
    match field "id" owned_item with Some (Json.String id) -> id | _ -> "aut_none"
  in
  check "create prompt no to fills creating session"
    (owned.status = 200
    && (match field "action" owned_item with
        | Some action ->
            keys action = [ "type"; "prompt"; "to" ]
            && field "to" action
               = Some (Json.Object [ ("session", Json.String "ses_owner758") ])
        | None -> false)
    && not (contains owned.body "bogusAct"));
  check "stored row carries filled target"
    (match
       List.find_opt
         (fun item -> field "id" item = Some (Json.String owned_id))
         !(Server_gap.collection state "automation")
     with
     | Some item -> (
         match field "action" item with
         | Some action ->
             field "to" action
             = Some (Json.Object [ ("session", Json.String "ses_owner758") ])
         | None -> false)
     | None -> false);
  let got = call "GET" ("/api/experimental/automation/" ^ owned_id) () in
  check "get carries filled target"
    (got.status = 200 && contains got.body {|"to":{"session":"ses_owner758"}|});
  (* Create with no Session and no to: InvalidError, not stored. *)
  let before = List.length !(Server_gap.collection state "automation") in
  let orphan =
    create
      (Printf.sprintf
         {|{"name":"orphan758","directory":%s,%s,"action":{"type":"prompt","prompt":"hi"}}|}
         (Json.to_string (Json.String root)) every)
  in
  check "create prompt no to no session fails"
    (orphan.status = 400
    && contains orphan.body "A prompt action needs `to` when there is no session"
    && contains orphan.body {|"kind":"automation"|}
    && List.length !(Server_gap.collection state "automation") = before
    && not (contains (call "GET" "/api/experimental/automation" ()).body "orphan758"));
  (* Explicit targets are never overwritten by the default. *)
  let explicit =
    create
      (Printf.sprintf
         {|{"name":"explicit","sessionID":"ses_owner758","directory":%s,%s,"action":{"type":"prompt","prompt":"hi","to":{"session":"ses_other758"}}}|}
         (Json.to_string (Json.String root)) every)
  in
  check "create explicit session target kept"
    (explicit.status = 200
    && contains explicit.body {|"to":{"session":"ses_other758"}|});
  let subagent =
    create
      (Printf.sprintf
         {|{"name":"subagent","sessionID":"ses_owner758","directory":%s,%s,"action":{"type":"prompt","prompt":"hi","to":{"subagent":"build","model":"prov/mod"}}}|}
         (Json.to_string (Json.String root)) every)
  in
  check "create explicit subagent target kept"
    (subagent.status = 200
    && contains subagent.body {|"to":{"subagent":"build","model":"prov/mod"}|});
  (* Shell actions need a creating Session (par765 resolveAction). *)
  let shell =
    create
      (Printf.sprintf
         {|{"name":"shell","directory":%s,%s,"action":{"type":"shell","command":"echo hi"}}|}
         (Json.to_string (Json.String root)) every)
  in
  check "create shell no session fails"
    (shell.status = 400
    && contains shell.body "A shell action needs a session");
  (* Update supplying a prompt without to fills from the stored
     creating Session. *)
  let updated =
    call "PATCH" ("/api/experimental/automation/" ^ owned_id)
      ~body:{|{"action":{"type":"prompt","prompt":"again"}}|} ()
  in
  check "update prompt no to fills stored session"
    (updated.status = 200
    && contains updated.body {|"prompt":"again","to":{"session":"ses_owner758"}|});
  (* Update on a sessionless row supplying a prompt without to
     fails and leaves the stored action unchanged. *)
  let bad_update =
    call "PATCH" "/api/experimental/automation/aut_nosess758"
      ~body:{|{"action":{"type":"prompt","prompt":"nope"}}|} ()
  in
  check "update prompt no to no session fails unchanged"
    (bad_update.status = 400
    && contains bad_update.body
         "A prompt action needs `to` when there is no session"
    && (match
          List.find_opt
            (fun item -> field "id" item = Some (Json.String "aut_nosess758"))
            !(Server_gap.collection state "automation")
        with
        | Some item -> (
            match field "action" item with
            | Some action -> field "type" action = Some (Json.String "shell")
            | None -> false)
        | None -> false));
  (* An update supplying no action does not re-resolve a retained
     legacy promptless row. *)
  let renamed =
    call "PATCH" "/api/experimental/automation/aut_legacy758"
      ~body:{|{"name":"legacy renamed"}|} ()
  in
  check "update without action keeps legacy row"
    (renamed.status = 200
    && (match field "action" (data renamed) with
        | Some action -> keys action = [ "type"; "prompt" ]
        | None -> false));
  (* Update with an explicit target keeps it. *)
  let retargeted =
    call "PATCH" ("/api/experimental/automation/" ^ owned_id)
      ~body:{|{"action":{"type":"prompt","prompt":"go","to":{"subagent":"build"}}}|}
      ()
  in
  check "update explicit target kept"
    (retargeted.status = 200
    && contains retargeted.body {|"to":{"subagent":"build"}|});
  if !failures <> [] then begin
    Printf.eprintf "par758: %d/%d failed: %s\n" (List.length !failures) !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end;
  Printf.printf "par758: %d checks ok\n" !total
