(* par757: serve experimental.automation Info response shaping.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): automation list/get/create/update success is
   Automation.Info (schema/src/automation.ts) in schema field
   order id/name/projectID/sessionID?/directory/trigger/tz/
   action/expires?/status/nextDueAt?/runCount/lastRunAt?/
   lastOutcome?/lastOutput?/timeout?/running?/state?/time, with
   trigger/action tagged unions (at/every/cron/event,
   prompt/code/shell, prompt target session|subagent+model?).
   A schema encode drops excess and wrong-typed optionals never
   ride. Adjacent faces inventoried: automation create/update
   payload and nested excess strips landed earlier, list query
   decode landed; session/reference/model Public strips
   par749-par756; project.list is parked and untouched.
   The true gap: automation_info only removed the internal
   schedule fields (retryAt/failures/lastMessageID/
   eventPosition), renamed stored expiresAt in place, dropped
   stored running and appended live running at the end, passing
   every other stored field through verbatim -- so top-level
   excess, wrong-typed optionals, trigger/action/target excess
   and off-schema positions (create builds expires after
   nextDueAt and runCount after state) all reached the wire.
   A row too malformed to shape rides verbatim minus the
   internal fields, same caliber as par753. Schema-derived,
   not a dual-serve capture. Failures are collected so the
   red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par757root" "" in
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
  let contains hay needle =
    let lh = String.length hay and ln = String.length needle in
    let rec go i = i + ln <= lh && (String.sub hay i ln = needle || go (i + 1)) in
    ln = 0 || go 0
  in
  let num n = Json.Number (string_of_int n) in
  (* Full stored row, scrambled, with excess at every level, the
     internal schedule fields, stored expiresAt/running names,
     and a state payload that is Schema.Json (kept verbatim). *)
  let full_row =
    Json.Object
      [
        ("runCount", num 3);
        ("extraTop", Json.String "drop-top");
        ("retryAt", num 111);
        ("state", Json.Object [ ("keep", num 1); ("any", Json.String "state") ]);
        ("time", Json.Object [ ("updated", num 2000); ("created", num 1000); ("extraTime", Json.String "drop-time") ]);
        ("timeout", Json.String "10 minutes");
        ("lastOutput", Json.String "done ok");
        ("lastOutcome", Json.String "fired");
        ("lastRunAt", num 1500);
        ("nextDueAt", num 3000);
        ("status", Json.String "active");
        ("expiresAt", num 9000);
        ("running", Json.Bool true);
        ( "action",
          Json.Object
            [
              ("extraAction", Json.String "drop-action");
              ( "to",
                Json.Object
                  [
                    ("model", Json.String "prov/mod#fast");
                    ("extraTarget", Json.String "drop-target");
                    ("subagent", Json.String "build");
                  ] );
              ("prompt", Json.String "hi there");
              ("type", Json.String "prompt");
            ] );
        ("tz", Json.String "Asia/Shanghai");
        ( "trigger",
          Json.Object
            [
              ("extraTrigger", Json.String "drop-trigger");
              ("tz", Json.String "Asia/Shanghai");
              ("every", Json.String "1 hour");
              ("type", Json.String "every");
            ] );
        ("directory", Json.String root);
        ("sessionID", Json.String "ses_abc");
        ("projectID", Json.String "proj_757");
        ("name", Json.String "nightly");
        ("id", Json.String "aut_full757");
        ("failures", num 2);
        ("lastMessageID", Json.String "msg_secret");
        ("eventPosition", Json.Object [ ("cursor", Json.String "cur_secret") ]);
      ]
  in
  let bare_row =
    Json.Object
      [
        ("id", Json.String "aut_bare757");
        ("name", Json.String "bare");
        ("projectID", Json.String "proj_757");
        ("directory", Json.String root);
        ( "trigger",
          Json.Object
            [
              ("type", Json.String "event");
              ("server", Json.String "srv");
              ("event", Json.String "ping");
              ("args", Json.Object [ ("k", num 1) ]);
            ] );
        ("tz", Json.String "UTC");
        ( "action",
          Json.Object
            [ ("type", Json.String "shell"); ("command", Json.String "echo hi") ] );
        ("status", Json.String "paused");
        ("runCount", num 0);
        ("time", Json.Object [ ("created", num 1000); ("updated", num 1000) ]);
      ]
  in
  (* Wrong-typed optionals drop; well-typed siblings still ride. *)
  let typed_row =
    Json.Object
      [
        ("id", Json.String "aut_typed757");
        ("name", Json.String "typed");
        ("projectID", Json.String "proj_757");
        ("sessionID", num 7);
        ("directory", Json.String root);
        ( "trigger",
          Json.Object
            [
              ("type", Json.String "cron");
              ("cron", Json.String "0 9 * * 1-5");
              ("tz", num 8);
            ] );
        ("tz", Json.String "UTC");
        ( "action",
          Json.Object
            [
              ("type", Json.String "prompt");
              ("prompt", Json.String "yo");
              ( "to",
                Json.Object
                  [ ("subagent", Json.String "build"); ("model", num 9) ] );
            ] );
        ("expires", Json.String "tomorrow");
        ("status", Json.String "done");
        ("nextDueAt", Json.String "soon");
        ("runCount", num 1);
        ("lastRunAt", Json.Bool true);
        ("lastOutcome", Json.String "bogus-outcome");
        ("lastOutput", num 10);
        ("timeout", num 11);
        ("time", Json.Object [ ("created", num 1000); ("updated", num 1000) ]);
      ]
  in
  (* Too malformed to shape (no status/runCount/time): verbatim
     minus internal fields, expiresAt still renamed. *)
  let broken_row =
    Json.Object
      [
        ("id", Json.String "aut_broken757");
        ("name", Json.String "broken");
        ("extraTop", Json.String "keep-broken");
        ("retryAt", num 111);
        ("expiresAt", num 9000);
        ("running", Json.Bool true);
        ("eventPosition", Json.Object [ ("cursor", Json.String "cur_broken") ]);
      ]
  in
  let rows = [ full_row; bare_row; typed_row; broken_row ] in
  Server_gap.seed state "automation" rows;
  let resp = call "GET" "/api/experimental/automation" () in
  let body = parse resp.body in
  let data =
    match field "data" body with
    | Some (Json.Array items) -> items
    | _ -> []
  in
  let nth i = try List.nth data i with _ -> Json.Object [] in
  check "list status and count" (resp.status = 200 && List.length data = 4);
  check "full Info schema order"
    (keys (nth 0)
     = [
         "id"; "name"; "projectID"; "sessionID"; "directory"; "trigger";
         "tz"; "action"; "expires"; "status"; "nextDueAt"; "runCount";
         "lastRunAt"; "lastOutcome"; "lastOutput"; "timeout"; "state";
         "time";
       ]);
  check "full Info values"
    (field "expires" (nth 0) = Some (num 9000)
    && field "runCount" (nth 0) = Some (num 3)
    && field "running" (nth 0) = None
    && field "state" (nth 0)
       = Some (Json.Object [ ("keep", num 1); ("any", Json.String "state") ]));
  check "trigger shaped"
    (match field "trigger" (nth 0) with
     | Some trigger -> keys trigger = [ "type"; "every"; "tz" ]
     | None -> false);
  check "action and target shaped"
    (match field "action" (nth 0) with
     | Some action ->
         keys action = [ "type"; "prompt"; "to" ]
         && (match field "to" action with
             | Some target -> keys target = [ "subagent"; "model" ]
             | None -> false)
     | None -> false);
  check "time shaped"
    (match field "time" (nth 0) with
     | Some time -> keys time = [ "created"; "updated" ]
     | None -> false);
  check "bare Info no invented optionals"
    (keys (nth 1)
     = [
         "id"; "name"; "projectID"; "directory"; "trigger"; "tz"; "action";
         "status"; "runCount"; "time";
       ]);
  check "wrong-typed optionals dropped"
    (keys (nth 2)
     = [
         "id"; "name"; "projectID"; "directory"; "trigger"; "tz"; "action";
         "status"; "runCount"; "time";
       ]
    && (match field "trigger" (nth 2) with
        | Some trigger -> keys trigger = [ "type"; "cron" ]
        | None -> false)
    && (match field "action" (nth 2) with
        | Some action -> (
            match field "to" action with
            | Some target -> keys target = [ "subagent" ]
            | None -> false)
        | None -> false));
  check "malformed verbatim minus internal fields"
    (keys (nth 3) = [ "id"; "name"; "extraTop"; "expires" ]
    && field "extraTop" (nth 3) = Some (Json.String "keep-broken"));
  check "raw body carries no excess or internal fields"
    (not (contains resp.body "drop-")
    && not (contains resp.body "secret")
    && not (contains resp.body "retryAt")
    && not (contains resp.body "eventPosition")
    && contains resp.body "keep-broken");
  let got = call "GET" "/api/experimental/automation/aut_full757" () in
  check "get Info schema order"
    (got.status = 200
    && (match field "data" (parse got.body) with
        | Some item -> keys item = keys (nth 0)
        | None -> false));
  check "seeded rows not mutated"
    (!(Server_gap.collection state "automation") = rows);
  (* Create response rides the same Info shape: expires before
     status, runCount before timeout/state. *)
  let created =
    call "POST" "/api/experimental/automation"
      ~body:
        (Printf.sprintf
           {|{"name":"made","directory":%s,"trigger":{"type":"every","every":"1 hour"},"action":{"type":"shell","command":"echo hi"},"expires":"2027-01-02T00:00:00Z","timeout":"10 minutes","state":{"k":1}}|}
           (Json.to_string (Json.String root)))
      ()
  in
  check "create Info schema order"
    (created.status = 200
    && (match field "data" (parse created.body) with
        | Some item ->
            keys item
            = [
                "id"; "name"; "projectID"; "directory"; "trigger"; "tz";
                "action"; "expires"; "status"; "nextDueAt"; "runCount";
                "timeout"; "state"; "time";
              ]
        | None -> false));
  (* A stored prompt action without a target shapes as stored,
     no invented recipient, rest of Info still schema order. *)
  let promptless =
    call "POST" "/api/experimental/automation"
      ~body:
        (Printf.sprintf
           {|{"name":"promptless","directory":%s,"trigger":{"type":"every","every":"1 hour"},"action":{"type":"prompt","prompt":"hi"}}|}
           (Json.to_string (Json.String root)))
      ()
  in
  check "create prompt without target Info order"
    (promptless.status = 200
    && (match field "data" (parse promptless.body) with
        | Some item ->
            keys item
            = [
                "id"; "name"; "projectID"; "directory"; "trigger"; "tz";
                "action"; "status"; "nextDueAt"; "runCount"; "time";
              ]
            && (match field "action" item with
                | Some action -> keys action = [ "type"; "prompt" ]
                | None -> false)
        | None -> false));
  if !failures <> [] then begin
    Printf.eprintf "par757: %d/%d failed: %s\n" (List.length !failures) !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end;
  Printf.printf "par757: %d checks ok\n" !total
