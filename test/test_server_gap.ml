open Ocaml_opencode_lib

let assert_true name cond =
  if not cond then failwith ("assert failed: " ^ name)

let assert_eq name expected actual =
  if expected <> actual then
    failwith
      (Printf.sprintf "assert failed: %s\nexpected: %s\nactual:   %s" name
         expected actual)

let call state method_ path ?(headers = []) ?(body = "") () =
  let header_lines =
    List.map (fun (k, v) -> k ^ ": " ^ v ^ "\r\n") headers
    |> String.concat ""
  in
  let request =
    match
      Http_server.parse_request
        (Printf.sprintf "%s %s HTTP/1.1\r\nhost: localhost\r\n%scontent-length: %d\r\n\r\n%s"
           method_ path header_lines (String.length body) body)
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  Http_server.handle ~handler:(Server_gap.handler state) request

let json_of response =
  match Json.parse response.Http_server.body with
  | Ok value -> value
  | Error e -> failwith (Json.error_to_string e)

let field name json = Json.find name json
let string_field name json =
  match Json.find name json with Some (Json.String s) -> s | _ -> ""

let () =
  (* protocol inventory: pair/connect + machine link/file.read +
     mcp client + pty connect routes exist *)
  List.iter
    (fun operation ->
      assert_true ("route " ^ operation)
        (Protocol.find_operation operation <> None))
    [
      "server.pair";
      "server.connect";
      "experimental.machine.link";
      "experimental.machine.list";
      "experimental.machine.file.read";
      "experimental.mcp.client";
      "experimental.mcp.clientToken";
      "pty.connect";
      "experimental.persistentPty.connect";
    ];
  (* pair: issue + redeem once, token only with password *)
  let state =
    Server_gap.make_state ~password:(Some "secret")
      ~machines_enabled:true ~directory:"/work" ()
  in
  let issued = call state "POST" "/api/pair" () in
  assert_eq "pair status" "200" (string_of_int issued.status);
  let issued_json = json_of issued in
  let code = string_field "code" issued_json in
  assert_true "pair code length" (String.length code = 22);
  assert_true "pair expires_in"
    (field "expires_in" issued_json = Some (Json.Number "300"));
  (* browser navigation redirects without consuming *)
  let browser =
    call state "GET" ("/auth/connect/" ^ code)
      ~headers:[ ("accept", "text/html") ] ()
  in
  assert_eq "browser redirect" "302" (string_of_int browser.status);
  assert_true "browser location"
    (List.assoc_opt "location" browser.headers
     = Some ("/#pair=" ^ code));
  let redeemed = call state "GET" ("/auth/connect/" ^ code) () in
  assert_eq "redeem status" "200" (string_of_int redeemed.status);
  assert_true "redeem token"
    (string_field "token" (json_of redeemed) <> "");
  let again = call state "GET" ("/auth/connect/" ^ code) () in
  assert_eq "single use" "401" (string_of_int again.status);
  assert_eq "expired wording" "Pairing link expired or already used"
    (string_field "message" (json_of again));
  (* pair denied by policy *)
  let denied =
    Server_gap.make_state ~pair_denied:"policy: remote access is turned off"
      ()
  in
  let refused = call denied "POST" "/api/pair" () in
  assert_eq "pair denied" "403" (string_of_int refused.status);
  (* machines disabled *)
  let disabled = Server_gap.make_state () in
  let list = call disabled "GET" "/api/experimental/machine" () in
  assert_eq "machines disabled" "403" (string_of_int list.status);
  assert_eq "machines disabled wording"
    "Machines are disabled; enable experimental.machines"
    (string_field "message" (json_of list));
  (* lite: machine routes answer 501 lite.unavailable once enabled *)
  let lite_machine method_ path ?body () =
    let response = call state method_ path ?body () in
    assert_eq ("lite machine " ^ path) "501" (string_of_int response.status);
    assert_true ("lite machine wording " ^ path)
      (let body = response.body in
       let needle = "opencode lite: machines is not included" in
       let rec go i =
         i + String.length needle <= String.length body
         && (String.sub body i (String.length needle) = needle || go (i + 1))
       in
       go 0)
  in
  lite_machine "POST" "/api/experimental/machine"
    ~body:{|{"name":"gpu","reach":[]}|} ();
  lite_machine "GET" "/api/experimental/machine" ();
  lite_machine "POST" "/api/experimental/machine/gpu/update"
    ~body:{|{"version":"1.2.3"}|} ();
  lite_machine "DELETE" "/api/experimental/machine/gpu" ();
  lite_machine "POST"
    "/api/experimental/machine/file/ticket?path=gpu%3A%2Fwork%2Fa.png" ();
  lite_machine "GET" "/api/experimental/machine/file/read?path=gpu%3A%2Fa.png"
    ();
  (* generic collections + location envelopes *)
  let commands = call state "GET" "/api/command" () in
  assert_eq "command list" "200" (string_of_int commands.status);
  assert_true "command location"
    (field "location" (json_of commands) <> None);
  (* automations are enabled by default; explicit
     automations:false gates them (v2.5.1 probe) *)
  Server_gap.set_flags state
    (Json.Object [ ("automations", Json.Bool false) ]);
  let gated =
    call state "POST" "/api/experimental/automation"
      ~body:{|{"name":"nightly","directory":"/tmp","trigger":{"type":"every","every":"1h"},"action":{"type":"shell","command":"true"}}|} ()
  in
  assert_eq "automation gated" "403" (string_of_int gated.status);
  Server_gap.set_flags state
    (Json.Object [ ("automations", Json.Bool true) ]);
  let created =
    call state "POST" "/api/experimental/automation"
      ~body:
        {|{"name":"nightly","directory":"/tmp","trigger":{"type":"every","every":"1h"},"action":{"type":"shell","command":"true"}}|}
      ()
  in
  assert_eq "automation create" "200" (string_of_int created.status);
  let automation = Option.get (field "data" (json_of created)) in
  let automation_id = string_field "id" automation in
  assert_true "automation id" (automation_id <> "");
  let fetched =
    call state "GET" ("/api/experimental/automation/" ^ automation_id) ()
  in
  assert_eq "automation get" "200" (string_of_int fetched.status);
  let missing_automation =
    call state "GET" "/api/experimental/automation/nope" ()
  in
  assert_eq "automation not found" "404"
    (string_of_int missing_automation.status);
  assert_eq "automation tag" "AutomationNotFoundError"
    (string_field "_tag" (json_of missing_automation));
  let location = call state "GET" "/api/location" () in
  assert_eq "location directory" "/work"
    (string_field "directory" (json_of location));
  print_endline "test_server_gap ok"
