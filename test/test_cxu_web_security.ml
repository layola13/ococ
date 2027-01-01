(* cxu-web security breakpoints (scan 2026-12-29 P1 #2/#3):
   relay store view must strip every credential-shaped field
   recursively (OAuth access/refresh tokens, client_secret,
   keyValue, case/underscore variants, nested arrays/objects)
   while keeping display fields and the hasKey marker; and
   settings writes must be type-validated so a bad value can
   never persist and lock the web surface out of itself,
   while an already-corrupt state file stays recoverable
   through status/settings and a genuine off stays 404. *)

let assert_true name cond =
  if not cond then failwith ("assert failed: " ^ name)

let contains haystack needle =
  let lh = String.length haystack and ln = String.length needle in
  let rec go i =
    i + ln <= lh && (String.sub haystack i ln = needle || go (i + 1))
  in
  ln = 0 || go 0

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let len = in_channel_length ic in
  let buf = Bytes.create len in
  really_input ic buf 0 len;
  close_in ic;
  Bytes.to_string buf

let dir =
  let d = Filename.temp_file "cxu-web-security-test" "" in
  Sys.remove d;
  Unix.mkdir d 0o755;
  d

let state_path = Filename.concat dir "cxu-web.json"
let store_path = Filename.concat dir "cxu.json"

let handle method_ path body =
  Web_backend.handle ~method_ ~path ~query:[] ~body

let status_of = function Some (s, _, _) -> s | None -> 404
let body_of = function Some (_, _, b) -> b | None -> ""

let () =
  Unix.putenv "OPENCODE_CONFIG_DIR" dir;
  Unix.putenv "CXU_STORE" store_path;
  let asset = Filename.concat dir "index.html" in
  write_file asset "<html>shell</html>";
  Unix.putenv "CXU_WEB_ASSET" asset;

  (* ---- relay credential stripping ---- *)
  write_file state_path {|{"enabled":true,"port":4096}|};
  write_file store_path
    {|{"providers":[{"name":"relayA","baseUrl":"https://example.invalid/v1",
       "apiKey":"FAKESECRET-apikey",
       "auth":{"accessToken":"FAKESECRET-access","refreshToken":"FAKESECRET-refresh","type":"oauth"},
       "groups":[{"name":"g1","protocol":"openai","responseProtocol":"responses",
         "baseUrl":"https://example.invalid/g","useModel":"model-x",
         "models":["model-x","model-y"],
         "keys":["FAKESECRET-k1","FAKESECRET-k2"],
         "keyMode":"polling","authType":"inherit","credentialMode":"group",
         "maxTokens":12345,
         "headers":{"Authorization":"Bearer FAKESECRET-authz",
                    "x-api-key":"FAKESECRET-xkey","X-Custom":"keepme"},
         "nested":[{"client_secret":"FAKESECRET-cs","keyValue":"FAKESECRET-kv",
                    "refresh_token":"FAKESECRET-rt","ApiKey":"FAKESECRET-case",
                    "TOKEN":"FAKESECRET-upper","password":"FAKESECRET-pw",
                    "cookie":"FAKESECRET-cookie","credential":"FAKESECRET-cred",
                    "privateKey":"FAKESECRET-pk","secret":"FAKESECRET-sec",
                    "authToken":"FAKESECRET-at","session_token":"FAKESECRET-st",
                    "key":"FAKESECRET-key","note":"keep-note"}]}]}]}|};
  let relay = handle "GET" "/cxu-web/api/relay" "" in
  assert_true "relay 200" (status_of relay = 200);
  let relay_body = body_of relay in
  assert_true "no fake secret leaks anywhere in relay body"
    (not (contains relay_body "FAKESECRET"));
  List.iter
    (fun kept ->
      assert_true ("relay keeps " ^ kept) (contains relay_body kept))
    [ "relayA"; "g1"; "model-x"; "model-y"; "openai"; "responses";
      "https://example.invalid/v1"; "https://example.invalid/g";
      "\"hasKey\":true"; "polling"; "inherit"; "group"; "12345";
      "keepme"; "keep-note" ];

  (* ---- settings write validation ---- *)
  let post body = handle "POST" "/cxu-web/api/settings" body in
  let before = read_file state_path in
  List.iter
    (fun (name, body) ->
      assert_true ("settings rejects " ^ name) (status_of (post body) = 400);
      assert_true ("settings " ^ name ^ " not persisted")
        (read_file state_path = before))
    [ ("enabled string", {|{"enabled":"yes"}|});
      ("enabled number", {|{"enabled":1}|});
      ("theme number", {|{"theme":123}|});
      ("theme oversized",
       Printf.sprintf {|{"theme":"%s"}|} (String.make 200000 'x'));
      ("lang array", {|{"lang":["zh"]}|});
      ("tab object", {|{"tab":{"a":1}}|});
      ("splitview string", {|{"splitview":"yes"}|});
      ("rightPanel number", {|{"rightPanel":1}|});
      ("port string", {|{"port":"abc"}|});
      ("port zero", {|{"port":0}|});
      ("port too large", {|{"port":70000}|});
      ("malformed json", "{");
      ("non-object body", "[1,2]") ];
  assert_true "still enabled after rejected writes"
    (status_of (handle "GET" "/cxu-web/api/status" "") = 200);
  (* unknown fields keep being dropped, not an error *)
  assert_true "unknown field dropped with 200"
    (status_of (post {|{"bogus":1}|}) = 200
    && not (contains (read_file state_path) "bogus"));
  (* legal write round-trips *)
  assert_true "legal settings write"
    (status_of
       (post
          {|{"theme":"codex-dark","lang":"zh","splitview":true,"rightPanel":false,"tab":"relay"}|})
     = 200);
  let settings = body_of (handle "GET" "/cxu-web/api/settings" "") in
  List.iter
    (fun kept ->
      assert_true ("settings keeps " ^ kept) (contains settings kept))
    [ "codex-dark"; "\"zh\""; "\"splitview\":true"; "\"tab\":\"relay\"" ];

  (* ---- corrupt persisted state: recoverable, not locked ---- *)
  write_file state_path {|{"enabled":"yes","theme":123,"port":"x"}|};
  let st = handle "GET" "/cxu-web/api/status" "" in
  assert_true "corrupt state: status reachable" (status_of st = 200);
  assert_true "corrupt state: status reports not enabled"
    (contains (body_of st) "\"enabled\":false");
  assert_true "corrupt state: status reports recovery"
    (contains (body_of st) "\"recovery\":true");
  let settings = handle "GET" "/cxu-web/api/settings" "" in
  assert_true "corrupt state: settings reachable"
    (status_of settings = 200);
  assert_true "corrupt state: bad theme not echoed"
    (not (contains (body_of settings) "123"));
  assert_true "corrupt state: relay still gated"
    (handle "GET" "/cxu-web/api/relay" "" = None);
  assert_true "corrupt state: shell still gated"
    (handle "GET" "/cxu-web" "" = None);
  assert_true "corrupt state: bad write still rejected"
    (status_of (post {|{"enabled":"yes"}|}) = 400);
  assert_true "corrupt state: legal write recovers"
    (status_of (post {|{"enabled":true}|}) = 200);
  let st = handle "GET" "/cxu-web/api/status" "" in
  assert_true "recovered: status enabled"
    (status_of st = 200 && contains (body_of st) "\"enabled\":true");
  assert_true "recovered: relay reachable"
    (status_of (handle "GET" "/cxu-web/api/relay" "") = 200);
  assert_true "recovered: bad fields cleaned from disk"
    (not (contains (read_file state_path) "123"));

  (* corrupt -> explicit off through recovery *)
  write_file state_path {|{"enabled":1}|};
  assert_true "corrupt number: status reachable"
    (status_of (handle "GET" "/cxu-web/api/status" "") = 200);
  assert_true "corrupt number: POST off accepted"
    (status_of (post {|{"enabled":false}|}) = 200);

  (* ---- genuine off: zero presence ---- *)
  List.iter
    (fun (method_, path) ->
      assert_true ("off 404 " ^ path) (handle method_ path "" = None))
    [ ("GET", "/cxu-web"); ("GET", "/cxu-web/api/status");
      ("GET", "/cxu-web/api/settings");
      ("GET", "/cxu-web/api/relay"); ("GET", "/cxu-web/api/git/status") ];
  assert_true "off: POST settings 404"
    (handle "POST" "/cxu-web/api/settings" {|{"enabled":true}|} = None);
  (* missing enabled is off, not recovery *)
  write_file state_path {|{"theme":"codex-dark"}|};
  assert_true "missing enabled: status 404"
    (handle "GET" "/cxu-web/api/status" "" = None);
  (* on through the file again (TUI path) *)
  write_file state_path {|{"enabled":true,"port":4096}|};
  assert_true "on: status 200"
    (status_of (handle "GET" "/cxu-web/api/status" "") = 200);
  Unix.putenv "OCOC_INTERNAL_VERSION" "0.1.256";
  assert_true "on: status carries build identity"
    (contains
       (body_of (handle "GET" "/cxu-web/api/status" ""))
       "\"version\":\"0.1.256\"");
  assert_true "on: shell 200"
    (status_of (handle "GET" "/cxu-web" "") = 200);
  (* POST enabled:false while on turns it off *)
  assert_true "POST off while on"
    (status_of (post {|{"enabled":false}|}) = 200);
  assert_true "off after POST: status 404"
    (handle "GET" "/cxu-web/api/status" "" = None);

  (* ---- entry token (user 2026-12-30 all-401) ---- *)
  write_file state_path
    {|{"enabled":true,"port":4096,"token":"0123456789abcdef0123456789abcdef"}|};
  assert_true "token ok"
    (Web_backend.token_ok "0123456789abcdef0123456789abcdef");
  assert_true "token wrong rejected"
    (not (Web_backend.token_ok "deadbeefdeadbeefdeadbeefdeadbeef"));
  assert_true "settings GET never echoes token"
    (not
       (contains
          (body_of (handle "GET" "/cxu-web/api/settings" ""))
          "0123456789abcdef"));
  assert_true "settings POST theme ok"
    (status_of (post {|{"theme":"codex-dark"}|}) = 200);
  assert_true "settings POST preserves token on disk"
    (contains (read_file state_path) "0123456789abcdef");
  assert_true "token still ok after settings write"
    (Web_backend.token_ok "0123456789abcdef0123456789abcdef");
  write_file state_path
    {|{"enabled":false,"port":4096,"token":"0123456789abcdef0123456789abcdef"}|};
  assert_true "token rejected while off"
    (not (Web_backend.token_ok "0123456789abcdef0123456789abcdef"));

  print_endline "test_cxu_web_security: ok"
