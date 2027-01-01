(* par90d (security review 2026-12-19, item 4): credential SQLite
   failures must not be swallowed. A failed save/delete/read is an
   explicit error, never a fake success or an empty credential
   list. Original semantics: core/src/credential.ts and
   env-secret.ts orDie on every database error; only a missing
   credential row is a no-op. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par90d: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let get_ok = function
  | Ok value -> value
  | Error error -> failwith (Sqlite_store.error_to_string error)

let temp_dir () =
  let dir = Filename.temp_file "par90d" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  dir

let call state method_ path ?(body = "") () =
  let request =
    match
      Http_server.parse_request
        (Printf.sprintf
           "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: %d\r\n\r\n%s"
           method_ path (String.length body) body)
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  Http_server.handle ~handler:(Server_gap.handler state) request

let secret_value = "par90d-secret-value"

let () =
  (* --- core store: normal round-trip, then every operation
     errors once the credential table is gone --- *)
  let dir = temp_dir () in
  let db = get_ok (Sqlite_store.open_store (Filename.concat dir "opencode.db")) in
  let entry =
    get_ok
      (Sqlite_store.credential_create db ~id:"cred_par90d"
         ~integration_id:"github"
         (Credential.Key { key = secret_value; metadata = None }))
  in
  check "create active" entry.Credential.active;
  check "get round-trip"
    (match get_ok (Sqlite_store.credential_get db "cred_par90d") with
     | Some found -> found.Credential.id = "cred_par90d"
     | None -> false);
  check "missing is Ok None, not an error"
    (get_ok (Sqlite_store.credential_get db "cred_missing") = None);
  ignore (get_ok (Sqlite_store.exec db "DROP TABLE credential;"));
  let expect_error name result =
    match result with
    | Ok _ -> check name false
    | Error error ->
        check (name ^ " error carries no secret")
          (not (contains (Sqlite_store.error_to_string error) secret_value))
  in
  expect_error "get after drop" (Sqlite_store.credential_get db "cred_par90d");
  expect_error "all after drop" (Sqlite_store.credential_all db);
  expect_error "list after drop" (Sqlite_store.credential_list db "github");
  expect_error "active after drop"
    (Sqlite_store.credential_active db "github");
  expect_error "create after drop"
    (Sqlite_store.credential_create db ~integration_id:"github"
       (Credential.Key { key = secret_value; metadata = None }));
  expect_error "update after drop"
    (Sqlite_store.credential_update db "cred_par90d" ~label:"x" ());
  expect_error "activate after drop"
    (Sqlite_store.credential_activate db "cred_par90d");
  expect_error "remove after drop"
    (Sqlite_store.credential_remove db "cred_par90d");
  Sqlite_store.close db;

  (* --- corrupt database file: open fails explicitly --- *)
  let corrupt = Filename.concat dir "corrupt.db" in
  let oc = open_out_bin corrupt in
  output_string oc "this is not a sqlite database at all, really";
  close_out oc;
  check "corrupt open errors"
    (Result.is_error (Sqlite_store.open_store corrupt));

  (* --- server handlers: 500, never 204/200, on DB failure --- *)
  let dir = temp_dir () in
  let db = get_ok (Sqlite_store.open_store (Filename.concat dir "opencode.db")) in
  let state = Server_gap.make_state ~directory:dir () in
  Server_gap.attach_db state db;
  Server_gap.set_flags state
    (Json.Object [ ("env_secrets", Json.Bool true) ]);
  let response =
    call state "POST" "/api/credential"
      ~body:
        ("{\"id\":\"cred_par90d\",\"integrationID\":\"github\",\"value\":\
          {\"type\":\"key\",\"key\":\"" ^ secret_value ^ "\"}}")
      ()
  in
  check "credential create 200" (response.status = 200);
  let response = call state "GET" "/api/credential" () in
  check "credential list 200" (response.status = 200);
  check "credential list has row" (contains response.body "cred_par90d");
  let response =
    call state "PUT" "/api/experimental/secret"
      ~body:
        ("{\"name\":\"PAR90D_KEY\",\"value\":\"" ^ secret_value
       ^ "\",\"scope\":\"global\"}")
      ()
  in
  check "secret set 200" (response.status = 200);
  check "secret set hides value" (not (contains response.body secret_value));

  (* secret.list ListQuery decode (protocol/groups/env-secret.ts
     field order projectID, scope): both fields are scalars on the
     wire, so a repeated or bracket key decodes as an array/object
     and fails Query decode at its field -- Expected Project.ID /
     Expected EnvSecret.Scope -- before the handler; earlier
     fields win. Project.ID is a branded String with no format
     check, so any single value (even empty) decodes. *)
  let secret_query query =
    call state "GET" ("/api/experimental/secret" ^ query) ()
  in
  let expect_query_error name query needle =
    let response = secret_query query in
    check (name ^ " 400") (response.status = 400);
    check (name ^ " wording") (contains response.body needle);
    check (name ^ " kind Query")
      (contains response.body "\"kind\":\"Query\"")
  in
  List.iter
    (fun query ->
      let response = secret_query query in
      check ("secret.list legal " ^ query) (response.status = 200))
    [ ""; "?scope=global"; "?scope=project&projectID=prj_x";
      "?projectID=global"; "?projectID=" ];
  expect_query_error "projectID dup" "?projectID=a&projectID=b"
    "Expected Project.ID";
  expect_query_error "projectID bracket" "?projectID[]=a"
    "Expected Project.ID";
  expect_query_error "projectID bracket index" "?projectID[0]=a"
    "Expected Project.ID";
  expect_query_error "projectID bracket object" "?projectID[foo]=a"
    "Expected Project.ID";
  expect_query_error "projectID plain+bracket" "?projectID=a&projectID[]=b"
    "Expected Project.ID";
  expect_query_error "scope dup" "?scope=global&scope=project"
    "Expected EnvSecret.Scope";
  expect_query_error "scope bracket" "?scope[]=global"
    "Expected EnvSecret.Scope";
  expect_query_error "scope bracket object" "?scope[foo]=global"
    "Expected EnvSecret.Scope";
  expect_query_error "scope plain+bracket" "?scope=global&scope[]=project"
    "Expected EnvSecret.Scope";
  expect_query_error "scope bad value" "?scope=nope"
    "Expected EnvSecret.Scope";
  expect_query_error "scope empty" "?scope=" "Expected EnvSecret.Scope";
  expect_query_error "projectID before scope"
    "?scope=nope&projectID=a&projectID=b" "Expected Project.ID";
  (* Query decode runs before the handler's env_secrets gate: a bad
     query on a disabled state is a 400, a legal one is the 403. *)
  let disabled = Server_gap.make_state ~directory:dir () in
  let response =
    call disabled "GET" "/api/experimental/secret?scope=a&scope=b" ()
  in
  check "secret.list bad query before gate 400" (response.status = 400);
  let response = call disabled "GET" "/api/experimental/secret" () in
  check "secret.list legal query gated 403" (response.status = 403);

  (* secret.remove RemoveQuery decode (protocol/groups/env-secret.ts
     field order name, scope, projectID): name/scope required
     scalars (EnvSecret.Name pattern, EnvSecret.Scope literals),
     projectID optional Project.ID. A repeated or bracket key
     decodes as an array/object and fails Query decode at its
     field -- Expected EnvSecret.Name / EnvSecret.Scope /
     Project.ID -- before the handler; earlier fields win. *)
  let remove_query query =
    call state "DELETE" ("/api/experimental/secret" ^ query) ()
  in
  let expect_remove_error name query needle =
    let response = remove_query query in
    check (name ^ " 400") (response.status = 400);
    check (name ^ " wording") (contains response.body needle);
    check (name ^ " kind Query")
      (contains response.body "\"kind\":\"Query\"")
  in
  List.iter
    (fun query ->
      let response = remove_query query in
      check ("secret.remove legal " ^ query) (response.status = 204))
    [ "?name=NOPE_KEY&scope=global";
      "?name=NOPE_KEY&scope=project&projectID=prj_x";
      "?name=_A1&scope=project&projectID=";
      "?name=NOPE_KEY&scope=global&unknown=1" ];
  expect_remove_error "remove name dup"
    "?name=A_KEY&name=B_KEY&scope=global" "Expected EnvSecret.Name";
  expect_remove_error "remove name bracket" "?name[]=A_KEY&scope=global"
    "Expected EnvSecret.Name";
  expect_remove_error "remove name bracket object"
    "?name[foo]=A_KEY&scope=global" "Expected EnvSecret.Name";
  expect_remove_error "remove name plain+bracket"
    "?name=A_KEY&name[]=B_KEY&scope=global" "Expected EnvSecret.Name";
  expect_remove_error "remove name missing" "?scope=global"
    "Missing key";
  expect_remove_error "remove name bad pattern"
    "?name=lower&scope=global" "Expected EnvSecret.Name";
  expect_remove_error "remove name empty" "?name=&scope=global"
    "Expected EnvSecret.Name";
  expect_remove_error "remove scope dup"
    "?name=A_KEY&scope=global&scope=project" "Expected EnvSecret.Scope";
  expect_remove_error "remove scope bracket" "?name=A_KEY&scope[]=global"
    "Expected EnvSecret.Scope";
  expect_remove_error "remove scope plain+bracket"
    "?name=A_KEY&scope=global&scope[]=project"
    "Expected EnvSecret.Scope";
  expect_remove_error "remove scope missing" "?name=A_KEY" "Missing key";
  expect_remove_error "remove scope bad" "?name=A_KEY&scope=nope"
    "Expected EnvSecret.Scope";
  expect_remove_error "remove projectID dup"
    "?name=A_KEY&scope=project&projectID=a&projectID=b"
    "Expected Project.ID";
  expect_remove_error "remove projectID bracket"
    "?name=A_KEY&scope=project&projectID[]=a" "Expected Project.ID";
  expect_remove_error "remove projectID plain+bracket"
    "?name=A_KEY&scope=project&projectID=a&projectID[]=b"
    "Expected Project.ID";
  expect_remove_error "remove name before scope"
    "?name=A_KEY&name=B_KEY&scope=nope" "Expected EnvSecret.Name";
  expect_remove_error "remove scope before projectID"
    "?name=A_KEY&scope=nope&projectID=a&projectID=b"
    "Expected EnvSecret.Scope";
  let response =
    call disabled "DELETE"
      "/api/experimental/secret?name[]=A_KEY&scope=global" ()
  in
  check "secret.remove bad query before gate 400" (response.status = 400);
  let response =
    call disabled "DELETE"
      "/api/experimental/secret?name=A_KEY&scope=global" ()
  in
  check "secret.remove legal query gated 403" (response.status = 403);

  (* secret.set has no query schema in the original (PUT payload
     EnvSecret.SetInput only): query keys are ignored, while the
     payload name/value decode (EnvSecret.Name pattern/length,
     SecretValue 1..65536 no NUL) runs before the handler gate. *)
  let set_secret state path body = call state "PUT" path ~body () in
  let response =
    set_secret state "/api/experimental/secret?name=a&name=b&scope[]=x"
      "{\"name\":\"PAR90D_KEY2\",\"value\":\"v\",\"scope\":\"global\"}"
  in
  check "secret.set query ignored 200" (response.status = 200);
  let expect_set_error name body needle =
    let response = set_secret state "/api/experimental/secret" body in
    check (name ^ " 400") (response.status = 400);
    check (name ^ " wording") (contains response.body needle);
    check (name ^ " kind Payload")
      (contains response.body "\"kind\":\"Payload\"")
  in
  expect_set_error "set name bad pattern"
    "{\"name\":\"lower\",\"value\":\"v\",\"scope\":\"global\"}"
    "Expected EnvSecret.Name";
  expect_set_error "set name empty"
    "{\"name\":\"\",\"value\":\"v\",\"scope\":\"global\"}"
    "Expected EnvSecret.Name";
  expect_set_error "set value empty"
    "{\"name\":\"A_KEY\",\"value\":\"\",\"scope\":\"global\"}"
    "Expected string";
  let response =
    set_secret disabled "/api/experimental/secret"
      "{\"name\":\"lower\",\"value\":\"v\",\"scope\":\"global\"}"
  in
  check "secret.set bad payload before gate 400" (response.status = 400);
  let response =
    set_secret disabled "/api/experimental/secret"
      "{\"name\":\"A_KEY\",\"value\":\"v\",\"scope\":\"global\"}"
  in
  check "secret.set legal payload gated 403" (response.status = 403);

  ignore (get_ok (Sqlite_store.exec db "DROP TABLE credential;"));
  let expect_500 name response =
    check (name ^ " is 500") (response.Http_server.status = 500);
    check (name ^ " body carries no secret")
      (not (contains response.body secret_value))
  in
  expect_500 "credential list after drop" (call state "GET" "/api/credential" ());
  expect_500 "credential create after drop"
    (call state "POST" "/api/credential"
       ~body:
         "{\"integrationID\":\"github\",\"value\":{\"type\":\"key\",\
          \"key\":\"x\"}}"
       ());
  expect_500 "credential update after drop"
    (call state "PATCH" "/api/credential/cred_par90d"
       ~body:"{\"label\":\"work\"}" ());
  expect_500 "credential activate after drop"
    (call state "POST" "/api/credential/cred_par90d/activate" ());
  expect_500 "credential remove after drop"
    (call state "DELETE" "/api/credential/cred_par90d" ());

  (* attach over a database whose credential table is gone fails
     loudly instead of serving an empty credential list *)
  let fresh = Server_gap.make_state ~directory:dir () in
  check "attach with broken credential table raises"
    (match Server_gap.attach_db fresh db with
     | () -> false
     | exception Failure message ->
         contains message "failed to load stored credentials");

  ignore (get_ok (Sqlite_store.exec db "DROP TABLE env_secret;"));
  expect_500 "secret list after drop"
    (call state "GET" "/api/experimental/secret" ());
  expect_500 "secret set after drop"
    (call state "PUT" "/api/experimental/secret"
       ~body:"{\"name\":\"OTHER_KEY\",\"value\":\"v\",\"scope\":\"global\"}"
       ());
  expect_500 "secret remove after drop"
    (call state "DELETE" "/api/experimental/secret?name=PAR90D_KEY&scope=global"
       ());
  Sqlite_store.close db;

  (* --- refreshed OAuth credential that cannot be persisted is a
     provider.auth error, not a silent success --- *)
  let now = int_of_float (Unix.gettimeofday () *. 1000.) in
  let store = Credential.create_store () in
  let entry =
    Credential.create store ~integration_id:"opencode"
      (Credential.OAuth
         {
           method_id = "device";
           refresh = "refresh-old";
           access = "access-old";
           expires = now + 60_000;
           metadata = None;
         })
  in
  let env : Oauth_exec.env =
    {
      transport =
        (fun _ ->
          Ok
            {
              Oauth_exec.status = 200;
              headers = [];
              body =
                "{\"access_token\":\"access-new\",\"refresh_token\":\
                 \"refresh-new\",\"expires_in\":3600}";
            });
      user_agent = "opencode/latest/2.5.1/cli";
      now_ms = (fun () -> now);
      sleep_ms = (fun _ -> ());
      getenv = (fun _ -> None);
      save = (fun ~integration_id:_ ~label:_ _ -> Ok ());
      storage_get = (fun _ -> None);
      storage_set = (fun _ _ -> ());
      active_credential = (fun _ -> None);
      command_of = (fun ~integration_id:_ ~method_id:_ -> None);
      litellm_base_url = None;
      litellm_gateways = [];
    }
  in
  let config =
    Runner_provider.create ~catalog:[] ~credentials:store ~oauth_env:env
      ~persist_credential:(fun _ _ -> Error "disk full (simulated)")
      ()
  in
  (match Runner_provider.resolved_credential_value config entry with
   | Ok _ -> check "persist failure errors" false
   | Error error ->
       let text = error.Session_runner.error.Message.message in
       check "persist failure named"
         (contains text "failed to save refreshed credential");
       check "persist failure carries no token"
         (not (contains text "access-new") && not (contains text "refresh-new")))
