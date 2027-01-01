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

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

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
  (* machine add/list/remove/update *)
  let bad =
    call state "POST" "/api/experimental/machine"
      ~body:{|{"name":"local","reach":[]}|} ()
  in
  assert_eq "invalid name status" "400" (string_of_int bad.status);
  assert_eq "invalid name kind" "invalid_name"
    (string_field "kind" (json_of bad));
  let added =
    call state "POST" "/api/experimental/machine"
      ~body:{|{"name":"gpu","reach":[{"type":"url","url":"https://example.com"}]}|}
      ()
  in
  assert_eq "machine add" "200" (string_of_int added.status);
  let invite = Option.get (field "data" (json_of added)) in
  assert_eq "invite name" "gpu" (string_field "name" invite);
  assert_true "invite join" (string_field "join" invite <> "");
  let machines = call state "GET" "/api/experimental/machine" () in
  let data = Option.get (field "data" (json_of machines)) in
  (match data with
   | Json.Array [ info ] ->
       assert_eq "machine id" "gpu" (string_field "id" info);
       let status = Option.get (field "status" info) in
       assert_eq "machine unpaired" "unpaired"
         (string_field "type" status)
   | _ -> failwith "machine list shape");
  let update =
    call state "POST" "/api/experimental/machine/gpu/update"
      ~body:{|{"version":"1.2"}|} ()
  in
  assert_eq "invalid version" "400" (string_field "kind" (json_of update)
                                     |> fun _ -> string_of_int update.status);
  let offline =
    call state "POST" "/api/experimental/machine/gpu/update"
      ~body:{|{"version":"1.2.3"}|} ()
  in
  assert_eq "offline update" "503" (string_of_int offline.status);
  let missing =
    call state "DELETE" "/api/experimental/machine/nope" ()
  in
  assert_eq "machine not found" "404" (string_of_int missing.status);
  assert_eq "machine not found wording" "No machine named \"nope\"."
    (string_field "message" (json_of missing));
  (* machine file ticket + read errors *)
  let ticket =
    call state "POST"
      "/api/experimental/machine/file/ticket?path=gpu%3A%2Fwork%2Fa.png" ()
  in
  assert_eq "ticket status" "200" (string_of_int ticket.status);
  let ticket_data = Option.get (field "data" (json_of ticket)) in
  assert_true "ticket url"
    (String.length (string_field "url" ticket_data) > 40);
  let bad_path =
    call state "POST" "/api/experimental/machine/file/ticket?path=relative"
      ()
  in
  assert_eq "bad machine path" "400" (string_of_int bad_path.status);
  let bad_ticket =
    call state "GET"
      "/api/experimental/machine/file/read?path=gpu%3A%2Fa.png&ticket=nope"
      ()
  in
  assert_eq "bad ticket" "401" (string_of_int bad_ticket.status);
  let removed = call state "DELETE" "/api/experimental/machine/gpu" () in
  assert_eq "machine remove" "204" (string_of_int removed.status);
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
        {|{"name":"nightly","sessionID":"ses_gap","directory":"/tmp","trigger":{"type":"every","every":"1h"},"action":{"type":"shell","command":"true"}}|}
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
  (* Blob.ListQuery decode (protocol/groups/blob.ts): limit is
     NumberFromString -> PositiveInt (JS Number lexing), every
     field scalar so a repeated key is Expected string, in schema
     field order sessionID, mime, limit, cursor. *)
  List.iter
    (fun query ->
      let r = call state "GET" ("/api/experimental/blob" ^ query) () in
      assert_true ("blob limit parses " ^ query) (r.status = 200))
    [ "?limit=1e1"; "?limit=2.0"; "?limit=%202"; "?limit=0x10";
      "?limit=1e21" ];
  List.iter
    (fun (query, wording) ->
      let r = call state "GET" ("/api/experimental/blob" ^ query) () in
      assert_true ("blob limit rejects " ^ query)
        (r.status = 400 && contains r.body wording
         && contains r.body "\"kind\":\"Query\""))
    [
      ("?limit=1_0", "Expected an integer");
      ("?limit=Infinity", "Expected an integer");
      ("?limit=", "greater than 0");
      ("?limit=0", "greater than 0");
    ];
  List.iter
    (fun (query, field) ->
      let r = call state "GET" ("/api/experimental/blob" ^ query) () in
      assert_true ("blob dup " ^ field)
        (r.status = 400 && contains r.body "Expected string"
         && contains r.body (Printf.sprintf "[\\\"%s\\\"]" field)))
    [
      ("?sessionID=ses_a&sessionID=ses_b", "sessionID");
      ("?mime=image/&mime=video/", "mime");
      ("?limit=1&limit=2", "limit");
      ("?cursor=a&cursor=b", "cursor");
    ];
  let r = call state "GET" "/api/experimental/blob?mime=a&mime=b&limit=abc" () in
  assert_true "blob mime decoded before limit"
    (r.status = 400 && contains r.body "[\\\"mime\\\"]");
  let r =
    call state "GET" "/api/experimental/blob?sessionID=bad&limit=abc" ()
  in
  assert_true "blob sessionID decoded before limit"
    (r.status = 400 && contains r.body "[\\\"sessionID\\\"]");
  (* Blob.CreateQuery decode: name, sessionID in schema field
     order, both scalar; sessionID is a Session.ID (ses prefix).
     Validation precedes the handler, so these hold with or
     without a database behind the state. *)
  List.iter
    (fun (query, field) ->
      let r =
        call state "POST" ("/api/experimental/blob" ^ query) ~body:"x" ()
      in
      assert_true ("blob create dup " ^ field)
        (r.status = 400 && contains r.body "Expected string"
         && contains r.body (Printf.sprintf "[\\\"%s\\\"]" field)
         && contains r.body "\"kind\":\"Query\""))
    [
      ("?name=a&name=b", "name");
      ("?sessionID=ses_a&sessionID=ses_b", "sessionID");
      (* duplicate reported before the ses-format check *)
      ("?sessionID=bad&sessionID=ses_a", "sessionID");
    ];
  List.iter
    (fun query ->
      let r =
        call state "POST" ("/api/experimental/blob" ^ query) ~body:"x" ()
      in
      assert_true ("blob create sessionID format " ^ query)
        (r.status = 400 && contains r.body "starting with"
         && contains r.body "[\\\"sessionID\\\"]"
         && contains r.body "\"kind\":\"Query\""))
    [ "?sessionID=bad"; "?sessionID="; "?name=a.txt&sessionID=bad" ];
  (* name decodes before sessionID regardless of URL order *)
  List.iter
    (fun query ->
      let r =
        call state "POST" ("/api/experimental/blob" ^ query) ~body:"x" ()
      in
      assert_true ("blob create name before sessionID " ^ query)
        (r.status = 400 && contains r.body "Expected string"
         && contains r.body "[\\\"name\\\"]"
         && not (contains r.body "[\\\"sessionID\\\"]")))
    [ "?name=a&name=b&sessionID=bad"; "?sessionID=bad&name=a&name=b" ];
  (* well-formed create query is not a Query decode error *)
  List.iter
    (fun query ->
      let r =
        call state "POST" ("/api/experimental/blob" ^ query) ~body:"x" ()
      in
      assert_true ("blob create query ok " ^ query)
        (not (r.status = 400 && contains r.body "\"kind\":\"Query\"")))
    [ "?name=a.txt"; ""; "?name="; "?foo=1&foo=2&name=a.txt" ];
  (* Automation.ListQuery (sessionID, directory) and artifact
     ListQuery (location, sessionID, provider) decode: every
     scalar field repeated is Expected string, sessionID is a
     Session.ID (ses prefix), provider is Artifact.ProviderID
     (Trim + isNonEmpty), all in schema field order and before
     the handler (artifacts stay gated in this state, so a
     well-formed artifacts query answers 403, not a Query
     error). *)
  List.iter
    (fun (path, field) ->
      let r = call state "GET" path () in
      assert_true ("list dup " ^ path)
        (r.status = 400 && contains r.body "Expected string"
         && contains r.body (Printf.sprintf "[\\\"%s\\\"]" field)
         && contains r.body "\"kind\":\"Query\""))
    [
      ("/api/experimental/automation?sessionID=ses_a&sessionID=ses_b",
       "sessionID");
      (* duplicate reported before the ses-format check *)
      ("/api/experimental/automation?sessionID=bad&sessionID=ses_a",
       "sessionID");
      ("/api/experimental/automation?directory=/a&directory=/b",
       "directory");
      ("/api/experimental/artifacts?sessionID=ses_a&sessionID=ses_b",
       "sessionID");
      ("/api/experimental/artifacts?sessionID=bad&sessionID=ses_a",
       "sessionID");
      ("/api/experimental/artifacts?provider=a&provider=b", "provider");
    ];
  List.iter
    (fun path ->
      let r = call state "GET" path () in
      assert_true ("list sessionID format " ^ path)
        (r.status = 400 && contains r.body "starting with"
         && contains r.body "[\\\"sessionID\\\"]"
         && contains r.body "\"kind\":\"Query\""))
    [
      "/api/experimental/automation?sessionID=bad";
      "/api/experimental/automation?sessionID=";
      "/api/experimental/artifacts?sessionID=bad";
      "/api/experimental/artifacts?sessionID=";
    ];
  (* sessionID decodes before directory/provider regardless of
     URL order *)
  List.iter
    (fun path ->
      let r = call state "GET" path () in
      assert_true ("list sessionID before second field " ^ path)
        (r.status = 400 && contains r.body "[\\\"sessionID\\\"]"
         && not (contains r.body "[\\\"directory\\\"]")
         && not (contains r.body "[\\\"provider\\\"]")))
    [
      "/api/experimental/automation?directory=/a&directory=/b&sessionID=bad";
      "/api/experimental/automation?sessionID=ses_a&sessionID=ses_b&directory=/a&directory=/b";
      "/api/experimental/artifacts?provider=a&provider=b&sessionID=bad";
      "/api/experimental/artifacts?sessionID=ses_a&sessionID=ses_b&provider=a&provider=b";
    ];
  (* provider is Trim + isNonEmpty *)
  List.iter
    (fun path ->
      let r = call state "GET" path () in
      assert_true ("artifacts provider nonempty " ^ path)
        (r.status = 400
         && contains r.body "a value with a length of at least 1"
         && contains r.body "[\\\"provider\\\"]"
         && contains r.body "\"kind\":\"Query\""))
    [
      "/api/experimental/artifacts?provider=";
      "/api/experimental/artifacts?provider=%20%20";
    ];
  (* well-formed list queries are not Query decode errors;
     unknown repeated keys are ignored *)
  List.iter
    (fun path ->
      let r = call state "GET" path () in
      assert_true ("automation list query ok " ^ path) (r.status = 200))
    [
      "/api/experimental/automation";
      "/api/experimental/automation?sessionID=ses_nonexistent123";
      "/api/experimental/automation?directory=/tmp";
      "/api/experimental/automation?directory=";
      "/api/experimental/automation?foo=1&foo=2";
    ];
  List.iter
    (fun path ->
      let r = call state "GET" path () in
      assert_true ("artifacts list query ok " ^ path)
        (not (r.status = 400 && contains r.body "\"kind\":\"Query\"")))
    [
      "/api/experimental/artifacts";
      "/api/experimental/artifacts?sessionID=ses_nonexistent123";
      "/api/experimental/artifacts?provider=foo";
      "/api/experimental/artifacts?provider=%20foo%20";
      "/api/experimental/artifacts?foo=1&foo=2";
    ];
  (* Vcs BranchesQuery/DiffQuery decode (protocol/groups/vcs.ts):
     location first (generic layer), then search/limit and
     mode/base/context/untracked in schema field order; every
     field is a scalar string on the wire, so a repeated key
     fails Expected string (named literal schema for
     mode/untracked). Validation precedes the handler, so these
     hold whatever directory the state points at. *)
  List.iter
    (fun (path, wording, field) ->
      let r = call state "GET" path () in
      assert_true ("vcs dup " ^ path)
        (r.status = 400 && contains r.body wording
         && contains r.body (Printf.sprintf "[\\\"%s\\\"]" field)
         && contains r.body "\"kind\":\"Query\""))
    [
      ("/api/vcs/branch?search=a&search=b", "Expected string", "search");
      ("/api/vcs/branch?limit=1&limit=2", "Expected string", "limit");
      ("/api/vcs/diff?mode=working&mode=branch", "Expected Vcs.Mode",
       "mode");
      ("/api/vcs/diff?mode=working&base=a&base=b", "Expected string",
       "base");
      ("/api/vcs/diff?mode=working&context=1&context=2",
       "Expected string", "context");
      ("/api/vcs/diff?mode=working&untracked=files&untracked=folders",
       "Expected Vcs.Untracked", "untracked");
    ];
  (* schema field order wins over URL order *)
  List.iter
    (fun (path, field, absent) ->
      let r = call state "GET" path () in
      assert_true ("vcs field order " ^ path)
        (r.status = 400
         && contains r.body (Printf.sprintf "[\\\"%s\\\"]" field)
         && not (contains r.body (Printf.sprintf "[\\\"%s\\\"]" absent))))
    [
      ("/api/vcs/branch?limit=abc&search=a&search=b", "search", "limit");
      ("/api/vcs/branch?search=a&search=b&limit=abc", "search", "limit");
      ("/api/vcs/diff?mode=working&context=abc&base=a&base=b", "base",
       "context");
      ("/api/vcs/diff?mode=working&untracked=bogus&context=abc",
       "context", "untracked");
      ("/api/vcs/diff?mode=working&untracked=bogus&context=1&context=2",
       "context", "untracked");
      ("/api/vcs/diff?mode=bogus&base=a&base=b", "mode", "base");
    ];
  (* well-formed vcs queries are not Query decode errors;
     unknown repeated keys are ignored *)
  List.iter
    (fun path ->
      let r = call state "GET" path () in
      assert_true ("vcs query ok " ^ path)
        (not (r.status = 400 && contains r.body "\"kind\":\"Query\"")))
    [
      "/api/vcs/branch";
      "/api/vcs/branch?search=main&limit=5";
      "/api/vcs/branch?foo=1&foo=2";
      "/api/vcs/diff?mode=working";
      "/api/vcs/diff?mode=working&context=3&untracked=files&base=main";
      "/api/vcs/diff?mode=committed&foo=1&foo=2";
    ];
  print_endline "test_server_gap ok"
